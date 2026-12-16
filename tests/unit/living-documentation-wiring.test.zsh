#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the standing order that the unit suites read as living documentation (#937): the policy states it, the
# agent rule points at it, and each statement a reader of the guides depends on is present. The guides (User's Guide,
# Getting Started, Developer's Handbook) are generated from the suites' display text, so the order must be stated once,
# in docs/development/testing.md, and pointed at from .gemini/RULES/testing.md.

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr ROOT="${_VDE_SELF:A:h:h:h}"
typeset -gr POLICY='docs/development/testing.md'
typeset -gr RULE='.gemini/RULES/testing.md'
typeset -gr HEADING='### Suites read as living documentation (binding)'

# Each statement the subsection must carry, as a fixed fragment.
typeset -ga POLICY_FRAGS=(
    'reads like the Proof of Life'
    'what is true of the project'
    'written apart from the check code'
    'to be generated from'
    "User's Guide"
    'Getting Started guide'
    "Developer's Handbook"
    'tests/scripts/generate_user_guide.py'
    'only the structure'
    'backed by a test'
    'shown to fail on a violating fixture'
    'no mythos'
    'not built yet'
)

# The diagnostic texts the checkers print. Each is defined ONCE here: a checker prints it and the pin that proves it builds
# its needle from the same function.
diag_fragment_missing() { print -r -- "fragment missing: ${1}"; }
diag_no_heading() { print -r -- "no '${HEADING}' subsection"; }

# section TEXT: the lines of the subsection HEADING, up to the next heading of level 2 or 3.
section() {
    local line
    local -i on=0
    while IFS= read -r line; do
        if (( on )); then
            [[ "$line" == '## '* || "$line" == '### '* ]] && break
            print -r -- "$line"
        elif [[ "$line" == "${HEADING}" ]]; then
            on=1
        fi
    done <<< "$1"
}

# policy_problems TEXT: one PROBLEM line per statement the subsection lacks (or one for a missing subsection).
policy_problems() {
    local sec frag
    sec="$(section "$1")"
    [[ -n "${sec}" ]] || { print -r -- "PROBLEM: $(diag_no_heading)"; return 0; }
    for frag in "${POLICY_FRAGS[@]}"; do
        [[ "${sec}" == *"${frag}"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing "${frag}")"
    done
    return 0
}

# rule_problems TEXT: one PROBLEM line when no single bullet of the agent rule names the subsection AND links to it (the heading
# and the path anywhere else in the file do not count).
typeset -gr RULE_LINK='](../../docs/development/testing.md#suites-read-as-living-documentation-binding)'
rule_problems() {
    local line
    while IFS= read -r line; do
        [[ "$line" == *'Suites read as living documentation'* && "$line" == *"${RULE_LINK}"* ]] && return 0
    done <<< "$1"
    print -r -- "PROBLEM: $(diag_fragment_missing 'Suites read as living documentation')"
    return 0
}

expect_clean() {
    local label="$1" out="$2"
    test_start "${label}"
    [[ -z "${out}" ]] && test_pass "${label}" || test_fail "${label}" "${out//$'\n'/ | }"
}
expect_flag() {
    local label="$1" needle="$2" out="$3"
    test_start "${label}"
    [[ "${out}" == *"${needle}"* ]] && test_pass "${label}" || test_fail "${label}" "wanted [${needle}], got [${out//$'\n'/ | }]"
}

main() {
    local policy rule
    print -r -- "Feature: Suites read as living documentation"
    [[ -f "${ROOT}/${POLICY}" && -f "${ROOT}/${RULE}" ]] || { test_fail "files" "${POLICY} or ${RULE} is missing"; return 1; }
    policy="$(<"${ROOT}/${POLICY}")"
    rule="$(<"${ROOT}/${RULE}")"

    expect_clean "Scenario: the Testing Policy states the standing order that suites read as living documentation" "$(policy_problems "${policy}")"
    expect_clean "Scenario: the agent testing rule points at that subsection" "$(rule_problems "${rule}")"

    # L3: the checkers can fail, and each pin names the right statement.
    local mutated frag
    for frag in "${POLICY_FRAGS[@]}"; do
        mutated="${policy//${frag}/}"
        [[ "${mutated}" != "${policy}" ]] || { test_fail "Scenario: the Testing Policy loses '${frag}' (the sample must differ from the real text)" "the fragment is not in the policy (vacuous control)"; continue; }
        expect_flag "Scenario: the Testing Policy loses the statement '${frag}' and the loss is noticed" "$(diag_fragment_missing "${frag}")" "$(policy_problems "${mutated}")"
    done
    mutated="${policy//${HEADING}/### Something else}"
    expect_flag "Scenario: the Testing Policy loses the subsection and the loss is noticed" "$(diag_no_heading)" "$(policy_problems "${mutated}")"
    expect_flag "Scenario: the agent rule names the subsection in one bullet and links it in another, and that is noticed" "$(diag_fragment_missing 'Suites read as living documentation')" "$(rule_problems "Suites read as living documentation"$'\n'"see ${RULE_LINK}")"
    expect_flag "Scenario: the agent rule links the policy without the anchor of the subsection, and that is noticed" "$(diag_fragment_missing 'Suites read as living documentation')" "$(rule_problems "Suites read as living documentation (../../docs/development/testing.md)")"
    expect_flag "Scenario: the agent rule has no pointer to the subsection and that is noticed" "$(diag_fragment_missing 'Suites read as living documentation')" "$(rule_problems "no pointer here")"

    # L4: the wording of each builder, typed here apart from the builder.
    [[ "$(diag_fragment_missing x)" == "fragment missing: x" ]] && test_pass "Scenario: the message for a missing statement reads fragment missing, then the statement" || test_fail "L4 diag_fragment_missing" "reworded"
    [[ "$(diag_no_heading)" == "no '### Suites read as living documentation (binding)' subsection" ]] && test_pass "Scenario: the message for a missing subsection names the subsection" || test_fail "L4 diag_no_heading" "reworded"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
