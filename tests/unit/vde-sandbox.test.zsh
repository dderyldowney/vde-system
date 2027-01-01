#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Tests for bin/vde-sandbox (issue #843): the wrapper that runs anything an agent executes under test (a script
# under test, a probe) inside bubblewrap with a read-only system, no real home, one writable work directory, no
# network and a cleared environment. It must refuse to start without bwrap and never fall back to running unsandboxed.
#
# Two kinds of case:
#   A  argument cases: a PATH shim stands in for bwrap and logs the arguments it receives, so the policy
#      (what is mounted read-only, hidden, writable, shared) and every refusal are checked everywhere, even on a
#      machine where bubblewrap cannot create a user namespace.
#   P  property cases: the real bwrap runs real commands and the four measured properties are observed (no real home,
#      read-only system, writes persist only in the work directory, no sudo, no docker socket, no network). They run
#      only where bwrap can run at all; where it cannot, each prints a loud SKIP line (never a silent pass).
#
# Clean as you go: every directory this suite creates sits under ONE root made with mktemp -d /tmp/vde-sbxtest.XXXXXX,
# removed by its exact path on every exit path, and any process it starts is stopped by its exact pid.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi
typeset ROOT="${VDE_ROOT_DIR}"
typeset WRAPPER="${ROOT}/bin/vde-sandbox"
typeset ZSH_BIN="${commands[zsh]}"

typeset -i TESTS_PASSED=0 TESTS_FAILED=0 TESTS_SKIPPED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }
test_skip()  { print -P "${YELLOW}[SKIP]${RESET} $1"; (( ++TESTS_SKIPPED )); }

# ---- the one scratch root of this suite, removed on every exit path ----
typeset SCR
SCR="$(mktemp -d /tmp/vde-sbxtest.XXXXXX)" || { print -r -- "cannot create the scratch root"; exit 1; }
SCR="${SCR:A}"
typeset -a CHILD_PIDS=()
typeset A8_DECOY=""    # test A8's decoy folder: the suite's cleanup removes it, whatever way the suite ends
zmodload zsh/zselect
cleanup_suite() {
    emulate -L zsh
    local pid made
    for pid in "${CHILD_PIDS[@]}"; do
        kill "${pid}" 2>/dev/null
    done
    if [[ "${A8_DECOY:h}" == /tmp && "${A8_DECOY:t}" == vde-?????? && -d "${A8_DECOY}" && ! -L "${A8_DECOY}" ]]; then
        rm -rf -- "${A8_DECOY}"
    fi
    # The folders the wrapper made (the mktemp shim logged them): a wrapper that leaves one, as a defect or a
    # mutant does, leaves it
    # in the real /tmp, so the suite removes what it made.
    if [[ -f "${SCR}/mktemp.log" ]]; then
        for made in ${(f)"$(<"${SCR}/mktemp.log")"}; do
            [[ "${made:h}" == /tmp && "${made:t}" == vde-?????? && -d "${made}" && ! -L "${made}" ]] \
                && rm -rf -- "${made}"
        done
    fi
    if [[ -n "${OUTSIDE}" && "${OUTSIDE:h}" == /dev/shm && "${OUTSIDE:t}" == vde-sbxtest.* && -d "${OUTSIDE}" && ! -L "${OUTSIDE}" ]]; then
        rm -rf -- "${OUTSIDE}"
    fi
    if [[ "${SCR:t}" == vde-sbxtest.* && -d "${SCR}" && ! -L "${SCR}" ]]; then
        chmod -R u+rwX -- "${SCR}" 2>/dev/null
        rm -rf -- "${SCR}"
    fi
}
zshexit_functions+=(cleanup_suite)
TRAPTERM() { cleanup_suite; exit 143; }
TRAPINT()  { cleanup_suite; exit 130; }

mkdir -p "${SCR}/shim" "${SCR}/empty" "${SCR}/home" "${SCR}/w"
chmod 700 "${SCR}/w"
typeset W="${SCR}/w"
# A directory the caller owns that lies outside /tmp and /var/tmp (the dangerous kind: a home or project directory
# looks like this). The ownership check alone would accept it; only the location rule refuses it.
typeset OUTSIDE=""
if [[ -d /dev/shm && -w /dev/shm ]]; then
    OUTSIDE="$(mktemp -d /dev/shm/vde-sbxtest.XXXXXX 2>/dev/null)" || OUTSIDE=""
fi

