#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-test-summary.zsh, the Markdown summary of one Sovereign run (Signet #784, step 2).
#
# Every case first runs a copy of the REAL runner in a stub fixture with VDE_TEST_JUNIT_FILE set, so the results file
# is the runner's own output and is never hand-written. Then the REAL summary script reads that file. No containers,
# no network. The summary is run from the repository root in a clean environment with a comma-decimal locale.

# GIT_* scrub (Signet #656): the variables that select a repository would make the fixture write into the enclosing one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_TEST_JOBS VDE_TEST_TIMING_FILE VDE_TEST_JUNIT_FILE VDE_DOCKER_EVENTS_TIMEOUT VDE_POL_STAMP_TTL

typeset ROOT="${0:A:h:h:h}"
typeset RUNNER_SRC="${ROOT}/tests/run-sovereign-tests.zsh"
typeset LIBENV_SRC="${ROOT}/lib/vde-test-env"
typeset SUMMARY_SRC="${ROOT}/bin/vde-test-summary.zsh"
typeset -g OUT='' RC=0 SUM='' SUM_RC=0 SLOW_ROWS=0 BUDGET_TEXT=''
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
# not ((x++)): that returns 1 when x was 0 and would trip the `&& pass || fail` pattern
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/test-summary.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

# ---------------------------------------------------------------------------
# Harness
# ---------------------------------------------------------------------------

new_fixture() {  # new_fixture NAME -> SCRATCH/NAME: the REAL runner and lib, a stub audit, a stub integration suite, a stub docker; no unit suites yet
    local f="${SCRATCH}/$1"
    mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" \
        "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" "${f}/state" "${f}/tmproot" "${f}/out" || return 1
    cp "${RUNNER_SRC}" "${f}/tests/run-sovereign-tests.zsh" || return 1
    cp "${LIBENV_SRC}" "${f}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
    print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker" || return 1
    print -l -- '# Serial unit suites (fixture): header only' > "${f}/tests/serial-unit-suites.txt" || return 1
    chmod +x "${f}/bin/vde-enforce-uap.zsh" "${f}/tests/integration/vm-lifecycle-integration.test.zsh" \
        "${f}/stubs/docker" || return 1
}

count_suite() {  # count_suite FILE FIRST LATER: a stub suite that exits FIRST on its first run and LATER after, counting runs in RP_STATE
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "typeset -i first_rc=$2 later_rc=$3"
        cat <<'STUB'
# runner-junit fixture: counts its runs in RP_STATE, exits first_rc on the first run and later_rc after it
typeset f="${RP_STATE}/run-count.${0:t}" n=0
[[ -f "${f}" ]] && n="$(<"${f}")"
n=$(( n + 1 ))
print -r -- "${n}" > "${f}"
(( n == 1 )) && exit ${first_rc}
exit ${later_rc}
STUB
    } > "$1" && chmod +x "$1"
}

run_par() {  # run_par FIXTURE [NAME=value ...] -> OUT (colour codes removed) and RC; clean environment, comma-decimal locale
    setopt localoptions extendedglob
    local fix="$1" raw
    shift
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" LC_ALL=en_DK.utf8 \
        TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" FIXTURE_CALLER_HOME="${fix}/callerhome" \
        "$@" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}

run_summary() {  # run_summary ARGS... -> SUM (output, stderr included) and SUM_RC: the REAL summary script, from the repo root, clean environment with a test-owned HOME, comma-decimal locale
    local raw
    raw="$(cd "${ROOT}" && timeout 60 env -i HOME="${SCRATCH}" PATH="${PATH}" LC_ALL=en_DK.utf8 \
        zsh "${SUMMARY_SRC}" "$@" 2>&1; print -r -- "RC=$?")"
    SUM_RC="${raw##*RC=}"
    SUM="${raw%RC=*}"
}

slow_rows() {  # slow_rows TEXT -> SLOW_ROWS: the data rows of the Slowest suites table in TEXT
    local line
    local -i inside=0
    SLOW_ROWS=0
    for line in "${(@f)1}"; do
        if [[ "${line}" == '### Slowest suites' ]]; then inside=1; continue; fi
        (( inside )) || continue
        [[ "${line}" == '### '* ]] && break
        if [[ "${line}" == '| '* && "${line}" != '| Suite |'* && "${line}" != '| --- |'* ]]; then
            SLOW_ROWS=$(( SLOW_ROWS + 1 ))
        fi
    done
}

