#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"

# run_tool TIMING_TEXT LIST_TEXT [extra args...]: runs the tool on a fixture; today is fixed so no case depends on the clock
run_tool() {
    local timing="$1" list="$2"; shift 2
    print -rn -- "${timing}" > "${SCRATCH}/timing.txt"
    print -rn -- "${list}" > "${SCRATCH}/exceptions.txt"
    OUT="$("${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 "$@" 2>&1)"; RC=$?
}

# expect LABEL WANT_RC [FRAGMENT...]: the last run exited WANT_RC and its output holds every fragment
expect() {
    local label="$1" want="$2" f miss=""; shift 2
    test_start "${label}"
    for f in "$@"; do [[ "${OUT}" == *"${f}"* ]] || miss+=" [${f}]"; done
    if (( RC == want )) && [[ -z "${miss}" ]]; then test_pass "${label}"
    else test_fail "${label}" "rc ${RC} (wanted ${want}); missing:${miss}; output: ${OUT//$'\n'/ | }"; fi
}

main() {
    # Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
    source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

    # Unit Tests: bin/vde-test-budget.zsh, the enforcement of the unit suite time budget (Signet #779, TS-10 step 1).
    #
    # The tool reads the timing file of the Sovereign runner ("<seconds> <containers> <suite>" per line), the budget
    # (UNIT_SUITE_BUDGET_SECONDS) and tests/unit-budget-exceptions.txt, a list of justified exceptions modelled on the
    # quarantine file: "<suite> <cap-seconds> <owner> <#issue> <expiry YYYY-MM-DD> <reason...>". Rules, each with a case:
    #   B1  a unit suite over the budget and not listed fails the run (the error names the suite and its seconds).
    #   B2  a listed suite over the budget and under its cap passes.
    #   B3  a listed suite over its own cap fails (the error names the suite and the cap).
    #   B4  an entry whose cap is not above the budget is an error (it justifies nothing: delete it).
    #   B5  an expired entry (UTC) is an error; the same entry the day before it expires is accepted.
    #   B6  a malformed entry is an error naming the suite: too few fields, a cap that is not a whole number, an issue not
    #       written #<digits>, a date that is not a real YYYY-MM-DD, a name with a path, a name that is not *.test.zsh.
    #   B7  an entry naming a suite that does not exist under tests/unit is an error; a duplicate entry is an error.
    #   B8  seconds written with a decimal comma (200,4) are read as 200.4: a comma locale changes nothing.
    #   B9  a suite outside tests/unit (an integration suite) in the timing file is not judged.
    #   B10 ratchet: with --base FILE (the list on the base branch) an entry whose cap is higher than the same entry's cap in
    #       the base fails; an equal or lower cap passes; an entry new to the list passes.
    #   B18 closing date: with --base, when the BASE list says "# closed-to-new-entries-after: DATE" and today (UTC) is after DATE, an
    #       entry that is not in the base list is an error; the list's own directive may only move earlier and cannot be removed.
    #   (B6e and B6f use names that exist, so only the name rule can reject them; B10d is the boundary of the ratchet.)
    #   B11 an empty list and a missing list are the same: no exceptions; a comment and blank lines are ignored.
    #   B12 the default budget is 150 and does NOT come from tests/test-policy.conf (the tooling defaults mirror the policy file and
    #       the wiring test pins the match); --budget and VDE_UNIT_SUITE_BUDGET_SECONDS override it.
    #   B14 a rerun row (name[rerun]) is summed with the first run before the budget and the cap are judged.
    #   B15 a value-taking option without a value is a usage error, never a loop; B16 an unreadable list or base is an error;
    #   B17 a leading-zero cap is decimal under OCTAL_ZEROES.
    #   B13 controls: a fixture with every rule satisfied passes, so each failure above is caused by its own defect alone.
    #
    # Everything runs in a scratch root made with mktemp; nothing outside it is touched.

    if [[ -z "${VDE_ROOT_DIR}" ]]; then
        export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"
    fi
    typeset ROOT="${VDE_ROOT_DIR}"
    typeset TOOL="${ROOT}/bin/vde-test-budget.zsh"

    typeset -i TESTS_PASSED=0 TESTS_FAILED=0
    if [[ -t 1 ]]; then
        typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
    else
        typeset GREEN='' RED='' YELLOW='' RESET=''
    fi
    test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
    test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
    test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

    typeset -g SCRATCH
    # One scratch root per run (.gemini/RULES/scratch.md): the fixture lives under the root vde_test_env_enter made.
    SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || { print -u2 "no scratch root"; exit 1; }
    SCRATCH="$(mktemp -d "${SCRATCH}/test-budget.XXXXXX")" || { print -u2 "cannot make a fixture dir"; exit 1; }
    trap 'rm -rf -- "${SCRATCH}"' EXIT INT TERM
    mkdir -p "${SCRATCH}/tests/unit" "${SCRATCH}/tests/integration"
    for s in slow-one fast-one other-one; do : > "${SCRATCH}/tests/unit/${s}.test.zsh"; done
    : > "${SCRATCH}/tests/integration/vm-lifecycle-integration.test.zsh"
    : > "${SCRATCH}/tests/unit/helper.zsh"
    # The policy file says 100: the tool must NOT read it (the tooling defaults mirror the file, never the other way round).
    print -r -- 'UNIT_SUITE_BUDGET_SECONDS=100' > "${SCRATCH}/tests/test-policy.conf"

    typeset OUT RC

    typeset GOOD_TIMING=$'10.0 0 fast-one.test.zsh\n20.0 0 other-one.test.zsh\n'
    typeset OVER_TIMING=$'200.4 0 slow-one.test.zsh\n10.0 0 fast-one.test.zsh\n'
    typeset GOOD_ENTRY=$'slow-one.test.zsh 300 owner #779 2026-12-31 runs other suites in variants\n'

    [[ -x "${TOOL}" ]] || { test_start "setup"; test_fail "setup" "${TOOL} does not exist or is not executable"; }

    run_tool "${GOOD_TIMING}" ""
    expect "B13 control: nothing over budget and an empty list passes" 0
    run_tool "${OVER_TIMING}" "${GOOD_ENTRY}"
    expect "B13b control: an over-budget suite with a valid entry passes" 0

    run_tool "${OVER_TIMING}" ""
    expect "B1 an over-budget unlisted suite fails and is named" 1 "slow-one.test.zsh" "200.4"

    run_tool "${OVER_TIMING}" "${GOOD_ENTRY}"
    expect "B2 a listed suite over the budget and under its cap passes" 0

    run_tool $'320.0 0 slow-one.test.zsh\n' "${GOOD_ENTRY}"
    expect "B3 a listed suite over its own cap fails and the cap is named" 1 "slow-one.test.zsh" "cap 300"

    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 150 owner #779 2026-12-31 not above the budget\n'
    expect "B4 an entry whose cap is not above the budget is an error" 1 "slow-one.test.zsh" "not above the budget"

    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 300 owner #779 2026-12-09 expired\n'
    expect "B5a an expired entry is an error" 1 "slow-one.test.zsh" "expired"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 300 owner #779 2026-12-10 expires today\n'
    expect "B5b an entry expiring today is accepted" 0

    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 300 owner #779 2026-12-31\n'
    expect "B6a too few fields (no reason) is an error" 1 "slow-one.test.zsh"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 3x0 owner #779 2026-12-31 r\n'
    expect "B6b a cap that is not a whole number is an error" 1 "slow-one.test.zsh" "cap"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 300 owner 779 2026-12-31 r\n'
    expect "B6c an issue not written #<digits> is an error" 1 "slow-one.test.zsh" "issue"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 300 owner #779 2026-02-31 r\n'
    expect "B6d a date that is not a real date is an error" 1 "slow-one.test.zsh" "date"
    run_tool "${GOOD_TIMING}" $'../unit/slow-one.test.zsh 300 owner #779 2026-12-31 r\n'
    expect "B6e a name with a path that resolves to a real suite is still an error" 1 "../unit/slow-one.test.zsh" "without a path"
    run_tool "${GOOD_TIMING}" $'helper.zsh 300 owner #779 2026-12-31 r\n'
    expect "B6f an existing file that is not *.test.zsh is still an error" 1 "helper.zsh" "without a path"

    run_tool "${GOOD_TIMING}" $'no-such.test.zsh 300 owner #779 2026-12-31 r\n'
    expect "B7a an entry for a suite that does not exist is an error" 1 "no-such.test.zsh"
    run_tool "${GOOD_TIMING}" "${GOOD_ENTRY}${GOOD_ENTRY}"
    expect "B7b a duplicate entry is an error" 1 "slow-one.test.zsh" "duplicate"

    run_tool $'200,4 0 slow-one.test.zsh\n' ""
    expect "B8 seconds with a decimal comma are read as 200.4 (over the budget)" 1 "slow-one.test.zsh" "200.4"

    run_tool $'900.0 0 vm-lifecycle-integration.test.zsh\n' ""
    expect "B9 a suite outside tests/unit is not judged" 0

    print -rn -- "$GOOD_ENTRY" > "${SCRATCH}/base.txt"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 400 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base.txt"
    expect "B10a a cap higher than the base's cap fails" 1 "slow-one.test.zsh" "raised"
    run_tool "${GOOD_TIMING}" $'slow-one.test.zsh 250 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base.txt"
    expect "B10b a lower cap than the base's passes" 0
    run_tool "${GOOD_TIMING}" "${GOOD_ENTRY}" --base "${SCRATCH}/base.txt"
    expect "B10d an equal cap to the base's passes" 0
    run_tool "${GOOD_TIMING}" $'other-one.test.zsh 250 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base.txt"
    expect "B10c an entry new to the list passes" 0

    # B18 closing date: the base list carries "# closed-to-new-entries-after: DATE"; after that day (UTC) an entry that is not in the base list is an error
    local CL='# closed-to-new-entries-after:'
    print -rn -- "${CL} 2026-12-05"$'\n'"${GOOD_ENTRY}" > "${SCRATCH}/base-closed.txt"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-05"$'\n'"${GOOD_ENTRY}"$'other-one.test.zsh 250 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base-closed.txt"
    expect "B18a a new entry after the closing date is an error" 1 "other-one.test.zsh" "closed" "2026-12-05"
    print -rn -- "${CL} 2026-12-10"$'\n'"${GOOD_ENTRY}" > "${SCRATCH}/base-lastday.txt"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-10"$'\n'"${GOOD_ENTRY}"$'other-one.test.zsh 250 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base-lastday.txt"
    expect "B18b a new entry ON the closing date is accepted (the rule is after the date)" 0
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-05"$'\n'"${GOOD_ENTRY}" --base "${SCRATCH}/base-closed.txt"
    expect "B18c a closed list with the same entries passes" 0
    run_tool "${GOOD_TIMING}" "${GOOD_ENTRY}" --base "${SCRATCH}/base-closed.txt"
    expect "B18d removing the closing directive is an error" 1 "closed-to-new-entries-after" "removed"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-20"$'\n'"${GOOD_ENTRY}" --base "${SCRATCH}/base-closed.txt"
    expect "B18e moving the closing date later is an error" 1 "closed-to-new-entries-after" "later"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-01"$'\n'"${GOOD_ENTRY}" --base "${SCRATCH}/base-closed.txt"
    expect "B18f moving the closing date earlier passes" 0
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-01"$'\n'"${GOOD_ENTRY}"$'other-one.test.zsh 250 owner #779 2026-12-31 r\n' --base "${SCRATCH}/base.txt"
    expect "B18g a base without a directive: adding the directive and a new entry passes" 0
    run_tool "${GOOD_TIMING}" "${CL} soon"$'\n'"${GOOD_ENTRY}"
    expect "B18h a closing date that is not a real date is an error" 1 "closing date"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-05"$'\n'"${CL} 2026-12-06"$'\n'"${GOOD_ENTRY}"
    expect "B18i two closing directives are an error" 1 "closed-to-new-entries-after" "twice"
    run_tool "${GOOD_TIMING}" "${CL} 2026-12-05"$'\n'"${GOOD_ENTRY}"$'other-one.test.zsh 250 owner #779 2026-12-31 r\n'
    expect "B18j without --base the closing rule is not judged (the base is what closes a list)" 0
    test_start "B19 the committed list closes itself: it carries the closed-to-new-entries-after line with a real date"
    local closing_line; closing_line="$(grep -E '^# closed-to-new-entries-after: [0-9]{4}-[0-9]{2}-[0-9]{2}$' "${ROOT}/tests/unit-budget-exceptions.txt")"
    [[ -n "${closing_line}" ]] && test_pass "B19 the committed budget list carries the closing line" || test_fail "B19" "no closing line in tests/unit-budget-exceptions.txt"

    run_tool "${GOOD_TIMING}" $'# a comment\n\n'
    expect "B11a comments and blank lines are ignored" 0
    rm -f "${SCRATCH}/exceptions.txt"
    OUT="$("${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    expect "B11b a missing list is an empty list" 0

    run_tool "${OVER_TIMING}" "" --budget 300
    expect "B12a --budget overrides the default (the same input passes at 300)" 0
    run_tool $'200.4 0 slow-one.test.zsh\n' ""
    expect "B12b the default budget is 150, not the 100 of the policy file the tool must not read" 1 "150"
    run_tool $'120.0 0 slow-one.test.zsh\n' ""
    expect "B12c a 120 s suite passes at the default: the tool ignores tests/test-policy.conf" 0
    OUT="$(VDE_UNIT_SUITE_BUDGET_SECONDS=300 "${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    print -rn -- $'200.4 0 slow-one.test.zsh\n' > "${SCRATCH}/timing.txt"
    OUT="$(VDE_UNIT_SUITE_BUDGET_SECONDS=300 "${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    expect "B12d VDE_UNIT_SUITE_BUDGET_SECONDS overrides the default" 0

    # B14: a rerun is another attempt of the same suite; the attempts are judged together
    run_tool $'100.0 0 slow-one.test.zsh\n60.0 0 slow-one.test.zsh[rerun]\n' ""
    expect "B14a the first run and the rerun are summed (160 s over the budget)" 1 "slow-one.test.zsh" "160"
    run_tool $'100.0 0 slow-one.test.zsh\n60.0 0 slow-one.test.zsh[rerun]\n' "${GOOD_ENTRY}"
    expect "B14b the summed time of a listed suite is judged against its cap" 0
    run_tool $'200.0 0 slow-one.test.zsh\n120.0 0 slow-one.test.zsh[rerun]\n' "${GOOD_ENTRY}"
    expect "B14c the summed time over the cap fails (320 s over cap 300)" 1 "slow-one.test.zsh" "cap 300"

    # B15: a value-taking option with no value is a usage error (exit 2), never a hang
    for opt in --timing --exceptions --budget --root --base --today; do
        OUT="$(timeout 10 "${TOOL}" "${opt}" 2>&1)"; RC=$?
        expect "B15 ${opt} without a value exits 2 and says usage" 2 "usage"
    done

    # B16: a list that exists but cannot be read is an error, not an empty list (skipped when the caller can read everything)
    if (( EUID != 0 )); then
        run_tool "${GOOD_TIMING}" "${GOOD_ENTRY}"
        chmod 000 "${SCRATCH}/exceptions.txt"
        OUT="$("${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
        chmod 600 "${SCRATCH}/exceptions.txt"
        expect "B16a an existing list that cannot be read is an error" 1 "cannot read"
        run_tool "${GOOD_TIMING}" "${GOOD_ENTRY}" --base "${SCRATCH}/no-such-base.txt"
        expect "B16b a --base that does not exist is an error, never an empty base" 1 "cannot read" "no-such-base.txt"
    fi

    # B17: a cap written with a leading zero is decimal even under OCTAL_ZEROES (0300 is 300, not 192)
    print -rn -- $'200.4 0 slow-one.test.zsh\n' > "${SCRATCH}/timing.txt"
    print -rn -- $'slow-one.test.zsh 0300 owner #779 2026-12-31 r\n' > "${SCRATCH}/exceptions.txt"
    OUT="$(zsh -o OCTAL_ZEROES "${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    expect "B17 a leading-zero cap is read as decimal under OCTAL_ZEROES" 0
    print -rn -- $'slow-one.test.zsh 08 owner #779 2026-12-31 r\n' > "${SCRATCH}/exceptions.txt"
    OUT="$(zsh -o OCTAL_ZEROES "${TOOL}" --timing "${SCRATCH}/timing.txt" --exceptions "${SCRATCH}/exceptions.txt" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    expect "B17b a cap of 08 is a valid whole number (not above the budget: the error says so, not an arithmetic error)" 1 "not above the budget"

    print -r -- "test-budget: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