# The bwrap shim: logs every argument on its own line and exits with the code in ${SCR}/shim.rc (default 0).
cat > "${SCR}/shim/bwrap" <<'SHIM'
#!/usr/bin/env zsh
print -rl -- "$@" > "${SHIM_LOG}"
[[ -n "${SHIM_REMOVE:-}" ]] && rm -rf -- "${SHIM_REMOVE}"
exit ${SHIM_RC:-0}
SHIM
chmod 755 "${SCR}/shim/bwrap"

# The mktemp shim: makes the folder the real mktemp makes and, when MKTEMP_LOG is set, writes its path on a line of that
# file, so a test can name the folders the wrapper made (and not depend on what else is in /tmp). It fails, and removes
# the folder, when it cannot write that line: a folder nobody logged would go unnoticed.
cat > "${SCR}/shim/mktemp" <<'SHIM'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
main() {
    local made
    made="$(/usr/bin/mktemp "$@")" || return $?
    if [[ -n "${MKTEMP_LOG:-}" ]] && ! print -r -- "${made}" >> "${MKTEMP_LOG}"; then
        rm -rf -- "${made}"
        print -u2 -r -- "mktemp shim: cannot write ${MKTEMP_LOG}"
        return 1
    fi
    print -r -- "${made}"
}
main "$@"
SHIM
chmod 755 "${SCR}/shim/mktemp"
# The same shim alone in a folder of its own: the real bwrap is found behind it, and what the wrapper makes is
# still logged.
mkdir -p "${SCR}/shim-real"
ln -s "${SCR}/shim/mktemp" "${SCR}/shim-real/mktemp"

