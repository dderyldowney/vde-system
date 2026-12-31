#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: the shape of a suite, setup then tests then cleanup (issue #978). A suite names its three parts and hands them
# to suite_run (tests/lib/suite-vocabulary.zsh). The cleanup runs once, on every way the suite can end: the tests finish, a
# sentence fails, the tests call exit, setup fails half way, or a signal arrives. The pattern used before, an EXIT trap set
# inside main, does not run when the suite is killed by TERM: it left its scratch folder behind. These scenarios run small
# real suites that use suite_run and read the log each of them writes.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g SCRATCH="" CHILD="" LOG="" RC=0
typeset -ga STARTED_PIDS=()

# The suite under test. MODE says what its tests do; each part writes one line to the log, so the log is the order of events.
write_the_child_suite() {
    cat > "${CHILD}" <<'STUB'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
zmodload zsh/zselect
source "${VOCAB}"
[[ -n "${ENVLIB:-}" ]] && { source "${ENVLIB}" && vde_test_env_enter || exit 99; }
log() { print -r -- "$1" >> "${LOG}"; }
setup() {
    log setup
    [[ "${MODE}" == setup-holds ]] && zselect -t 3000
    [[ "${MODE}" == setup-fails ]] && return 1
    return 0
}
tests() {
    log tests
    case "${MODE}" in
        passes)        it "a sentence that holds" true ;;
        passes-then-the-cleanup-fails) it "a sentence that holds" true ;;
        a-sentence-fails) it "a sentence that does not hold" false ;;
        exits-with-3)  exit 3 ;;
        exits-with-0*) exit 0 ;;
        builtin-exits) builtin exit 4 ;;
        holds|slow-cleanup) zselect -t 3000 ;;
    esac
    spec_summary
}
cleanup() {
    log cleanup
    [[ -n "${ENVLIB:-}" ]] && log "the scratch base is $([[ -d "${VDE_PROJECTS_DIR:-/nonexistent}" ]] && print there || print gone)"
    [[ -n "${ENVLIB:-}" ]] && log "base ${VDE_PROJECTS_DIR}"
    [[ "${MODE}" == slow-cleanup ]] && { zselect -t 100; log cleanup-finished; }
    [[ "${MODE}" == passes-then-the-cleanup-fails || "${MODE}" == exits-with-0-then-the-cleanup-fails ]] && return 1
    return 0
}
suite_run setup tests cleanup
exit $?
STUB
}

# Runs the suite to its end; the result is its exit status in RC and its lines in LOG.
run_the_suite() {      # run_the_suite <mode> [with-the-test-environment]
    : > "${LOG}"
    MODE="$1" VOCAB="${ROOT}/tests/lib/suite-vocabulary.zsh" LOG="${LOG}" ENVLIB="${2:+${ROOT}/lib/vde-test-env}" zsh "${CHILD}" > "${SCRATCH}/child.out" 2>&1
    RC=$?
}

# Runs the suite, waits until it has written the line, sends the signal and waits for the suite to end.
run_the_suite_and_signal_it() {      # run_the_suite_and_signal_it <mode> <signal name> <line to wait for> [twice]
    local pid
    local -i tries=0
    : > "${LOG}"
    MODE="$1" VOCAB="${ROOT}/tests/lib/suite-vocabulary.zsh" LOG="${LOG}" zsh "${CHILD}" > "${SCRATCH}/child.out" 2>&1 &
    pid=$!
    STARTED_PIDS+=( "${pid}" )
    while ! grep -qx "$3" "${LOG}" && (( tries++ < 300 )); do zselect -t 3; done
    kill -"$2" "${pid}"
    if [[ "${4:-}" == twice ]]; then
        tries=0
        while ! grep -qx cleanup "${LOG}" && (( tries++ < 300 )); do zselect -t 3; done
        kill -"$2" "${pid}"
    fi
    wait "${pid}"
    RC=$?
}

the_exit_status_is() { [[ "${RC}" == "$1" ]] }
the_exit_status_is_not_zero() { (( RC != 0 )) }
the_log_is() { [[ "$(<"${LOG}")" == "$1" ]] }
the_log_has_the_line_once() { [[ "$(grep -cx "$1" "${LOG}")" == 1 ]] }
the_scratch_base_was_removed_afterwards() {
    local base
    base="$(sed -n 's/^base //p' "${LOG}")"
    [[ -n "${base}" && "${base:t}" == vde-test-projects.* && ! -e "${base}" ]]
}
the_log_lacks_the_line() { ! grep -qx "$1" "${LOG}" }
the_log_ends_with_the_line() { [[ "$(tail -n 1 "${LOG}")" == "$1" ]] }

