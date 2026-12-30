#!/usr/bin/env zsh
# @armor (Engine Core)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# How `vde add` hands out an alias and an SSH port (#671, items 1, 6 and 7 of #538).
#
# The race (the proof that the lock move works): the suite itself holds the registry's global lock, starts two real
# `bin/add-vm-type` processes that claim the same alias, waits until both stand in the lock's queue, then lets go. Both
# have then passed every check made outside the lock before either one writes, so only a check made inside the lock can
# stop the second. The processes run in a fixture copy of the repository under bin/vde-sandbox; nothing real is touched.
#
# The port allocator runs the real lib/vde-docker from the same fixture, with `docker` replaced by a stub on PATH that
# records each probe and fails the ports named in DOCKER_FAIL_PORTS.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g HARNESS_TMP; HARNESS_TMP="$(mktemp -d "${TMPDIR:-/tmp}/vde-add-alloc.XXXXXX")"
typeset -g FX=""            # the current fixture root
typeset -gi RC_A=0 RC_B=0   # the exit statuses of the two racing processes
typeset -g ALLOCATED=""     # the port the allocator printed

# make_fixture: a copy of the parts of the repository that `vde add` and the allocator read, with a stub docker.
make_fixture() {
    FX="${HARNESS_TMP}/fx.${RANDOM}"
    mkdir -p "${FX}/home" "${FX}/stub" "${FX}/.locks"
    cp -R "${ROOT}/bin" "${ROOT}/lib" "${ROOT}/data" "${ROOT}/configs" "${ROOT}/scripts" "${FX}/"
    cat > "${FX}/stub/docker" <<'STUB'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
# Records every call; `run -p PORT:22` fails for each port in DOCKER_FAIL_PORTS and notes whether the owner pid was
# already written into the port's lock when the probe ran.
print -r -- "docker $*" >> "${STUB_LOG}"
if [[ "$1" == run ]]; then
    typeset arg port=""
    for arg in "$@"; do [[ "${arg}" == [0-9]*:* ]] && port="${arg%%:*}"; done
    if [[ -f "${VDE_CACHE_DIR}/port-registry/port-${port}.lock/pid" ]]; then
        print -r -- "owner-recorded ${port}" >> "${STUB_LOG}"
    else
        print -r -- "owner-missing ${port}" >> "${STUB_LOG}"
    fi
    [[ " ${DOCKER_FAIL_PORTS} " == *" ${port} "* ]] && exit 1
fi
exit 0
STUB
    chmod +x "${FX}/stub/docker"
    : > "${FX}/stub.log"
}

# sandboxed_zsh ARGS...: run zsh inside the fixture sandbox with a clean environment.
sandboxed_zsh() {
    "${ROOT}/bin/vde-sandbox" --work "${FX}" -- env -i HOME="${FX}/home" PATH="${FX}/stub:/usr/local/bin:/usr/bin:/bin" \
        VDE_SSH_DIR="${FX}/home/.ssh/vde" STUB_LOG="${FX}/stub.log" DOCKER_FAIL_PORTS="${DOCKER_FAIL_PORTS:-}" \
        VDE_CACHE_DIR="${FX}/.cache" VDE_PORT_LOCK_GRACE=60 TMPDIR="${FX}" zsh "$@"
}

# prewarm_fixture: load the registry once, so the cache exists. Without it every process takes the global lock while it
# loads the cache, and a process waiting there has not yet reached the add's own checks or its own lock claim.
prewarm_fixture() {
    sandboxed_zsh -c "export VDE_ROOT_DIR='${FX}'; source '${FX}/lib/vm-common'; load_vm_types" > "${FX}/prewarm.log" 2>&1
}