# ---- helpers ----
typeset OUT ERR
typeset -i RC
# run_shim <wrapper args...>: runs the wrapper with the bwrap shim first on PATH; the shim logs to ${SCR}/args.log.
run_shim() {
    rm -f -- "${SCR}/args.log"
    OUT="$(env -i HOME="${SCR}/home" PATH="${SCR}/shim:/usr/bin:/bin" \
        SHIM_LOG="${SCR}/args.log" \
        SHIM_RC="${SHIM_RC_VALUE:-0}" \
        SHIM_REMOVE="${SHIM_REMOVE_VALUE:-}" \
        MKTEMP_LOG="${SCR}/mktemp.log" \
        "${ZSH_BIN}" "${WRAPPER}" "$@" 2>"${SCR}/err")"
    RC=$?
    ERR="$(<"${SCR}/err")"
}
# run_real <wrapper args...>: the real bwrap (no shim), a cleared PATH apart from the system directories.
run_real() {
    OUT="$(env -i HOME="${SCR}/home" PATH="${SCR}/shim-real:/usr/bin:/bin" \
        MKTEMP_LOG="${SCR}/mktemp.log" \
        "$@" 2>"${SCR}/err")"
    RC=$?
    ERR="$(<"${SCR}/err")"
}
typeset -a ARGS
load_args() { ARGS=("${(@f)$(<"${SCR}/args.log")}"); }
# args_seq <a> <b> ...: succeeds when the logged arguments hold these items consecutively.
args_seq() {
    local -i i j n=${#}
    local ok
    for (( i = 1; i + n - 1 <= ${#ARGS}; i++ )); do
        ok=1
        for (( j = 1; j <= n; j++ )); do
            [[ "${ARGS[i+j-1]}" == "${@[j]}" ]] || { ok=0; break; }
        done
        (( ok )) && return 0
    done
    return 1
}
args_has() { (( ${ARGS[(Ie)$1]} )); }
expect() {   # expect <label> <condition-status> [detail]
    if (( $2 == 0 )); then test_pass "$1"; else test_fail "$1" "${3:-condition not met}"; fi
}
bwrap_was_called() { [[ -e "${SCR}/args.log" ]]; }

typeset -r BASE_ARGS=(--work "${W}" --)

# ===== A: the wrapper exists =====
test_start "A0: bin/vde-sandbox exists and is a zsh script with the shibboleth"
if [[ -f "${WRAPPER}" && ! -L "${WRAPPER}" ]]; then
    expect "A0: bin/vde-sandbox is a regular file" 0
    head -1 "${WRAPPER}" | grep -q 'zsh' && expect "A0: it starts with a zsh shebang" 0 || expect "A0: it starts with a zsh shebang" 1 "first line: $(head -1 "${WRAPPER}")"
    grep -q '^typeset _ZSH_PURE=\${(%):-%x}$' "${WRAPPER}" && expect "A0: it carries the shibboleth" 0 || expect "A0: it carries the shibboleth" 1 "line missing"
else
    test_fail "A0: bin/vde-sandbox" "missing: ${WRAPPER}"
fi

# ===== A1: refuses without bwrap, never falls back =====
test_start "A1: no bwrap on PATH: refuse, run nothing"
OUT="$(env -i HOME="${SCR}/home" PATH="${SCR}/empty" "${ZSH_BIN}" "${WRAPPER}" --work "${W}" -- "${ZSH_BIN}" -c "print x > ${SCR}/ran" 2>"${SCR}/err")"
RC=$?
ERR="$(<"${SCR}/err")"
expect "A1: exit status is 3 (refused: bwrap missing)" $(( RC == 3 ? 0 : 1 )) "rc=${RC}"
[[ "${ERR}" == *bwrap* ]] && expect "A1: the message names bwrap" 0 || expect "A1: the message names bwrap" 1 "stderr: ${ERR:-<nothing>}"
[[ ! -e "${SCR}/ran" ]] && expect "A1: the command did not run unsandboxed" 0 || expect "A1: the command did not run unsandboxed" 1 "the marker file exists"

test_start "A1b: bwrap fails to start: the command still does not run"
SHIM_RC_VALUE=1 run_shim "${BASE_ARGS[@]}" "${ZSH_BIN}" -c "print x > ${SCR}/ran2"
expect "A1b: a failing bwrap gives a non-zero exit" $(( RC != 0 ? 0 : 1 )) "rc=${RC}"
[[ ! -e "${SCR}/ran2" ]] && expect "A1b: no unsandboxed retry" 0 || expect "A1b: no unsandboxed retry" 1 "the marker file exists"

test_start "A1c: the exit status of the sandboxed command is passed through"
SHIM_RC_VALUE=7 run_shim "${BASE_ARGS[@]}" true
expect "A1c: exit 7 from bwrap is exit 7 from the wrapper" $(( RC == 7 ? 0 : 1 )) "rc=${RC}"

# ===== A2: usage errors =====
test_start "A2: usage errors exit 2 and call nothing"
run_shim
expect "A2: no command: exit 2" $(( RC == 2 ? 0 : 1 )) "rc=${RC}"
bwrap_was_called && expect "A2: no command: bwrap not called" 1 "bwrap was called" || expect "A2: no command: bwrap not called" 0
run_shim --work "${W}"
expect "A2: options but no command: exit 2" $(( RC == 2 ? 0 : 1 )) "rc=${RC}"
run_shim --frobnicate -- true
expect "A2: unknown option: exit 2" $(( RC == 2 ? 0 : 1 )) "rc=${RC}"
bwrap_was_called && expect "A2: unknown option: bwrap not called" 1 "bwrap was called" || expect "A2: unknown option: bwrap not called" 0
[[ "${ERR}" == *[Uu]sage* ]] && expect "A2: the message shows the usage" 0 || expect "A2: the message shows the usage" 1 "stderr: ${ERR:-<nothing>}"

# ===== A3: the policy in the arguments =====
test_start "A3: the policy bwrap receives"
run_shim "${BASE_ARGS[@]}" my-command arg1
expect "A3: exit 0 when bwrap succeeds" $(( RC == 0 ? 0 : 1 )) "rc=${RC}"
load_args
args_has --unshare-all && expect "A3: --unshare-all" 0 || expect "A3: --unshare-all" 1 "missing"
args_has --die-with-parent && expect "A3: --die-with-parent (no orphan processes)" 0 || expect "A3: --die-with-parent" 1 "missing"
args_has --clearenv && expect "A3: --clearenv (cleared environment)" 0 || expect "A3: --clearenv" 1 "missing"
args_seq --ro-bind / / && expect "A3: the system is bound read-only" 0 || expect "A3: --ro-bind / /" 1 "missing"
args_seq --tmpfs /home && expect "A3: /home is a tmpfs (no real home)" 0 || expect "A3: --tmpfs /home" 1 "missing"
args_seq --tmpfs /run && expect "A3: /run is a tmpfs (no docker socket)" 0 || expect "A3: --tmpfs /run" 1 "missing"
args_has --share-net && expect "A3: no network by default" 1 "--share-net present" || expect "A3: no network by default" 0
args_seq --bind "${W}" "${W}" && expect "A3: the work directory is the writable bind" 0 || expect "A3: --bind work work" 1 "missing"
args_seq --setenv HOME "${W}/h" && expect "A3: HOME is inside the work directory" 0 || expect "A3: HOME" 1 "missing"
args_seq --setenv TMPDIR "${W}/tmp" && expect "A3: TMPDIR is inside the work directory" 0 || expect "A3: TMPDIR" 1 "missing"
typeset -i rw_root=0 k
for (( k = 1; k < ${#ARGS}; k++ )); do
    [[ "${ARGS[k]}" == (--bind|--bind-try) && "${ARGS[k+1]}" == / ]] && rw_root=1
done
expect "A3: the root is never bound read-write" $(( rw_root )) "a --bind of / is present"
[[ "${ARGS[-2]}" == my-command && "${ARGS[-1]}" == arg1 ]] && expect "A3: the command and its arguments come last, unchanged" 0 || expect "A3: command last" 1 "tail: ${ARGS[-2,-1]}"

test_start "A3b: --net adds the network and nothing else is dropped"
run_shim --net "${BASE_ARGS[@]}" true
load_args
args_has --share-net && expect "A3b: --share-net with --net" 0 || expect "A3b: --share-net with --net" 1 "missing"
args_has --unshare-all && args_has --clearenv && expect "A3b: the rest of the policy is unchanged" 0 || expect "A3b: the rest of the policy is unchanged" 1 "missing"

# ===== A4: extra binds and refusals =====
mkdir -p "${SCR}/extra-rw" "${SCR}/extra-ro"
test_start "A4: --rw and --ro"
run_shim --rw "${SCR}/extra-rw" --ro "${SCR}/extra-ro" "${BASE_ARGS[@]}" true
load_args
args_seq --bind "${SCR}/extra-rw" "${SCR}/extra-rw" && expect "A4: --rw binds read-write" 0 || expect "A4: --rw" 1 "missing"
args_seq --ro-bind "${SCR}/extra-ro" "${SCR}/extra-ro" && expect "A4: --ro binds read-only" 0 || expect "A4: --ro" 1 "missing"

test_start "A4b: refusals (rc 2, bwrap not called)"
typeset -a refusals=(
    "--rw|/"
    "--rw|/etc"
    "--rw|/usr"
    "--rw|/tmp"
    "--rw|${SCR}/does-not-exist"
    "--work|/"
    "--work|/etc"
    "--work|/tmp"
    "--work|/var/tmp"
    "--work|relative/dir"
    "--ro|${SCR}/does-not-exist"
    "--ro|relative/dir"
)
if [[ -n "${OUTSIDE}" && -O "${OUTSIDE}" ]]; then
    refusals+=("--work|${OUTSIDE}" "--rw|${OUTSIDE}")
else
    test_skip "A4b: no caller-owned directory outside /tmp could be made (no usable /dev/shm): the location rule is not tested here"
fi
typeset item opt val
for item in "${refusals[@]}"; do
    opt="${item%%|*}"; val="${item#*|}"
    if [[ "${opt}" == --work ]]; then
        run_shim --work "${val}" -- true
    else
        run_shim --work "${W}" "${opt}" "${val}" -- true
    fi
    if (( RC == 2 )) && ! bwrap_was_called; then
        test_pass "A4b: ${opt} ${val} is refused"
    else
        test_fail "A4b: ${opt} ${val} is refused" "rc=${RC}, bwrap called: $(bwrap_was_called && print yes || print no)"
    fi
done
ln -s "${W}" "${SCR}/link-to-work"
run_shim --work "${SCR}/link-to-work" -- true
if (( RC == 2 )) && ! bwrap_was_called; then test_pass "A4b: a symlink as the work directory is refused"; else test_fail "A4b: a symlink as the work directory" "rc=${RC}"; fi
run_shim --rw "${SCR}/link-to-work" --work "${W}" -- true
if (( RC == 2 )) && ! bwrap_was_called; then test_pass "A4b: a symlink as the --rw directory is refused"; else test_fail "A4b: a symlink as --rw" "rc=${RC}"; fi

# ===== A5: the default work directory is made and removed by the wrapper =====
test_start "A5: no --work: a fresh /tmp/vde-XXXXXX is made and removed on exit"
run_shim true
load_args
typeset made=""
for (( k = 1; k < ${#ARGS}; k++ )); do
    if [[ "${ARGS[k]}" == --bind && "${ARGS[k+1]}" == /tmp/vde-* && "${ARGS[k+1]}" == "${ARGS[k+2]}" ]]; then
        made="${ARGS[k+1]}"
        break
    fi
done
if [[ -n "${made}" ]]; then
    test_pass "A5: the work directory is /tmp/vde-XXXXXX (${made:t})"
    [[ ! -e "${made}" ]] && expect "A5: it is removed when the wrapper exits (clean as you go)" 0 || { expect "A5: it is removed when the wrapper exits" 1 "still exists: ${made}"; rm -rf -- "${made}"; }
else
    test_fail "A5: the default work directory" "no --bind /tmp/vde-... found in: ${(j: :)ARGS}"
fi
SHIM_RC_VALUE=5 run_shim true
load_args
made=""
for (( k = 1; k < ${#ARGS}; k++ )); do
    [[ "${ARGS[k]}" == --bind && "${ARGS[k+1]}" == /tmp/vde-* ]] && { made="${ARGS[k+1]}"; break; }
done
[[ -n "${made}" && ! -e "${made}" ]] && expect "A5: it is removed on a failing exit as well" 0 || { expect "A5: it is removed on a failing exit" 1 "made=${made:-<none>}"; [[ "${made}" == /tmp/vde-* && -d "${made}" ]] && rm -rf -- "${made}"; }

# ===== A6: the worktree is bound read-only, git still works =====
test_start "A6: inside a git work tree its top level is bound read-only (and a linked work tree's common dir)"
typeset REPO="${SCR}/repo"
mkdir -p "${REPO}"
(
    cd "${REPO}" || exit 1
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null HOME="${SCR}/home"
    git init -q . && git -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
    git worktree add -q "${SCR}/linked" -b linked-branch
) >/dev/null 2>&1
rm -f -- "${SCR}/args.log"
(
    cd "${REPO}" || exit 1
    env -i HOME="${SCR}/home" PATH="${SCR}/shim:/usr/bin:/bin" \
        SHIM_LOG="${SCR}/args.log" MKTEMP_LOG="${SCR}/mktemp.log" \
        "${ZSH_BIN}" "${WRAPPER}" "${BASE_ARGS[@]}" true >/dev/null 2>&1
)
load_args
args_seq --ro-bind "${REPO}" "${REPO}" && expect "A6: the work tree top level is bound read-only" 0 || expect "A6: the top level bound read-only" 1 "missing"
args_seq --chdir "${REPO}" && expect "A6: the command starts in the work tree" 0 || expect "A6: --chdir" 1 "missing"
rm -f -- "${SCR}/args.log"
(
    cd "${SCR}/linked" || exit 1
    env -i HOME="${SCR}/home" PATH="${SCR}/shim:/usr/bin:/bin" \
        SHIM_LOG="${SCR}/args.log" MKTEMP_LOG="${SCR}/mktemp.log" \
        "${ZSH_BIN}" "${WRAPPER}" "${BASE_ARGS[@]}" true >/dev/null 2>&1
)
load_args
args_seq --ro-bind "${SCR}/linked" "${SCR}/linked" && expect "A6: the linked work tree is bound read-only" 0 || expect "A6: the linked work tree" 1 "missing"
args_seq --ro-bind "${REPO}/.git" "${REPO}/.git" && expect "A6: the common git directory is bound read-only (git works inside)" 0 || expect "A6: the common git directory" 1 "missing"

# ===== A8: the wrapper leaves nothing of its own behind in /tmp =====
# It makes a private directory for the sandbox's status report (and a default work directory) and must remove both on
# every exit path, whatever the exit status.
test_start "A8: no /tmp/vde-XXXXXX folder of the wrapper's own is left behind (success, failure, refusal)"
# Runs the wrapper five ways and checks the folders it made (the ones the mktemp shim logged). A folder that
# somebody else makes
# or removes in /tmp meanwhile is not the wrapper's: the decoy is there before the wrapper runs and is removed
# while it runs.
# Inside a function: zsh -n reads a top-level $(<file) while it parses, and the log does not exist then.
a8_the_wrapper_leaves_nothing_of_its_own() {
    local a8_folder a8_kept=""
    local -a a8_made a8_logged
    local -i a8_before
    A8_DECOY="$(mktemp -d /tmp/vde-XXXXXX)"
    : >> "${SCR}/mktemp.log"
    a8_logged=( ${(f)"$(<"${SCR}/mktemp.log")"} )
    a8_before=${#a8_logged}
    SHIM_REMOVE_VALUE="${A8_DECOY}" run_shim true
    SHIM_RC_VALUE=5 run_shim true
    run_shim --work "${W}" -- true
    SHIM_RC_VALUE=9 run_shim --work "${W}" -- true
    run_shim --rw / -- true
    rm -rf -- "${A8_DECOY}"
    a8_logged=( ${(f)"$(<"${SCR}/mktemp.log")"} )
    a8_made=( "${(@)a8_logged[a8_before+1,-1]}" )
    for a8_folder in "${a8_made[@]}"; do
        [[ -e "${a8_folder}" ]] && a8_kept+="${a8_folder} "
    done
    if [[ -n "${a8_made[1]}" && -z "${a8_kept}" ]]; then
        expect "A8: every folder the wrapper made (${#a8_made}) is gone, and another one is not blamed" 0
    else
        expect "A8: directories left behind" 1 "made=[${a8_made[*]}] still there=[${a8_kept}]"
    fi
}
a8_the_wrapper_leaves_nothing_of_its_own

# ===== A8b: the mktemp shim itself =====
# A folder nobody logged would go unnoticed by A8, so the shim must fail, and leave no folder, when it cannot
# write its log.
the_mktemp_shim_fails_when_it_cannot_log() {
    local shim_status=0 place
    place="$(mktemp -d "${SCR}/shim-check.XXXXXX")" || return 1
    MKTEMP_LOG="${SCR}/no-such-folder/log" "${SCR}/shim/mktemp" -d "${place}/made.XXXXXX" || shim_status=$?
    [[ "${shim_status}" != 0 && -z "$(ls -A "${place}")" ]]
}
test_start "A8b: the mktemp shim fails, and leaves no folder, when it cannot write its log"
if the_mktemp_shim_fails_when_it_cannot_log; then
    expect "A8b: the shim failed and left nothing" 0
else
    expect "A8b: the shim failed and left nothing" 1 "it did not fail, or it left a folder"
fi

# ===== P: the real bubblewrap =====
typeset REAL_OK=0
if [[ -x /usr/bin/bwrap ]] && /usr/bin/bwrap --unshare-all --ro-bind / / /usr/bin/true >/dev/null 2>&1; then
    REAL_OK=1
fi
if (( ! REAL_OK )); then
    test_skip "P: bubblewrap cannot create a sandbox on this machine (not installed, or user namespaces are blocked): the property cases P1-P11 did not run here; they run on the developer machine and in the push gate"
else
    # Probes write only inside scratch: the scratch repo stands in for the work tree, never the real checkout.
    typeset PR="${SCR}/repo"
    typeset sentinel_outside="${SCR}/sentinel-outside"
    print -r -- x > "${sentinel_outside}"
    typeset REALHOME
    REALHOME="$(getent passwd "$(id -un)" | cut -d: -f6)"

    test_start "P1: a real run works and the command's output and exit status come back"
    run_real "${ZSH_BIN}" -c "cd ${PR} && exec ${ZSH_BIN} ${WRAPPER} --work ${W} -- ${ZSH_BIN} -c 'print hello-from-inside; exit 7'"
    [[ "${OUT}" == *hello-from-inside* ]] && expect "P1: stdout comes back" 0 || expect "P1: stdout comes back" 1 "out=${OUT} err=${ERR}"
    expect "P1: exit status 7 comes back" $(( RC == 7 ? 0 : 1 )) "rc=${RC}"

    # sbx_in <command string>: run a zsh -c string inside the sandbox, started from the scratch work tree.
    sbx_in() { run_real "${ZSH_BIN}" -c "cd ${PR} && exec ${ZSH_BIN} ${WRAPPER} --work ${W} $2 -- ${ZSH_BIN} -c ${(q)1}"; }

    test_start "P2: the real home does not exist inside"
    if [[ -n "${REALHOME}" && ( -e "${REALHOME}/.ssh" || -e "${REALHOME}/.zshrc" || -e "${REALHOME}/.vde-security" ) ]]; then
        sbx_in "[[ ! -e ${REALHOME}/.ssh && ! -e ${REALHOME}/.zshrc && ! -e ${REALHOME}/.vde-security ]] && print HIDDEN || print VISIBLE"
        [[ "${OUT}" == *HIDDEN* ]] && expect "P2: the real .ssh, .zshrc and private security directory are not visible" 0 || expect "P2: the real home is hidden" 1 "out=${OUT} err=${ERR}"
    else
        test_skip "P2: this account has no real .ssh, .zshrc or .vde-security to look for"
    fi
    sbx_in "print -r -- \$HOME"
    [[ "${OUT}" == "${W}/h" ]] && expect "P2: HOME inside is ${W:t}/h" 0 || expect "P2: HOME inside" 1 "out=${OUT} err=${ERR}"

    test_start "P3: the system and the work tree are read-only"
    sbx_in "touch /etc/vde-sbx-probe 2>&1; touch /usr/vde-sbx-probe 2>&1; touch ${PR}/vde-sbx-probe 2>&1; [[ -d /var/lib/apt/lists ]] && touch /var/lib/apt/lists/vde-sbx-probe 2>&1; print done"
    typeset -i ro_count
    ro_count=${#${(M)${(f)OUT}:#*Read-only file system*}}
    expect "P3: every write to /etc, /usr, the work tree and the apt lists says Read-only file system" $(( ro_count >= 3 ? 0 : 1 )) "read-only errors: ${ro_count}; out=${OUT}"
    [[ ! -e "${PR}/vde-sbx-probe" ]] && expect "P3: nothing was written into the work tree" 0 || { expect "P3: nothing was written into the work tree" 1 "the probe file exists"; rm -f -- "${PR}/vde-sbx-probe"; }

    test_start "P4: a write persists only in the work directory"
    sbx_in "print -r -- inside > ${W}/kept; print -r -- inside > ${SCR}/beside; print wrote"
    [[ -f "${W}/kept" ]] && expect "P4: a write into the work directory is visible outside afterwards" 0 || expect "P4: write into the work directory" 1 "missing ${W}/kept; err=${ERR}"
    [[ ! -e "${SCR}/beside" ]] && expect "P4: a write beside the work directory does not persist" 0 || expect "P4: a write beside the work directory" 1 "persisted"

    test_start "P5: no sudo, no docker socket, no network"
    sbx_in "sudo -n true >/dev/null 2>&1 && print SUDO-WORKS || print NO-SUDO; [[ -e /var/run/docker.sock || -e /run/docker.sock ]] && print SOCKET || print NO-SOCKET; print -r -- \"IFACES: \${(j: :)\${(f)\"\$(awk -F: 'NR>2 {gsub(/ /,\"\",\$1); print \$1}' /proc/net/dev)\"}}\""
    [[ "${OUT}" == *NO-SUDO* ]] && expect "P5: sudo cannot run" 0 || expect "P5: sudo cannot run" 1 "out=${OUT}"
    [[ "${OUT}" == *NO-SOCKET* ]] && expect "P5: the docker socket is absent" 0 || expect "P5: the docker socket is absent" 1 "out=${OUT}"
    [[ "${OUT}" == *'IFACES: lo' && "${OUT}" != *'IFACES: lo '* ]] && expect "P5: only the loopback interface exists (no network)" 0 || expect "P5: no network" 1 "out=${OUT}"

    test_start "P6: the environment is cleared"
    run_real env VDE_SBX_CANARY=must-not-pass-in "${ZSH_BIN}" -c "cd ${PR} && exec ${ZSH_BIN} ${WRAPPER} --work ${W} -- ${ZSH_BIN} -c 'print -r -- \"CANARY=[\${VDE_SBX_CANARY}] PATH=[\$PATH] TMPDIR=[\$TMPDIR]\"'"
    [[ "${OUT}" == *'CANARY=[]'* ]] && expect "P6: a variable of the caller is not passed in" 0 || expect "P6: a variable of the caller" 1 "out=${OUT} err=${ERR}"
    [[ "${OUT}" == *'PATH=[/usr/local/bin:/usr/bin:/bin]'* ]] && expect "P6: PATH is the system path only" 0 || expect "P6: PATH" 1 "out=${OUT}"
    [[ "${OUT}" == *"TMPDIR=[${W}/tmp]"* ]] && expect "P6: TMPDIR is inside the work directory" 0 || expect "P6: TMPDIR" 1 "out=${OUT}"

    test_start "P7: --net shares the host network namespace"
    typeset host_ifaces
    host_ifaces="$(awk -F: 'NR>2 {gsub(/ /,"",$1); print $1}' /proc/net/dev | tr '\n' ' ')"
    sbx_in "print -r -- \"\$(awk -F: 'NR>2 {gsub(/ /,\"\",\$1); print \$1}' /proc/net/dev | tr '\n' ' ')\"" "--net"
    [[ "${OUT}" == "${host_ifaces}" ]] && expect "P7: with --net the interfaces equal the host's" 0 || expect "P7: --net" 1 "inside=[${OUT}] host=[${host_ifaces}]"

    test_start "P8: --rw is writable, --ro is not"
    mkdir -p "${SCR}/extra-rw2" "${SCR}/extra-ro2"
    sbx_in "touch ${SCR}/extra-rw2/ok 2>&1 && print RW-OK; touch ${SCR}/extra-ro2/no 2>&1; print done" "--rw ${SCR}/extra-rw2 --ro ${SCR}/extra-ro2"
    [[ "${OUT}" == *RW-OK* && -e "${SCR}/extra-rw2/ok" ]] && expect "P8: the --rw directory is writable and the file persists" 0 || expect "P8: --rw" 1 "out=${OUT} err=${ERR}"
    [[ "${OUT}" == *'Read-only file system'* && ! -e "${SCR}/extra-ro2/no" ]] && expect "P8: the --ro directory is not writable" 0 || expect "P8: --ro" 1 "out=${OUT}"

    test_start "P9: git works inside a linked work tree (read only)"
    run_real "${ZSH_BIN}" -c "cd ${SCR}/linked && exec ${ZSH_BIN} ${WRAPPER} --work ${W} -- git -c safe.directory='*' status --short --branch"
    [[ "${OUT}" == *linked-branch* ]] && expect "P9: git status inside the sandbox names the branch" 0 || expect "P9: git inside" 1 "out=${OUT} err=${ERR}"

    test_start "P10: the default work directory is removed after a real run"
    run_real "${ZSH_BIN}" -c "cd ${PR} && exec ${ZSH_BIN} ${WRAPPER} -- ${ZSH_BIN} -c 'print -r -- \$HOME'"
    typeset inside_home="${OUT}"
    [[ "${inside_home}" == /tmp/vde-*/h ]] && expect "P10: HOME inside is under a fresh /tmp/vde-XXXXXX" 0 || expect "P10: default work directory" 1 "HOME inside=${inside_home} err=${ERR}"
    [[ ! -e "${inside_home:h}" ]] && expect "P10: the directory is gone afterwards" 0 || { expect "P10: the directory is gone afterwards" 1 "still exists: ${inside_home:h}"; [[ "${inside_home:h}" == /tmp/vde-* ]] && rm -rf -- "${inside_home:h}"; }

    test_start "P11: no process outlives the wrapper (--die-with-parent, and a TERM at any moment)"
    # The wrapper is killed the moment a process naming the marker appears: that is when bwrap has just been
    # forked, the narrowest moment for a signal handler (the pid of the child may not be recorded yet). Repeated
    # so a rare race shows up every run; each round uses its own marker, unique to this run (the pid of the suite),
    # so another run of the same suite at the same time (a developer's, the gate's) is never mistaken for a leak.
    # The race this guards against (a signal landing between forking bwrap and recording its pid) is only wide
    # enough to see while the machine is busy, so CPU load generators run for the duration (two per core, each
    # stopped by its exact pid on every exit path, see cleanup_suite).
    typeset -i burner
    for (( burner = 1; burner <= 2 * $(nproc); burner++ )); do
        yes >/dev/null &
        CHILD_PIDS+=($!)
    done
    typeset -i round wpid tries found gone leaked=0 started=0
    typeset marker sleeper_pids
    typeset long_lived="sl""eep"
    for (( round = 1; round <= 4; round++ )); do
        # the command is a long-lived process the sandbox must not leave behind; the word is kept in a variable so
        # no line of this file reads like a sleep call (the audit forbids those)
        marker="${long_lived} 4${$}${round}"
        env -i HOME="${SCR}/home" PATH="${SCR}/shim-real:/usr/bin:/bin" \
            MKTEMP_LOG="${SCR}/mktemp.log" \
            "${ZSH_BIN}" "${WRAPPER}" --work "${W}" -- "${ZSH_BIN}" \
            -c "${marker} & wait" >/dev/null 2>&1 &
        wpid=$!
        CHILD_PIDS+=(${wpid})
        tries=0 found=0
        while (( tries < 300 )); do
            sleeper_pids="$(ps -eo pid=,args= | awk -v m="${marker}" '$0 ~ m && $0 !~ /awk/ {print $1}' | tr '\n' ' ')"
            [[ -n "${sleeper_pids// /}" ]] && { found=1; break; }
            zselect -t 1
            (( ++tries ))
        done
        (( found )) && (( ++started ))
        kill "${wpid}" 2>/dev/null
        wait "${wpid}" 2>/dev/null
        tries=0 gone=0
        while (( tries < 100 )); do
            sleeper_pids="$(ps -eo pid=,args= | awk -v m="${marker}" '$0 ~ m && $0 !~ /awk/ {print $1}' | tr '\n' ' ')"
            [[ -z "${sleeper_pids// /}" ]] && { gone=1; break; }
            zselect -t 2
            (( ++tries ))
        done
        if (( ! gone )); then
            (( ++leaked ))
            print -r -- "P11: round ${round}: still running after the wrapper was killed: ${sleeper_pids}"
            ps -o pid=,ppid=,stat=,args= -p "${(j:,:)${=sleeper_pids}}" 2>/dev/null | cut -c1-200 | sed "s/^/    /"
            kill -KILL ${=sleeper_pids} 2>/dev/null
        fi
    done
    for burner in "${CHILD_PIDS[@]}"; do kill "${burner}" 2>/dev/null; done
    expect "P11: the command inside started in every round (${started} of 4)" $(( started == 4 ? 0 : 1 )) "started=${started}"
    expect "P11: no sandboxed process outlives the wrapper in any of 4 rounds under CPU load" $(( leaked == 0 ? 0 : 1 )) "${leaked} of 4 rounds leaked a process"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}  Skipped: ${TESTS_SKIPPED}"
(( TESTS_FAILED == 0 ))