stop_what_the_suite_started() {
    local pid args
    for pid in "${STARTED_PIDS[@]}"; do
        args="$(ps -o args= -p "${pid}" 2>&1)"
        [[ "${args}" == *"${CHILD}"* ]] && kill "${pid}"
    done
    return 0
}

clean_up() {
    stop_what_the_suite_started
    rm -rf -- "${SCRATCH}"
}

main() {
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/setup-tests-cleanup.XXXXXX")" || exit 1
    CHILD="${SCRATCH}/child.test.zsh"
    LOG="${SCRATCH}/child.log"
    trap clean_up EXIT
    write_the_child_suite
    zmodload zsh/zselect

    feature "A suite is written as setup, tests and cleanup, and the cleanup always runs"

    scenario "When the tests pass"
    run_the_suite passes
    it "the suite ends with status 0" the_exit_status_is 0
    it "the three parts run in order: setup, tests, cleanup" the_log_is $'setup\ntests\ncleanup'

    scenario "When a sentence in the tests fails"
    run_the_suite a-sentence-fails
    it "the suite ends with a status that is not 0" the_exit_status_is_not_zero
    it "the cleanup ran once" the_log_has_the_line_once cleanup

    scenario "When the tests call exit"
    run_the_suite exits-with-3
    it "the suite keeps the status of that exit (3)" the_exit_status_is 3
    it "the cleanup ran once" the_log_has_the_line_once cleanup

    scenario "When the setup fails half way"
    run_the_suite setup-fails
    it "the suite ends with a status that is not 0" the_exit_status_is_not_zero
    it "the tests did not run" the_log_lacks_the_line tests
    it "the cleanup ran once, for whatever the setup had made" the_log_has_the_line_once cleanup

    scenario "When the tests pass but the cleanup fails"
    run_the_suite passes-then-the-cleanup-fails
    it "the suite fails: a cleanup that fails is a leftover" the_exit_status_is_not_zero

    scenario "When the suite is stopped by TERM while its tests run"
    run_the_suite_and_signal_it holds TERM tests
    it "the suite ends with the status for TERM (143)" the_exit_status_is 143
    it "the cleanup ran once" the_log_has_the_line_once cleanup
    it "the cleanup was the last thing that ran" the_log_ends_with_the_line cleanup

    scenario "When the suite is stopped by INT while its tests run"
    run_the_suite_and_signal_it holds INT tests
    it "the suite ends with the status for INT (130)" the_exit_status_is 130
    it "the cleanup ran once" the_log_has_the_line_once cleanup

    scenario "When the suite is stopped by HUP while its tests run"
    run_the_suite_and_signal_it holds HUP tests
    it "the suite ends with the status for HUP (129)" the_exit_status_is 129
    it "the cleanup ran once" the_log_has_the_line_once cleanup

    scenario "When the suite is stopped by TERM while its setup runs"
    run_the_suite_and_signal_it setup-holds TERM setup
    it "the suite ends with the status for TERM (143)" the_exit_status_is 143
    it "the tests did not run" the_log_lacks_the_line tests
    it "the cleanup ran once, for whatever the setup had made" the_log_has_the_line_once cleanup

    scenario "When the tests call exit in a suite that uses the test environment (lib/vde-test-env)"
    run_the_suite exits-with-3 with-the-test-environment
    it "the suite keeps the status of that exit (3)" the_exit_status_is 3
    it "the cleanup still finds the scratch base it was given" the_log_has_the_line_once "the scratch base is there"
    it "the scratch base is removed once the suite has ended" the_scratch_base_was_removed_afterwards

    scenario "When the tests end the shell with builtin exit (which the suite's own exit does not see), with the test environment"
    run_the_suite builtin-exits with-the-test-environment
    it "the suite keeps the status of that exit (4)" the_exit_status_is 4
    it "the cleanup still ran once, before the test environment was removed" the_log_has_the_line_once "the scratch base is there"
    it "the scratch base is removed once the suite has ended" the_scratch_base_was_removed_afterwards

    scenario "When the tests call exit 0 but the cleanup fails"
    run_the_suite exits-with-0-then-the-cleanup-fails
    it "the suite fails: a cleanup that fails is a leftover, however the suite ended" the_exit_status_is_not_zero

    scenario "When a second TERM arrives while the cleanup is still running"
    run_the_suite_and_signal_it slow-cleanup TERM tests twice
    it "the suite ends with the status for TERM (143)" the_exit_status_is 143
    it "the cleanup was allowed to finish" the_log_has_the_line_once cleanup-finished

    spec_summary
}
main "$@"
exit $?
