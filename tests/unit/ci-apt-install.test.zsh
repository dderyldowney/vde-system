#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The shared wiring-check helpers (wiring_expect_wording): #935.
source "${0:A:h:h}/lib/wiring-check.zsh" || exit 1
zmodload zsh/zselect || exit 1

# Tests for issue #842: CI apt installs run through one script, .github/scripts/ci-apt-install.py, called from a
# `shell: python3 {0}` step. Each attempt runs `sudo timeout -k 15 <seconds> apt-get update <options>` and then
# `sudo timeout -k 15 <seconds> apt-get install -y <options> <packages>`. After a timed-out attempt it runs
# `sudo timeout -k 15 120 dpkg --configure -a` once. The script never deletes anything.
#
# CONTRACT CHANGES (RED first, from the #842 review). Each changed case is rewritten to the new contract, or retired:
#   D1  NO CLEANUP, EVER: the script never runs find, rm, apt-get clean or anything that deletes (a throwaway CI runner
#       gains nothing from it, and it was the incident vector). RETIRED: A6 (failing cleanup is a warning) and G5, G6,
#       G8, G8c (VDE_CI_APT_LISTS_DIR cases). No N case referenced cleanup, so no N case is retired. Pinned by D1
#       (static: the AST of the script names no find/rm/clean/-delete argv element and no delete call), D1-control (the
#       same checker flags a violating fixture), D1b (VDE_CI_APT_LISTS_DIR has NO effect) and D1c (every shim log of
#       every case holds only the wrapped update, install and dpkg calls).
#   D2  PRIVILEGED TIMEOUT: each step runs as `sudo timeout -k 15 <N> apt-get ...` (argv: sudo, timeout, -k, 15, the whole
#       number of seconds, apt-get, then the options and arguments). A1 pins the exact update and install argv. A4: the
#       hang is killed by the real timeout with its process group. D2d pins the defaults: update 60 s, install 300 s, total
#       budget 480 s (the workflow budget; the timeout-minutes lint R5 uses it).
#   D3  AFTER A TIMEOUT: `sudo timeout -k 15 120 dpkg --configure -a` runs exactly once per timed-out attempt, before the
#       next attempt, and never after an ordinary failure or a success. Its failure warns and never fails the run (D3a-c).
#   D4  SIGNALS: SIGTERM or SIGINT to the script stops its running step (its children too), exits 143 or 130 within 5 s,
#       and leaves nothing running.
#   D5  NUMBERS: an integer env value with more than 9 digits (10 digits and 5000 digits) is a usage error: exit 2, a
#       message, no traceback, nothing run.
#   D6  SUMMARY: every attempt prints `ci-apt-install: attempt N/M: ok|failed in X.Xs` (the whole attempt, update and
#       install together); the TIMEOUT step line carries its elapsed seconds (D6a, D6b).
#   D7  LINT: a bootstrap Install step's run body is EXACTLY two lines (the import line, then ONE exit line that calls the
#       script); the raw package-tool rule R1 covers the script line too; one subprocess call only (N19-N21). R5: the
#       budget default is 480 s, so a step needs at least 10 minutes (570 s with the 90 s tail), and a job needs at least
#       5 minutes of headroom over each of its steps (N18); the lint job therefore rises from 10 to 15 minutes.
#
# Cases:
#   A1  success on the first try: update and install -y, each wrapped as sudo timeout -k 15 2 apt-get with the four -o
#       options (install then the packages); only those two calls; exit 0; ok lines and the attempt summary line.
#   A2  install fails twice, then succeeds: exit 0, three attempts, update re-run each attempt.
#   A3  every attempt fails: exit 1, VDE_CI_APT_ATTEMPTS (default 3) attempts, a loud stderr, nothing after the install.
#   A4  a hang: the wrapped step is killed at its timeout (TIMEOUT line, not FAILED (exit 124)), the next attempt
#       succeeds, no fake apt-get (leader or its child) is left running, the whole run under 10 s, a hard 40 s ceiling.
#   A5  usage: no packages, or a name outside ^[a-z0-9][a-z0-9+.:-]*$, exits 2 and nothing runs.
#   A7  packages go to apt-get as separate argv elements, in order (g++, libc6:amd64).
#   A8a-e workflow lint (read as text): R1 no raw package-tool token on any line (the script call included); R2 no
#       bash/sh/dash/ksh shell; R3 the Install dependencies / Install zsh contract (python3 shell, one subprocess call,
#       the run body exactly two lines, the exit line returns the script status); R4 every other Install step starts its
#       run body with `setopt errexit pipefail`; R5 every Install step's timeout-minutes covers the budget (10 minutes)
#       and fits inside its job, with 5 minutes of headroom.
#   A9  docs: bash-exceptions.md has no workflow table row and no paragraph allowing bash in a workflow step.
#   A10 total budget: VDE_CI_APT_TOTAL_BUDGET=3 stops a hanging retry loop with exit 1 within about 6 s, and says so.
#   A11 a bad total budget (0, -1, nan, inf, 1e9, 99999) exits 2 before anything runs.
#   A12 VDE_CI_APT_RETRY_DELAY 1e300 and 1e9 exit 2 (usage, not an OverflowError); 300 (the maximum) is accepted.
#   A13 VDE_CI_APT_ATTEMPTS with a non-ASCII digit (Arabic-Indic three) exits 2.
#   A14 apt-get update carries the same -o options as install (Acquire::Retries, both Timeouts, DPkg::Lock::Timeout).
#   A15 a PATH without sudo exits 1 loudly and says sudo was not found (not "update failed (exit 127)").
#   N0-N21 negative controls: the lint rules flag each violating in-memory workflow text (each mutation must change the
#       text), and the good text is not flagged.
#   G1  outside CI (neither GITHUB_ACTIONS=true nor VDE_CI_APT_ALLOW_LOCAL=1, a clean env) the script exits 2 before
#       running anything: the shim log is empty, stderr says it refuses to run outside CI and names both ways to allow it.
#   G2  GITHUB_ACTIONS=true runs normally: update, install; exit 0.
#   G3  VDE_CI_APT_ALLOW_LOCAL=1 runs normally (the harness sets it for every case above).
#   G4  the values are exact: GITHUB_ACTIONS must be exactly true, VDE_CI_APT_ALLOW_LOCAL exactly 1; false, TRUE, yes, 0,
#       empty (and true for the allow var) are refused (exit 2, nothing ran).
#   G7  negative controls for the G1/G4 refusal checker: it flags an accepted run, a run that ran something, and a bad
#       message, and it passes a clean refusal.
#   D1  static: the script's AST has no argv element find, rm, clean or -delete, and no remove, unlink, rmtree, rmdir,
#       removedirs, system or popen call.
#   D1-control  the same checker flags a violating fixture and passes a clean one.
#   D1b VDE_CI_APT_LISTS_DIR has NO effect: an unsafe value and a .scratch value both run update and install only, exit 0.
#   D1c every shim log of every case holds only the wrapped update, install and dpkg calls (checked last).
#   D2d defaults: update wrapped at 60 s, install at 300 s; the budget default constant is 480 s (no budget env set).
#   D2e the total budget clips each step: with a 20 s budget and 60 s / 300 s step timeouts, the update and install are
#       wrapped at 15 <= N <= 20; after an update that takes about 3 s, the install's N is strictly smaller.
#   D3a after a timed-out attempt: sudo timeout -k 15 120 dpkg --configure -a exactly once, before the next attempt.
#   D3b no dpkg after ordinary failures (exit 100).
#   D3c a failing dpkg warns on stderr and the run still succeeds.
#   D3d the dpkg repair counts against the total budget: skipped under 20 s left, else timeout -k 15 n with n <= the budget
#       left; with the budget spent it is not run and the log says it was skipped for lack of budget.
#   D4  SIGTERM and SIGINT while a step hangs: exit 143 and 130 within 5 s, nothing left running.
#   D5  an integer env value with 10 digits or 5000 digits: exit 2, nothing run, no traceback.
#   D6a failing attempts print a per-attempt failed summary; the ok attempt's summary covers update plus install.
#   D6b the TIMEOUT step line carries its elapsed seconds; the attempt summary says failed.
#
# A1-A15 and D-cases run the script with PATH shims in a scratch directory: a fake sudo that logs its argv as one line
# and execs it (so the real timeout runs the fake apt-get), and a fake apt-get, dpkg and find that never run the real
# tools. Timeouts are tiny so the file stays fast. No sleep: the hung fakes wait with zselect.


typeset ROOT="${0:A:h:h:h}"
cd "${ROOT}" || exit 1

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
test_start() { print -r -- "[TEST] $1"; }
test_pass()  { print -r -- "[PASS] $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -r -- "[FAIL] $1: $2"; (( ++TESTS_FAILED )); }
# report LABEL DETAIL: passes when DETAIL is empty, otherwise fails with DETAIL.
report() { if [[ -n "$2" ]]; then test_fail "$1" "$2"; else test_pass "$1"; fi; }

# The documented total budget default (seconds) and the tail the script needs beyond it (slack for the last attempt
# and its summary). A step's timeout-minutes * 60 must reach their sum (570 s, so 10 minutes).
typeset -i APT_BUDGET_DEFAULT=480
typeset -i APT_TAIL_SECONDS=90
typeset -i APT_MIN_STEP_SECONDS=$(( APT_TAIL_SECONDS + APT_BUDGET_DEFAULT ))

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" || exit 1
[[ -n "${SCRATCH}" ]] || exit 1
typeset SHIM="${SCRATCH}/shim"
typeset SCRIPT="${ROOT}/.github/scripts/ci-apt-install.py"
typeset TAB=$'\t'
typeset APT_OPTS_TXT="-o${TAB}Acquire::Retries=3${TAB}-o${TAB}Acquire::http::Timeout=30${TAB}-o${TAB}Acquire::https::Timeout=30${TAB}-o${TAB}DPkg::Lock::Timeout=60"
# One shim-log line is allowed only as a wrapped update, install or dpkg call (D1, D2, D3).
typeset LOG_RE="^timeout${TAB}-k${TAB}15${TAB}[0-9]+${TAB}(apt-get${TAB}(update|install)(${TAB}.*)?|dpkg${TAB}--configure${TAB}-a|tee${TAB}/[^${TAB}]*/vde-ci-ubuntu-fallback\\.sources)\$"
typeset -a LOG_BAD=()
mkdir -p "${SHIM}"

# ---------------------------------------------------------------------------------------------- the PATH shims
cat > "${SHIM}/sudo" <<'EOF'
#!/usr/bin/env zsh
# Fake sudo: log the argv as one tab-separated line, then exec it (the shim directory is first on PATH, so an exec of
# timeout runs the real timeout, which then runs the fake apt-get or dpkg).
IFS=$'\t'
print -r -- "$*" >> "${FAKE_APT_LOG}"
exec "$@"
EOF
cat > "${SHIM}/apt-get" <<'EOF'
#!/usr/bin/env zsh
# Fake apt-get: never the real one. install behaves per FAKE_INSTALL_MODE (ok | failN | always | hang-once | hang-always).
# update waits FAKE_UPDATE_SECS seconds first when that is set (D2e); unset, it returns at once.
typeset n=0
if [[ "$1" == install ]]; then
    [[ -f "${FAKE_COUNTER}" ]] && n="$(<"${FAKE_COUNTER}")"
    (( n++ ))
    print -r -- "${n}" > "${FAKE_COUNTER}"
fi
case "$1" in
    update)
        if [[ -n "${FAKE_UPDATE_SECS:-}" ]]; then
            zmodload zsh/zselect && zselect -t "$(( FAKE_UPDATE_SECS * 100 ))"
        fi
        exit 0 ;;
    install)
        case "${FAKE_INSTALL_MODE}" in
            failN) (( n <= FAKE_INSTALL_FAILS )) && exit 100; exit 0 ;;
            always) exit 100 ;;
            hang-always)
                # The leader records its pid, then waits 60 s; only a kill of its process group stops it.
                print -r -- "$$" >> "${FAKE_PIDS}"
                zmodload zsh/zselect && zselect -t 6000
                exit 0 ;;
            hang-once)
                if (( n == 1 )); then
                    # The leader records its own pid, then runs a long-waiting child (60 s) in the same process group
                    # and waits for it. Only a kill of the whole group stops the child; a leader-only kill leaves it.
                    print -r -- "$$" >> "${FAKE_PIDS}"
                    zsh -fc 'print -r -- "$$" >> "$FAKE_PIDS"; zmodload zsh/zselect && zselect -t 6000' >/dev/null 2>&1
                fi
                exit 0 ;;
        esac ;;
