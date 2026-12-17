#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# The words a unit suite uses to read as living documentation (#937): a feature, its scenarios, and sentences about what
# is true of the project. A sentence is written apart from the check that backs it:
#
#   feature "The toolset is documented"
#   scenario "Every script has a page"
#   it "The reference lists each script" check_reference_lists_scripts
#   it_finds_nothing "No page names a removed script" removed_names_in_pages
#   spec_summary                      # the last command of main: the counts, and the suite's status
#
# Checks run in a subshell: what they set is not seen by the suite. test_pass, test_fail and test_start are defined here
# too, for tests/lib/wiring-check.zsh.

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0

# The layout, in this one place.
typeset -gA SPEC_FORMAT=(
    feature  'Feature: %s'
    scenario '  Scenario: %s'
    pass     '    [PASS] %s'
    fail     '    [FAIL] %s'
    detail   '      %s'
)

# The verdict mark is coloured on a terminal, or when VDE_SPEC_COLOR=1 is set before this file is sourced.
if [[ -t 1 || "${VDE_SPEC_COLOR:-}" == 1 ]]; then
    SPEC_FORMAT[pass]=$'    \e[0;32m[PASS]\e[0m %s'
    SPEC_FORMAT[fail]=$'    \e[0;31m[FAIL]\e[0m %s'
fi

spec_line() { print -r -- "${SPEC_FORMAT[$1]/\%s/$2}"; }
feature() { spec_line feature "$1"; }
scenario() { spec_line scenario "$1"; }

test_start() { :; }
test_pass() {
    spec_line pass "$1"
    (( ++TESTS_PASSED ))
    return 0
}
test_fail() {
    local line
    spec_line fail "$1"
    if [[ -n "${2:-}" ]]; then
        for line in "${(@f)2}"; do spec_line detail "$line"; done
    fi
    (( ++TESTS_FAILED ))
    return 0
}

# _spec_judge RULE SENTENCE [CHECK [ARG...]]: run CHECK and report SENTENCE. RULE "status": status 0 passes.
# RULE "silent": status 0 and no output passes.
_spec_judge() {
    local rule="$1" sentence="$2" out
    local -i rc=0
    shift 2
    (( $# )) || { test_fail "$sentence" "no check was given"; return 0; }
    # The trailing "x" keeps blank lines, which command substitution would otherwise drop.
    out="$("$@" 2>&1; rc=$?; print -rn -- x; exit $rc)" || rc=$?
    out="${out%x}"
    if (( rc == 0 )) && [[ "$rule" == status || -z "$out" ]]; then
        test_pass "$sentence"
    else
        test_fail "$sentence" "exit ${rc}: ${out}"
    fi
}

# it SENTENCE CHECK [ARG...]: the sentence passes when CHECK ends with status 0.
it() { _spec_judge status "$@"; }

# it_finds_nothing SENTENCE CHECK [ARG...]: the sentence passes when CHECK ends with status 0 AND prints nothing.
it_finds_nothing() { _spec_judge silent "$@"; }

# A run that checked nothing is a failure.
spec_summary() {
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 && TESTS_PASSED > 0 ))
}
