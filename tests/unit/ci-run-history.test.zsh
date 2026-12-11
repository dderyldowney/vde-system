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

# Wiring test for the CI test run history (Signet #779, TS-10 step 4). The runner appends one JSON line per suite to a history
# file; a CI checkout is fresh, so before this the history of every CI run was lost with the job, and the repeat-flake rule and
# the report had only the current run on CI. The Sovereign Tests job now:
#   - points the runner at one history file under the runner temp directory (VDE_TEST_HISTORY_FILE, set on the step: the runner
#     context is not allowed at job level),
#   - restores it from the newest cache saved under the key prefix test-history- (a cache saved on the default branch is readable
#     by every pull request; a pull request's own cache is visible only to itself) BEFORE the runner step,
#   - saves it again and uploads it as a workflow artifact AFTER the runner step, even when the run failed (if: always()), so a
#     failing run's lines are kept too (the artifact is the durable per-run record, the cache is the carry-forward),
#   - prints the history report into the job summary, guarded by the file existing.
#
# Cases (the workflow is read as text; the job block is the text from "  sovereign-tests:" to the next job key):
#   H1  the runner step sets VDE_TEST_HISTORY_FILE to ${{ runner.temp }}/vde-test-history.jsonl.
#   H2  a restore step comes before the runner step: actions/cache/restore, the same path, a key that ends in the run id and
#       attempt, and a restore-keys prefix test-history-.
#   H3  a save step after the runner step: actions/cache/save, if: always(), the same path, a key with the run id and attempt.
#   H4  an upload step after the runner step: actions/upload-artifact, if: always(), the same path, if-no-files-found: ignore,
#       an explicit retention-days.
#   H5  a report step after the runner step: if: always(), runs bin/vde-test-report.zsh --file on the same file, appends to
#       GITHUB_STEP_SUMMARY, and only when the file exists and is not empty.
#   H6  every new action is pinned to a full 40-character commit SHA with its release in a trailing comment (a tag or a branch can be
#       repointed by the action's owner; Dependabot reads the comment and keeps the SHA current).
#   H9  a trim step between the restore and the runner keeps the last 7000 lines (about 60 runs) so the carried file cannot grow without
#       bound, and records the line count before the run in GITHUB_ENV.
#   H10 an extract step after the runner (if: always()) writes only this run's lines (those after the recorded count) to
#       vde-test-history-this-run.jsonl, which is what the artifact uploads (H4), so the artifact does not repeat the whole history.
#   H11 a size check after the runner (if: always(), id history-size) measures the file with wc -c against 5 MiB and fails the job loudly
#       when it is bigger; the save and upload steps run only when it succeeded (always() and its outcome), so an oversized file is
#       never carried forward. The trim (H9) also bounds the carried file by bytes (4 MiB) and drops lines over 600 characters.
#   H7  the job keeps its read-only permissions (contents, checks, pull-requests, issues: read) and no job-level env.
#   H8  controls: each rule reports a fixture workflow that breaks it (each fixture must differ from the real text), and the
#       real text is clean.

