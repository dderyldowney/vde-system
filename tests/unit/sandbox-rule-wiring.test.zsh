#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the sandbox rule (issue #843): every agent that runs a script under test or a probe runs it
# through bin/vde-sandbox, and the tools that change the system fail closed. The rule must be stated where agents
# read it, name the tool, and the earlier "planned, not built" wording must be gone (a stale claim that the tool does
# not exist is a defect the moment it exists).
#
# Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
#   W0  bin/vde-sandbox exists, is executable and is not a symlink.
#   W1  docs/development/testing.md, inside "Testing Policy (binding)", has the subsection for the sandbox and the
#       subsection for tools that change the system, each with its required statements, and the layer table has a row
#       for the sandbox that is Implemented.
#   W2  .gemini/RULES/testing-preamble.md (every code sub-agent prompt starts with it) carries the rule.
#   W3  .gemini/RULES/testing.md carries the rule.
#   W4  .gemini/RULES/security-preamble.md carries the rule and no longer says the sandbox is planned.
#   W5  .gemini/RULES/scratch.md carries the rule and no longer says the tool is not built.
#   W6  .gemini/instructions.md (loaded by every agent) carries the rule in its isolation paragraph and no longer says
#       the tool is planned.
#   W7  .gemini/SKILLS/reviewer.md BLOCKs a probe or script under test that ran outside the sandbox.
#   W8  docs/reference/scripts.md has a row for vde-sandbox.
#   W9  negative controls on in-memory texts: each defect has its own diagnostic, each substitution is checked to have
#       changed the text (no vacuous pass), and a fully correct sample is not flagged.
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

typeset -r TOOL='bin/vde-sandbox'
typeset -r RULE='through `bin/vde-sandbox`'
typeset -r SANDBOX_HEADING='### Sandbox for probes and scripts under test (binding)'
typeset -r FAILCLOSED_HEADING='### Tools that change the system fail closed (binding)'
typeset -a SANDBOX_FRAGS=(
    "${SANDBOX_HEADING}"
    "${TOOL}"
    'never falls back to running unsandboxed'
    'read-only'
    'no real home'
    'one writable work directory'
    'no network'
    'a cleared environment'
    "${RULE}"
)
typeset -a FAILCLOSED_FRAGS=(
    "${FAILCLOSED_HEADING}"
    'fail closed'
    'outside their intended environment'
    'only in a test mode'
    'refused when they point at a home or system directory'
)
typeset -a STALE_MARKERS=(
    'planned: issue #843'
    'planned and not yet built'
    'not yet built'
    'the tool is planned'
    'tool is planned: issue #843'
)

# The diagnostic texts the checkers below print. Each is defined ONCE here: a checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_fragment_missing() { print -r -- "fragment missing: ${1}"; }
diag_stale_present() { print -r -- "stale wording still present: ${1}"; }
diag_row_not_implemented() { print -r -- "is not Implemented"; }
diag_no_layer_row() { print -r -- "no layer-table row names"; }

