#!/usr/bin/env zsh
# @armor (Engine Core)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests for the Docker build-cache cleanup (Signet #617).
#
# A --no-cache rebuild round left 38 GB of BuildKit cache behind and filled a
# disk to 99%. VDE now prunes the build cache after a successful rebuild/create
# (--keep-cache opts out) and offers `vde clean` for the cases the automatic
# prune cannot cover. These tests pin, with a stub `docker` that records every
# call:
#   1. the ONLY destructive call is `builder prune --all -f` (never images,
#      containers, volumes or `system prune`)
#   2. dry-run, empty cache, failure, keep-cache and docker-missing behaviour
#   3. the flags, the router (`clean`, `cleanup`, `cache clean`), the
#      did-you-mean hints, the low-disk hint and the corrected error text
# No real Docker daemon is touched.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
fi
cd "${VDE_ROOT_DIR}" || exit 1

typeset TESTS_PASSED=0
typeset TESTS_FAILED=0

if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi

test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; ((TESTS_PASSED++)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; ((TESTS_FAILED++)); return 0; }

typeset SCRATCH
SCRATCH=$(mktemp -d) || { echo "mktemp failed"; exit 1; }
trap 'rm -rf -- "${SCRATCH}"' EXIT

# The libraries this suite loads write their cache, lock and state files under VDE_ROOT_DIR unless told
# otherwise (lib/vde-constants): keep them in the scratch directory, never in the repository (Signet #864).
router_env_setup() {
    mkdir -p "${SCRATCH}/state" || { echo "mkdir failed"; exit 1; }
    export VDE_CACHE_DIR="${SCRATCH}/state/cache" VDE_LOCKS_DIR="${SCRATCH}/state/locks" VDE_DOCKER_STATE_DIR="${SCRATCH}/state/docker-state"
    # Every path the libraries derive from these, set outright so a value the caller exported cannot send
    # one of them outside scratch; the SSH files default to the caller's home, which the router would chmod.
    export VDE_PORT_REGISTRY="${SCRATCH}/state/cache/port-registry" VDE_VM_TYPES_CACHE="${SCRATCH}/state/cache/vm-types.cache"
    export VDE_SSH_DIR="${SCRATCH}/state/ssh" VDE_SSH_IDENTITY="${SCRATCH}/state/ssh/vde_student" \
           VDE_SSH_CONFIG="${SCRATCH}/state/ssh/config" VDE_SSH_KNOWN_HOSTS="${SCRATCH}/state/ssh/known_hosts"
}
router_env_setup