budget_text() {  # budget_text TEXT -> BUDGET_TEXT: the lines of the Time budget section of TEXT
    local line
    local -i inside=0
    BUDGET_TEXT=''
    for line in "${(@f)1}"; do
        if [[ "${line}" == '### Time budget' ]]; then inside=1; continue; fi
        (( inside )) || continue
        [[ "${line}" == '### '* ]] && break
        BUDGET_TEXT+="${line}"$'\n'
    done
}

# ---------------------------------------------------------------------------
# S1: mixed run, the summary of a real results file
# ---------------------------------------------------------------------------
test_start "S1 mixed run: summary FAIL, counts 7/5/1/1/1, failed, flaky, skipped and slowest sections, no comma in any number"
new_fixture s1 || exit 1
typeset S1="${SCRATCH}/s1"
count_suite "${S1}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${S1}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
count_suite "${S1}/tests/unit/bad.test.zsh" 5 5 || exit 1
count_suite "${S1}/tests/unit/ex.test.zsh" 0 0 || exit 1
print -l -- '# fixture exclusions' 'ex.test.zsh waiting_on_docker' > "${S1}/tests/ci-unit-exclusions.txt" || exit 1
run_par "${S1}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S1}/out/r.xml"
run_summary --junit "${S1}/out/r.xml"
typeset -a why=()
[[ "${RC}" == 1 ]] || why+=( "run-rc=${RC}" )
[[ -f "${S1}/out/r.xml" ]] || why+=( "no-results-file" )
(( SUM_RC == 0 )) || why+=( "summary-rc=${SUM_RC}" )
[[ "${SUM}" == *'## VDE test run: FAIL'* ]] || why+=( "no-FAIL-header" )
[[ "${SUM}" == *'| 7 | 5 | 1 | 1 | 1 | '* ]] || why+=( "no-count-row" )
[[ "${SUM}" == *'### Failed suites'* && "${SUM}" == *'- bad.test.zsh: failed'* ]] || why+=( "no-failed-section" )
[[ "${SUM}" == *'### Flaky suites'* && "${SUM}" == *'- fl-flaky.test.zsh:'* ]] || why+=( "no-flaky-section" )
[[ "${SUM}" == *'### Skipped suites'* && "${SUM}" == *'- ex.test.zsh: excluded: waiting\_on\_docker'* ]] || why+=( "no-skipped-section" )
[[ "${SUM}" == *'### Slowest suites'* && "${SUM}" == *'| Suite | Seconds |'* ]] || why+=( "no-slowest-table" )
[[ "${SUM}" != *'Parallel unit pool wall time'* ]] || why+=( "serial-run-has-pool-line" )
[[ "${SUM}" != *[0-9],[0-9]* ]] || why+=( "comma-in-number" )
if (( ${#why} == 0 )); then
    test_pass "S1 mixed run: FAIL header, row 7/5/1/1/1, failed, flaky and skipped sections, slowest table, no comma"
else
    test_fail "S1 mixed run summary" "${why[*]}"
fi

# ---------------------------------------------------------------------------
# S2: all-pass run
# ---------------------------------------------------------------------------
test_start "S2 all-pass run: header is PASS, no failed section, exit 0"
new_fixture s2 || exit 1
typeset S2="${SCRATCH}/s2"
count_suite "${S2}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${S2}/tests/unit/ok-b.test.zsh" 0 0 || exit 1
run_par "${S2}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S2}/out/r.xml"
run_summary --junit "${S2}/out/r.xml"
why=()
[[ "${RC}" == 0 ]] || why+=( "run-rc=${RC}" )
(( SUM_RC == 0 )) || why+=( "summary-rc=${SUM_RC}" )
[[ "${SUM}" == *'## VDE test run: PASS'* ]] || why+=( "no-PASS-header" )
[[ "${SUM}" != *'### Failed suites'* ]] || why+=( "failed-section-present" )
if (( ${#why} == 0 )); then
    test_pass "S2 all-pass: PASS header, no failed section, exit 0"
else
    test_fail "S2 all-pass summary" "${why[*]}"
fi

# ---------------------------------------------------------------------------
# S3: markup safety in a quarantine reason
# ---------------------------------------------------------------------------
test_start "S3 markup safety: a quarantine reason with angle brackets, pipe and ampersand is escaped in the summary"
new_fixture s3 || exit 1
typeset S3="${SCRATCH}/s3"
count_suite "${S3}/tests/unit/q-bad.test.zsh" 5 5 || exit 1
print -r -- 'q-bad.test.zsh dderyl #5 2099-01-01 a<b>|c&d' > "${S3}/tests/flaky-quarantine.txt" || exit 1
run_par "${S3}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S3}/out/r.xml"
run_summary --junit "${S3}/out/r.xml"
why=()
[[ -f "${S3}/out/r.xml" ]] || why+=( "no-results-file" )
(( SUM_RC == 0 )) || why+=( "summary-rc=${SUM_RC}" )
[[ "${SUM}" == *'a&lt;b&gt;\|c&amp;d'* ]] || why+=( "escaped-reason-missing" )
[[ "${SUM}" != *'<b>'* ]] || why+=( "raw-b-tag-in-output" )
if (( ${#why} == 0 )); then
    test_pass "S3 markup safety: reason escaped, no raw b tag"
else
    test_fail "S3 markup safety" "rc=${RC} ${why[*]}"
fi

# ---------------------------------------------------------------------------
# S4: pool run records the unit-phase wall time
# ---------------------------------------------------------------------------
test_start "S4 pool run (VDE_TEST_JOBS=3): the summary states the wall time from the results file, and the per-suite budget is within"
new_fixture s4 || exit 1
typeset S4="${SCRATCH}/s4"
count_suite "${S4}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${S4}/tests/unit/ok-b.test.zsh" 0 0 || exit 1
run_par "${S4}" VDE_TEST_JOBS=3 VDE_TEST_JUNIT_FILE="${S4}/out/r.xml"
run_summary --junit "${S4}/out/r.xml"
typeset xml_wall='' xl
for xl in "${(@f)$(<"${S4}/out/r.xml")}"; do
    if [[ "${xl}" =~ '<property name="unit_phase_wall_seconds" value="([0-9]+\.[0-9])"/>' ]]; then
        xml_wall="${match[1]}"
    fi
done
why=()
[[ -n "${xml_wall}" ]] || why+=( "no-wall-property-in-results-file" )
(( SUM_RC == 0 )) || why+=( "summary-rc=${SUM_RC}" )
[[ "${SUM}" == *"Parallel unit pool wall time: ${xml_wall} s"* ]] || why+=( "no-wall-line-for-${xml_wall}" )
[[ "${SUM}" == *'Per-suite budget of 150 s for unit suites: **within**.'* ]] || why+=( "no-within-line" )
if (( ${#why} == 0 )); then
    test_pass "S4 pool: wall line ${xml_wall} s from the results file, budget within"
else
    test_fail "S4 pool wall-time line" "rc=${RC} ${why[*]}"
fi

# ---------------------------------------------------------------------------
# S5: a slow unit suite is over a 0 s budget and within the default budget
# ---------------------------------------------------------------------------
test_start "S5 time budget: --budget 0 lists the slow unit suite under over, the default budget says within"
new_fixture s5 || exit 1
typeset S5="${SCRATCH}/s5"
print -l -- '#!/usr/bin/env zsh' 'zmodload zsh/zselect' 'zselect -t 20' 'exit 0' > "${S5}/tests/unit/slow.test.zsh" || exit 1
chmod +x "${S5}/tests/unit/slow.test.zsh" || exit 1
run_par "${S5}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S5}/out/r.xml"
why=()
[[ "${RC}" == 0 ]] || why+=( "run-rc=${RC}" )
run_summary --junit "${S5}/out/r.xml" --budget 0
(( SUM_RC == 0 )) || why+=( "budget0-rc=${SUM_RC}" )
budget_text "${SUM}"
[[ "${BUDGET_TEXT}" == *'**over**'* ]] || why+=( "no-over-marker" )
[[ "${BUDGET_TEXT}" == *'- slow.test.zsh: '* ]] || why+=( "slow-not-listed-under-over" )
run_summary --junit "${S5}/out/r.xml"
(( SUM_RC == 0 )) || why+=( "default-rc=${SUM_RC}" )
budget_text "${SUM}"
[[ "${BUDGET_TEXT}" == *'**within**'* ]] || why+=( "default-not-within" )
if (( ${#why} == 0 )); then
    test_pass "S5 time budget: slow suite over at 0 s, within at the default budget"
else
    test_fail "S5 time budget" "${why[*]} output=${SUM//$'\n'/ ; }"
fi

# ---------------------------------------------------------------------------
# S6: errors exit 2 with a clear message
# ---------------------------------------------------------------------------
test_start "S6 errors: a missing file, a plain text file, --top 0 and no results file each exit 2 with a message"
print -r -- 'just some plain text' > "${SCRATCH}/plain.txt" || exit 1
why=()
run_summary --junit "${SCRATCH}/no-such-file.xml"
(( SUM_RC == 2 )) || why+=( "missing-rc=${SUM_RC}" )
[[ "${SUM}" == *'cannot read the results file'* ]] || why+=( "missing-message" )
run_summary --junit "${SCRATCH}/plain.txt"
(( SUM_RC == 2 )) || why+=( "plain-rc=${SUM_RC}" )
[[ "${SUM}" == *'not a results file of the VDE test runner'* ]] || why+=( "plain-message" )
run_summary --junit "${S4}/out/r.xml" --top 0
(( SUM_RC == 2 )) || why+=( "top-zero-rc=${SUM_RC}" )
run_summary
(( SUM_RC == 2 )) || why+=( "no-junit-rc=${SUM_RC}" )
if (( ${#why} == 0 )); then
    test_pass "S6 errors: all four exit 2 with their messages"
else
    test_fail "S6 error exits" "${why[*]}"
fi

# ---------------------------------------------------------------------------
# S7: --top 2 lists exactly two slowest suites
# ---------------------------------------------------------------------------
test_start "S7 --top 2 lists exactly 2 data rows in the Slowest suites table"
run_summary --junit "${S1}/out/r.xml" --top 2
slow_rows "${SUM}"
if (( SUM_RC == 0 && SLOW_ROWS == 2 )); then
    test_pass "S7 --top 2: 2 data rows"
else
    test_fail "S7 --top 2" "summary-rc=${SUM_RC} rows=${SLOW_ROWS}"
fi

typeset -g WF_BLOCK=''
wf_step_block() {  # wf_step_block NAME -> WF_BLOCK: the lines of workflow step NAME, from its '- name:' line to the next '- name:' line
    local line
    local -i inside=0
    WF_BLOCK=''
    for line in "${(@f)$(<"${WF}")}"; do
        if (( inside )) && [[ "${line}" == *'- name: '* ]]; then inside=0; fi
        if [[ "${line}" == *"- name: ${1}" ]]; then inside=1; fi
        (( inside )) && WF_BLOCK+="${line}"$'\n'
    done
}

test_start "S8 the CI workflow: both runner-written steps set VDE_TEST_JUNIT_FILE at step level, the sovereign-tests job has no job-level env and no runner context before its steps, the summary step is always() and calls --junit"
typeset WF="${ROOT}/.github/workflows/vde-ci.yml" wf_line wf_run='' wf_sum=''
typeset -a why8=()
typeset -i wf_job_in=0 wf_job_seen=0 wf_job_env=0 wf_runner_pre=0 wf_before_steps=0
typeset re_job_key='^  [A-Za-z0-9_-]+:'
typeset junit_env='VDE_TEST_JUNIT_FILE: ${{ runner.temp }}/sovereign-results.xml'

# (1) each of the two steps carries the results-file env at step level
wf_step_block 'Run Sovereign Test Runner'; wf_run="${WF_BLOCK}"
wf_step_block 'Test results summary'; wf_sum="${WF_BLOCK}"
[[ -n "${wf_run}" ]] || why8+=( "no-Run-Sovereign-Test-Runner-step" )
[[ "${wf_run}" == *"${junit_env}"* ]] || why8+=( "runner-step-no-step-env" )
[[ -n "${wf_sum}" ]] || why8+=( "no-Test-results-summary-step" )
[[ "${wf_sum}" == *"${junit_env}"* ]] || why8+=( "summary-step-no-step-env" )

# (2) and (3) the sovereign-tests job: no job-level env, no runner context before its steps
for wf_line in "${(@f)$(<"${WF}")}"; do
    if [[ "${wf_line}" == '  sovereign-tests:' ]]; then wf_job_in=1; wf_job_seen=1; wf_before_steps=1; continue; fi
    if (( wf_job_in )) && [[ "${wf_line}" == '  # ===='* || "${wf_line}" =~ ${re_job_key} ]]; then wf_job_in=0; fi
    (( wf_job_in )) || continue
    if [[ "${wf_line}" == '    steps:' ]]; then wf_before_steps=0; fi
    if (( wf_before_steps )); then
        if [[ "${wf_line}" == *'${{ runner.'* ]]; then wf_runner_pre=1; fi
    fi
    if [[ "${wf_line}" == '    env:'* ]]; then wf_job_env=1; fi
done
(( wf_job_seen )) || why8+=( "no-sovereign-tests-job" )
(( wf_job_env == 0 )) || why8+=( "job-level-env" )
(( wf_runner_pre == 0 )) || why8+=( "runner-context-before-steps" )

# (4) the existing summary-step checks
[[ "${wf_sum}" == *'if: always()'* ]] || why8+=( "step-not-always" )
[[ "${wf_sum}" == *'bin/vde-test-summary.zsh --junit'* ]] || why8+=( "step-no-junit-call" )
[[ "${wf_sum}" == *'GITHUB_STEP_SUMMARY'* ]] || why8+=( "step-no-step-summary" )
if (( ${#why8} == 0 )); then
    test_pass "S8 workflow wiring: step-level results-file env in both steps, no job-level env, always() summary step with --junit and GITHUB_STEP_SUMMARY"
else
    test_fail "S8 workflow wiring" "${why8[*]}"
fi

test_start "S9 Markdown characters in a message (asterisk, underscore, brackets, backtick) are escaped"
new_fixture s9 || exit 1
typeset S9="${SCRATCH}/s9"
count_suite "${S9}/tests/unit/q-bad.test.zsh" 5 5 || exit 1
print -r -- 'q-bad.test.zsh dderyl #5 2099-01-01 a*b*_c_[d]`e' > "${S9}/tests/flaky-quarantine.txt" || exit 1
run_par "${S9}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S9}/out/r.xml"
run_summary --junit "${S9}/out/r.xml"
if (( SUM_RC == 0 )) && [[ "${SUM}" == *'a\*b\*\_c\_\[d\]\`e'* ]]; then
    test_pass "S9 Markdown escaping: * _ [ ] and the backtick carry a backslash"
else
    test_fail "S9 Markdown escaping" "summary-rc=${SUM_RC} output=${SUM//$'\n'/ ; }"
fi

test_start "S10 a suite file name with an ampersand and a quote goes through the runner and the summary intact"
new_fixture s10 || exit 1
typeset S10="${SCRATCH}/s10"
typeset S10NAME="a&b'c.test.zsh"
count_suite "${S10}/tests/unit/${S10NAME}" 0 0 || exit 1
run_par "${S10}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S10}/out/r.xml"
run_summary --junit "${S10}/out/r.xml"
if (( SUM_RC == 0 )) && [[ "${SUM}" == *"| a&amp;b'c.test.zsh |"* ]]; then
    test_pass "S10 odd file name: shown as a&amp;b'c.test.zsh in the table"
else
    test_fail "S10 odd file name" "summary-rc=${SUM_RC} output=${SUM//$'\n'/ ; }"
fi

test_start "S11 results-file checks: another runner's root exits 2 as not a results file; a cut-off results file exits 2 as truncated"
typeset -a why11=()
print -l -- '<testsuites name="other" tests="0">' '</testsuites>' > "${SCRATCH}/other.xml" || exit 1
run_summary --junit "${SCRATCH}/other.xml"
(( SUM_RC == 2 )) || why11+=( "other-rc=${SUM_RC}" )
[[ "${SUM}" == *'not a results file'* ]] || why11+=( "other-message" )
typeset -a s2lines=( "${(@f)$(<"${S2}/out/r.xml")}" )
[[ "${s2lines[-1]}" == '</testsuites>' ]] || why11+=( "s2-results-file-has-no-end-tag" )
print -r -- "${(F)s2lines[1,-2]}" > "${SCRATCH}/cut.xml" || exit 1
run_summary --junit "${SCRATCH}/cut.xml"
(( SUM_RC == 2 )) || why11+=( "cut-rc=${SUM_RC}" )
[[ "${SUM}" == *'truncated'* ]] || why11+=( "cut-message" )
if (( ${#why11} == 0 )); then
    test_pass "S11 results-file checks: other root exits 2 as not a results file, cut file exits 2 as truncated"
else
    test_fail "S11 results-file checks" "${why11[*]}"
fi

test_start "S12 a quarantine reason with tildes is escaped: each tilde in a~~b~~c carries a backslash"
new_fixture s12 || exit 1
typeset S12="${SCRATCH}/s12"
count_suite "${S12}/tests/unit/q-bad.test.zsh" 5 5 || exit 1
print -r -- 'q-bad.test.zsh dderyl #5 2099-01-01 a~~b~~c' > "${S12}/tests/flaky-quarantine.txt" || exit 1
run_par "${S12}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S12}/out/r.xml"
run_summary --junit "${S12}/out/r.xml"
if (( SUM_RC == 0 )) && [[ "${SUM}" == *'a\~\~b\~\~c'* ]]; then
    test_pass "S12 tilde escaping: a~~b~~c carries a backslash before each tilde"
else
    test_fail "S12 tilde escaping" "summary-rc=${SUM_RC} output=${SUM//$'\n'/ ; }"
fi

test_start "S13 the integration stub suite is never listed under over-budget, even with --budget 0"
new_fixture s13 || exit 1
typeset S13="${SCRATCH}/s13"
count_suite "${S13}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
print -l -- '#!/usr/bin/env zsh' 'zmodload zsh/zselect' 'zselect -t 20' 'exit 0' > "${S13}/tests/integration/vm-lifecycle-integration.test.zsh" || exit 1
chmod +x "${S13}/tests/integration/vm-lifecycle-integration.test.zsh" || exit 1
run_par "${S13}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${S13}/out/r.xml"
run_summary --junit "${S13}/out/r.xml" --budget 0
budget_text "${SUM}"
if (( SUM_RC == 0 )) && [[ "${BUDGET_TEXT}" == *'Per-suite budget of 0 s'* && "${BUDGET_TEXT}" != *'vm-lifecycle-integration.test.zsh'* ]]; then
    test_pass "S13 integration stub: absent from the Time budget section at --budget 0"
else
    test_fail "S13 integration stub budget" "rc=${RC} summary-rc=${SUM_RC} budget=${BUDGET_TEXT//$'\n'/ ; }"
fi

test_start "S14 a results file with no test cases is not a pass: it exits 2 and says so (Testing Policy: a check that reports a measurement must fail when its output is empty, issue #874)"
typeset -a why14=()
print -l -- '<testsuites name="vde-sovereign" tests="0" failures="0" errors="0" skipped="0">' '</testsuites>' > "${SCRATCH}/empty.xml" || exit 1
run_summary --junit "${SCRATCH}/empty.xml"
(( SUM_RC == 2 )) || why14+=( "empty-rc=${SUM_RC}" )
[[ "${SUM}" == *'no test cases'* ]] || why14+=( "empty-message" )
[[ "${SUM}" != *'run: PASS'* ]] || why14+=( "empty-printed-PASS" )
print -l -- '<testsuites name="vde-sovereign" tests="0" failures="0" errors="0" skipped="0">' '  <testsuite name="vde-sovereign.unit" tests="0" failures="0" errors="0" skipped="0">' '  </testsuite>' '</testsuites>' > "${SCRATCH}/empty-suite.xml" || exit 1
run_summary --junit "${SCRATCH}/empty-suite.xml"
(( SUM_RC == 2 )) || why14+=( "empty-suite-rc=${SUM_RC}" )
if (( ${#why14} == 0 )); then
    test_pass "S14 no test cases: exit 2 with a message, never PASS"
else
    test_fail "S14 no test cases" "${why14[*]} output=${SUM//$'\n'/ ; }"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
