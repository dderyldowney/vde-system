#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-check-workflow-types.zsh (Signet #868). `actionlint` found the invalid pull_request type
# `synchronized` (the name is `synchronize`). The tool judges every `types:` entry of a pull_request or
# pull_request_target event in .github/workflows against GitHub's documented activity types. This suite runs the real
# tool, on the real workflows and on one violating fixture per YAML form, and judges its exit status and output
# ("Well documented, empirically tested").
#   exit 0 pass; exit 1 an invalid type (named as FILE: invalid pull_request type 'X'); exit 2 usage error.

typeset -r ROOT="${0:A:h:h:h}"
typeset -r TOOL="${ROOT}/bin/vde-check-workflow-types.zsh"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-wfpr-XXXXXX")"
trap 'rm -rf -- "${SCRATCH}"' EXIT

# run the tool on the given arguments; sets OUT (stdout and stderr) and RC
typeset OUT="" RC=0
run_tool() { OUT="$(zsh "${TOOL}" "$@" 2>&1)"; RC=$?; }

# expect <id> <wanted rc> <wanted output fragment or empty> <tool args...>
expect() {
    typeset id="$1" want_rc="$2" want_out="$3"; shift 3
    test_start "${id}"
    run_tool "$@"
    if (( RC != want_rc )); then test_fail "${id}" "exit ${RC}, wanted ${want_rc}; output: ${OUT}"
    elif [[ -n "${want_out}" && "${OUT}" != *"${want_out}"* ]]; then test_fail "${id}" "output lacks '${want_out}': ${OUT}"
    else test_pass "${id}"; fi
}

# fixture <name> <content>: a directory holding one workflow
fixture() {
    mkdir -p "${SCRATCH}/$1"
    print -r -- "$2" > "${SCRATCH}/$1/wf.yml"
}

# T1: the real workflows of the repository pass
expect "T1: the repository's workflows list only documented pull_request types" 0 "pass" "${ROOT}/.github/workflows"
expect "T1b: no argument checks the repository's own workflows" 0 "pass"

# T2: the basic forms bite, a valid file passes, other events keep their own types
fixture block $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronized\n'
fixture inline $'on:\n  pull_request_target:\n    types: [opened, synchronized]\n'
fixture valid $'on:\n  pull_request:\n    types:\n      - opened\n      - synchronize\n  issues:\n    types:\n      - transferred\n'
fixture valid2 $'on:\n    pull_request:\n        types: ["opened", \'synchronize\' # ok\n        ]\n    workflow_run:\n        types: [completed]\n'
expect "T2a: a block list with synchronized is reported" 1 "wf.yml: invalid pull_request type 'synchronized'" "${SCRATCH}/block"
expect "T2b: an inline list with synchronized is reported" 1 "invalid pull_request type 'synchronized'" "${SCRATCH}/inline"
expect "T2c: a valid file is accepted" 0 "pass" "${SCRATCH}/valid"
expect "T2d: another valid file (indent, quotes, comment, other event types) is accepted" 0 "pass" "${SCRATCH}/valid2"

# T3: one violating fixture per YAML form the tool must understand
fixture quoted    $'on:\n  pull_request:\n    types:\n      - "synchronized"\n'
fixture indent4   $'on:\n    pull_request:\n        types:\n            - synchronized\n'
fixture sameind   $'on:\n  pull_request:\n    types:\n    - synchronized\n'
fixture prefix    $'on:\n  pull_request:\n    types:\n      - opened_x\n'
fixture eventmap  $'on:\n  pull_request: { types: [opened, synchronized] }\n'
fixture multiline $'on:\n  pull_request:\n    types: [\n      opened,\n      synchronized\n    ]\n'
fixture comment   $'on:\n  pull_request:\n    types:\n      - synchronized # typo\n'
expect "T3 quoted"    1 "invalid pull_request type 'synchronized'" "${SCRATCH}/quoted"
expect "T3 indent4"   1 "invalid pull_request type 'synchronized'" "${SCRATCH}/indent4"
expect "T3 sameind"   1 "invalid pull_request type 'synchronized'" "${SCRATCH}/sameind"
expect "T3 prefix"    1 "invalid pull_request type 'opened_x'" "${SCRATCH}/prefix"
expect "T3 eventmap"  1 "invalid pull_request type 'synchronized'" "${SCRATCH}/eventmap"
expect "T3 multiline" 1 "invalid pull_request type 'synchronized'" "${SCRATCH}/multiline"
expect "T3 comment"   1 "invalid pull_request type 'synchronized'" "${SCRATCH}/comment"

# T4: .yaml workflows are read like .yml ones
mkdir -p "${SCRATCH}/yaml"
print -r -- $'on:\n  pull_request:\n    types: [synchronized]\n' > "${SCRATCH}/yaml/ext.yaml"
expect "T4: a .yaml workflow is checked" 1 "ext.yaml: invalid pull_request type 'synchronized'" "${SCRATCH}/yaml"

# T5: usage errors
expect "T5a: a directory that does not exist is a usage error" 2 "usage" "${SCRATCH}/no-such-dir"
mkdir -p "${SCRATCH}/empty"
expect "T5b: a directory without workflows is a usage error, not a silent pass" 2 "usage" "${SCRATCH}/empty"

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
