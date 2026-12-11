#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

# Wiring test for the CI test run history (Signet #779, TS-10 step 4). The runner appends one JSON line per suite to a history file;
# a CI checkout is fresh, so the Sovereign Tests job carries the file between runs. All that is done to the file is done by
# bin/vde-test-history.zsh (tested by tests/unit/test-history-script.test.zsh); this test pins how the workflow uses it. The
# workflow is read as text; the job block is the text from "  sovereign-tests:" to the next job key.
#
#   H1  the runner step has the id sovereign-runner and sets VDE_TEST_HISTORY_FILE to one file under the runner temp directory.
#   H2  two restore steps come before the runner step, each actions/cache/restore with continue-on-error: the BASE history
#       (restore-keys prefix test-history-base-, saved only by default-branch runs, so every pull request sees newer base runs)
#       and the run's OWN scope (prefix test-history-pr-).
#   H9  a build step merges the two (bin/vde-test-history.zsh merge, which also bounds), warns and starts empty when it fails, and
#       records the line count before the run in GITHUB_ENV.
#   H10 an extract step after the runner writes only this run's lines (bin/vde-test-history.zsh since), and does nothing when the
#       line count was never recorded; it runs only when the runner finished (success or failure), never for a cancelled or
#       skipped runner, so an interrupted run's partial lines are never persisted.
#   H15 after the runner the newest base history is restored again and merged with the file (bin/vde-test-history.zsh merge), so
#       runs that overlapped, and base runs newer than the restore, are not lost.
#   H11 the size check (id history-size, if: always() and the runner finished) runs bin/vde-test-history.zsh check, has no
#       continue-on-error, and sets the output persist=true only after the check passed.
#   H3  the save step runs only when persist is true (always(), so also when the tests failed), with continue-on-error, under a key
#       test-history-base-... on the default branch and test-history-pr-... elsewhere.
#   H4  the upload step runs only when persist is true, with continue-on-error, sends only this run's lines, ignores a missing
#       file and sets retention-days.
#   H5  the report step (if: always()) captures bin/vde-test-report.zsh output first, with errexit, so a failing report fails it.
#   H6  every new action is pinned to a full 40-character commit SHA with its release in a trailing comment.
#   H7  the job keeps its read-only permissions and has no job-level env.
#   H12 no line of the history steps, comments included, is longer than the 120 characters .editorconfig allows.
#   H14 the workflow has a top-level concurrency: pull request runs of one pull request cancel the superseded run; every other run
#       has its own group (the run id) and is never cancelled or queued behind another, so no commit's CI is skipped.
#   H8  controls: each rule reports a fixture that breaks it (each fixture must differ from the real text).

typeset -g ROOT="" WF=".github/workflows/vde-ci.yml" HIST='${{ runner.temp }}/vde-test-history.jsonl'
typeset -g THIS='${{ runner.temp }}/vde-test-history-this-run.jsonl' TOOL='bin/vde-test-history.zsh'
typeset -g FIN="contains(fromJSON('[\"success\",\"failure\"]'), steps.sovereign-runner.outcome)"

# job_block TEXT: the sovereign-tests job (from its key to the next job key at the same indent)
job_block() {
    local text="$1" line out="" in=0
    for line in "${(@f)text}"; do
        if [[ "${line}" == '  sovereign-tests:' ]]; then in=1; out+="${line}"$'\n'; continue; fi
        if (( in )) && [[ "${line}" =~ '^  [a-z0-9-]+:$' ]]; then break; fi
        (( in )) && out+="${line}"$'\n'
    done
    print -rn -- "${out}"
}
# step_block JOB NAME: the step whose "- name:" is NAME (to the next step or the end of the job)
step_block() {
    local job="$1" name="$2" line out="" in=0
    for line in "${(@f)job}"; do
        if [[ "${line}" == "      - name: ${name}" ]]; then in=1; out+="${line}"$'\n'; continue; fi
        if (( in )) && [[ "${line}" == '      - name:'* || "${line}" == '      - uses:'* ]]; then break; fi
        (( in )) && out+="${line}"$'\n'
    done
    print -rn -- "${out}"
}
# line_of JOB NAME: the line number (1-based, inside JOB) of the step named NAME, or 0
line_of() {
    local job="$1" name="$2" line
    local -i n=0
    for line in "${(@f)job}"; do
        n+=1
        [[ "${line}" == "      - name: ${name}" ]] && { print -r -- "${n}"; return 0; }
    done
    print -r -- 0
}

