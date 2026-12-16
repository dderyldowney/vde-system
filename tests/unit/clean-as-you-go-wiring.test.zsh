#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The shared wiring-check helpers (diag_fragment_missing, missing_frags, wiring_expect_flag, wiring_expect_changed): #935.
source "${0:A:h:h}/lib/wiring-check.zsh" || exit 1

# Wiring test for the project-wide principle "Clean as you go and stay isolated" (issue #844). Every agent cleans up
# what it creates outside the files it was asked to edit, keeps scratch in one mktemp directory under /tmp/vde-XXXXXX,
# never runs (by hand or as a probe) a script that installs, deletes or changes anything outside scratch, and a
# sub-agent removes what it created and reports anything it left. The rule must be recorded for every agent, in the
# files each agent loads, and the retired rule "Scratch work never goes in /tmp" must be gone.
#
# Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
#   C1  .gemini/instructions.md holds the heading CLEAN AS YOU GO AND STAY ISOLATED (any case) and the phrases.
#   C2  AGENTS.md holds Clean as you go and points at .gemini/RULES/scratch.md.
#   C3  .gemini/RULES/testing-preamble.md holds Clean as you go, the full never-run rule and its exception.
#   C4  .gemini/RULES/security-preamble.md (every sub-agent prompt begins with it) holds Clean as you go, the full never-run
#       rule and its exception.
#   C5  .gemini/RULES/scratch.md holds Clean as you go, the mktemp directory, the full never-run rule, its exception and the
#       VDE_SECURITY_DIR sentence, and no longer holds the retired sentence.
#   C6  .gemini/STATE/handoff.md holds Clean as you go and the /tmp/vde-XXXXXX scratch pattern.
#   C7  negative controls on in-memory texts: each defect has its own diagnostic, each substitution is checked to have
#       changed the text (no vacuous pass), a fully correct sample is not flagged, a missing file or a directory in
#       its place is reported as unreadable, a failed read is a FAIL naming the file, and an empty document is a FAIL.
#
# Read-only: it reads the listed files and never writes.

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
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

typeset -r ANCHOR='Clean as you go'
typeset -r HEADING='CLEAN AS YOU GO AND STAY ISOLATED'
typeset -r MKTEMP='mktemp -d /tmp/vde-XXXXXX'
typeset -r NEVER_RUN='never run, by hand or as a probe'
typeset -r NEVER_RUN_FULL='never run, by hand or as a probe, a script that installs, deletes or changes anything outside scratch'
typeset -r EXCEPTION="other than the project's own startup ritual, push gate and test runner"
typeset -r SUBAGENT='a sub-agent removes what it created and reports anything it left'
typeset -r RETIRED='Scratch work never goes in `/tmp`'
typeset -r SECURITY_DIR_SENTENCE='set VDE_SECURITY_DIR to the permanent private security directory when HOME is a scratch HOME'
typeset -ar REQUIRED_CS=("$ANCHOR" "$MKTEMP" "$NEVER_RUN_FULL" "$NEVER_RUN" "$EXCEPTION" "$SUBAGENT" '.gemini/RULES/scratch.md' '/tmp/vde-XXXXXX' "$SECURITY_DIR_SENTENCE")

# The diagnostic texts the checkers below print. Each is defined ONCE here: a checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_fragment_missing_ci() { print -r -- "fragment missing (any case): ${1}"; }
diag_retired_present() { print -r -- "retired rule still present: ${1}"; }
diag_empty_document() { print -r -- "empty document"; }
diag_read_failed() { print -r -- "${1}: cannot read it, the read failed"; }

