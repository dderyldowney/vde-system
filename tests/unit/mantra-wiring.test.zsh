#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the project-wide principle "Well documented, empirically tested" (issue #832). The principle governs how
# an agent SELECTS what to do: document everything; prove the issue before choosing a remedy and prove the remedy; a
# remedy is something that works; anything not checked is called unverified. It must be stated in every file an agent
# loads, name its domains, and exist ONCE (the older copies inside the 1.5.9 documentation scope point at it).
#
# Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
#   M1  .gemini/instructions.md holds the principle, its selection rules and each of its six domains.
#   M2  AGENTS.md has a rule that names the principle and the word unverified.
#   M3  docs/development/testing.md, inside "Testing Policy (binding)", names the principle and says to prove the issue.
#   M4  .gemini/SKILLS/reviewer.md BLOCKs an unverified claim presented as fact and says it runs seven checks.
#   M5  .gemini/RULES/testing-preamble.md (every sub-agent prompt starts with it) carries the principle.
#   M6  .gemini/STATE/handoff.md states the principle among the standing decisions.
#   M7  .gemini/STATE/MEMORY.md, .gemini/STATE/session_handover.md and plans/session_handover_remediation.md keep a short
#       pointer and no longer carry the old long copy.
#   M8  negative controls on in-memory texts: each defect has its own diagnostic, each substitution is checked to have
#       changed the text (no vacuous pass), and a fully correct sample is not flagged.
#   M9  .gemini/RULES/testing.md and .gemini/RULES/security-preamble.md each name the principle and point at
#       .gemini/instructions.md.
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

typeset -r ANCHOR='Well documented, empirically tested'
typeset -a PRINCIPLE_FRAGS=(
    "$ANCHOR"
    'document everything'
    'prove the issue'
    'prove the remedy'
    'a remedy is something that works'
    'selection'
    'unverified'
    '**Code**'
    '**Documentation**'
    '**Tests**'
    '**Methods of operation**'
    '**Security**'
    '**Unverified**'
    'executed in the order printed'
    'what was run, what appeared'
)
typeset -a OLD_COPY_MARKERS=(
    'It includes correct commands AND correct orderings'
    'A step that was never run does not go in a doc'
    'a page is done only when its steps were executed'
)

# The diagnostic texts the checkers below print. Each is defined ONCE here: a checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_fragment_missing() { print -r -- "fragment missing: ${1}"; }
diag_old_copy_label() { print -r -- "old copy still present"; }
diag_old_copy_present() { print -r -- "$(diag_old_copy_label): ${1}"; }

# Prints one PROBLEM line per fragment (literal substring) that TEXT does not hold.
missing_frags() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing "$frag")"
    done
}
# Prints one PROBLEM line per marker that TEXT still holds (case-insensitive).
present_markers() {
    local text="${(L)1}" marker
    shift
    for marker in "$@"; do
        [[ "$text" == *"${(L)marker}"* ]] && print -r -- "PROBLEM: $(diag_old_copy_present "$marker")"
    done
}
# The body of the Testing Policy section (up to the next "## " heading); empty when absent.
policy_section() {
    local text="$1" line body=""
    local -i in_policy=0
    local -a lines=("${(@f)text}")
    for line in "${lines[@]}"; do
        if [[ "$line" == '## Testing Policy (binding)'* ]]; then in_policy=1; continue; fi
        (( in_policy )) || continue
        if [[ "$line" == '## '* ]]; then break; fi
        body+="${line}"$'\n'
    done
    print -rn -- "$body"
}
# Reads a file into REPLY; a missing file, or a directory in its place, is a FAIL naming it.
read_doc() {
    local rel="$1" case_id="$2"
    if [[ ! -f "${ROOT}/${rel}" || ! -r "${ROOT}/${rel}" ]]; then
        test_fail "$case_id" "cannot read ${rel}"
        return 1
    fi
    REPLY="$(<"${ROOT}/${rel}")"
}
# check <case id> <file> <behaviour sentence> <mode: frags|policy|absent> <items...>
check() {
    local case_id="$1" rel="$2" story="$3" mode="$4" out text
    shift 4
    test_start "${case_id}: ${story}"
    read_doc "$rel" "$case_id" || return 0
    text="$REPLY"
    case "$mode" in
        frags)  out="$(missing_frags "$text" "$@")" ;;
        policy) out="$(missing_frags "$(policy_section "$text")" "$@")" ;;
        absent) out="$(missing_frags "$text" "$ANCHOR" '.gemini/instructions.md')"$'\n'"$(present_markers "$text" "${OLD_COPY_MARKERS[@]}")"; out="${out//$'\n\n'/$'\n'}"; out="${out#$'\n'}"; out="${out%$'\n'}" ;;
    esac
    if [[ -z "$out" ]]; then
        test_pass "${case_id}: ${rel} ${story}"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

