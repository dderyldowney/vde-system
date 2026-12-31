#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# `vde init` must say what it is doing while it primes SSH (#947). The key sync can rebuild the vde-base image and run for
# minutes, so the step is announced, its output is shown, and a failure is reported with its reason. The live function
# vde_init_setup_ssh is extracted from bin/vde-init and run against a fake root whose `bin/vde` is a stub; no real
# image build, SSH file or Docker call is touched.

typeset VDE_ROOT_REAL="${0:A:h:h:h}"
source "${VDE_ROOT_REAL}/tests/lib/suite-vocabulary.zsh"

typeset HARNESS_TMP
HARNESS_TMP="$(mktemp -d "${TMPDIR:-/tmp}/vde-init-ssh-vis.XXXXXX")"

typeset _fn_text
_fn_text="$(awk '/^vde_init_setup_ssh\(\) \{/,/^\}/' "${VDE_ROOT_REAL}/bin/vde-init")"
[[ -n "${_fn_text}" ]] || { echo "FATAL: vde_init_setup_ssh not found in bin/vde-init"; exit 1; }
eval "${_fn_text}"

eval "$(awk '/^sync_ssh_keys_to_vde\(\) \{/,/^\}/' "${VDE_ROOT_REAL}/lib/vde-ssh")"
validate_public_key_file() { return 0; }
check_for_private_keys_in_public_dir() { return 0; }
log_info() { print -r -- "INFO: $1"; }
_error() { print -r -- "ERROR: $1" >&2; }
_warn() { print -r -- "WARN: $1" >&2; }
typeset -gi VDE_SUCCESS=0 VDE_ERR_INVALID_INPUT=3
typeset -gi VDE_ERR_NOT_FOUND=2 VDE_ERR_GENERAL=1
vde_error_simple() { print -r -- "ERROR: $1" >&2; }

# run_init_ssh QUIET SYNC_EXIT: run the step against a fake root; stdout to out.txt, stderr to err.txt, status to rc.txt.
run_init_ssh() {
    local quiet="$1" sync_rc="$2" root="${HARNESS_TMP}/root.${RANDOM}"
    mkdir -p "${root}/configs/ssh" "${root}/bin" "${root}/ssh"
    print -r -- "Host test" > "${root}/configs/ssh/config"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- 'print -r -- "STUB-SYNC-OUTPUT"'
        print -r -- "exit ${sync_rc}"
    } > "${root}/bin/vde"
    chmod +x "${root}/bin/vde"
    # Run in this shell, not a subshell: a subshell would run the scratch cleanup hook of lib/vde-test-env on exit.
    local -x VDE_ROOT_DIR="${root}" VDE_SSH_CONFIG="${root}/ssh/config"
    local QUIET="${quiet}"
    vde_init_setup_ssh >"${root}/out.txt" 2>"${root}/err.txt"
    print -r -- $? >"${root}/rc.txt"
    RUN_ROOT="${root}"
}

# run_key_sync REBUILD_EXIT: run the key sync against a fake root whose `bin/vde rebuild` prints build output and exits.
run_key_sync() {
    local root="${HARNESS_TMP}/sync.${RANDOM}"
    mkdir -p "${root}/bin" "${root}/keys"
    print -r -- "ssh-ed25519 AAAA test" > "${root}/key.pub"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "print -r -- \"\$*\" >> \"${root}/vde-calls\""
    } > "${root}/bin/vde"
    chmod +x "${root}/bin/vde"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "print -r -- \"\$*\" >> \"${root}/docker-calls\""
    } > "${root}/bin/docker"
    chmod +x "${root}/bin/docker"
    local VDE_ROOT_DIR="${root}" VDE_SSH_KEYS_DIR="${root}/keys" VDE_SSH_IDENTITY_PUB="${root}/key.pub"
    local VDE_TEST_MODE=""
    PATH="${root}/bin:${PATH}" sync_ssh_keys_to_vde >"${root}/out.txt" 2>"${root}/err.txt"
    print -r -- $? >"${root}/rc.txt"
    RUN_ROOT="${root}"
}

check_key_sync_copies_the_key() {
    run_key_sync; local root="${RUN_ROOT}"
    [[ "$(<"${root}/keys/vde_student.pub")" == "$(<"${root}/key.pub")" ]] || { print -r -- "the public key was not copied into the build context"; return 1; }
}
# The key is not in the image: each spoke writes it from VDE_AUTHORIZED_KEY when it starts. So a key sync never calls vde.
check_key_sync_does_not_rebuild_the_image() {
    run_key_sync; local root="${RUN_ROOT}"
    [[ ! -e "${root}/vde-calls" ]] || { print -r -- "the key sync ran: vde $(<"${root}/vde-calls")"; return 1; }
}

