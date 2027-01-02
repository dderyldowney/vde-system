#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# =============================================================================
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# docker-test-utils.zsh — Shared Docker test lifecycle utilities
#
# Provides: Docker detection, container cleanup, readiness polling,
#           SSH agent tracking, and orphan process cleanup.
#
# Usage:
#   source "${PROJECT_ROOT}/tests/lib/docker-test-utils.zsh"
#   docker_test_setup  # call once at top of test file
#   # ... tests ...
#   docker_test_teardown  # called automatically via EXIT trap
# =============================================================================

# Guard against double-sourcing
[[ "${_VDE_DOCKER_TEST_UTILS_LOADED:-}" == "1" ]] && return 0
_VDE_DOCKER_TEST_UTILS_LOADED=1

# This file's own path. _ZSH_PURE above is reassigned by every library that uses
# the same pattern, so it cannot be trusted once other files are sourced.
typeset _DOCKER_TEST_UTILS_FILE=${(%):-%x}

# Tracked state for teardown
typeset _DOCKER_TEST_AGENT_PID=""
typeset _DOCKER_TEST_AGENT_SOCK=""
typeset _DOCKER_TEST_AGENT_STARTED=0                # 1 only for an agent this run started itself
typeset -a _DOCKER_TEST_VMS=()                      # VMs created during this test run
typeset _DOCKER_TEST_SETUP_CALLED=0

# =============================================================================
# DOCKER AVAILABILITY
# =============================================================================

# check_docker_available
# Returns 0 if Docker daemon is running and accessible, 1 otherwise.
# Prints a clear message so callers know why tests were skipped.
check_docker_available() {
    if ! command -v docker >/dev/null 2>&1; then
        echo "[DOCKER] SKIP: docker binary not found in PATH" >&2
        return 1
    fi
    if ! docker info >/dev/null 2>&1; then
        echo "[DOCKER] SKIP: Docker daemon not running or not accessible (try: docker info)" >&2
        return 1
    fi
    echo "[DOCKER] Docker is available: $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo 'unknown version')"
    return 0
}

# =============================================================================
# ORPHAN PROCESS CLEANUP
# =============================================================================

# _docker_test_ssh_cleanup
# The single, preservation-aware ssh-agent sweep. Delegates to
# `bin/ssh-setup cleanup`, which only touches the caller's own bare agents and
# preserves the VDE shared agent (agent_env), the agent in the current
# environment, and session/service agents (e.g. the desktop session agent).
# Never decide on PPID == 1 alone: `ssh-agent -s` daemonizes, so the shared
# VDE agent has PPID 1 too.
_docker_test_ssh_cleanup() {
    # First candidate root that really contains bin/ssh-setup. The last one is the
    # repo this library lives in (tests/lib/ -> root), so it never depends on the cwd.
    local root="" candidate
    for candidate in "${VDE_ROOT_DIR:-}" "${PROJECT_ROOT:-}" "${_DOCKER_TEST_UTILS_FILE:A:h:h:h}"; do
        if [[ -n "${candidate}" && -f "${candidate}/bin/ssh-setup" ]]; then
            root="${candidate}"
            break
        fi
    done
    if [[ -z "${root}" ]]; then
        echo "[CLEANUP] bin/ssh-setup not found; skipping ssh-agent cleanup"
        return 0
    fi
    local output rc=0
    # VDE_SSH_DIR is passed explicitly: it may be an unexported shell variable here
    output=$(VDE_ORCHESTRATED=1 VDE_SSH_DIR="${VDE_SSH_DIR:-}" zsh "${root}/bin/ssh-setup" cleanup 2>&1) || rc=$?
    # The escape character is put in a variable first: $'\e' is not expanded inside
    # double quotes, and a literal ESC makes this work with GNU and BSD sed alike.
    # Drop only known noise, so any unexpected message from ssh-setup still shows.
    local esc=$'\e'
    print -r -- "${output}" \
        | sed "s/${esc}\[[0-9;]*m//g" \
        | grep -v -E '^[[:space:]]*$|VM types loaded|^Cleaning up transient' \
        | sed 's/^/[CLEANUP] /' || true
    if (( rc != 0 )); then
        echo "[CLEANUP] WARNING: ssh-setup cleanup exited ${rc}; ssh-agent cleanup may be incomplete" >&2
    fi
    return 0
}

# kill_orphan_ssh_agents
# Kills orphaned/transient ssh-agents; never the shared or session agents.
kill_orphan_ssh_agents() {
    _docker_test_ssh_cleanup
}

