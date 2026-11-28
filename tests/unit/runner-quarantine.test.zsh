#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
zmodload zsh/datetime

# Unit Tests: the quarantine and the repeat-flake gate of the Sovereign runner (Signet #779, step C).
#
# tests/flaky-quarantine.txt lists "<suite> <owner> <#issue> <expiry YYYY-MM-DD> <reason...>" per line. A quarantined
# suite still runs; when it fails it is reported QUARANTINED and does not fail the run. A suite that is FLAKY in this
# run and was FLAKY in VDE_FLAKE_FAIL_THRESHOLD or more of the last VDE_FLAKE_WINDOW_RUNS runs of the history (this run
# included) is a repeat flaker and fails the run, unless it is quarantined. The Proof of Life can never be quarantined.
#
# The runner runs in a stub fixture (stub audit, stub integration suite, stub docker on PATH, no containers, no network),
# the same harness as tests/unit/runner-flaky.test.zsh and tests/unit/runner-history.test.zsh. Each stub suite counts its
# runs in a file under RP_STATE. Histories are PRE-SEEDED in the exact schema (VDE_TEST_HISTORY_FILE, a fixture file),
# oldest first, so no case depends on an earlier real run. Both the serial path and the pool are covered.
#
# Cases:
#   E1a, E1b  a quarantine entry with too few fields (no reason): exit 1 before any suite runs, error names the suite.
#   E2   the issue is not #<digits>: exit 1, error names the suite.
#   E3   the expiry is not a YYYY-MM-DD date: exit 1, error names the suite.
#   E4   the expiry is yesterday (UTC): exit 1, error names the suite.
#   E5   a stale entry (no such tests/unit suite): exit 1, error names the suite.
#   E6   a duplicate entry: exit 1, error names the suite.
#   E7   a name with a path: exit 1, error names the suite.
#   E8   the Proof of Life feature named: exit 1, the Proof of Life is never quarantinable.
#   E9   a non *.test.zsh name (helper.zsh): exit 1, error names the suite.
#   E10  --list validates: a bad entry exits 1 and names the suite.
#   E11  --list with a good entry exits 0 and lists the suite as run.
#   E12  the expiry is a non-calendar date (9999-99-99, 2026-13-45, 2026-02-31, 2026-00-10): exit 1 each, the error names
#        the date and the suite, no suite runs; 2096-02-29 (a real leap day) is accepted: rc 0.
#   Q0  a valid file (comment and blank lines, an expiry of today UTC) quarantines a passing suite: a plain pass, history pass.
#   Q0b  no quarantine file at all is an empty list: a passing suite passes, rc 0.
#   Q1   serial: a quarantined suite that fails still runs (2 runs: the run and the rerun), prints QUARANTINED, is listed
#        under the QUARANTINED warning, rc 0, and its history line has result fail.
#   Q2   pool (VDE_TEST_JOBS=3): the same as Q1, the passing suite alongside runs once, rc 0.
#   R1   serial, default window (20) and threshold (3): 2 earlier flaky runs + this flaky run = 3 >= 3: rc 1, the repeat
#        flaker message, the FAILED entry [REPEAT FLAKE: 3 of the last 3 runs].
#   R2   1 earlier flaky run + this = 2 < 3: rc 0, the FLAKY warning, no repeat flaker message.
#   R3   3 earlier flaky runs but the suite passes cleanly this run: not judged, rc 0 ("until it is fixed").
#   R4a  5 old flaky runs, VDE_FLAKE_WINDOW_RUNS=2: only this run and one earlier run are counted (2 < 3): rc 0.
#   R4b  the same 5 old flaky runs with the default window: 6 of the last 6 runs: rc 1.
#   R5   R1's history with the suite quarantined: rc 0, the "is a repeat flaker ... but is quarantined" warning.
#   R6   VDE_FLAKE_FAIL_THRESHOLD=2 makes R2's history fail: rc 1.
#   R7   VDE_TEST_HISTORY_FILE=off: the repeat check is skipped even though the suite is FLAKY: rc 0.
#   R7b  VDE_TEST_HISTORY_FILE=off with VDE_FLAKE_FAIL_THRESHOLD=1: still skipped, rc 0 (off really skips, this run alone would reach 1).
#   R8   only the flaky suite of THIS run is judged: another suite with 5 old flakes that passes now does not fail the run.
#   R9   decimal-comma locale LC_ALL=en_DK.utf8 (skips loudly when the locale is missing): R1's result.
#   R10  pool (VDE_TEST_JOBS=3): R1's result.
#   R11  VDE_FLAKE_WINDOW_RUNS and VDE_FLAKE_FAIL_THRESHOLD of 0, 10000 or x exit 2 with the error line before any suite
#        runs; 9999 is accepted (rc 0).
#   R12  the history append FAILS (the file is chmod 444, 2 flaky lines seeded as in R1): the run still fails rc 1 as a
#        repeat flaker (3 of the last 3 runs), with exactly one 'WARNING: cannot append to the run history' line. Skipped
#        loudly when the test runs as root or a probe append still succeeds.
#   R13  no history file yet, VDE_FLAKE_FAIL_THRESHOLD=1, a fail-then-pass suite: this run counts: rc 1, '1 of the last 1
#        runs' (this run is the only run).
#   R14  window boundary: VDE_FLAKE_WINDOW_RUNS=3 with 2 older flaky runs, 1 older clean run (newest previous) and this flaky
#        run: the oldest flaky run is the 3rd previous and is outside the window, count 2 < 3: rc 0. With
#        VDE_FLAKE_WINDOW_RUNS=4 all three previous runs are counted: rc 1 (3 of the last 4 runs).
#   R15  no history at all (VDE_TEST_HISTORY_FILE unset, a non-repo fixture, no history file anywhere), a fail-then-pass suite:
#        (a) default threshold 3: rc 0, the FLAKY warning (1 < 3); (b) VDE_FLAKE_FAIL_THRESHOLD=1: rc 1, 'is a repeat flaker:
#        FLAKY in 1 of the last 1 runs', the '[REPEAT FLAKE: 1 of the last 1 runs]' entry, and no history file created.