# wait_until_queued LOG...: wait until every named process has printed the line that follows its checks and precedes its
# own claim of the global lock, and that many tickets stand in the lock's queue. The processes are then all blocked at the
# lock, each past everything an add does before it. Polls with a deadline; it never sleeps a fixed time.
wait_until_queued() {
    local queue="${FX}/.locks/global-config.lock.queue" log i ready
    zmodload zsh/zselect
    for (( i = 0; i < 1500; i++ )); do
        ready=1
        for log in "$@"; do grep -qs "Updating Pure Beskar registry" "${log}" || ready=0; done
        (( ready )) && (( $(ls -1 "${queue}" 2>/dev/null | wc -l) >= $# )) && return 0
        zselect -t 2
    done
    print -r -- "the processes never all stood at the lock: $(ls -1 "${queue}" 2>/dev/null | wc -l) tickets, logs: $(cat "$@" 2>/dev/null | tail -5)"
    return 1
}

# hold_global_lock: take the lock the way claim_lock does, so the processes started next must queue behind us.
hold_global_lock() {
    local lock="${FX}/.locks/global-config.lock"
    mkdir "${lock}" && print -r -- "$$:0:${EPOCHSECONDS:-$(date +%s)}" > "${lock}/pid"
}

release_global_lock() { rm -rf "${FX}/.locks/global-config.lock"; }

# add_in_fixture LOGFILE NAME PORT ALIAS: start one real `vde add` in the background (a plain job, not a subshell).
typeset -gi LAST_PID=0
add_in_fixture() {
    sandboxed_zsh "${FX}/bin/add-vm-type" --quiet --ssh-port "$3" "$2" "true" "$4" > "$1" 2>&1 &
    LAST_PID=$!
}

alias_rows() { awk -F'|' -v want="$1" '/^(lang|service)\|/ { n = split($3, a, ","); for (i = 1; i <= n; i++) if (a[i] == want) { c++; break } } END { print c + 0 }' "${FX}/data/vm-types.conf"; }

# ---- the race -------------------------------------------------------------------------------------------------------

typeset -g RACE_DONE=0
run_alias_race() {
    (( RACE_DONE )) && return 0
    make_fixture
    prewarm_fixture
    hold_global_lock || { print -r -- "could not hold the lock"; return 1; }
    local -i pid_a pid_b
    add_in_fixture "${FX}/a.log" racea 2391 racealias; pid_a=${LAST_PID}
    add_in_fixture "${FX}/b.log" raceb 2392 racealias; pid_b=${LAST_PID}
    wait_until_queued "${FX}/a.log" "${FX}/b.log" || { release_global_lock; kill ${pid_a} ${pid_b} 2>/dev/null; return 1; }
    release_global_lock
    wait ${pid_a}; RC_A=$?
    wait ${pid_b}; RC_B=$?
    RACE_DONE=1
}

# committed LOG: did the add get past the registry write? (The exit status is no judge: the fixture has no Docker, so the
# later configuration step fails for the winner too.)
committed() { grep -q "Registry updated and port committed" "$1" 2>/dev/null; }

check_one_of_two_adds_wins() {
    run_alias_race || return 1
    local -i wins=0
    committed "${FX}/a.log" && (( wins++ ))
    committed "${FX}/b.log" && (( wins++ ))
    (( wins == 1 )) || { print -r -- "${wins} of 2 processes committed to the registry, expected exactly 1 (exit ${RC_A} and ${RC_B})"; return 1; }
}
check_alias_is_in_the_registry_once() {
    run_alias_race || return 1
    local -i rows; rows=$(alias_rows racealias)
    (( rows == 1 )) || { print -r -- "the registry holds ${rows} rows claiming 'racealias', expected 1"; return 1; }
}
check_the_loser_names_the_alias() {
    run_alias_race || return 1
    grep -qs "Alias 'racealias' is already claimed" "${FX}/a.log" "${FX}/b.log" \
        || { print -r -- "neither process reported the claimed alias"; return 1; }
}

typeset -g BAK_DONE=0
run_backup_after_lock() {
    (( BAK_DONE )) && return 0
    make_fixture
    prewarm_fixture
    hold_global_lock || return 1
    add_in_fixture "${FX}/c.log" bakcheck 2393 bakalias
    local -i pid=${LAST_PID}
    wait_until_queued "${FX}/c.log" || { release_global_lock; kill ${pid} 2>/dev/null; return 1; }
    # The holder writes the registry while the process waits, as a concurrent `vde add` would.
    print -r -- 'lang|vde-prior|prioralias|Prior|-|zsh /vde/scripts/setup/prior-init.zsh|-|2394' >> "${FX}/data/vm-types.conf"
    release_global_lock
    wait ${pid}; RC_A=$?
    BAK_DONE=1
}
check_backup_holds_what_the_last_holder_wrote() {
    run_backup_after_lock || return 1
    committed "${FX}/c.log" || { print -r -- "the add never reached the registry write: $(<"${FX}/c.log")"; return 1; }
    grep -q "vde-prior" "${FX}/data/vm-types.conf.bak" \
        || { print -r -- "the .bak snapshot was taken before the lock: it lacks the row the previous holder wrote"; return 1; }
}

# ---- the port allocator ---------------------------------------------------------------------------------------------

# DRIVER_PRELUDE: zsh run inside the sandbox just before the allocator. A live owner has to be a process of the sandbox's
# own pid namespace (the host's pids are not visible there), so the live-owner check makes its lock from in there.
typeset -g DRIVER_PRELUDE=""

# allocate FIRST LAST [FUNCTION]: run the real allocator in the fixture (find_available_ssh_port unless FUNCTION names
# another); the port it printed lands in ALLOCATED.
allocate() {
    cat > "${FX}/driver.zsh" <<DRIVER
typeset _ZSH_PURE=\${(%):-%x}
export VDE_ROOT_DIR="${FX}"
source "${FX}/lib/vm-common"
source "${FX}/lib/vde-docker"
${DRIVER_PRELUDE:-:}
print -r -- "\$(${3:-find_available_ssh_port} $1 $2 2>/dev/null)"
DRIVER
    ALLOCATED="$(sandboxed_zsh "${FX}/driver.zsh" 2>"${FX}/driver.err" | tail -1)"
}

port_fixture() {
    make_fixture
    mkdir -p "${FX}/.cache/port-registry"
    # Free of rows in the window the tests use.
    DOCKER_FAIL_PORTS=""
}

old_dir() { mkdir -p "$1" && touch -d "10 minutes ago" "$1"; }
registry_lock() { print -r -- "${FX}/.cache/port-registry/port-$1.lock"; }

check_failed_probe_gives_the_lock_back() {
    port_fixture; DOCKER_FAIL_PORTS="2380"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2381 ]] || { print -r -- "expected port 2381, got '${ALLOCATED}': $(<"${FX}/driver.err")"; return 1; }
    [[ ! -e "$(registry_lock 2380)" ]] || { print -r -- "the lock of the port whose probe failed was kept: $(ls -A "$(registry_lock 2380)")"; return 1; }
}
check_registry_is_read_before_any_probe() {
    port_fixture
    print -r -- 'lang|vde-taken|taken|Taken|-|zsh /vde/scripts/setup/taken-init.zsh|-|2380' >> "${FX}/data/vm-types.conf"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2381 ]] || { print -r -- "expected port 2381, got '${ALLOCATED}'"; return 1; }
    ! grep -q "vde-port-probe-2380" "${FX}/stub.log" || { print -r -- "a registered port was probed with docker"; return 1; }
    [[ ! -e "$(registry_lock 2380)" ]] || { print -r -- "a registered port got a lock directory"; return 1; }
}
check_owner_is_recorded_before_the_probe() {
    port_fixture
    allocate 2380 2384
    grep -q "^owner-recorded 2380" "${FX}/stub.log" || { print -r -- "the owner pid was not in the lock when the probe ran: $(grep owner "${FX}/stub.log")"; return 1; }
}
check_ownerless_old_lock_is_reclaimed() {
    port_fixture; old_dir "$(registry_lock 2380)"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2380 ]] || { print -r -- "the owner-less old lock was not reclaimed: allocated '${ALLOCATED}'"; return 1; }
}
check_live_owner_keeps_its_lock() {
    port_fixture
    DRIVER_PRELUDE="mkdir -p '$(registry_lock 2380)' && print -r -- \$\$ > '$(registry_lock 2380)/pid' && touch -d '10 minutes ago' '$(registry_lock 2380)'"
    allocate 2380 2384
    DRIVER_PRELUDE=""
    [[ "${ALLOCATED}" == 2381 && -d "$(registry_lock 2380)" ]] || { print -r -- "a lock with a live owner was reclaimed (allocated '${ALLOCATED}')"; return 1; }
}
check_registered_name_keeps_its_lock() {
    port_fixture; old_dir "$(registry_lock 2380)"; print -r -- "somevm" > "$(registry_lock 2380)/vm_name"; touch -d "10 minutes ago" "$(registry_lock 2380)"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2381 && -d "$(registry_lock 2380)" ]] || { print -r -- "a lock that names its VM was reclaimed (allocated '${ALLOCATED}')"; return 1; }
}
check_recorded_port_keeps_its_lock() {
    port_fixture; old_dir "$(registry_lock 2380)"; print -r -- "2380" > "${FX}/.cache/port-registry/somevm.port"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2381 && -d "$(registry_lock 2380)" ]] || { print -r -- "a lock with a .port record was reclaimed (allocated '${ALLOCATED}')"; return 1; }
}
check_young_ownerless_lock_is_left_alone() {
    port_fixture; mkdir -p "$(registry_lock 2380)"
    allocate 2380 2384
    [[ "${ALLOCATED}" == 2381 && -d "$(registry_lock 2380)" ]] || { print -r -- "a lock younger than the grace period was reclaimed (allocated '${ALLOCATED}')"; return 1; }
}

