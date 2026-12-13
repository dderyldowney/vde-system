#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# Hermetic: the gate exports the private word list path and the maintainer may set the require flag; this suite runs a gate-tree stub in fixtures.
vde_test_env_clear_private_list

# Unit Tests: lib/vde-gate-commits on its own (issue #781, phase 2 of #879).
#
# tests/unit/pre-push-gate-commits.test.zsh covers the whole orchestrator, but two of its cases wait for an
# interrupted gate and take about a minute each, which is too slow to judge a mutant with. This suite runs
# the two library functions directly, with a stub gate-tree, in a few seconds, so tests/mutations/gate-stamp.mut can
# break each guard of lib/vde-gate-commits and see a test fail. Nothing real is run: no container, no network,
# every fixture lives in the scratch area.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
fi

# Fixture isolation (Signet #656): the GIT_* variables that select a repository would send the fixtures into the
# ENCLOSING repository; the ones that inject config or hooks are dropped too.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_POL_STAMP_TTL

typeset TESTS_PASSED=0
typeset TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; ((TESTS_PASSED++)); return 0; }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; ((TESTS_FAILED++)); return 0; }
# verdict <label> <status> <detail>: status 0 means the assertion holds.
verdict() {
    if (( $2 == 0 )); then test_pass "$1"; else test_fail "$1" "$3"; fi
    return 0
}

source "${VDE_ROOT_DIR}/lib/vde-pol-stamp"
source "${VDE_ROOT_DIR}/lib/vde-gate-commits"

typeset gate_scratch base
gate_scratch="$(vde_test_env_dir)" || exit 1
[[ -n "${gate_scratch}" ]] || exit 1
base="$(mktemp -d "${gate_scratch}/gate-commits.XXXXXX")" || exit 1
trap 'rm -rf "${base}"' EXIT

typeset ZERO40="0000000000000000000000000000000000000000"
typeset UNKNOWN40="1111111111111111111111111111111111111111"

# commit_in <dir> <subject> <content> [file]: appends the content to the file (default f) and commits. A branch that adds
# its own file merges into another branch without a conflict.
commit_in() {
    print -r -- "$3" >> "$1/${4:-f}"
    git -C "$1" add "${4:-f}" && git -C "$1" commit -qm "$2"
}

# =====================================================================================
# A. vde_gate_range_commits
# =====================================================================================
typeset rrepo="${base}/range"
mkdir -p "${rrepo}" && git -C "${rrepo}" init -q && git -C "${rrepo}" config user.email t@t && git -C "${rrepo}" config user.name t
commit_in "${rrepo}" r0 v0; commit_in "${rrepo}" r1 v1; commit_in "${rrepo}" r2 v2
typeset R0 R1 R2
R0="$(git -C "${rrepo}" rev-parse HEAD~2)"; R1="$(git -C "${rrepo}" rev-parse HEAD~1)"; R2="$(git -C "${rrepo}" rev-parse HEAD)"
git -C "${rrepo}" remote add origin /nonexistent-origin
typeset OUT="" RC=0

# range_of <remote> <ref lines>: the function's stdout in OUT, its status in RC.
range_of() {
    OUT="$(cd "${rrepo}" && print -r -- "$2" | vde_gate_range_commits "$1" 2>&1)"; RC=$?
}

test_start "range: two new commits over the remote sha are listed oldest first"
range_of origin "refs/heads/main ${R2} refs/heads/main ${R0}"
(( RC == 0 )) && [[ "${OUT}" == "${R1}"$'\n'"${R2}" ]]; verdict "two commits, oldest first" $? "got [${OUT}] rc ${RC}"

test_start "range: a delete (local sha all zeros) contributes nothing"
range_of origin "refs/heads/main ${ZERO40} refs/heads/main ${R2}"
(( RC == 0 )) && [[ -z "${OUT}" ]]; verdict "a delete lists nothing, rc 0" $? "got [${OUT}] rc ${RC}"

