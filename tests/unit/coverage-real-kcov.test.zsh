#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for the REAL kcov (Signet #872): what bin/coverage.zsh relies on, and vde_test_kcov_usable, the probe every suite
# that runs kcov uses to decide whether it can run here.
#
# kcov is not packaged for Ubuntu 24.04: CI builds it from source (.github/scripts/ci-install-kcov.zsh). A suite that needs
# kcov does not run where kcov cannot start, and says so loudly (UNVERIFIED), and exits 0. kcov cannot start inside kcov
# ("Can't start/attach to /usr/bin/zsh", measured), so under the coverage job, which runs every unit suite under kcov, these
# suites skip; they run in the Sovereign Tests job and in the local gate, where kcov is installed.

typeset REPO="${0:A:h:h:h}"
typeset SELF="${0:A}"

typeset TESTS_PASSED=0 TESTS_FAILED=0
typeset -i TEST_NO=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }
check() {
    typeset desc="$1" cond="$2" detail="${3:-}"
    TEST_NO+=1
    test_start "${TEST_NO}: ${desc}"
    if eval "${cond}"; then test_pass "${desc}"; else test_fail "${desc}" "${detail}"; fi
}

if ! vde_test_kcov_usable; then
    print -r -- "[SKIP] UNVERIFIED: kcov cannot start here (not installed, or this suite runs inside kcov), so the real-kcov cases did NOT run (CI builds kcov in .github/scripts/ci-install-kcov.zsh)."
    print -r -- "Passed: 0  Failed: 0  Skipped: all (kcov unusable)"
    exit 0
fi

typeset SCRATCH
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/coverage-real-kcov.XXXXXX") || { echo "mktemp failed"; exit 1; }
SCRATCH="${SCRATCH:A}"
trap 'rm -rf -- "${SCRATCH}"' EXIT
export HOME="${SCRATCH}/home"
mkdir -p "${HOME}"

#-------------------------------------------------------------------------------
# vde_test_kcov_usable: yes where kcov starts, no where it cannot. Inside kcov it must say no WITHOUT starting a nested kcov:
# measured on the CI runner (PR #873), a nested kcov hangs there instead of failing at once as it does on a laptop, and it
# stalled the Sovereign Tests job and the coverage job to their timeouts. kcov marks its children (KCOV_SOLIB_PATH, and an
# LD_PRELOAD of its own), so the helper reads the marker. A kcov that hangs for any other reason is cut off by a timeout.
typeset USABLE_OUTSIDE USABLE_NOKCOV INSIDE_OUT
vde_test_kcov_usable; USABLE_OUTSIDE=$?
print -r -- 'source "${1}/lib/vde-test-env"; vde_test_kcov_usable; print -r -- "RC=$? MARKER=${KCOV_SOLIB_PATH:+set}"' > "${SCRATCH}/probe-inside.zsh"
INSIDE_OUT=$(cd "${SCRATCH}" && timeout 60 kcov '--exclude-pattern=/usr/*' probe-out zsh probe-inside.zsh "${REPO}" 2>&1)
USABLE_NOKCOV=$(PATH="/usr/bin:/bin" zsh -c 'source "'"${REPO}"'/lib/vde-test-env"; PATH=/nonexistent; vde_test_kcov_usable; print $?' 2>/dev/null)
check "vde_test_kcov_usable: kcov starts here, so it says yes (0)" "[[ \${USABLE_OUTSIDE} == 0 ]]" "rc=${USABLE_OUTSIDE}"
check "vde_test_kcov_usable: inside the real kcov it says no (RC=1), and the real kcov marks its child (MARKER=set)" "[[ \"\${INSIDE_OUT}\" == *'RC=1 MARKER=set'* ]]" "printed: ${INSIDE_OUT}"
check "vde_test_kcov_usable: with no kcov on PATH it says no (1)" "[[ \"\${USABLE_NOKCOV}\" == 1 ]]" "printed: ${USABLE_NOKCOV}"

