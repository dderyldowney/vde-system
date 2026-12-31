#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# githooks/gate-tree.zsh - certifies one tree for the pre-push gate (Signet #770).
#
# Usage: zsh githooks/gate-tree.zsh fast|full
# Run with cwd = the tree to certify (the pre-push gate uses a throwaway worktree). Everything checked
# is read from that tree; VDE_ROOT_DIR is the top level of the tree in cwd.
# The gate's own libraries (lib/vde-test-env, lib/vde-gate-commits) come from the tree that holds this
# script; everything else (audit, Gospel Audit, runner, unit suites, the Proof of Life feature) is the
# commit's own.
#
# Tiers (each first checks that every mutation catalogue still applies: bin/vde-mutate.zsh --check, about a second):
#   fast  Sovereign Audit, Gospel Audit, then the unit suites this commit adds or changes, run exactly as
#         the Sovereign runner lists them (its exclusion list applies; a suite that uses docker uses it as
#         its own test does). It never runs the full suite, the Proof of Life or the Spoke smoke matrix.
#   full  Sovereign Audit, Sovereign suite, Proof of Life, Gospel Audit.
#
# Exit codes: 0 pass, 1 audit, 3 suite, 7 vde-base build, 2 Proof of Life, 5 Gospel, 8 mutation catalogues,
# 4 could not run, 6 full tier over FULL_TIER_BUDGET_SECONDS.
typeset _ZSH_PURE=${(%):-%x}

# Timing (Signet #774): every run is timed. Each step announces itself with a wall-clock time and, when it
# ends (pass or fail), prints "[gate] <step> finished in <n>.<d>s"; the tier ends with
# "[gate] <tier> tier finished in <n>.<d>s". Durations are differences of vde_test_now (a float, monotonic
# where /proc/uptime exists); the wall-clock time of day comes from EPOCHSECONDS.
#
# History (Signet #837): every timed step also appends one JSON line to the gate history (lib/vde-gate-history,
# written by vde_gate_history_note; the file is set by VDE_GATE_HISTORY_FILE). A line holds the run id, the
# tree, the tier, the step name, its seconds and its result (pass or fail). The Proof of Life adds one line
# per scenario ("pol: <name>") after the run, from the JUnit timing rows. The note never fails and never changes
# a step's status, so the history is best-effort: an unwritable history path does not change the gate's exit code.
# If lib/vde-gate-history cannot be loaded, the gate prints one NOTICE line on stderr (not a [gate] step line) and runs with no-op history stand-ins.
zmodload zsh/datetime

# _gate_ts: the wall-clock time, HH:MM:SS.
_gate_ts() { strftime '%H:%M:%S' ${EPOCHSECONDS}; }

# _gate_timed <label> <command...>: runs a step, prints how long it took, returns the step's status.
_gate_timed() {
    local label="$1"
    local -F t0 t1
    local -i rc=0
    local secs _result=fail
    t0=$(vde_test_now)
    shift
    "$@" || rc=$?
    t1=$(vde_test_now)
    secs="$(vde_test_fmt1 $(( t1 - t0 )))"
    print -r -- "[gate] ${label} finished in ${secs}s"
    # The history note (Signet #837) never fails; the status returned below is the step's own, untouched by it.
    (( rc == 0 )) && _result=pass
    vde_gate_history_note "${_TIER}" "${label}" "${secs}" "${_result}" || :
    return ${rc}
}

typeset RED='\033[0;31m'
typeset GREEN='\033[0;32m'
typeset RESET='\033[0m'
typeset _SENTINEL=${(U):-"sentinel active"}

typeset _TIER="${1:-}"
case "${_TIER}" in
    fast|full) ;;
    *) echo -e "${RED}[ERROR] usage: gate-tree.zsh fast|full${RESET}"; exit 4 ;;
esac

typeset VDE_ROOT_DIR="$(git rev-parse --show-toplevel 2>/dev/null)"
if [[ -z "${VDE_ROOT_DIR}" ]]; then
    echo -e "${RED}[ERROR] not inside a git tree. The gate could not run.${RESET}"
    exit 4