test_start "range: two ref lines that share a commit list it once"
range_of origin "refs/heads/a ${R2} refs/heads/a ${R0}"$'\n'"refs/heads/b ${R2} refs/heads/b ${R0}"
(( RC == 0 )) && [[ "${OUT}" == "${R1}"$'\n'"${R2}" ]]; verdict "each commit once, oldest first" $? "got [${OUT}] rc ${RC}"

test_start "range: a last ref line with no newline is still read"
OUT="$(cd "${rrepo}" && printf '%s' "refs/heads/main ${R2} refs/heads/main ${R0}" | vde_gate_range_commits origin 2>&1)"; RC=$?
(( RC == 0 )) && [[ "${OUT}" == "${R1}"$'\n'"${R2}" ]]; verdict "the unterminated line is listed" $? "got [${OUT}] rc ${RC}"

# R1 is on origin/main; R2 is on another remote's branch only.
git -C "${rrepo}" update-ref refs/remotes/origin/main "${R1}"
git -C "${rrepo}" update-ref refs/remotes/other/side "${R2}"

test_start "range: a new branch lists the commits not on the named remote, even when another remote holds them"
range_of origin "refs/heads/feat ${R2} refs/heads/feat ${ZERO40}"
(( RC == 0 )) && [[ "${OUT}" == "${R2}" ]]; verdict "only R2 (R1 is on origin/main; other/side does not count for origin)" $? "got [${OUT}] rc ${RC}"

test_start "range: an unknown remote sha takes the new-branch rule"
range_of origin "refs/heads/feat ${R2} refs/heads/feat ${UNKNOWN40}"
(( RC == 0 )) && [[ "${OUT}" == "${R2}" ]]; verdict "only R2 for an unknown remote sha" $? "got [${OUT}] rc ${RC}"

test_start "range: a remote name that is not configured counts every remote-tracking ref"
range_of nosuch "refs/heads/feat ${R2} refs/heads/feat ${ZERO40}"
(( RC == 0 )) && [[ -z "${OUT}" ]]; verdict "R1 and R2 are both on some remote, so nothing is listed" $? "got [${OUT}] rc ${RC}"

# An existing remote branch that merged develop (issue #912): the commits the merge brings in are on the remote already.
typeset mrepo="${base}/range-merge"
mkdir -p "${mrepo}" && git -C "${mrepo}" init -q && git -C "${mrepo}" config user.email t@t && git -C "${mrepo}" config user.name t
commit_in "${mrepo}" base0 base0 base0
typeset MB MD MS MF1 MM MM2 MF2 want; typeset -a wl
MB="$(git -C "${mrepo}" rev-parse HEAD)"
git -C "${mrepo}" checkout -q -b dev && commit_in "${mrepo}" dev1 dev1 dev1; MD="$(git -C "${mrepo}" rev-parse HEAD)"
git -C "${mrepo}" checkout -q -b side "${MB}" && commit_in "${mrepo}" side1 side1 side1; MS="$(git -C "${mrepo}" rev-parse HEAD)"
git -C "${mrepo}" checkout -q -b feat "${MB}" && commit_in "${mrepo}" feat1 feat1 feat1; MF1="$(git -C "${mrepo}" rev-parse HEAD)"
git -C "${mrepo}" remote add origin /nonexistent-origin
git -C "${mrepo}" update-ref refs/remotes/origin/dev "${MD}"
git -C "${mrepo}" update-ref refs/remotes/origin/feat "${MF1}"
# The side commit is held only by another remote's tracking ref, never by origin.
git -C "${mrepo}" update-ref refs/remotes/other/side "${MS}"
git -C "${mrepo}" merge -q --no-edit -m "merge dev" dev; MM="$(git -C "${mrepo}" rev-parse HEAD)"
git -C "${mrepo}" merge -q --no-edit -m "merge side" side; MM2="$(git -C "${mrepo}" rev-parse HEAD)"
commit_in "${mrepo}" feat2 feat2 feat2; MF2="$(git -C "${mrepo}" rev-parse HEAD)"