# A kcov that hangs (the CI runner's behaviour when nested), as a PATH shim that logs its call and then waits 15 s
typeset HANG="${SCRATCH}/hang"
mkdir -p "${HANG}"
cat > "${HANG}/kcov" <<'EOF'
#!/usr/bin/env zsh
print -r -- invoked >> "${HANG_LOG}"
zmodload zsh/zselect
zselect -t 1500
exit 0
EOF
chmod +x "${HANG}/kcov"
# run_helper [VAR=value ...]: prints "RC=<status>" from the helper, or nothing when the 10 s limit had to kill it
run_helper() {
    env -u KCOV_SOLIB_PATH PATH="${HANG}:${PATH}" HANG_LOG="${SCRATCH}/hang.log" "$@" timeout 10 zsh -c 'source "${1}/lib/vde-test-env"; vde_test_kcov_usable; print -r -- "RC=$?"' x "${REPO}" 2>/dev/null
}
typeset HANG_MARKER HANG_TIMEOUT
rm -f -- "${SCRATCH}/hang.log"
HANG_MARKER=$(run_helper KCOV_SOLIB_PATH=/x/kcov-solib.pipe)
check "vde_test_kcov_usable: with kcov's marker set it says no at once and never starts kcov" "[[ \"\${HANG_MARKER}\" == RC=1 && ! -e '${SCRATCH}/hang.log' ]]" "printed: ${HANG_MARKER} log: $(cat "${SCRATCH}/hang.log" 2>/dev/null)"
rm -f -- "${SCRATCH}/hang.log"
HANG_TIMEOUT=$(run_helper VDE_KCOV_PROBE_TIMEOUT=2)
check "vde_test_kcov_usable: a kcov that hangs is cut off by VDE_KCOV_PROBE_TIMEOUT and counts as unusable (RC=1)" "[[ \"\${HANG_TIMEOUT}\" == RC=1 && -e '${SCRATCH}/hang.log' ]]" "printed: ${HANG_TIMEOUT}"

# The coverage job runs every unit suite under kcov: this suite, run under the real kcov, must not run its cases
if [[ -z "${VDE_RK_SELFCHECK:-}" ]]; then
    typeset SELF_OUT SELF_RC
    SELF_OUT=$(cd "${SCRATCH}" && VDE_RK_SELFCHECK=1 timeout 120 kcov '--exclude-pattern=/usr/*' self-out zsh "${SELF}" 2>&1)
    SELF_RC=$?
    check "this suite run under the real kcov (as the coverage job runs it) exits 0 and says UNVERIFIED" "[[ \${SELF_RC} == 0 && \"\${SELF_OUT}\" == *UNVERIFIED* ]]" "rc=${SELF_RC} out=${SELF_OUT:0:300}"
fi

#-------------------------------------------------------------------------------
# Direct kcov cases: the tool itself
typeset D="${SCRATCH}/direct"
mkdir -p "${D}"
print -r -- 'print hi-3; exit 3' > "${D}/t3.zsh"
print -r -- 'print hi-0; exit 0' > "${D}/t0.zsh"
print -r -- 'print one; if true; then print two; fi' > "${D}/ta.zsh"
print -r -- 'print alpha; for i in 1 2; do print $i; done' > "${D}/tb.zsh"
typeset RC3 RC0 RA RB RM
( cd "${D}" && kcov '--exclude-pattern=/usr/*' o3 zsh t3.zsh >/dev/null 2>&1 ); RC3=$?
( cd "${D}" && kcov '--exclude-pattern=/usr/*' o0 zsh t0.zsh >/dev/null 2>&1 ); RC0=$?
check "kcov passes the exit status of a failing suite through (3)" "[[ \${RC3} == 3 ]]" "rc=${RC3}"
check "kcov passes the exit status of a passing suite through (0)" "[[ \${RC0} == 0 ]]" "rc=${RC0}"
( cd "${D}" && kcov '--exclude-pattern=/usr/*' oa zsh ta.zsh >/dev/null 2>&1 ) &
typeset PA=$!
( cd "${D}" && kcov '--exclude-pattern=/usr/*' ob zsh tb.zsh >/dev/null 2>&1 ) &
typeset PB=$!
wait ${PA}; RA=$?
wait ${PB}; RB=$?
( cd "${D}" && kcov --merge merged oa ob >/dev/null 2>&1 ); RM=$?
check "two kcov runs at the same time, into separate directories, both succeed" "[[ \${RA} == 0 && \${RB} == 0 ]]" "rc=${RA} rc=${RB}"
check "kcov --merge of the two succeeds and writes merged/index.html" "[[ \${RM} == 0 && -f '${D}/merged/index.html' ]]" "rc=${RM}"

#-------------------------------------------------------------------------------
echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
