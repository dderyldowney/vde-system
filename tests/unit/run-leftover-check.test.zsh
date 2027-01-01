#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1
zmodload zsh/zselect

# Unit tests: the run-level leftover check (issue #978, layer 2). The per-suite check sees only what a suite leaves in its own
# private TMPDIR. Some tests make a folder or start an ssh-agent outside it (a throwaway test home named after the test's pid,
# an agent whose socket folder was removed), and nothing noticed. The runner now lists those things before it runs the suites
# and again after, and a thing that is new, and that no running process owns, fails the run and is named. These scenarios run
# the real runner, copied into a fixture, with suites that plant real leftovers in a fixture folder that stands in for /tmp.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g FIX="" SCRATCH="" LEAKBASE="" OUT="" HELD_PID=""
typeset -gi RC=0
typeset -ga STARTED_PIDS=()
typeset -g RUNNER_JOBS=1       # the suites the runner runs at a time; 1 runs every suite alone, more use the pool

# A fixture tree the runner can run in: the stand-ins it calls, a folder for the caller's home, and one for state. The folder
# the leftover check looks in (the real runner looks in /tmp) is LEAKBASE, made apart from the fixture on a short path: an
# ssh-agent socket path may not be longer than about 108 bytes, and the fixture's own path can be longer than that.
build_the_fixture() {
    mkdir -p "${FIX}/tests/unit" "${FIX}/tests/integration" "${FIX}/tests/features/core-infrastructure" \
        "${FIX}/bin" "${FIX}/lib" "${FIX}/stubs" "${FIX}/callerhome" "${FIX}/state" "${FIX}/tmproot" || return 1
    cp "${ROOT}/tests/run-sovereign-tests.zsh" "${FIX}/tests/run-sovereign-tests.zsh" || return 1
    cp "${ROOT}/lib/vde-test-env" "${FIX}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${FIX}/bin/vde-enforce-uap.zsh" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${FIX}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
    print -l -- '@forge' 'Feature: stub' > "${FIX}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${FIX}/stubs/docker" || return 1
    print -l -- '# Serial unit suites (fixture): header only' > "${FIX}/tests/serial-unit-suites.txt" || return 1
    chmod +x "${FIX}/bin/vde-enforce-uap.zsh" "${FIX}/tests/integration/vm-lifecycle-integration.test.zsh" "${FIX}/stubs/docker" || return 1
}

write_a_suite() {         # write_a_suite <name>: the suite's text comes on standard input
    cat > "${FIX}/tests/unit/$1.test.zsh" && chmod +x "${FIX}/tests/unit/$1.test.zsh"
}