# The older allocator name (lib/vm-common) must be the same allocator, not a second copy with its own leak.
check_older_allocator_gives_the_lock_back() {
    port_fixture; DOCKER_FAIL_PORTS="2380"
    allocate 2380 2384 find_available_port
    [[ "${ALLOCATED}" == 2381 ]] || { print -r -- "expected port 2381, got '${ALLOCATED}': $(<"${FX}/driver.err")"; return 1; }
    [[ ! -e "$(registry_lock 2380)" ]] || { print -r -- "the older allocator kept the lock of a failed port: $(ls -A "$(registry_lock 2380)")"; return 1; }
}
check_older_allocator_reads_the_registry_first() {
    port_fixture
    print -r -- 'lang|vde-taken|taken|Taken|-|zsh /vde/scripts/setup/taken-init.zsh|-|2380' >> "${FX}/data/vm-types.conf"
    allocate 2380 2384 find_available_port
    [[ "${ALLOCATED}" == 2381 ]] || { print -r -- "expected port 2381, got '${ALLOCATED}'"; return 1; }
    ! grep -q "2380" "${FX}/stub.log" || { print -r -- "the older allocator probed a registered port"; return 1; }
}

# expect SENTENCE CHECK: run CHECK in this shell (no subshell, so the suite's scratch is kept) and report SENTENCE.
expect() {
    local sentence="$1" out="${HARNESS_TMP}/out.${RANDOM}"
    shift
    if "$@" > "${out}" 2>&1; then
        test_pass "${sentence}"
    else
        test_fail "${sentence}" "$(<"${out}")"
    fi
}

