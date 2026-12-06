#!/usr/bin/env zsh
# @armor (Engine Core)
# VDE Coverage Script
# Runs test suite with code coverage using kcov
typeset _ZSH_PURE=${(%):-%x}

# Note: Don't use set -e here as we need to handle kcov exit codes explicitly

# Colors for output

# ZSH-native logic demonstration (UAP Mandate 1)
typeset _zsh_compliance_flag=${(z):-"zsh native parameter expansion"}

readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

# Configuration
# The root MUST be absolute. CI exports VDE_ROOT_DIR at job level and every child test
# inherits it; the old relative "." (from ${0:h:h}) clobbered it for every child test.
VDE_ROOT_DIR="${0:A:h:h}"

# The tests run against their own scratch Projects base, never the caller's.
source "${VDE_ROOT_DIR}/lib/vde-test-env" || { print -u2 -r -- "ERROR: cannot load lib/vde-test-env"; exit 1; }
vde_test_env_enter || { print -u2 -r -- "ERROR: cannot create a scratch Projects base"; exit 1; }

COVERAGE_DIR="${VDE_ROOT_DIR}/coverage"
COVERAGE_MERGED="${COVERAGE_DIR}/merged"

# Source directories to measure coverage
SOURCE_DIRS=(
    "${VDE_ROOT_DIR}/lib"
    "${VDE_ROOT_DIR}/scripts"
)

# Names of tests that failed; main turns a non-empty list into a non-zero exit status
typeset -a FAILED_TESTS=()

# Excluded tests: path relative to tests/ (e.g. integration/x.test.zsh) -> reason
typeset -A COVERAGE_EXCLUDED=()

