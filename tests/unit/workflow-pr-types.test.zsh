#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: every pull_request / pull_request_target `types:` entry in a workflow is a documented
# activity type (Signet #868). `actionlint` found `synchronized` where the name is `synchronize`.
# Source of the list: GitHub Docs, "Events that trigger workflows", pull_request.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -a VALID=(assigned unassigned labeled unlabeled opened edited closed reopened synchronize
    converted_to_draft locked unlocked enqueued dequeued milestoned demilestoned ready_for_review
    review_requested review_request_removed auto_merge_enabled auto_merge_disabled)

# Print every invalid type of a workflow file, one per line. Only the `types:` of a pull_request or
# pull_request_target event are judged (other events have their own activity types).
check_file() {
    typeset file="$1" line event="" in_types=0 item
    while IFS= read -r line; do
        if [[ $line =~ '^  ([a-z_]+):' ]]; then
            event="${match[1]}"; in_types=0
        fi
        [[ $event == pull_request || $event == pull_request_target ]] || continue
        if [[ $line =~ '^    types:[[:space:]]*\[(.*)\]' ]]; then
            for item in ${(s:,:)match[1]}; do
                item="${item//[[:space:]\"\']/}"
                (( ${VALID[(Ie)$item]} )) || print -r -- "$item"
            done
            in_types=0
        elif [[ $line =~ '^    types:[[:space:]]*$' ]]; then
            in_types=1
        elif (( in_types )) && [[ $line =~ '^      -[[:space:]]*([A-Za-z_]+)' ]]; then
            item="${match[1]}"
            (( ${VALID[(Ie)$item]} )) || print -r -- "$item"
        elif (( in_types )) && [[ $line =~ '^    [a-z_]+:' ]]; then
            in_types=0
        fi
    done < "$file"
}

# T1..: every workflow in the repository
typeset wf bad
for wf in "${ROOT}"/.github/workflows/*.yml(N); do
    test_start "T1: ${wf:t} lists only documented pull_request types"
    bad="$(check_file "$wf")"
    if [[ -z $bad ]]; then test_pass "T1 ${wf:t}"; else test_fail "T1 ${wf:t}" "invalid type: ${bad//$'\n'/, }"; fi
done

# T2: the check bites. Violating fixtures (block list and inline list) must be caught, a valid one must pass.
typeset SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-wfpr-XXXXXX")"
trap 'rm -rf -- "$SCRATCH"' EXIT
print -r -- $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronized\n' > "$SCRATCH/block.yml"
print -r -- $'on:\n  pull_request_target:\n    types: [opened, synchronized]\n' > "$SCRATCH/inline.yml"
print -r -- $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronize\n  issues:\n    types:\n      - transferred\n' > "$SCRATCH/valid.yml"
test_start "T2a: a block list with synchronized is reported"
[[ "$(check_file "$SCRATCH/block.yml")" == synchronized ]] && test_pass "T2a" || test_fail "T2a" "the violating block fixture was not caught"
test_start "T2b: an inline list with synchronized is reported"
[[ "$(check_file "$SCRATCH/inline.yml")" == synchronized ]] && test_pass "T2b" || test_fail "T2b" "the violating inline fixture was not caught"
test_start "T2c: a valid file (and another event's own types) is accepted"
[[ -z "$(check_file "$SCRATCH/valid.yml")" ]] && test_pass "T2c" || test_fail "T2c" "a valid fixture was reported"

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
