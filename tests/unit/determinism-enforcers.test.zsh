#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for the #778 acceptance bullet "the document says which layer enforces which rule, so no rule is stated without an
# enforcer". Each of the ten determinism rules of the Testing Policy (docs/development/testing.md, "Determinism rules") names its
# enforcer in its own bullet: a tool ("Enforced ...", or "Partly enforced ..." where a tool covers only part of the rule) or, where
# no tool checks it, the reviewer checklist ("Review rule"). The reviewer skill must in fact check the determinism rules, since every
# "Review rule" relies on it, and the layer table must carry the row for the rules no tool checks.
#
# The suite reads the two documents directly (VDE_ROOT_DIR names the root when it is set), so a mutation harness copy can judge it.
#   DE1  the Determinism rules subsection has ten bullets
#   DE2  every bullet names its enforcer (one result per bullet that does not)
#   DE3  the reviewer skill checks the determinism rules
#   DE4  the layer table has the row for the rules no tool checks, and it is Implemented

typeset -r ROOT="${VDE_ROOT_DIR:-${0:A:h:h:h}}"
typeset -r DOC="${ROOT}/docs/development/testing.md"
typeset -r REVIEWER="${ROOT}/.gemini/SKILLS/reviewer.md"
typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P -- "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

# section <heading>: the lines of the subsection that starts with that heading, up to the next heading
section() {
    typeset line inside=0
    while IFS= read -r line; do
        if (( inside )) && [[ "${line}" == '#'* ]]; then break; fi
        [[ "${line}" == "$1" ]] && inside=1
        (( inside )) && print -r -- "${line}"
    done < "${DOC}"
}

main() {
    [[ -r "${DOC}" && -r "${REVIEWER}" ]] || { test_fail "the documents" "cannot read ${DOC} or ${REVIEWER}"; return; }
    typeset -a bullets=( "${(@f)$(section '### Determinism rules' | grep -E '^- ')}" )
    typeset line
    typeset -i n=0 owned=0
    test_start "DE1: the Determinism rules are ten bullets"
    if (( ${#bullets} == 10 )); then test_pass "DE1: the Determinism rules are ten bullets"
    else test_fail "DE1" "found ${#bullets}"; fi
    test_start "DE2: every determinism rule names its enforcer"
    for line in "${bullets[@]}"; do
        n+=1
        if [[ "${line}" == *Enforced* || "${line}" == *"Partly enforced"* || "${line}" == *"Review rule"* ]]; then owned+=1
        else test_fail "DE2 rule ${n}" "no 'Enforced', 'Partly enforced' or 'Review rule' in: ${line[1,90]}"; fi
    done
    if (( n > 0 && owned == n )); then test_pass "DE2: every determinism rule names its enforcer (${owned} of ${n})"
    else test_fail "DE2" "${owned} of ${n}"; fi
    test_start "DE3: the reviewer skill checks the determinism rules"
    if grep -qF -- 'determinism rules' "${REVIEWER}"; then test_pass "DE3: the reviewer skill checks the determinism rules"
    else test_fail "DE3" "no mention in ${REVIEWER:t}"; fi
    test_start "DE4: the layer table has the row for the determinism rules no tool checks, Implemented"
    if grep -E '^\| Determinism rules that no tool checks, so they are review rules' "${DOC}" | grep -qE '\| Implemented \|$'; then
        test_pass "DE4: the layer table has the row for the determinism rules no tool checks, Implemented"
    else test_fail "DE4" "no such row, or its status is not Implemented"; fi
}

main "$@"
print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