esac
exit 0
EOF
cat > "${SHIM}/find" <<'EOF'
#!/usr/bin/env zsh
# Fake find: never the real one, and never run by the script (D1). It exists so that an accidental call hits this fake
# and is caught by the D1c log check. Exits with FAKE_FIND_RC.
exit "${FAKE_FIND_RC:-0}"
EOF
cat > "${SHIM}/dpkg" <<'EOF'
#!/usr/bin/env zsh
# Fake dpkg: never the real one. Exits with FAKE_DPKG_RC (default 0); the sudo shim logs the call.
exit "${FAKE_DPKG_RC:-0}"
EOF
cat > "${SHIM}/apt-cache" <<'EOF'
#!/usr/bin/env zsh
# Fake apt-cache (policy only, never the real one). FAKE_CANDIDATE: ok (default) | none | after-fallback (no candidate until
# the fake tee has written the fallback source file) | broken (exits 1 with a message). FAKE_POLICY_HANG=1 waits 30 s first.
main() {
    [[ "$1" == policy ]] || return 0
    shift
    local mode="${FAKE_CANDIDATE:-ok}" has=0 p
    [[ -n "${FAKE_POLICY_HANG:-}" ]] && { zmodload zsh/zselect; zselect -t 3000; }
    if [[ "${mode}" == broken ]]; then print -u2 -r -- "E: the cache is broken"; return 1; fi
    [[ -f "${FAKE_TEE_DIR:-/nonexistent}/vde-ci-ubuntu-fallback.sources" ]] && has=1
    for p in "$@"; do
        print -r -- "${p}:"
        print -r -- "  Installed: (none)"
        if [[ "${mode}" == ok || ( "${mode}" == after-fallback && "${has}" == 1 ) ]]; then
            print -r -- "  Candidate: 5.9-8ubuntu3"
        else
            print -r -- "  Candidate: (none)"
        fi
        print -r -- "  Version table:"
    done
    return 0
}
main "$@"
exit $?
EOF
cat > "${SHIM}/tee" <<'EOF'
#!/usr/bin/env zsh
# Fake tee: never the real one. Writes stdin to FAKE_TEE_DIR/<basename of the argument> and records the argument in
# FAKE_TEE_DIR/targets.txt; the sudo shim logs the call itself. FAKE_TEE_FAIL_ONCE=1 fails the first call (exit 1, nothing
# written); FAKE_TEE_HANG=1 records its pid in FAKE_PIDS and waits 60 s.
main() {
    mkdir -p "${FAKE_TEE_DIR}"
    if [[ -n "${FAKE_TEE_HANG:-}" ]]; then
        print -r -- "$$" >> "${FAKE_PIDS}"
        zmodload zsh/zselect; zselect -t 6000
        return 0
    fi
    if [[ -n "${FAKE_TEE_FAIL_ONCE:-}" && ! -e "${FAKE_TEE_DIR}/failed-once" ]]; then
        : > "${FAKE_TEE_DIR}/failed-once"
        print -u2 -r -- "tee: cannot write: simulated failure"
        return 1
    fi
    cat > "${FAKE_TEE_DIR}/${1:t}"
    print -r -- "$1" >> "${FAKE_TEE_DIR}/targets.txt"
    return 0
}
main "$@"
exit $?
EOF
chmod 755 "${SHIM}/sudo" "${SHIM}/apt-get" "${SHIM}/find" "${SHIM}/dpkg" "${SHIM}/apt-cache" "${SHIM}/tee"

# ---------------------------------------------------------------------------------------------- run and read helpers
typeset RUN_RC RUN_OUT RUN_ERR RUN_LOG RUN_PIDS RUN_SECS
# Per-case overrides, set by the caller and cleared after the run: RUN_ENV (NAME=VALUE words, applied last),
# RUN_PATH (replaces the default PATH), RUN_PY (the python3 that runs the script).
typeset -a RUN_ENV=()
typeset RUN_PATH="" RUN_PY=""
# run_apt DIR MODE FAILS FIND_RC [PACKAGES...]: one run of the script under the shims. Sets RUN_RC, RUN_OUT, RUN_ERR,
# RUN_LOG, RUN_PIDS and RUN_SECS. The environment is cleared and HOME is the case directory.
run_apt() {
    local dir="$1" mode="$2" fails="$3" findrc="$4" t0 t1 py runpath
    shift 4
    py="${RUN_PY:-python3}"
    runpath="${RUN_PATH:-${SHIM}:/usr/local/bin:/usr/bin:/bin}"
    mkdir -p "${dir}"
    rm -rf "${dir}/counter.txt" "${dir}/pids.txt" "${dir}/apt.log" "${dir}/tee"
    : > "${dir}/apt.log"
    RUN_OUT="${dir}/out.txt"; RUN_ERR="${dir}/err.txt"; RUN_LOG="${dir}/apt.log"; RUN_PIDS="${dir}/pids.txt"
    t0="$(vde_test_now)"
    timeout 40 env -i HOME="${dir}" PATH="${runpath}" \
        FAKE_APT_LOG="${RUN_LOG}" FAKE_COUNTER="${dir}/counter.txt" FAKE_PIDS="${RUN_PIDS}" FAKE_TEE_DIR="${dir}/tee" \
        FAKE_INSTALL_MODE="${mode}" FAKE_INSTALL_FAILS="${fails}" FAKE_FIND_RC="${findrc}" FAKE_DPKG_RC=0 \
        VDE_CI_APT_UPDATE_TIMEOUT=2 VDE_CI_APT_INSTALL_TIMEOUT=2 VDE_CI_APT_RETRY_DELAY=0 \
        VDE_CI_APT_ALLOW_LOCAL=1 \
        "${RUN_ENV[@]}" \
        "${py}" .github/scripts/ci-apt-install.py "$@" > "${RUN_OUT}" 2> "${RUN_ERR}"
    RUN_RC=$?
    t1="$(vde_test_now)"
    RUN_SECS=$(( t1 - t0 ))
    check_log "${RUN_LOG}"
}

# run_guard HOMEV DIR [PACKAGES...]: one run in a CLEAN environment (env -i) holding only the shim variables and the
# RUN_XENV words (NAME=VALUE). Nothing is inherited, so GITHUB_ACTIONS and VDE_CI_APT_ALLOW_LOCAL are set only when a
# case puts them in RUN_XENV. HOMEV is the HOME the script sees. Sets RUN_RC, RUN_OUT, RUN_ERR, RUN_LOG, RUN_PIDS.
typeset -a RUN_XENV=()
run_guard() {
    local homev="$1" dir="$2"
    shift 2
    mkdir -p "${dir}"
    rm -f "${dir}/counter.txt" "${dir}/pids.txt" "${dir}/apt.log"
    : > "${dir}/apt.log"
    RUN_OUT="${dir}/out.txt"; RUN_ERR="${dir}/err.txt"; RUN_LOG="${dir}/apt.log"; RUN_PIDS="${dir}/pids.txt"
    timeout 40 env -i HOME="${homev}" PATH="${SHIM}:/usr/local/bin:/usr/bin:/bin" \
        FAKE_APT_LOG="${RUN_LOG}" FAKE_COUNTER="${dir}/counter.txt" FAKE_PIDS="${RUN_PIDS}" \
        FAKE_INSTALL_MODE=ok FAKE_INSTALL_FAILS=0 FAKE_FIND_RC=0 FAKE_DPKG_RC=0 \
        VDE_CI_APT_UPDATE_TIMEOUT=2 VDE_CI_APT_INSTALL_TIMEOUT=2 VDE_CI_APT_RETRY_DELAY=0 \
        "${RUN_XENV[@]}" \
        python3 .github/scripts/ci-apt-install.py "$@" > "${RUN_OUT}" 2> "${RUN_ERR}"
    RUN_RC=$?
    check_log "${RUN_LOG}"
}

# count_in FILE PATTERN: how many lines of FILE match PATTERN (a glob, as in [[ == ]]). Zero if FILE is missing.
count_in() {
    local l n=0
    local -a ll
    [[ -f "$1" ]] || { print -r -- 0; return 0; }
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do [[ "$l" == ${~2} ]] && (( ++n )); done
    print -r -- "$n"
}

# count_re FILE REGEX: how many lines of FILE match the extended regular expression REGEX. Zero if FILE is missing.
count_re() {
    local l n=0
    local -a ll
    [[ -f "$1" ]] || { print -r -- 0; return 0; }
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do [[ "$l" =~ $2 ]] && (( ++n )); done
    print -r -- "$n"
}

# first_match FILE PATTERN: prints the first line of FILE that matches PATTERN (a glob).
first_match() {
    local l
    local -a ll
    [[ -f "$1" ]] || return 1
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do [[ "$l" == ${~2} ]] && { print -r -- "$l"; return 0; }; done
    return 1
}

# secs_in LINE: the seconds of the line's trailing "in X.Xs" (prints nothing when there is none).
secs_in() {
    local re='in ([0-9]+\.[0-9]+)s$'
    if [[ "$1" =~ $re ]]; then print -r -- "${match[1]}"; fi
}

# call_kinds FILE: the kinds of the logged calls, in order, comma-separated (update, install, dpkg, other).
call_kinds() {
    local l k
    local -a ll out
    [[ -f "$1" ]] || { print -r -- ""; return 0; }
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do
        [[ -z "$l" ]] && continue
        k=other
        [[ "$l" == *"${TAB}apt-get${TAB}update"* ]] && k=update
        [[ "$l" == *"${TAB}apt-get${TAB}install"* ]] && k=install
        [[ "$l" == *"${TAB}dpkg${TAB}--configure"* ]] && k=dpkg
        [[ "$l" == *"${TAB}tee${TAB}"* ]] && k=tee
        out+=("$k")
    done
    print -r -- "${(j:,:)out}"
}

# check_log FILE: records in LOG_BAD every non-empty line that is not a wrapped update, install or dpkg call (D1c).
check_log() {
    local l
    local -a ll
    [[ -f "$1" ]] || return 0
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do
        [[ -z "$l" ]] && continue
        [[ "$l" =~ $LOG_RE ]] || LOG_BAD+=("$1: [${l}]")
    done
    return 0
}

# pid_running PID: true when /proc/PID exists and is not a zombie (a reaped-or-not zombie has already exited).
pid_running() {
    local st
    [[ -r "/proc/$1/stat" ]] || return 1
    st="$(<"/proc/$1/stat")" || return 1
    [[ "${st}" == *") Z "* ]] && return 1
    return 0
}

# alive_pids FILE: how many of the pids listed in FILE are still running.
alive_pids() {
    local p n=0
    local -a ps
    [[ -f "$1" ]] || { print -r -- 0; return 0; }
    ps=("${(@f)$(<"$1")}")
    for p in "${ps[@]}"; do [[ -n "$p" ]] && pid_running "$p" && (( ++n )); done
    print -r -- "$n"
}

# kill_recorded FILE: best-effort SIGKILL of every pid in FILE that is still running (test cleanup only).
kill_recorded() {
    local p
    local -a ps
    [[ -f "$1" ]] || return 0
    ps=("${(@f)$(<"$1")}")
    for p in "${ps[@]}"; do [[ -n "$p" ]] && pid_running "$p" && kill -9 "$p" 2>/dev/null; done
    return 0
}