# range_merge <remote>: the sorted range of the push of feat in OUT (and its status in RC).
range_merge() {
    local -a got
    OUT="$(cd "${mrepo}" && print -r -- "refs/heads/feat ${MF2} refs/heads/feat ${MF1}" | vde_gate_range_commits "$1" 2>&1)"; RC=$?
    got=( ${(on)${(f)OUT}} )
    OUT="${(F)got}"
}

test_start "range: an existing branch that merged develop lists its own new commits, not the commits origin already holds"
range_merge origin
wl=( "${MS}" "${MM}" "${MM2}" "${MF2}" ); wl=( ${(on)wl} ); want="${(F)wl}"
(( RC == 0 )) && [[ "${OUT}" == "${want}" ]]; verdict "the side commit (held only by another remote), both merges and the new commit; the develop commit is on origin" $? "got [${OUT}] rc ${RC}; the develop commit is ${MD}, the side commit ${MS}"

test_start "range: the same push with a remote name that is not configured counts every remote-tracking ref"
range_merge nosuch
wl=( "${MM}" "${MM2}" "${MF2}" ); wl=( ${(on)wl} ); want="${(F)wl}"
(( RC == 0 )) && [[ "${OUT}" == "${want}" ]]; verdict "both merges and the new commit; the side commit is on other/side, which counts here" $? "got [${OUT}] rc ${RC}; the side commit is ${MS}"

