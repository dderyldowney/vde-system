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

# Unit tests: a test run leaves nothing running and nothing on disk (issue #978).
# Each scenario runs the real thing in its own shell against a scratch folder: the scratch helper (lib/vde-test-env), the
# ssh unit suite and the file-lock test. A leftover is a process or a folder that is still there when the run has ended.
# Anything these scenarios start is stopped by this suite's exit trap, whether the sentences pass or fail. Paths are kept short on
# purpose: a socket path longer than 108 bytes cannot be bound, and the mutation tool runs this suite in a deep temporary folder.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g WORK=""

# A script for the helper to run in a shell of its own: it makes a scratch folder, starts an ssh-agent whose socket is
# inside it, lets someone else remove the folder first, and then leaves. It prints the folder it made.
write_the_helper_script() {
    cat > "${WORK}/helper-run.zsh" <<'SCRIPT'
typeset _ZSH_PURE=${(%):-%x}
source "$1/lib/vde-test-env" || exit 1
vde_test_env_enter >/dev/null || exit 1
folder="$(vde_test_env_dir)"
ssh-agent -s -a "${folder}/a.sock" >/dev/null || exit 1
rm -rf -- "${folder}"
vde_test_env_leave 2>/dev/null
print -r -- "${folder}"
SCRIPT
}

# The ids of this user's ssh-agents started with a socket under the given text. Prints nothing when there are none.
agents_with_a_socket_under() {
    pgrep -u "${UID}" -f -- "ssh-agent -s -a $1" || true
}

# Runs the helper script with its scratch folders under this suite's work folder. Prints the folder the script made.
run_the_helper_script() {
    mkdir -p "${WORK}/h"
    TMPDIR="${WORK}/h" zsh "${WORK}/helper-run.zsh" "${ROOT}"
}

stop_every_agent_under_the_work_folder() {
    pkill -u "${UID}" -f -- "ssh-agent -s -a ${WORK}/" 2>/dev/null || true
}

# A script that enters the helper, runs one sentence the way every suite does (its check runs in a subshell that ends with
# exit), and prints whether the scratch folder is still there.
write_the_sentence_script() {
    cat > "${WORK}/sentence-run.zsh" <<'SCRIPT'
typeset _ZSH_PURE=${(%):-%x}
source "$1/lib/vde-test-env" && vde_test_env_enter >/dev/null || exit 1
source "$1/tests/lib/suite-vocabulary.zsh" || exit 1
folder="$(vde_test_env_dir)"
it "a sentence" true >/dev/null
[[ -d "${folder}" ]] && print -r -- kept || print -r -- removed
vde_test_env_leave 2>/dev/null
SCRIPT
}

the_scratch_folder_is_still_there_after_a_sentence_has_run() {
    local verdict
    mkdir -p "${WORK}/sentence-tmp"
    verdict="$(TMPDIR="${WORK}/sentence-tmp" zsh "${WORK}/sentence-run.zsh" "${ROOT}")" || { print -r -- "the script did not finish"; return 1; }
    [[ "${verdict}" == kept ]] && return 0
    print -r -- "the suite's scratch folder was removed by a sentence's own subshell"
    return 1
}

the_helper_stops_an_agent_whose_folder_was_removed_first() {
    local folder agents
    folder="$(run_the_helper_script)" || { print -r -- "the helper script did not finish"; return 1; }
    agents="$(agents_with_a_socket_under "${folder}/")"
    [[ -z "${agents}" ]] && return 0
    print -r -- "the agent is still running after the helper left: ${agents//$'\n'/ }"
    return 1
}

the_helper_leaves_an_agent_outside_its_folder_alone() {
    local outside="${WORK}/o" folder
    mkdir -p "${outside}"
    ssh-agent -s -a "${outside}/a.sock" >/dev/null || { print -r -- "the outside agent did not start"; return 1; }
    folder="$(run_the_helper_script)" || { print -r -- "the helper script did not finish"; return 1; }
    [[ -n "$(agents_with_a_socket_under "${outside}/")" ]] && return 0
    print -r -- "the helper stopped an agent that was not in its folder"
    return 1
}

