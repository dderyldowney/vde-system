#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the TEST-FIRST EVIDENCE rule (standard TDD practice): tests are written first and run on the current
# code (RED), the implementation is reworked until they pass, the tests are committed with the implementation they
# judge so every pushed commit passes the gate and the tip is green, and the RED and GREEN runs are recorded in the
# commit message and the pull request. The project follows standard team practice and writes down every deviation with
# its reason. The rule must be stated in every place an agent or a person reads it. The anchor phrase is
# `tests are committed with the implementation they judge`.
#
# Cases (each reads one document; a missing document is a FAIL naming it):
#   C1  docs/development/testing.md: inside `## Testing Policy (binding)` a subsection `### Test-first evidence`
#       holds the anchor, RED, GREEN and the fragments in SUBSECTION_FRAGS.
#   C2  docs/development/testing.md: the layer table has a row for the rule whose Status is exactly `Implemented`.
#   C3  .gemini/instructions.md (loaded by Claude Code, Gemini, Antigravity and Kilo): anchor, `standard team practice`,
#       `deviation`.
#   C4  AGENTS.md: the line `8.` naming `TDD is Non-Negotiable` holds the anchor.
#   C5  .gemini/RULES/testing.md: anchor, RED, GREEN.
#   C6  .gemini/RULES/testing-preamble.md: anchor, RED, GREEN, `the Orchestrator commits` (Mandate Q).
#   C7  .gemini/SKILLS/reviewer.md: anchor and `RED run or the GREEN run is missing` (the BLOCK condition).
#   C8  .gemini/SKILLS/coder.md and C9 .gemini/SKILLS/tester.md: anchor, RED, GREEN.
#   C10 negative controls on in-memory texts: each defect has its own diagnostic, each substitution is checked to have
#       changed the text (no vacuous pass), and fully correct samples are not flagged.
#
# Read-only: it reads the listed documents and never writes.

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

typeset -r ANCHOR='tests are committed with the implementation they judge'
typeset -r HEADING='### Test-first evidence'
typeset -a SUBSECTION_FRAGS=(
    'every pushed commit passes'
    'bisect'
    'the tip is green'
    'one problem'
    'as many commits as it takes'
    'specification'
    'provenance'
    'standard team practice'
    'deviation'
    'run on the current code'
    'never weakened or faked'
    'commit message and in the pull request'
)

# True when TEXT holds WORD as a whole word.
has_word() { [[ "$1" =~ "(^|[^[:alnum:]_])${2}([^[:alnum:]_]|\$)" ]]; }

# The diagnostic texts the checkers below print. Each is defined ONCE here: a checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_fragment_missing() { print -r -- "fragment missing: ${1}"; }
diag_word_missing() { print -r -- "word ${1} missing"; }
diag_no_subsection() { print -r -- "no '${HEADING}' subsection"; }
diag_row_not_implemented() { print -r -- "not 'Implemented'"; }
diag_no_layer_row() { print -r -- "no layer-table row"; }
diag_rule8_lacks_anchor() { print -r -- "rule 8 line lacks the anchor"; }
diag_no_rule8_line() { print -r -- "no '8.' line"; }

# Prints one PROBLEM line per missing fragment (literal substrings) of TEXT.
missing_frags() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing "$frag")"
    done
}

# Prints one PROBLEM line per missing item: the anchor, RED, GREEN, then any extra fragments.
problems_doc() {
    local text="$1"
    shift
    missing_frags "$text" "$ANCHOR" "$@"
    has_word "$text" RED || print -r -- "PROBLEM: $(diag_word_missing RED)"
    has_word "$text" GREEN || print -r -- "PROBLEM: $(diag_word_missing GREEN)"
}

# Prints the body of the Test-first evidence subsection inside the Testing Policy section (empty when absent).
policy_subsection() {
    local text="$1" line sub=""
    local -i in_policy=0 in_sub=0
    local -a lines=("${(@f)text}")
    for line in "${lines[@]}"; do
        if [[ "$line" == '## Testing Policy (binding)'* ]]; then in_policy=1; continue; fi
        (( in_policy )) || continue
        if [[ "$line" == '## '* ]]; then break; fi
        if [[ "$line" == "${HEADING}"* ]]; then in_sub=1; continue; fi
        if (( in_sub )) && [[ "$line" == '###'* ]]; then in_sub=0; fi
        (( in_sub )) && sub+="${line}"$'\n'
    done
    print -rn -- "$sub"
}