typeset -g ROOT="" WF=".github/workflows/vde-ci.yml" HIST='${{ runner.temp }}/vde-test-history.jsonl' THIS='${{ runner.temp }}/vde-test-history-this-run.jsonl'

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
    local text="$1" job restore trim extract sizechk runner save upload report n_restore n_trim n_extract n_sizechk n_runner n_save n_upload n_report
    job="$(job_block "${text}")"
    [[ -n "${job}" ]] || { print -r -- "H0 the sovereign-tests job was not found"; return 0; }
    runner="$(step_block "${job}" 'Run Sovereign Test Runner')"
    restore="$(step_block "${job}" 'Restore test run history')"
    trim="$(step_block "${job}" 'Trim test run history')"
    extract="$(step_block "${job}" 'Extract this run test history')"
    sizechk="$(step_block "${job}" 'Check test run history size')"
    save="$(step_block "${job}" 'Save test run history')"
    upload="$(step_block "${job}" 'Upload test run history')"
    report="$(step_block "${job}" 'Test run history report')"
    n_trim="$(line_of "${job}" 'Trim test run history')"; n_extract="$(line_of "${job}" 'Extract this run test history')"; n_sizechk="$(line_of "${job}" 'Check test run history size')"
    n_restore="$(line_of "${job}" 'Restore test run history')"; n_runner="$(line_of "${job}" 'Run Sovereign Test Runner')"
    n_save="$(line_of "${job}" 'Save test run history')"; n_upload="$(line_of "${job}" 'Upload test run history')"
    n_report="$(line_of "${job}" 'Test run history report')"

    [[ "${runner}" == *"VDE_TEST_HISTORY_FILE: ${HIST}"* ]] || print -r -- "H1 the runner step does not set VDE_TEST_HISTORY_FILE to ${HIST}"

    [[ -n "${restore}" ]] || print -r -- "H2 there is no Restore test run history step"
    if [[ -n "${restore}" ]]; then
        (( n_restore < n_runner )) || print -r -- "H2 the restore step is not before the runner step"
        [[ "${restore}" == *'uses: actions/cache/restore@'* ]] || print -r -- "H2 the restore step does not use actions/cache/restore"
        [[ "${restore}" == *"path: ${HIST}"* ]] || print -r -- "H2 the restore step path is not the history file"
        [[ "${restore}" == *'key: test-history-${{ github.run_id }}-${{ github.run_attempt }}'* ]] || print -r -- "H2 the restore key is not test-history-<run id>-<attempt>"
        [[ "${restore}" == *'restore-keys:'* && "${restore}" == *$'\n            test-history-'* ]] || print -r -- "H2 the restore step has no test-history- restore-keys prefix"
    fi

    [[ -n "${trim}" ]] || print -r -- "H9 there is no Trim test run history step"
    if [[ -n "${trim}" ]]; then
        (( n_trim > n_restore && n_trim < n_runner )) || print -r -- "H9 the trim step is not between the restore step and the runner step"
        [[ "${trim}" == *'tail -n 7000 '* ]] || print -r -- "H9 the trim step does not keep the last 7000 lines"
        [[ "${trim}" == *'cap=4194304 '* && "${trim}" == *'tail -c "${cap}"'* ]] || print -r -- "H9 the trim step does not bound the carried file to 4 MiB by bytes"
        [[ "${trim}" == *'maxline=600'* && "${trim}" == *'${#line} <= maxline'* ]] || print -r -- "H9 the trim step does not drop lines longer than 600 characters"
        [[ "${trim}" == *VDE_HISTORY_LINES_BEFORE*GITHUB_ENV* ]] || print -r -- "H9 the trim step does not record the line count in GITHUB_ENV"
        [[ "${trim}" == *'[[ -s '* ]] || print -r -- "H9 the trim step is not guarded by the file existing and not being empty"
    fi

    [[ -n "${extract}" ]] || print -r -- "H10 there is no Extract this run test history step"
    if [[ -n "${extract}" ]]; then
        (( n_extract > n_runner )) || print -r -- "H10 the extract step is not after the runner step"
        [[ "${extract}" == *'if: always()'* ]] || print -r -- "H10 the extract step does not run when the tests failed (if: always())"
        [[ "${extract}" == *'tail -n +'*VDE_HISTORY_LINES_BEFORE* ]] || print -r -- "H10 the extract step does not keep only the lines after the recorded count"
        [[ "${extract}" == *"${THIS}"* ]] || print -r -- "H10 the extract step does not write ${THIS}"
    fi

    [[ -n "${sizechk}" ]] || print -r -- "H11 there is no Check test run history size step"
    if [[ -n "${sizechk}" ]]; then
        (( n_sizechk > n_runner && n_sizechk < n_save )) || print -r -- "H11 the size check is not between the runner step and the save step"
        [[ "${sizechk}" == *'id: history-size'* ]] || print -r -- "H11 the size check has no id history-size (the save and upload steps depend on its outcome)"
        [[ "${sizechk}" == *'if: always()'* ]] || print -r -- "H11 the size check does not run when the tests failed (if: always())"
        [[ "${sizechk}" == *'cap=5242880'$'\n'* && "${sizechk}" == *'wc -c'* ]] || print -r -- "H11 the size check does not measure the file against 5 MiB"
        [[ "${sizechk}" == *'exit 1'* ]] || print -r -- "H11 the size check does not fail the job when the file is too big"
    fi

    [[ -n "${save}" ]] || print -r -- "H3 there is no Save test run history step"
    if [[ -n "${save}" ]]; then
        (( n_save > n_runner )) || print -r -- "H3 the save step is not after the runner step"
        [[ "${save}" == *'uses: actions/cache/save@'* ]] || print -r -- "H3 the save step does not use actions/cache/save"
        [[ "${save}" == *"if: always() && steps.history-size.outcome == 'success'"* ]] || print -r -- "H3 the save step must run when the tests failed but not when the size check failed (if: always() && steps.history-size.outcome == 'success')"
        [[ "${save}" == *"path: ${HIST}"* ]] || print -r -- "H3 the save step path is not the history file"
        [[ "${save}" == *'key: test-history-${{ github.run_id }}-${{ github.run_attempt }}'* ]] || print -r -- "H3 the save key is not test-history-<run id>-<attempt>"
    fi

    [[ -n "${upload}" ]] || print -r -- "H4 there is no Upload test run history step"
    if [[ -n "${upload}" ]]; then
        (( n_upload > n_runner )) || print -r -- "H4 the upload step is not after the runner step"
        [[ "${upload}" == *'uses: actions/upload-artifact@'* ]] || print -r -- "H4 the upload step does not use actions/upload-artifact"
        [[ "${upload}" == *"if: always() && steps.history-size.outcome == 'success'"* ]] || print -r -- "H4 the upload step must run when the tests failed but not when the size check failed (if: always() && steps.history-size.outcome == 'success')"
        [[ "${upload}" == *"path: ${THIS}"* ]] || print -r -- "H4 the upload path is not this run's lines (${THIS}), the cumulative file would be stored again every run"
        [[ "${upload}" == *'if-no-files-found: ignore'* ]] || print -r -- "H4 the upload does not ignore a missing file"
        [[ "${upload}" =~ 'retention-days: [0-9]+' ]] || print -r -- "H4 the upload has no explicit retention-days"
    fi

    [[ -n "${report}" ]] || print -r -- "H5 there is no Test run history report step"
    if [[ -n "${report}" ]]; then
        (( n_report > n_runner )) || print -r -- "H5 the report step is not after the runner step"
        [[ "${report}" == *'if: always()'* ]] || print -r -- "H5 the report step does not run when the tests failed (if: always())"
        [[ "${report}" == *'bin/vde-test-report.zsh --file'* ]] || print -r -- "H5 the report step does not run bin/vde-test-report.zsh --file"
        [[ "${report}" == *GITHUB_STEP_SUMMARY* ]] || print -r -- "H5 the report is not appended to the job summary"
        [[ "${report}" == *'[[ -s '* ]] || print -r -- "H5 the report step is not guarded by the file existing and not being empty"
    fi

    local a
    for a in "${(@f)$(print -r -- "${restore}${save}${upload}" | grep -E '^ +uses:')}"; do
        [[ -z "${a}" ]] && continue
        [[ "${a}" =~ '@[0-9a-f]{40} # v[0-9]+\.[0-9]+\.[0-9]+$' ]] || print -r -- "H6 an action is not pinned to a full commit SHA with its release in a comment: ${a}"
    done

    [[ "${job}" == *$'      contents: read\n      checks: read\n      pull-requests: read\n      issues: read'* ]] || print -r -- "H7 the job lost its read-only permissions"
    [[ "${job}" != *$'\n    env:'* ]] || print -r -- "H7 the job has a job-level env (the runner context is not allowed there)"
}