# GIT_* scrub (Signet #656): the variables that select a repository would make the fixture write into the enclosing one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_TEST_JOBS VDE_TEST_TIMING_FILE VDE_DOCKER_EVENTS_TIMEOUT VDE_POL_STAMP_TTL VDE_TEST_HISTORY_FILE VDE_FLAKE_RERUN
unset VDE_FLAKE_WINDOW_RUNS VDE_FLAKE_FAIL_THRESHOLD

typeset ROOT="${0:A:h:h:h}"
typeset RUNNER_SRC="${ROOT}/tests/run-sovereign-tests.zsh"
typeset LIBENV_SRC="${ROOT}/lib/vde-test-env"
typeset -g OUT='' RC=0 FWHY='' RUNS=0 HR=none FIXR=''
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
# not ((x++)): that returns 1 when x was 0 and would trip the `&& pass || fail` pattern
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/runner-quarantine.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

# Dates for the expiry cases, computed from now in UTC: today is still valid, yesterday is not.
typeset TODAY YESTERDAY
TODAY="$(TZ=UTC strftime '%Y-%m-%d' ${EPOCHSECONDS})"
YESTERDAY="$(TZ=UTC strftime '%Y-%m-%d' $(( EPOCHSECONDS - 86400 )))"

# ---------------------------------------------------------------------------
# Harness (as runner-flaky.test.zsh)
# ---------------------------------------------------------------------------

new_fixture() {  # new_fixture NAME -> SCRATCH/NAME: the REAL runner and lib, a stub audit, a stub integration suite, a stub docker; no unit suites and no quarantine file yet
    local f="${SCRATCH}/$1"
    mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" \
        "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" "${f}/state" "${f}/tmproot" || return 1
    cp "${RUNNER_SRC}" "${f}/tests/run-sovereign-tests.zsh" || return 1
    cp "${LIBENV_SRC}" "${f}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
    print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker" || return 1
    print -l -- '# Serial unit suites (fixture): header only' > "${f}/tests/serial-unit-suites.txt" || return 1
    chmod +x "${f}/bin/vde-enforce-uap.zsh" "${f}/tests/integration/vm-lifecycle-integration.test.zsh" \
        "${f}/stubs/docker" || return 1
}

count_suite() {  # count_suite FILE FIRST LATER: a stub suite that counts its runs in RP_STATE/run-count.<suite>, exits FIRST on its first run and LATER after
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "typeset -i first_rc=$2 later_rc=$3"
        cat <<'STUB'
# runner-quarantine fixture: counts its runs in RP_STATE, exits first_rc on the first run and later_rc after it
typeset f="${RP_STATE}/run-count.${0:t}" n=0
[[ -f "${f}" ]] && n="$(<"${f}")"
n=$(( n + 1 ))
print -r -- "${n}" > "${f}"
print -r -- "QUARANTINE-STUB ${0:t} run ${n}"
(( n == 1 )) && exit ${first_rc}
exit ${later_rc}
STUB
    } > "$1" && chmod +x "$1"
}

run_par() {  # run_par FIXTURE [NAME=value ...] -> OUT (colour codes removed) and RC (the runner's exit status); clean environment
    setopt localoptions extendedglob
    local fix="$1" raw
    shift
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" \
        TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" FIXTURE_CALLER_HOME="${fix}/callerhome" \
        "$@" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}

run_list() {  # run_list FIXTURE: the runner with --list (clean environment) -> OUT and RC
    setopt localoptions extendedglob
    local fix="$1" raw
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" \
        TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" zsh tests/run-sovereign-tests.zsh --list 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}

has_line() {  # has_line TEXT: status 0 when a line of OUT contains TEXT literally
    local line
    for line in "${(@f)OUT}"; do
        [[ "${line}" == *"$1"* ]] && return 0
    done
    return 1
}

run_count() {  # run_count STATEDIR SUITE -> RUNS: how many times the stub ran (0 when it never ran)
    local f="$1/run-count.$2"
    RUNS=0
    [[ -f "${f}" ]] && RUNS="$(<"${f}")"
}