# --- a stub docker on PATH: records every call, answers the three we use -------
mkdir -p "${SCRATCH}/bin"
cat > "${SCRATCH}/bin/docker" <<'STUB'
#!/usr/bin/env zsh
print -r -- "$*" >> "${STUB_CALLS:-/dev/null}"
case "$1" in
    info)    [[ "$2" == --format* ]] && print -r -- "${STUB_ROOT:-}"; exit ${STUB_INFO_RC:-0} ;;
    context)
        case "$2" in
            show)    print -r -- "${STUB_CONTEXT:-default}" ;;
            inspect) print -r -- "${STUB_CTX_HOST:-unix:///var/run/docker.sock}" ;;
        esac
        ;;
    system)
        (( ${STUB_DF_RC:-0} )) && exit ${STUB_DF_RC}
        print -r -- "Images|1GB"; print -r -- "Build Cache|${STUB_CACHE_SIZE:-4.855GB}"
        ;;
    buildx)
        if [[ "$2" == du ]]; then
            [[ -n "${STUB_NO_DU:-}" ]] && exit 1
            typeset sz="0B"
            if [[ -n "${STUB_DU_FILE:-}" && -s "${STUB_DU_FILE}" ]]; then
                typeset -a seq=( $(<"${STUB_DU_FILE}") )
                sz="${seq[1]}"
                (( ${#seq} > 1 )) && print -r -- "${seq[2,-1]}" > "${STUB_DU_FILE}"
            fi
            print -r -- "Reclaimable:	${sz}"; print -r -- "Total:		${sz}"
            exit 0
        fi
        exit 1 ;;
    builder)
        if (( ${STUB_PRUNE_RC:-0} )); then print -u2 -r -- "boom: cannot prune"; exit ${STUB_PRUNE_RC}; fi
        print -r -- "Deleted build cache objects:"; print -r -- "abc123"; print -r -- ""
        print -r -- "Total:	${STUB_PRUNE_TOTAL:-${STUB_CACHE_SIZE:-4.855GB}}"
        ;;
esac
STUB
chmod +x "${SCRATCH}/bin/docker"
typeset REAL_DF; REAL_DF="$(command -v df)"
cat > "${SCRATCH}/bin/df" <<DFSTUB
#!/usr/bin/env zsh
if [[ -n "\${STUB_DF_FILE:-}" && -s "\${STUB_DF_FILE}" ]]; then
    typeset -a seq=( \$(<"\${STUB_DF_FILE}") )
    typeset p="\${seq[1]}"
    (( \${#seq} > 1 )) && print -r -- "\${seq[2,-1]}" > "\${STUB_DF_FILE}"
    print -r -- "Filesystem 1024-blocks Used Available Capacity Mounted on"
    print -r -- "stub 100 \${p} \$(( 100 - p )) \${p}% /"
    exit 0
fi
exec ${REAL_DF} "\$@"
DFSTUB
chmod +x "${SCRATCH}/bin/df"

typeset -gx STUB_CALLS="${SCRATCH}/calls"
export PATH="${SCRATCH}/bin:${PATH}"
reset_stub() { : > "${STUB_CALLS}"; unset STUB_DF_FILE STUB_NO_DU STUB_DU_FILE VDE_BUILD_CACHE_MAX STUB_PRUNE_RC STUB_CACHE_SIZE STUB_CONTEXT STUB_CTX_HOST STUB_DF_RC STUB_INFO_RC STUB_ROOT STUB_PRUNE_TOTAL DOCKER_HOST VDE_QUIET VDE_DISK_HINT_THRESHOLD; }
calls() { <"${STUB_CALLS}"; }
# du_seq <sizes...>: what `docker buildx du` reports on its 1st, 2nd, ... call (the last one repeats)
du_seq() { print -r -- "$*" > "${SCRATCH}/du.seq"; export STUB_DU_FILE="${SCRATCH}/du.seq"; }
# df_seq <percent...>: the Use% that df reports for Docker's data root on its 1st, 2nd, ... call (the last repeats)
df_seq() { print -r -- "$*" > "${SCRATCH}/df.seq"; export STUB_DF_FILE="${SCRATCH}/df.seq" STUB_ROOT="${SCRATCH}"; }
# pruned: the builder prune calls recorded, one per line
pruned() { grep 'builder prune' "${STUB_CALLS}"; }

# --- the library under test (absent until the change lands) -------------------
if [[ -f "${VDE_ROOT_DIR}/lib/vde-build-cache" ]]; then
    source "${VDE_ROOT_DIR}/lib/vde-build-cache"
fi
if ! typeset -f vde_prune_build_cache >/dev/null; then
    test_start "lib/vde-build-cache defines vde_prune_build_cache"
    test_fail "vde_prune_build_cache is not defined" "lib/vde-build-cache missing or empty"
    echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    exit 1
fi

typeset out rc

#-------------------------------------------------------------------------------
test_start "prune: runs exactly 'builder prune --all -f', reports what it freed, returns 0"
reset_stub
out=$(vde_prune_build_cache 2>&1); rc=$?
if [[ $rc -eq 0 && "$(calls)" == *"builder prune --all -f"* && "${out}" == *"Freed 4.855GB of"* && "${out}" != *$'\t'* ]]; then
    test_pass "pruned, and said how much, with no stray whitespace"
else
    test_fail "prune" "rc=${rc} calls=$(calls) out=$(print -r -- "${out}" | cat -A)"
fi

#-------------------------------------------------------------------------------
test_start "a prune that frees 0B says the cache is in use by a running build, not 'Freed 0B'"
reset_stub
# Measured on a real daemon (2026-11-17): `docker builder prune` during a running
# build reported "Total: 0B" because BuildKit skips cache records in use. The stub
# reproduces that: a non-empty cache whose prune frees nothing.
out=$(STUB_PRUNE_TOTAL=0B vde_prune_build_cache 2>&1); rc=$?
if [[ $rc -eq 0 && "${out}" == *"in use by a running build"* && "${out}" != *"Freed"* ]]; then
    test_pass "honest message"
else
    test_fail "in-use prune" "rc=${rc} out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "prune: NEVER touches images, containers, volumes or 'system prune'"
reset_stub
vde_prune_build_cache >/dev/null 2>&1
vde_prune_build_cache --dry-run >/dev/null 2>&1
if [[ "$(calls)" =~ '(image|container|volume|system prune|rmi|[[:space:]]rm[[:space:]])' ]]; then
    test_fail "destructive scope" "forbidden docker call recorded: $(calls)"
else
    test_pass "only context/system df/builder prune were called"
fi

#-------------------------------------------------------------------------------
test_start "dry-run: removes nothing, reports the size it would free"
reset_stub
out=$(vde_prune_build_cache --dry-run 2>&1); rc=$?
if [[ $rc -eq 0 && "$(calls)" != *"builder prune"* && "${out}" == *"4.855GB"* && "${out}" == *"dry run"* ]]; then
    test_pass "no prune call; size reported"
else
    test_fail "dry-run" "rc=${rc} calls=$(calls) out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "an empty cache: the dry run says 'already empty'; a real run says there is nothing to free"
reset_stub; export STUB_CACHE_SIZE=0B
out=$(vde_prune_build_cache --dry-run 2>&1); rc=$?
typeset real_out; real_out=$(STUB_PRUNE_TOTAL=0B vde_prune_build_cache 2>&1)
if [[ $rc -eq 0 && "${out}" == *"already empty"* && "${real_out}" == *"Nothing to free"* && "${real_out}" != *"Freed"* ]]; then
    test_pass "both honest, neither says 'Freed 0B'"
else
    test_fail "empty cache" "rc=${rc} dry=${out} real=${real_out}"
fi

#-------------------------------------------------------------------------------
test_start "the automatic path does NOT run 'docker system df' (it walks every image/container/volume)"
reset_stub
vde_prune_build_cache >/dev/null 2>&1
[[ "$(calls)" != *"system df"* ]] && test_pass "size is read only for --dry-run" || test_fail "system df" "$(calls)"

#-------------------------------------------------------------------------------
test_start "quiet mode (-q) silences the informational lines but not errors"
reset_stub
out=$(VDE_QUIET=1 vde_prune_build_cache --dry-run 2>&1)
typeset qerr; qerr=$(VDE_QUIET=1 STUB_INFO_RC=1 vde_prune_build_cache 2>&1)
if [[ -z "${out}" && "${qerr}" == *"daemon is not running"* ]]; then
    test_pass "quiet output empty; errors still shown"
else
    test_fail "quiet" "out='${out}' err='${qerr}'"
fi

#-------------------------------------------------------------------------------
test_start "low-disk hint: fires AT the real usage of Docker's data root, and stays silent just above it (a healthy disk)"
# Control the input: measure the real usage of the stub's data root, then bracket it.
# usage_now is what df reports for ${SCRATCH}; the threshold is set to exactly that
# (must fire) and to 2 above it (must be silent). A hint emitted at every ordinary
# threshold would fail the second half.
reset_stub; export STUB_ROOT="${SCRATCH}"
typeset -a _rows=( "${(@f)$(df -P -- "${SCRATCH}")}" ) _f
_f=( ${=_rows[2]} ); typeset usage_now="${_f[5]%\%}"
out=$(VDE_DISK_HINT_THRESHOLD=${usage_now} vde_build_low_disk_hint 2>&1); rc=$?
typeset healthy_out; healthy_out=$(VDE_DISK_HINT_THRESHOLD=$(( usage_now + 2 )) vde_build_low_disk_hint 2>&1)
if [[ $rc -eq 0 && "${out}" == *"vde clean"* && -z "${healthy_out}" ]]; then
    test_pass "hint at ${usage_now}% (threshold ${usage_now}), silent at threshold $(( usage_now + 2 ))"
else
    test_fail "low-disk hint" "usage=${usage_now} rc=${rc} fires='${out}' healthy='${healthy_out}'"
fi

test_start "low-disk hint: stays silent for a REMOTE daemon set by DOCKER_HOST"
reset_stub; export STUB_ROOT="${SCRATCH}" DOCKER_HOST=ssh://build.example
out=$(VDE_DISK_HINT_THRESHOLD=0 vde_build_low_disk_hint 2>&1); rc=$?
[[ $rc -eq 0 && -z "${out}" ]] && test_pass "silent for ssh://" || test_fail "remote daemon" "rc=${rc} out=${out}"

test_start "low-disk hint: stays silent for a REMOTE daemon set by the active Docker context (DOCKER_HOST unset)"
reset_stub; export STUB_ROOT="${SCRATCH}" STUB_CTX_HOST=tcp://build.example:2376
out=$(VDE_DISK_HINT_THRESHOLD=0 vde_build_low_disk_hint 2>&1); rc=$?
[[ $rc -eq 0 && -z "${out}" ]] && test_pass "silent for a remote context" || test_fail "remote context" "rc=${rc} out=${out}"

test_start "low-disk hint: stays silent when Docker's data root is not visible on this host (Docker Desktop VM), never measuring / instead"
reset_stub; export STUB_ROOT=/definitely/not/a/path
out=$(VDE_DISK_HINT_THRESHOLD=0 vde_build_low_disk_hint 2>&1); rc=$?
[[ $rc -eq 0 && -z "${out}" ]] && test_pass "silent: no wrong-disk hint" || test_fail "invisible root" "rc=${rc} out=${out}"

#-------------------------------------------------------------------------------
test_start "a misspelled option is REFUSED and never read as 'do the real prune'"
reset_stub
out=$(vde_prune_build_cache --dry-rnu 2>&1); rc=$?
typeset out2; out2=$(vde_prune_build_cache --dry-run extra 2>&1); typeset rc2=$?
typeset out3; out3=$(vde_prune_build_cache "" 2>&1); typeset rc3=$?
if [[ $rc -eq 2 && $rc2 -eq 2 && $rc3 -eq 2 && "$(calls)" != *"builder prune"* && "${out}" == *"unknown option"* ]]; then
    test_pass "rc 2 for a typo, extra args and an explicit empty string; nothing pruned"
else
    test_fail "option typo" "rc=${rc}/${rc2}/${rc3} calls=$(calls) out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "a dry run that cannot read the size FAILS (rc 1), visibly, even under -q"
reset_stub; export STUB_DF_RC=1
out=$(VDE_QUIET=1 vde_prune_build_cache --dry-run 2>&1); rc=$?
[[ $rc -eq 1 && "${out}" == *"Could not read the build cache size"* ]] && test_pass "rc 1, warned despite -q" || test_fail "unreadable size" "rc=${rc} out=${out}"

#-------------------------------------------------------------------------------
test_start "the Docker context being cleaned is printed (never silently prune a remote daemon)"
reset_stub; export STUB_CONTEXT=remote-builder DOCKER_HOST=ssh://build.example
out=$(vde_prune_build_cache --dry-run 2>&1)
if [[ "${out}" == *"remote-builder"* && "${out}" == *"ssh://build.example"* ]]; then
    test_pass "context and DOCKER_HOST named"
else
    test_fail "context" "${out}"
fi

#-------------------------------------------------------------------------------
test_start "a failing prune returns non-zero (manual command) with the daemon's message"
reset_stub; export STUB_PRUNE_RC=1
out=$(vde_prune_build_cache 2>&1); rc=$?
if [[ $rc -ne 0 && "${out}" == *"boom: cannot prune"* ]]; then
    test_pass "non-zero, cause shown"
else
    test_fail "failing prune" "rc=${rc} out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "the AUTOMATIC prune never fails the build: a prune failure only warns"
reset_stub; export STUB_PRUNE_RC=1; du_seq 99GB
out=$(vde_maybe_prune_build_cache false 2>&1); rc=$?
if [[ $rc -eq 0 && "${out}" == *"boom: cannot prune"* ]]; then
    test_pass "rc 0, warned"
else
    test_fail "auto prune failure" "rc=${rc} out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "--keep-cache: no prune, and the message names 'vde clean'"
reset_stub
out=$(vde_maybe_prune_build_cache true 2>&1); rc=$?
if [[ $rc -eq 0 && "$(calls)" != *"builder prune"* && "${out}" == *"vde clean"* ]]; then
    test_pass "kept, and says how to free it later"
else
    test_fail "keep-cache" "rc=${rc} calls=$(calls) out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "automatic prune (default): a cache that is over the cap is pruned, and the full prune is the last resort"
reset_stub; du_seq 99GB
vde_maybe_prune_build_cache false >/dev/null 2>&1
typeset n; n=$(pruned | grep -c -- 'builder prune')
[[ "${n}" -ge 1 && "$(pruned | tail -1)" == "builder prune --all -f" ]] && test_pass "pruned, ending with the full prune" || test_fail "auto prune" "prune calls=${n}: $(pruned)"

#-------------------------------------------------------------------------------
test_start "automatic trim: a cache within the cap is KEPT, nothing is pruned"
reset_stub; du_seq 3.0GB
out=$(vde_maybe_prune_build_cache false 2>&1); rc=$?
if [[ $rc -eq 0 && -z "$(pruned)" && "${out}" == *"within ${_VDE_BC_CAP_DEFAULT}"* && "${out}" == *"3.0GB"* ]]; then
    test_pass "kept, nothing pruned"
else
    test_fail "within cap" "rc=${rc} prunes=[$(pruned)] out=${out}"
fi

test_start "automatic trim: over the cap, the OLDEST records go first; stops as soon as the cache fits"
reset_stub; du_seq 99GB 98GB 1GB
out=$(vde_maybe_prune_build_cache false 2>&1); rc=$?
if [[ $rc -eq 0 && "$(pruned)" == $'builder prune --all -f --filter until=168h\nbuilder prune --all -f --filter until=72h' && "${out}" == *"Trimmed"* && "${out}" != *"emptied"* ]]; then
    test_pass "two rungs (7 days, then 3 days), then it fits"
else
    test_fail "ladder" "rc=${rc} prunes=[$(pruned)] out=${out}"
fi

test_start "automatic trim: when even the recent cache is over the cap, the last resort is the full prune, and it says so"
reset_stub; du_seq 99GB 99GB 99GB 99GB 99GB 99GB 0B
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ "$(pruned)" == $'builder prune --all -f --filter until=168h\nbuilder prune --all -f --filter until=72h\nbuilder prune --all -f --filter until=24h\nbuilder prune --all -f --filter until=6h\nbuilder prune --all -f --filter until=1h\nbuilder prune --all -f' && "${out}" == *"emptied"* ]]; then
    test_pass "five age rungs, then the full prune"
else
    test_fail "last resort" "prunes=[$(pruned)] out=${out}"
fi

test_start "automatic trim: VDE_BUILD_CACHE_MAX sets the cap (a 5GB cache is within 8GB, over 2GB)"
reset_stub; du_seq 5GB; export VDE_BUILD_CACHE_MAX=8GB
out=$(vde_maybe_prune_build_cache false 2>&1)
[[ -z "$(pruned)" && "${out}" == *"within 8GB"* ]] && test_pass "within 8GB: kept" || test_fail "cap 8GB" "prunes=[$(pruned)] out=${out}"
reset_stub; du_seq 5GB 1GB; export VDE_BUILD_CACHE_MAX=2GB
vde_maybe_prune_build_cache false >/dev/null 2>&1
[[ "$(pruned)" == "builder prune --all -f --filter until=168h" ]] && test_pass "over 2GB: trimmed" || test_fail "cap 2GB" "prunes=[$(pruned)]"

test_start "automatic trim: an invalid cap is refused with a warning, never passed to docker, and the default is used"
reset_stub; du_seq 99GB 1GB; export VDE_BUILD_CACHE_MAX='1GB; touch /tmp/should-not-exist'
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ "${out}" == *"VDE_BUILD_CACHE_MAX"* && "$(calls)" != *"should-not-exist"* && "$(pruned)" == "builder prune --all -f --filter until=168h" ]]; then
    test_pass "warned, default cap used"
else
    test_fail "invalid cap" "prunes=[$(pruned)] out=${out}"
fi

test_start "automatic trim: a docker whose 'buildx du' fails gets today's full prune (the size cannot be read)"
reset_stub; export STUB_NO_DU=1
vde_maybe_prune_build_cache false >/dev/null 2>&1
[[ "$(pruned)" == "builder prune --all -f" ]] && test_pass "full prune fallback" || test_fail "no du" "prunes=[$(pruned)]"

test_start "the manual prune (vde clean) is still a FULL prune that never reads the cap"
reset_stub; du_seq 1GB
vde_prune_build_cache >/dev/null 2>&1
[[ "$(pruned)" == "builder prune --all -f" && "$(calls)" != *"buildx du"* ]] && test_pass "manual clean empties the cache" || test_fail "manual clean" "prunes=[$(pruned)] calls=$(calls)"

test_start "disk monitor: a healthy disk with the cache within the cap keeps it, and the line shows the disk percentage"
reset_stub; du_seq 3.0GB; df_seq 55
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ -z "$(pruned)" && "${out}" == *"within ${_VDE_BC_CAP_DEFAULT}"* && "${out}" == *"55%"* ]]; then
    test_pass "kept, disk 55% shown"