# Read tests/ci-coverage-exclusions.txt. Every error exits before anything is cleaned or run.
load_exclusions() {
    local exclusions_file="${VDE_ROOT_DIR}/tests/ci-coverage-exclusions.txt"
    local line name reason

    COVERAGE_EXCLUDED=()
    [[ -f "${exclusions_file}" ]] || return 0

    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" =~ '^[[:space:]]*(#|$)' ]] && continue
        read -r name reason <<< "${line}"

        if [[ "${name}" != (unit|integration)/*.test.zsh || "${name#*/}" == */* ]]; then
            print -r -- "ERROR: ${name}: an exclusion must name tests/unit/<file>.test.zsh or tests/integration/<file>.test.zsh (no further slashes)" >&2
            exit 1
        fi
        if [[ -z "${reason//[[:space:]]/}" || "${reason}" == \#* ]]; then
            print -r -- "ERROR: ${name}: an exclusion with no reason in tests/ci-coverage-exclusions.txt (a reason is mandatory and must not begin with #)" >&2
            exit 1
        fi
        if [[ ! -f "${VDE_ROOT_DIR}/tests/${name}" ]]; then
            print -r -- "ERROR: ${name}: stale exclusion, no such test file under tests/" >&2
            exit 1
        fi
        if (( ${+COVERAGE_EXCLUDED[${name}]} )); then
            print -r -- "ERROR: ${name}: listed twice in tests/ci-coverage-exclusions.txt" >&2
            exit 1
        fi
        COVERAGE_EXCLUDED[${name}]="${reason}"
    done < "${exclusions_file}"
}

# --- Unit suites in a pool (Signet #872) ------------------------------------------------------
# The unit suites run VDE_TEST_JOBS at a time under kcov, the way tests/run-sovereign-tests.zsh runs them: the cap is
# TEST_PARALLEL_JOBS in tests/test-policy.conf (the measured maximum), a suite named in tests/serial-unit-suites.txt runs
# alone after the pool, and every pooled suite has its own HOME and TMPDIR. The integration suites stay one after another.
typeset -i TEST_JOBS=1
typeset -A UNIT_SERIAL=()
typeset POOL_DIR=""
typeset -A COV_PIDS=()
typeset -i COV_RUNNING=0

# Sets TEST_JOBS from VDE_TEST_JOBS, or from the online CPU count when it is unset, never above the cap. A value that is
# not a whole number of at least 1 exits 2 before anything runs; a value above the cap is clamped to it, and the run says so.
resolve_jobs() {
    local policy="${VDE_ROOT_DIR}/tests/test-policy.conf" line raw digits ncpu max=""
    if [[ ! -r "${policy}" ]]; then
        print -u2 -r -- "ERROR: cannot read tests/test-policy.conf (the cap of VDE_TEST_JOBS is TEST_PARALLEL_JOBS there)"
        exit 1
    fi
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" == TEST_PARALLEL_JOBS=<1-> ]] && max="${line#TEST_PARALLEL_JOBS=}"
    done < "${policy}"
    if [[ -z "${max}" ]]; then
        print -u2 -r -- "ERROR: tests/test-policy.conf has no TEST_PARALLEL_JOBS=<whole number>"
        exit 1
    fi
    if (( ${+VDE_TEST_JOBS} )); then
        raw="${VDE_TEST_JOBS}"
        if [[ "${raw}" != <1-> ]]; then
            print -u2 -r -- "ERROR: VDE_TEST_JOBS must be a whole number from 1 to ${max}"
            exit 2
        fi
        # Leading zeros are dropped before the length is judged: a value of more than two digits is above the cap without
        # being converted (a number beyond the native integer range would wrap around to below 1).
        digits="${raw}"
        while [[ "${digits}" == 0?* ]]; do digits="${digits#0}"; done
        if (( ${#digits} > 2 )); then
            TEST_JOBS=$(( max + 1 ))
        else
            TEST_JOBS=$(( 10#${digits} ))
        fi
        if (( TEST_JOBS > max )); then
            print -r -- "VDE_TEST_JOBS=${raw} exceeds the tested maximum ${max}; using ${max}"
            TEST_JOBS=${max}
        fi
        return 0
    fi
    ncpu="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
    [[ "${ncpu}" == <1-> ]] || ncpu=1
    TEST_JOBS=$(( ncpu < max ? ncpu : max ))
}

# Reads tests/serial-unit-suites.txt ("<suite>.test.zsh <reason>", a file name only) into UNIT_SERIAL. A missing file is an
# empty list; the first error is printed to stderr and exits 1 before anything runs, with the runner's rules.
load_serial_list() {
    local file="${VDE_ROOT_DIR}/tests/serial-unit-suites.txt" line name reason
    local -a w
    UNIT_SERIAL=()
    [[ -f "${file}" ]] || return 0
    # An unreadable list is an error, never an empty list: the suites on it must run alone
    if [[ ! -r "${file}" ]]; then
        print -u2 -r -- "ERROR: cannot read the serial list tests/serial-unit-suites.txt"
        exit 1
    fi
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=line} )
        name="${w[1]}"
        reason="${(j: :)w[2,-1]}"
        if [[ "${name}" != *.test.zsh || "${name}" == */* ]]; then
            print -u2 -r -- "ERROR: ${name}: a serial entry names a *.test.zsh suite by its file name only (tests/serial-unit-suites.txt)"
            exit 1
        fi
        if [[ -z "${reason}" || "${reason}" == \#* ]]; then
            print -u2 -r -- "ERROR: ${name}: a serial entry with no reason in tests/serial-unit-suites.txt"
            exit 1
        fi
        if [[ ! -f "${VDE_ROOT_DIR}/tests/unit/${name}" ]]; then
            print -u2 -r -- "ERROR: ${name}: stale serial entry, no such suite in tests/unit/"
            exit 1
        fi
        if (( ${+UNIT_SERIAL[${name}]} )); then
            print -u2 -r -- "ERROR: ${name}: listed twice in tests/serial-unit-suites.txt"
            exit 1
        fi
        UNIT_SERIAL[${name}]="${reason}"
    done < "${file}"
}

# Starts one suite in the background with its own HOME and TMPDIR; its output goes to a log and its exit status to a file in
# POOL_DIR. The exit hooks are cleared in the worker: the first worker to finish must not remove the shared scratch base.
launch_pool_suite() {
    local test_file="${1}" name="${1:t}" job_home job_tmp
    job_home="$(vde_suite_scratch_make)" && job_tmp="$(vde_suite_scratch_make)" || {
        print -P "${RED}✗ Cannot make a scratch HOME and TMPDIR for: ${name//\%/%%}${NC}"
        FAILED_TESTS+=("${name}")
        return 1
    }
    (
        trap - EXIT INT TERM
        unfunction TRAPINT TRAPTERM 2>/dev/null
        zshexit_functions=()
        _VDE_TENV_ACTIVE=0
        export HOME="${job_home}" TMPDIR="${job_tmp}"
        run_test_with_coverage "${test_file}"
        print -r -- "$?" > "${POOL_DIR}/status.${name}.part" && mv -f -- "${POOL_DIR}/status.${name}.part" "${POOL_DIR}/status.${name}"
    ) > "${POOL_DIR}/log.${name}" 2>&1 < /dev/null &!
    COV_PIDS[${name}]=$!
    COV_RUNNING+=1
}

# Collects every pool suite that has finished: prints its output as one block, and records a failure. Status 0 when at
# least one was collected, 1 when none had finished yet.
collect_finished_suites() {
    local name pid rc collected=1
    for name pid in "${(@kv)COV_PIDS}"; do
        if [[ ! -f "${POOL_DIR}/status.${name}" ]] && kill -0 "${pid}" 2>/dev/null; then
            continue
        fi
        # A worker that died without writing its status counts as failed
        rc=1
        [[ -f "${POOL_DIR}/status.${name}" ]] && rc="$(<"${POOL_DIR}/status.${name}")"
        [[ "${rc}" == <-> ]] || rc=1
        cat -- "${POOL_DIR}/log.${name}"
        (( rc != 0 )) && FAILED_TESTS+=("${name}")
        unset "COV_PIDS[${name}]"
        COV_RUNNING=$(( COV_RUNNING - 1 ))
        collected=0
    done
    return ${collected}
}

# Appends PID and every process below it to TREE_PIDS (a local of the caller: zsh scoping is dynamic), children first.
collect_process_tree() {
    local child
    for child in $(pgrep -P "${1}" 2>/dev/null); do
        collect_process_tree "${child}"
    done
    TREE_PIDS+=("${1}")
}

# Stops the workers that are still running AND everything they started (the kcov and the suite below each worker): a worker
# is a subshell, so a TERM to it alone leaves its children running and writing coverage data after the run has exited. TERM
# first, KILL for a survivor. Run before the scratch base is removed, on every exit path (see run_unit_pool_with_coverage).
kill_pool_workers() {
    local name pid p
    local -a TREE_PIDS=()
    for name pid in "${(@kv)COV_PIDS}"; do
        collect_process_tree "${pid}"
    done
    COV_PIDS=()
    # No `return` anywhere in this function: it runs as an exit hook, ahead of vde_test_env_leave, and a `return` run after
    # `exit` from inside a function unwinds the whole hook chain, so the scratch base would never be removed (lib/vde-test-env).
    if (( ${#TREE_PIDS} )); then
        kill -TERM "${TREE_PIDS[@]}" 2>/dev/null
        zselect -t 30
        for p in "${TREE_PIDS[@]}"; do
            kill -0 "${p}" 2>/dev/null && kill -KILL "${p}" 2>/dev/null
        done
    fi
    :
}

# The one exit hook of a pool run: workers first, then the scratch base (see run_unit_pool_with_coverage).
coverage_exit_hook() {
    kill_pool_workers
    vde_test_env_leave
}

# Runs the unit suites of DIR: the excluded ones are only announced, the serial-listed ones run alone after the pool.
run_unit_pool_with_coverage() {
    local dir="${1}" test_file rel
    local -a pool_files=() serial_files=()
    local -i test_count=0
    setopt local_options null_glob
    zmodload zsh/zselect
    for test_file in "${dir}"/*.zsh(N); do
        [[ -f "${test_file}" ]] || continue
        test_count+=1
        rel="${test_file#"${VDE_ROOT_DIR}/tests/"}"
        if (( ${+COVERAGE_EXCLUDED[${rel}]} )); then
            run_test_with_coverage "${test_file}" || true
        elif (( ${+UNIT_SERIAL[${test_file:t}]} )); then
            serial_files+=("${test_file}")
        else
            pool_files+=("${test_file}")
        fi
    done

    POOL_DIR="$(vde_suite_scratch_make)" || {
        print -P "${RED}✗ Cannot make a scratch directory for the pool${NC}"
        FAILED_TESTS+=("pool")
        return 1
    }
    # The workers are stopped BEFORE the scratch base is removed, on every exit path. ONE exit hook does both: measured on zsh
    # 5.9, when exit is called inside a function (main does), only the FIRST zshexit function runs, so a second hook never
    # would. The signal handlers of lib/vde-test-env (which remove the scratch base first) are replaced by ones that stop the
    # workers first.
    zshexit_functions=(coverage_exit_hook)
    TRAPTERM() { emulate -L zsh; kill_pool_workers; vde_test_env_leave; exit 143; }
    TRAPINT() { emulate -L zsh; kill_pool_workers; vde_test_env_leave; exit 130; }
    print -P "${BLUE}Running ${#pool_files} unit suites under kcov, ${TEST_JOBS} at a time; ${#serial_files} serial suites follow.${NC}"
    for test_file in "${pool_files[@]}"; do
        while (( COV_RUNNING >= TEST_JOBS )); do
            collect_finished_suites || zselect -t 20
        done
        launch_pool_suite "${test_file}" || true
    done
    while (( COV_RUNNING > 0 )); do
        collect_finished_suites || zselect -t 20
    done
    # A failure is recorded in FAILED_TESTS; keep going so every test still runs
    for test_file in "${serial_files[@]}"; do
        run_test_with_coverage "${test_file}" || true
    done

    print -P "${GREEN}✓ Ran ${test_count} test(s) from ${dir//\%/%%}${NC}"
}

# Clean previous coverage data
clean_coverage() {
    print -P "${BLUE}Cleaning previous coverage data...${NC}"
    rm -rf "${COVERAGE_DIR}"
    mkdir -p "${COVERAGE_DIR}"
}

# Run a single test under kcov
run_test_with_coverage() {
    local test_file="${1}"
    local test_name
    test_name="$(basename "${test_file}" .sh)"
    local coverage_out="${COVERAGE_DIR}/${test_name}"
    local rel="${test_file#"${VDE_ROOT_DIR}/tests/"}"
    local pre_out pre_rc

    if (( ${+COVERAGE_EXCLUDED[${rel}]} )); then
        print -P "${YELLOW}Excluded: ${rel//\%/%%} :: ${COVERAGE_EXCLUDED[${rel}]//\%/%%}${NC}"
        return 0
    fi

    if [[ ! -f "${test_file}" ]]; then
        print -P "${RED}✗ Test file not found: ${rel//\%/%%}${NC}"
        FAILED_TESTS+=("${test_name}")
        return 1
    fi

    print -P "${BLUE}Running: ${test_name//\%/%%}${NC}"

    # Verify test passes first. Keep its output so a failure's cause shows in the CI log.
    pre_out="$(zsh "${test_file}" </dev/null 2>&1)"
    pre_rc=$?
    if (( pre_rc != 0 )); then
        print -P "${RED}✗ Test failed: ${test_name//\%/%%}${NC}"
        print -r -- "${pre_out}"
        FAILED_TESTS+=("${test_name}")
        return 1
    fi

    # Use set -o noglob to prevent glob expansion of patterns
    # Run with kcov - ignore exit code since test already passed
    set -o localoptions -o noglob
    kcov \
        --exclude-pattern=/usr/*,/opt/* \
        --exclude-region=TEST:END_TEST \
        --path-strip-level=2 \
        "${coverage_out}" \
        zsh "${test_file}" || true

    return 0
}

# Run all tests in a directory
run_directory_with_coverage() {
    local dir="${1}"
    local test_count=0

    # Use setopt for null_glob behavior (zsh-specific)
    setopt local_options null_glob
    for test_file in "${dir}"/*.zsh(N); do
        if [[ -f "${test_file}" ]] ; then
            # A failure is recorded in FAILED_TESTS; keep going so every test still runs
            run_test_with_coverage "${test_file}" || true
            ((test_count++))
        fi
    done

    print -P "${GREEN}✓ Ran ${test_count} test(s) from ${dir//\%/%%}${NC}"
}

# Merge coverage reports
merge_coverage() {
    print -P "${BLUE}Merging coverage reports...${NC}"

    # Collect the per-test coverage directories BEFORE the output directory exists,
    # and never include the output directory itself.
    local -a kcov_dirs=()
    local d
    for d in "${COVERAGE_DIR}"/*(N/); do
        [[ "${d}" == "${COVERAGE_MERGED}" ]] || kcov_dirs+=("${d}")
    done

    if [[ ${#kcov_dirs[@]} -eq 0 ]] ; then
        print -P "${RED}✗ No coverage data found to merge${NC}"
        return 1
    fi

    mkdir -p "${COVERAGE_MERGED}"

    # Work in a dot directory directly under coverage/: never under merged/, and the glob above ignores it
    local merge_tmp="${COVERAGE_DIR}/.merge-tmp"
    rm -rf "${merge_tmp}"
    mkdir -p "${merge_tmp}"

    # Copy the first coverage as base, then merge the rest into it in one kcov call
    cp -r "${kcov_dirs[1]}/." "${merge_tmp}/"

    if (( ${#kcov_dirs[@]} > 1 )); then
        if ! kcov --merge "${merge_tmp}" "${(@)kcov_dirs[2,-1]}"; then
            local -a merge_names=()
            for d in "${(@)kcov_dirs[2,-1]}"; do
                merge_names+=("${d:t}")
            done
            print -P "${RED}✗ kcov --merge failed for: ${(j:, :)merge_names//\%/%%} (the merged report would be incomplete)${NC}"
            rm -rf "${merge_tmp}"
            return 1
        fi
    fi

    # Move the merged result to its final location, dot-files included
    mv "${merge_tmp}"/*(DN) "${COVERAGE_MERGED}/"
    rm -rf "${merge_tmp}"

    print -P "${GREEN}✓ Coverage reports merged${NC}"
}

# Generate coverage summary
generate_summary() {
    print -P "${BLUE}Generating coverage summary...${NC}"

    local index_file="${COVERAGE_MERGED}/index.html"

    if [[ ! -f "${index_file}" ]] ; then
        print -P "${RED}✗ Coverage report not found at ${index_file//\%/%%}${NC}"
        return 1
    fi

    # Extract coverage percentage from index.html
    local coverage
    coverage=$(grep -oP 'covered"[^>]*>\K[0-9.]+' "${index_file}" 2>/dev/null | head -1)

    if [[ -n "${coverage}" ]] ; then
        print -P "\n${GREEN}================================${NC}"
        print -P "${GREEN}Coverage Report Generated${NC}"
        print -P "${GREEN}================================${NC}"
        print -P "Total Coverage: ${GREEN}${coverage}%${NC}"
        print -P "Report: ${BLUE}file://${index_file//\%/%%}${NC}"
        print -P "${GREEN}================================${NC}\n"
    else
        print -P "${YELLOW}⚠ Could not extract coverage percentage${NC}"
        print -P "View full report at: file://${index_file//\%/%%}"
    fi
}

# Main
main() {
    local test_type="${1:-all}"
    local merge_status=0
    local summary_status=0
    local failed

    load_exclusions
    # The unit-pool settings (the job count and the serial list) are checked before anything is cleaned or run, but only for
    # the modes that use the unit pool: an invalid VDE_TEST_JOBS must not stop an integration-only run
    case "${test_type}" in
        unit|all)
            resolve_jobs
            load_serial_list
            ;;
    esac

    case "${test_type}" in
        unit)
            print -P "${YELLOW}Running unit tests with coverage...${NC}"
            clean_coverage
            run_unit_pool_with_coverage "${VDE_ROOT_DIR}/tests/unit"
            ;;
        integration)
            print -P "${YELLOW}Running integration tests with coverage...${NC}"
            clean_coverage
            run_directory_with_coverage "${VDE_ROOT_DIR}/tests/integration"
            ;;
        comprehensive)
            print -P "${YELLOW}Running comprehensive tests with coverage...${NC}"
            clean_coverage
            # Each named file is a test in its own right; a missing one is a counted failure
            run_test_with_coverage "${VDE_ROOT_DIR}/tests/unit/test_vde_parser_comprehensive.sh" || true
            run_test_with_coverage "${VDE_ROOT_DIR}/tests/unit/test_vde_commands_comprehensive.sh" || true
            run_test_with_coverage "${VDE_ROOT_DIR}/tests/integration/test_integration_comprehensive.sh" || true
            ;;
        all)
            print -P "${YELLOW}Running all tests with coverage...${NC}"
            clean_coverage
            run_unit_pool_with_coverage "${VDE_ROOT_DIR}/tests/unit"
            run_directory_with_coverage "${VDE_ROOT_DIR}/tests/integration"
            ;;
        *)
            print -P "${RED}Unknown test type: ${test_type//\%/%%}${NC}"
            print -P "Usage: ${0//\%/%%} [all|unit|integration|comprehensive]"
            exit 1
            ;;
    esac

    merge_coverage || merge_status=$?
    if (( merge_status == 0 )); then
        generate_summary || summary_status=$?
    fi

    if (( ${#FAILED_TESTS[@]} > 0 )); then
        print -P "${RED}✗ ${#FAILED_TESTS[@]} test(s) failed:${NC}"
        for failed in "${FAILED_TESTS[@]}"; do
            print -P "${RED}  ${failed//\%/%%}${NC}"
        done
        exit 1
    fi

    if (( merge_status != 0 || summary_status != 0 )); then
        exit 1
    fi

    exit 0
}

main "${@}"