# A script that starts an ssh-agent for a home folder the way lib/vde-ssh does (its output goes to agent_env, which records the
# agent's pid), asks the helper to stop the agent that home recorded, and prints the pid.
write_the_recorded_agent_script() {
    cat > "${WORK}/recorded-run.zsh" <<'SCRIPT'
typeset _ZSH_PURE=${(%):-%x}
source "$1/lib/vde-test-env" || exit 1
home="$2"
mkdir -p "${home}/.ssh/vde"
ssh-agent -s -a "${home}/.ssh/vde/agent.sock" > "${home}/.ssh/vde/agent_env" || exit 1
source "${home}/.ssh/vde/agent_env" >/dev/null
kill -0 "${SSH_AGENT_PID}" || exit 3
vde_test_stop_recorded_agent "${home}"
SCRIPT
}

the_helper_stops_the_agent_a_home_recorded() {
    local home="${WORK}/r" agents
    zsh "${WORK}/recorded-run.zsh" "${ROOT}" "${home}" >/dev/null 2>&1 || { print -r -- "the fixture did not start an agent and reach the cleanup (exit $?)"; return 1; }
    agents="$(agents_with_a_socket_under "${home}/")"
    [[ -z "${agents}" ]] && return 0
    print -r -- "the agent the home recorded is still running: ${agents//$'\n'/ }"
    return 1
}

the_helper_ignores_a_recorded_pid_that_is_not_an_agent_of_that_home() {
    local home="${WORK}/q" decoy_pid
    mkdir -p "${home}/.ssh/vde"
    zsh -c 'zmodload zsh/zselect; zselect -t 3000' &
    decoy_pid=$!
    print -r -- "SSH_AGENT_PID=${decoy_pid}; export SSH_AGENT_PID;" > "${home}/.ssh/vde/agent_env"
    zsh -c 'source "$1/lib/vde-test-env"; vde_test_stop_recorded_agent "$2"' _ "${ROOT}" "${home}" >/dev/null 2>&1
    if kill -0 "${decoy_pid}" 2>/dev/null; then
        kill "${decoy_pid}" 2>/dev/null
        return 0
    fi
    print -r -- "the helper stopped a process that is not an ssh-agent of that home"
    return 1
}

# A process that ignores SIGTERM for two seconds and whose command line is that of an ssh-agent of the given home.
the_helper_stops_an_agent_that_ignores_the_first_signal() {
    local home="${WORK}/s" pid
    mkdir -p "${home}/.ssh/vde"
    zsh -c 'trap "" TERM; zmodload zsh/zselect; zselect -t 200' ssh-agent "${home}/x" &
    pid=$!
    print -r -- "SSH_AGENT_PID=${pid}; export SSH_AGENT_PID;" > "${home}/.ssh/vde/agent_env"
    zsh -c 'source "$1/lib/vde-test-env"; vde_test_stop_recorded_agent "$2"' _ "${ROOT}" "${home}" >/dev/null 2>&1
    kill -0 "${pid}" 2>/dev/null || return 0
    kill -KILL "${pid}" 2>/dev/null
    print -r -- "the helper returned while the agent was still running"
    return 1
}

# The helper script run with no TMPDIR, as a person runs a suite by hand: the scratch folder is then directly under /tmp.
the_helper_stops_an_agent_whose_folder_is_directly_under_tmp() {
    local folder agents
    folder="$(env -u TMPDIR zsh "${WORK}/helper-run.zsh" "${ROOT}")" || { print -r -- "the helper script did not finish"; return 1; }
    agents="$(agents_with_a_socket_under "${folder}/")"
    if [[ "${folder:h}" == /tmp && "${folder:t}" == vde-test-projects.* ]]; then
        [[ -z "${agents}" ]] && return 0
        pkill -u "${UID}" -f -- "ssh-agent -s -a ${folder}/" 2>/dev/null
        rm -rf -- "${folder}"
        print -r -- "the agent is still running after the helper left: ${agents//$'\n'/ }"
        return 1
    fi
    print -r -- "the scratch folder was not made directly under /tmp: ${folder}"
    return 1
}