# Nor does it call docker itself: a stand-in docker on the path records every call, and there must be none.
check_key_sync_never_calls_docker() {
    run_key_sync; local root="${RUN_ROOT}"
    [[ ! -e "${root}/docker-calls" ]] || { print -r -- "the key sync ran: docker $(<"${root}/docker-calls")"; return 1; }
}

# The Proof of Life, Lifecycle Step 1 (vde init), expects the image step in the output, so a student sees it during install (#974).
# The text it expects must be text that vde init really prints.
typeset -g POL_FEATURE="tests/features/core-infrastructure/proof-of-life-the-contract.feature"
pol_step1_expected_image_step() {
    awk '/Scenario: Lifecycle Step 1/{in1=1; next} /Scenario:/{in1=0} in1' "${VDE_ROOT_REAL}/${POL_FEATURE}" \
        | sed -n 's/.*the output should contain "\(Building foundational vde-base image\)".*/\1/p'
}
check_pol_expects_the_image_step() {
    local step; step="$(pol_step1_expected_image_step)"
    [[ -n "${step}" ]] || { print -r -- "Lifecycle Step 1 does not expect the image step in the output"; return 1; }
}
check_pol_image_step_is_what_init_prints() {
    local step; step="$(pol_step1_expected_image_step)"
    [[ -n "${step}" ]] || { print -r -- "Lifecycle Step 1 expects no image step"; return 1; }
    grep -qF -- "${step}" "${VDE_ROOT_REAL}/bin/vde-init" || { print -r -- "bin/vde-init never prints: ${step}"; return 1; }
}

check_announces_the_sync() {
    run_init_ssh 0 0; local root="${RUN_ROOT}"
    grep -q "Syncing SSH keys" "${root}/out.txt" || { print -r -- "the step does not say it is syncing keys: $(<"${root}/out.txt")"; return 1; }
}
check_shows_the_sync_output() {
    run_init_ssh 0 0; local root="${RUN_ROOT}"
    grep -q "STUB-SYNC-OUTPUT" "${root}/out.txt" || { print -r -- "sync output was discarded; saw: $(<"${root}/out.txt")"; return 1; }
}
check_failure_is_an_error() {
    run_init_ssh 0 3; local root="${RUN_ROOT}"
    [[ "$(<"${root}/rc.txt")" != 0 ]] || { print -r -- "init step returned 0 although the sync failed"; return 1; }
    grep -q "SSH key sync failed" "${root}/err.txt" || { print -r -- "no error naming the failed sync; saw: $(<"${root}/err.txt")"; return 1; }
}
check_quiet_failure_still_reported() {
    run_init_ssh 1 3; local root="${RUN_ROOT}"
    [[ "$(<"${root}/rc.txt")" != 0 ]] || { print -r -- "quiet mode returned 0 although the sync failed"; return 1; }
    grep -q "SSH key sync failed" "${root}/err.txt" || { print -r -- "quiet mode hid the failure; saw: $(<"${root}/err.txt")"; return 1; }
}
check_quiet_success_prints_nothing() {
    run_init_ssh 1 0; local root="${RUN_ROOT}"
    [[ ! -s "${root}/out.txt" ]] || { print -r -- "quiet mode printed: $(<"${root}/out.txt")"; return 1; }
}

main() {
    feature "vde init tells you what it is doing while it primes SSH"
    scenario "The key sync is never silent"
    it "The step says it is syncing the SSH keys" check_announces_the_sync
    it "The output of the sync is shown" check_shows_the_sync_output
    scenario "A failed sync is an error with a reason"
    it "A failed sync stops init with an error that names the sync" check_failure_is_an_error
    it "Quiet mode still reports a failed sync" check_quiet_failure_still_reported
    scenario "Quiet mode stays quiet when all is well"
    it "A successful sync prints nothing in quiet mode" check_quiet_success_prints_nothing
    scenario "A key sync hands the key over and leaves the image alone"
    it "The public key is copied into the build context" check_key_sync_copies_the_key
    it "The sync does not rebuild the image" check_key_sync_does_not_rebuild_the_image
    it "The sync does not call docker" check_key_sync_never_calls_docker
    scenario "The Proof of Life shows the student the image step during install"
    it "Lifecycle Step 1 (vde init) expects the image step in its output" check_pol_expects_the_image_step
    it "The image step the Proof of Life expects is the one vde init prints" check_pol_image_step_is_what_init_prints
    spec_summary
    local -i rc=$?
    rm -rf "${HARNESS_TMP}"
    return ${rc}
}
main
exit $?
