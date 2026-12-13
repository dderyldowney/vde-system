#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the runner gives every pooled suite, and every rerun of one, its own scratch HOME (determinism rule 4, Refs #778).
#
# A suite that runs in the pool must never see the HOME of the person or job that started the runner: it would read and write
# their real dotfiles. The runner sets HOME to a per-suite scratch directory for the first run and for the rerun. A stub suite
# records the HOME it sees; the runner runs in the same stub fixture as tests/unit/runner-history.test.zsh.
#
#   HM1 pool (VDE_TEST_JOBS=3): the suite's HOME is set, is not the caller's HOME, and is an existing directory.
#   HM2 pool rerun: a suite that fails once and then passes sees a scratch HOME on both runs, neither is the caller's HOME,
#       and the two differ.

typeset ROOT="${0:A:h:h:h}"
typeset RUNNER_SRC="${ROOT}/tests/run-sovereign-tests.zsh"
typeset LIBENV_SRC="${ROOT}/lib/vde-test-env"
typeset -g OUT='' RC=0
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
SCRATCH="$(mktemp -d "${SCRATCH}/runner-history.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

# ---------------------------------------------------------------------------
# Harness (as runner-flaky.test.zsh)
# ---------------------------------------------------------------------------

new_fixture() {  # new_fixture NAME -> SCRATCH/NAME: the REAL runner and lib, a stub audit, a stub integration suite, a stub docker; no unit suites yet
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


# ---------------------------------------------------------------------------
# Cases
# ---------------------------------------------------------------------------

home_suite() {  # home_suite FILE FIRST_RC: records the HOME it sees, one line per run, in RP_STATE/home.<suite>; exits FIRST_RC on the first run, 0 after
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "typeset -i first_rc=$2"
        cat <<'STUB'
typeset f="${RP_STATE}/home.${0:t}"
print -r -- "${HOME-UNSET}" >> "${f}"
[[ -d "${HOME}" ]] && print -r -- "dir" >> "${f}.isdir" || print -r -- "nodir" >> "${f}.isdir"
typeset -i n="$(wc -l < "${f}")"
(( n == 1 )) && exit ${first_rc}
exit 0
STUB
    } > "$1" && chmod +x "$1"
}

# scratch_home FIX HOME ISDIR: status 0 when HOME is set, is not the caller's HOME, exists, and lies inside the fixture's TMPDIR
scratch_home() {
    [[ -n "$2" && "$2" != UNSET && "$2" != "$1/callerhome" && "$3" == dir && "$2" == "$1/tmproot/"* ]]
}

# HM1
test_start "HM1 pool: two suites each get an existing scratch HOME inside the fixture's TMPDIR, not the caller's, and not the same one"
FIX1="${SCRATCH}/hm1"; new_fixture hm1 && home_suite "${FIX1}/tests/unit/a-home.test.zsh" 0 && home_suite "${FIX1}/tests/unit/c-home.test.zsh" 0
run_par "${FIX1}" VDE_TEST_JOBS=3 VDE_TEST_HISTORY_FILE=off
hma="$(<"${FIX1}/state/home.a-home.test.zsh")"; hmad="$(<"${FIX1}/state/home.a-home.test.zsh.isdir")"
hmc="$(<"${FIX1}/state/home.c-home.test.zsh")"; hmcd="$(<"${FIX1}/state/home.c-home.test.zsh.isdir")"
if [[ "${RC}" == 0 ]] && scratch_home "${FIX1}" "${hma}" "${hmad}" && scratch_home "${FIX1}" "${hmc}" "${hmcd}" && [[ "${hma}" != "${hmc}" ]]; then
    test_pass "HM1 pool: two suites, two different scratch HOMEs inside the fixture's TMPDIR (runner rc 0)"
else
    test_fail "HM1 pool: scratch HOME per suite" "runner rc ${RC}; HOMEs seen: '${hma}' (${hmad}) and '${hmc}' (${hmcd}); caller HOME: ${FIX1}/callerhome"
fi

# HM2
test_start "HM2 pool rerun: both runs of a failing-then-passing suite get an existing scratch HOME inside the fixture's TMPDIR, and different ones"
FIX2="${SCRATCH}/hm2"; new_fixture hm2 && home_suite "${FIX2}/tests/unit/b-home.test.zsh" 1
run_par "${FIX2}" VDE_TEST_JOBS=3 VDE_TEST_HISTORY_FILE=off
hm2=( "${(@f)$(<"${FIX2}/state/home.b-home.test.zsh")}" )
hm2d=( "${(@f)$(<"${FIX2}/state/home.b-home.test.zsh.isdir")}" )
if [[ "${RC}" == 0 ]] && (( ${#hm2} == 2 && ${#hm2d} == 2 )) && scratch_home "${FIX2}" "${hm2[1]}" "${hm2d[1]}" && scratch_home "${FIX2}" "${hm2[2]}" "${hm2d[2]}" && [[ "${hm2[1]}" != "${hm2[2]}" ]]; then
    test_pass "HM2 pool rerun: two runs, two different scratch HOMEs inside the fixture's TMPDIR (runner rc 0)"
else
    test_fail "HM2 pool rerun: scratch HOME on both runs" "runner rc ${RC}; HOMEs seen (${#hm2}): ${hm2[*]} (${hm2d[*]}); caller HOME: ${FIX2}/callerhome"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
