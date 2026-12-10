#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the Sovereign runner enforces the unit suite time budget (Signet #779, TS-10 step 1).
#
# The judging itself is bin/vde-test-budget.zsh (tests/unit/test-budget.test.zsh pins every rule). This suite proves the
# WIRING: the real runner, in a stub root (stub audit, stub suites, stub docker, no containers, no network), calls the
# tool on its own timing rows and a verdict of the tool fails or passes the run. The budget of the stub root is 0 seconds,
# and the stub suite holds for 0.2 s (zselect, never sleep), so it is over the budget.
#
# Cases:
#   R1  budget 0, the suite is not listed: the run fails (rc 1), the output names "unit suite time budget" and the suite.
#   R2  budget 0, the suite is listed with a cap above its time: the run passes (rc 0) and the output says it was justified.
#   R3  the policy budget (150), a fast suite: the run passes and the output says it is within the budget.
#   R4  a root without bin/vde-test-budget.zsh (nothing to enforce): the run is not failed by the budget gate.
#   R5  an invalid list (a cap that is not a number): the run fails and the output names the entry.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi
typeset ROOT="${VDE_ROOT_DIR}"
typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/runner-budget.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

typeset OUT='' RC=0

# new_fixture NAME BUDGET WITH_TOOL: SCRATCH/NAME holds the REAL runner and lib, a stub audit, one stub suite a.test.zsh,
# a stub docker, tests/test-policy.conf with the budget, and (WITH_TOOL=1) the real bin/vde-test-budget.zsh
new_fixture() {
    local f="${SCRATCH}/$1"
    mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" || return 1
    cp "${ROOT}/tests/run-sovereign-tests.zsh" "${f}/tests/run-sovereign-tests.zsh" || return 1
    cp "${ROOT}/lib/vde-test-env" "${f}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh"
    print -l -- '#!/usr/bin/env zsh' 'zmodload zsh/zselect' 'zselect -t 20' 'exit 0' > "${f}/tests/unit/a.test.zsh"
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh"
    print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature"
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker"
    print -r -- "UNIT_SUITE_BUDGET_SECONDS=$2" > "${f}/tests/test-policy.conf"
    (( $3 )) && cp "${ROOT}/bin/vde-test-budget.zsh" "${f}/bin/vde-test-budget.zsh"
    chmod +x "${f}/bin/"*.zsh "${f}/tests/unit/"*.test.zsh "${f}/tests/integration/"*.test.zsh "${f}/stubs/docker"
    return 0
}
# run_in FIXTURE: OUT (colour codes removed) and RC of the runner, serial, no rerun, a clean environment
run_in() {
    local fix="${SCRATCH}/$1" raw
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:/usr/bin:/bin" VDE_TEST_JOBS=1 VDE_FLAKE_RERUN=0 \
        VDE_TEST_HISTORY_FILE=off zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="$(print -r -- "${raw%RC=*}" | sed 's/\x1b\[[0-9;]*m//g')"
}
expect() {  # expect LABEL WANT_RC FRAGMENT...
    local label="$1" want="$2" f miss=""; shift 2
    test_start "${label}"
    for f in "$@"; do [[ "${OUT}" == *"${f}"* ]] || miss+=" [${f}]"; done
    if [[ "${RC}" == "${want}" && -z "${miss}" ]]; then test_pass "${label}"
    else test_fail "${label}" "rc ${RC} (wanted ${want}); missing:${miss}; tail: ${${(f)OUT}[-6,-1]//$'\n'/ | }"; fi
}

new_fixture r1 0 1 && run_in r1
expect "R1 budget 0 and the suite not listed: the run fails and names the budget and the suite" 1 "unit suite time budget" "a.test.zsh"

new_fixture r2 0 1 && print -r -- 'a.test.zsh 50 owner #779 2999-01-01 stub suite is slower than budget zero' > "${SCRATCH}/r2/tests/unit-budget-exceptions.txt" && run_in r2
expect "R2 budget 0 and the suite listed above its time: the run passes and says it was justified" 0 "1 justified"

new_fixture r3 150 1 && run_in r3
expect "R3 the policy budget and a fast suite: the run passes and says it is within the budget" 0 "within 150 s"

new_fixture r4 0 0 && run_in r4
test_start "R4 a root without the tool: the budget does not fail the run"
[[ "${RC}" == 0 && "${OUT}" != *"unit suite time budget"* ]] && test_pass "R4" || test_fail "R4" "rc ${RC}; ${${(f)OUT}[-4,-1]//$'\n'/ | }"

new_fixture r5 0 1 && print -r -- 'a.test.zsh 5x owner #779 2999-01-01 bad cap' > "${SCRATCH}/r5/tests/unit-budget-exceptions.txt" && run_in r5
expect "R5 an invalid list fails the run and names the entry" 1 "unit suite time budget" "a.test.zsh" "cap"

print -r -- "runner-budget: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