# Prints one PROBLEM line per fragment that TEXT does not hold, ignoring case.
missing_frags_ci() {
    local text="${(L)1}" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"${(L)frag}"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing_ci "$frag")"
    done
    return 0
}
# Prints one PROBLEM line per retired fragment that TEXT still holds.
present_frags() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] && print -r -- "PROBLEM: $(diag_retired_present "$frag")"
    done
    return 0
}
# Prints a problem and returns 1 when a file cannot be read (missing, or a directory in its place). Counts nothing.
doc_problem() {
    local rel="$1"
    if [[ -f "${ROOT}/${rel}" && -r "${ROOT}/${rel}" ]]; then
        return 0
    fi
    print -r -- "cannot read ${rel}"
    return 1
}
# Prints a problem when TEXT is empty: a document with no text must never pass an absence check.
empty_problem() {
    [[ -n "$1" ]] || print -r -- "$(diag_empty_document)"
    return 0
}
# Reads a file into REPLY; a missing file, or a directory in its place, is a FAIL naming it.
read_doc() {
    local rel="$1" case_id="$2" problem text
    if ! problem="$(doc_problem "$rel")"; then
        test_fail "$case_id" "$problem"
        return 1
    fi
    if ! text="$(<"${ROOT}/${rel}")"; then
        test_fail "$case_id" "$(diag_read_failed "$rel")"
        return 1
    fi
    problem="$(empty_problem "$text")"
    if [[ -n "$problem" ]]; then
        test_fail "$case_id" "${rel}: ${problem}"
        return 1
    fi
    REPLY="$text"
}
# check <case id> <file> <behaviour sentence> <mode: frags|fragsci|absent> <items...>
check() {
    local case_id="$1" rel="$2" story="$3" mode="$4" out text
    shift 4
    test_start "${case_id}: ${story}"
    read_doc "$rel" "$case_id" || return 0
    text="$REPLY"
    case "$mode" in
        frags)   out="$(missing_frags "$text" "$@")" ;;
        fragsci) out="$(missing_frags_ci "$text" "$@")" ;;
        absent)  out="$(present_frags "$text" "$@")" ;;
    esac
    if [[ -z "$out" ]]; then
        test_pass "${case_id}: ${rel} ${story}"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

check C1 .gemini/instructions.md "states the heading CLEAN AS YOU GO AND STAY ISOLATED (any case)" fragsci "$HEADING"
check C1 .gemini/instructions.md "states the phrases Clean as you go, the mktemp scratch directory, the full never-run rule, its exception and the sub-agent cleanup rule" frags "$ANCHOR" "$MKTEMP" "$NEVER_RUN_FULL" "$EXCEPTION" "$SUBAGENT"
check C2 AGENTS.md "holds Clean as you go and points at .gemini/RULES/scratch.md" frags "$ANCHOR" '.gemini/RULES/scratch.md'
check C3 .gemini/RULES/testing-preamble.md "holds Clean as you go, the full never-run rule and its exception for every sub-agent prompt" frags "$ANCHOR" "$NEVER_RUN_FULL" "$EXCEPTION"
check C4 .gemini/RULES/security-preamble.md "holds Clean as you go, the full never-run rule and its exception for every sub-agent prompt" frags "$ANCHOR" "$NEVER_RUN_FULL" "$EXCEPTION"
check C5 .gemini/RULES/scratch.md "holds Clean as you go, the mktemp scratch directory, the full never-run rule, its exception and the VDE_SECURITY_DIR sentence" frags "$ANCHOR" "$MKTEMP" "$NEVER_RUN_FULL" "$EXCEPTION" "$SECURITY_DIR_SENTENCE"
check C5 .gemini/RULES/scratch.md "no longer holds the retired sentence that scratch work never goes in /tmp" absent "$RETIRED"
check C6 .gemini/STATE/handoff.md "holds Clean as you go and the /tmp/vde-XXXXXX scratch pattern" frags "$ANCHOR" '/tmp/vde-XXXXXX'

# C7: negative controls on in-memory texts.
expect_flag() { wiring_expect_flag "C7" "$@"; }
expect_changed() { wiring_expect_changed "C7" "$@"; }
test_start "C7: each pinned fragment, the heading and the retired sentence are each detected"
typeset GOOD="${HEADING} ${(j: :)REQUIRED_CS} ${RETIRED:+}"
typeset GOOD_CLEAN="${GOOD}"
typeset frag mutated
for frag in "${REQUIRED_CS[@]}"; do
    mutated="${GOOD//${(b)frag}/XXXX}"
    expect_changed "no-'${frag}' sample" "$GOOD" "$mutated" && \
        expect_flag "text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${REQUIRED_CS[@]}")"
done
mutated="${GOOD//${(b)HEADING}/XXXX}"
expect_changed "no-heading sample" "$GOOD" "$mutated" && \
    expect_flag "text without the heading (any case) is flagged" "$(diag_fragment_missing_ci "$HEADING")" "$(missing_frags_ci "$mutated" "$HEADING")"