fi
export VDE_ROOT_DIR

# The repository-selecting GIT_* variable list lives in one place, lib/vde-gate-commits (_VDE_GATE_SCRUB).
# ${0:A:h:h} is the root holding this script (the pushing tree), not the throwaway tree the gate runs in.
source "${0:A:h:h}/lib/vde-gate-commits" || { echo "[ERROR] cannot load lib/vde-gate-commits"; exit 4; }

# The gate runs against its own scratch Projects base, never the caller's.
source "${0:A:h:h}/lib/vde-test-env" || { echo "[ERROR] cannot load lib/vde-test-env"; exit 4; }
source "${0:A:h:h}/lib/vde-junit-timing" || { echo "[ERROR] cannot load lib/vde-junit-timing"; exit 4; }
source "${0:A:h:h}/lib/vde-security-dir" || { echo "[ERROR] cannot load lib/vde-security-dir"; exit 4; }
if ! source "${0:A:h:h}/lib/vde-gate-history" 2>/dev/null; then
    print -r -- "NOTICE: gate history unavailable (cannot load lib/vde-gate-history); the gate runs without its step history." >&2
    vde_gate_history_init() { return 0; }
    vde_gate_history_note() { return 0; }
fi
# The Proof of Life cache reading: the size of Docker's build cache before and after the Proof of Life goes into the step
# history, so a slow Proof of Life can be told apart from a cold cache. It is optional: without lib/vde-build-cache the gate
# records no cache line, and the reading never changes a step's status.
typeset -i _GATE_HAS_CACHE_LIB=0
typeset _GATE_CACHE_LIB="${0:A:h:h}/lib/vde-build-cache"
typeset -i _GATE_CACHE_SECONDS=20
[[ "${VDE_GATE_CACHE_READ_SECONDS:-}" == <-> ]] && (( 10#${VDE_GATE_CACHE_READ_SECONDS} > 0 )) && _GATE_CACHE_SECONDS=$(( 10#${VDE_GATE_CACHE_READ_SECONDS} ))
[[ -r "${_GATE_CACHE_LIB}" ]] && command -v timeout >/dev/null 2>&1 && _GATE_HAS_CACHE_LIB=1
# What vde-base is built from (issue #918): the gate builds the base from the tree when the image on this machine carries another hash.
typeset _GATE_BASE_LIB="${0:A:h:h}/lib/vde-base-inputs"
[[ -r "${_GATE_BASE_LIB}" ]] && source "${_GATE_BASE_LIB}"
vde_test_env_enter || { echo "[ERROR] cannot create a scratch Projects base"; exit 4; }
vde_gate_history_init

# The caller's real home, recorded before the scratch HOME below replaces it. The steps get it as VDE_REAL_HOME (see _gate_scrubbed): the test
# runner calls the scratch reaper under the scratch HOME, and the reaper refuses a base that holds HOME, so without it the backstop for killed
# runs never ran in the gate (found 2026-12-14). It is the RESOLVED path (${HOME:A}): the reaper ignores a VDE_REAL_HOME that is a symlink, and a
# caller whose HOME is one would otherwise turn the backstop off again (review of #929).
typeset _GATE_REAL_HOME="${HOME:A}"
# The suites run under a throwaway HOME inside the gate's scratch directory, never the caller's HOME.
typeset _GATE_SCRATCH="$(vde_test_env_dir)"
if [[ -z "${_GATE_SCRATCH}" ]]; then
    echo -e "${RED}[ERROR] no scratch directory for the suite. The gate could not run.${RESET}"
    vde_test_env_leave
    exit 4
fi
typeset _GATE_HOME="${_GATE_SCRATCH}/home"
mkdir -p "${_GATE_HOME}" || {
    echo -e "${RED}[ERROR] cannot create the scratch HOME ${_GATE_HOME}. The gate could not run.${RESET}"
    vde_test_env_leave
    exit 4
}

# The private word list lives under the real home, which the scrubbed suites cannot see. Resolve it here,
# while HOME is still the caller's, and pass its path on through _gate_scrubbed. Exit codes of the resolver:
# 0 usable (path on stdout), 10 no list on this machine (a fork or fresh machine; shapes only), 11 the list is unusable or is required and missing (reason on stderr).
typeset _GATE_MARKERS_FILE=""
typeset _GATE_MARKERS_ERR=""
typeset -i _GATE_MARKERS_RC=0
_GATE_MARKERS_FILE="$(vde_private_markers_resolve 2>"${_GATE_SCRATCH}/markers.err")" || _GATE_MARKERS_RC=$?
_GATE_MARKERS_ERR="$(<"${_GATE_SCRATCH}/markers.err" 2>/dev/null)"
rm -f -- "${_GATE_SCRATCH}/markers.err"
case ${_GATE_MARKERS_RC} in
    0) ;;
    10)
        print -r -- "[${_SENTINEL}] NOTICE: no private word list on this machine: the private-word check runs on only the shapes (email addresses, home paths, files in the private directory, credentials, advisory ids). Set VDE_REQUIRE_PRIVATE_MARKERS=1 on a machine that must have the list, so a missing list blocks the push."
        ;;
    *)
        _GATE_MARKERS_ERR="${${(f)_GATE_MARKERS_ERR}[1]}"
        _GATE_MARKERS_ERR="${_GATE_MARKERS_ERR#\[SECURITY-DIR\] }"
        print -n -P "${RED}[ERROR]${RESET} "
        print -r -- "the private word list cannot be used (${_GATE_MARKERS_ERR}). The gate could not run. Push blocked."
        vde_test_env_leave
        exit 4
        ;;
