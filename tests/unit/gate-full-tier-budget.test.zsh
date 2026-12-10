#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# Hermetic: the gate exports the private word list path and the maintainer may set the require flag; this suite runs the real gate in a fixture.
vde_test_env_clear_private_list

# Unit Tests for issue #779 (TS-10 step 2a): the full tier of githooks/gate-tree.zsh enforces FULL_TIER_BUDGET_SECONDS.
#
#   The gate's budget is VDE_FULL_TIER_BUDGET_SECONDS, default 1500 (the tooling default that tests/test-policy.conf mirrors;
#   tests/unit/testing-policy-wiring.test.zsh pins the two equal). The gate does not read the policy file. When the full tier
#   passes every step but its total time (the number the gate prints as "[gate] full tier finished in <n>s") is above the
#   budget, the gate exits 6 and names the budget and the time. A failing step keeps its own exit code (the budget is only
#   judged on a tier that passed). The fast tier is not judged. A value that is not a whole number above zero cannot be
#   used: the gate could not run (exit 4). The status 6 is named by vde_gate_step_name (lib/vde-gate-commits).
#
# Cases:
#   B1  a tier within the budget exits 0 and prints the budget line
#   B2  a tier over the budget exits 6 and prints the time and the budget
#   B3  a failing step over the budget keeps its own exit code (3)
#   B4  a budget that is not a whole number above zero (abc, 0, 1.5, empty) exits 4 and runs no step
#   B5  the policy file is not read: a tests/test-policy.conf with a budget of 1 does not make a quick tier fail
#   B6  the fast tier is not judged against the full-tier budget, even when it takes longer than the budget
#   B7  vde_gate_step_name names status 6 as the full tier budget
#
# The fixture stubs the audit, the suite runner and python3 (no container, no network). The slow stub waits with
# zselect, never sleep. Nothing is written outside the scratch area of lib/vde-test-env.

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export VDE_GATE_HISTORY_FILE=off

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
# check LABEL DETAIL STATUS: passes when STATUS is 0.
check() { if (( $3 == 0 )); then test_pass "$1"; else test_fail "$1" "$2"; fi }

typeset -g GFIX="" OUT="" RC=0

# has_line PATTERN: some line of OUT matches the glob PATTERN (the exact line text, with * where the time varies).
has_line() {
    local l
    for l in "${(@f)OUT}"; do [[ "${l}" == ${~1} ]] && return 0; done
    return 1
}

# make_fixture SLOW_MS SUITE_RC [AUDIT_MS]: a gate fixture whose Sovereign suite stub waits SLOW_MS milliseconds (zselect) and
# exits SUITE_RC; the audit stub waits AUDIT_MS (default 0).
make_fixture() {
    local slow_ms="$1" suite_rc="$2" audit_ms="${3:-0}" f
    GFIX="$(mktemp -d "$(vde_test_env_dir)/fix.XXXXXX")" || return 1
    mkdir -p "${GFIX}/githooks" "${GFIX}/lib" "${GFIX}/bin" "${GFIX}/tests/features/core-infrastructure" "${GFIX}/stubs" "${GFIX}/callerhome" || return 1
    cp "${VDE_ROOT_DIR}/githooks/gate-tree.zsh" "${GFIX}/githooks/" || return 1
    for f in vde-test-env vde-gate-commits vde-junit-timing vde-security-dir vde-gate-history; do
        cp "${VDE_ROOT_DIR}/lib/${f}" "${GFIX}/lib/" || return 1
    done
    print -r -- 'feature stub' > "${GFIX}/tests/features/core-infrastructure/proof-of-life-the-contract.feature"
    print -r -- "#!/usr/bin/env zsh
zmodload zsh/zselect
zselect -t \$(( ${audit_ms} / 10 ))
exit 0" > "${GFIX}/bin/vde-enforce-uap.zsh"
    print -r -- "#!/usr/bin/env zsh
zmodload zsh/zselect
zselect -t \$(( ${slow_ms} / 10 ))
exit ${suite_rc}" > "${GFIX}/tests/run-sovereign-tests.zsh"
    print -r -- $'#!/usr/bin/env zsh\nif [[ "$1" == -c ]]; then exit 0; fi\nexit 0' > "${GFIX}/stubs/python3"
    chmod +x "${GFIX}/stubs/python3" "${GFIX}/bin/vde-enforce-uap.zsh" "${GFIX}/tests/run-sovereign-tests.zsh" || return 1
    ( cd -- "${GFIX}" && git init -q . && git -c user.name=fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m fixture ) || return 1
}