else
    test_fail "healthy disk" "prunes=[$(pruned)] out=${out}"
fi

test_start "disk monitor: a full disk overrides 'within the cap': the oldest cache goes first, and it stops once the disk is under the limit"
reset_stub; du_seq 3.0GB; df_seq 95 89; export VDE_DISK_HINT_THRESHOLD=90
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ "$(pruned)" == "builder prune --all -f --filter until=168h" && "${out}" == *"95%"* && "${out}" == *"Trimmed"* ]]; then
    test_pass "one rung relieved the disk (95% to 89%), the rest of the cache kept"
else
    test_fail "disk pressure relieved" "prunes=[$(pruned)] out=${out}"
fi

test_start "disk monitor: a disk that stays full empties the cache, as the last resort, and says why"
reset_stub; du_seq 3.0GB 3.0GB 3.0GB 3.0GB 3.0GB 3.0GB 0B; df_seq 97; export VDE_DISK_HINT_THRESHOLD=90
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ "$(pruned | tail -1)" == "builder prune --all -f" && "$(pruned | wc -l | tr -d ' ')" == "6" && "${out}" == *"97%"* && "${out}" == *"emptied"* ]]; then
    test_pass "five rungs, then the full prune, with the disk percentage in the message"
else
    test_fail "disk pressure persists" "prunes=[$(pruned)] out=${out}"