the_spine_suite_leaves_no_agent_behind() {
    mkdir -p "${WORK}/sp/h" "${WORK}/sp/t"
    env HOME="${WORK}/sp/h" TMPDIR="${WORK}/sp/t" VDE_SECURITY_DIR="${VDE_SECURITY_DIR:-${HOME}/.vde-security}" \
        timeout 300 zsh "${ROOT}/tests/unit/spine-git-env-isolation.test.zsh" > "${WORK}/spine.out" 2>&1 || {
        print -r -- "the spine suite did not pass:"; tail -5 "${WORK}/spine.out"; return 1
    }
    local agents="$(agents_with_a_socket_under "${WORK}/")"
    [[ -z "${agents}" ]] && return 0
    print -r -- "the spine suite left an agent running: ${agents//$'\n'/ }"
    return 1
}

# Runs a test file with its temporary folder under this suite's work folder, then lists what it left behind in that folder.
# Nothing outside the work folder is looked at or removed, so another run's folders are never touched.
leftovers_after_running() {
    local file="$1" name
    local -a left=()
    mkdir -p "${WORK}/run-tmp"
    TMPDIR="${WORK}/run-tmp" timeout 300 zsh "${ROOT}/${file}" > "${WORK}/run.out" 2>&1 || {
        print -r -- "${file} did not pass:"; tail -5 "${WORK}/run.out"; return 1
    }
    for name in "${WORK}/run-tmp"/*(DN); do left+=( "${name}" ); rm -rf -- "${name}"; done
    (( ${#left} == 0 )) && return 0
    print -r -- "${file} left behind:"
    print -rl -- "${left[@]/#/    }"
    return 1
}

the_ssh_suite_leaves_no_folder_behind() {
    leftovers_after_running tests/unit/vde-ssh.test.zsh
}

the_lock_test_leaves_no_queue_folder_behind() {
    leftovers_after_running tests/integration/vm-lifecycle-integration.test.zsh
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-leaks-XXXXXX")" || exit 1
    trap 'stop_every_agent_under_the_work_folder; rm -rf -- "${WORK}"' EXIT
    write_the_helper_script
    write_the_sentence_script
    write_the_recorded_agent_script

    feature "A test run leaves nothing running and nothing on disk"

    scenario "A sentence's check does not remove the suite's scratch folder"
    it "the folder is still there after a sentence has run" the_scratch_folder_is_still_there_after_a_sentence_has_run

    scenario "The scratch helper stops an ssh-agent even when its folder was removed first"
    it "the agent is stopped when the helper leaves" the_helper_stops_an_agent_whose_folder_was_removed_first
    it "an agent that is not in the helper's folder is left running" the_helper_leaves_an_agent_outside_its_folder_alone
    stop_every_agent_under_the_work_folder

    scenario "The scratch helper stops an ssh-agent when the folder is made directly under /tmp"
    it "the agent is stopped when the helper leaves" the_helper_stops_an_agent_whose_folder_is_directly_under_tmp

    scenario "An agent that a home recorded is stopped by the pid it recorded"
    it "the agent is stopped" the_helper_stops_the_agent_a_home_recorded
    it "a pid that is not an ssh-agent of that home is left alone" the_helper_ignores_a_recorded_pid_that_is_not_an_agent_of_that_home
    it "an agent that ignores the first signal is gone when the helper returns" the_helper_stops_an_agent_that_ignores_the_first_signal
    stop_every_agent_under_the_work_folder

    scenario "The spine check suite stops the agent its run starts"
    it "no agent is left after the suite has run" the_spine_suite_leaves_no_agent_behind
    stop_every_agent_under_the_work_folder

    scenario "The ssh unit suite removes its throwaway folder"
    it "after the suite has run, its folder is gone" the_ssh_suite_leaves_no_folder_behind

    scenario "The file-lock test removes its lock and its queue"
    it "the lock test releases its lock and ticket and leaves nothing behind" the_lock_test_leaves_no_queue_folder_behind

    spec_summary
}
main
exit $?