# ---------------------------------------------------------------------------------------------- A1-A7: the script under shims
test_start "A1 success on the first try: update and install -y, each wrapped as sudo timeout -k 15 2 apt-get with the four -o options (install then the packages); only those two calls; exit 0; ok lines; attempt summary"
typeset -a why=()
run_apt "${SCRATCH}/A1" ok 0 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
[[ "$(first_match "${RUN_LOG}" "*apt-get${TAB}update*")" == "timeout${TAB}-k${TAB}15${TAB}2${TAB}apt-get${TAB}update${TAB}${APT_OPTS_TXT}" ]] \
    || why+=("update argv is not sudo timeout -k 15 2 apt-get update with the four options")
[[ "$(first_match "${RUN_LOG}" "*apt-get${TAB}install*")" == "timeout${TAB}-k${TAB}15${TAB}2${TAB}apt-get${TAB}install${TAB}-y${TAB}${APT_OPTS_TXT}${TAB}zsh${TAB}jq" ]] \
    || why+=("install argv is not sudo timeout -k 15 2 apt-get install -y with the four options then the packages")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: update ok*") == 1 )) || why+=("no single update ok line")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: install ok*") == 1 )) || why+=("no single install ok line")
(( $(count_re "${RUN_OUT}" '^ci-apt-install: attempt 1/3: ok in [0-9]+\.[0-9]+s$') == 1 )) || why+=("no single attempt 1/3 ok summary line")
report "A1 success on the first try (exact wrapped argv for update and install, only those calls, ok lines, summary)" "${(j:; :)why}"

test_start "A2 install fails twice then succeeds: exit 0, three attempts, update re-run each attempt"
why=()
run_apt "${SCRATCH}/A2" failN 2 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,update,install,update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
(( $(count_in "${RUN_OUT}" "*FAILED \(exit 100\)*") == 2 )) || why+=("expected two FAILED (exit 100) lines")
(( $(count_in "${RUN_OUT}" "*attempt 3/3: install ok*") == 1 )) || why+=("no attempt 3/3 install ok line")
report "A2 install fails twice, then succeeds" "${(j:; :)why}"

test_start "A3 every attempt fails: exit 1, VDE_CI_APT_ATTEMPTS (default 3) attempts, stderr names the step and exit status, nothing after"
why=()
run_apt "${SCRATCH}/A3" always 0 0 zsh jq
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,update,install,update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
typeset a3_err="$(<"${RUN_ERR}")"
[[ "${a3_err}" == *install* && "${a3_err}" == *100* ]] || why+=("stderr does not name install and exit 100")
report "A3 every attempt fails" "${(j:; :)why}"

test_start "A4 a hang: the wrapped step killed at its timeout (TIMEOUT line, not FAILED (exit 124)), the next attempt succeeds, no fake apt-get left, under 10 s"
why=()
run_apt "${SCRATCH}/A4" hang-once 0 0 zsh jq
(( RUN_RC != 124 )) || why+=("hard ceiling hit: the script hung past 40 s (exit 124)")
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
(( RUN_SECS < 10 )) || why+=("the whole run took ${RUN_SECS} s, not under 10 s")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: install TIMEOUT*") == 1 )) || why+=("no attempt 1/3 install TIMEOUT line")
(( $(count_in "${RUN_OUT}" "*FAILED \(exit 124\)*") == 0 )) || why+=("the timed-out step was logged as FAILED (exit 124)")
(( $(count_in "${RUN_OUT}" "*attempt 2/3: install ok*") == 1 )) || why+=("no attempt 2/3 install ok line")
(( $(count_in "${RUN_PIDS}" "[0-9]*") >= 2 )) || why+=("leader and child pids not both recorded: the case is vacuous")
(( $(alive_pids "${RUN_PIDS}") == 0 )) || why+=("a fake apt-get (leader or its child) is still running after the run")
report "A4 a hang is killed at its timeout (whole group) and retried, under 10 s" "${(j:; :)why}"
kill_recorded "${RUN_PIDS}"

test_start "A5 usage: no packages, or a name outside the pattern, exits 2 before anything runs"
why=()
[[ -f "${SCRIPT}" ]] || why+=("script missing: ${SCRIPT}")
run_apt "${SCRATCH}/A5-none" ok 0 0
(( RUN_RC == 2 )) || why+=("no packages: exit ${RUN_RC}")
[[ ! -s "${RUN_LOG}" ]] || why+=("no packages: something ran")
typeset -i i5=0
typeset bad
for bad in "a b" 'x;y' '$(id)' "-oFoo" "UPPER"; do
    (( ++i5 ))
    run_apt "${SCRATCH}/A5-${i5}" ok 0 0 "${bad}"
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}")
    [[ ! -s "${RUN_LOG}" ]] || why+=("[${bad}] something ran")
done
report "A5 usage errors exit 2 and run nothing" "${(j:; :)why}"