# set_budget VALUE: the budget the next run_gate gives the gate (VDE_FULL_TIER_BUDGET_SECONDS).
typeset -g BUDGET_ENV=""
set_budget() { BUDGET_ENV="$1"; }

# run_gate TIER: the gate in the fixture with the stubs first on PATH. Sets OUT and RC.
run_gate() {
    local -a budget=()
    [[ -n "${BUDGET_ENV}" ]] && budget=( "VDE_FULL_TIER_BUDGET_SECONDS=${BUDGET_ENV}" )
    OUT="$( cd -- "${GFIX}" && env -i HOME="${GFIX}/callerhome" PATH="${GFIX}/stubs:${PATH}" TMPDIR="$(vde_test_env_dir)" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null VDE_GATE_HISTORY_FILE=off "${budget[@]}" \
        zsh githooks/gate-tree.zsh "$1" < /dev/null 2>&1 )"
    RC=$?
}

main() {
    local v

    test_start "B1 a full tier within the budget exits 0 and prints the budget line"
    make_fixture 0 0 || { test_fail "B1 fixture" "cannot build"; return 1; }
    set_budget 1000
    run_gate full
    check "B1 exit 0 (got ${RC})" "${OUT[1,300]}" $(( RC == 0 ? 0 : 1 ))
    check "B1 prints the budget line" "${OUT[1,300]}" $(has_line '\[gate\] full tier within the budget of 1000s'; print $?)

    test_start "B2 a full tier over the budget exits 6 and prints the time and the budget"
    make_fixture 2500 0 || { test_fail "B2 fixture" "cannot build"; return 1; }
    set_budget 1
    run_gate full
    check "B2 exit 6 (got ${RC})" "${OUT[1,300]}" $(( RC == 6 ? 0 : 1 ))
    check "B2 names the budget" "${OUT[1,400]}" $(has_line '*over the budget of 1s*'; print $?)

    test_start "B3 a failing step over the budget keeps its own exit code"
    make_fixture 2500 1 || { test_fail "B3 fixture" "cannot build"; return 1; }
    set_budget 1
    run_gate full
    check "B3 exit 3 (got ${RC})" "${OUT[1,300]}" $(( RC == 3 ? 0 : 1 ))

    test_start "B4 a budget that is not a whole number above zero exits 4 and runs no step"
    for v in abc 0 1.5 -3 ' 5'; do
        make_fixture 0 0 || { test_fail "B4 fixture" "cannot build"; return 1; }
        set_budget "${v}"
        run_gate full
        check "B4 value [${v}] exits 4 (got ${RC})" "${OUT[1,300]}" $(( RC == 4 ? 0 : 1 ))
        check "B4 value [${v}] ran no step" "${OUT[1,300]}" $(has_line '\[gate\] Sovereign Audit finished*'; print $(( $? == 0 ? 1 : 0 )))
    done

    test_start "B5 the policy file is not read"
    make_fixture 2500 0 || { test_fail "B5 fixture" "cannot build"; return 1; }
    print -r -- "FULL_TIER_BUDGET_SECONDS=1" > "${GFIX}/tests/test-policy.conf"
    set_budget ""
    run_gate full
    check "B5 exit 0 (got ${RC})" "${OUT[1,300]}" $(( RC == 0 ? 0 : 1 ))
    check "B5 uses the default budget of 1500s" "${OUT[1,300]}" $(has_line '\[gate\] full tier within the budget of 1500s'; print $?)

    test_start "B6 the fast tier is not judged, even when it takes longer than the budget"
    make_fixture 0 0 2500 || { test_fail "B6 fixture" "cannot build"; return 1; }
    set_budget 1
    run_gate fast
    check "B6 exit 0 (got ${RC})" "${OUT[1,300]}" $(( RC == 0 ? 0 : 1 ))
    check "B6 the fast tier took longer than the budget (the audit step reports 2s or more)" "${OUT[1,300]}" $(has_line '\[gate\] Sovereign Audit finished in [2-9].*'; print $?)

    test_start "B7 vde_gate_step_name names status 6"
    source "${VDE_ROOT_DIR}/lib/vde-gate-commits" || { test_fail "B7 source" "cannot load lib/vde-gate-commits"; return 1; }
    local named; named="$(vde_gate_step_name 6)"
    check "B7 status 6 is named as the full tier budget (got [${named}])" "${named}" $([[ "${named}" == "the full tier budget" ]]; print $?)

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
