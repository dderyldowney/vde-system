#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1
zmodload zsh/zselect

# Unit tests: bin/vde-wider-checks.zsh (issue #996). The tool runs the seven checks that are run before a push, always all of
# them, and shows why a step failed where it failed. These scenarios run the real tool on a fixture tree whose seven step
# scripts are stand-ins: each prints what a file beside it says and exits with the status that file gives.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g TOOL="${ROOT}/bin/vde-wider-checks.zsh"
typeset -g FIX="" SCRATCH="" OUT=""
typeset -gi RC=0
typeset -ga STEP_SCRIPTS=( vde-enforce-uap.zsh vde-indent-check.zsh vde-special-names-check.zsh vde-mutate.zsh vde-run-touched-suites.zsh vde-gospel-audit.zsh vde-test-size.zsh )

# A fixture tree: the seven step scripts, and two catalogue files. A stand-in prints the lines in .out-<its name> (if any) and
# exits with the number in .rc-<its name> (0 when there is none), so a scenario sets those two files and runs the tool.
build_the_fixture() {
    local script
    mkdir -p "${FIX}/bin" "${FIX}/tests/mutations"
    print -r -- x > "${FIX}/tests/mutations/a.mut"
    print -r -- x > "${FIX}/tests/mutations/b.mut"
    for script in "${STEP_SCRIPTS[@]}"; do
        print -r -- '#!/usr/bin/env zsh
[[ -f "${0:A:h:h}/.report-env" ]] && print -r -- "ENV GIT_DIR=${GIT_DIR:-unset} REFRESH=${VDE_SHIB_REFRESH_BASE:-unset} ${0:t}"
if [[ -f "${0:A:h:h}/.hold-${0:t}" ]]; then
    [[ -f "${0:A:h:h}/.ignore-term" ]] && trap "" TERM
    zsh -c "zmodload zsh/zselect; zselect -t 3000" "${0:A:h:h}" &
    print -r -- $! > "${0:A:h:h}/.child-pid"
    print -r -- $$ > "${0:A:h:h}/.step-pid"
    zmodload zsh/zselect
    zselect -t 3000
fi
cat "${0:A:h:h}/.out-${0:t}" 2>/dev/null
exit "$(cat "${0:A:h:h}/.rc-${0:t}" 2>/dev/null || print 0)"' > "${FIX}/bin/${script}"
    done
}

