#!/usr/bin/env zsh
# @armor (USB remap helper test)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #807: the USB remap helper is a zsh script (Mandate C).
#
# configs/udev/vde-usb-remap is installed as /usr/local/bin/vde-usb-remap and run by udev
# once per tty add/remove event. It walks the managed Spokes, runs the in-Spoke remap and
# writes one log line per Spoke. It must be zsh, must not poll or sleep, and must keep
# going when one Spoke fails. The behaviour cases run the real script with `docker` and
# `logger` replaced by recording shims earlier on PATH.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -P -- "${RED}[FAIL]${RESET} $1: $2"; (( ++TESTS_FAILED )); }
# check LABEL DETAIL 'ZSH-EXPRESSION': passes when the expression succeeds.
check() {
    if eval "$3"; then test_pass "$1"; else test_fail "$1" "$2"; fi
}

typeset -r HELPER="${VDE_ROOT_DIR}/configs/udev/vde-usb-remap"
# Scratch is a fresh mktemp directory under the project .scratch (never /tmp, never a reused
# path); the trap removes only that directory.
mkdir -p -- "${VDE_ROOT_DIR}/.scratch" || exit 1
typeset -r WORK="$(mktemp -d "${VDE_ROOT_DIR}/.scratch/udev-remap.XXXXXX")" || exit 1
[[ -d "${WORK}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${WORK}"' EXIT
mkdir -p -- "${WORK}/bin" || exit 1

# --- shims -------------------------------------------------------------------------
# docker: `ps` lists the Spokes in SHIM_PS (default c1 c2, may be set empty), `inspect`
# names them, `exec` fails for the FIRST Spoke so a stop-on-first-failure bug is caught.
cat > "${WORK}/bin/docker" <<'SHIM'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
print -r -- "docker $*" >> "${SHIM_LOG}"
case "$1" in
    ps)      typeset -a ids=( ${=SHIM_PS-c1 c2} ); (( $#ids )) && print -l -- $ids ;;
    inspect) [[ "$*" == *"-f {{.Name}}"* ]] || exit 0   # no name format, no name
             [[ "$*" == *c1* ]] && print -r -- "/alpha" || print -r -- "/beta" ;;
    exec)    [[ "$2" == c1 ]] && exit 1 || exit 0 ;;
esac
SHIM
cat > "${WORK}/bin/logger" <<'SHIM'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
print -r -- "logger $*" >> "${SHIM_LOG}"
SHIM
chmod +x "${WORK}/bin/docker" "${WORK}/bin/logger"

# --- static rules ------------------------------------------------------------------
test_start "S1 the shebang is the canonical zsh one"
check "S1 shebang" "first line: $(head -n 1 "${HELPER}")" '[[ "$(head -n 1 "${HELPER}")" == "#!/usr/bin/env zsh" ]]'

test_start "S2 the shibboleth line is within the first 20 lines"
check "S2 shibboleth" "line missing" 'head -n 20 "${HELPER}" | grep -qx "typeset _ZSH_PURE=\${(%):-%x}"'

test_start "S3 the ownership tag is on line 2 or 3"
check "S3 tag" "no @armor tag on line 2-3" 'sed -n "2,3p" "${HELPER}" | grep -qE "^# @armor"'

test_start "S4 no foreign shell is named"
check "S4 no sh/bash" "found a foreign shell" '! grep -v "^[[:space:]]*#" "${HELPER}" | grep -nE "(^set -u$|\bbash\b|/bin/sh\b)"'

test_start "S5 no sleep and no poll loop"
check "S5 no sleep" "sleep or loop found" '! grep -v "^[[:space:]]*#" "${HELPER}" | grep -nE "\bsleep\b|\bwhile\b|\buntil\b"'

test_start "S6 zsh accepts the syntax"
check "S6 zsh -n" "syntax error" 'zsh -n "${HELPER}"'

# --- behaviour ---------------------------------------------------------------------
typeset SHIM_LOG="${WORK}/calls.log"
: > "${SHIM_LOG}"
typeset RUN_OUT RUN_RC
RUN_OUT="$(SHIM_LOG="${SHIM_LOG}" PATH="${WORK}/bin:${PATH}" zsh "${HELPER}" 2>&1)"; RUN_RC=$?

test_start "B1 the helper exits 0 even when one Spoke fails"
check "B1 exit 0" "rc=${RUN_RC} out=${RUN_OUT}" '(( RUN_RC == 0 ))'

test_start "B2 only managed Spokes are listed"
check "B2 label filter, one call" "ps calls: $(grep '^docker ps' "${SHIM_LOG}")" '[[ "$(grep -c "^docker ps" "${SHIM_LOG}")" == 1 ]] && grep -q "^docker ps .*label=vde.managed=true" "${SHIM_LOG}"'

test_start "B3 the in-Spoke remap runs once per Spoke"
check "B3 exec c1 once" "exec lines for c1: $(grep -c '^docker exec c1 ' "${SHIM_LOG}")" '[[ "$(grep -c "^docker exec c1 /usr/local/bin/vde-usb-map.zsh$" "${SHIM_LOG}")" == 1 ]]'
check "B3 exec c2 once" "exec lines for c2: $(grep -c '^docker exec c2 ' "${SHIM_LOG}")" '[[ "$(grep -c "^docker exec c2 /usr/local/bin/vde-usb-map.zsh$" "${SHIM_LOG}")" == 1 ]]'

test_start "B4 one log line per Spoke, success and failure (the first Spoke fails, the second is still remapped)"
check "B4 success line once" "log: $(grep '^logger' "${SHIM_LOG}")" '[[ "$(grep -c "^logger -t vde-usb-remap remapped beta$" "${SHIM_LOG}")" == 1 ]]'
check "B4 exactly two log lines" "log: $(grep '^logger' "${SHIM_LOG}")" '[[ "$(grep -c "^logger" "${SHIM_LOG}")" == 2 ]]'
check "B4 failure line once" "log: $(grep '^logger' "${SHIM_LOG}")" '[[ "$(grep -c "^logger -t vde-usb-remap remap FAILED for alpha$" "${SHIM_LOG}")" == 1 ]]'

# --- no managed Spoke: nothing runs, nothing is logged, still exit 0 ------------------
: > "${SHIM_LOG}"
typeset Z_OUT Z_RC
Z_OUT="$(SHIM_PS= SHIM_LOG="${SHIM_LOG}" PATH="${WORK}/bin:${PATH}" zsh "${HELPER}" 2>&1)"; Z_RC=$?
test_start "Z1 with no managed Spoke the helper does nothing and exits 0"
check "Z1 exit 0" "rc=${Z_RC} out=${Z_OUT}" '(( Z_RC == 0 ))'
check "Z1 docker ps ran once" "ps calls: $(grep -c '^docker ps' "${SHIM_LOG}")" '[[ "$(grep -c "^docker ps" "${SHIM_LOG}")" == 1 ]]'
check "Z1 no exec" "exec ran: $(grep '^docker exec' "${SHIM_LOG}")" '! grep -q "^docker exec" "${SHIM_LOG}"'
check "Z1 no log" "log: $(grep '^logger' "${SHIM_LOG}")" '! grep -q "^logger" "${SHIM_LOG}"'

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
