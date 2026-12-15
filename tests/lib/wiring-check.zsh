#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# Wiring-check helpers the unit suites share (#935). Source this file from a suite; do not copy its functions into the suite.
# It expects the suite to define test_pass and test_fail (and the TESTS_PASSED / TESTS_FAILED counters they move), as every
# unit suite does. Each message is defined ONCE here, so rewording it is one edit, and each suite's own pin of the wording is
# typed apart from the builder (tests/unit/wiring-check-lib.test.zsh pins this library the same way).

# The message a checker prints for a fragment the text does not hold.
diag_fragment_missing() { print -r -- "fragment missing: ${1}"; }

# missing_frags TEXT FRAG...: prints one "PROBLEM: <message>" line per fragment that TEXT does not hold (case-sensitive,
# substring). The output is the verdict; the status is always 0.
missing_frags() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing "$frag")"
    done
    return 0
}

# missing_frags_bare TEXT FRAG...: prints each fragment that TEXT does not hold, bare, one per line (case-sensitive, substring).
# For the suites whose expect_frags words its own failure message around the list; missing_frags is the "PROBLEM: ..." form.
missing_frags_bare() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] || print -r -- "${frag}"
    done
    return 0
}

# wiring_present_markers BUILDER TEXT MARKER...: prints one "PROBLEM: <message>" line per MARKER that TEXT holds, ignoring case in the
# text and in the marker. The message is whatever the function BUILDER prints for "MARKER POSITION" (the marker and its 1-based
# position in the list), so a suite words its own message and may name the position instead of the marker. The status is always 0.
wiring_present_markers() {
    local builder="$1" text="${(L)2}" marker
    local -i n=0
    shift 2
    for marker in "$@"; do
        (( ++n ))
        [[ "$text" == *"${(L)marker}"* ]] && print -r -- "PROBLEM: $("$builder" "$marker" "$n")"
    done
    return 0
}

# wiring_expect_flag PREFIX LABEL NEEDLE OUT: passes when OUT holds NEEDLE; otherwise fails naming the needle and what was printed.
# The reported name is "PREFIX: LABEL".
wiring_expect_flag() {
    local prefix="$1" label="$2" needle="$3" out="$4"
    if [[ "$out" == *"$needle"* ]]; then
        test_pass "${prefix}: ${label}"
    else
        test_fail "${prefix}: ${label}" "expected diagnostic '${needle}', got: ${out:-<nothing>}"
    fi
}

# wiring_expect_wording PREFIX LABEL WANT GOT: pins a diagnostic builder's output (GOT) to a wording typed in the test (WANT), apart
# from the builder. The other pins take their needle from the builder, so a builder that was emptied or reworded would still match
# them; this one does not. An exact match. The reported name is "PREFIX: wording of LABEL".
wiring_expect_wording() {
    local prefix="$1" label="$2" want="$3" got="$4"
    if [[ "$got" == "$want" ]]; then
        test_pass "${prefix}: wording of ${label}"
    else
        test_fail "${prefix}: wording of ${label}" "expected '${want}', got: ${got:-<nothing>}"
    fi
}

# wiring_expect_changed PREFIX LABEL BEFORE AFTER: guards a mutation against being a no-op. Returns 1, after failing the check,
# when AFTER equals BEFORE (a vacuous control); otherwise prints nothing and returns 0.
wiring_expect_changed() {
    local prefix="$1" label="$2" before="$3" after="$4"
    if [[ "$before" == "$after" ]]; then
        test_fail "${prefix}: ${label}" "substitution did not change the text (vacuous control)"
        return 1
    fi
    return 0
}