esac

# _gate_scrubbed <command...>: runs a command under the scratch HOME. Git exports GIT_DIR and other
# repository-selecting variables into a hook; the suites build their own throwaway repositories, so with
# those variables set their git commands land in the REAL repository (Signet #656). The variables removed
# are the single list _VDE_GATE_SCRUB, defined in lib/vde-gate-commits. The resolved private word list path
# is passed too, because the suites cannot see the real home; HOME itself stays the scratch HOME. So is the real home itself, as
# VDE_REAL_HOME, which the scratch reaper checks instead of the scratch HOME. It is always the gate's own capture, never an inherited
# value: the reaper ignores a relative, missing or symlinked one and would fall back to the scratch HOME (review of #929).
_gate_scrubbed() {
    env "${_VDE_GATE_SCRUB[@]}" HOME="${_GATE_HOME}" VDE_REAL_HOME="${_GATE_REAL_HOME}" ${_GATE_MARKERS_FILE:+"VDE_PRIVATE_MARKERS_FILE=${_GATE_MARKERS_FILE}"} "$@"
}

# _gate_catalogues: every mutation catalogue still applies to the tree. A stale mutant (a line it matches was
# edited) is found here in about a second, not minutes later inside the Sovereign suite. Reads files only.
# 8 = a catalogue no longer applies, 4 = could not run.
_gate_catalogues() {
    echo "[${_SENTINEL}] [$(_gate_ts)] Checking the mutation catalogues..."
    if [[ ! -f "${VDE_ROOT_DIR}/bin/vde-mutate.zsh" ]]; then
        echo -e "${RED}[ERROR] bin/vde-mutate.zsh is missing. The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    typeset -i _rc=0
    zsh "${VDE_ROOT_DIR}/bin/vde-mutate.zsh" --check --root "${VDE_ROOT_DIR}" \
        "${VDE_ROOT_DIR}"/tests/mutations/*.mut || _rc=$?
    if (( _rc != 0 )); then
        echo -e "${RED}[ERROR] A mutation catalogue no longer applies (status ${_rc}). Push blocked.${RESET}"
        return 8
    fi
    return 0
}

# _gate_audit: the Sovereign Audit (Rule A). 1 = failed, 4 = could not run.
_gate_audit() {
    echo "[${_SENTINEL}] [$(_gate_ts)] Running Sovereign Audit (Rule A)..."
    if [[ ! -f "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" ]]; then
        echo -e "${RED}[ERROR] bin/vde-enforce-uap.zsh is missing. The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    typeset -i _rc=0
    # The push gate refreshes origin/develop (one best-effort, non-prompting fetch) so the shrink-only baseline check
    # is judged against the real base, not a stale cached ref (Signet #646).
    VDE_SHIB_REFRESH_BASE=1 zsh "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" --quiet || _rc=$?
    if (( _rc == 126 || _rc == 127 )); then
        echo -e "${RED}[ERROR] The Sovereign Audit could not be started (status ${_rc}). The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    if (( _rc != 0 )); then
        echo -e "${RED}[ERROR] Sovereign Audit Failed. Push blocked.${RESET}"
        return 1
    fi
    return 0
}

# _gate_gospel: the Gospel Audit (Phase 32). Skipped when the audit script does not exist. 5 = failed.
_gate_gospel() {
    [[ -f "${VDE_ROOT_DIR}/bin/vde-gospel-audit.zsh" ]] || return 0
    echo "[${_SENTINEL}] [$(_gate_ts)] Running Gospel Audit (Phase 32)..."
    if ! zsh -e "${VDE_ROOT_DIR}/bin/vde-gospel-audit.zsh" --quiet; then
        echo -e "${RED}[ERROR] Pre-Push Blockade (Gospel Drift):${RESET}"
        echo -e "  The Gospel has drifted from the physical implementation."
        echo -e "  Run 'bin/vde-heal-docs.zsh' to restore synchronization."
        return 5
    fi
    return 0
}

# _gate_full_suite: the Sovereign suite (tests/run-sovereign-tests.zsh). 3 = failed or missing, 4 = could not start.
_gate_full_suite() {
    if [[ ! -f "${VDE_ROOT_DIR}/tests/run-sovereign-tests.zsh" ]]; then
        echo -e "${RED}[ERROR] tests/run-sovereign-tests.zsh is missing. Push blocked.${RESET}"
        return 3
    fi
    echo "[${_SENTINEL}] [$(_gate_ts)] Running the Sovereign suite (tests/run-sovereign-tests.zsh)..."
    typeset -i _rc=0
    _gate_scrubbed zsh "${VDE_ROOT_DIR}/tests/run-sovereign-tests.zsh" || _rc=$?
    if (( _rc == 126 || _rc == 127 )); then
        echo -e "${RED}[ERROR] The Sovereign suite runner could not be started (status ${_rc}). The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    if (( _rc != 0 )); then
        echo -e "${RED}[ERROR] Sovereign suite failed. Push blocked.${RESET}"
        echo -e "  The failing suite is named above. Run 'zsh tests/run-sovereign-tests.zsh' for details."
        return 3
    fi
    return 0
}

# _gate_cache_note <before|after>: one history line, "pol-cache <phase>: <size>" ("unknown" when Docker cannot say). Read-only.
_gate_cache_note() {
    (( _GATE_HAS_CACHE_LIB )) || return 0
    typeset _size
    # The read runs in its own process under a deadline (a stalled Docker daemon must not stall the gate); the deadline
    # kills the whole process group, and a late or empty answer is "unknown".
    _size="$(timeout "${_GATE_CACHE_SECONDS}" zsh -fc 'source "$1" 2>/dev/null && vde_build_cache_size' _ "${_GATE_CACHE_LIB}" 2>/dev/null)"
    [[ -n "${_size}" ]] || _size=unknown
    vde_gate_history_note "${_TIER}" "pol-cache $1: ${_size}" 0 pass || :
    return 0
}

# _gate_behave: the Proof of Life (Mandate L). 4 = behave unavailable, 2 = the contract failed.
_gate_behave() {
    echo "[${_SENTINEL}] [$(_gate_ts)] Running Proof of Life (Mandate L) Validation..."
    echo "[${_SENTINEL}] Feature: tests/features/core-infrastructure/proof-of-life-the-contract.feature"
    if ! python3 -c 'import behave' >/dev/null 2>&1; then
        echo -e "${RED}[ERROR] python3 with behave is unavailable. The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    # Per-scenario timing (Signet #774): behave writes its JUnit XML into a scratch directory, which is
    # reported after the run (pass or fail) and removed. The behave status is kept for the return value.
    typeset _junit_base _junit_dir
    typeset -i _behave_rc=0
    _junit_base="$(vde_test_env_dir)"
    [[ -n "${_junit_base}" ]] || _junit_base="${TMPDIR:-/tmp}"
    _junit_dir="$(mktemp -d "${_junit_base}/pol-junit.XXXXXX")" || {
        echo -e "${RED}[ERROR] cannot create the JUnit directory for the timing report. The gate could not run. Push blocked.${RESET}"
        return 4
    }
    # The Docker build cache cap for this run only (issue #916). The product's default cap (7722MB, measured for a student's
    # disk) is crossed after about three gates, because the Proof of Life's own `rebuild --no-cache` adds about 1.9GB of cache
    # each run (4.032GB to 5.903GB, six times in the gate history); the trim then empties everything (every record is younger
    # than its shortest age filter) and the next gate builds the python image from scratch: 13.2 minutes instead of 8.5.
    # 16000MB holds the cold build (4.032GB) and six more warm runs (6 x 1.871GB); the disk limit (90%) still applies.
    # VDE_GATE_BUILD_CACHE_MAX changes it; a VDE_BUILD_CACHE_MAX in the caller's environment is replaced for this run.
    VDE_BUILD_CACHE_MAX="${VDE_GATE_BUILD_CACHE_MAX:-16000MB}" python3 -m behave "${VDE_ROOT_DIR}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" --quiet --no-summary --junit --junit-directory "${_junit_dir}" || _behave_rc=$?
    # The gate shows every scenario, not just the library's default top 10.
    vde_junit_timing_report "${_junit_dir}" 100000
    # History (Signet #837): one line per scenario, from the same JUnit rows the table above prints. Each row is
    # "<seconds><TAB><pass|fail><TAB><name>"; the name is everything after the second tab (tabs inside it kept).
    typeset _pol_row _pol_secs _pol_status _pol_name _pol_rest
    typeset -a _pol_rows
    _pol_rows=( "${(@f)$(vde_junit_timing_rows "${_junit_dir}")}" )
    for _pol_row in "${_pol_rows[@]}"; do
        [[ -n "${_pol_row}" ]] || continue
        _pol_secs="${_pol_row%%$'\t'*}"
        _pol_rest="${_pol_row#*$'\t'}"
        _pol_status="${_pol_rest%%$'\t'*}"
        _pol_name="${_pol_rest#*$'\t'}"
        vde_gate_history_note "${_TIER}" "pol: ${_pol_name}" "${_pol_secs}" "${_pol_status}" || :
    done
    rm -rf -- "${_junit_dir}"
    if (( _behave_rc != 0 )); then
        echo -e "${RED}[ERROR] Mandate L Violation: Proof of Life Contract Failed.${RESET}"
        echo -e "  The core VM lifecycle is broken. Push blocked."
        echo -e "  Run 'python3 -m behave tests/features/core-infrastructure/proof-of-life-the-contract.feature' for details."
        return 2
    fi
    return 0
}

# _gate_changed_suites: prints the basenames of the tests/unit/*.test.zsh files this commit adds or changes.
# A merge commit is compared against its first parent (git diff-tree alone lists nothing for a merge).
_gate_changed_suites() {
    typeset _diff _f
    if git rev-parse --verify --quiet 'HEAD^2' >/dev/null; then
        _diff="$(git diff --name-only --no-renames --diff-filter=AM HEAD^1 HEAD)" || return 4
    else
        _diff="$(git diff-tree --no-commit-id --name-only -r --no-renames --diff-filter=AM --root HEAD)" || return 4
    fi
    for _f in "${(@f)_diff}"; do
        [[ "${_f:h}" == tests/unit && "${_f:t}" == *.test.zsh ]] && print -r -- "${_f:t}"
    done
    return 0
}

# _gate_runnable_suites: prints the suites the Sovereign runner marks "run" (its --list plan).
_gate_runnable_suites() {
    typeset _plan _line
    typeset -a _words
    _plan="$(_gate_scrubbed zsh "${VDE_ROOT_DIR}/tests/run-sovereign-tests.zsh" --list 2>&1)" || return 4
    for _line in "${(@f)_plan}"; do
        _words=( ${(z)_line} )
        [[ "${_words[1]}" == run ]] && print -r -- "${_words[2]}"
    done
    return 0
}

# _gate_run_suite <name>: runs one unit suite. 3 = failed (named), 4 = could not start.
_gate_run_suite() {
    typeset -i _rc=0
    echo "[${_SENTINEL}] [$(_gate_ts)] Running unit suite ${1}..."
    _gate_scrubbed zsh "${VDE_ROOT_DIR}/tests/unit/${1}" || _rc=$?
    if (( _rc == 126 || _rc == 127 )); then
        echo -e "${RED}[ERROR] Unit suite ${1} could not be started (status ${_rc}). The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    if (( _rc != 0 )); then
        echo -e "${RED}[ERROR] Unit suite ${1} failed. Push blocked.${RESET}"
        return 3
    fi
    return 0
}

# _gate_fast_suites: runs the unit suites this commit adds or changes, as the Sovereign runner plans them.
_gate_fast_suites() {
    typeset _changed_out _runnable_out _s
    typeset -a _changed _runnable _to_run
    _changed_out="$(_gate_changed_suites)" || {
        echo -e "${RED}[ERROR] cannot list the commit's changed files. The gate could not run. Push blocked.${RESET}"
        return 4
    }
    _changed=( ${(f)_changed_out} )
    if (( ${#_changed} )); then
        if [[ ! -f "${VDE_ROOT_DIR}/tests/run-sovereign-tests.zsh" ]]; then
            echo -e "${RED}[ERROR] tests/run-sovereign-tests.zsh is missing. Push blocked.${RESET}"
            return 3
        fi
        _runnable_out="$(_gate_runnable_suites)" || {
            echo -e "${RED}[ERROR] the Sovereign suite runner could not list its suites. The gate could not run. Push blocked.${RESET}"
            return 4
        }
        _runnable=( ${(f)_runnable_out} )
    fi
    for _s in "${_changed[@]}"; do
        (( ${_runnable[(Ie)${_s}]} )) && _to_run+=( "${_s}" )
    done
    echo "fast check: ${#_to_run} changed unit suite(s)"
    for _s in "${_to_run[@]}"; do
        _gate_timed "unit suite ${_s}" _gate_run_suite "${_s}" || return $?
    done
    return 0
}

# _gate_load_budget: the full tier's time budget (issue #779). Sets _FULL_BUDGET (whole seconds) to
# ${VDE_FULL_TIER_BUDGET_SECONDS:-1500}. The default is the tooling default that FULL_TIER_BUDGET_SECONDS in
# tests/test-policy.conf mirrors (tests/unit/testing-policy-wiring.test.zsh pins the two equal); the gate does not read
# the policy file. The fast tier has no budget. A value that is not a whole number above zero cannot be used: 4.
typeset -g _FULL_BUDGET=""
_gate_load_budget() {
    [[ "${_TIER}" == full ]] || return 0
    typeset _val="${VDE_FULL_TIER_BUDGET_SECONDS:-1500}"
    if [[ ! "${_val}" =~ '^[1-9][0-9]*$' ]]; then
        echo -e "${RED}[ERROR] VDE_FULL_TIER_BUDGET_SECONDS is not a whole number above zero (got [${_val}]). The gate could not run. Push blocked.${RESET}"
        return 4
    fi
    _FULL_BUDGET="${_val}"
    return 0
}

# _gate_judge_budget <seconds>: a full tier that passed every step must also fit its budget. 6 = over the budget.
_gate_judge_budget() {
    [[ -n "${_FULL_BUDGET}" ]] || return 0
    typeset -F _secs="$1"
    if (( _secs > _FULL_BUDGET )); then
        echo -e "${RED}[ERROR] The full tier took $(vde_test_fmt1 ${_secs})s, over the budget of ${_FULL_BUDGET}s (FULL_TIER_BUDGET_SECONDS, default 1500). Push blocked.${RESET}"
        echo "  Make the slow step faster; the budget is never raised to hide a slow step (docs/development/testing.md)."
        return 6
    fi
    print -r -- "[gate] full tier within the budget of ${_FULL_BUDGET}s"
    return 0
}

# The base image check (issue #918). `bin/vde init` builds vde-base only when no image exists, and the Proof of Life builds only the
# python target FROM it, so a push that changes the base image's inputs would be certified against an image built from older ones.
# The machine's vde-base:latest is somebody's local deployment (a person may run develop or stable on it) and is never touched: the
# question is asked of git, not of Docker, and the image is built under a private tag.
#
# _gate_base_changed: succeeds when the push may have changed the base image's inputs, which are listed from the base Dockerfile
# itself (lib/vde-base-inputs), compared with develop (the merge base with origin/develop). It also succeeds when it cannot tell: no
# origin/develop, a source that cannot be listed exactly, a library that is missing or does not load (the list cannot be made), a git
# that fails. It fails (nothing to do) for a push that left the inputs as develop has them and for a tree with no base Dockerfile.
_gate_base_changed() {
    typeset _listed _base _rc
    typeset -a _paths
    [[ -f "${VDE_ROOT_DIR}/configs/docker/vde-base.Dockerfile" ]] || return 1
    _listed="$(vde_base_input_paths "${VDE_ROOT_DIR}" 2>/dev/null)" || return 0
    _paths=( ${(f)_listed} )
    (( ${#_paths} )) || return 0
    _base="$(git merge-base HEAD origin/develop 2>/dev/null)" || return 0
    [[ -n "${_base}" ]] || return 0
    git diff --quiet "${_base}" HEAD -- "${_paths[@]}" 2>/dev/null
    _rc=$?
    (( _rc == 0 )) && return 1
    return 0
}

# _gate_base_seconds: the deadline of the base build: VDE_GATE_BASE_BUILD_SECONDS when it is a whole number of 1 or more, else 900
# (timeout reads 0 as no deadline, which would let a stalled network fetch in the Dockerfile hang the push).
_gate_base_seconds() {
    typeset _v="${VDE_GATE_BASE_BUILD_SECONDS:-900}"
    if [[ "${_v}" == <1-> ]]; then print -r -- "${_v}"; else print -r -- 900; fi
}

# What a working base image has, from configs/docker/vde-base.Dockerfile: the user devuser (uid 1000), the three scripts made
# executable in /usr/local/bin, the ssh config at mode 600, and the MOTD line in /etc/zsh/zprofile.
typeset -r _GATE_BASE_SMOKE='test "$(id -u devuser)" = 1000 && test -x /usr/local/bin/vde-entrypoint.zsh && test -x /usr/local/bin/vde-motd.zsh && test -x /usr/local/bin/vde-usb-map.zsh && test "$(stat -c %a /home/devuser/.ssh/config)" = 600 && grep -q vde-motd /etc/zsh/zprofile'

# _gate_base_build_and_check <tag>: builds the base from this tree as <tag>, within the deadline, and runs the smoke check in a
# throwaway container with no network. Status 7 for a build that fails or runs out of time and for a check that fails.
_gate_base_build_and_check() {
    typeset _tag="$1" _brc=0
    # A build that cannot be bounded can hold the push for ever (a stalled fetch in the Dockerfile): without timeout it is not run.
    command -v timeout >/dev/null 2>&1 || { echo -e "${RED}[ERROR] The vde-base build cannot be bounded: there is no timeout command. Push blocked.${RESET}"; return 7; }
    timeout -k 30 "$(_gate_base_seconds)" docker build -t "${_tag}" -f "${VDE_ROOT_DIR}/configs/docker/vde-base.Dockerfile" "${VDE_ROOT_DIR}" || _brc=$?
    if (( _brc == 124 || _brc == 137 )); then
        echo -e "${RED}[ERROR] The vde-base build did not finish within $(_gate_base_seconds)s (VDE_GATE_BASE_BUILD_SECONDS). Push blocked.${RESET}"
        return 7
    elif (( _brc != 0 )); then
        echo -e "${RED}[ERROR] vde-base could not be built from this tree (exit ${_brc}). Push blocked.${RESET}"
        return 7
    fi
    if ! docker run --rm --network none --entrypoint zsh "${_tag}" -c "${_GATE_BASE_SMOKE}"; then
        echo -e "${RED}[ERROR] The vde-base image built from this tree failed its smoke check (user, scripts, ssh config, MOTD). Push blocked.${RESET}"
        return 7
    fi
    return 0
}

# _gate_base_check: the step. The tag is vde-base:gate-<12 digits of the tree>, private to this tree; it is removed on every path.
_gate_base_check() {
    typeset _tag _rc=0
    _tag="vde-base:gate-$(git rev-parse --short=12 'HEAD^{tree}' 2>/dev/null)"
    echo "[${_SENTINEL}] The base image's inputs differ from develop's (or cannot be compared): building ${_tag} from this tree and checking it. vde-base:latest, the image a local VDE uses, is not touched."
    _gate_base_build_and_check "${_tag}" || _rc=$?
    docker rmi "${_tag}" >/dev/null 2>&1 || :
    return ${_rc}
}

# main: the steps of the chosen tier, stopping at the first failure. Returns that step's exit code.
main() {
    _gate_load_budget || return $?
    # A tree with no catalogue has nothing to check: the step is not run and not timed.
    local -a _catalogues=( "${VDE_ROOT_DIR}"/tests/mutations/*.mut(N) )
    if (( ${#_catalogues} )); then
        _gate_timed "Mutation catalogues" _gate_catalogues || return $?
    fi
    _gate_timed "Sovereign Audit" _gate_audit || return $?
    if [[ "${_TIER}" == full ]]; then
        _gate_timed "Sovereign suite" _gate_full_suite || return $?
        # The base image, when it was built from other inputs (rare): its own timed step, so it never lengthens the Proof of Life's.
        if _gate_base_changed; then
            _gate_timed "vde-base build" _gate_base_check || return $?
        fi
        # The cache readings sit around the Proof of Life, outside its timed step, so the reading never lengthens the time it explains.
        typeset -i _pol_rc=0
        _gate_cache_note before
        _gate_timed "Proof of Life" _gate_behave || _pol_rc=$?
        _gate_cache_note after
        (( _pol_rc == 0 )) || return ${_pol_rc}
        _gate_timed "Gospel Audit" _gate_gospel || return $?
    else
        _gate_timed "Gospel Audit" _gate_gospel || return $?
        _gate_timed "unit suites" _gate_fast_suites || return $?
    fi
    return 0
}

typeset -i _gate_rc=0
typeset -F _gate_t0 _gate_t1
_gate_t0=$(vde_test_now)
main "$@" || _gate_rc=$?
_gate_t1=$(vde_test_now)
print -r -- "[gate] ${_TIER} tier finished in $(vde_test_fmt1 $(( _gate_t1 - _gate_t0 )))s"
(( _gate_rc == 0 )) && { _gate_judge_budget $(( _gate_t1 - _gate_t0 )) || _gate_rc=$?; }
vde_test_env_leave
exit ${_gate_rc}