# kill_all_transient_ssh_agents
# Cleanup when orphaned agents accumulate. Deliberately the same safe sweep as
# kill_orphan_ssh_agents: it no longer kills session/desktop agents, which was
# the hazard. It also no longer prints its old "Killed N, preserved M" summary.
kill_all_transient_ssh_agents() {
    _docker_test_ssh_cleanup
}

# kill_orphan_test_sessions
# Kills zsh processes running vde test scripts that have been running > 10 min.
# Prevents accumulation of stuck/disconnected test sessions.
kill_orphan_test_sessions() {
    local killed=0
    local cutoff_seconds=600   # 10 minutes
    local now
    now=$(date +%s)

    while IFS= read -r pid; do
        [[ -z "${pid}" ]] && continue
        # Skip our own PID and this script's parent
        [[ "${pid}" == "${$}" || "${pid}" == "${PPID}" ]] && continue

        # Get process start time
        local etime
        etime=$(ps -o etime= -p "${pid}" 2>/dev/null)
        etime="${etime// /}" # ZSH-native removal of spaces
        [[ -z "${etime}" ]] && continue

        # Parse etime format: [[dd-]hh:]mm:ss using ZSH-native pattern matching
        local seconds=0
        if [[ "${etime}" == [0-9]#-[0-9][0-9]:[0-9][0-9]:[0-9][0-9] ]]; then
            # Format: dd-hh:mm:ss
            local days="${etime%%-*}"
            local rest="${etime#*-}"
            local hours="${rest%%:*}"
            rest="${rest#*:}"
            local mins="${rest%%:*}"
            local secs="${rest#*:}"
            seconds=$(( days * 86400 + hours * 3600 + mins * 60 + secs ))
        elif [[ "${etime}" == [0-9]#:[0-9][0-9]:[0-9][0-9] ]]; then
            # Format: hh:mm:ss
            local hours="${etime%%:*}"
            local rest="${etime#*:}"
            local mins="${rest%%:*}"
            local secs="${rest#*:}"
            seconds=$(( hours * 3600 + mins * 60 + secs ))
        elif [[ "${etime}" == [0-9]#:[0-9][0-9] ]]; then
            # Format: mm:ss
            local mins="${etime%%:*}"
            local secs="${etime#*:}"
            seconds=$(( mins * 60 + secs ))
        fi

        if [[ ${seconds} -gt ${cutoff_seconds} ]]; then
            local cmd
            cmd=$(ps -o args= -p "${pid}" 2>/dev/null | head -c 80)
            echo "[CLEANUP] Killing stale test session PID ${pid} (${seconds}s old): ${cmd}"
            kill -TERM "${pid}" 2>/dev/null && ((killed++))
        fi
    done < <(pgrep -f "vde.*test|test.*vde" 2>/dev/null)

    [[ ${killed} -gt 0 ]] && echo "[CLEANUP] Killed ${killed} stale test session(s)"
    return 0
}

# =============================================================================
# CONTAINER CLEANUP
# =============================================================================

# cleanup_vde_containers [--images]
# Stops and removes all running vde-* containers.
# Pass --images to also remove vde-* Docker images.
cleanup_vde_containers() {
    local remove_images=0
    [[ "${1:-}" == "--images" ]] && remove_images=1

    echo "[CLEANUP] Stopping all vde-* containers..."
    local containers
    containers=$(docker ps -a --filter "name=vde-" --format "{{.Names}}" 2>/dev/null)

    if [[ -z "${containers}" ]]; then
        echo "[CLEANUP] No vde-* containers found"
    else
        echo "${containers}" | while IFS= read -r c; do
            [[ -z "${c}" ]] && continue
            echo "[CLEANUP]   Stopping: ${c}"
            docker stop "${c}" >/dev/null 2>&1 || true
            docker rm -f "${c}" >/dev/null 2>&1 || true
        done
    fi

    if [[ ${remove_images} -eq 1 ]]; then
        echo "[CLEANUP] Removing vde-* images..."
        docker images --filter "reference=vde-*" --format "{{.Repository}}:{{.Tag}}" 2>/dev/null \
            | while IFS= read -r img; do
                [[ -z "${img}" ]] && continue
                echo "[CLEANUP]   Removing image: ${img}"
                docker rmi -f "${img}" >/dev/null 2>&1 || true
            done
    fi

    # Remove any dangling state files left by the test VMs
    local state_dir="${VDE_ROOT_DIR:-$(pwd)}/.docker-state"
    if [[ -d "${state_dir}" ]]; then
        echo "[CLEANUP] Clearing .docker-state/"
        rm -f "${state_dir}"/vde-*.json 2>/dev/null || true
    fi

    echo "[CLEANUP] Done"
}

# cleanup_test_vm <vm_name>
# Stop and remove a single VM's container. Used in per-VM test teardown.
cleanup_test_vm() {
    local vm="${1}"
    [[ -z "${vm}" ]] && return 0
    local container="vde-${vm##vde-}"   # normalize: strip leading vde- if present
    echo "[CLEANUP] Stopping test VM: ${container}"
    docker stop "${container}" >/dev/null 2>&1 || true
    docker rm -f "${container}" >/dev/null 2>&1 || true
}

# =============================================================================
# CONTAINER READINESS POLLING
# =============================================================================

# wait_for_container_ready <vm_name> [timeout_seconds]
# Polls until the container is in 'running' state or timeout expires.
# Docker healthcheck status is also checked if configured.
# Returns 0 on success, 1 on timeout.
wait_for_container_ready() {
    local vm_name="${1}"
    local timeout="${2:-120}"    # default 2 minutes
    local interval=5
    local elapsed=0
    local container="vde-${vm_name##vde-}"

    echo "[WAIT] Waiting for ${container} to be ready (timeout: ${timeout}s)..."

    while [[ ${elapsed} -lt ${timeout} ]]; do
        local container_state
        container_state=$(docker inspect -f '{{.State.Status}}' "${container}" 2>/dev/null)

        if [[ "${container_state}" == "running" ]]; then
            # Also check healthcheck if it exists
            local health
            health=$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "${container}" 2>/dev/null)
            if [[ "${health}" == "none" || "${health}" == "healthy" ]]; then
                echo "[WAIT] ${container} is ready after ${elapsed}s (health: ${health})"
                return 0
            elif [[ "${health}" == "unhealthy" ]]; then
                echo "[WAIT] ${container} is unhealthy after ${elapsed}s" >&2
                return 1
            fi
            # still starting: wait
        elif [[ "${container_state}" == "exited" || "${container_state}" == "dead" ]]; then
            echo "[WAIT] ${container} exited unexpectedly (status: ${container_state})" >&2
            docker logs "${container}" 2>&1 | tail -20 >&2
            return 1
        fi

        printf "[WAIT] %ds: %s (status=%s, health=%s)\n" \
            "${elapsed}" "${container}" "${container_state:-not_found}" "${health:-?}"
        # High-precision sub-second wait via zselect (Rule 23)
        zmodload zsh/zselect 2>/dev/null && zselect -t $((interval * 100))
        elapsed=$((elapsed + interval))
    done

    echo "[WAIT] TIMEOUT: ${container} not ready after ${timeout}s" >&2
    docker logs "${container}" 2>&1 | tail -20 >&2
    return 1
}

# =============================================================================
# LIFECYCLE HOOKS
# =============================================================================

# docker_test_setup [vm_name...]
# Call at the top of a Docker test file:
#   1. Kills orphaned ssh-agents and stale test sessions
#   2. Checks Docker is available (exits 0 with SKIP message if not)
#   3. Cleans up any leftover vde-* containers
#   4. Starts a fresh ssh-agent tracked for teardown
#   5. Installs EXIT/INT/TERM traps to guarantee cleanup
docker_test_setup() {
    _DOCKER_TEST_VMS=("${@}")
    _DOCKER_TEST_SETUP_CALLED=1

    echo ""
    echo "============================================================"
    echo " VDE Docker Test Setup"
    echo "============================================================"

    # Kill stale sessions and orphaned agents first
    kill_orphan_test_sessions
    kill_orphan_ssh_agents

    # Check Docker
    if ! check_docker_available; then
        echo "[DOCKER] Skipping Docker tests — daemon not available"
        exit 0
    fi

    # Pre-test cleanup
    cleanup_vde_containers

    # A previous setup in this shell that was never torn down may have started a
    # fallback agent. Only the fallback path sets the flag, so that agent is ours:
    # kill it rather than leak it, then forget it so a stale "started" flag can
    # never make teardown kill an agent this run merely adopted.
    if [[ "${_DOCKER_TEST_AGENT_STARTED}" == "1" && -n "${_DOCKER_TEST_AGENT_PID}" ]]; then
        kill "${_DOCKER_TEST_AGENT_PID}" 2>/dev/null || true
        # Do not leave the environment pointing at the agent we just killed
        if [[ "${SSH_AGENT_PID:-}" == "${_DOCKER_TEST_AGENT_PID}" ]]; then
            unset SSH_AUTH_SOCK SSH_AGENT_PID
        fi
    fi
    _DOCKER_TEST_AGENT_PID=""
    _DOCKER_TEST_AGENT_SOCK=""
    _DOCKER_TEST_AGENT_STARTED=0

    # Use the centralized VDE SSH agent management (isolated to ~/.ssh/vde/agent_env)
    # This ensures we reuse the same agent across all tests in a suite run
    if [[ -f "${VDE_ROOT_DIR:-$(pwd)}/lib/vde-ssh" ]]; then
        source "${VDE_ROOT_DIR:-$(pwd)}/lib/vde-ssh"
        if ensure_ssh_agent; then
            _DOCKER_TEST_AGENT_PID="${SSH_AGENT_PID:-}"
            _DOCKER_TEST_AGENT_SOCK="${SSH_AUTH_SOCK:-}"
            echo "[SETUP] Using VDE isolated ssh-agent (PID: ${_DOCKER_TEST_AGENT_PID})"
        else
            echo "[SETUP] ERROR: Failed to start/find VDE ssh-agent" >&2
            return 1
        fi
    else
        # Fallback to manual if library not found
        local agent_output
        agent_output=$(ssh-agent -s 2>/dev/null)
        if [[ -n "${agent_output}" ]]; then
            eval "${agent_output}" >/dev/null 2>&1
            _DOCKER_TEST_AGENT_PID="${SSH_AGENT_PID:-}"
            _DOCKER_TEST_AGENT_SOCK="${SSH_AUTH_SOCK:-}"
            _DOCKER_TEST_AGENT_STARTED=1
            echo "[SETUP] Started fallback ssh-agent PID: ${_DOCKER_TEST_AGENT_PID}"
        fi
    fi

    # Install teardown trap
    trap 'docker_test_teardown' EXIT INT TERM

    echo "[SETUP] Docker test environment ready"
    echo "============================================================"
    echo ""
}

# docker_test_teardown
# Called automatically via trap. Cleans up containers, kills SSH agent,
# and prints a final summary line.
docker_test_teardown() {
    echo ""
    echo "============================================================"
    echo " VDE Docker Test Teardown"
    echo "============================================================"

    # Stop any VMs that were registered
    for vm in "${_DOCKER_TEST_VMS[@]}"; do
        cleanup_test_vm "${vm}"
    done
# Full container sweep for safety
cleanup_vde_containers

# Kill the SSH agent only if this run started it itself (manual fallback path).
# An agent adopted through ensure_ssh_agent is the VDE shared agent from
# agent_env (it never uses the caller's session agent) and is never ours to kill.
# Deciding by what this run started, rather than by comparing PIDs with
# agent_env, stays correct even if agent_env is rewritten or loses its PID line.
if [[ "${_DOCKER_TEST_AGENT_STARTED}" == "1" ]] && [[ -n "${_DOCKER_TEST_AGENT_PID}" ]]; then
    echo "[TEARDOWN] Killing fallback ssh-agent (PID ${_DOCKER_TEST_AGENT_PID})"
    kill "${_DOCKER_TEST_AGENT_PID}" 2>/dev/null || true
    [[ -S "${_DOCKER_TEST_AGENT_SOCK}" ]] && rm -f "${_DOCKER_TEST_AGENT_SOCK}" 2>/dev/null
    # Do not leave the shell pointing at the agent we just killed
    if [[ "${SSH_AGENT_PID:-}" == "${_DOCKER_TEST_AGENT_PID}" ]]; then
        unset SSH_AUTH_SOCK SSH_AGENT_PID
    fi
elif [[ -n "${_DOCKER_TEST_AGENT_PID}" ]]; then
    echo "[TEARDOWN] Preserving adopted ssh-agent (PID ${_DOCKER_TEST_AGENT_PID})"
fi

_DOCKER_TEST_AGENT_PID=""
_DOCKER_TEST_AGENT_SOCK=""
_DOCKER_TEST_AGENT_STARTED=0

# Kill any remaining test artifacts
kill_orphan_test_sessions


    echo "[TEARDOWN] Cleanup complete"
    echo "============================================================"
    echo ""
}