test_start "A7 packages go to apt-get as separate argv elements, in order (g++, libc6:amd64)"
why=()
run_apt "${SCRATCH}/A7" ok 0 0 'g++' 'libc6:amd64'
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
typeset a7_inst="$(first_match "${RUN_LOG}" "*apt-get${TAB}install*")"
[[ "${a7_inst}" == *"${TAB}g++${TAB}libc6:amd64" ]] || why+=("install line [${a7_inst}] does not end with the two packages in order")
report "A7 packages are separate argv elements, in order" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- A8: workflow lint (text)
typeset -a lint_viol lint_steps
# lint_workflow LABEL TEXT: appends findings to lint_viol and each Install dependencies / Install zsh step to lint_steps.
#   R1  a raw package-tool token (apt-get, apt install/update/upgrade, apt-cache, dpkg -i, dpkg --install) on ANY line,
#       the script call line included (D7).
#   R2  a shell: bash, sh, dash or ksh.
#   R3  Install dependencies / Install zsh: shell python3 {0}; the run body is exactly two lines (the import, then one
#       exit line); one subprocess call; the exit line is `sys.exit(subprocess.run([...ci-apt-install.py...]).returncode)`
#       with zsh as a list element; no shell=True, no os.system or os.popen, no string command.
#   R4  every other Install step: the first non-comment line of its run body is `setopt errexit pipefail`.
#   R5  every Install step: timeout-minutes present, * 60 >= the script budget (APT_MIN_STEP_SECONDS), and <= its job's
#       timeout-minutes, which must leave at least 5 minutes of headroom (the job must have one).
# The lint message tails. Each is defined ONCE here: lint_workflow prints it and the neg_check pin builds its needle from the
# same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_needs_timeout() { print -r -- "needs timeout-minutes"; }
diag_below_budget() { print -r -- "is below the budget minimum"; }
diag_no_script_call() { print -r -- "has no script call"; }
diag_no_zsh_element() { print -r -- "does not pass zsh as a list element"; }
diag_shell_true() { print -r -- "uses shell=True"; }
diag_string_command() { print -r -- "passes a string command"; }
diag_no_exit_status() { print -r -- "does not exit with the script status"; }
lint_workflow() {
    local label="$1" k i e ind nm shellv hasto stepto r v tok job bline bk t lead runall tl ln exact nexit
    local curjob="" ignored
    local -a ll jobof bodyl sp
    local -A jobto
    ll=("${(@f)2}")
    local n=${#ll}
    # Pass 1: the job each line belongs to, and each job's own timeout-minutes (4-space key under the job header).
    for (( i = 1; i <= n; i++ )); do
        if [[ "${ll[i]}" =~ '^  ([A-Za-z_][A-Za-z0-9_-]*):[[:space:]]*$' ]]; then curjob="${match[1]}"; fi
        jobof[i]="${curjob}"
        if [[ -n "${curjob}" && "${ll[i]}" =~ '^    timeout-minutes:[[:space:]]*([0-9]+)[[:space:]]*$' ]]; then
            jobto[${curjob}]="${match[1]}"
        fi
    done
    # Pass 2: R1 and R2, line by line. R1 applies to every line, the script call included (D7).
    for (( i = 1; i <= n; i++ )); do
        for tok in "apt-get" "apt install" "apt update" "apt upgrade" "apt-cache" "dpkg -i" "dpkg --install"; do
            if [[ "${ll[i]}" == *"${tok}"* ]]; then
                lint_viol+=("R1 ${label}:${i} raw package-tool token \"${tok}\"")
                break
            fi
        done
        if [[ "${ll[i]}" =~ '^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*(.*)$' ]]; then
            v="${match[2]}"
            if [[ "$v" =~ '(^|[^A-Za-z])(bash|sh|dash|ksh)([^A-Za-z]|$)' ]]; then
                lint_viol+=("R2 ${label}:${i} shell: ${v}")
            fi
        fi
    done
    # Pass 3: the steps. Only steps named Install* are judged.
    for (( i = 1; i <= n; i++ )); do
        [[ "${ll[i]}" =~ '^([[:space:]]*)-[[:space:]]+name:[[:space:]]*(.*)$' ]] || continue
        ind=${#match[1]}
        nm="${match[2]}"
        [[ "$nm" =~ '^(.*[^[:space:]])[[:space:]]*$' ]] && nm="${match[1]}"
        [[ "$nm" == Install* ]] || continue
        e=$(( i + 1 ))
        while (( e <= n )); do
            if [[ -n "${ll[e]//[[:space:]]/}" ]]; then
                lead="${ll[e]%%[! ]*}"
                (( ${#lead} <= ind )) && break
            fi
            (( e += 1 ))
        done
        shellv=""; hasto=0; stepto=0; r=0
        for (( k = i; k < e; k++ )); do
            if [[ "${ll[k]}" =~ '^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*(.*)$' ]]; then shellv="${match[2]}"; fi
            if [[ "${ll[k]}" =~ '^[[:space:]]*timeout-minutes:[[:space:]]*([0-9]+)' ]]; then
                hasto=1; stepto="${match[1]}"
            fi
            if (( ! r )) && [[ "${ll[k]}" =~ '^[[:space:]]*(-[[:space:]]+)?run:' ]]; then r=$k; fi
        done

        # R5: budget, job timeout and headroom.
        job="${jobof[i]}"
        if (( ! hasto )); then
            lint_viol+=("R5 ${label}:${i} \"${nm}\" $(diag_needs_timeout)")
        else
            if [[ -z "${jobto[${job}]-}" ]]; then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" job \"${job}\" has no timeout-minutes")
            elif (( stepto > ${jobto[${job}]} )); then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" timeout-minutes ${stepto} exceeds its job's ${jobto[${job}]}")
            elif (( ${jobto[${job}]} - stepto < 5 )); then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" job timeout-minutes ${jobto[${job}]} leaves less than 5 minutes of headroom over this step's ${stepto}")
            fi
            if (( stepto * 60 < APT_MIN_STEP_SECONDS )); then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" timeout-minutes ${stepto} $(diag_below_budget) of $(( (APT_MIN_STEP_SECONDS + 59) / 60 )) minutes")
            fi
        fi

        # R4: a non-python3 Install step must open its run body with exactly `setopt errexit pipefail`.
        if [[ "${shellv}" != "python3 {0}" ]]; then
            bline=""
            if (( r )); then
                if [[ "${ll[r]}" =~ '^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*(.*)$' ]]; then
                    v="${match[2]}"
                    if [[ "$v" == "|" || -z "$v" ]]; then
                        for (( bk = r + 1; bk < e; bk++ )); do
                            t="${ll[bk]}"
                            [[ "$t" =~ '^[[:space:]]*$' || "$t" =~ '^[[:space:]]*#' ]] && continue
                            bline="$t"
                            break
                        done
                    else
                        bline="$v"
                    fi
                fi
            fi
            [[ "$bline" =~ '^[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]] && bline="${match[1]}"
            [[ "$bline" == "setopt errexit pipefail" ]] || \
                lint_viol+=("R4 ${label}:${i} \"${nm}\" first run line must be setopt errexit pipefail (got: ${bline:-none})")
        fi

        # R3: the two python3 bootstrap steps.
        [[ "$nm" == "Install dependencies" || "$nm" == "Install zsh" ]] || continue
        lint_steps+=("${label}:${i} ${nm}")
        [[ "$shellv" == "python3 {0}" ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" needs shell: python3 {0} (got: ${shellv:-none})")
        if (( ! r )); then
            lint_viol+=("R3 ${label}:${i} \"${nm}\" has no run: line")
            continue
        fi
        # The step is `shell: python3 {0}`, so its run: body is Python source, not a shell line.
        runall="${(j: :)ll[r,e-1]}"
        [[ "$runall" =~ 'subprocess\.run\(\[[^]]*ci-apt-install\.py[^]]*\]' ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" $(diag_no_script_call)")
        [[ "$runall" =~ 'ci-apt-install\.py"[[:space:]]*,[[:space:]]*"zsh"' ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" $(diag_no_zsh_element)")
        [[ "$runall" == *shell=True* ]] && lint_viol+=("R3 ${label}:${i} \"${nm}\" $(diag_shell_true)")
        [[ "$runall" == *os.system* || "$runall" == *os.popen* ]] && lint_viol+=("R3 ${label}:${i} \"${nm}\" uses os.system or os.popen")
        if [[ "$runall" == *"subprocess.run("* ]]; then
            tl="${runall#*subprocess.run\(}"
            tl="${tl##[[:space:]]#}"
            [[ "$tl" == \[* ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" $(diag_string_command) to subprocess.run")
        fi
        # One subprocess call in the whole body (the import line names the module without a dot).
        sp=("${(@s:subprocess.:)runall}")
        (( ${#sp} - 1 == 1 )) || lint_viol+=("R3 ${label}:${i} \"${nm}\" has ${#sp} minus one subprocess calls: a second subprocess call is not allowed")
        # The body is exactly two lines: the import, then the one exit line (no extra statement).
        bodyl=()
        for (( k = r + 1; k < e; k++ )); do
            ln="${ll[k]}"
            [[ "$ln" =~ '^[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]] && ln="${match[1]}"
            [[ -n "$ln" ]] && bodyl+=("$ln")
        done
        (( ${#bodyl} == 2 )) || lint_viol+=("R3 ${label}:${i} \"${nm}\" run body must be exactly two lines (the import, then the one exit line): ${#bodyl} found, an extra statement or a missing line")
        (( ${#bodyl} >= 1 )) && [[ "${bodyl[1]}" == "import subprocess, sys" ]] || \
            lint_viol+=("R3 ${label}:${i} \"${nm}\" first body line must be: import subprocess, sys")
        # Exactly one exit line, the call's returncode, and no other sys.exit.
        exact=0; nexit=0
        for (( k = r; k < e; k++ )); do
            ln="${ll[k]}"
            [[ "$ln" =~ '^[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]] && ln="${match[1]}"
            [[ "$ln" == *"sys.exit("* ]] && (( ++nexit ))
            [[ "$ln" =~ '^sys\.exit\(subprocess\.run\(\[[^]]*ci-apt-install\.py[^]]*\]\)\.returncode\)$' ]] && (( ++exact ))
        done
        (( exact == 1 && nexit == 1 )) || lint_viol+=("R3 ${label}:${i} \"${nm}\" $(diag_no_exit_status): need exactly one sys.exit(subprocess.run([... ci-apt-install.py ...]).returncode) and no other sys.exit")
    done
}

# lint_pick PREFIX: prints the lint_viol entries that start with PREFIX, one per line.
lint_pick() {
    local v
    for v in "${lint_viol[@]}"; do [[ "$v" == ${1}* ]] && print -r -- "$v"; done
}

lint_viol=(); lint_steps=()
typeset wf
for wf in "${ROOT}"/.github/workflows/*.yml(N); do
    lint_workflow "${wf:t}" "$(<"${wf}")"
done

typeset r1 r2 r3 r4 r5
r1="$(lint_pick R1)"; r2="$(lint_pick R2)"; r3="$(lint_pick R3)"; r4="$(lint_pick R4)"; r5="$(lint_pick R5)"

test_start "A8a no workflow line uses a raw package-tool token (apt-get, apt install/update/upgrade, apt-cache, dpkg -i/--install), the script call line included"
report "A8a no raw package-tool token outside the script call" "${r1//$'\n'/; }"

test_start "A8b no workflow step uses shell: bash, sh, dash or ksh"
report "A8b no workflow step uses shell: bash, sh, dash or ksh" "${r2//$'\n'/; }"

test_start "A8c every Install dependencies / Install zsh step: shell python3 {0}, one subprocess call, a two-line body, one exact exit line for the script status"
typeset a8c="${r3//$'\n'/; }"
(( ${#lint_steps} >= 1 )) || a8c="${a8c}; no Install step found (vacuous)"
report "A8c every bootstrap Install step calls the script and exits with its status (${#lint_steps} steps found in the files)" "${a8c}"

test_start "A8d every other Install step (not python3) opens its run body with setopt errexit pipefail (R4)"
report "A8d every non-python3 Install step has setopt errexit pipefail first (R4)" "${r4//$'\n'/; }"

test_start "A8e every Install step: timeout-minutes covers the script budget (10 minutes) and fits inside its job with 5 minutes of headroom (R5)"
report "A8e every Install step fits the budget and its job (R5)" "${r5//$'\n'/; }"

# N: negative controls on in-memory workflow text. Each mutation must change the text, and the lint must flag it.
typeset -a WF_GOOD=(
    "jobs:"
    "  lint:"
    "    runs-on: ubuntu-latest"
    "    timeout-minutes: 20"
    "    steps:"
    "      - uses: actions/checkout@v4"
    "      - name: Install dependencies"
    "        shell: python3 {0}"
    "        timeout-minutes: 10"
    "        run: |"
    "          import subprocess, sys"
    '          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]).returncode)'
    "      - name: Run lint"
    "        shell: zsh {0}"
    "        run: make lint"
)

# neg_check LABEL TEXT WANT: TEXT must differ from the good text (expect_changed), the lint must report WANT in it.
neg_check() {
    local label="$1" text="$2" want="$3" v hit=0
    if [[ "${text}" == "${(F)WF_GOOD}" ]]; then
        test_fail "${label}" "vacuous control: the mutation did not change the text"
        return 0
    fi
    lint_viol=(); lint_steps=()
    lint_workflow "ctl" "${text}"
    for v in "${lint_viol[@]}"; do [[ "$v" == *"${want}"* ]] && hit=1; done
    if (( hit )); then test_pass "${label}"; else test_fail "${label}" "the lint did not report '${want}'"; fi
}

# neg_clean LABEL TEXT WANT_ABSENT: TEXT must differ from the good text, and the lint must NOT report WANT_ABSENT in it.
neg_clean() {
    local label="$1" text="$2" absent="$3" v hit=0
    if [[ "${text}" == "${(F)WF_GOOD}" ]]; then
        test_fail "${label}" "vacuous control: the text is unchanged"
        return 0
    fi
    lint_viol=(); lint_steps=()
    lint_workflow "ctl" "${text}"
    for v in "${lint_viol[@]}"; do [[ "$v" == *"${absent}"* ]] && hit=1; done
    if (( hit )); then test_fail "${label}" "the lint reported '${absent}' on a text that should pass"; else test_pass "${label}"; fi
}

test_start "N0 baseline: the good in-memory workflow is not flagged and has one Install step"
lint_viol=(); lint_steps=()
lint_workflow "ctl" "${(F)WF_GOOD}"
report "N0 baseline: the good in-memory workflow is not flagged" "${(j:; :)lint_viol}"
(( ${#lint_steps} == 1 )) || test_fail "N0 baseline step count" "expected 1 Install step, got ${#lint_steps}"

typeset -a wf_n
typeset -i kn
test_start "N1 a raw apt-get line in an Install step is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["sudo", "apt-get", "install", "-y", "zsh", "jq"]).returncode)'
neg_check "N1 a raw apt-get line is flagged (R1)" "${(F)wf_n}" "R1"

test_start "N2 a shell: bash Install step is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*shell: python3*]}
wf_n[kn]="        shell: bash"
neg_check "N2 shell: bash is flagged (R2)" "${(F)wf_n}" "R2"

test_start "N3 an Install step with no timeout-minutes is flagged"
wf_n=("${(@)WF_GOOD:#        timeout-minutes:*}")
neg_check "N3 a missing step timeout-minutes is flagged (R5)" "${(F)wf_n}" "$(diag_needs_timeout)"

test_start "N4 an Install step that does not call the script is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["echo", "zsh", "jq"]).returncode)'
neg_check "N4 a missing script call is flagged (R3)" "${(F)wf_n}" "$(diag_no_script_call)"

test_start "N5 an Install step with shell=True is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"], shell=True).returncode)'
neg_check "N5 shell=True is flagged (R3)" "${(F)wf_n}" "$(diag_shell_true)"

test_start "N6 an Install step that passes a string command to subprocess.run is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run("python3 .github/scripts/ci-apt-install.py zsh", check=True).returncode)'
neg_check "N6 a string command is flagged (R3)" "${(F)wf_n}" "$(diag_string_command)"

test_start "N7 an Install step whose script call omits the zsh element is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "jq"]).returncode)'
neg_check "N7 a missing zsh element is flagged (R3)" "${(F)wf_n}" "$(diag_no_zsh_element)"

test_start "N8 an Install step that does not exit with the script status is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"])'
neg_check "N8 a missing exit status is flagged (R3)" "${(F)wf_n}" "$(diag_no_exit_status)"

test_start "N9 sys.exit(0) after the script call (the status swallowed) is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]=$'          subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"])\n          sys.exit(0)'
neg_check "N9 sys.exit(0) after the call is flagged (R3)" "${(F)wf_n}" "$(diag_no_exit_status)"

test_start "N10 a missing .returncode on the exit line is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]))'
neg_check "N10 a missing .returncode is flagged (R3)" "${(F)wf_n}" "$(diag_no_exit_status)"

test_start "N11 check=False on the script call is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"], check=False).returncode)'
neg_check "N11 check=False is flagged (R3)" "${(F)wf_n}" "$(diag_no_exit_status)"

test_start "N12 each raw package-tool token in a run line is flagged (R1): apt install, apt update, apt upgrade, apt-cache, dpkg -i, dpkg --install"
typeset -a r1_cmds=("apt install -y jq" "apt update" "apt upgrade" "apt-cache policy jq" "dpkg -i x.deb" "dpkg --install x.deb")
typeset cmd
for cmd in "${r1_cmds[@]}"; do
    wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*run: make lint]}
    wf_n[kn]="        run: sudo ${cmd}"
    neg_check "N12 raw '${cmd}' in a run line is flagged (R1)" "${(F)wf_n}" "R1"
done

test_start "N13 a non-python3 Install step without setopt errexit pipefail is flagged (R4)"
wf_n=("${WF_GOOD[@]}" "      - name: Install lint tools" "        shell: zsh {0}" "        timeout-minutes: 10" "        run: |" "          make tools")
neg_check "N13 an Install zsh step without setopt is flagged (R4)" "${(F)wf_n}" "R4"

test_start "N14 the same step with setopt errexit pipefail (after a comment and a blank line) is not flagged (R4)"
wf_n=("${WF_GOOD[@]}" "      - name: Install lint tools" "        shell: zsh {0}" "        timeout-minutes: 10" "        run: |" "          # tools" "" "          setopt errexit pipefail" "          make tools")
neg_clean "N14 setopt first (after comments) passes R4" "${(F)wf_n}" "R4"

test_start "N15 a step timeout-minutes too small for the budget is flagged (R5)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)        timeout-minutes:*]}
wf_n[kn]="        timeout-minutes: 8"
neg_check "N15 timeout-minutes 8 is flagged (R5)" "${(F)wf_n}" "$(diag_below_budget)"

test_start "N16 a step timeout-minutes larger than its job's is flagged (R5)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)    timeout-minutes:*]}
wf_n[kn]="    timeout-minutes: 5"
neg_check "N16 a step larger than its job is flagged (R5)" "${(F)wf_n}" "exceeds its job"

test_start "N17 a job with no timeout-minutes is flagged (R5)"
wf_n=("${(@)WF_GOOD:#    timeout-minutes:*}")
neg_check "N17 a job without timeout-minutes is flagged (R5)" "${(F)wf_n}" "has no timeout-minutes"

test_start "N18 a job with less than 5 minutes of headroom over its step (job 12, step 10) is flagged (R5)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)    timeout-minutes:*]}
wf_n[kn]="    timeout-minutes: 12"
neg_check "N18 a job with 2 minutes of headroom is flagged (R5)" "${(F)wf_n}" "leaves less than 5 minutes of headroom"

test_start "N19 a raw apt-get on the script's own line is flagged (R1 covers the script line too, D7)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]).returncode)  # apt-get install -y x'
neg_check "N19 a raw apt-get on the script line is flagged (R1)" "${(F)wf_n}" "R1"

test_start "N20 a second subprocess call in a bootstrap step is flagged (D7)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]=$'          subprocess.run(["echo", "zsh"])\n          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]).returncode)'
neg_check "N20 a second subprocess call is flagged (R3)" "${(F)wf_n}" "second subprocess call"

test_start "N21 an extra statement after the exit line in a bootstrap step is flagged (D7)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]=$'          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]).returncode)\n          print("done")'
neg_check "N21 an extra statement is flagged (R3)" "${(F)wf_n}" "extra statement"

# ---------------------------------------------------------------------------------------------- A9: docs
typeset DOC="${ROOT}/docs/governance/bash-exceptions.md"
typeset -i rows=0 para=0
typeset l
typeset -a dl
while IFS= read -r l; do dl+=("$l"); done < "${DOC}"
for l in "${dl[@]}"; do
    [[ "$l" =~ '^\| `\.github/workflows/' ]] && (( ++rows ))
    [[ "$l" != '|'* && "$l" == *'.github/workflows/'* && "$l" == *'may use bash'* ]] && (( ++para ))
done

test_start "A9a bash-exceptions.md has no table row that names a workflow file"
typeset a9a_detail=""; (( rows == 0 )) || a9a_detail="${rows} row(s) name a .github/workflows/ file"
report "A9a no workflow table row in bash-exceptions.md (${rows} found)" "${a9a_detail}"

test_start "A9b the CI-bootstrap paragraph no longer says a workflow step may use bash"
typeset a9b_detail=""; (( para == 0 )) || a9b_detail="${para} paragraph line(s) still allow bash in a workflow step"
report "A9b no paragraph lets a workflow step use bash" "${a9b_detail}"

# ---------------------------------------------------------------------------------------------- A10-A15: the script's budget and validation
test_start "A10 total budget: VDE_CI_APT_TOTAL_BUDGET=3 stops a hanging retry loop with exit 1 within about 6 s, and says the budget was exhausted"
why=()
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=3 VDE_CI_APT_ATTEMPTS=5)
run_apt "${SCRATCH}/A10" hang-always 0 0 zsh jq
RUN_ENV=()
(( RUN_RC != 124 )) || why+=("hard ceiling hit: the script ran past 40 s (exit 124)")
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
(( RUN_SECS <= 7 )) || why+=("the run took ${RUN_SECS} s, want about 6 s")
typeset a10_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
a10_all="${(L)a10_all}"
[[ "$a10_all" == *budget* && "$a10_all" == *exhaust* ]] || why+=("no line says the budget was exhausted")
report "A10 the total budget stops the retries (exit 1, about 6 s, budget exhausted)" "${(j:; :)why}"

test_start "A11 a bad total budget (0, -1, nan, inf, 1e9, 99999) exits 2 before anything runs"
why=()
for bad in 0 -1 nan inf 1e9 99999; do
    RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET="${bad}")
    run_apt "${SCRATCH}/A11-${bad}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}, want 2")
    [[ ! -s "${RUN_LOG}" ]] || why+=("[${bad}] something ran")
done
report "A11 a bad total budget is a usage error (exit 2, nothing run)" "${(j:; :)why}"

test_start "A12 VDE_CI_APT_RETRY_DELAY 1e300 and 1e9 exit 2 (usage, not a traceback); 300 (the maximum) is accepted"
why=()
for bad in 1e300 1e9; do
    RUN_ENV=(VDE_CI_APT_RETRY_DELAY="${bad}")
    run_apt "${SCRATCH}/A12-${bad}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}, want 2")
    [[ "$(<"${RUN_ERR}")" != *Traceback* ]] || why+=("[${bad}] a Python traceback was printed")
done
RUN_ENV=(VDE_CI_APT_RETRY_DELAY=300)
run_apt "${SCRATCH}/A12-300" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 0 )) || why+=("the maximum 300 was refused: exit ${RUN_RC}")
report "A12 an out-of-range retry delay is a usage error (300 accepted)" "${(j:; :)why}"

test_start "A13 VDE_CI_APT_ATTEMPTS with a non-ASCII digit (Arabic-Indic three) exits 2 before anything runs"
why=()
RUN_ENV=(VDE_CI_APT_ATTEMPTS='٣')
run_apt "${SCRATCH}/A13" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 2 )) || why+=("exit ${RUN_RC}, want 2")
[[ ! -s "${RUN_LOG}" ]] || why+=("something ran")
report "A13 a non-ASCII digit in VDE_CI_APT_ATTEMPTS is a usage error" "${(j:; :)why}"

test_start "A14 apt-get update carries the -o options: Acquire::Retries=3, Acquire::http/https::Timeout=30, DPkg::Lock::Timeout=60"
why=()
run_apt "${SCRATCH}/A14" ok 0 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
typeset a14_upd="$(first_match "${RUN_LOG}" "*apt-get${TAB}update*")"
[[ -n "$a14_upd" ]] || why+=("no apt-get update call logged")
typeset o
for o in "Acquire::Retries=3" "Acquire::http::Timeout=30" "Acquire::https::Timeout=30" "DPkg::Lock::Timeout=60"; do
    [[ "$a14_upd" == *"-o${TAB}${o}"* ]] || why+=("update lacks -o ${o}")
done
report "A14 apt-get update carries the four -o options" "${(j:; :)why}"

test_start "A15 a PATH without sudo exits 1 loudly and says sudo was not found (not 'update failed (exit 127)')"
why=()
mkdir -p "${SCRATCH}/A15-nosudo"
RUN_PATH="${SCRATCH}/A15-nosudo"
RUN_PY="$(python3 -c 'import sys; print(sys.executable)')"
run_apt "${SCRATCH}/A15" ok 0 0 zsh jq
RUN_PATH=""; RUN_PY=""
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
typeset a15_err="$(<"${RUN_ERR}")"
a15_err="${(L)a15_err}"
[[ "$a15_err" == *sudo* && "$a15_err" == *"not found"* ]] || why+=("stderr does not say sudo was not found")
[[ "$a15_err" != *"exit 127"* ]] || why+=("stderr reports exit 127 instead of the missing sudo")
[[ ! -s "${RUN_LOG}" ]] || why+=("something ran")
report "A15 a missing sudo fails loudly and names sudo" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- D1-D6: the new contract
typeset D1_CHECK='import ast, sys
src = open(sys.argv[1], encoding="utf-8").read()
BAD_ARGV = {"find", "rm", "clean", "rmtree"}
BAD_CALLS = {"remove", "unlink", "rmtree", "rmdir", "removedirs", "system", "popen"}
hits = []
for node in ast.walk(ast.parse(src)):
    if isinstance(node, (ast.List, ast.Tuple)):
        for el in node.elts:
            if isinstance(el, ast.Constant) and isinstance(el.value, str):
                if el.value in BAD_ARGV or el.value.startswith("rm ") or "-delete" in el.value:
                    hits.append("argv " + repr(el.value))
    if isinstance(node, ast.Call):
        f = node.func
        name = f.attr if isinstance(f, ast.Attribute) else getattr(f, "id", "")
        if name in BAD_CALLS:
            hits.append("call " + name)
print("\n".join(hits))
'

test_start "D1 static: the script never runs find, rm, apt-get clean or any deletion (AST: no argv element find/rm/clean/-delete, no remove/unlink/rmtree/rmdir/removedirs/system/popen call)"
why=()
typeset d1_hits d1_rc
d1_hits="$(python3 -I -c "${D1_CHECK}" "${SCRIPT}" 2>&1)"; d1_rc=$?
(( d1_rc == 0 )) || why+=("the checker exited ${d1_rc}: ${d1_hits}")
[[ -z "${d1_hits}" ]] || why+=("the script names: ${(j:; :)${(f)d1_hits}}")
report "D1 the script has no cleanup or deletion call" "${(j:; :)why}"

test_start "D1-control the D1 checker flags a violating fixture (find, -delete, clean, os.remove) and passes a clean one"
why=()
typeset d1c="${SCRATCH}/D1c-fixture"
typeset D1_PARSE='import sys
compile(open(sys.argv[1], encoding="utf-8").read(), sys.argv[1], "exec")
'
mkdir -p "${d1c}"
# Each fixture is written one statement per line (print -rl), so it is real Python that the checker can parse.
print -rl -- 'import os' 'os.remove("x")' > "${d1c}/bad_remove.py"
print -rl -- 'import subprocess' 'subprocess.run(["sudo", "find", "/x", "-delete"])' > "${d1c}/bad_find.py"
print -rl -- 'import subprocess' 'subprocess.run(["sudo", "apt-get", "clean"])' > "${d1c}/bad_clean.py"
print -rl -- 'import shutil' 'shutil.rmtree("x")' > "${d1c}/bad_rmtree.py"
print -rl -- 'import subprocess' 'subprocess.run(["sudo", "apt-get", "update"])' > "${d1c}/good.py"
typeset d1_pair d1_name d1_want d1_out
for d1_pair in "bad_remove:call remove" "bad_find:argv 'find'" "bad_find:argv '-delete'" \
    "bad_clean:argv 'clean'" "bad_rmtree:call rmtree"; do
    d1_name="${d1_pair%%:*}"; d1_want="${d1_pair#*:}"
    python3 -I -c "${D1_PARSE}" "${d1c}/${d1_name}.py" > /dev/null 2>&1 \
        || why+=("fixture ${d1_name}.py does not parse as Python")
    d1_out="$(python3 -I -c "${D1_CHECK}" "${d1c}/${d1_name}.py")"
    [[ "${d1_out}" == *"${d1_want}"* ]] || why+=("the checker did not flag [${d1_want}] in ${d1_name}.py")
done
python3 -I -c "${D1_PARSE}" "${d1c}/good.py" > /dev/null 2>&1 || why+=("the clean fixture does not parse as Python")
[[ -z "$(python3 -I -c "${D1_CHECK}" "${d1c}/good.py")" ]] || why+=("the checker flagged the clean fixture")
report "D1-control the checker bites on each violating fixture (each parses) and passes the clean one (parses)" "${(j:; :)why}"

test_start "D1b VDE_CI_APT_LISTS_DIR has NO effect: an unsafe value (/etc/apt) and a .scratch value both run update and install only, exit 0, and no logged call names the value"
why=()
typeset d1b_v
typeset -i i1b=0
for d1b_v in /etc/apt "${SCRATCH}/.scratch/D1b"; do
    (( ++i1b ))
    RUN_ENV=("VDE_CI_APT_LISTS_DIR=${d1b_v}")
    run_apt "${SCRATCH}/D1b-${i1b}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 0 )) || why+=("[${d1b_v}] exit ${RUN_RC}")
    [[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("[${d1b_v}] calls [$(call_kinds "${RUN_LOG}")]")
    [[ "$(<"${RUN_LOG}")" != *"${d1b_v}"* ]] || why+=("[${d1b_v}] a logged call names the value")
done
report "D1b VDE_CI_APT_LISTS_DIR is ignored (nothing runs against it)" "${(j:; :)why}"

test_start "D2d defaults: update wrapped at 60 s and install at 300 s (sudo timeout -k 15 N), the budget default constant is 480 s; no timeout env set"
why=()
typeset d2d="${SCRATCH}/D2d"
mkdir -p "${d2d}"
: > "${d2d}/apt.log"
timeout 40 env -i HOME="${d2d}" PATH="${SHIM}:/usr/local/bin:/usr/bin:/bin" \
    FAKE_APT_LOG="${d2d}/apt.log" FAKE_COUNTER="${d2d}/counter.txt" FAKE_PIDS="${d2d}/pids.txt" \
    FAKE_INSTALL_MODE=ok FAKE_INSTALL_FAILS=0 FAKE_FIND_RC=0 FAKE_DPKG_RC=0 GITHUB_ACTIONS=true \
    python3 "${SCRIPT}" zsh jq > "${d2d}/out.txt" 2> "${d2d}/err.txt"
(( $? == 0 )) || why+=("exit $?, want 0")
[[ "$(first_match "${d2d}/apt.log" "*apt-get${TAB}update*")" == "timeout${TAB}-k${TAB}15${TAB}60${TAB}apt-get${TAB}update"* ]] \
    || why+=("update is not wrapped at 60 s")
[[ "$(first_match "${d2d}/apt.log" "*apt-get${TAB}install*")" == "timeout${TAB}-k${TAB}15${TAB}300${TAB}apt-get${TAB}install${TAB}-y"* ]] \
    || why+=("install is not wrapped at 300 s")
(( $(grep -cxF 'UPDATE_TIMEOUT_DEFAULT = 60.0' "${SCRIPT}") == 1 )) || why+=("UPDATE_TIMEOUT_DEFAULT is not 60.0")
(( $(grep -cxF 'INSTALL_TIMEOUT_DEFAULT = 300.0' "${SCRIPT}") == 1 )) || why+=("INSTALL_TIMEOUT_DEFAULT is not 300.0")
(( $(grep -cxF 'TOTAL_BUDGET_DEFAULT = 480.0' "${SCRIPT}") == 1 )) || why+=("TOTAL_BUDGET_DEFAULT is not 480.0")
check_log "${d2d}/apt.log"
report "D2d the defaults are 60 s update, 300 s install, 480 s budget" "${(j:; :)why}"

# d2e_n FILE PATTERN: the N of the first logged call matching PATTERN (its fourth tab field), or nothing.
d2e_n() {
    local line
    local -a f
    line="$(first_match "$1" "$2")" || return 0
    line="${line//${TAB}/ }"
    f=(${=line})
    print -r -- "${f[4]}"
}
test_start "D2e the total budget clips each step: budget 20 with update 60 s and install 300 s wraps the update and the install at 15 <= N <= 20; after an update that takes about 3 s, the install's N is strictly smaller than the update's"
why=()
typeset d2e_un d2e_in
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=20 VDE_CI_APT_UPDATE_TIMEOUT=60 VDE_CI_APT_INSTALL_TIMEOUT=300)
run_apt "${SCRATCH}/D2e-a" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 0 )) || why+=("a: exit ${RUN_RC}, want 0")
d2e_un="$(d2e_n "${RUN_LOG}" "*apt-get${TAB}update*")"
d2e_in="$(d2e_n "${RUN_LOG}" "*apt-get${TAB}install*")"
(( d2e_un >= 15 && d2e_un <= 20 )) || why+=("a: update N is [${d2e_un}], want 15 <= N <= 20")
(( d2e_in >= 15 && d2e_in <= 20 )) || why+=("a: install N is [${d2e_in}], want 15 <= N <= 20")
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=20 VDE_CI_APT_UPDATE_TIMEOUT=60 VDE_CI_APT_INSTALL_TIMEOUT=300 FAKE_UPDATE_SECS=3)
run_apt "${SCRATCH}/D2e-b" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 0 )) || why+=("b: exit ${RUN_RC}, want 0")
d2e_un="$(d2e_n "${RUN_LOG}" "*apt-get${TAB}update*")"
d2e_in="$(d2e_n "${RUN_LOG}" "*apt-get${TAB}install*")"
(( d2e_un >= 15 && d2e_un <= 20 )) || why+=("b: update N is [${d2e_un}], want 15 <= N <= 20")
(( d2e_in >= 1 && d2e_in < d2e_un )) || why+=("b: install N is [${d2e_in}], want it strictly below the update N [${d2e_un}] after a 3 s update")
report "D2e the total budget clips each step's timeout to the budget left" "${(j:; :)why}"

test_start "D3a after a timed-out attempt the script runs sudo timeout -k 15 120 dpkg --configure -a exactly once, before the next attempt; exit 0"
why=()
run_apt "${SCRATCH}/D3a" hang-once 0 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,dpkg,update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
[[ "$(first_match "${RUN_LOG}" "*dpkg${TAB}*")" == "timeout${TAB}-k${TAB}15${TAB}120${TAB}dpkg${TAB}--configure${TAB}-a" ]] \
    || why+=("the dpkg call is not sudo timeout -k 15 120 dpkg --configure -a")
report "D3a dpkg --configure -a runs once after a timed-out attempt" "${(j:; :)why}"

test_start "D3b no dpkg after ordinary failures (exit 100): the calls are only update and install"
why=()
run_apt "${SCRATCH}/D3b" failN 2 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,update,install,update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
report "D3b dpkg is not run after an ordinary failure" "${(j:; :)why}"

test_start "D3c a failing dpkg --configure -a warns on stderr and the run still succeeds (exit 0)"
why=()
RUN_ENV=(FAKE_DPKG_RC=1)
run_apt "${SCRATCH}/D3c" hang-once 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}, want 0")
typeset d3c_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
d3c_all="${(L)d3c_all}"
[[ "$d3c_all" == *warning* && "$d3c_all" == *dpkg* ]] || why+=("no warning naming dpkg")
report "D3c a failing dpkg is a warning, not a failure" "${(j:; :)why}"

# D3d: the dpkg repair counts against the total budget. Its timeout is min(120, the budget left), and it is skipped
# when less than 20 s of budget remain. Budget 6 with 2 s install timeouts leaves at most 4 s after the first timeout,
# so the repair must be skipped (or, if it ever ran, carry n <= 4).
test_start "D3d after a timed-out attempt with VDE_CI_APT_TOTAL_BUDGET=6 the dpkg repair counts against the budget: it is skipped (under 20 s left) or runs as timeout -k 15 n with n <= 4; the run ends exit 1 with a budget message in about 10 s"
why=()
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=6 VDE_CI_APT_ATTEMPTS=3)
run_apt "${SCRATCH}/D3d-left" hang-always 0 0 zsh jq
RUN_ENV=()
(( RUN_RC != 124 )) || why+=("hard ceiling hit: the run passed 40 s (exit 124)")
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
(( RUN_SECS <= 10 )) || why+=("the run took ${RUN_SECS} s, want about 10 s or less")
typeset d3d_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
d3d_all="${(L)d3d_all}"
[[ "$d3d_all" == *budget* ]] || why+=("no budget message")
typeset d3d_dpkg="$(first_match "${RUN_LOG}" "*dpkg${TAB}*")"
if [[ -n "${d3d_dpkg}" ]]; then
    typeset -a d3d_f
    d3d_f=("${(@ps:\t:)d3d_dpkg}")
    [[ "${d3d_f[1]} ${d3d_f[2]} ${d3d_f[3]}" == "timeout -k 15" ]] || why+=("dpkg was not wrapped as timeout -k 15 n")
    (( d3d_f[4] >= 1 && d3d_f[4] <= 4 )) || why+=("dpkg timeout is ${d3d_f[4]} s, want n <= 4 (the budget left)")
fi
report "D3d the dpkg repair counts against the total budget (skipped, or n <= the budget left; run ends exit 1 in about 10 s)" "${(j:; :)why}"

test_start "D3d-spent a timed-out attempt with the budget spent (VDE_CI_APT_TOTAL_BUDGET=2): dpkg is NOT run and the log says it was skipped for lack of budget"
why=()
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=2 VDE_CI_APT_ATTEMPTS=3)
run_apt "${SCRATCH}/D3d-spent" hang-always 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
(( RUN_SECS <= 10 )) || why+=("the run took ${RUN_SECS} s, want about 10 s or less")
[[ "$(count_in "${RUN_LOG}" "*dpkg${TAB}*")" == 0 ]] || why+=("dpkg was run with the budget spent")
typeset d3ds_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
d3ds_all="${(L)d3ds_all}"
typeset d3ds_line d3ds_hit=0
for d3ds_line in "${(@f)d3ds_all}"; do
    [[ "$d3ds_line" == *dpkg* && "$d3ds_line" == *skip* && "$d3ds_line" == *budget* ]] && d3ds_hit=1
done
(( d3ds_hit )) || why+=("no log line says the dpkg repair was skipped for lack of budget")
report "D3d-spent the dpkg repair is skipped and logged when the budget is spent" "${(j:; :)why}"

test_start "D4 SIGTERM and SIGINT while a step hangs: the script stops its running step (its children too), exits 143 (TERM) or 130 (INT) within 5 s, and no fake apt-get is left"
why=()
typeset d4sig dd dpid drc want_rc
typeset -i w
for d4sig in TERM INT; do
    dd="${SCRATCH}/D4-${d4sig}"
    mkdir -p "${dd}"
    rm -f "${dd}/pids.txt" "${dd}/counter.txt"
    : > "${dd}/apt.log"
    env -i HOME="${dd}" PATH="${SHIM}:/usr/local/bin:/usr/bin:/bin" \
        FAKE_APT_LOG="${dd}/apt.log" FAKE_COUNTER="${dd}/counter.txt" FAKE_PIDS="${dd}/pids.txt" \
        FAKE_INSTALL_MODE=hang-always FAKE_INSTALL_FAILS=0 FAKE_FIND_RC=0 FAKE_DPKG_RC=0 \
        VDE_CI_APT_UPDATE_TIMEOUT=30 VDE_CI_APT_INSTALL_TIMEOUT=30 VDE_CI_APT_RETRY_DELAY=0 \
        VDE_CI_APT_ALLOW_LOCAL=1 \
        python3 "${SCRIPT}" zsh jq > "${dd}/out.txt" 2> "${dd}/err.txt" &
    dpid=$!
    w=0
    while (( w < 100 )) && [[ "$(count_in "${dd}/pids.txt" "[0-9]*")" == 0 ]]; do zselect -t 5; (( ++w )); done
    kill "-${d4sig}" "${dpid}" 2>/dev/null
    w=0
    while (( w < 50 )) && pid_running "${dpid}"; do zselect -t 10; (( ++w )); done
    if pid_running "${dpid}"; then
        why+=("[${d4sig}] the script was still running 5 s after the signal")
        kill -9 "${dpid}" 2>/dev/null
    fi
    wait "${dpid}"
    drc=$?
    case "${d4sig}" in
        TERM) want_rc=143 ;;
        INT) want_rc=130 ;;
    esac
    (( drc == want_rc )) || why+=("[${d4sig}] exit ${drc}, want ${want_rc}")
    (( $(alive_pids "${dd}/pids.txt") == 0 )) || why+=("[${d4sig}] a fake apt-get is still running")
    check_log "${dd}/apt.log"
    kill_recorded "${dd}/pids.txt"
done
report "D4 SIGTERM (143) and SIGINT (130) stop the step and the script within 5 s" "${(j:; :)why}"

test_start "D5 an integer env value with 10 digits, and with 5000 digits, is a usage error: exit 2, nothing run, no traceback"
why=()
typeset d5big
d5big="$(printf '9%.0s' {1..5000})"
typeset -i i5n=0
typeset d5v
for d5v in 1234567890 "${d5big}"; do
    (( ++i5n ))
    RUN_ENV=(VDE_CI_APT_ATTEMPTS="${d5v}")
    run_apt "${SCRATCH}/D5-${i5n}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 2 )) || why+=("[${#d5v} digits] exit ${RUN_RC}, want 2")
    [[ ! -s "${RUN_LOG}" ]] || why+=("[${#d5v} digits] something ran")
    [[ "$(<"${RUN_ERR}")" != *Traceback* ]] || why+=("[${#d5v} digits] a traceback was printed")
done
report "D5 a value with more than 9 digits is a usage error (exit 2, no traceback)" "${(j:; :)why}"

test_start "D6a every attempt prints a per-attempt summary: failed in X.Xs for each failed attempt, ok in X.Xs for the last, which covers its update and install together"
why=()
run_apt "${SCRATCH}/D6a" failN 2 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
(( $(count_re "${RUN_OUT}" '^ci-apt-install: attempt [0-9]+/3: failed in [0-9]+\.[0-9]+s$') == 2 )) || why+=("want two per-attempt failed summary lines")
(( $(count_re "${RUN_OUT}" '^ci-apt-install: attempt 3/3: ok in [0-9]+\.[0-9]+s$') == 1 )) || why+=("want one attempt 3/3 ok summary line")
typeset d6_u="$(secs_in "$(first_match "${RUN_OUT}" "*attempt 3/3: update ok*")")"
typeset d6_i="$(secs_in "$(first_match "${RUN_OUT}" "*attempt 3/3: install ok*")")"
typeset d6_s="$(secs_in "$(first_match "${RUN_OUT}" "*attempt 3/3: ok in*")")"
if [[ -z "${d6_u}" || -z "${d6_i}" || -z "${d6_s}" ]]; then
    why+=("a seconds value is missing (update [${d6_u}], install [${d6_i}], summary [${d6_s}])")
else
    (( d6_s + 0.2 >= d6_u + d6_i )) || why+=("summary ${d6_s}s is less than update ${d6_u}s plus install ${d6_i}s")
fi
report "D6a per-attempt summary lines (failed and ok) with whole-attempt seconds" "${(j:; :)why}"

test_start "D6b the TIMEOUT step line carries its elapsed seconds, and the attempt summary says failed"
why=()
run_apt "${SCRATCH}/D6b" hang-once 0 0 zsh jq
(( $(count_re "${RUN_OUT}" '^ci-apt-install: attempt 1/3: install TIMEOUT.* in [0-9]+\.[0-9]+s$') == 1 )) || why+=("the TIMEOUT step line has no elapsed seconds")
(( $(count_re "${RUN_OUT}" '^ci-apt-install: attempt 1/3: failed in [0-9]+\.[0-9]+s$') == 1 )) || why+=("no attempt 1/3 failed summary line")
kill_recorded "${RUN_PIDS}"
report "D6b the TIMEOUT line carries its elapsed seconds and the attempt is summarised as failed" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- G1-G4, G7: the local guard
# refused_detail RC LOG ERR: prints why a run is not a clean refusal (empty when it is one): exit 2, nothing in the shim
# log, and (unless ERR is "-") stderr says it refuses to run outside CI and names both ways to allow it.
refused_detail() {
    local rc="$1" log="$2" err="$3" txt=""
    local -a why
    (( rc == 2 )) || why+=("exit ${rc}, want 2")
    [[ -s "${log}" ]] && why+=("the shim log is not empty (something ran)")
    if [[ "${err}" != "-" ]]; then
        [[ -f "${err}" ]] && txt="$(<"${err}")"
        txt="${(L)txt}"
        [[ "${txt}" == *"outside ci"* ]] || why+=("stderr does not say it refuses to run outside CI")
        [[ "${txt}" == *github_actions* ]] || why+=("stderr does not name GITHUB_ACTIONS")
        [[ "${txt}" == *vde_ci_apt_allow_local* ]] || why+=("stderr does not name VDE_CI_APT_ALLOW_LOCAL")
    fi
    print -r -- "${(j:; :)why}"
}

test_start "G7 negative controls: refused_detail flags an accepted run, a run that ran something, and a bad message; it passes a clean refusal"
why=()
typeset g7="${SCRATCH}/G7"
mkdir -p "${g7}"
: > "${g7}/empty.log"
print -r -- "update" > "${g7}/ran.log"
print -r -- "Refusing to run outside CI: set GITHUB_ACTIONS=true or VDE_CI_APT_ALLOW_LOCAL=1 to allow it." > "${g7}/good.err"
print -r -- "error: bad usage" > "${g7}/bad.err"
[[ -n "$(refused_detail 0 "${g7}/empty.log" "${g7}/good.err")" ]] || why+=("control: an accepted run (exit 0) was not flagged")
[[ -n "$(refused_detail 2 "${g7}/ran.log" "${g7}/good.err")" ]] || why+=("control: a run that ran something was not flagged")
[[ -n "$(refused_detail 2 "${g7}/empty.log" "${g7}/bad.err")" ]] || why+=("control: a message without the CI wording was not flagged")
[[ -z "$(refused_detail 2 "${g7}/empty.log" "${g7}/good.err")" ]] || why+=("control: a clean refusal was flagged (the checker is wrong)")
[[ -n "$(refused_detail 0 "${g7}/empty.log" "-")" ]] || why+=("control: an accepted run was not flagged when stderr is skipped")
report "G7 the refusal checker bites on violating fixtures and passes a clean refusal" "${(j:; :)why}"

test_start "G1 outside CI (no GITHUB_ACTIONS, no VDE_CI_APT_ALLOW_LOCAL, clean env) refuses: exit 2, nothing ran, stderr names both ways to allow it"
RUN_XENV=()
run_guard "${SCRATCH}/G1" "${SCRATCH}/G1" zsh jq
report "G1 outside CI refuses before running anything" "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")"

test_start "G2 GITHUB_ACTIONS=true runs normally: update, install; exit 0"
why=()
RUN_XENV=(GITHUB_ACTIONS=true)
run_guard "${SCRATCH}/G2" "${SCRATCH}/G2" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
report "G2 GITHUB_ACTIONS=true runs normally" "${(j:; :)why}"

test_start "G3 VDE_CI_APT_ALLOW_LOCAL=1 runs normally: update, install; exit 0"
why=()
RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1)
run_guard "${SCRATCH}/G3" "${SCRATCH}/G3" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
report "G3 VDE_CI_APT_ALLOW_LOCAL=1 runs normally" "${(j:; :)why}"

test_start "G4 GITHUB_ACTIONS must be exactly true and VDE_CI_APT_ALLOW_LOCAL exactly 1: false, TRUE, yes, 0, empty (and true for the allow var) are refused"
why=()
typeset -i i4=0
typeset gv d4
for gv in false TRUE yes 0 ""; do
    (( ++i4 ))
    d4="${SCRATCH}/G4-gh-${i4}"
    RUN_XENV=("GITHUB_ACTIONS=${gv}")
    run_guard "${SCRATCH}/G4-gh-${i4}" "${d4}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")" ]] && why+=("GITHUB_ACTIONS=[${gv}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")")
done
for gv in false TRUE yes 0 "" true; do
    (( ++i4 ))
    d4="${SCRATCH}/G4-allow-${i4}"
    RUN_XENV=("VDE_CI_APT_ALLOW_LOCAL=${gv}")
    run_guard "${SCRATCH}/G4-allow-${i4}" "${d4}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")" ]] && why+=("VDE_CI_APT_ALLOW_LOCAL=[${gv}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")")
done
report "G4 the guard values are exact (exit 2, nothing ran)" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- E: no install candidate
# Seen on CI runners (the #897 and #898 runs): apt-get update exits 0 but fetched only the Microsoft repository, no Ubuntu
# archive line at all, so the install failed with "Package 'zsh' has no installation candidate" on every attempt, while the same
# image version (ubuntu-26.04 20261207.23.1) installed zsh fine on other runners. After a successful update the script now asks
# `apt-cache policy` whether each package has a candidate. When one does not it logs what it can see (the source files and the
# mirror list), adds the official Ubuntu archive as one signed source (once per run) through `sudo timeout -k 15 30 tee`, runs
# update again and checks again; a package that still has no candidate fails the attempt with that reason.
#   E1  no candidate until the fallback exists: the fallback is written once (one tee, between two updates), the install runs,
#       exit 0, and the diagnostic names the source files seen.
#   E2  the fallback content: deb822, the official archive, the distribution's three pockets, main and universe, and the
#       distribution keyring as the only trust root; real apt parses it (apt-get update --print-uris, offline, when apt-get is present).
#   E3  a package that has a candidate: no fallback, the calls are exactly update then install.
#   E4  no candidate even after the fallback: exit 1, the install never runs, the fallback is written once across all attempts,
#       and the message names the package.
#   E5  an OS release file without a usable codename: no fallback is written, exit 1, and the message says why.
#   E6  the test hooks (sources dir, mirror list, OS release file) are honoured only with VDE_CI_APT_ALLOW_LOCAL=1 and never in CI
#       (also with both set): the fallback path is the fixed /etc/apt/sources.list.d one and the OS release is /etc/os-release.
#   E7  an existing fallback file is never overwritten.   E8  a failed write is retried on the next attempt.
#   E9  a failing apt-cache probe is reported and the install still decides.   E10 the probe obeys the total budget.
#   E11 SIGTERM during the fallback write: exit 143 within 5 s, nothing left running.
typeset E_OS="${SCRATCH}/E-os-release" E_SRC="${SCRATCH}/E-sources.d"
mkdir -p "${E_SRC}"
print -rl -- 'ID=ubuntu' 'VERSION_CODENAME=resolute' > "${E_OS}"
print -r -- 'Types: deb' > "${E_SRC}/ubuntu.sources"
print -r -- 'Types: deb' > "${E_SRC}/microsoft-prod.sources"
typeset -a e_env=( "VDE_CI_APT_SOURCES_DIR=${E_SRC}" "VDE_CI_APT_OS_RELEASE=${E_OS}" "VDE_CI_APT_MIRRORS_FILE=${SCRATCH}/E-no-mirrors.txt" )
typeset eF fallback_file

test_start "E1 no candidate until the fallback exists: one fallback write between two updates, then the install, exit 0"
eF="${SCRATCH}/E1"; why=()
RUN_ENV=( FAKE_CANDIDATE=after-fallback "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}, wanted 0: $(<"${RUN_ERR}")")
[[ "$(call_kinds "${RUN_LOG}")" == "update,tee,update,install" ]] || why+=("calls: $(call_kinds "${RUN_LOG}"), wanted update,tee,update,install")
[[ "$(count_in "${eF}/tee/targets.txt" '*vde-ci-ubuntu-fallback.sources')" == 1 ]] || why+=("the fallback was not written exactly once")
[[ "$(<"${eF}/tee/targets.txt")" == "${E_SRC}/vde-ci-ubuntu-fallback.sources" ]] || why+=("the fallback target was not ${E_SRC}/vde-ci-ubuntu-fallback.sources: $(<"${eF}/tee/targets.txt")")
first_match "${RUN_OUT}" '*no install candidate*zsh*ubuntu.sources*' >/dev/null || why+=("the diagnostic does not name the package and the source files seen")
first_match "${RUN_OUT}" '*microsoft-prod.sources*' >/dev/null || why+=("the diagnostic does not list every source file")
report "E1 a missing candidate is repaired once and the install runs" "${(j:; :)why}"

test_start "E2 the fallback source is deb822: the official archive, three pockets, main and universe, the distribution keyring only"
why=(); fallback_file="${eF}/tee/vde-ci-ubuntu-fallback.sources"
[[ -f "${fallback_file}" ]] || why+=("no fallback file was written")
typeset -a want_lines=( 'Types: deb' 'URIs: http://archive.ubuntu.com/ubuntu' 'Suites: resolute resolute-updates resolute-security'
    'Components: main universe' 'Signed-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg' )
typeset wl
for wl in "${want_lines[@]}"; do [[ "$(count_in "${fallback_file}" "${wl}")" == 1 ]] || why+=("missing exactly one line: ${wl}"); done
[[ -f "${fallback_file}" && "$(<"${fallback_file}")" == "${(F)want_lines}" ]] || why+=("the file is not exactly the five expected lines (an extra field such as Trusted would fail here): $( [[ -f "${fallback_file}" ]] && <"${fallback_file}" )")
if command -v apt-get >/dev/null 2>&1 && [[ -f "${fallback_file}" ]]; then
    mkdir -p "${SCRATCH}/E2-parts" "${SCRATCH}/E2-lists"
    cp "${fallback_file}" "${SCRATCH}/E2-parts/fallback.sources"
    typeset targets
    targets="$(env -i PATH=/usr/bin:/bin apt-get -o Dir::Etc::sourcelist=/dev/null -o "Dir::Etc::sourceparts=${SCRATCH}/E2-parts" \
        -o "Dir::State::lists=${SCRATCH}/E2-lists" update --print-uris 2>&1)"
    for wl in 'ubuntu/dists/resolute/InRelease' 'ubuntu/dists/resolute-updates/InRelease' 'ubuntu/dists/resolute-security/InRelease' \
              'resolute/main/binary-amd64/Packages' 'resolute/universe/binary-amd64/Packages'; do
        [[ "${targets}" == *"${wl}"* ]] || why+=("real apt (update --print-uris, offline) does not list ${wl}: ${targets[1,160]}")
    done
fi
report "E2 the fallback source has the exact content and real apt parses it" "${(j:; :)why}"

test_start "E3 a package with a candidate: no fallback, exactly update then install"
eF="${SCRATCH}/E3"; why=()
RUN_ENV=( "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh jq; RUN_ENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("calls: $(call_kinds "${RUN_LOG}")")
[[ ! -e "${eF}/tee" ]] || why+=("a fallback was written")
report "E3 nothing changes when every package has a candidate" "${(j:; :)why}"

test_start "E4 no candidate even after the fallback: exit 1, no install, one fallback write across all attempts, the package is named"
eF="${SCRATCH}/E4"; why=()
RUN_ENV=( FAKE_CANDIDATE=none "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, wanted 1")
[[ "$(count_in "${RUN_LOG}" '*apt-get*install*')" == 0 ]] || why+=("the install ran")
[[ "$(count_in "${eF}/tee/targets.txt" '*vde-ci-ubuntu-fallback.sources')" == 1 ]] || why+=("the fallback was not written exactly once across the attempts")
[[ "$(<"${RUN_ERR}")" == *zsh*"no installation candidate"* ]] || why+=("stderr does not name the package and the cause: $(<"${RUN_ERR}")")
report "E4 a package that still has no candidate fails clearly and the fallback is written once" "${(j:; :)why}"

test_start "E5 an OS release file without a usable codename: no fallback is written, exit 1, the reason is stated"
why=(); typeset eos
for eos in 'ID=ubuntu' 'VERSION_CODENAME=' 'VERSION_CODENAME=../x' 'VERSION_CODENAME=res olute' 'VERSION_CODENAME=Resolute'; do
    eF="${SCRATCH}/E5-${eos//[^A-Za-z]/_}"
    print -r -- "${eos}" > "${SCRATCH}/E5-os"
    RUN_ENV=( FAKE_CANDIDATE=none "VDE_CI_APT_SOURCES_DIR=${E_SRC}" "VDE_CI_APT_OS_RELEASE=${SCRATCH}/E5-os" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
    (( RUN_RC == 1 )) || why+=("[${eos}] exit ${RUN_RC}, wanted 1")
    [[ ! -e "${eF}/tee" ]] || why+=("[${eos}] a fallback was written")
    [[ "$(<"${RUN_ERR}")${RUN_OUT:+$(<"${RUN_OUT}")}" == *codename* ]] || why+=("[${eos}] no message about the codename")
done
report "E5 a missing or unsafe codename writes nothing and says why" "${(j:; :)why}"

test_start "E6 in CI mode the test hooks are ignored (also with VDE_CI_APT_ALLOW_LOCAL=1 set): the fixed fallback path and the real /etc/os-release codename"
why=(); typeset e6v real_codename
real_codename="$(sed -n 's/^VERSION_CODENAME=//p' /etc/os-release 2>/dev/null | head -1 | tr -d '"')"
print -rl -- 'ID=ubuntu' 'VERSION_CODENAME=zzfixture' > "${SCRATCH}/E6-os"
for e6v in 0 1; do
    eF="${SCRATCH}/E6-${e6v}"
    RUN_ENV=( FAKE_CANDIDATE=after-fallback GITHUB_ACTIONS=true "VDE_CI_APT_ALLOW_LOCAL=${e6v}" "VDE_CI_APT_SOURCES_DIR=${E_SRC}" "VDE_CI_APT_OS_RELEASE=${SCRATCH}/E6-os" "VDE_CI_APT_MIRRORS_FILE=${SCRATCH}/E-no-mirrors.txt" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
    [[ -f "${eF}/tee/targets.txt" && "$(<"${eF}/tee/targets.txt")" == "/etc/apt/sources.list.d/vde-ci-ubuntu-fallback.sources" ]] \
        || why+=("[ALLOW_LOCAL=${e6v}] the fallback target was not the fixed path: $( [[ -f "${eF}/tee/targets.txt" ]] && <"${eF}/tee/targets.txt" || print none )")
    if [[ -n "${real_codename}" ]]; then
        [[ -f "${eF}/tee/vde-ci-ubuntu-fallback.sources" && "$(<"${eF}/tee/vde-ci-ubuntu-fallback.sources")" == *"Suites: ${real_codename} ${real_codename}-updates"* ]] \
            || why+=("[ALLOW_LOCAL=${e6v}] the suites did not come from /etc/os-release (${real_codename})")
    fi
    [[ ! -f "${eF}/tee/vde-ci-ubuntu-fallback.sources" || "$(<"${eF}/tee/vde-ci-ubuntu-fallback.sources")" != *zzfixture* ]] || why+=("[ALLOW_LOCAL=${e6v}] the fixture OS release was used in CI mode")
done
report "E6 the hooks need VDE_CI_APT_ALLOW_LOCAL=1 and no CI" "${(j:; :)why}"

test_start "E7 an existing fallback file is never overwritten: no write, exit 1, the message says it exists"
eF="${SCRATCH}/E7"; why=(); mkdir -p "${SCRATCH}/E7-src"; print -r -- 'Types: deb' > "${SCRATCH}/E7-src/vde-ci-ubuntu-fallback.sources"
RUN_ENV=( FAKE_CANDIDATE=none "VDE_CI_APT_SOURCES_DIR=${SCRATCH}/E7-src" "VDE_CI_APT_OS_RELEASE=${E_OS}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, wanted 1")
[[ ! -e "${eF}/tee" ]] || why+=("the existing file was written over")
[[ "$(<"${SCRATCH}/E7-src/vde-ci-ubuntu-fallback.sources")" == 'Types: deb' ]] || why+=("the existing file changed")
[[ "$(<"${RUN_ERR}")" == *"already exists"* ]] || why+=("no message that the file exists: $(<"${RUN_ERR}")")
report "E7 a file that is already there is left alone" "${(j:; :)why}"

test_start "E8 a failed fallback write is retried on the next attempt (it is only marked done after it succeeded)"
eF="${SCRATCH}/E8"; why=()
RUN_ENV=( FAKE_CANDIDATE=after-fallback FAKE_TEE_FAIL_ONCE=1 "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}, wanted 0: $(<"${RUN_ERR}")")
[[ "$(call_kinds "${RUN_LOG}")" == "update,tee,update,tee,update,install" ]] || why+=("calls: $(call_kinds "${RUN_LOG}")")
report "E8 the write is tried again after a failed write" "${(j:; :)why}"

test_start "E9 an apt-cache probe that fails is reported, and the install still decides"
eF="${SCRATCH}/E9"; why=()
RUN_ENV=( FAKE_CANDIDATE=broken "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}, wanted 0")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install" ]] || why+=("calls: $(call_kinds "${RUN_LOG}")")
first_match "${RUN_OUT}" '*apt-cache policy could not be used*' >/dev/null || why+=("the failed probe was not reported: $(<"${RUN_OUT}")")
report "E9 a failed probe is named, not hidden" "${(j:; :)why}"

test_start "E10 the probe obeys the total budget: a hanging apt-cache with a 3 s budget ends the run within 10 s, exit 1"
eF="${SCRATCH}/E10"; why=()
RUN_ENV=( FAKE_CANDIDATE=ok FAKE_POLICY_HANG=1 VDE_CI_APT_TOTAL_BUDGET=3 "${e_env[@]}" ); run_apt "${eF}" ok 0 0 zsh; RUN_ENV=()
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, wanted 1")
(( RUN_SECS < 10 )) || why+=("took ${RUN_SECS} s, wanted under 10")
report "E10 the probe and the fallback write stay inside the run's budget" "${(j:; :)why}"

test_start "E11 SIGTERM while the fallback write hangs: exit 143 within 5 s and no fake tee is left running"
why=(); typeset e11d="${SCRATCH}/E11" e11pid e11rc; typeset -i e11w
mkdir -p "${e11d}"; rm -rf "${e11d}/pids.txt" "${e11d}/counter.txt" "${e11d}/tee"; : > "${e11d}/apt.log"
env -i HOME="${e11d}" PATH="${SHIM}:/usr/local/bin:/usr/bin:/bin" \
    FAKE_APT_LOG="${e11d}/apt.log" FAKE_COUNTER="${e11d}/counter.txt" FAKE_PIDS="${e11d}/pids.txt" FAKE_TEE_DIR="${e11d}/tee" \
    FAKE_INSTALL_MODE=ok FAKE_INSTALL_FAILS=0 FAKE_FIND_RC=0 FAKE_DPKG_RC=0 FAKE_CANDIDATE=none FAKE_TEE_HANG=1 \
    VDE_CI_APT_UPDATE_TIMEOUT=30 VDE_CI_APT_INSTALL_TIMEOUT=30 VDE_CI_APT_RETRY_DELAY=0 VDE_CI_APT_ALLOW_LOCAL=1 \
    "${e_env[@]}" python3 "${SCRIPT}" zsh > "${e11d}/out.txt" 2> "${e11d}/err.txt" &
e11pid=$!
e11w=0
while (( e11w < 100 )) && [[ "$(count_in "${e11d}/pids.txt" "[0-9]*")" == 0 ]]; do zselect -t 5; (( ++e11w )); done
kill -TERM "${e11pid}" 2>/dev/null
e11w=0
while (( e11w < 50 )) && pid_running "${e11pid}"; do zselect -t 10; (( ++e11w )); done
if pid_running "${e11pid}"; then why+=("the script was still running 5 s after the signal"); kill -9 "${e11pid}" 2>/dev/null; fi
wait "${e11pid}"; e11rc=$?
(( e11rc == 143 )) || why+=("exit ${e11rc}, want 143")
(( $(alive_pids "${e11d}/pids.txt") == 0 )) || why+=("a fake tee is still running")
check_log "${e11d}/apt.log"
report "E11 an interrupt stops the fallback write and everything under it" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- D1c: every shim log
test_start "D1c every shim log of every case holds only the wrapped update, install and dpkg calls (no find, rm, clean or other call)"
report "D1c every logged call is a wrapped update, install or dpkg" "${(j:; :)LOG_BAD}"

test_start "DW each diagnostic builder says what the tool prints, in the wording typed here"
wiring_expect_wording "DW" "diag_needs_timeout" "needs timeout-minutes" "$(diag_needs_timeout)"
wiring_expect_wording "DW" "diag_below_budget" "is below the budget minimum" "$(diag_below_budget)"
wiring_expect_wording "DW" "diag_no_script_call" "has no script call" "$(diag_no_script_call)"
wiring_expect_wording "DW" "diag_no_zsh_element" "does not pass zsh as a list element" "$(diag_no_zsh_element)"
wiring_expect_wording "DW" "diag_shell_true" "uses shell=True" "$(diag_shell_true)"
wiring_expect_wording "DW" "diag_string_command" "passes a string command" "$(diag_string_command)"
wiring_expect_wording "DW" "diag_no_exit_status" "does not exit with the script status" "$(diag_no_exit_status)"

echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
