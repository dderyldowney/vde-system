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

# --- The shape of a suite: setup, tests, cleanup (#978) ----------------------------------------------------------------------
# A suite names its three parts and hands them to suite_run, as the last command of the file:
#
#   setup()   { ...make the folders, start what the tests need... }
#   tests()   { feature "..."; scenario "..."; it "..." check; spec_summary }
#   cleanup() { ...stop what setup started, remove what it made... }
#   suite_run setup tests cleanup
#   exit $?
#
# The cleanup runs once, on every way the suite can end: the tests finish, a sentence fails, the tests call exit, the setup
# fails half way (so it must cope with a setup that did only part of its work), or INT, TERM or HUP arrives (the status is then
# 128 plus the signal). An EXIT trap set inside main does not run when the suite is killed by TERM, so a suite does not rely on
# one. A cleanup that fails fails the suite: whatever it left is a leftover. A signal that arrives while the suite waits for a
# program it started in the foreground is handled when that program ends (zsh runs a trap between commands).
typeset -g _SUITE_CLEANUP=""
typeset -gi _SUITE_CLEANED=0 _SUITE_LEVEL=0

# Runs the cleanup once, and only in the shell that called suite_run: zsh runs the exit hooks of a subshell too, and every
# sentence's check runs in one (a command substitution), so without the level a check would run the cleanup under the tests.
# A suite that uses the test environment (lib/vde-test-env) has its scratch base removed right after its cleanup, so the cleanup
# still has the base; this function does that itself because zsh runs only the first exit hook when exit is called from inside a
# function. The cleanup runs in a subshell: a `return` it runs while the shell is exiting would end this function early.
_suite_clean_up() {
    local cleanup_status=0
    if (( ZSH_SUBSHELL == _SUITE_LEVEL && ! _SUITE_CLEANED )); then
        _SUITE_CLEANED=1
        ( "${_SUITE_CLEANUP}" ) || cleanup_status=$?
        if (( ${+functions[vde_test_env_leave]} )); then vde_test_env_leave; fi
    fi
    return "${cleanup_status}"
}

_suite_leave_on_signal() { _suite_clean_up; exit $(( 128 + $1 )); }

# While a suite runs, exit is this function: it runs the cleanup first and then ends with the status the tests asked for, or with
# the cleanup's own status when the tests asked for 0 and the cleanup failed. An exit hook cannot do this: zsh cannot change the
# status from a hook once a `return` in the cleanup has run.
_suite_exit() {
    local asked=${1:-$?} cleanup_status=0
    _suite_clean_up || cleanup_status=$?
    (( asked == 0 && cleanup_status != 0 )) && asked=${cleanup_status}
    builtin exit "${asked}"
}

suite_run() {      # suite_run <setup function> <tests function> <cleanup function>
    local setup="$1" tests="$2" tests_status=0 cleanup_status=0
    _SUITE_CLEANUP="$3"
    _SUITE_CLEANED=0
    _SUITE_LEVEL=${ZSH_SUBSHELL}
    TRAPHUP() { _suite_leave_on_signal 1; }
    TRAPINT() { _suite_leave_on_signal 2; }
    TRAPTERM() { _suite_leave_on_signal 15; }
    functions[exit]='_suite_exit "$@"'
    # The hook is the backstop for an end the code above does not see (builtin exit). It is first in the list: zsh may run only
    # the first hook.
    zshexit_functions=( _suite_clean_up ${zshexit_functions:#_suite_clean_up} )
    if "${setup}"; then
        "${tests}" || tests_status=$?
    else
        print -r -- "the suite's setup failed: ${setup}"
        tests_status=1
    fi
    _suite_clean_up || cleanup_status=$?
    (( tests_status )) && return "${tests_status}"
    return "${cleanup_status}"
}

# A run that checked nothing is a failure.
spec_summary() {
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 && TESTS_PASSED > 0 ))
}