make_a_step_fail() {      # make_a_step_fail <script> <exit code> [<output line>...]
    local script="$1" exit_code="$2"
    shift 2
    print -r -- "${exit_code}" > "${FIX}/.rc-${script}"
    (( $# )) && print -rl -- "$@" > "${FIX}/.out-${script}"
    return 0
}

make_every_step_pass() {
    rm -f -- "${FIX}"/.rc-*(N) "${FIX}"/.out-*(N)
    print -rl -- "first line of the size report" "all clear" > "${FIX}/.out-vde-test-size.zsh"
}

run_the_tool() {          # run_the_tool [<tool argument>...]
    OUT="$(TMPDIR="${SCRATCH}" zsh "${TOOL}" --root "${FIX}" "$@" 2>&1)"
    RC=$?
}

run_the_tool_from_the_parent_folder_with_a_relative_root() {
    OUT="$(cd "${FIX:h}" && TMPDIR="${SCRATCH}" zsh "${TOOL}" --root "${FIX:t}" 2>&1)"
    RC=$?
}

run_the_tool_with_errors_fatal() {
    OUT="$(TMPDIR="${SCRATCH}" zsh -e "${TOOL}" --root "${FIX}" "$@" 2>&1)"
    RC=$?
}

run_the_tool_with_a_git_directory_set() {
    OUT="$(GIT_DIR=/nonexistent GIT_INDEX_FILE=/nonexistent GIT_WORK_TREE=/nonexistent TMPDIR="${SCRATCH}" zsh "${TOOL}" --root "${FIX}" "$@" 2>&1)"
    RC=$?
}

the_steps_were_reported_in_this_order() {      # the_steps_were_reported_in_this_order STEP...
    local line step
    local -a seen=() wanted=( "$@" )
    for line in "${(@f)OUT}"; do
        for step in "${wanted[@]}"; do [[ "${line}" == "PASS ${step}"* || "${line}" == "FAIL ${step}"* ]] && seen+=( "${step}" ); done
    done
    [[ "${seen[*]}" == "${wanted[*]}" ]] && return 0
    print -r -- "reported in the order: ${seen[*]}, expected: ${wanted[*]}"
    return 1
}

every_step_was_reported_once() {
    local step line
    local -i count
    for step in sovereign-audit indentation special-names catalogues touched-suites gospel-audit test-size; do
        count=0
        for line in "${(@f)OUT}"; do [[ "${line}" == "PASS ${step}"* ]] && count+=1; done
        (( count == 1 )) || { print -r -- "${step} was reported ${count} times"; return 1; }
    done
}

the_tool_exited_with() {
    (( RC == $1 )) && return 0
    print -r -- "exit ${RC}, expected ${1}: ${OUT[1,300]}"
    return 1
}

the_output_has_the_line() {
    [[ "${OUT}" == *"$1"* ]] && return 0
    print -r -- "the output does not hold: ${1}"
    print -r -- "${OUT[1,400]}"
    return 1
}

the_output_lacks() {
    [[ "${OUT}" != *"$1"* ]] && return 0
    print -r -- "the output holds: ${1}"
    return 1
}

seven_steps_passed() {
    local line
    local -i count=0
    for line in "${(@f)OUT}"; do [[ "${line}" == "PASS "* ]] && count+=1; done
    (( count == 7 )) && return 0
    print -r -- "${count} steps passed, expected 7: ${OUT[1,400]}"
    return 1
}

nothing_is_left_in_the_scratch_folder() {
    local -a left=( "${SCRATCH}"/*(DN) )
    (( ${#left} == 0 )) && return 0
    print -r -- "left behind: ${left:t}"
    return 1
}

# True when the process is running; the probe's own message is kept in a variable, not thrown away.
is_running() {
    local probe
    probe="$(kill -0 "$1" 2>&1)"
}

wait_until_exists() {      # wait_until_exists <file>: up to ten seconds
    local -i tries=0
    while [[ ! -e "$1" ]] && (( tries++ < 100 )); do zselect -t 10; done
    [[ -e "$1" ]]
}

wait_until_it_has_ended() {      # wait_until_it_has_ended <pid>: up to ten seconds
    local -i tries=0
    while is_running "$1" && (( tries++ < 100 )); do zselect -t 10; done
}

# Starts the tool with its first step held (a step and a child of its own that run for thirty seconds), sends the signal
# once both are running and waits for the tool to end. With "group" the tool is started as the leader of its own process
# group and the signal goes to the whole group, as a Ctrl-C at the terminal does: it reaches the tool and everything in the
# tool's group at the same moment.
run_the_tool_and_stop_it_with() {      # run_the_tool_and_stop_it_with <signal name> [group]
    local tool_pid
    stop_what_the_fixture_started
    rm -f -- "${FIX}"/.step-pid(N) "${FIX}"/.child-pid(N) "${FIX}"/.tool-pid(N)
    : > "${FIX}/.hold-vde-enforce-uap.zsh"
    if [[ "${2:-}" == group ]]; then
        TMPDIR="${SCRATCH}" setsid zsh "${TOOL}" --root "${FIX}" > "${FIX}/.tool-out" 2>&1 &
    else
        TMPDIR="${SCRATCH}" zsh "${TOOL}" --root "${FIX}" > "${FIX}/.tool-out" 2>&1 &
    fi
    tool_pid=$!
    print -r -- "${tool_pid}" > "${FIX}/.tool-pid"
    if ! wait_until_exists "${FIX}/.step-pid"; then
        OUT="the step never started"
        RC=-1
        return 0
    fi
    if [[ "${2:-}" == group ]]; then kill -"$1" -- "-${tool_pid}"; else kill -"$1" "${tool_pid}"; fi
    wait_until_it_has_ended "${tool_pid}"
    if is_running "${tool_pid}"; then
        RC=-1
        OUT="the tool was still running ten seconds after the signal"
    else
        wait "${tool_pid}"
        RC=$?
        OUT="$(<"${FIX}/.tool-out")"
    fi
    rm -f -- "${FIX}/.hold-vde-enforce-uap.zsh" "${FIX}/.ignore-term"
}

the_process_is_gone() {      # the_process_is_gone <file holding its pid> <what it is>
    local pid="$(<"${FIX}/$1")"
    local -i tries=0
    [[ -n "${pid}" ]] || { print -r -- "no pid was recorded for $2"; return 1; }
    while is_running "${pid}" && (( tries++ < 100 )); do zselect -t 2; done
    is_running "${pid}" || return 0
    print -r -- "$2 (pid ${pid}) is still running"
    return 1
}

# What a failing run leaves running is stopped here by its recorded pid, and only if its command line names this
# fixture.
stop_what_the_fixture_started() {
    local file pid args
    for file in .tool-pid .step-pid .child-pid; do
        [[ -f "${FIX}/${file}" ]] || continue
        pid="$(<"${FIX}/${file}")"
        is_running "${pid}" || continue
        args="$(ps -o args= -p "${pid}")"
        [[ "${args}" == *"${FIX}"* ]] && kill -KILL "${pid}"
    done
    return 0
}

# Runs clean_up on a fixture folder that holds a folder it cannot empty (no write permission), then puts everything back. The
# cleanup must report that it could not remove what it made.
the_cleanup_fails_when_a_folder_cannot_be_removed() {
    local fixture="${FIX}" scratch="${SCRATCH}" cleanup_status=0 stuck
    FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-stuck-XXXXXX")" || return 1
    SCRATCH=""
    stuck="${FIX}/stuck"
    mkdir "${stuck}" && : > "${stuck}/file" && chmod 500 "${stuck}" || return 1
    clean_up || cleanup_status=$?
    chmod 700 "${stuck}"
    rm -rf -- "${FIX}"
    FIX="${fixture}"
    SCRATCH="${scratch}"
    (( cleanup_status != 0 ))
}

# The suite's three parts (suite_run, tests/lib/suite-vocabulary.zsh): the cleanup runs on every way the suite can end, a
# signal included, so a suite killed in the middle of a scenario leaves neither its folders nor the processes it started.
set_up() {
    FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-fix-XXXXXX")" || return 1
    SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-tmp-XXXXXX")" || return 1
    [[ -f "${TOOL}" ]] || { print -r -- "the tool is missing: ${TOOL}"; return 1; }
    build_the_fixture
}

clean_up() {
    local folder cleanup_status=0
    stop_what_the_fixture_started
    for folder in "${FIX}" "${SCRATCH}"; do
        [[ -z "${folder}" ]] || rm -rf -- "${folder}" || cleanup_status=1
    done
    return "${cleanup_status}"
}

the_scenarios() {
    feature "The wider checks run as one command and show why a step failed"

    scenario "When every step passes"
    make_every_step_pass
    run_the_tool
    it "the tool exits 0" the_tool_exited_with 0
    it "all seven steps are reported as passed" seven_steps_passed
    it "each of the seven steps is reported exactly once" every_step_was_reported_once
    it "the steps are reported in the order they are run" the_steps_were_reported_in_this_order sovereign-audit indentation special-names catalogues touched-suites gospel-audit test-size
    it "the report names the repository that was checked" the_output_has_the_line "checking ${FIX}"
    it "a passing step shows the last line of its output" the_output_has_the_line "all clear"
    it "a passing step does not show an earlier line instead of its last" the_output_lacks "test-size: first line of the size report"
    it "the last line says no step failed" the_output_has_the_line "0 failed"
    it "nothing is left in the scratch folder" nothing_is_left_in_the_scratch_folder

    scenario "When a step fails, its whole output is shown"
    make_every_step_pass
    make_a_step_fail vde-enforce-uap.zsh 1 "first line, nothing special" "[UAP-ERROR] Missing or invalid tag in lines 2-3 of x.mut." "last line, also nothing special"
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the failing step is named with its exit status" the_output_has_the_line "FAIL sovereign-audit (exit 1)"
    it "the error line is shown" the_output_has_the_line "Missing or invalid tag in lines 2-3 of x.mut."
    it "a line that no filter would pick is shown too" the_output_has_the_line "first line, nothing special"
    it "the last line of the output is shown" the_output_has_the_line "last line, also nothing special"
    it "the other five steps still ran" the_output_has_the_line "PASS test-size"
    it "the last line says one step failed" the_output_has_the_line "1 failed"
    it "nothing is left in the scratch folder" nothing_is_left_in_the_scratch_folder

    scenario "When a step fails and prints nothing"
    make_every_step_pass
    make_a_step_fail vde-indent-check.zsh 3
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the failing step is named with its exit status" the_output_has_the_line "FAIL indentation (exit 3)"
    it "the report says the step printed nothing" the_output_has_the_line "the step printed nothing"

    scenario "When a step's script is missing"
    make_every_step_pass
    rm -f "${FIX}/bin/vde-gospel-audit.zsh"
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the step is reported as failed, never as passed" the_output_has_the_line "FAIL gospel-audit"
    it "the report says the script is missing" the_output_has_the_line "vde-gospel-audit.zsh is missing"
    build_the_fixture

    scenario "When a catalogue no longer applies"
    make_every_step_pass
    make_a_step_fail vde-mutate.zsh 1 "STALE EXAMPLE-MUTANT (b.mut:1): the text it matches is not in the file"
    run_the_tool
    it "the catalogues step fails and shows the stale mutant" the_output_has_the_line "STALE EXAMPLE-MUTANT"

    scenario "When only some steps are asked for"
    make_every_step_pass
    run_the_tool --only indentation,test-size
    it "the tool exits 0" the_tool_exited_with 0
    it "the first step asked for ran" the_output_has_the_line "PASS indentation"
    it "the second step asked for ran" the_output_has_the_line "PASS test-size"
    it "a step not asked for did not run" the_output_lacks "sovereign-audit"
    scenario "When the root is given as a relative path from another folder"
    make_every_step_pass
    run_the_tool_from_the_parent_folder_with_a_relative_root
    it "the tool exits 0" the_tool_exited_with 0
    it "all seven steps are reported as passed" seven_steps_passed

    scenario "When the caller's Git variables point at another repository"
    make_every_step_pass
    : > "${FIX}/.report-env"
    make_a_step_fail vde-indent-check.zsh 1 "a failing step shows its whole output"
    run_the_tool_with_a_git_directory_set
    it "the checks run without those variables" the_output_has_the_line "GIT_DIR=unset"
    it "the checks never see the caller's directory" the_output_lacks "GIT_DIR=/nonexistent"
    it "the Sovereign Audit refreshes the base branch, as the push gate does" the_output_has_the_line "REFRESH=1 vde-enforce-uap.zsh"
    it "no other step gets that variable" the_output_has_the_line "REFRESH=unset vde-indent-check.zsh"
    rm -f "${FIX}/.report-env"

    scenario "When the tool is run with errors fatal (zsh -e) and a step fails"
    make_every_step_pass
    make_a_step_fail vde-enforce-uap.zsh 1 "the audit failed here"
    run_the_tool_with_errors_fatal
    it "the tool exits 1" the_tool_exited_with 1
    it "the failure is reported with its output" the_output_has_the_line "the audit failed here"
    it "the later steps still ran" the_output_has_the_line "PASS test-size"
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder

    scenario "When a step name is not known"
    run_the_tool --only no-such-step
    it "a step name the tool does not know is a usage error (exit 2)" the_tool_exited_with 2

    scenario "When the tool is stopped by TERM while a step is running"
    run_the_tool_and_stop_it_with TERM
    it "the tool ends with the status for TERM (143)" the_tool_exited_with 143
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder
    it "the step that was running is stopped" the_process_is_gone .step-pid "the step"
    it "what the step started is stopped" the_process_is_gone .child-pid "the step's child"

    scenario "When the tool is stopped by INT (Ctrl-C) while a step is running"
    run_the_tool_and_stop_it_with INT
    it "the tool ends with the status for INT (130)" the_tool_exited_with 130
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder
    it "the step that was running is stopped" the_process_is_gone .step-pid "the step"
    it "what the step started is stopped" the_process_is_gone .child-pid "the step's child"

    scenario "When Ctrl-C reaches the tool and everything in its process group at the same moment"
    run_the_tool_and_stop_it_with INT group
    it "the tool ends with the status for INT (130)" the_tool_exited_with 130
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder
    it "the step that was running is stopped" the_process_is_gone .step-pid "the step"
    it "what the step started is stopped, though it ignores INT" the_process_is_gone .child-pid "the step's child"

    scenario "When the tool is stopped by HUP while a step is running"
    run_the_tool_and_stop_it_with HUP
    it "the tool ends with the status for HUP (129)" the_tool_exited_with 129
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder
    it "the step that was running is stopped" the_process_is_gone .step-pid "the step"
    it "what the step started is stopped" the_process_is_gone .child-pid "the step's child"

    scenario "When a step ignores TERM and the tool is stopped by TERM"
    : > "${FIX}/.ignore-term"
    run_the_tool_and_stop_it_with TERM
    it "the tool still ends, with the status for TERM (143)" the_tool_exited_with 143
    it "its scratch folder is removed" nothing_is_left_in_the_scratch_folder
    it "the step is stopped all the same" the_process_is_gone .step-pid "the step"
    it "what the step started is stopped all the same" the_process_is_gone .child-pid "the step's child"

    scenario "When the suite's own cleanup cannot remove a folder it made"
    it "the cleanup reports it, so the suite fails" the_cleanup_fails_when_a_folder_cannot_be_removed

    spec_summary
}

main() {
    suite_run set_up the_scenarios clean_up
}
main "$@"
exit $?