fi

test_start "disk monitor: a malformed VDE_DISK_HINT_THRESHOLD is refused with a warning and the default (90) is used, never read as 0"
reset_stub; du_seq 3.0GB; df_seq 55; export VDE_DISK_HINT_THRESHOLD=oops
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ -z "$(pruned)" && "${out}" == *"VDE_DISK_HINT_THRESHOLD"* && "${out}" == *"within"* ]]; then
    test_pass "warned, default limit used, cache kept"
else
    test_fail "malformed threshold" "prunes=[$(pruned)] out=${out}"
fi
reset_stub; du_seq 3.0GB; df_seq 55; export VDE_DISK_HINT_THRESHOLD=0
out=$(vde_maybe_prune_build_cache false 2>&1)
[[ -z "$(pruned)" && "${out}" == *"VDE_DISK_HINT_THRESHOLD"* ]] && test_pass "0 is out of range too" || test_fail "threshold 0" "prunes=[$(pruned)] out=${out}"

test_start "full prune that cannot free the cache (a running build holds it): the message says the limit was NOT reached, never 'emptied'"
reset_stub; du_seq 99GB
out=$(vde_maybe_prune_build_cache false 2>&1); rc=$?
if [[ $rc -eq 0 && "${out}" == *"99GB"* && "${out}" == *"not reached"* && "${out}" != *"emptied it"* ]]; then
    test_pass "honest about what remained"
