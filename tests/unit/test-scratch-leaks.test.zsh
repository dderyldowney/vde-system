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

# The names in /tmp that start with the given text, one per line.
names_in_tmp_starting_with() {
    local entry
    for entry in /tmp/$1*(N); do print -r -- "${entry}"; done
}

# Runs a test file with its temporary folder under this suite's work folder, then lists what it left behind: anything in
# that folder, and anything new in /tmp under the given name. Whatever is new in /tmp is removed here, so a failing run does not
# leave it on the disk.
leftovers_after_running() {
    local file="$1" tmp_name="$2" before after name
    local -a left=()
    mkdir -p "${WORK}/run-tmp"
    before="$(names_in_tmp_starting_with "${tmp_name}")"
    TMPDIR="${WORK}/run-tmp" timeout 300 zsh "${ROOT}/${file}" > "${WORK}/run.out" 2>&1 || {
        print -r -- "${file} did not pass:"; tail -5 "${WORK}/run.out"; return 1
    }
    after="$(names_in_tmp_starting_with "${tmp_name}")"
    for name in "${(@f)after}"; do
        [[ -n "${name}" && "${before}" != *"${name}"* ]] && { left+=( "${name}" ); rm -rf -- "${name}"; }
    done
    for name in "${WORK}/run-tmp"/*(DN); do left+=( "${name}" ); rm -rf -- "${name}"; done
    (( ${#left} == 0 )) && return 0
    print -r -- "${file} left behind:"
    print -rl -- "${left[@]/#/    }"
    return 1
}

the_ssh_suite_leaves_no_folder_behind() {
    leftovers_after_running tests/unit/vde-ssh.test.zsh vde-ssh-test-
}

the_lock_test_leaves_no_queue_folder_behind() {
    leftovers_after_running tests/integration/vm-lifecycle-integration.test.zsh vde-test-lock-excl-
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-leaks-XXXXXX")" || exit 1
    trap 'stop_every_agent_under_the_work_folder; rm -rf -- "${WORK}"' EXIT
    write_the_helper_script
    write_the_sentence_script

    feature "A test run leaves nothing running and nothing on disk"

    scenario "A sentence's check does not remove the suite's scratch folder"
    it "the folder is still there after a sentence has run" the_scratch_folder_is_still_there_after_a_sentence_has_run

    scenario "The scratch helper stops an ssh-agent even when its folder was removed first"
    it "the agent is stopped when the helper leaves" the_helper_stops_an_agent_whose_folder_was_removed_first
    it "an agent that is not in the helper's folder is left running" the_helper_leaves_an_agent_outside_its_folder_alone
    stop_every_agent_under_the_work_folder

    scenario "The ssh unit suite removes its throwaway folder"
    it "after the suite has run, its folder is gone" the_ssh_suite_leaves_no_folder_behind

    scenario "The file-lock test removes its lock and its queue"
    it "after the test has run, no lock queue folder is left" the_lock_test_leaves_no_queue_folder_behind

    spec_summary
}
main
exit $?