# Issue #914: the local remote-tracking refs are only as fresh as the last fetch, so the hook fetches first, and when it cannot
# the range does not trust them (second argument 1: an existing branch takes the plain rsha..lsha range).
test_start "range: with the strict argument an existing branch lists every commit over the remote tip, merged ones included"
OUT="$(cd "${mrepo}" && print -r -- "refs/heads/feat ${MF2} refs/heads/feat ${MF1}" | vde_gate_range_commits origin 1 2>&1)"; RC=$?
typeset -a got5; got5=( ${(f)OUT} )
(( RC == 0 && ${#got5} == 5 && ${got5[(I)${MD}]} )) && [[ "${got5[-1]}" == "${MF2}" ]]; verdict "five commits, oldest first (the tip last), the develop commit among them, although origin/dev holds it" $? "got [${OUT}] rc ${RC}; the develop commit is ${MD}"

typeset frem="${base}/fetch-remote.git" fwork="${base}/fetch-work"
git init -q --bare "${frem}" && git -C "${frem}" symbolic-ref HEAD refs/heads/trunk
mkdir -p "${fwork}" && git -C "${fwork}" init -q && git -C "${fwork}" symbolic-ref HEAD refs/heads/trunk && git -C "${fwork}" config user.email t@t && git -C "${fwork}" config user.name t
commit_in "${fwork}" base0 base0 base0
typeset FB FS FM FF
FB="$(git -C "${fwork}" rev-parse HEAD)"
git -C "${fwork}" remote add origin "${frem}"
git -C "${fwork}" push -q origin trunk
git -C "${fwork}" checkout -q -b topic && commit_in "${fwork}" topic1 topic1 topic1; FS="$(git -C "${fwork}" rev-parse HEAD)"
git -C "${fwork}" push -q origin topic
git -C "${fwork}" fetch -q origin
# The remote loses the topic branch after our last fetch: the local origin/topic ref is stale and points at a commit the remote no longer holds.
git -C "${frem}" update-ref -d refs/heads/topic
git -C "${fwork}" checkout -q -b feat "${FB}" && git -C "${fwork}" merge -q --no-ff --no-edit -m "merge topic" topic; FM="$(git -C "${fwork}" rev-parse HEAD)"
commit_in "${fwork}" feat1 feat1 feat1; FF="$(git -C "${fwork}" rev-parse HEAD)"

fresh_range() {  # fresh_range: the sorted range of a new push of feat in OUT (and its status in RC)
    local -a got
    OUT="$(cd "${fwork}" && print -r -- "refs/heads/feat ${FF} refs/heads/feat ${ZERO40}" | vde_gate_range_commits origin 2>&1)"; RC=$?
    got=( ${(on)${(f)OUT}} )
    OUT="${(F)got}"
}

test_start "refresh: before the fetch the stale origin/topic ref hides a commit the remote does not hold (the gap this issue closes)"
fresh_range
(( RC == 0 )) && [[ "${OUT}" != *"${FS}"* ]]; verdict "the topic commit is not listed while its stale ref is trusted" $? "got [${OUT}]; the topic commit is ${FS}"

test_start "refresh: vde_gate_refresh_remote fetches with prune, and the stale ref is gone"
(cd "${fwork}" && vde_gate_refresh_remote origin); RC=$?
(( RC == 0 )) && ! git -C "${fwork}" show-ref --verify --quiet refs/remotes/origin/topic; verdict "status 0 and refs/remotes/origin/topic is pruned" $? "rc ${RC}"

test_start "refresh: after the fetch the range lists the topic commit, the merge and the new commit"
fresh_range
wl=( "${FS}" "${FM}" "${FF}" ); wl=( ${(on)wl} ); want="${(F)wl}"
(( RC == 0 )) && [[ "${OUT}" == "${want}" ]]; verdict "all three are certified" $? "got [${OUT}] rc ${RC}"

test_start "refresh: a remote that cannot be fetched gives a non-zero status quickly, and so does a name that is not configured or is a URL"
git -C "${fwork}" remote add broken /nonexistent-remote
zmodload zsh/datetime; typeset -F fr0=${EPOCHREALTIME}
(cd "${fwork}" && vde_gate_refresh_remote broken); typeset -i rc_broken=$?
(cd "${fwork}" && vde_gate_refresh_remote nosuch); typeset -i rc_nosuch=$?
(cd "${fwork}" && vde_gate_refresh_remote ""); typeset -i rc_empty=$?
# A URL fetches fine but updates no remote-tracking ref, so it must not count as a refresh.
(cd "${fwork}" && vde_gate_refresh_remote "${frem}"); typeset -i rc_url=$?
(( rc_broken != 0 && rc_nosuch != 0 && rc_empty != 0 && rc_url != 0 && EPOCHREALTIME - fr0 < 30 )); verdict "broken, unknown, empty and URL remote names all fail within 30 s" $? "broken ${rc_broken}, nosuch ${rc_nosuch}, empty ${rc_empty}, url ${rc_url}"

# Review of #915: what the refresh may touch, how long it may wait, and what it may leave behind.
test_start "refresh: a remote whose fetch refspec maps outside refs/remotes/<remote>/ is refused, and nothing outside is pruned"
git -C "${fwork}" remote add mirror "${frem}"
git -C "${fwork}" config remote.mirror.fetch '+refs/heads/*:refs/mine/*'
git -C "${fwork}" update-ref refs/mine/gone "${FB}"
(cd "${fwork}" && vde_gate_refresh_remote mirror); RC=$?
(( RC != 0 )) && git -C "${fwork}" show-ref --verify --quiet refs/mine/gone; verdict "status non-zero and refs/mine/gone is still there" $? "rc ${RC}"

test_start "refresh: a remote whose push URL differs from its fetch URL is refused (the refs say nothing about where the push goes)"
git -C "${fwork}" remote add split "${frem}"
git -C "${fwork}" config remote.split.pushurl /somewhere/else.git
(cd "${fwork}" && vde_gate_refresh_remote split); RC=$?
(( RC != 0 )); verdict "status non-zero" $? "rc ${RC}"

test_start "refresh: VDE_GATE_FETCH_TIMEOUT is a whole number of seconds of 1 or more, else 60 (0 would switch the deadline off)"
typeset ft0 ftx ft5 ftd
ft0="$(VDE_GATE_FETCH_TIMEOUT=0 _vde_gate_fetch_seconds)"; ftx="$(VDE_GATE_FETCH_TIMEOUT=abc _vde_gate_fetch_seconds)"
ft5="$(VDE_GATE_FETCH_TIMEOUT=5 _vde_gate_fetch_seconds)"; ftd="$(env -u VDE_GATE_FETCH_TIMEOUT zsh -c 'source "$1"; _vde_gate_fetch_seconds' _ "${VDE_ROOT_DIR}/lib/vde-gate-commits")"
[[ "${ft0}" == 60 && "${ftx}" == 60 && "${ft5}" == 5 && "${ftd}" == 60 ]]; verdict "0 and abc give 60, 5 gives 5, unset gives 60" $? "0:[${ft0}] abc:[${ftx}] 5:[${ft5}] unset:[${ftd}]"

test_start "refresh: the caller's FETCH_HEAD is left as it was"
print -r -- "caller-marker" > "${fwork}/.git/FETCH_HEAD"
(cd "${fwork}" && vde_gate_refresh_remote origin); RC=$?
(( RC == 0 )) && [[ "$(<"${fwork}/.git/FETCH_HEAD")" == "caller-marker" ]]; verdict "FETCH_HEAD still holds the caller's text" $? "rc ${RC}; FETCH_HEAD: [$(<"${fwork}/.git/FETCH_HEAD")]"

# vde_gate_trust_ref_lines: a remote tip Git advertised that the refreshed remote no longer holds is not a boundary.
test_start "trust: a remote tip that the refreshed remote no longer holds turns the line into a new-branch line"
git -C "${fwork}" checkout -q -b old "${FB}" && commit_in "${fwork}" old1 old1 old1; typeset OX="$(git -C "${fwork}" rev-parse HEAD)"
git -C "${fwork}" push -q origin old
git -C "${fwork}" fetch -q origin
git -C "${frem}" update-ref -d refs/heads/old
(cd "${fwork}" && vde_gate_refresh_remote origin)
git -C "${fwork}" checkout -q -b old2 && commit_in "${fwork}" old2 old2 old2; typeset OY="$(git -C "${fwork}" rev-parse HEAD)"
typeset lines_in="refs/heads/old ${OY} refs/heads/old ${OX}"
typeset lines_out="$(cd "${fwork}" && print -r -- "${lines_in}" | vde_gate_trust_ref_lines origin)"
typeset plain="$(cd "${fwork}" && print -r -- "${lines_in}" | vde_gate_range_commits origin | paste -sd' ')"
typeset trusted="$(cd "${fwork}" && print -r -- "${lines_out}" | vde_gate_range_commits origin | paste -sd' ')"
[[ "${lines_out}" == "refs/heads/old ${OY} refs/heads/old ${ZERO40}" && "${plain}" == "${OY}" && "${trusted}" == "${OX} ${OY}" ]]; verdict "rsha becomes zero; the range grows from [${plain}] to the old commit and the new one" $? "lines [${lines_out}] plain [${plain}] trusted [${trusted}]"

test_start "trust: a remote tip the refreshed remote still holds is kept, a new branch line stays, and a non-branch ref is left alone"
git -C "${fwork}" push -q origin "${OY}:refs/heads/kept"
git -C "${fwork}" fetch -q origin
typeset kept_in="refs/heads/kept ${OY} refs/heads/kept ${OY}"$'\n'"refs/heads/new ${OY} refs/heads/new ${ZERO40}"$'\n'"refs/tags/v1 ${OY} refs/tags/v1 ${OX}"
typeset kept_out="$(cd "${fwork}" && print -r -- "${kept_in}" | vde_gate_trust_ref_lines origin)"
[[ "${kept_out}" == "${kept_in}" ]]; verdict "the three lines come back unchanged" $? "got [${kept_out}]"

# =====================================================================================
# B. vde_gate_step_name
# =====================================================================================
test_start "step names: each gate-tree exit status names its step"
typeset -A want_step=(
    1 "the Sovereign Audit" 3 "the Sovereign suite" 2 "the Proof of Life" 5 "the Gospel Audit"
    4 "the gate could not run" 7 "the vde-base build" 9 "the gate could not run (status 9)"
)
typeset st got_step
for st in ${(k)want_step}; do
    got_step="$(vde_gate_step_name "${st}")"
    [[ "${got_step}" == "${want_step[$st]}" ]]; verdict "status ${st} is named" $? "got [${got_step}], expected [${want_step[$st]}]"
done

# =====================================================================================
# C. vde_gate_certify_commit with a stub gate-tree
# =====================================================================================
typeset GFIX="${base}/fix" GSTATE="${base}/state"
mkdir -p "${GFIX}/githooks" "${GSTATE}"
git -C "${GFIX}" init -q && git -C "${GFIX}" config user.email t@t && git -C "${GFIX}" config user.name t
cat > "${GFIX}/githooks/gate-tree.zsh" <<STUB
#!/usr/bin/env zsh
typeset _ZSH_PURE=\${(%):-%x}
typeset subj
print -r -- "\$1 \$(git rev-parse HEAD) \${PWD:A} \${GIT_INDEX_FILE-unset}" >> "${GSTATE}/runs.log"
subj="\$(git log -1 --format=%s HEAD)"
[[ -f "${GSTATE}/dirty.\${subj}" ]] && print -r -- dirt >> f
[[ -f "${GSTATE}/fail.\${subj}" ]] && exit "\$(<"${GSTATE}/fail.\${subj}")"
exit 0
STUB
commit_in "${GFIX}" c0 v0; commit_in "${GFIX}" c1 v1; commit_in "${GFIX}" c2 v2; commit_in "${GFIX}" c3 v3; commit_in "${GFIX}" c4 v4
typeset C1 C2 C3 C4 T1 T2 T3
C1="$(git -C "${GFIX}" rev-parse HEAD~3)"; C2="$(git -C "${GFIX}" rev-parse HEAD~2)"
C3="$(git -C "${GFIX}" rev-parse HEAD~1)"; C4="$(git -C "${GFIX}" rev-parse HEAD)"
T1="$(git -C "${GFIX}" rev-parse "${C1}^{tree}")"; T2="$(git -C "${GFIX}" rev-parse "${C2}^{tree}")"
T3="$(git -C "${GFIX}" rev-parse "${C3}^{tree}")"
cd "${GFIX}" || exit 1

typeset CRC=0 COUT="" CERR=""
# cert <commit> <tier>: runs the function in this shell (so VDE_GATE_LAST_REUSED is visible); streams go to COUT and CERR.
cert() {
    vde_gate_certify_commit "${GFIX}" "$1" "$2" > "${GSTATE}/o" 2> "${GSTATE}/e"; CRC=$?
    COUT="$(<"${GSTATE}/o")"; CERR="$(<"${GSTATE}/e")"
}
runs_count() { [[ -f "${GSTATE}/runs.log" ]] && grep -c . "${GSTATE}/runs.log" || print 0; }
wt_count() { git -C "${GFIX}" worktree list --porcelain | grep -c '^worktree '; }

test_start "certify: a tier other than fast or full is refused and runs nothing"
cert "${C1}" medium
(( CRC == 1 )) && [[ "${CERR}" == *"tier must be fast or full"* ]] && [[ "$(runs_count)" == 0 ]]; verdict "a bad tier returns 1, says so, and the gate does not run" $? "rc ${CRC}, err [${CERR}], runs $(runs_count)"

test_start "certify: a commit that does not resolve is refused"
cert "${UNKNOWN40}" fast
(( CRC == 1 )) && [[ "${CERR}" == *"does not resolve"* ]] && [[ "$(runs_count)" == 0 ]]; verdict "an unknown commit returns 1 with the reason" $? "rc ${CRC}, err [${CERR}], runs $(runs_count)"

test_start "certify: an earlier commit is checked in its own detached worktree, and a fast stamp is written for it"
cert "${C1}" fast
typeset run_line run_sha run_pwd
run_line="$(head -n 1 "${GSTATE}/runs.log" 2>/dev/null)"
run_sha="${${(z)run_line}[2]}"; run_pwd="${${(z)run_line}[3]}"
(( CRC == 0 )) && [[ "${COUT}" == "  commit ${C1[1,7]} passed the fast check" ]]; verdict "the commit passes and the success line names it and the tier" $? "rc ${CRC}, out [${COUT}], err [${CERR}]"
[[ "${run_line}" == fast\ * ]]; verdict "the stub ran at the fast tier" $? "run line [${run_line}]"
[[ "${run_sha}" == "${C1}" ]]; verdict "the stub saw the commit being certified, not the repository's HEAD" $? "stub HEAD ${run_sha}, expected ${C1}"
[[ -n "${run_pwd}" && "${run_pwd}" != "${GFIX:A}" ]]; verdict "the stub ran in a throwaway directory, not in the gate root" $? "stub cwd ${run_pwd}, gate root ${GFIX:A}"
(( VDE_GATE_LAST_REUSED == 0 )); verdict "a fresh run does not set the reused flag" $? "VDE_GATE_LAST_REUSED=${VDE_GATE_LAST_REUSED}"
vde_stamp_valid "${T1}" fast "${C1}"; verdict "a fast stamp exists for the tree and commit" $? "no fast stamp"
vde_stamp_valid "${T1}" full; (( $? != 0 )); verdict "a fast certification does not stamp the tree as full" $? "a full request was satisfied"
[[ "$(wt_count)" == 1 ]]; verdict "no throwaway worktree is left registered" $? "worktrees: $(git -C "${GFIX}" worktree list)"
typeset -a wt_left=( "${base}"/*/gate-wt.*(N) "${gate_scratch}"/gate-wt.*(N) )
(( ${#wt_left} == 0 )); verdict "no gate-wt directory is left in the scratch area" $? "left: ${wt_left[*]}"

test_start "certify: a second certification of the same commit reuses the stamp and runs nothing"
cert "${C1}" fast
(( CRC == 0 )) && [[ "${COUT}" == "already certified (tree ${T1[1,7]}, fast stamp)" ]] && [[ "$(runs_count)" == 1 ]]; verdict "the stamp is reused (out [${COUT}])" $? "rc ${CRC}, out [${COUT}], runs $(runs_count)"
(( VDE_GATE_LAST_REUSED == 1 )); verdict "the reused flag is 1 on the reuse path" $? "VDE_GATE_LAST_REUSED=${VDE_GATE_LAST_REUSED}"

test_start "certify: the reused flag is reset on the next call, even one that is refused"
cert "${C1}" medium
(( VDE_GATE_LAST_REUSED == 0 )); verdict "a refused call leaves the flag at 0" $? "VDE_GATE_LAST_REUSED=${VDE_GATE_LAST_REUSED}"

test_start "certify: a failing gate blocks the commit, names the step, and writes no stamp"
print -r -- 3 > "${GSTATE}/fail.c2"
cert "${C2}" full
(( CRC == 1 )) && [[ "${CERR}" == *"Commit ${C2[1,7]} \"c2\" failed the full check: the Sovereign suite. Push blocked."* ]]; verdict "rc 1 and the failure line names commit, subject, tier and step" $? "rc ${CRC}, err [${CERR}]"
vde_stamp_valid "${T2}" full; (( $? != 0 )); verdict "no stamp was written for the failed tree" $? "a stamp exists"
[[ "$(wt_count)" == 1 ]]; verdict "the failed run's worktree is removed" $? "worktrees: $(git -C "${GFIX}" worktree list)"

test_start "certify: a gate that leaves its checkout dirty is a failure"
: > "${GSTATE}/dirty.c3"
cert "${C3}" fast
(( CRC == 1 )) && [[ "${CERR}" == *"failed the fast check: left its tree dirty. Push blocked."* ]]; verdict "rc 1 and the dirty step is named" $? "rc ${CRC}, err [${CERR}]"
vde_stamp_valid "${T3}" fast "${C3}"; (( $? != 0 )); verdict "no stamp for the dirtied tree" $? "a stamp exists"
rm -f -- "${GSTATE}/dirty.c3"

test_start "certify: the gate runs without the git variables that select a repository"
export GIT_INDEX_FILE="${GFIX}/.git/index"
cert "${C4}" fast
unset GIT_INDEX_FILE
typeset last_line="$(tail -n 1 "${GSTATE}/runs.log")"
(( CRC == 0 )) && [[ "${last_line}" == *" unset" ]]; verdict "GIT_INDEX_FILE was not passed to the gate" $? "rc ${CRC}, last run [${last_line}]"

echo "Passed: ${TESTS_PASSED} Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