else
    test_fail "full prune verified" "rc=${rc} out=${out}"
fi

test_start "disk monitor: a disk that cannot be measured (remote daemon) changes nothing: the cap rule alone decides"
reset_stub; du_seq 3.0GB; df_seq 99; export DOCKER_HOST=tcp://example.invalid:2375
out=$(vde_maybe_prune_build_cache false 2>&1)
if [[ -z "$(pruned)" && "${out}" == *"within"* ]]; then
    test_pass "remote daemon: disk not measured, cache kept"
else
    test_fail "remote daemon" "prunes=[$(pruned)] out=${out}"
fi
unset DOCKER_HOST

test_start "the default cap is the measured live set plus 1GB: 6.279GB (base, python, postgres, rust) + 0.443GB (redis) + 1GB"
typeset expect_b=$(( 6279000000 + 443000000 + 1000000000 ))
typeset got_b; got_b="$(_vde_bc_bytes "${_VDE_BC_CAP_DEFAULT}")"
[[ "${got_b}" == "${expect_b}" ]] && test_pass "default ${_VDE_BC_CAP_DEFAULT} = ${expect_b} bytes" || test_fail "default cap" "${_VDE_BC_CAP_DEFAULT} is ${got_b} bytes, expected ${expect_b}"

test_start "the documents and the --keep-cache help name the same default cap as the code"
typeset d bad=""
for d in docs/operations/rebuild-guidelines.md docs/reference/commands.md bin/vde-rebuild; do
    grep -q -F -- "${_VDE_BC_CAP_DEFAULT}" "${VDE_ROOT_DIR}/${d}" || bad+=" ${d}"
done
[[ -z "${bad}" ]] && test_pass "all three name ${_VDE_BC_CAP_DEFAULT}" || test_fail "docs match the code" "missing ${_VDE_BC_CAP_DEFAULT} in:${bad}"

#-------------------------------------------------------------------------------
test_start "docker not installed: a clear message and a distinct status, not a crash"
reset_stub
out=$( PATH=/nonexistent; vde_prune_build_cache 2>&1 ); rc=$?
[[ $rc -eq 3 && "${out}" == *"Docker is not installed"* ]] && test_pass "rc 3, clear message" || test_fail "no docker" "rc=${rc} out=${out}"

#-------------------------------------------------------------------------------
test_start "a stopped daemon is reported as such, never as an 'already empty' cache"
reset_stub; export STUB_INFO_RC=1
out=$(vde_prune_build_cache 2>&1); rc=$?
if [[ $rc -eq 1 && "${out}" == *"daemon is not running"* && "${out}" != *"already empty"* && "$(calls)" != *"builder prune"* ]]; then
    test_pass "rc 1, daemon named, no prune attempted"
else
    test_fail "daemon down" "rc=${rc} calls=$(calls) out=${out}"
fi

