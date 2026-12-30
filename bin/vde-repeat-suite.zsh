#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-repeat-suite.zsh - run one unit suite again and again and say why each failed run failed (#967)
#
#   bin/vde-repeat-suite.zsh [--runs N] SUITE
#
# Some failures show once in twenty CI runs, and a log that says only "exit 1" cannot explain them. This tool runs SUITE
# N times (10 unless --runs says otherwise), every time in a fresh scratch HOME and TMPDIR so that one run cannot
# influence the next, and prints one line per run:
#     run 3 of 10: passed in 5s
#     run 4 of 10: FAILED (exit 1) in 45s; first failure: [FAIL] Exactly one of two simultaneous adds succeeds
# The first failure is the first [FAIL] line of the run's output. A suite that stops without printing one (it crashed,
# or the deadline killed it) shows the last two lines of its output instead.
#
# Each run has a deadline of 300 seconds; VDE_REPEAT_TIMEOUT sets another number of seconds. A run that passes the
# deadline is stopped and reported as exit 124.
#
# Exit 0: every run passed. Exit 1: at least one run failed. Exit 2: a usage error. Scratch files are removed on every exit.
#===============================================================================
setopt NO_UNSET PIPE_FAIL
zmodload zsh/datetime

typeset -g REPO_ROOT="${0:A:h:h}"
typeset -g SCRATCH_DIR=""
typeset -g SUITE_PATH=""
typeset -gi RUN_COUNT=10
typeset -gi DEADLINE_SECONDS=300

print_usage() {
    print -r -- "usage: bin/vde-repeat-suite.zsh [--runs N] SUITE" >&2
}

stop_with_usage_error() {
    print -r -- "vde-repeat-suite: $1" >&2
    print_usage
    exit 2
}

is_a_positive_whole_number() {
    [[ "$1" =~ '^[1-9][0-9]*$' ]]
}

read_the_arguments() {
    while (( $# > 0 )); do
        case "$1" in
            --runs)
                (( $# >= 2 )) || stop_with_usage_error "--runs needs a number"
                is_a_positive_whole_number "$2" || stop_with_usage_error "--runs needs a positive whole number, not '$2'"
                RUN_COUNT=$2
                shift 2
                ;;
            -h | --help)
                print_usage
                exit 0
                ;;
            -*)
                stop_with_usage_error "unknown option '$1'"
                ;;
            *)
                [[ -z "${SUITE_PATH}" ]] || stop_with_usage_error "only one suite can be named"
                SUITE_PATH="$1"
                shift
                ;;
        esac
    done

    [[ -n "${SUITE_PATH}" ]] || stop_with_usage_error "no suite was named"
    [[ -r "${SUITE_PATH}" ]] || stop_with_usage_error "the suite '${SUITE_PATH}' cannot be read"
    SUITE_PATH="${SUITE_PATH:A}"

    local requested_deadline="${VDE_REPEAT_TIMEOUT:-300}"
    is_a_positive_whole_number "${requested_deadline}" || stop_with_usage_error "VDE_REPEAT_TIMEOUT needs a positive whole number, not '${requested_deadline}'"
    DEADLINE_SECONDS=${requested_deadline}
}

# The output of a run with its colour codes removed and each line trimmed.
plain_text_of() {
    sed -e $'s/\e\\[[0-9;:]*m//g' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$1"
}

# What went wrong in a failed run: its first [FAIL] line, or when it printed none, the last two lines it printed.
first_failure_in() {
    local output_file="$1" first_fail_line last_two_lines
    first_fail_line="$(plain_text_of "${output_file}" | grep -a -m1 -F '[FAIL]')"
    if [[ -n "${first_fail_line}" ]]; then
        print -r -- "${first_fail_line[1,160]}"
        return 0
    fi
    last_two_lines="$(plain_text_of "${output_file}" | grep -a -v '^$' | tail -n 2)"
    last_two_lines="${last_two_lines//$'\n'/ / }"
    print -r -- "${last_two_lines[1,200]:-(no output)}"
}

# Runs the suite once in its own scratch HOME and TMPDIR, under the deadline; the output goes to a file and the exit status is returned.
run_the_suite_once() {
    local output_file="$1" run_directory
    run_directory="$(mktemp -d "${SCRATCH_DIR}/run-XXXXXX")" || return 125
    mkdir -p "${run_directory}/home" "${run_directory}/tmp"
    (
        cd "${REPO_ROOT}" &&
        env HOME="${run_directory}/home" TMPDIR="${run_directory}/tmp" VDE_ROOT_DIR="${VDE_ROOT_DIR:-${REPO_ROOT}}" \
            timeout -k 10 "${DEADLINE_SECONDS}" zsh "${SUITE_PATH}" > "${output_file}" 2>&1
    )
    local suite_exit_status=$?
    rm -rf -- "${run_directory}"
    return ${suite_exit_status}
}

main() {
    read_the_arguments "$@"

    SCRATCH_DIR="$(mktemp -d "${TMPDIR:-/tmp}/vde-repeat-XXXXXX")" || exit 125
    trap 'rm -rf -- "${SCRATCH_DIR}"' EXIT

    local output_file="${SCRATCH_DIR}/output.txt"
    local -i run_number failed_runs=0 started_at seconds_taken exit_status
    for (( run_number = 1; run_number <= RUN_COUNT; run_number++ )); do
        started_at=${EPOCHSECONDS}
        run_the_suite_once "${output_file}"
        exit_status=$?
        seconds_taken=$(( EPOCHSECONDS - started_at ))
        if (( exit_status == 0 )); then
            print -r -- "run ${run_number} of ${RUN_COUNT}: passed in ${seconds_taken}s"
        else
            failed_runs+=1
            print -r -- "run ${run_number} of ${RUN_COUNT}: FAILED (exit ${exit_status}) in ${seconds_taken}s; first failure: $(first_failure_in "${output_file}")"
        fi
    done

    print -r -- "${SUITE_PATH:t}: ${RUN_COUNT} runs, ${failed_runs} failed"
    (( failed_runs == 0 ))
}

main "$@"
