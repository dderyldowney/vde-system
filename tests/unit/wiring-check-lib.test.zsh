#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list

# Unit tests for tests/lib/wiring-check.zsh, the one home of the wiring-check helpers the unit suites share (#935): the
# fragment-missing message builder, the missing-fragments checker and the expect_flag / expect_changed assertions.
# Each wording below is typed here on purpose: it pins the library's output apart from the library's own builder.

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr LIB="${_VDE_SELF:A:h:h}/lib/wiring-check.zsh"

# Fails the named check when function FN is not defined, so a missing library reads as a FAIL naming it, never as a crash.
have_fn() {
    (( $+functions[$1] )) && return 0
    test_fail "$2" "function ${1} is not defined (is ${LIB:t} sourced?)"
    return 1
}

# Runs ASSERTION in a subshell-free way and reports the pass and fail counters it moved, as "P F".
counters_after() {
    local -i p0=TESTS_PASSED f0=TESTS_FAILED
    "$@" > /dev/null
    REPLY="$(( TESTS_PASSED - p0 )) $(( TESTS_FAILED - f0 ))"
    TESTS_PASSED=p0 TESTS_FAILED=f0
}

main() {
    local out lines
    local -i rc
    test_start "W1 the library file exists and sources cleanly"
    if [[ -f "${LIB}" ]]; then
        source "${LIB}" && test_pass "W1 ${LIB:t} sourced" || test_fail "W1" "sourcing ${LIB:t} failed"
    else
        test_fail "W1" "${LIB:t} is missing from tests/lib"
    fi

    test_start "W2 diag_fragment_missing words the message once"
    if have_fn diag_fragment_missing "W2"; then
        [[ "$(diag_fragment_missing 'abc def')" == "fragment missing: abc def" ]] \
            && test_pass "W2 message is 'fragment missing: <fragment>'" \
            || test_fail "W2" "got [$(diag_fragment_missing 'abc def')]"
    fi

    test_start "W3 missing_frags prints nothing when every fragment is present"
    if have_fn missing_frags "W3"; then
        out="$(missing_frags 'one two three' one 'two thr' three)"
        [[ -z "${out}" ]] && test_pass "W3 no problem for a text that holds every fragment" \
            || test_fail "W3" "expected nothing, got [${out}]"

        test_start "W4 missing_frags prints one PROBLEM line per missing fragment, in list order"
        out="$(missing_frags 'one two three' one nine two ten)"
        [[ "${out}" == $'PROBLEM: fragment missing: nine\nPROBLEM: fragment missing: ten' ]] \
            && test_pass "W4 the two absent fragments are named, the present ones are not" \
            || test_fail "W4" "got [${out//$'\n'/ | }]"

        test_start "W5 missing_frags matches case-sensitively and by substring"
        out="$(missing_frags 'Hello World' hello 'o W')"
        [[ "${out}" == 'PROBLEM: fragment missing: hello' ]] \
            && test_pass "W5 'hello' is missing, 'o W' is found" \
            || test_fail "W5" "got [${out//$'\n'/ | }]"

        test_start "W6 missing_frags reports every fragment against an empty text and succeeds"
        out="$(missing_frags '' a b)"
        [[ "${out}" == $'PROBLEM: fragment missing: a\nPROBLEM: fragment missing: b' ]] \
            && test_pass "W6 both fragments reported for an empty text" \
            || test_fail "W6" "got [${out//$'\n'/ | }]"
        missing_frags '' a > /dev/null
        (( $? == 0 )) && test_pass "W6 the checker's status is 0 (the output is the verdict)" \
            || test_fail "W6" "status was $?"
    fi

    test_start "W13 missing_frags_bare prints each missing fragment on its own line, with no prefix"
    if have_fn missing_frags_bare "W13"; then
        out="$(missing_frags_bare 'one two three' one nine two ten)"
        [[ "${out}" == $'nine\nten' ]] \
            && test_pass "W13 the two absent fragments are printed bare, in list order" \
            || test_fail "W13" "got [${out//$'\n'/ | }]"

        test_start "W14 missing_frags_bare prints nothing when every fragment is present"
        out="$(missing_frags_bare 'one two three' one 'two thr')"
        [[ -z "${out}" ]] && test_pass "W14 no output for a text that holds every fragment" \
            || test_fail "W14" "expected nothing, got [${out}]"

        test_start "W15 missing_frags_bare matches case-sensitively and by substring, as missing_frags does"
        out="$(missing_frags_bare 'Hello World' hello 'o W')"
        [[ "${out}" == 'hello' ]] && test_pass "W15 'hello' is missing, 'o W' is found" \
            || test_fail "W15" "got [${out//$'\n'/ | }]"
    fi

    test_start "W7 wiring_expect_flag passes when the output holds the needle and labels with the prefix"
    if have_fn wiring_expect_flag "W7"; then
        lines="$(wiring_expect_flag "Z9" "a label" "needle" "xx needle yy")"
        [[ "${lines}" == *"[PASS]"*"Z9: a label" ]] \
            && test_pass "W7 PASS line carries the prefix and the label" \
            || test_fail "W7" "got [${lines}]"

        test_start "W8 wiring_expect_flag fails, naming needle and output, when the needle is absent"
        lines="$(wiring_expect_flag "Z9" "a label" "needle" "something else")"
        [[ "${lines}" == *"[FAIL]"*"Z9: a label: expected diagnostic 'needle', got: something else" ]] \
            && test_pass "W8 FAIL line names the needle and what was printed" \
            || test_fail "W8" "got [${lines}]"

        test_start "W9 wiring_expect_flag says <nothing> for an empty output"
        lines="$(wiring_expect_flag "Z9" "a label" "needle" "")"
        [[ "${lines}" == *"got: <nothing>" ]] \
            && test_pass "W9 an empty output reads <nothing>" \
            || test_fail "W9" "got [${lines}]"

        test_start "W10 wiring_expect_flag moves the caller's counters (pass +1, then fail +1)"
        counters_after wiring_expect_flag "Z9" "l" "n" "n"
        [[ "${REPLY}" == "1 0" ]] && test_pass "W10 a hit adds one pass" || test_fail "W10 hit" "counters moved [${REPLY}]"
        counters_after wiring_expect_flag "Z9" "l" "n" "x"
        [[ "${REPLY}" == "0 1" ]] && test_pass "W10 a miss adds one fail" || test_fail "W10 miss" "counters moved [${REPLY}]"
    fi

    test_start "W16 wiring_expect_wording passes when a builder's output equals the wording typed in the test"
    if have_fn wiring_expect_wording "W16"; then
        lines="$(wiring_expect_wording "Z9" "a message" "is gone" "is gone")"
        [[ "${lines}" == *"[PASS]"*"Z9: wording of a message" ]] \
            && test_pass "W16 PASS line is named 'wording of <label>' under the prefix" \
            || test_fail "W16" "got [${lines}]"

        test_start "W17 wiring_expect_wording fails, showing both wordings, when the builder says something else"
        lines="$(wiring_expect_wording "Z9" "a message" "is gone" "is missing")"
        [[ "${lines}" == *"[FAIL]"*"Z9: wording of a message: expected 'is gone', got: is missing" ]] \
            && test_pass "W17 FAIL line names the wording wanted and the wording built" \
            || test_fail "W17" "got [${lines}]"

        test_start "W18 wiring_expect_wording fails for an emptied builder and says <nothing>"
        lines="$(wiring_expect_wording "Z9" "a message" "is gone" "")"
        [[ "${lines}" == *"[FAIL]"*"got: <nothing>" ]] \
            && test_pass "W18 an emptied builder is caught" \
            || test_fail "W18" "got [${lines}]"

        test_start "W19 wiring_expect_wording is an exact match, not a substring match"
        lines="$(wiring_expect_wording "Z9" "a message" "is gone" "it is gone now")"
        [[ "${lines}" == *"[FAIL]"* ]] \
            && test_pass "W19 a longer builder output is not accepted" \
            || test_fail "W19" "got [${lines}]"
    fi

    test_start "W22 wiring_present_markers prints one PROBLEM line per held marker, built by the given builder from the marker and its position"
    if have_fn wiring_present_markers "W22"; then
        pm_builder() { print -r -- "held ${1} at ${2}"; }
        out="$(wiring_present_markers pm_builder 'one two three' one nine three)"
        [[ "${out}" == $'PROBLEM: held one at 1\nPROBLEM: held three at 3' ]] \
            && test_pass "W22 the held markers are reported with their 1-based position, the absent one is not" \
            || test_fail "W22" "got [${out//$'\n'/ | }]"

        test_start "W23 wiring_present_markers matches ignoring case, in the text and in the marker"
        out="$(wiring_present_markers pm_builder 'Hello WORLD' world HELLO)"
        [[ "${out}" == $'PROBLEM: held world at 1\nPROBLEM: held HELLO at 2' ]] \
            && test_pass "W23 both markers are found whatever their case" \
            || test_fail "W23" "got [${out//$'\n'/ | }]"

        test_start "W24 wiring_present_markers prints nothing when no marker is held, and succeeds"
        out="$(wiring_present_markers pm_builder 'one two' nine ten)"; rc=$?
        [[ -z "${out}" && ${rc} -eq 0 ]] && test_pass "W24 no output, status 0" || test_fail "W24" "rc=${rc} output [${out}]"
    fi

    test_start "W20 wiring_expect_wording moves the caller's counters (pass +1 on an exact match, fail +1 otherwise)"
    if have_fn wiring_expect_wording "W20"; then
        counters_after wiring_expect_wording "Z9" "l" "want" "want"
        [[ "${REPLY}" == "1 0" ]] && test_pass "W20 an exact match adds one pass" || test_fail "W20 hit" "counters moved [${REPLY}]"
        counters_after wiring_expect_wording "Z9" "l" "want" "other"
        [[ "${REPLY}" == "0 1" ]] && test_pass "W20 a different wording adds one fail" || test_fail "W20 miss" "counters moved [${REPLY}]"
    fi

    test_start "W21 wiring_expect_changed moves the caller's counters only for a vacuous control"
    if have_fn wiring_expect_changed "W21"; then
        counters_after wiring_expect_changed "Z9" "l" "before" "after"
        [[ "${REPLY}" == "0 0" ]] && test_pass "W21 a changed text moves no counter" || test_fail "W21 changed" "counters moved [${REPLY}]"
        counters_after wiring_expect_changed "Z9" "l" "same" "same"
        [[ "${REPLY}" == "0 1" ]] && test_pass "W21 a vacuous control adds one fail" || test_fail "W21 vacuous" "counters moved [${REPLY}]"
    fi

    test_start "W11 wiring_expect_changed is silent and succeeds when the text changed"
    if have_fn wiring_expect_changed "W11"; then
        lines="$(wiring_expect_changed "Z9" "a label" "before" "after")"; rc=$?
        [[ -z "${lines}" && ${rc} -eq 0 ]] \
            && test_pass "W11 no output, status 0 for a changed text" \
            || test_fail "W11" "rc=${rc} output [${lines}]"

        test_start "W12 wiring_expect_changed fails and returns 1 for an unchanged text (a vacuous control)"
        lines="$(wiring_expect_changed "Z9" "a label" "same" "same")"; rc=$?
        [[ "${lines}" == *"[FAIL]"*"Z9: a label: substitution did not change the text (vacuous control)" && ${rc} -eq 1 ]] \
            && test_pass "W12 vacuous control is failed under the prefix, status 1" \
            || test_fail "W12" "rc=${rc} output [${lines}]"
    fi

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