# Prints one PROBLEM line per fragment (literal substring) that TEXT does not hold.
missing_frags() {
    local text="$1" frag
    shift
    for frag in "$@"; do
        [[ "$text" == *"$frag"* ]] || print -r -- "PROBLEM: $(diag_fragment_missing "$frag")"
    done
}
# Prints one PROBLEM line per stale marker that TEXT still holds (case-insensitive).
present_markers() {
    local text="${(L)1}" marker
    shift
    for marker in "$@"; do
        [[ "$text" == *"${(L)marker}"* ]] && print -r -- "PROBLEM: $(diag_stale_present "$marker")"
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
# The layer-table row that names the sandbox tool (empty when absent), and its status.
layer_row() {
    local line
    local -a lines=("${(@f)1}")
    for line in "${lines[@]}"; do
        [[ "$line" == '| '*"${TOOL}"*'|' && "$line" == *'tests/unit/vde-sandbox.test.zsh'* ]] && { print -r -- "$line"; return 0; }
    done
    return 1
}
layer_row_problems() {
    local row
    row="$(layer_row "$1")" || { print -r -- "PROBLEM: $(diag_no_layer_row) ${TOOL} with tests/unit/vde-sandbox.test.zsh"; return 0; }
    [[ "$row" == *'| Implemented |' ]] || print -r -- "PROBLEM: the sandbox layer-table row $(diag_row_not_implemented): $row"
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
# check <case id> <file> <story> <mode: frags|policy|fresh> <items...>
#   frags:  the file holds every item.   policy: the Testing Policy section holds every item.
#   fresh:  the file holds the rule and none of the stale markers (items are ignored).
check() {
    local case_id="$1" rel="$2" story="$3" mode="$4" out text
    shift 4
    test_start "${case_id}: ${story}"
    read_doc "$rel" "$case_id" || return 0
    text="$REPLY"
    case "$mode" in
        frags)  out="$(missing_frags "$text" "$@")" ;;
        policy) out="$(missing_frags "$(policy_section "$text")" "$@")" ;;
        fresh)  out="$(missing_frags "$text" "${RULE}")"$'\n'"$(present_markers "$text" "${STALE_MARKERS[@]}")"; out="${out//$'\n\n'/$'\n'}"; out="${out#$'\n'}"; out="${out%$'\n'}" ;;
    esac
    if [[ -z "$out" ]]; then
        test_pass "${case_id}: ${rel} ${story}"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

test_start "W0: ${TOOL} exists, is executable and is not a symlink"
if [[ -f "${ROOT}/${TOOL}" && -x "${ROOT}/${TOOL}" && ! -L "${ROOT}/${TOOL}" ]]; then
    test_pass "W0: ${TOOL} is a regular executable file"
else
    test_fail "W0" "${TOOL} is missing, not executable or a symlink"
fi

check W1 docs/development/testing.md "has the sandbox subsection in the Testing Policy" policy "${SANDBOX_FRAGS[@]}"
check W1 docs/development/testing.md "has the fail-closed subsection in the Testing Policy" policy "${FAILCLOSED_FRAGS[@]}"
test_start "W1: docs/development/testing.md has an Implemented layer-table row for the sandbox"
if read_doc docs/development/testing.md W1; then
    typeset w1_out
    w1_out="$(layer_row_problems "$(policy_section "$REPLY")")"
    [[ -z "$w1_out" ]] && test_pass "W1: the layer table has an Implemented row for the sandbox" || test_fail "W1" "${w1_out//$'\n'/ | }"
fi
check W2 .gemini/RULES/testing-preamble.md "tells every code sub-agent to run scripts under test and probes through the sandbox" fresh
check W3 .gemini/RULES/testing.md "obliges every agent to run scripts under test and probes through the sandbox" fresh
check W4 .gemini/RULES/security-preamble.md "names the sandbox tool and no longer calls it planned" fresh
check W5 .gemini/RULES/scratch.md "names the sandbox tool and no longer says it is not built" fresh
check W6 .gemini/instructions.md "names the sandbox tool in the isolation paragraph and no longer calls it planned" fresh
check W7 .gemini/SKILLS/reviewer.md "BLOCKs a probe or script under test that ran outside the sandbox" frags 'BLOCK a probe or a script under test that ran outside `bin/vde-sandbox`'
test_start "W8: docs/reference/scripts.md has a row for vde-sandbox"
if read_doc docs/reference/scripts.md W8; then
    [[ "$REPLY" == *$'\n| `vde-sandbox` |'* ]] && test_pass "W8: scripts.md lists vde-sandbox" || test_fail "W8" "no table row starting with | \`vde-sandbox\` |"
fi