check M1 .gemini/instructions.md "states the principle, its selection rules and its six domains" frags "${PRINCIPLE_FRAGS[@]}"
check M2 AGENTS.md "has a rule that names the principle and the word unverified" frags "$ANCHOR" 'unverified'
check M3 docs/development/testing.md "names the principle inside the Testing Policy and says to prove the issue" policy "$ANCHOR" 'prove the issue'
check M4 .gemini/SKILLS/reviewer.md "BLOCKs an unverified claim presented as fact and runs seven checks" frags "$ANCHOR" 'BLOCK an unverified claim presented as fact' 'runs seven checks'
check M5 .gemini/RULES/testing-preamble.md "carries the principle into every sub-agent prompt" frags "$ANCHOR" 'prove the issue' 'unverified'
check M6 .gemini/STATE/handoff.md "states the principle among the standing decisions" frags "$ANCHOR" 'selection' 'a remedy is something that works' '**The mantra:**'
check M7 .gemini/STATE/MEMORY.md "keeps a pointer and no longer carries the old long copy" absent
check M7 .gemini/STATE/session_handover.md "keeps a pointer and no longer carries the old long copy" absent
check M7 plans/session_handover_remediation.md "keeps a pointer and no longer carries the old long copy" absent
check M9 .gemini/RULES/testing.md "points at the principle" frags "$ANCHOR" '.gemini/instructions.md'
check M9 .gemini/RULES/security-preamble.md "points at the principle" frags "$ANCHOR" '.gemini/instructions.md'

# M8: negative controls on in-memory texts.
expect_flag() {
    local label="$1" needle="$2" out="$3"
    if [[ "$out" == *"$needle"* ]]; then test_pass "M8: ${label}"; else test_fail "M8: ${label}" "expected diagnostic '${needle}', got: ${out:-<nothing>}"; fi
}
expect_changed() {
    local label="$1" before="$2" after="$3"
    if [[ "$before" == "$after" ]]; then test_fail "M8: ${label}" "substitution did not change the text (vacuous control)"; return 1; fi
}
test_start "M8: each pinned fragment, a missing policy section and a surviving old copy are each detected"
typeset GOOD="${(j: :)PRINCIPLE_FRAGS}"
typeset mutated frag
for frag in "${PRINCIPLE_FRAGS[@]}"; do
    mutated="${GOOD//$frag/XXXX}"
    expect_changed "no-'${frag}' sample" "$GOOD" "$mutated" && \
        expect_flag "text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${PRINCIPLE_FRAGS[@]}")"
done
typeset GOOD_TESTING=$'## Testing Policy (binding)\n\nWell documented, empirically tested: prove the issue.\n\n## Next section\n\nelsewhere'
typeset GOOD_POLICY="$(policy_section "$GOOD_TESTING")"
if [[ "$GOOD_POLICY" == *"$ANCHOR"* && "$GOOD_POLICY" == *'prove the issue'* && "$GOOD_POLICY" != *elsewhere* ]]; then
    test_pass "M8: the policy section is read in (anchor and 'prove the issue' present, next section excluded)"
else
    test_fail "M8: the policy section is read in" "policy_section returned: ${GOOD_POLICY:-<nothing>}"
fi
mutated="${GOOD_TESTING/Testing Policy \(binding\)/Other}"
expect_changed "no-policy-section sample" "$GOOD_TESTING" "$mutated" && \
    expect_flag "a principle outside the policy section is not counted" "$(diag_fragment_missing "$ANCHOR")" "$(missing_frags "$(policy_section "$mutated")" "$ANCHOR")"
mutated="${GOOD_TESTING/prove the issue/prove something}"
expect_changed "no-prove sample" "$GOOD_TESTING" "$mutated" && \
    expect_flag "a policy section without 'prove the issue' is flagged" "$(diag_fragment_missing 'prove the issue')" "$(missing_frags "$(policy_section "$mutated")" "$ANCHOR" 'prove the issue')"
expect_flag "the old long copy is detected" "$(diag_old_copy_label)" "$(present_markers "x. IT INCLUDES CORRECT COMMANDS AND CORRECT ORDERINGS: y" "${OLD_COPY_MARKERS[@]}")"
typeset SECOND_ONLY='Old copy: a page is done only when its steps were executed.'
typeset WITHOUT_SECOND="${SECOND_ONLY/a page is done only when its steps were executed/XXXX}"
expect_changed "no-second-marker sample" "$SECOND_ONLY" "$WITHOUT_SECOND" && \
    expect_flag "text holding only the second old-copy marker is flagged" "$(diag_old_copy_present 'a page is done only when its steps were executed')" "$(present_markers "$SECOND_ONLY" "${OLD_COPY_MARKERS[@]}")"
[[ -z "$(present_markers "a short pointer to .gemini/instructions.md" "${OLD_COPY_MARKERS[@]}")" ]] && test_pass "M8: a short pointer is not flagged" || test_fail "M8: a short pointer" "flagged"
[[ -z "$(missing_frags "$GOOD" "${PRINCIPLE_FRAGS[@]}")" ]] && test_pass "M8: a fully correct sample is not flagged" || test_fail "M8: fully correct sample" "flagged"
typeset dir_out
typeset -i dir_rc
dir_out="$(read_doc tests M8-dir 2>&1)"
dir_rc=$?
if [[ "$dir_out" == *'cannot read tests'* ]] && (( dir_rc != 0 )); then
    test_pass "M8: a directory in place of a file is reported unreadable"
else
    test_fail "M8: directory in place of a file" "rc=${dir_rc}, output: ${dir_out:-<nothing>}"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