# Before a scenario's state is cleared, whatever the scenario before it started is stopped: the state files are the only record
# of the pids, and an agent whose pid was cleared away would be left running after the suite.
remove_every_suite() {
    stop_what_the_fixture_started
    rm -f -- "${FIX}"/tests/unit/*.test.zsh(N) "${FIX}"/state/*(N)
}

a_clean_suite() {
    write_a_suite a-clean <<'STUB'
#!/usr/bin/env zsh
exit 0
STUB
}

a_suite_that_leaves_a_test_home_folder() {
    write_a_suite b-leaves-a-folder <<'STUB'
#!/usr/bin/env zsh
zmodload zsh/zselect
zselect -t 300    # three seconds: the clean suite before it ended well before the folder was made
mkdir -p "${VDE_LEAK_BASE}/vde-ssh-test-$$/home" && print x > "${VDE_LEAK_BASE}/vde-ssh-test-$$/home/forgotten"
print -r -- "${VDE_LEAK_BASE}/vde-ssh-test-$$" > "${RP_STATE}/leaked-folder"
exit 0
STUB
}

a_suite_that_leaves_an_agent_whose_folder_is_gone() {
    write_a_suite c-leaves-an-agent <<'STUB'
#!/usr/bin/env zsh
folder="${VDE_LEAK_BASE}/vde-ssh-test-$$"
mkdir -p "${folder}"
eval "$(ssh-agent -s -a "${folder}/agent.sock")" >/dev/null
print -r -- "${SSH_AGENT_PID}" > "${RP_STATE}/leaked-agent-pid"
rm -rf -- "${folder}"
exit 0
STUB
}

a_suite_that_loses_the_socket_of_an_agent_that_is_not_a_test_agent() {
    write_a_suite f-unrelated-agent <<'STUB'
#!/usr/bin/env zsh
folder="${VDE_LEAK_BASE}/vde-some-session-folder"
mkdir -p "${folder}"
eval "$(ssh-agent -s -a "${folder}/agent.sock")" >/dev/null
print -r -- "${SSH_AGENT_PID}" > "${RP_STATE}/unrelated-agent-pid"
rm -rf -- "${folder}"
exit 0
STUB
}

a_suite_that_makes_the_folder_of_a_process_this_user_may_not_signal() {
    write_a_suite g-folder-of-pid-1 <<'STUB'
#!/usr/bin/env zsh
mkdir -p "${VDE_LEAK_BASE}/vde-ssh-test-1"
exit 0
STUB
}

a_ps_that_fails() {
    print -l -- '#!/usr/bin/env zsh' 'print -u2 -r -- "ps: stand-in failure"' 'exit 3' > "${FIX}/stubs/ps" && chmod +x "${FIX}/stubs/ps"
}

run_the_runner() {
    local raw
    raw="$(cd "${FIX}" && timeout 120 env -i HOME="${FIX}/callerhome" PATH="${FIX}/stubs:${PATH}" TMPDIR="${FIX}/tmproot" \
        RP_STATE="${FIX}/state" VDE_LEAK_BASE="${LEAKBASE}" VDE_TEST_JOBS="${RUNNER_JOBS:-1}" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}

the_run_ended_with() { [[ "${RC}" == "$1" ]] }
the_report_has_the_text() { [[ "${OUT}" == *"$1"* ]] }
the_report_lacks_the_text() { [[ "${OUT}" != *"$1"* ]] }
the_leaked_folder_is_gone() { [[ -s "${FIX}/state/leaked-folder" && ! -e "$(<"${FIX}/state/leaked-folder")" ]] }
the_report_names_the_leaked_folder() {
    local folder
    folder="$(<"${FIX}/state/leaked-folder")"
    the_report_has_the_text "${folder:t}"
}
the_leaked_agent_is_stopped() { [[ -s "${FIX}/state/leaked-agent-pid" ]] && ! kill -0 "$(<"${FIX}/state/leaked-agent-pid")" 2>/dev/null }
the_report_names_the_leaked_agent() { the_report_has_the_text "agent $(<"${FIX}/state/leaked-agent-pid")" }
the_unrelated_agent_is_still_running() { [[ -s "${FIX}/state/unrelated-agent-pid" ]] && kill -0 "$(<"${FIX}/state/unrelated-agent-pid")" }
the_folder_of_pid_1_is_still_there() { [[ -d "${LEAKBASE}/vde-ssh-test-1" ]] }
the_old_folder_is_still_there() { [[ -d "${LEAKBASE}/vde-ssh-test-999999" ]] }
the_folder_of_the_running_process_is_still_there() { [[ -d "${LEAKBASE}/vde-ssh-test-${HELD_PID}" ]] }
the_live_agent_is_still_running() { [[ -s "${FIX}/state/live-agent-pid" ]] && kill -0 "$(<"${FIX}/state/live-agent-pid")" }

# vde_leftovers_clear is given a line for a folder whose owner is running (this very shell): it must leave the folder alone.
clear_leaves_a_folder_whose_owner_is_running() {
    export VDE_LEAK_BASE="${LEAKBASE}"
    mkdir -p "${LEAKBASE}/vde-ssh-test-$$"
    vde_leftovers_clear "folder ${LEAKBASE}/vde-ssh-test-$$"
    [[ -d "${LEAKBASE}/vde-ssh-test-$$" ]]
}

# vde_leftovers_clear is given a line for a process whose command line says ssh-agent but that is not one: it must stay running.
clear_leaves_a_process_that_only_looks_like_an_agent() {
    local pid
    export VDE_LEAK_BASE="${LEAKBASE}"
    ( exec -a ssh-agent zsh -c 'zmodload zsh/zselect; zselect -t 500' -a "${LEAKBASE}/vde-ssh-test-9/agent.sock" ) &
    pid=$!
    zselect -t 20
    vde_leftovers_clear "agent ${pid} ${LEAKBASE}/vde-ssh-test-9/agent.sock"
    zselect -t 20
    kill -0 "${pid}" && { kill "${pid}"; return 0; }
    return 1
}

# A process that stays alive for a while, so a folder named after its pid belongs to a running owner.
hold_a_process() {
    zsh -c 'zmodload zsh/zselect; zselect -t 3000' "${FIX}/held" >/dev/null 2>&1 </dev/null &!
    HELD_PID=$!
    STARTED_PIDS+=( "${HELD_PID}" )
}

stop_what_the_fixture_started() {
    local pid args
    local -a pids=( "${STARTED_PIDS[@]}" )
    [[ -r "${FIX}/state/leaked-agent-pid" ]] && pids+=( "$(<"${FIX}/state/leaked-agent-pid")" )
    [[ -r "${FIX}/state/live-agent-pid" ]] && pids+=( "$(<"${FIX}/state/live-agent-pid")" )
    [[ -r "${FIX}/state/unrelated-agent-pid" ]] && pids+=( "$(<"${FIX}/state/unrelated-agent-pid")" )
    for pid in "${pids[@]}"; do
        [[ "${pid}" == <-> ]] || continue
        args="$(ps -o args= -p "${pid}" 2>&1)"
        [[ "${args}" == *"${FIX}"* || "${args}" == *"${LEAKBASE}"* ]] && kill "${pid}"
    done
    return 0
}

# The line under the leftover lists the suites that ran then: the one that left it, and not the one that ended seconds before.
the_line_of_suites_in_the_report() {
    local -a lines=( ${(M)${(@f)OUT}:#*made while these suites ran:*} )
    print -r -- "${lines[1]}"
}

the_report_names_the_suite_that_left_it() {
    local line
    line="$(the_line_of_suites_in_the_report)"
    [[ "${line}" == *"b-leaves-a-folder.test.zsh"* && "${line}" != *"a-clean.test.zsh"* ]]
}

the_report_names_the_serial_suite_that_left_it() {
    local line
    line="$(the_line_of_suites_in_the_report)"
    [[ "${line}" == *"s-serial-leaker.test.zsh"* ]]
}

the_report_names_the_suite_that_left_the_agent() {
    [[ "${OUT}" == *"made while these suites ran:"*"c-leaves-an-agent.test.zsh"* ]]
}

# The suites the runner timed: name, first second, last second.
typeset -g WINDOWS=$'old.test.zsh\t100\t110\nnew.test.zsh\t200\t210\nlate.test.zsh\t205\t230\nwith a space.test.zsh\t300\t310'

the_suites_running_then_are() {      # the_suites_running_then_are <second> <expected text>
    local answer
    answer="$(vde_leftover_suspects "$1" "${WINDOWS}")" || return 1    # a missing function or a failure is not an empty answer
    [[ "${answer}" == "$2" ]]
}

# The clock is read from date, not from the library's own module, so a library that lost its clock cannot agree with itself.
# A filesystem that keeps no birth time answers 0. The library must then say it does not know, not guess from the folder's
# modification time (a later change to the folder would name the wrong suites).
the_birth_of_a_folder_without_a_birth_time_is_not_guessed() {
    local answer="" exit_code=0
    stat() { print -r -- 0; }
    answer="$(vde_leftover_birth "folder ${LEAKBASE}" 2>/dev/null)" || exit_code=$?
    unfunction stat
    [[ "${exit_code}" != 0 && -z "${answer}" ]]
}

the_second_is_just_now() {
    local now
    now="$(date +%s)"
    [[ "$1" == <-> ]] && (( $1 >= now - 3 && $1 <= now + 1 ))
}

a_folder_made_just_now_has_a_birth_second_of_just_now() {
    local folder="${LEAKBASE}/vde-ssh-test-$$" birth
    mkdir -p "${folder}"
    birth="$(vde_leftover_birth "folder ${folder}")" || return 1
    rmdir "${folder}"
    the_second_is_just_now "${birth}"
}

an_agent_started_just_now_has_a_birth_second_of_just_now() {
    local birth
    hold_a_process
    birth="$(vde_leftover_birth "agent ${HELD_PID} ${LEAKBASE}/vde-ssh-test-$$/agent.sock")" || return 1
    the_second_is_just_now "${birth}"
}

clean_up() {
    stop_what_the_fixture_started
    rm -rf -- "${SCRATCH}" "${LEAKBASE}"
}

main() {
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/leftover-check.XXXXXX")" || exit 1
    FIX="${SCRATCH}/fixture"
    LEAKBASE="$(mktemp -d /tmp/vde-XXXXXX)" || exit 1
    trap clean_up EXIT
    build_the_fixture || { print -r -- "cannot build the fixture"; exit 1; }

    feature "The Sovereign runner fails a run that leaves things behind outside a suite's own scratch folder"

    scenario "When every suite cleans up after itself"
    a_clean_suite
    run_the_runner
    it "the run passes" the_run_ended_with 0
    it "nothing is reported as left behind" the_report_lacks_the_text "RUN-LEAK"

    scenario "When a suite leaves a test home folder, named after its pid, outside its scratch folder"
    remove_every_suite
    a_clean_suite
    a_suite_that_leaves_a_test_home_folder
    run_the_runner
    it "the run fails" the_run_ended_with 1
    it "the report says the run left something behind" the_report_has_the_text "RUN-LEAK"
    it "the report names the folder" the_report_names_the_leaked_folder
    it "the report names the suite that was running when it was made" the_report_names_the_suite_that_left_it
    it "the folder is removed afterwards" the_leaked_folder_is_gone

    scenario "When two suites run at a time in the pool and one of them leaves a test home folder"
    remove_every_suite
    a_clean_suite
    a_suite_that_leaves_a_test_home_folder
    RUNNER_JOBS=2
    run_the_runner
    RUNNER_JOBS=1
    it "the run fails" the_run_ended_with 1
    it "the report names the suite that was running when it was made, and not the clean one" the_report_names_the_suite_that_left_it

    scenario "When a suite that runs alone, after the pool (a serial suite), leaves a test home folder"
    remove_every_suite
    a_clean_suite
    write_a_suite s-serial-leaker <<'STUB'
#!/usr/bin/env zsh
mkdir -p "${VDE_LEAK_BASE}/vde-ssh-test-$$/home" && print x > "${VDE_LEAK_BASE}/vde-ssh-test-$$/home/forgotten"
exit 0
STUB
    print -l -- '# Serial unit suites (fixture)' 's-serial-leaker.test.zsh keeps to itself in this fixture' > "${FIX}/tests/serial-unit-suites.txt"
    run_the_runner
    it "the run fails" the_run_ended_with 1
    it "the report names the serial suite that was running when the folder was made" the_report_names_the_serial_suite_that_left_it
    print -l -- '# Serial unit suites (fixture): header only' > "${FIX}/tests/serial-unit-suites.txt"

    scenario "When a suite leaves an ssh-agent whose socket folder is gone"
    remove_every_suite
    a_clean_suite
    a_suite_that_leaves_an_agent_whose_folder_is_gone
    run_the_runner
    it "the run fails" the_run_ended_with 1
    it "the report names the agent" the_report_names_the_leaked_agent
    it "the report names the suite that was running when it was started" the_report_names_the_suite_that_left_the_agent
    it "the agent is stopped afterwards" the_leaked_agent_is_stopped

    scenario "When the base already held an old folder before the run began"
    remove_every_suite
    a_clean_suite
    mkdir -p "${LEAKBASE}/vde-ssh-test-999999"
    run_the_runner
    it "the run passes: the old folder is not this run's" the_run_ended_with 0
    it "the old folder is left alone" the_old_folder_is_still_there
    rm -rf -- "${LEAKBASE}/vde-ssh-test-999999"

    scenario "When another run, still going, makes its test home folder during this run"
    remove_every_suite
    a_clean_suite
    hold_a_process
    write_a_suite d-makes-the-folder-of-a-running-process <<STUB
#!/usr/bin/env zsh
mkdir -p "\${VDE_LEAK_BASE}/vde-ssh-test-${HELD_PID}"
exit 0
STUB
    run_the_runner
    it "the run passes: the folder has a running owner" the_run_ended_with 0
    it "the folder is left alone" the_folder_of_the_running_process_is_still_there

    scenario "When another run, still going, starts an ssh-agent on a live socket in its test home folder"
    remove_every_suite
    a_clean_suite
    hold_a_process
    write_a_suite e-starts-an-agent-for-a-running-process <<STUB
#!/usr/bin/env zsh
folder="\${VDE_LEAK_BASE}/vde-ssh-test-${HELD_PID}"
mkdir -p "\${folder}"
eval "\$(ssh-agent -s -a "\${folder}/agent.sock")" >/dev/null
print -r -- "\${SSH_AGENT_PID}" > "\${RP_STATE}/live-agent-pid"
exit 0
STUB
    run_the_runner
    it "the run passes: the agent has a live socket and a running owner" the_run_ended_with 0
    it "the agent is left running" the_live_agent_is_still_running

    scenario "When an ssh-agent that no test makes (its folder is not one a test names) loses its socket during the run"
    remove_every_suite
    a_clean_suite
    a_suite_that_loses_the_socket_of_an_agent_that_is_not_a_test_agent
    run_the_runner
    it "the run passes: that agent is not this check's business" the_run_ended_with 0
    it "the agent is left running" the_unrelated_agent_is_still_running

    scenario "When a test home folder is named after a running process this user may not signal (pid 1)"
    remove_every_suite
    a_clean_suite
    a_suite_that_makes_the_folder_of_a_process_this_user_may_not_signal
    run_the_runner
    it "the run passes: the folder has a running owner" the_run_ended_with 0
    it "the folder is left alone" the_folder_of_pid_1_is_still_there

    scenario "When the processes cannot be listed"
    remove_every_suite
    a_clean_suite
    a_ps_that_fails
    run_the_runner
    it "the run fails: a check that could not run is not a pass" the_run_ended_with 1
    it "the report says the check could not run" the_report_has_the_text "could not run"
    rm -f -- "${FIX}/stubs/ps"

    scenario "When a leftover's time is compared with the times the suites ran"
    it "a suite that ended before it was made is not named" the_suites_running_then_are 205 "new.test.zsh, late.test.zsh"
    it "a suite that had not started yet is not named" the_suites_running_then_are 105 "old.test.zsh"
    it "when no suite was running, no suite is named" the_suites_running_then_are 500 ""
    it "a suite whose name holds a space is named whole" the_suites_running_then_are 305 "with a space.test.zsh"
    it "a folder made just now has a birth second of just now" a_folder_made_just_now_has_a_birth_second_of_just_now
    it "an agent started just now has a birth second of just now" an_agent_started_just_now_has_a_birth_second_of_just_now
    it "a folder on a filesystem with no birth time has no guessed time" the_birth_of_a_folder_without_a_birth_time_is_not_guessed

    scenario "When the cleanup is given something that has an owner by now"
    it "a folder whose owner is running is left alone" clear_leaves_a_folder_whose_owner_is_running
    it "a process that only looks like an ssh-agent is left running" clear_leaves_a_process_that_only_looks_like_an_agent

    spec_summary
}
main
exit $?