typeset LOWER_HEADING="## clean as you go and stay isolated"
[[ -z "$(missing_frags_ci "$LOWER_HEADING" "$HEADING")" ]] && test_pass "C7: a lower-case heading is accepted (any case)" || test_fail "C7: lower-case heading" "flagged"
typeset RETIRED_TEXT="Old rule: ${RETIRED}."
expect_flag "a surviving retired sentence is detected" "$(diag_retired_present "$RETIRED")" "$(present_frags "$RETIRED_TEXT" "$RETIRED")"
mutated="${RETIRED_TEXT/${(b)RETIRED}/XXXX}"
expect_changed "no-retired sample" "$RETIRED_TEXT" "$mutated" && \
    [[ -z "$(present_frags "$mutated" "$RETIRED")" ]] && test_pass "C7: text without the retired sentence is not flagged" || test_fail "C7: text without the retired sentence" "flagged"
[[ -z "$(missing_frags "$GOOD" "${REQUIRED_CS[@]}")" && -z "$(missing_frags_ci "$GOOD" "$HEADING")" ]] && test_pass "C7: a fully correct sample is not flagged" || test_fail "C7: fully correct sample" "flagged"
typeset miss_out miss_rc
miss_out="$(doc_problem .gemini/clean-as-you-go-no-such-file.md)"
miss_rc=$?
if [[ "$miss_out" == *'cannot read .gemini/clean-as-you-go-no-such-file.md'* ]] && (( miss_rc != 0 )); then
    test_pass "C7: a missing file is reported unreadable"
else
    test_fail "C7: a missing file" "rc=${miss_rc}, output: ${miss_out:-<nothing>}"
fi
typeset dir_out dir_rc
dir_out="$(doc_problem .gemini)"
dir_rc=$?
if [[ "$dir_out" == *'cannot read .gemini'* ]] && (( dir_rc != 0 )); then
    test_pass "C7: a directory in place of a file is reported unreadable"
else
    test_fail "C7: directory in place of a file" "rc=${dir_rc}, output: ${dir_out:-<nothing>}"
fi

# A document with no text cannot pass an absence check: the empty-text checker is pinned on samples.
expect_fail_naming() {
    local label="$1" needle="$2" out="$3"
    if [[ "$out" == *"[FAIL]"*"$needle"* && "$out" != *"rc=0"* ]]; then
        test_pass "C7: ${label}"
    else
        test_fail "C7: ${label}" "expected a FAIL naming '${needle}' with a nonzero status, got: ${out:-<nothing>}"
    fi
}
expect_changed "emptied sample" "$GOOD" "" && \
    expect_flag "empty text is flagged" "$(diag_empty_document)" "$(empty_problem "")"
[[ -z "$(empty_problem "$GOOD")" ]] && test_pass "C7: a non-empty sample is not flagged as empty" || test_fail "C7: non-empty sample" "flagged as empty"

# A read that fails after the readability check (a directory standing in, with the -r/-f check bypassed) must FAIL
# naming the file; an empty file (/dev/null, read-only) must FAIL. Each runs in a subshell so the parent counts stay honest.
typeset rf_out rd_out
rf_out="$( doc_problem() { return 0 }; read_doc .gemini C7; print -r -- "rc=$?" )"
expect_fail_naming "a failed read after the readability check is a FAIL naming the file" "$(diag_read_failed .gemini)" "$rf_out"
rd_out="$( ROOT=/; doc_problem() { return 0 }; read_doc dev/null C7; print -r -- "rc=$?" )"
expect_fail_naming "an empty document is a FAIL naming the file" "dev/null: $(diag_empty_document)" "$rd_out"
rd_out="$( read_doc AGENTS.md C7; print -r -- "rc=$?:${#REPLY}" )"
[[ "$rd_out" == "rc=0:"[1-9]* ]] && test_pass "C7: a readable non-empty document is read" || test_fail "C7: readable document" "got: ${rd_out:-<nothing>}"

test_start "C7 each diagnostic builder says what the tool prints, in the wording typed here"
wiring_expect_wording "C7" "diag_fragment_missing_ci" "fragment missing (any case): x" "$(diag_fragment_missing_ci x)"
wiring_expect_wording "C7" "diag_retired_present" "retired rule still present: x" "$(diag_retired_present x)"
wiring_expect_wording "C7" "diag_empty_document" "empty document" "$(diag_empty_document)"
wiring_expect_wording "C7" "diag_read_failed" "f: cannot read it, the read failed" "$(diag_read_failed f)"

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