#-------------------------------------------------------------------------------
test_start "clean flags: --dry-run / -n are consumed, an unknown flag is rejected"
vde_split_clean_args --dry-run; rc=$?
[[ $rc -eq 0 && "${VDE_CLEAN_DRY_RUN}" == "1" && ${#VDE_CLEAN_REST} -eq 0 ]] && test_pass "--dry-run" || test_fail "--dry-run" "rc=${rc} dry=${VDE_CLEAN_DRY_RUN} rest=${VDE_CLEAN_REST[*]}"
vde_split_clean_args -n; [[ "${VDE_CLEAN_DRY_RUN}" == "1" ]] && test_pass "-n" || test_fail "-n" "dry=${VDE_CLEAN_DRY_RUN}"
vde_split_clean_args --bogus 2>/dev/null; rc=$?
[[ $rc -eq 2 ]] && test_pass "unknown flag -> 2" || test_fail "unknown flag" "rc=${rc}"
vde_split_clean_args -q --dry-run; rc=$?
[[ $rc -eq 0 && "${VDE_CLEAN_DRY_RUN}" == "1" && "${VDE_CLEAN_REST[*]}" == "-q" ]] && test_pass "-q is handed on to the router, not rejected" || test_fail "-q" "rc=${rc} rest=${VDE_CLEAN_REST[*]}"

#-------------------------------------------------------------------------------
# Rebuild flag plumbing
source "${VDE_ROOT_DIR}/lib/vde-shell-compat"
source "${VDE_ROOT_DIR}/lib/vde-constants"
source "${VDE_ROOT_DIR}/lib/vde-core"

test_start "vde_split_rebuild_args forwards --keep-cache as a flag, never as a target"
vde_split_rebuild_args --keep-cache python base; rc=$?
if [[ $rc -eq 0 && "${VDE_REBUILD_FLAGS[*]}" == "--keep-cache" && "${VDE_REBUILD_REST[*]}" == "python base" ]]; then
    test_pass "flag peeled off"
else
    test_fail "--keep-cache split" "flags='${VDE_REBUILD_FLAGS[*]}' rest='${VDE_REBUILD_REST[*]}'"
fi

#-------------------------------------------------------------------------------
# Wiring pins: EXECUTABLE lines only, so a comment cannot satisfy them.
exec_lines() { grep -nvE '^[[:space:]]*(#|$)' "$1" }
first_line_no() { local hit; hit=$(exec_lines "$1" | grep -m1 -- "$2") || return 1; print -r -- "${hit%%:*}" }
fn_body() {
    local line in_fn=0
    for line in "${(@f)$(<"$1")}"; do
        if (( ! in_fn )); then [[ "${line}" == "$2() {"* ]] && in_fn=1; continue; fi
        [[ "${line}" == "}" ]] && break
        [[ "${line}" =~ '^[[:space:]]*(#|$)' ]] || print -r -- "${line}"
    done
}
typeset REB="${VDE_ROOT_DIR}/bin/vde-rebuild"

test_start "wiring: vde-rebuild parses --keep-cache and sources the build-cache library"
if exec_lines "${REB}" | grep -q -- '--keep-cache)' \
    && exec_lines "${REB}" | grep -q 'KEEP_CACHE=true' \
    && exec_lines "${REB}" | grep -q 'lib/vde-build-cache'; then
    test_pass "flag, variable and source present"
else
    test_fail "vde-rebuild wiring" "missing --keep-cache parsing or the lib source"
fi

test_start "wiring: vde-rebuild prunes ONLY after every build has run (set -e keeps the cache on failure)"
typeset last_build loop_done prune_line
last_build=$(first_line_no "${REB}" 'build_vm_image "\${spoke}"')
# The prune must come after the `done` that CLOSES the spoke loop, not merely after the
# first build: pruning inside the loop would discard the cache a later failing build keeps.
loop_done=""
typeset _row
for _row in "${(@f)$(exec_lines "${REB}")}"; do
    if (( ${_row%%:*} > last_build )) && [[ "${_row#*:}" == "done" ]]; then loop_done="${_row%%:*}"; break; fi
done
prune_line=$(first_line_no "${REB}" 'vde_maybe_prune_build_cache')
if [[ -n "${last_build}" && -n "${loop_done}" && -n "${prune_line}" && ${last_build} -lt ${loop_done} && ${loop_done} -lt ${prune_line} ]] \
    && exec_lines "${REB}" | grep -q '^[0-9]*:set -e'; then
    test_pass "builds (${last_build}) < end of spoke loop (${loop_done}) < prune (${prune_line}), under set -e"
else
    test_fail "prune placement" "builds='${last_build}' loop_done='${loop_done}' prune='${prune_line}'"
fi

test_start "behaviour: vde-rebuild --keep-cache is consumed by the option loop (a branch without shift would hang)"
# Run the real option loop: a --keep-cache branch that forgets `shift` spins forever,
# which the timeout turns into a non-zero status. --help exits right after parsing.
out=$(timeout 30 zsh "${REB}" --keep-cache --help 2>&1); rc=$?
if [[ $rc -eq 0 && "${out}" == *"--keep-cache"* && "${out}" == *"Usage: vde-rebuild"* ]]; then
    test_pass "parsed and exited (rc 0)"
else
    test_fail "--keep-cache parse loop" "rc=${rc} (124 = hung) out=${out}"
fi

test_start "wiring: both failure branches print the low-disk hint"
# The hint must sit in the FAILURE branch: after the line that reports the failure and
# before that branch returns. Present somewhere in the function is not enough.
typeset fn_name branch_ok=1
for fn_name in build_base_image build_vm_image; do
    typeset body; body="$(fn_body "${REB}" ${fn_name})"
    typeset after_fail="${body#*Failed to }"          # text after the failure echo
    if [[ "${body}" != *"Failed to "* || "${after_fail}" != *"vde_build_low_disk_hint"* ]]; then
        branch_ok=0
        test_fail "hint placement" "${fn_name}: vde_build_low_disk_hint is not after the 'Failed to ...' line"
    elif [[ "${after_fail%%vde_build_low_disk_hint*}" == *"return"* ]]; then
        branch_ok=0
        test_fail "hint placement" "${fn_name}: the failure branch returns before the hint"
    fi
done
(( branch_ok )) && test_pass "both functions print the hint after the failure message and before returning"

test_start "the disk-full error recommends 'vde clean', not 'docker image prune -a'"
typeset errbody
errbody=$(sed -n '/^vde_error_insufficient_disk/,/^}/p' "${VDE_ROOT_DIR}/lib/vde-errors")
if [[ "${errbody}" == *"vde clean"* && "${errbody}" != *"image prune -a"* ]]; then
    test_pass "names vde clean; the image-deleting command is gone"
else
    test_fail "error text" "${errbody}"
fi

#-------------------------------------------------------------------------------
# Router behaviour (real bin/vde, stub docker on PATH)
typeset rc so_text se_text
typeset _err_file="${SCRATCH}/err"
# The router runs from a COPY of the tree in the suite's scratch directory (Signet #864): bin/vde derives its
# root from its own path and its start-up changes the mode and owner of that root, data/ and logs/ and creates
# state directories in it, which must never be the real repository. Real copies, not links, so nothing follows
# a link back. The scratch directory is removed by the trap above.
typeset ROUTER_ROOT="${SCRATCH}/router-root"
build_router_root() {
    typeset src="$1" dst="$2" d
    typeset -a files
    mkdir -p "${dst}/data" "${dst}/logs" || return 1
    # -L: a linked directory becomes a real one, so a chmod in the copy can never reach the original.
    for d in bin lib configs scripts; do
        [[ -d "${src}/${d}" ]] && { cp -RL -- "${src}/${d}" "${dst}/${d}" || return 1; }
    done
    # data/ may hold the persisted data of running services: the router cases need only its files.
    files=( "${src}"/data/*(-.N) )
    (( ${#files} )) && { cp -L -- "${files[@]}" "${dst}/data/" || return 1; }
    return 0
}
build_router_root "${VDE_ROOT_DIR}" "${ROUTER_ROOT}" || { echo "router root failed"; exit 1; }
run_vde() { reset_stub; so_text="$(zsh "${ROUTER_ROOT}/bin/vde" "$@" 2>"${_err_file}")"; rc=$?; se_text="$(<"${_err_file}")"; }

# What the router may change in the repository it runs from (Signet #864): the mode and owner of the root
# and of data/ and logs/ (lib/vde-security), and the lock and state directories it creates.
repo_snapshot() {
    typeset r="${1:-${VDE_ROOT_DIR}}" d dirs
    # An unreadable root is an error, never "absent": a check that cannot run must not pass.
    [[ -d "${r}" ]] || { print -r -- "ERROR: cannot read the repository root ${r}"; return 1; }
    # Mode, owner and path of every directory down to depth two (GNU find), then the state directories.
    dirs="$(find "${r}" -maxdepth 2 -type d -not -name .git -not -path "${r}/.git/*" -not -path "${r}/.locks*" -not -path "${r}/.cache*" -not -path "${r}/.docker-state*" -printf '%m %u %P\n' 2>/dev/null | LC_ALL=C sort; (( ${pipestatus[1]} == 0 )))" \
        || { print -r -- "ERROR: find failed in ${r}"; return 1; }
    [[ -n "${dirs}" ]] || { print -r -- "ERROR: no directories found in ${r}"; return 1; }
    print -r -- "${dirs}"
    for d in .locks .cache .docker-state; do [[ -e "${r}/${d}" ]] && print -r -- "present ${d}" || print -r -- "absent ${d}"; done
}
typeset _repo_before="$(repo_snapshot)"

for cmd in "clean --dry-run" "cleanup --dry-run" "cache clean --dry-run" "cache cleanup --dry-run"; do
    test_start "router: 'vde ${cmd}' reports the build cache and removes nothing"
    run_vde ${=cmd}
    if (( rc == 0 )) && [[ "${so_text}${se_text}" == *"4.855GB"* && "$(calls)" != *"builder prune"* ]]; then
        test_pass "exit 0, size reported, no prune"
    else
        test_fail "vde ${cmd}" "rc=${rc} so=${so_text} se=${se_text} calls=$(calls)"
    fi
done

test_start "router: 'vde clean' (no flag) prunes the build cache and nothing else"
run_vde clean
if (( rc == 0 )) && [[ "$(calls)" == *"builder prune --all -f"* && ! "$(calls)" =~ '(image|container|volume|system prune)' ]]; then
    test_pass "pruned, scope limited"
else
    test_fail "vde clean" "rc=${rc} se=${se_text} calls=$(calls)"
fi

test_start "router: 'vde clean python' rejects the stray argument and prunes nothing"
run_vde clean python
if (( rc == 2 )) && [[ "${se_text}" == *"takes no arguments"* && "$(calls)" != *"builder prune"* ]]; then
    test_pass "exit 2, nothing pruned"
else
    test_fail "vde clean python" "rc=${rc} se=${se_text} calls=$(calls)"
fi

test_start "router: 'vde clean -q' is accepted (the router's own quiet flag) and prints nothing"
run_vde clean -q --dry-run
if (( rc == 0 )) && [[ "${so_text}" != *"4.855GB"* ]]; then
    test_pass "exit 0, quiet"
else
    test_fail "vde clean -q" "rc=${rc} so=${so_text} se=${se_text}"
fi

test_start "router: 'vde cache' alone is a usage error (2) that names the right command"
run_vde cache
if (( rc == 2 )) && [[ "${se_text}" == *"vde clean"* ]]; then
    test_pass "exit 2, points at vde clean"
else
    test_fail "vde cache" "rc=${rc} se=${se_text}"
fi

for guess in disk df space free gc clear-cache; do
    test_start "did-you-mean: 'vde ${guess}' points at 'vde clean' and still exits 2"
    run_vde ${guess}
    if (( rc == 2 )) && [[ "${se_text}" == *"Unknown command '${guess}'"* && "${se_text}" == *"vde clean"* ]]; then
        test_pass "hint shown"
    else
        test_fail "vde ${guess}" "rc=${rc} se=${se_text}"
    fi
done

test_start "did-you-mean: 'vde build python' points at 'vde rebuild'"
run_vde build python
if (( rc == 2 )) && [[ "${se_text}" == *"vde rebuild"* ]]; then
    test_pass "hint shown"
else
    test_fail "vde build" "rc=${rc} se=${se_text}"
fi

test_start "did-you-mean: an unrelated unknown command gets NO suggestion"
run_vde definitely-not-a-command
if (( rc == 2 )) && [[ "${se_text}" == *"Unknown command 'definitely-not-a-command'"* && "${se_text}" != *"Did you mean"* ]]; then
    test_pass "no false hint"
else
    test_fail "no suggestion" "rc=${rc} se=${se_text}"
fi

test_start "help lists vde clean and the --keep-cache flag"
run_vde help
if [[ "${so_text}" == *"clean"* && "${so_text}" == *"--keep-cache"* ]]; then
    test_pass "both documented in vde help"
else
    test_fail "help" "clean/--keep-cache missing from vde help"
fi

test_start "the router cases leave the repository's modes, owners and state directories as they were"
typeset _repo_after="$(repo_snapshot)"
if [[ "${_repo_after}" == "${_repo_before}" ]]; then
    test_pass "repository unchanged by the router runs"
else
    test_fail "repository changed" "before: ${_repo_before//$'\n'/; } after: ${_repo_after//$'\n'/; }"
fi

#-------------------------------------------------------------------------------
# The isolation helpers themselves (Signet #864)

test_start "router_env_setup puts every cache, lock, state and SSH path under scratch, even when the caller set them"
typeset _bad _v
# A fresh zsh: this suite has already sourced lib/vde-constants, which makes these variables read-only.
_bad="$(SCRATCH="${SCRATCH}" zsh -fc "
    $(functions router_env_setup)
    export VDE_CACHE_DIR=/poison VDE_LOCKS_DIR=/poison VDE_DOCKER_STATE_DIR=/poison VDE_PORT_REGISTRY=/poison \
           VDE_VM_TYPES_CACHE=/poison VDE_SSH_DIR=/poison VDE_SSH_IDENTITY=/poison VDE_SSH_CONFIG=/poison VDE_SSH_KNOWN_HOSTS=/poison
    router_env_setup
    for v in VDE_CACHE_DIR VDE_LOCKS_DIR VDE_DOCKER_STATE_DIR VDE_PORT_REGISTRY VDE_VM_TYPES_CACHE VDE_SSH_DIR VDE_SSH_IDENTITY VDE_SSH_CONFIG VDE_SSH_KNOWN_HOSTS; do
        [[ \"\${(P)v}\" == \"\${SCRATCH}\"/* ]] || print -rn -- \" \${v}\"
    done
" 2>&1)"
if [[ -z "${_bad}" ]]; then
    test_pass "all nine paths are under the scratch directory"
else
    test_fail "router_env_setup" "not redirected:${_bad}"
fi

test_start "the router leaves the caller's SSH files alone (a VDE key at mode 644 under the caller's HOME)"
mkdir -p "${SCRATCH}/home/.ssh/vde" && print -r -- x > "${SCRATCH}/home/.ssh/vde/vde_student" && chmod 644 "${SCRATCH}/home/.ssh/vde/vde_student"
( export HOME="${SCRATCH}/home"; run_vde help )
typeset _ssh_mode="$(stat -c '%a' -- "${SCRATCH}/home/.ssh/vde/vde_student")"
if [[ "${_ssh_mode}" == 644 ]]; then
    test_pass "mode still 644"
else
    test_fail "ssh key mode" "now ${_ssh_mode}"
fi

test_start "build_router_root copies real directories and only the top-level files of data/, whatever data/ is"
typeset _fs="${SCRATCH}/fx-src" _fe="${SCRATCH}/fx-ext" _fd="${SCRATCH}/fx-dst"
mkdir -p "${_fs}/bin" "${_fs}/lib" "${_fs}/configs" "${_fs}/scripts" "${_fe}/svc-db"
print -r -- a > "${_fs}/bin/vde"; print -r -- '{}' > "${_fe}/vm-types.json"; print -r -- big > "${_fe}/svc-db/ibdata"
ln -s "${_fe}" "${_fs}/data"
build_router_root "${_fs}" "${_fd}"
if [[ -d "${_fd}/data" && ! -L "${_fd}/data" && -f "${_fd}/data/vm-types.json" && ! -e "${_fd}/data/svc-db" && -f "${_fd}/bin/vde" ]]; then
    test_pass "data/ is a real directory with the files only"
else
    test_fail "build_router_root" "link=$([[ -L ${_fd}/data ]] && print yes || print no) svc-db=$([[ -e ${_fd}/data/svc-db ]] && print copied || print absent)"
fi

test_start "repo_snapshot fails, and says so, when it cannot read the repository"
typeset _snap _snap_rc
_snap="$(repo_snapshot "${SCRATCH}/no-such-root" 2>&1)"; _snap_rc=$?
if (( _snap_rc != 0 )) && [[ "${_snap}" == *ERROR* ]]; then
    test_pass "an unreadable root is an error, not 'absent'"
else
    test_fail "repo_snapshot" "rc=${_snap_rc} out=${_snap//$'\n'/; }"
fi

test_start "repo_snapshot sees a mode change in a nested directory the router could touch"
typeset _sr="${SCRATCH}/snap-root"
mkdir -p "${_sr}/data" "${_sr}/logs" "${_sr}/scripts/setup" "${_sr}/env-files"
typeset _s1="$(repo_snapshot "${_sr}")"
chmod 700 "${_sr}/scripts/setup" "${_sr}/env-files"
typeset _s2="$(repo_snapshot "${_sr}")"
if [[ "${_s1}" != "${_s2}" ]]; then
    test_pass "the change shows in the snapshot"
else
    test_fail "repo_snapshot" "a chmod of scripts/setup and env-files went unseen"
fi

echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