no_suite_ran() {  # no_suite_ran STATEDIR: status 0 when no stub suite wrote a run counter
    local -a cf=( "$1"/run-count.*(N) )
    (( ${#cf} == 0 ))
}

seed_flake() {  # seed_flake FILE RUN SUITE RESULT: appends one history line in the exact schema (fixture data, never the real history)
    local fl=false
    [[ "$4" == flaky ]] && fl=true
    print -r -- "{\"v\":1,\"run\":\"$2\",\"ts\":\"2026-11-01T10:00:00Z\",\"tree\":\"t\",\"dirty\":false,\"suite\":\"$3\",\"seconds\":1.0,\"containers\":\"n/a\",\"result\":\"$4\",\"flaky\":${fl}}" >> "$1"
}

hist_result() {  # hist_result FILE SUITE -> HR: the result of the suite's last history line in FILE ('none' when there is none)
    local line
    HR=none
    [[ -f "$1" ]] || return 0
    for line in "${(@f)$(<"$1")}"; do
        [[ "${line}" == *'"suite":"'"$2"'"'* ]] || continue
        [[ "${line}" == *'"result":"pass"'* ]] && HR=pass
        [[ "${line}" == *'"result":"fail"'* ]] && HR=fail
        [[ "${line}" == *'"result":"flaky"'* ]] && HR=flaky
    done
}

load_error_case() {  # load_error_case FIXTURE CONTENT SUITE TEXT -> FWHY: the checks of a bad quarantine file (empty when all hold)
    local fix="$1" content="$2" s="$3" text="$4"
    FWHY=''
    print -r -- "${content}" > "${fix}/tests/flaky-quarantine.txt"
    run_par "${fix}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off
    [[ "${RC}" == 1 ]] || FWHY+=" rc=${RC}(want 1)"
    has_line "ERROR: ${s}: " || FWHY+=" no 'ERROR: ${s}:' line"
    has_line "${text}" || FWHY+=" no '${text}' text"
    no_suite_ran "${fix}/state" || FWHY+=" a suite ran"
    has_line 'Running:' && FWHY+=" a suite was announced"
}

rep_fixture() {  # rep_fixture NAME FIRST LATER SEEDS -> FIXR: a fixture whose fl-flaky.test.zsh exits FIRST then LATER, and whose history holds SEEDS earlier flaky runs of it
    local n="$1" i
    new_fixture "${n}" || return 1
    FIXR="${SCRATCH}/${n}"
    count_suite "${FIXR}/tests/unit/fl-flaky.test.zsh" "$2" "$3" || return 1
    : > "${FIXR}/history.jsonl"
    for (( i = 1; i <= $4; i++ )); do
        seed_flake "${FIXR}/history.jsonl" "S-${n}-${i}" fl-flaky.test.zsh flaky
    done
}

repeat_fail_findings() {  # repeat_fail_findings N OF -> FWHY: a fl-flaky run that fails as a repeat flaker: rc 1, the message, the FAILED entry name N of the last OF runs (empty when all hold)
    local n="$1" of="$2"
    FWHY=''
    [[ "${RC}" == 1 ]] || FWHY+=" rc=${RC}(want 1)"
    has_line 'fl-flaky.test.zsh FLAKY: failed (exit code: 7), then passed on the rerun' || FWHY+=" no FLAKY line"
    has_line "fl-flaky.test.zsh is a repeat flaker: FLAKY in ${n} of the last ${of} runs" || FWHY+=" no 'is a repeat flaker: FLAKY in ${n} of the last ${of} runs' line"
    has_line "fl-flaky.test.zsh [REPEAT FLAKE: ${n} of the last ${of} runs]" || FWHY+=" no FAILED entry '[REPEAT FLAKE: ${n} of the last ${of} runs]'"
    has_line 'FAIL: 1 test suites failed' || FWHY+=" no 'FAIL: 1 test suites failed' line"
}

flaky_pass_findings() {  # flaky_pass_findings -> FWHY: a fl-flaky run that is FLAKY and passes (rc 0), with no repeat flaker text (empty when all hold)
    FWHY=''
    [[ "${RC}" == 0 ]] || FWHY+=" rc=${RC}(want 0)"
    has_line 'fl-flaky.test.zsh FLAKY: failed (exit code: 7), then passed on the rerun' || FWHY+=" no FLAKY line"
    has_line 'is a repeat flaker' && FWHY+=" a repeat flaker message is present"
    has_line 'REPEAT FLAKE' && FWHY+=" a REPEAT FLAKE entry is present"
}

# ---------------------------------------------------------------------------
# E1-E9: a bad quarantine file exits 1 before any suite runs, and the error names the suite
# ---------------------------------------------------------------------------

typeset YDAY_LINE="fl-flaky.test.zsh dderyl #5 ${YESTERDAY} reason"

test_start "E1a quarantine entry with too few fields (no reason): exit 1, error names the suite, no suite runs"
new_fixture e1a || exit 1
typeset FIXE1A="${SCRATCH}/e1a"
count_suite "${FIXE1A}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE1A}" 'fl-flaky.test.zsh dderyl #5' fl-flaky.test.zsh 'a quarantine entry needs <suite> <owner> <#issue> <expiry YYYY-MM-DD> <reason>'
if [[ -z "${FWHY}" ]]; then test_pass "E1a exit 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E1a too few fields is a load error" "${FWHY# }"; fi

test_start "E1b quarantine entry with one field: exit 1, error names the suite, no suite runs"
new_fixture e1b || exit 1
typeset FIXE1B="${SCRATCH}/e1b"
count_suite "${FIXE1B}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE1B}" 'fl-flaky.test.zsh' fl-flaky.test.zsh 'with no reason'
if [[ -z "${FWHY}" ]]; then test_pass "E1b exit 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E1b one-field entry is a load error" "${FWHY# }"; fi

test_start "E2 the issue is not #<digits> (5): exit 1, error names the suite, no suite runs"
new_fixture e2 || exit 1
typeset FIXE2="${SCRATCH}/e2"
count_suite "${FIXE2}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE2}" 'fl-flaky.test.zsh dderyl 5 2099-12-31 reason' fl-flaky.test.zsh 'the issue must be written #<number>'
if [[ -z "${FWHY}" ]]; then test_pass "E2 exit 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E2 a malformed issue is a load error" "${FWHY# }"; fi

test_start "E3 the expiry is not a YYYY-MM-DD date (2030-1-1): exit 1, error names the suite, no suite runs"
new_fixture e3 || exit 1
typeset FIXE3="${SCRATCH}/e3"
count_suite "${FIXE3}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE3}" 'fl-flaky.test.zsh dderyl #5 2030-1-1 reason' fl-flaky.test.zsh 'the expiry must be a date YYYY-MM-DD'
if [[ -z "${FWHY}" ]]; then test_pass "E3 exit 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E3 a malformed expiry is a load error" "${FWHY# }"; fi

test_start "E4 the expiry is yesterday (UTC): exit 1, error names the suite, no suite runs"
new_fixture e4 || exit 1
typeset FIXE4="${SCRATCH}/e4"
count_suite "${FIXE4}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE4}" "${YDAY_LINE}" fl-flaky.test.zsh 'the quarantine expired on'
if [[ -z "${FWHY}" ]]; then test_pass "E4 an expired entry (${YESTERDAY}) exits 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E4 an entry expired yesterday is a load error" "${FWHY# }"; fi

test_start "E5 a stale entry (gone-suite.test.zsh has no tests/unit file): exit 1, error names the suite, no suite runs"
new_fixture e5 || exit 1
typeset FIXE5="${SCRATCH}/e5"
count_suite "${FIXE5}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE5}" 'gone-suite.test.zsh dderyl #5 2099-12-31 reason' gone-suite.test.zsh 'stale quarantine entry'
if [[ -z "${FWHY}" ]]; then test_pass "E5 a stale entry exits 1, ERROR names gone-suite.test.zsh, no suite ran"; else test_fail "E5 a stale entry is a load error" "${FWHY# }"; fi

test_start "E6 a duplicate entry (fl-flaky.test.zsh listed twice): exit 1, error names the suite, no suite runs"
new_fixture e6 || exit 1
typeset FIXE6="${SCRATCH}/e6"
count_suite "${FIXE6}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE6}" "fl-flaky.test.zsh dderyl #5 2099-12-31 reason"$'\n'"fl-flaky.test.zsh dderyl #6 2099-12-31 again" fl-flaky.test.zsh 'listed twice'
if [[ -z "${FWHY}" ]]; then test_pass "E6 a duplicate entry exits 1, ERROR names fl-flaky.test.zsh, no suite ran"; else test_fail "E6 a duplicate entry is a load error" "${FWHY# }"; fi

test_start "E7 a name with a path (sub/fl-flaky.test.zsh): exit 1, error names the suite, no suite runs"
new_fixture e7 || exit 1
typeset FIXE7="${SCRATCH}/e7"
count_suite "${FIXE7}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE7}" 'sub/fl-flaky.test.zsh dderyl #5 2099-12-31 reason' sub/fl-flaky.test.zsh 'names a suite by its file name only'
if [[ -z "${FWHY}" ]]; then test_pass "E7 a path exits 1, ERROR names sub/fl-flaky.test.zsh, no suite ran"; else test_fail "E7 a name with a path is a load error" "${FWHY# }"; fi

test_start "E8 the Proof of Life feature named as quarantined: exit 1, error names it, no suite runs"
new_fixture e8 || exit 1
typeset FIXE8="${SCRATCH}/e8"
count_suite "${FIXE8}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE8}" 'proof-of-life-the-contract.feature dderyl #5 2099-12-31 reason' proof-of-life-the-contract.feature 'not a unit suite'
if [[ -z "${FWHY}" ]]; then test_pass "E8 the Proof of Life cannot be quarantined: exit 1, ERROR names it, no suite ran"; else test_fail "E8 the Proof of Life is never quarantinable" "${FWHY# }"; fi

test_start "E9 a non *.test.zsh name (helper.zsh): exit 1, error names it, no suite runs"
new_fixture e9 || exit 1
typeset FIXE9="${SCRATCH}/e9"
count_suite "${FIXE9}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
load_error_case "${FIXE9}" 'helper.zsh dderyl #5 2099-12-31 reason' helper.zsh 'not a unit suite'
if [[ -z "${FWHY}" ]]; then test_pass "E9 a non-suite name exits 1, ERROR names helper.zsh, no suite ran"; else test_fail "E9 only *.test.zsh names are quarantinable" "${FWHY# }"; fi

# ---------------------------------------------------------------------------
# E10-E11: --list validates the same file (exit 1 on a bad entry), and lists the suites on a good one
# ---------------------------------------------------------------------------

test_start "E10 --list with a bad entry (expiry 2030-1-1): exit 1, error names the suite"
new_fixture e10 || exit 1
typeset FIXE10="${SCRATCH}/e10"
count_suite "${FIXE10}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
print -r -- 'fl-flaky.test.zsh dderyl #5 2030-1-1 reason' > "${FIXE10}/tests/flaky-quarantine.txt"
run_list "${FIXE10}"
typeset WHY10=''
[[ "${RC}" == 1 ]] || WHY10+=" rc=${RC}(want 1)"
has_line 'ERROR: fl-flaky.test.zsh: the expiry must be a date YYYY-MM-DD' || WHY10+=" no ERROR line naming fl-flaky.test.zsh"
has_line 'run  fl-flaky.test.zsh' && WHY10+=" the suite is listed despite the error"
if [[ -z "${WHY10}" ]]; then test_pass "E10 --list exits 1 on a bad entry and names the suite"; else test_fail "E10 --list validates the quarantine file" "${WHY10# }"; fi

test_start "E11 --list with a good entry (expiry 2099-12-31): exit 0, lists fl-flaky.test.zsh as run"
new_fixture e11 || exit 1
typeset FIXE11="${SCRATCH}/e11"
count_suite "${FIXE11}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
print -r -- 'fl-flaky.test.zsh dderyl #5 2099-12-31 reason' > "${FIXE11}/tests/flaky-quarantine.txt"
run_list "${FIXE11}"
typeset WHY11L=''
[[ "${RC}" == 0 ]] || WHY11L+=" rc=${RC}(want 0)"
has_line 'run  fl-flaky.test.zsh' || WHY11L+=" fl-flaky.test.zsh is not listed as run"
if [[ -z "${WHY11L}" ]]; then test_pass "E11 --list exits 0 on a good entry and lists the suite as run"; else test_fail "E11 --list accepts a good quarantine file" "${WHY11L# }"; fi

test_start "E12 the expiry is not a real calendar date (9999-99-99, 2026-13-45, 2026-02-31, 2026-00-10): exit 1 each, error names the date and the suite, no suite runs; 2096-02-29 (a real leap day) is accepted: rc 0"
new_fixture e12 || exit 1
typeset FIXE12="${SCRATCH}/e12"
count_suite "${FIXE12}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
typeset WHYE12='' d12
for d12 in 9999-99-99 2026-13-45 2026-02-31 2026-00-10; do
    load_error_case "${FIXE12}" "fl-flaky.test.zsh dderyl #5 ${d12} reason" fl-flaky.test.zsh "the expiry ${d12} is not a real calendar date"
    [[ -z "${FWHY}" ]] || WHYE12+=" ${d12}:${FWHY}"
done
new_fixture e12v || exit 1
typeset FIXE12V="${SCRATCH}/e12v"
count_suite "${FIXE12V}/tests/unit/ok-q.test.zsh" 0 0 || exit 1
print -r -- "ok-q.test.zsh dderyl #9 2096-02-29 a real leap day, far in the future" > "${FIXE12V}/tests/flaky-quarantine.txt"
run_par "${FIXE12V}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off
[[ "${RC}" == 0 ]] || WHYE12+=" 2096-02-29: rc=${RC}(want 0)"
has_line 'ok-q.test.zsh passed (' || WHYE12+=" 2096-02-29: no plain 'passed (' line"
if [[ -z "${WHYE12}" ]]; then test_pass "E12 four non-calendar dates exit 1 with the error line, no suite ran; 2096-02-29 accepted, rc 0"; else test_fail "E12 the expiry must be a real calendar date" "${WHYE12# }"; fi

# ---------------------------------------------------------------------------
# Q0-Q2: a quarantined suite runs and reports; a failing one does not fail the run
# ---------------------------------------------------------------------------

test_start "Q0 a valid file (comment, blank line, expiry today UTC) quarantines a passing suite: plain pass, no QUARANTINED, rc 0, history pass"
new_fixture q0 || exit 1
typeset FIXQ0="${SCRATCH}/q0"
count_suite "${FIXQ0}/tests/unit/ok-q.test.zsh" 0 0 || exit 1
print -r -- "# header comment" "" "ok-q.test.zsh dderyl #9 ${TODAY} passing, listed for the test of the file" > "${FIXQ0}/tests/flaky-quarantine.txt"
run_par "${FIXQ0}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXQ0}/history.jsonl"
typeset WHYQ0=''
[[ "${RC}" == 0 ]] || WHYQ0+=" rc=${RC}(want 0)"
has_line 'ok-q.test.zsh passed (' || WHYQ0+=" no plain 'passed (' line"
has_line 'QUARANTINED' && WHYQ0+=" a QUARANTINED word is in the output"
hist_result "${FIXQ0}/history.jsonl" ok-q.test.zsh
[[ "${HR}" == pass ]] || WHYQ0+=" history result ${HR}(want pass)"
if [[ -z "${WHYQ0}" ]]; then test_pass "Q0 a valid file with today's expiry: plain pass, rc 0, history pass"; else test_fail "Q0 a passing quarantined suite prints a plain pass" "${WHYQ0# }"; fi

test_start "Q0b no quarantine file at all is an empty list: a passing suite passes, rc 0"
new_fixture q0b || exit 1
typeset FIXQ0B="${SCRATCH}/q0b"
count_suite "${FIXQ0B}/tests/unit/ok-q.test.zsh" 0 0 || exit 1
run_par "${FIXQ0B}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off
typeset WHYQ0B=''
[[ "${RC}" == 0 ]] || WHYQ0B+=" rc=${RC}(want 0)"
has_line 'ok-q.test.zsh passed (' || WHYQ0B+=" no plain 'passed (' line"
if [[ -z "${WHYQ0B}" ]]; then test_pass "Q0b a missing quarantine file is an empty list: rc 0"; else test_fail "Q0b a missing quarantine file is empty" "${WHYQ0B# }"; fi

test_start "Q1 serial: a quarantined suite that fails still runs (2 runs), prints QUARANTINED, is listed under the warning, rc 0, history fail"
new_fixture q1 || exit 1
typeset FIXQ1="${SCRATCH}/q1"
count_suite "${FIXQ1}/tests/unit/fl-bad.test.zsh" 3 3 || exit 1
print -r -- 'fl-bad.test.zsh dderyl #41 2099-12-31 known broken fixture' > "${FIXQ1}/tests/flaky-quarantine.txt"
run_par "${FIXQ1}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXQ1}/history.jsonl"
typeset WHYQ1=''
[[ "${RC}" == 0 ]] || WHYQ1+=" rc=${RC}(want 0)"
run_count "${FIXQ1}/state" fl-bad.test.zsh
(( RUNS == 2 )) || WHYQ1+=" runs=${RUNS}(want 2: the run and the rerun)"
has_line 'fl-bad.test.zsh QUARANTINED: failed (exit code: 3) and failed again on the rerun (exit code: 3); not failing the run' || WHYQ1+=" no QUARANTINED line"
has_line 'WARNING: 1 QUARANTINED suite(s) failed and are not failing the run' || WHYQ1+=" no QUARANTINED warning in the summary"
has_line '  QUARANTINED: fl-bad.test.zsh (dderyl #41 2099-12-31 known broken fixture)' || WHYQ1+=" not listed under the QUARANTINED warning"
has_line 'FAIL: ' && WHYQ1+=" a FAIL line is present"
hist_result "${FIXQ1}/history.jsonl" fl-bad.test.zsh
[[ "${HR}" == fail ]] || WHYQ1+=" history result ${HR}(want fail)"
if [[ -z "${WHYQ1}" ]]; then test_pass "Q1 serial: 2 runs, QUARANTINED line and warning, rc 0, history fail"; else test_fail "Q1 a quarantined failure does not fail the run (serial)" "${WHYQ1# }"; fi

test_start "Q2 pool (VDE_TEST_JOBS=3): the quarantined failing suite runs twice, QUARANTINED, rc 0; the passing suite alongside runs once"
new_fixture q2 || exit 1
typeset FIXQ2="${SCRATCH}/q2"
count_suite "${FIXQ2}/tests/unit/fl-bad.test.zsh" 3 3 || exit 1
count_suite "${FIXQ2}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
print -r -- 'fl-bad.test.zsh dderyl #41 2099-12-31 known broken fixture' > "${FIXQ2}/tests/flaky-quarantine.txt"
run_par "${FIXQ2}" VDE_TEST_JOBS=3 VDE_TEST_HISTORY_FILE="${FIXQ2}/history.jsonl"
typeset WHYQ2=''
[[ "${RC}" == 0 ]] || WHYQ2+=" rc=${RC}(want 0)"
run_count "${FIXQ2}/state" fl-bad.test.zsh
(( RUNS == 2 )) || WHYQ2+=" fl-bad runs=${RUNS}(want 2)"
run_count "${FIXQ2}/state" ok-a.test.zsh
(( RUNS == 1 )) || WHYQ2+=" ok-a runs=${RUNS}(want 1)"
has_line 'fl-bad.test.zsh QUARANTINED: failed (exit code: 3) and failed again on the rerun (exit code: 3); not failing the run' || WHYQ2+=" no QUARANTINED line"
has_line '  QUARANTINED: fl-bad.test.zsh (' || WHYQ2+=" not listed under the QUARANTINED warning"
has_line 'ok-a.test.zsh passed (' || WHYQ2+=" ok-a has no plain pass line"
has_line 'FAIL: ' && WHYQ2+=" a FAIL line is present"
if [[ -z "${WHYQ2}" ]]; then test_pass "Q2 pool: QUARANTINED, rc 0, fl-bad 2 runs, ok-a 1 run"; else test_fail "Q2 a quarantined failure does not fail the run (pool)" "${WHYQ2# }"; fi

# ---------------------------------------------------------------------------
# R1-R10: the repeat-flake gate, judged on a pre-seeded history
# ---------------------------------------------------------------------------

test_start "R1 serial, default window and threshold: 2 earlier flaky runs + this flaky run = 3 >= 3: rc 1, 'is a repeat flaker: FLAKY in 3 of the last', FAILED shows [REPEAT FLAKE: 3 of the last 3 runs]"
rep_fixture r1 7 0 2 || exit 1
typeset FIXR1="${FIXR}"
run_par "${FIXR1}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR1}/history.jsonl"
repeat_fail_findings 3 3
if [[ -z "${FWHY}" ]]; then test_pass "R1 3 of the last 3 runs: rc 1, repeat flaker message, REPEAT FLAKE entry, FAIL: 1 test suites failed"; else test_fail "R1 three flakes in the window fail the run" "${FWHY# }"; fi

test_start "R2 serial: 1 earlier flaky run + this flaky run = 2 < 3: rc 0, the FLAKY warning, no repeat flaker message"
rep_fixture r2 7 0 1 || exit 1
typeset FIXR2="${FIXR}"
run_par "${FIXR2}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR2}/history.jsonl"
typeset WHYR2=''
flaky_pass_findings
WHYR2="${FWHY}"
has_line 'WARNING: 1 FLAKY suite(s)' || WHYR2+=" no FLAKY warning in the summary"
if [[ -z "${WHYR2}" ]]; then test_pass "R2 2 flakes < 3: rc 0, FLAKY warning, no repeat flaker message"; else test_fail "R2 two flakes are below the default threshold" "${WHYR2# }"; fi

test_start "R3 serial: 3 earlier flaky runs but the suite passes cleanly this run: not judged, rc 0, a plain pass"
rep_fixture r3 0 0 3 || exit 1
typeset FIXR3="${FIXR}"
run_par "${FIXR3}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR3}/history.jsonl"
typeset WHYR3=''
[[ "${RC}" == 0 ]] || WHYR3+=" rc=${RC}(want 0)"
has_line 'fl-flaky.test.zsh passed (' || WHYR3+=" no plain 'passed (' line"
has_line 'repeat flaker' && WHYR3+=" a repeat flaker message is present (a run that does not flake is not judged)"
has_line 'FLAKY' && WHYR3+=" a FLAKY word is present"
if [[ -z "${WHYR3}" ]]; then test_pass "R3 no flake this run: not judged, rc 0, plain pass"; else test_fail "R3 a repeat flaker that passes this run is not judged" "${WHYR3# }"; fi

test_start "R4a serial, VDE_FLAKE_WINDOW_RUNS=2: 5 old flaky runs are outside the window (this run + 1 = 2 < 3): rc 0"
rep_fixture r4a 7 0 5 || exit 1
typeset FIXR4A="${FIXR}"
run_par "${FIXR4A}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR4A}/history.jsonl" VDE_FLAKE_WINDOW_RUNS=2
flaky_pass_findings
if [[ -z "${FWHY}" ]]; then test_pass "R4a the old flakes outside a 2-run window are not counted: rc 0"; else test_fail "R4a flakes outside the window are not counted" "${FWHY# }"; fi

test_start "R4b the same 5 old flaky runs with the default window (20): 6 of the last 6 runs: rc 1"
rep_fixture r4b 7 0 5 || exit 1
typeset FIXR4B="${FIXR}"
run_par "${FIXR4B}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR4B}/history.jsonl"
repeat_fail_findings 6 6
if [[ -z "${FWHY}" ]]; then test_pass "R4b the same history in the default window: rc 1, 6 of the last 6 runs"; else test_fail "R4b the same history counts inside the default window" "${FWHY# }"; fi

test_start "R5 serial: R1's history with fl-flaky quarantined: rc 0, 'is a repeat flaker (3 of the last 3 runs) but is quarantined', no FAILED entry"
rep_fixture r5 7 0 2 || exit 1
typeset FIXR5="${FIXR}"
print -r -- 'fl-flaky.test.zsh dderyl #7 2099-12-31 known flaky, tracked in the issue' > "${FIXR5}/tests/flaky-quarantine.txt"
run_par "${FIXR5}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR5}/history.jsonl"
typeset WHYR5=''
[[ "${RC}" == 0 ]] || WHYR5+=" rc=${RC}(want 0)"
has_line 'fl-flaky.test.zsh is a repeat flaker (3 of the last 3 runs) but is quarantined: dderyl #7 2099-12-31 known flaky, tracked in the issue' || WHYR5+=" no 'but is quarantined' warning"
has_line 'REPEAT FLAKE' && WHYR5+=" a REPEAT FLAKE entry is present"
has_line 'FLAKY: failed (exit code: 7), then passed on the rerun' || WHYR5+=" no FLAKY line"
if [[ -z "${WHYR5}" ]]; then test_pass "R5 quarantined repeat flaker: rc 0, quarantined warning"; else test_fail "R5 a quarantined repeat flaker does not fail the run" "${WHYR5# }"; fi

test_start "R6 serial, VDE_FLAKE_FAIL_THRESHOLD=2: R2's history (2 flaky of 2 runs) fails: rc 1"
rep_fixture r6 7 0 1 || exit 1
typeset FIXR6="${FIXR}"
run_par "${FIXR6}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR6}/history.jsonl" VDE_FLAKE_FAIL_THRESHOLD=2
repeat_fail_findings 2 2
if [[ -z "${FWHY}" ]]; then test_pass "R6 threshold 2: 2 of the last 2 runs fails the run"; else test_fail "R6 the threshold override is honoured" "${FWHY# }"; fi

test_start "R7 serial, VDE_TEST_HISTORY_FILE=off: the repeat check is skipped even though the suite is FLAKY: rc 0"
rep_fixture r7 7 0 2 || exit 1
typeset FIXR7="${FIXR}"
run_par "${FIXR7}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off
flaky_pass_findings
if [[ -z "${FWHY}" ]]; then test_pass "R7 no history: the repeat check is skipped, rc 0"; else test_fail "R7 without a history nothing is judged" "${FWHY# }"; fi

test_start "R7b serial, VDE_TEST_HISTORY_FILE=off with VDE_FLAKE_FAIL_THRESHOLD=1: the repeat check is still skipped (off really skips): rc 0"
rep_fixture r7b 7 0 0 || exit 1
typeset FIXR7B="${FIXR}"
run_par "${FIXR7B}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off VDE_FLAKE_FAIL_THRESHOLD=1
flaky_pass_findings
if [[ -z "${FWHY}" ]]; then test_pass "R7b history off with threshold 1: the repeat check is skipped, rc 0"; else test_fail "R7b off skips the repeat check even at threshold 1" "${FWHY# }"; fi

test_start "R8 serial: only this run's flaky suite is judged: ok-other (5 old flakes, passes now) does not fail the run"
rep_fixture r8 7 0 0 || exit 1
typeset FIXR8="${FIXR}"
count_suite "${FIXR8}/tests/unit/ok-other.test.zsh" 0 0 || exit 1
typeset -i i8
for (( i8 = 1; i8 <= 5; i8++ )); do
    seed_flake "${FIXR8}/history.jsonl" "S-r8-other-${i8}" ok-other.test.zsh flaky
done
run_par "${FIXR8}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR8}/history.jsonl"
typeset WHYR8=''
flaky_pass_findings
WHYR8="${FWHY}"
has_line 'ok-other.test.zsh passed (' || WHYR8+=" ok-other has no plain 'passed (' line"
if [[ -z "${WHYR8}" ]]; then test_pass "R8 only the flaky suite of this run is judged: rc 0, ok-other not judged"; else test_fail "R8 a suite that passes this run is not judged" "${WHYR8# }"; fi

# R9 and R10 use the same history as R1
typeset LOC_PROBE=''
LOC_PROBE="$(LC_ALL=en_DK.utf8 zsh -c 'printf "%.1f" 1.5' 2>/dev/null)"
if [[ "${LOC_PROBE}" != '1,5' ]]; then
    print -r -- "[SKIP] R9: no decimal-comma locale (en_DK.utf8) on this host; install the locales package and run locale-gen. R9 did not run and is not counted."
else
    test_start "R9 LC_ALL=en_DK.utf8, serial: R1's result (rc 1, 3 of the last 3 runs)"
    rep_fixture r9 7 0 2 || exit 1
    typeset FIXR9="${FIXR}"
    run_par "${FIXR9}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR9}/history.jsonl" LC_ALL=en_DK.utf8
    repeat_fail_findings 3 3
    if [[ -z "${FWHY}" ]]; then test_pass "R9 en_DK.utf8: rc 1, 3 of the last 3 runs"; else test_fail "R9 the repeat result holds under a decimal-comma locale" "${FWHY# }"; fi
fi

test_start "R10 pool (VDE_TEST_JOBS=3): R1's result (rc 1, 3 of the last 3 runs) with a passing suite alongside"
rep_fixture r10 7 0 2 || exit 1
typeset FIXR10="${FIXR}"
count_suite "${FIXR10}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${FIXR10}" VDE_TEST_JOBS=3 VDE_TEST_HISTORY_FILE="${FIXR10}/history.jsonl"
repeat_fail_findings 3 3
if [[ -z "${FWHY}" ]]; then test_pass "R10 pool: rc 1, 3 of the last 3 runs"; else test_fail "R10 the repeat result holds in the pool" "${FWHY# }"; fi

test_start "R12 history append FAILS (file chmod 444, 2 flaky lines seeded as in R1): rc 1, 'is a repeat flaker: FLAKY in 3 of the last 3 runs' (this run counted from memory), exactly one 'WARNING: cannot append to the run history' line"
if [[ "$(id -u)" == 0 ]]; then
    print -r -- "[SKIP] R12: running as root, which can append to a read-only file. R12 did not run and is not counted."
else
    rep_fixture r12 7 0 2 || exit 1
    typeset FIXR12="${FIXR}"
    chmod 444 "${FIXR12}/history.jsonl" || exit 1
    if { print -r -- 'probe' >> "${FIXR12}/history.jsonl"; } 2>/dev/null; then
        print -r -- "[SKIP] R12: a read-only chmod 444 file still accepts an append on this host. R12 did not run and is not counted."
    else
        run_par "${FIXR12}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR12}/history.jsonl"
        repeat_fail_findings 3 3
        typeset -i warn12=0
        typeset line12
        for line12 in "${(@f)OUT}"; do
            [[ "${line12}" == *'WARNING: cannot append to the run history'* ]] && warn12=$(( warn12 + 1 ))
        done
        (( warn12 == 1 )) || FWHY+=" ${warn12} 'cannot append' WARNING lines (want 1)"
        if [[ -z "${FWHY}" ]]; then test_pass "R12 failed append: rc 1, 3 of the last 3 runs counted from memory, one WARNING line"; else test_fail "R12 a history that cannot be written does not hide a repeat flaker" "${FWHY# }"; fi
    fi
fi

test_start "R13 no history file yet, VDE_FLAKE_FAIL_THRESHOLD=1, a fail-then-pass suite: this run counts: rc 1, '1 of the last 1 runs' (this run is the only run)"
new_fixture r13 || exit 1
typeset FIXR13="${SCRATCH}/r13"
count_suite "${FIXR13}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
typeset WHYR13=''
[[ -e "${FIXR13}/history.jsonl" ]] && WHYR13+=" the history file exists before the run"
run_par "${FIXR13}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR13}/history.jsonl" VDE_FLAKE_FAIL_THRESHOLD=1
repeat_fail_findings 1 1
WHYR13+="${FWHY}"
if [[ -z "${WHYR13}" ]]; then test_pass "R13 no earlier history: this run alone counts, rc 1, 1 of the last 1 runs"; else test_fail "R13 this run counts without a history file" "${WHYR13# }"; fi

test_start "R14 window boundary: window 3 (2 older flaky + 1 older clean + this flaky): the oldest flaky run is outside, count 2 < 3: rc 0; window 4 counts all: rc 1 (3 of the last 4 runs)"
typeset WHYR14='' w14
for w14 in 3 4; do
    new_fixture "r14-${w14}" || exit 1
    typeset FIXR14="${SCRATCH}/r14-${w14}"
    count_suite "${FIXR14}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
    seed_flake "${FIXR14}/history.jsonl" S-r14-a fl-flaky.test.zsh flaky
    seed_flake "${FIXR14}/history.jsonl" S-r14-b fl-flaky.test.zsh flaky
    seed_flake "${FIXR14}/history.jsonl" S-r14-c fl-flaky.test.zsh pass
    run_par "${FIXR14}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${FIXR14}/history.jsonl" VDE_FLAKE_WINDOW_RUNS="${w14}"
    FWHY=''
    if (( w14 == 3 )); then flaky_pass_findings; else repeat_fail_findings 3 4; fi
    [[ -z "${FWHY}" ]] || WHYR14+=" window ${w14}:${FWHY}"
done
if [[ -z "${WHYR14}" ]]; then test_pass "R14 window 3 excludes the oldest flaky run (rc 0); window 4 counts it (rc 1, 3 of the last 4 runs)"; else test_fail "R14 the window boundary counts the previous runs only" "${WHYR14# }"; fi

# ---------------------------------------------------------------------------
# R15: no history at all (no VDE_TEST_HISTORY_FILE, no git history): this run alone is counted from memory
# ---------------------------------------------------------------------------

no_history_file() {  # no_history_file FIXTURE: status 0 when no *.jsonl file exists anywhere under the fixture
    local -a jl=( "$1"/**/*.jsonl(N) )
    (( ${#jl} == 0 ))
}

test_start "R15 no history at all (VDE_TEST_HISTORY_FILE unset, non-repo fixture, no history file): (a) default threshold 3: rc 0, FLAKY warning; (b) VDE_FLAKE_FAIL_THRESHOLD=1: rc 1, '1 of the last 1 runs', '[REPEAT FLAKE: 1 of the last 1 runs]', no history file created"
typeset WHYR15=''
new_fixture r15a || exit 1
typeset FIXR15A="${SCRATCH}/r15a"
count_suite "${FIXR15A}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
run_par "${FIXR15A}" VDE_TEST_JOBS=1
flaky_pass_findings
[[ -z "${FWHY}" ]] || WHYR15+=" (a):${FWHY}"
has_line 'WARNING: 1 FLAKY suite(s)' || WHYR15+=" (a): no FLAKY warning in the summary"
no_history_file "${FIXR15A}" || WHYR15+=" (a): a history file was created"

new_fixture r15b || exit 1
typeset FIXR15B="${SCRATCH}/r15b"
count_suite "${FIXR15B}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
run_par "${FIXR15B}" VDE_TEST_JOBS=1 VDE_FLAKE_FAIL_THRESHOLD=1
repeat_fail_findings 1 1
[[ -z "${FWHY}" ]] || WHYR15+=" (b):${FWHY}"
no_history_file "${FIXR15B}" || WHYR15+=" (b): a history file was created"

if [[ -z "${WHYR15}" ]]; then test_pass "R15 no history: (a) threshold 3 rc 0 with FLAKY warning; (b) threshold 1 rc 1 as repeat flaker of 1 of the last 1 runs, no history file"; else test_fail "R15 with no history this run is still counted from memory" "${WHYR15# }"; fi

# ---------------------------------------------------------------------------
# R11: VDE_FLAKE_WINDOW_RUNS and VDE_FLAKE_FAIL_THRESHOLD must be whole numbers from 1 to 9999
# ---------------------------------------------------------------------------

test_start "R11 VDE_FLAKE_WINDOW_RUNS and VDE_FLAKE_FAIL_THRESHOLD of 0, 10000 or x: exit 2 with the error line, no suite runs; 9999 is accepted"
new_fixture r11 || exit 1
typeset FIXR11="${SCRATCH}/r11"
count_suite "${FIXR11}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
typeset WHYR11='' var11 val11
for var11 in VDE_FLAKE_WINDOW_RUNS VDE_FLAKE_FAIL_THRESHOLD; do
    for val11 in 0 10000 x; do
        run_par "${FIXR11}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off "${var11}=${val11}"
        [[ "${RC}" == 2 ]] || WHYR11+=" ${var11}=${val11}: rc=${RC}(want 2)"
        has_line "ERROR: ${var11} must be a whole number from 1 to 9999" || WHYR11+=" ${var11}=${val11}: no error line"
        no_suite_ran "${FIXR11}/state" || WHYR11+=" ${var11}=${val11}: a suite ran"
    done
done
run_par "${FIXR11}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE=off VDE_FLAKE_WINDOW_RUNS=9999 VDE_FLAKE_FAIL_THRESHOLD=9999
[[ "${RC}" == 0 ]] || WHYR11+=" 9999 values: rc=${RC}(want 0)"
has_line 'must be a whole number' && WHYR11+=" 9999 values: an error line is present"
if [[ -z "${WHYR11}" ]]; then test_pass "R11 0, 10000 and x exit 2 with the error line before any suite runs; 9999 is accepted"; else test_fail "R11 the flake window and threshold are whole numbers from 1 to 9999" "${WHYR11# }"; fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