problems_testing_md() {
    local sub
    sub="$(policy_subsection "$1")"
    if [[ -z "$sub" ]]; then
        print -r -- "PROBLEM: $(diag_no_subsection) inside '## Testing Policy (binding)'"
        return 0
    fi
    problems_doc "$sub" "${SUBSECTION_FRAGS[@]}"
}

# The layer table must have a row about test-first evidence whose last column is exactly Implemented.
problems_layer_row() {
    local text="$1" line row_status
    local -a lines=("${(@f)text}")
    for line in "${lines[@]}"; do
        if [[ "$line" == '|'*'est-first evidence'* ]]; then
            row_status="${${line%|}##*|}"
            row_status="${row_status//[[:space:]]/}"
            [[ "$row_status" == 'Implemented' ]] || print -r -- "PROBLEM: layer-table row Status is '${row_status}', $(diag_row_not_implemented)"
            return 0
        fi
    done
    print -r -- "PROBLEM: $(diag_no_layer_row) about test-first evidence"
}

# The AGENTS.md rule 8 line must hold the anchor.
problems_agents_line() {
    local text="$1" line
    local -a lines=("${(@f)text}")
    for line in "${lines[@]}"; do
        if [[ "$line" == 8.* && "$line" == *'TDD is Non-Negotiable'* ]]; then
            [[ "$line" == *"$ANCHOR"* ]] || print -r -- "PROBLEM: $(diag_rule8_lacks_anchor) phrase"
            return 0
        fi
    done
    print -r -- "PROBLEM: $(diag_no_rule8_line) naming 'TDD is Non-Negotiable'"
}

problems_instructions() { missing_frags "$1" "$ANCHOR" 'standard team practice' 'deviation'; }
problems_preamble()     { problems_doc "$1" 'the Orchestrator commits'; }
problems_reviewer()     { missing_frags "$1" "$ANCHOR" 'BLOCK when the RED run or the GREEN run is missing'; }

# Reads a file into REPLY; a missing or unreadable file is a FAIL naming it.
read_doc() {
    local rel="$1" case_id="$2"
    if [[ ! -f "${ROOT}/${rel}" || ! -r "${ROOT}/${rel}" ]]; then
        test_fail "$case_id" "cannot read ${rel}"
        return 1
    fi
    REPLY="$(<"${ROOT}/${rel}")"
}