main() {
    feature "vde add hands out an alias and an SSH port safely"

    scenario "Two adds that claim the same alias cannot both win"
    expect "Exactly one of two simultaneous adds succeeds" check_one_of_two_adds_wins
    expect "The registry holds the alias once" check_alias_is_in_the_registry_once
    expect "The add that lost says which alias was already claimed" check_the_loser_names_the_alias

    scenario "The registry backup is taken inside the lock"
    expect "The backup holds what the previous lock holder wrote" check_backup_holds_what_the_last_holder_wrote

    scenario "A port that fails its probe is given back"
    expect "The lock of a port whose probe failed is removed" check_failed_probe_gives_the_lock_back

    scenario "A port in the registry is never probed or locked"
    expect "The registry is read before any lock or probe" check_registry_is_read_before_any_probe

    scenario "A lock always names its owner"
    expect "The owner pid is in the lock before the probe starts" check_owner_is_recorded_before_the_probe

    scenario "Only a lock nobody owns is reclaimed"
    expect "An old lock with no owner, no name and no record is reclaimed" check_ownerless_old_lock_is_reclaimed
    expect "A lock whose owner is alive is kept" check_live_owner_keeps_its_lock
    expect "A lock that names its VM is kept" check_registered_name_keeps_its_lock
    expect "A lock with a port record is kept" check_recorded_port_keeps_its_lock
    expect "A lock younger than the grace period is kept" check_young_ownerless_lock_is_left_alone

    scenario "The older allocator name is the same allocator"
    expect "A failed probe gives the lock back there too" check_older_allocator_gives_the_lock_back
    expect "The registry is read before any probe there too" check_older_allocator_reads_the_registry_first

    spec_summary
    local -i rc=$?
    rm -rf "${HARNESS_TMP}"
    return ${rc}
}
main
exit $?