# W9: negative controls on in-memory texts.
expect_flag() {
    local label="$1" needle="$2" out="$3"
    if [[ "$out" == *"$needle"* ]]; then test_pass "W9: ${label}"; else test_fail "W9: ${label}" "expected diagnostic '${needle}', got: ${out:-<nothing>}"; fi
}
expect_changed() {
    local label="$1" before="$2" after="$3"
    if [[ "$before" == "$after" ]]; then test_fail "W9: ${label}" "substitution did not change the text (vacuous control)"; return 1; fi
}
test_start "W9: each pinned fragment, each stale marker, a missing policy section and a bad layer row are each detected"
typeset GOOD_S="${(j: :)SANDBOX_FRAGS}"
typeset GOOD_F="${(j: :)FAILCLOSED_FRAGS}"
typeset mutated frag
for frag in "${SANDBOX_FRAGS[@]}"; do
    mutated="${GOOD_S//$frag/XXXX}"
    expect_changed "sandbox fragment '${frag}' sample" "$GOOD_S" "$mutated" && \
        expect_flag "a sandbox text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${SANDBOX_FRAGS[@]}")"
done
for frag in "${FAILCLOSED_FRAGS[@]}"; do
    mutated="${GOOD_F//$frag/XXXX}"
    expect_changed "fail-closed fragment '${frag}' sample" "$GOOD_F" "$mutated" && \
        expect_flag "a fail-closed text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${FAILCLOSED_FRAGS[@]}")"
done
typeset stale
for stale in "${STALE_MARKERS[@]}"; do
    expect_flag "a text still saying '${stale}' is flagged (any case)" "$(diag_stale_present "$stale")" "$(present_markers "Intro. ${(U)stale}. Outro." "${STALE_MARKERS[@]}")"
done
typeset POLICY_DOC=$'## Testing Policy (binding)\n'"${GOOD_S}"$'\n## 1. OTHER\n'
mutated="${POLICY_DOC/Testing Policy \(binding\)/Other}"
expect_changed "no-policy-section sample" "$POLICY_DOC" "$mutated" && \
    expect_flag "a sandbox text outside the policy section is not counted" "$(diag_fragment_missing "$TOOL")" "$(missing_frags "$(policy_section "$mutated")" "${TOOL}")"
[[ -z "$(missing_frags "$(policy_section "$POLICY_DOC")" "${SANDBOX_FRAGS[@]}")" ]] && test_pass "W9: a sandbox text inside the policy section is counted" || test_fail "W9: policy section" "flagged"
typeset ROW_GOOD='| Sandbox (`bin/vde-sandbox`) | `bin/vde-sandbox` and `tests/unit/vde-sandbox.test.zsh` | Implemented |'
typeset ROW_BAD="${ROW_GOOD/Implemented/Planned (#843)}"
expect_changed "layer-row sample" "$ROW_GOOD" "$ROW_BAD" && \
    expect_flag "a Planned layer row is flagged" "$(diag_row_not_implemented)" "$(layer_row_problems "$ROW_BAD")"
expect_flag "a missing layer row is flagged" "$(diag_no_layer_row)" "$(layer_row_problems "| Other | other | Implemented |")"
[[ -z "$(layer_row_problems "$ROW_GOOD")" ]] && test_pass "W9: an Implemented layer row is not flagged" || test_fail "W9: layer row" "flagged: $(layer_row_problems "$ROW_GOOD")"
[[ -z "$(missing_frags "$GOOD_S" "${SANDBOX_FRAGS[@]}")" && -z "$(missing_frags "$GOOD_F" "${FAILCLOSED_FRAGS[@]}")" && -z "$(present_markers "a current sentence naming ${RULE}" "${STALE_MARKERS[@]}")" ]] && test_pass "W9: a fully correct sample is not flagged" || test_fail "W9: fully correct sample" "flagged"
typeset dir_out
typeset -i dir_rc
dir_out="$(read_doc tests W9-dir 2>&1)"
dir_rc=$?
if [[ "$dir_out" == *'cannot read tests'* ]] && (( dir_rc != 0 )); then
    test_pass "W9: a directory in place of a file is reported unreadable"
else
    test_fail "W9: directory in place of a file" "rc=${dir_rc}, output: ${dir_out:-<nothing>}"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