run_case() {
    local case_id="$1" rel="$2" fn="$3" out
    test_start "$case_id: ${rel}"
    read_doc "$rel" "$case_id" || return 0
    out="$($fn "$REPLY")"
    if [[ -z "$out" ]]; then
        test_pass "$case_id: ${rel} states the test-first evidence rule"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

run_case C1 docs/development/testing.md problems_testing_md
run_case C2 docs/development/testing.md problems_layer_row
run_case C3 .gemini/instructions.md problems_instructions
run_case C4 AGENTS.md problems_agents_line
run_case C5 .gemini/RULES/testing.md problems_doc
run_case C6 .gemini/RULES/testing-preamble.md problems_preamble
run_case C7 .gemini/SKILLS/reviewer.md problems_reviewer
run_case C8 .gemini/SKILLS/coder.md problems_doc
run_case C9 .gemini/SKILLS/tester.md problems_doc

# C10: negative controls on in-memory texts.
expect_flag() {
    local label="$1" needle="$2" out="$3"
    if [[ "$out" == *"$needle"* ]]; then
        test_pass "C10: ${label}"
    else
        test_fail "C10: ${label}" "expected diagnostic '${needle}', got: ${out:-<nothing>}"
    fi
}
# Pins a diagnostic builder's output to a wording typed here, apart from the builder: the other pins take their needle from the
# builder, so a builder that was emptied or reworded would still match them.
expect_wording() {
    local label="$1" want="$2" got="$3"
    if [[ "$got" == "$want" ]]; then
        test_pass "C10: wording of ${label}"
    else
        test_fail "C10: wording of ${label}" "expected '${want}', got: ${got:-<nothing>}"
    fi
}
# Succeeds only when the substitution really changed the text; a vacuous control is a FAIL.
expect_changed() {
    local label="$1" before="$2" after="$3"
    if [[ "$before" == "$after" ]]; then
        test_fail "C10: ${label}" "substitution did not change the text (vacuous control)"
        return 1
    fi
}

test_start "C10: negative controls"
typeset GOOD_DOC="Tests first: the RED run, then the GREEN run; ${ANCHOR}."
typeset GOOD_TESTING
GOOD_TESTING="## Testing Policy (binding)

${HEADING} (binding)

The RED run and the GREEN run; ${ANCHOR}. Tests run on the current code and are never weakened or faked; the runs go
in the commit message and in the pull request. Every pushed commit passes: every pushed commit passes the gate and stays
bisectable (bisect). The tip is green: the tip is green. The unit is one problem and takes as many commits as it takes.
The tests are the specification and the history is the provenance. The project follows standard team practice and
writes down each deviation.

### Other

text

## Next section"
typeset GOOD_ROW='| Test-first evidence in documents (wording pinned) | `tests/unit/test-first-commit-order.test.zsh` | Implemented |'
typeset GOOD_LINE="8.  **TDD is Non-Negotiable**: Failing test (RED) first; ${ANCHOR}."
typeset GOOD_INSTR="Follow standard team practice; ${ANCHOR}; write each deviation down with its reason."
typeset GOOD_PREAMBLE="The RED run and the GREEN run; ${ANCHOR}. Sub-agents never commit; the Orchestrator commits."
typeset GOOD_REVIEWER="BLOCK when the RED run or the GREEN run is missing; ${ANCHOR}."
typeset mutated frag

mutated="${GOOD_DOC/$ANCHOR/some other practice}"
expect_changed "no-anchor sample" "$GOOD_DOC" "$mutated" && \
    expect_flag "text without the anchor is flagged" "$(diag_fragment_missing "$ANCHOR")" "$(problems_doc "$mutated")"

mutated="${GOOD_DOC/GREEN/PASSING}"
expect_changed "no-GREEN sample" "$GOOD_DOC" "$mutated" && \
    expect_flag "text with the anchor but without GREEN is flagged" "$(diag_word_missing GREEN)" "$(problems_doc "$mutated")"

mutated="${GOOD_DOC/RED/FAILING}"
expect_changed "no-RED sample" "$GOOD_DOC" "$mutated" && \
    expect_flag "text with the anchor but without RED is flagged" "$(diag_word_missing RED)" "$(problems_doc "$mutated")"

for frag in "${SUBSECTION_FRAGS[@]}"; do
    mutated="${GOOD_TESTING//$frag/XXXX}"
    expect_changed "no-'${frag}' subsection sample" "$GOOD_TESTING" "$mutated" && \
        expect_flag "subsection without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(problems_testing_md "$mutated")"
done

mutated="${GOOD_TESTING/$HEADING/### Ordering}"
expect_changed "no-subsection sample" "$GOOD_TESTING" "$mutated" && \
    expect_flag "testing.md without the subsection is flagged" "$(diag_no_subsection)" "$(problems_testing_md "$mutated")"

mutated="${GOOD_TESTING/'## Next section'/'## Testing Policy (binding)'}"
mutated="${mutated/$HEADING/### Ordering}"
expect_changed "subsection-outside-policy sample" "$GOOD_TESTING" "$mutated" && \
    expect_flag "a subsection outside the Testing Policy section is not counted" "$(diag_no_subsection)" "$(problems_testing_md "## Other

${HEADING}

${ANCHOR} RED GREEN ${(j: :)SUBSECTION_FRAGS}")"

mutated="${GOOD_ROW/Implemented/Planned (#821)}"
expect_changed "planned-row sample" "$GOOD_ROW" "$mutated" && \
    expect_flag "a row whose Status is not Implemented is flagged" "$(diag_row_not_implemented)" "$(problems_layer_row "$mutated")"
expect_flag "a table without the row is flagged" "$(diag_no_layer_row)" "$(problems_layer_row '| Other rule | `x` | Implemented |')"

mutated="${GOOD_LINE/$ANCHOR/nothing}"
expect_changed "no-anchor rule 8 sample" "$GOOD_LINE" "$mutated" && \
    expect_flag "rule 8 line without the anchor is flagged" "$(diag_rule8_lacks_anchor)" "$(problems_agents_line "$mutated")"
expect_flag "text without a rule 8 line is flagged" "$(diag_no_rule8_line)" "$(problems_agents_line '9.  **Other**: text')"

mutated="${GOOD_INSTR/standard team practice/habit}"
expect_changed "no-team-practice instructions sample" "$GOOD_INSTR" "$mutated" && \
    expect_flag "instructions without 'standard team practice' are flagged" "$(diag_fragment_missing 'standard team practice')" "$(problems_instructions "$mutated")"

mutated="${GOOD_INSTR/deviation/exception}"
expect_changed "no-deviation instructions sample" "$GOOD_INSTR" "$mutated" && \
    expect_flag "instructions without 'deviation' are flagged" "$(diag_fragment_missing deviation)" "$(problems_instructions "$mutated")"

mutated="${GOOD_PREAMBLE/the Orchestrator commits/you commit}"
expect_changed "no-orchestrator preamble sample" "$GOOD_PREAMBLE" "$mutated" && \
    expect_flag "preamble without the Orchestrator fragment is flagged" "$(diag_fragment_missing 'the Orchestrator commits')" "$(problems_preamble "$mutated")"

mutated="${GOOD_REVIEWER/RED run or the GREEN run is missing/a run is missing}"
expect_changed "no-BLOCK-condition reviewer sample" "$GOOD_REVIEWER" "$mutated" && \
    expect_flag "reviewer without the BLOCK condition is flagged" "$(diag_fragment_missing 'BLOCK when the RED run or the GREEN run is missing')" "$(problems_reviewer "$mutated")"

mutated="${GOOD_REVIEWER/BLOCK when/do not block when}"
expect_changed "contradictory reviewer sample" "$GOOD_REVIEWER" "$mutated" && \
    expect_flag "reviewer text that reverses the BLOCK rule is flagged" "$(diag_fragment_missing 'BLOCK when the RED run or the GREEN run is missing')" "$(problems_reviewer "$mutated")"

# A required document path that is a directory (readable, but not a file) must be a FAIL, never a silent skip.
typeset dir_out
typeset -i dir_rc
dir_out="$(read_doc tests C10-dir 2>&1)"
dir_rc=$?
if [[ "$dir_out" == *'cannot read tests'* ]] && (( dir_rc != 0 )); then
    test_pass "C10: a directory in place of a document is reported unreadable"
else
    test_fail "C10: directory in place of a document" "rc=${dir_rc}, output: ${dir_out:-<nothing>}"
fi

typeset ok_all
ok_all="$(problems_doc "$GOOD_DOC")$(problems_testing_md "$GOOD_TESTING")$(problems_layer_row "$GOOD_ROW")"
ok_all+="$(problems_agents_line "$GOOD_LINE")$(problems_instructions "$GOOD_INSTR")$(problems_preamble "$GOOD_PREAMBLE")"
ok_all+="$(problems_reviewer "$GOOD_REVIEWER")"
if [[ -z "$ok_all" ]]; then
    test_pass "C10: fully correct samples are not flagged"
else
    test_fail "C10: fully correct samples" "flagged: ${ok_all//$'\n'/ | }"
fi

# The wording of every diagnostic builder, typed here and not taken from the builders.
expect_wording "diag_fragment_missing" "fragment missing: frag-x" "$(diag_fragment_missing frag-x)"
expect_wording "diag_word_missing" "word WORD-X missing" "$(diag_word_missing WORD-X)"
expect_wording "diag_no_subsection" "no '### Test-first evidence' subsection" "$(diag_no_subsection)"
expect_wording "diag_row_not_implemented" "not 'Implemented'" "$(diag_row_not_implemented)"
expect_wording "diag_no_layer_row" "no layer-table row" "$(diag_no_layer_row)"
expect_wording "diag_rule8_lacks_anchor" "rule 8 line lacks the anchor" "$(diag_rule8_lacks_anchor)"
expect_wording "diag_no_rule8_line" "no '8.' line" "$(diag_no_rule8_line)"

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