# drop_always_after TEXT NAME: TEXT without the "if: always()" line of the step named NAME (a fixture builder: line by line, because
# the parentheses of the line are glob characters inside ${var/pattern/replacement})
drop_always_after() {
    local text="$1" name="$2" line out="" armed=0
    for line in "${(@f)text}"; do
        if [[ "${line}" == "      - name: ${name}" ]]; then armed=1; out+="${line}"$'\n'; continue; fi
        if (( armed )) && [[ "${line}" == '        if: always()'* ]]; then armed=0; continue; fi
        [[ "${line}" == '      - name:'* ]] && armed=0
        out+="${line}"$'\n'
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
    test_start "H1-H7 the real workflow keeps the run history across CI runs"
    [[ -z "${out}" ]] && test_pass "H1-H7 the real workflow is sound" || test_fail "H1-H7" "${out//$'\n'/ | }"

    # H8: each rule bites on a fixture that breaks it
    expect_problem "H8a no VDE_TEST_HISTORY_FILE on the runner step" "${REAL//VDE_TEST_HISTORY_FILE:/VDE_TEST_HISTORY_NAME:}" "H1"
    expect_problem "H8b no restore-keys prefix" "${REAL//test-history-$'\n'/zz-$'\n'}" "H2"
    expect_problem "H8c the save step does not run when the tests failed" "$(drop_always_after "${REAL}" 'Save test run history')" "H3"
    expect_problem "H8d the upload keeps no retention" "${REAL//retention-days:/retention-xx:}" "H4"
    expect_problem "H8e the report is not guarded by the file" "${REAL//\[\[ -s /\[\[ -e }" "H5"
    expect_problem "H8f an action pinned to a tag, not a commit SHA" "${REAL/actions\/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2/actions\/upload-artifact@v7}" "H6"
    expect_problem "H8h the trim keeps a different number of lines" "${REAL//tail -n 7000/tail -n 70000}" "H9"
    expect_problem "H8i the upload sends the cumulative file" "${REAL//vde-test-history-this-run.jsonl/vde-test-history.jsonl}" "H4"
    expect_problem "H8j the carried file is not bounded by bytes" "${REAL//cap=4194304/cap=4194305}" "H9"
    expect_problem "H8k the size limit is changed" "${REAL//cap=5242880/cap=52428800}" "H11"
    expect_problem "H8l the save step ignores the size check" "${REAL//\&\& steps.history-size.outcome == \'success\'/}" "H3"
    expect_problem "H8g the job gets a job-level env" "${REAL/$'    permissions:\n      contents: read\n      checks: read'/$'    env:\n      A: b\n    permissions:\n      contents: read\n      checks: read'}" "H7"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
