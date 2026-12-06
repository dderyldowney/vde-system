#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: every pull_request / pull_request_target `types:` entry in a workflow is a documented
# activity type (Signet #868). `actionlint` found `synchronized` where the name is `synchronize`.
# Source of the list: GitHub Docs, "Events that trigger workflows", pull_request.
#
# check_file reads the workflow text, not a YAML library (none is allowed in the Tetrad), so it is written to be
# indentation-independent and to judge each entry as a whole scalar. Forms it handles: block lists at any indent
# (items indented or level with `types:`), quoted items, trailing comments, inline `[a, b]` lists, multi-line `[...]`
# lists and the one-line event map `pull_request: { types: [...] }`. T3 holds a fixture per form.

typeset -r ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -ra VALID=("assigned" "unassigned" "labeled" "unlabeled" "opened" "edited" "closed" "reopened" "synchronize"
    "converted_to_draft" "locked" "unlocked" "enqueued" "dequeued" "milestoned" "demilestoned" "ready_for_review"
    "review_requested" "review_request_removed" "auto_merge_enabled" "auto_merge_disabled")

# Every workflow file of a directory, .yml and .yaml.
workflow_files() { print -l -- "$1"/*.(yml|yaml)(N); }

# Print each entry of a comma list that is not a documented type (whole value, quotes and comments removed).
check_csv() {
    typeset item
    for item in "${(@s:,:)1}"; do
        item="${item%%\#*}"
        item="${item//[[:space:]\"\']/}"
        [[ -n "${item}" ]] || continue
        (( ${VALID[(Ie)${item}]} )) || print -r -- "${item}"
    done
}

# Print every invalid type of a workflow file, one per line. Only the `types:` of a pull_request or
# pull_request_target event are judged (other events have their own activity types).
check_file() {
    typeset file="$1" line trimmed rest flow="" in_flow=0 indent ev_indent=-1 types_indent=-1
    while IFS= read -r line; do
        trimmed="${line#"${line%%[![:space:]]*}"}"
        [[ -n "${trimmed}" && "${trimmed}" != \#* ]] || continue
        indent=$(( ${#line} - ${#trimmed} ))
        if (( in_flow )); then
            flow+=" ${trimmed}"
            if [[ "${trimmed}" == *\]* ]]; then in_flow=0; check_csv "${flow%%\]*}"; fi
            continue
        fi
        # the one-line event map, wherever it sits
        if [[ "${trimmed}" =~ '(pull_request|pull_request_target):[[:space:]]*\{[^}]*types:[[:space:]]*\[([^]]*)\]' ]]; then
            check_csv "${match[2]}"
        fi
        if (( ev_indent >= 0 && indent <= ev_indent )); then ev_indent=-1; types_indent=-1; fi
        if (( types_indent >= 0 && indent <= types_indent )) && [[ "${trimmed}" != -* ]]; then types_indent=-1; fi
        if [[ "${trimmed}" =~ '^(pull_request|pull_request_target):' ]]; then
            ev_indent="${indent}"; types_indent=-1
            continue
        fi
        (( ev_indent >= 0 )) || continue
        if [[ "${trimmed}" =~ '^types:[[:space:]]*(.*)$' ]]; then
            rest="${match[1]}"
            if [[ "${rest}" == \[* ]]; then
                rest="${rest#\[}"
                if [[ "${rest}" == *\]* ]]; then check_csv "${rest%%\]*}"; else in_flow=1; flow="${rest}"; fi
            elif [[ -z "${rest}" || "${rest}" == \#* ]]; then
                types_indent="${indent}"
            else
                check_csv "${rest}"
            fi
        elif (( types_indent >= 0 )) && [[ "${trimmed}" =~ '^-[[:space:]]*(.*)$' ]]; then
            check_csv "${match[1]}"
        fi
    done < "${file}"
}

# T1: every workflow in the repository
typeset wf bad
for wf in ${(f)"$(workflow_files "${ROOT}/.github/workflows")"}; do
    test_start "T1: ${wf:t} lists only documented pull_request types"
    bad="$(check_file "${wf}")"
    if [[ -z "${bad}" ]]; then test_pass "T1 ${wf:t}"; else test_fail "T1 ${wf:t}" "invalid type: ${bad//$'\n'/, }"; fi
done

# T2: the check bites. Violating fixtures (block list and inline list) must be caught, a valid one must pass.
typeset SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-wfpr-XXXXXX")"
trap 'rm -rf -- "${SCRATCH}"' EXIT
print -r -- $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronized\n' > "${SCRATCH}/block.yml"
print -r -- $'on:\n  pull_request_target:\n    types: [opened, synchronized]\n' > "${SCRATCH}/inline.yml"
print -r -- $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronize\n  issues:\n    types:\n      - transferred\n' > "${SCRATCH}/valid.yml"
print -r -- $'on:\n    pull_request:\n        types: ["opened", \'synchronize\' # ok\n        ]\n    workflow_run:\n        types: [completed]\n' > "${SCRATCH}/valid2.yml"

# T3: one violating fixture per YAML form the checker must understand
typeset -A GAP=(
    quoted    $'on:\n  pull_request:\n    types:\n      - "synchronized"\n'
    indent4   $'on:\n    pull_request:\n        types:\n            - synchronized\n'
    sameind   $'on:\n  pull_request:\n    types:\n    - synchronized\n'
    prefix    $'on:\n  pull_request:\n    types:\n      - opened_x\n'
    eventmap  $'on:\n  pull_request: { types: [opened, synchronized] }\n'
    multiline $'on:\n  pull_request:\n    types: [\n      opened,\n      synchronized\n    ]\n'
    comment   $'on:\n  pull_request:\n    types:\n      - synchronized # typo\n'
)
typeset gap
for gap in "${(@k)GAP}"; do
    print -r -- "${GAP[$gap]}" > "${SCRATCH}/gap-${gap}.yml"
    test_start "T3: the ${gap} form is reported"
    if [[ -n "$(check_file "${SCRATCH}/gap-${gap}.yml")" ]]; then test_pass "T3 ${gap}"; else test_fail "T3 ${gap}" "an invalid type in the ${gap} form was not caught"; fi
done
cp "${SCRATCH}/block.yml" "${SCRATCH}/ext.yaml"
test_start "T4: .yaml workflows are enumerated like .yml ones"
if [[ "$(workflow_files "${SCRATCH}")" == *ext.yaml* ]]; then test_pass "T4 glob"; else test_fail "T4" "the workflow glob skips .yaml"; fi

test_start "T2a: a block list with synchronized is reported"
if [[ "$(check_file "${SCRATCH}/block.yml")" == "synchronized" ]]; then test_pass "T2a"; else test_fail "T2a" "the violating block fixture was not caught"; fi
test_start "T2b: an inline list with synchronized is reported"
if [[ "$(check_file "${SCRATCH}/inline.yml")" == "synchronized" ]]; then test_pass "T2b"; else test_fail "T2b" "the violating inline fixture was not caught"; fi
test_start "T2c: valid files (and another event's own types) are accepted"
if [[ -z "$(check_file "${SCRATCH}/valid.yml")" && -z "$(check_file "${SCRATCH}/valid2.yml")" ]]; then test_pass "T2c"; else test_fail "T2c" "a valid fixture was reported"; fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