# check_workflow TEXT: prints one problem per line, nothing when the workflow is sound
check_workflow() {
    local text="$1" job nm name a l12 over12=""
    local -A blk=() pos=()
    local -a names=( 'Restore test run history (base)' 'Restore test run history (own)' 'Build test run history'
        'Run Sovereign Test Runner' 'Extract this run test history' 'Restore base test run history again'
        'Merge test run history' 'Check test run history size' 'Save test run history' 'Upload test run history'
        'Test run history report' )
    job="$(job_block "${text}")"
    [[ -n "${job}" ]] || { print -r -- "H0 the sovereign-tests job was not found"; return 0; }
    for name in "${names[@]}"; do blk[${name}]="$(step_block "${job}" "${name}")"; pos[${name}]="$(line_of "${job}" "${name}")"; done
    local runner="${blk[Run Sovereign Test Runner]}" rb="${blk[Restore test run history (base)]}" ro="${blk[Restore test run history (own)]}"
    local build="${blk[Build test run history]}" extract="${blk[Extract this run test history]}" again="${blk[Restore base test run history again]}"
    local merge="${blk[Merge test run history]}" sizechk="${blk[Check test run history size]}" save="${blk[Save test run history]}"
    local upload="${blk[Upload test run history]}" report="${blk[Test run history report]}"
    local -i n_runner=${pos[Run Sovereign Test Runner]}

    [[ "${runner}" == *'id: sovereign-runner'* ]] || print -r -- "H1 the runner step has no id sovereign-runner"
    [[ "${runner}" == *"VDE_TEST_HISTORY_FILE: ${HIST}"* ]] || print -r -- "H1 the runner step does not set VDE_TEST_HISTORY_FILE to ${HIST}"

    local scope prefix body
    for scope in base own; do
        if [[ ${scope} == base ]]; then body="${rb}"; prefix='test-history-base-'; name='Restore test run history (base)'
        else body="${ro}"; prefix='test-history-pr-'; name='Restore test run history (own)'; fi
        [[ -n "${body}" ]] || { print -r -- "H2 there is no '${name}' step"; continue; }
        (( pos[${name}] < n_runner )) || print -r -- "H2 the ${scope} restore is not before the runner step"
        [[ "${body}" == *'uses: actions/cache/restore@'* ]] || print -r -- "H2 the ${scope} restore does not use actions/cache/restore"
        [[ "${body}" == *'continue-on-error: true'* ]] || print -r -- "H13 the ${scope} restore may fail the job on a cache outage (continue-on-error: true)"
        [[ "${body}" == *'restore-keys: |'$'\n'"            ${prefix}"* ]] || print -r -- "H2 the ${scope} restore has no ${prefix} restore-keys prefix"
        [[ "${body}" == *"path: \${{ runner.temp }}/vde-history-${scope}.jsonl"* ]] || print -r -- "H2 the ${scope} restore path is not vde-history-${scope}.jsonl"
    done

    [[ -n "${build}" ]] || print -r -- "H9 there is no Build test run history step"
    if [[ -n "${build}" ]]; then
        (( pos[Build test run history] < n_runner && pos[Build test run history] > pos[Restore test run history (own)] )) || print -r -- "H9 the build step is not between the restores and the runner"
        [[ "${build}" == *"${TOOL} merge"* ]] || print -r -- "H9 the build step does not run ${TOOL} merge"
        [[ "${build}" == *'::warning::'* ]] || print -r -- "H9 the build step does not warn (and start empty) when the merge fails"
        [[ "${build}" == *VDE_HISTORY_LINES_BEFORE*GITHUB_ENV* ]] || print -r -- "H9 the build step does not record the line count in GITHUB_ENV"
    fi

    [[ -n "${extract}" ]] || print -r -- "H10 there is no Extract this run test history step"
    if [[ -n "${extract}" ]]; then
        (( pos[Extract this run test history] > n_runner )) || print -r -- "H10 the extract step is not after the runner step"
        [[ "${extract}" == *"if: always() && ${FIN}"* ]] || print -r -- "H10 the extract step does not run only when the runner finished (success or failure)"
        [[ "${extract}" == *'[[ -n "${VDE_HISTORY_LINES_BEFORE:-}"'* ]] || print -r -- "H10 the extract step does not skip when the line count was never recorded"
        [[ "${extract}" == *"${TOOL} since"*VDE_HISTORY_LINES_BEFORE* ]] || print -r -- "H10 the extract step does not run ${TOOL} since with the recorded count"
        [[ "${extract}" == *"${THIS}"* ]] || print -r -- "H10 the extract step does not write ${THIS}"
    fi

    [[ -n "${again}" && -n "${merge}" ]] || print -r -- "H15 the base history is not restored again and merged after the runner"
    if [[ -n "${again}" && -n "${merge}" ]]; then
        (( pos[Restore base test run history again] > n_runner && pos[Merge test run history] > pos[Restore base test run history again] )) || print -r -- "H15 the second restore and the merge are not after the runner, in that order"
        [[ "${again}" == *'uses: actions/cache/restore@'* && "${again}" == *'continue-on-error: true'* ]] || print -r -- "H15 the second restore is not a continue-on-error actions/cache/restore"
        [[ "${again}" == *'restore-keys: |'$'\n''            test-history-base-'* ]] || print -r -- "H15 the second restore has no test-history-base- prefix"
        [[ "${merge}" == *"${TOOL} merge"*vde-history-base-latest.jsonl* ]] || print -r -- "H15 the merge does not combine the newest base history with the file"
        [[ "${merge}" == *"if: always() && ${FIN}"* && "${again}" == *"if: always() && ${FIN}"* ]] || print -r -- "H15 the second restore and the merge do not run only when the runner finished"
    fi

    [[ -n "${sizechk}" ]] || print -r -- "H11 there is no Check test run history size step"
    if [[ -n "${sizechk}" ]]; then
        (( pos[Check test run history size] > pos[Merge test run history] && pos[Check test run history size] < pos[Save test run history] )) || print -r -- "H11 the size check is not between the merge and the save step"
        [[ "${sizechk}" == *'id: history-size'* ]] || print -r -- "H11 the size check has no id history-size"
        [[ "${sizechk}" == *"if: always() && ${FIN}"* ]] || print -r -- "H11 the size check does not run only when the runner finished"
        [[ "${sizechk}" == *"${TOOL} check"* ]] || print -r -- "H11 the size check does not run ${TOOL} check"
        [[ "${sizechk}" == *'scope=base'* && "${sizechk}" == *'scope=pr'* && "${sizechk}" == *default_branch* ]] || print -r -- "H11 the size check does not set the cache scope output (base on the default branch, pr elsewhere)"
        [[ "${sizechk}" == *'setopt errexit pipefail'* && "${sizechk}" == *'persist=true'*GITHUB_OUTPUT* ]] || print -r -- "H11 the size check does not set persist=true only after the check passed (errexit, then the output)"
        [[ "${sizechk}" != *'continue-on-error'* ]] || print -r -- "H11 the size check must be able to fail the job (no continue-on-error)"
    fi

    local cond="if: always() && steps.history-size.outputs.persist == 'true'"
    [[ -n "${save}" ]] || print -r -- "H3 there is no Save test run history step"
    if [[ -n "${save}" ]]; then
        (( pos[Save test run history] > pos[Check test run history size] )) || print -r -- "H3 the save step is not after the size check"
        [[ "${save}" == *'uses: actions/cache/save@'* ]] || print -r -- "H3 the save step does not use actions/cache/save"
        [[ "${save}" == *"${cond}"* ]] || print -r -- "H3 the save step does not run only when persist is true (${cond})"
        [[ "${save}" == *'continue-on-error: true'* ]] || print -r -- "H13 the save step may fail the job on a cache outage (continue-on-error: true)"
        [[ "${save}" == *"path: ${HIST}"* ]] || print -r -- "H3 the save step path is not the history file"
        [[ "${save}" == *'key: test-history-${{ steps.history-size.outputs.scope }}-${{ github.run_id }}-'* ]] || print -r -- "H3 the save key does not use the scope output (base on the default branch, pr elsewhere)"
    fi

    [[ -n "${upload}" ]] || print -r -- "H4 there is no Upload test run history step"
    if [[ -n "${upload}" ]]; then
        [[ "${upload}" == *'uses: actions/upload-artifact@'* ]] || print -r -- "H4 the upload step does not use actions/upload-artifact"
        [[ "${upload}" == *"${cond}"* ]] || print -r -- "H4 the upload step does not run only when persist is true (${cond})"
        [[ "${upload}" == *'continue-on-error: true'* ]] || print -r -- "H13 the upload step may fail the job on an artifact outage (continue-on-error: true)"
        [[ "${upload}" == *"path: ${THIS}"* ]] || print -r -- "H4 the upload path is not this run's lines (${THIS})"
        [[ "${upload}" == *'if-no-files-found: ignore'* ]] || print -r -- "H4 the upload does not ignore a missing file"
        [[ "${upload}" =~ 'retention-days: [0-9]+' ]] || print -r -- "H4 the upload has no explicit retention-days"
    fi

    [[ -n "${report}" ]] || print -r -- "H5 there is no Test run history report step"
    if [[ -n "${report}" ]]; then
        (( pos[Test run history report] > n_runner )) || print -r -- "H5 the report step is not after the runner step"
        [[ "${report}" == *'if: always()'* ]] || print -r -- "H5 the report step does not run when the tests failed (if: always())"
        [[ "${report}" == *'bin/vde-test-report.zsh --file'* && "${report}" == *GITHUB_STEP_SUMMARY* ]] || print -r -- "H5 the report is not produced by bin/vde-test-report.zsh --file and appended to the job summary"
        [[ "${report}" == *'[[ -s '* ]] || print -r -- "H5 the report step is not guarded by the file existing and not being empty"
        [[ "${report}" == *'setopt errexit pipefail'* && "${report}" == *'report="$(bin/vde-test-report.zsh --file'* ]] || print -r -- "H5 the report step hides a failing report (it must capture the report first, with errexit)"
    fi

    for a in "${(@f)$(print -r -- "${rb}${ro}${again}${save}${upload}" | grep -E '^ +uses:')}"; do
        [[ -z "${a}" ]] && continue
        [[ "${a}" =~ '@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$' ]] || print -r -- "H6 an action is not pinned to a full commit SHA with its release in a comment: ${a}"
    done

    [[ "${job}" == *$'      contents: read\n      checks: read\n      pull-requests: read\n      issues: read'* ]] || print -r -- "H7 the job lost its read-only permissions"
    [[ "${job}" != *$'\n    env:'* ]] || print -r -- "H7 the job has a job-level env (the runner context is not allowed there)"

    for nm in "${names[@]}"; do
        [[ "${nm}" == 'Run Sovereign Test Runner' ]] && continue   # its block ends with comments that are not part of this change
        for l12 in "${(@f)blk[${nm}]}"; do
            [[ "${l12}" == '  # '* ]] && break   # the banner comment of the next job, not part of this step
            (( ${#l12} <= 120 )) || over12+="[${l12[1,40]}...] "
        done
    done
    [[ -z "${over12}" ]] || print -r -- "H12 lines over the 120 character limit of .editorconfig: ${over12}"

    [[ "${text}" == *$'\nconcurrency:\n  group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.run_id }}\n'* ]] || print -r -- "H14 no top-level concurrency group (pull request number, else the run id)"
    [[ "${text}" == *$'\n  cancel-in-progress: ${{ github.event_name == \'pull_request\' }}\n'* ]] || print -r -- "H14 cancel-in-progress is not limited to pull request runs"
}

# swap_line TEXT OLD NEW: TEXT with every line equal to OLD replaced by NEW (a fixture builder: no pattern characters involved)
swap_line() {
    local text="$1" old="$2" new="$3" line out=""
    for line in "${(@f)text}"; do
        if [[ "${line}" == "${old}" ]]; then out+="${new}"$'\n'; else out+="${line}"$'\n'; fi
    done
    print -rn -- "${out%$'\n'}"
}

# expect_problem LABEL TEXT FRAGMENT: check_workflow reports a problem containing FRAGMENT, and the fixture differs from the real text
expect_problem() {
    local label="$1" fixture="$2" frag="$3" out
    test_start "${label}"
    [[ "${fixture}" != "${REAL}" ]] || { test_fail "${label}" "the fixture is the real text (a vacuous control)"; return; }
    out="$(check_workflow "${fixture}")"
    [[ "${out}" == *"${frag}"* ]] && test_pass "${label}" || test_fail "${label}" "wanted [${frag}]; got [${out//$'\n'/ | }]"
}

main() {
    if [[ -z "${VDE_ROOT_DIR:-}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:h:h:h}"; fi
    ROOT="${VDE_ROOT_DIR}"
    [[ -f "${ROOT}/${WF}" ]] || { test_fail "H0" "${WF} is missing"; return 1; }
    typeset -g REAL; REAL="$(<"${ROOT}/${WF}")"

    local out; out="$(check_workflow "${REAL}")"
    test_start "H1-H15 the real workflow keeps the run history across CI runs, bound, merged and checked"
    [[ -z "${out}" ]] && test_pass "H1-H15 the real workflow is sound" || test_fail "H1-H15" "${out//$'\n'/ | }"

    # H8: each rule bites on a fixture that breaks it
    expect_problem "H8a the runner has no id" "${REAL//id: sovereign-runner/id: other-runner}" "H1"
    expect_problem "H8b the base restore loses its prefix" "${REAL//            test-history-base-$'\n'/            test-history-zz-$'\n'}" "H2"
    expect_problem "H8c the save step runs without the size check" "${REAL//steps.history-size.outputs.persist == \'true\'/true}" "H3"
    expect_problem "H8d the upload keeps no retention" "${REAL//retention-days:/retention-xx:}" "H4"
    expect_problem "H8e the report is not guarded by the file" "${REAL//\[\[ -s /\[\[ -e }" "H5"
    expect_problem "H8f an action pinned to a tag, not a commit SHA" "${REAL/actions\/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2/actions\/upload-artifact@v7}" "H6"
    expect_problem "H8g the job gets a job-level env" "${REAL/$'    permissions:\n      contents: read\n      checks: read'/$'    env:\n      A: b\n    permissions:\n      contents: read\n      checks: read'}" "H7"
    expect_problem "H8h the build step does not merge" "${REAL//${TOOL} merge \"\${VDE_TEST_HISTORY_FILE}\"/true \"\${VDE_TEST_HISTORY_FILE}\"}" "H9"
    expect_problem "H8i the upload sends the cumulative file" "${REAL//vde-test-history-this-run.jsonl/vde-test-history.jsonl}" "H4"
    expect_problem "H8j an interrupted run is persisted" "$(swap_line "${REAL}" "        if: always() && ${FIN}" "        if: always()")" "H10"
    expect_problem "H8k the size check can no longer fail the job" "${REAL//id: history-size/continue-on-error: true$'\n'        id: history-size}" "H11"
    expect_problem "H8l the second restore is dropped" "${REAL//Restore base test run history again/Restore something else}" "H15"
    expect_problem "H8m a cache outage fails the job" "${REAL//continue-on-error: true/continue-on-error: false}" "H13"
    expect_problem "H8n a line over 120 characters" "$(swap_line "${REAL}" '          restore-keys: |' "          # ${(l:130::x:)}"$'\n''          restore-keys: |')" "H12"
    expect_problem "H8o a failing report is hidden" "$(swap_line "${REAL}" '            report="$(bin/vde-test-report.zsh --file "${VDE_TEST_HISTORY_FILE}")"' '            bin/vde-test-report.zsh --file "${VDE_TEST_HISTORY_FILE}" >> "${GITHUB_STEP_SUMMARY}"')" "H5"
    expect_problem "H8p pull request runs are not cancelled" "${REAL//cancel-in-progress: \$\{\{ github.event_name == \'pull_request\' \}\}/cancel-in-progress: false}" "H14"
    expect_problem "H8q every run shares one group" "${REAL//github.event.pull_request.number || github.run_id/github.ref}" "H14"
    expect_problem "H8r the save key ignores the default branch scope" "${REAL//steps.history-size.outputs.scope/\'pr\'}" "H3"
    expect_problem "H8s the size check no longer sets the scope" "${REAL//scope=base/scope=pr}" "H11"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
