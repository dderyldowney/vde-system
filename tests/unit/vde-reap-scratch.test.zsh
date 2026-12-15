#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the age-based reaper for scratch left by killed runs (Signet #843, part 3).
#
# bin/vde-reap-scratch.zsh is the BACKSTOP: a run removes its own scratch, and the reaper only removes what a killed
# run could not. It touches a direct child of the base only when ALL of these hold: the name is one the project makes,
# it is a real directory (never a symlink) that holds no git work tree, it belongs to the caller, it is older than the minimum age (the newest
# thing inside it too) and no process uses it (working directory, command line, open file). A test ssh-agent is
# stopped only when its socket sits under such a name, it is older than the minimum age and (when the directory
# still exists) the directory is reapable too. The default is a dry run; --apply removes.
#
# Every case runs on a fixture base inside the suite's scratch directory, never on /tmp.

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
typeset ROOT="${0:A:h:h:h}"
typeset REAPER="${ROOT}/bin/vde-reap-scratch.zsh"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/reap.XXXXXX")" || exit 1
typeset -a STARTED_PIDS=()
cleanup() {
    local p
    for p in "${STARTED_PIDS[@]}"; do kill -KILL "${p}" 2>/dev/null; done
    [[ -n "${AGROOT}" && "${AGROOT}" == /tmp/vde-?????? ]] && rm -rf -- "${AGROOT}"
    rm -rf -- "${SCRATCH}"
}
trap cleanup EXIT

typeset -g OUT='' RC=0 B=''
typeset -gi CASE=0
# new_base: a fresh fixture base. old DIR: age a path (and what is inside it) three days.
# Unix socket paths are limited to about 104 characters and the runner's private TMPDIR is long, so the agent
# cases (G) use a short base made directly under /tmp, removed on exit.
typeset -g AGROOT=''
new_short_base() {
    CASE=$(( CASE + 1 ))
    [[ -n "${AGROOT}" ]] || AGROOT="$(mktemp -d /tmp/vde-XXXXXX)" || exit 1
    B="${AGROOT}/b${CASE}"; mkdir -p "${B}"
}
new_base() { CASE=$(( CASE + 1 )); B="${SCRATCH}/b${CASE}"; mkdir -p "${B}"; }
old() { touch -h -d '3 days ago' "$@" 2>/dev/null; }
make_old_dir() {
    mkdir -p "$1/inner"; print x > "$1/inner/f"
    old "$1/inner/f" "$1/inner" "$1"
}
reap() { OUT="$("${REAPER}" "$@" 2>&1)"; RC=$?; }
alive() { kill -0 "$1" 2>/dev/null }
wait_dead() { local i; zmodload zsh/zselect 2>/dev/null; for (( i = 0; i < 100; i++ )); do alive "$1" || return 0; zselect -t 5; done; return 1 }

# start_agent SOCKET: a real ssh-agent on SOCKET; its pid goes to APID.
typeset -g APID=''
start_agent() {
    local line
    (( ${#1} < 100 )) || { print -r -- "  socket path too long (${#1}): ${1}"; return 1 }
    mkdir -p "${1:h}"
    line="$(ssh-agent -s -a "$1" 2>/dev/null)"
    APID="${${line##*SSH_AGENT_PID=}%%;*}"
    [[ "${APID}" == <-> ]] || APID=''
    [[ -n "${APID}" ]] && STARTED_PIDS+=( "${APID}" )
}

if [[ ! -x "${REAPER}" ]]; then
    test_fail "setup" "${REAPER} is missing or not executable"
    print -P "\nPassed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    exit 1
fi

main() {
    # W1 below reads the gate script as text; the rule in gate-private-markers (G11) asks every suite that names it to start clean of the
    # private word list variables, as the suites that really run the gate do. This suite does not run the gate; it complies anyway.
    vde_test_env_clear_private_list
    # The push gate runs the runner, and so this suite, with VDE_REAL_HOME set (the reaper checks it instead of HOME). Every case below that
    # needs it sets it explicitly (V1 to V3); the others, B1 included, must see the reaper as a hand run sees it, with HOME as the real home.
    # Found by the gate on the first push of this change: B1 failed because the scratch HOME was no longer refused as a base.
    unset VDE_REAL_HOME
    # ---------------------------------------------------------------------------
    test_start "D1 the default is a dry run: it names what it would remove and removes nothing"
    new_base; make_old_dir "${B}/vde-Ab3dEf"
    reap --base "${B}" --min-age 3600
    if (( RC == 0 )) && [[ -d "${B}/vde-Ab3dEf" && "${OUT}" == *"would remove"*"vde-Ab3dEf"* ]]; then test_pass "D1"; else test_fail "D1" "rc=${RC} out=${OUT}"; fi

    test_start "A1 --apply removes every old directory of a shape the project makes"
    new_base
    typeset -a OURS=( vde-Ab3dEf vde-wt844-n7kR72 vde-lk-xDS4RI vde-fullsuite-home.dVlTMY vde-test-projects.TE8dci vde-ssh-test-1064415 vde-test-lock-excl-961888.queue vde-sbxtest.a1B2c3 vde-nuke-safe.q9W8e7 )
    typeset n
    for n in "${OURS[@]}"; do make_old_dir "${B}/${n}"; done
    reap --base "${B}" --min-age 3600 --apply
    typeset -a LEFT=( "${B}"/*(N) )
    if (( RC == 0 && ${#LEFT} == 0 )); then test_pass "A1"; else test_fail "A1" "rc=${RC} left=${LEFT[*]:t} out=${OUT}"; fi

    test_start "A2 a second --apply finds nothing to do"
    reap --base "${B}" --min-age 3600 --apply
    if (( RC == 0 )) && [[ "${OUT}" == *"removed 0"* ]]; then test_pass "A2"; else test_fail "A2" "rc=${RC} out=${OUT}"; fi

    test_start "Y1 a young directory is kept"
    new_base; mkdir -p "${B}/vde-Ab3dEf/inner"
    reap --base "${B}" --min-age 3600 --apply
    if [[ -d "${B}/vde-Ab3dEf" && "${OUT}" == *"too young"* ]]; then test_pass "Y1"; else test_fail "Y1" "out=${OUT}"; fi

    test_start "Y2 an old directory with a young file deep inside is kept (the newest thing inside counts)"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; print y > "${B}/vde-Ab3dEf/inner/new"; old "${B}/vde-Ab3dEf/inner" "${B}/vde-Ab3dEf"
    reap --base "${B}" --min-age 3600 --apply
    if [[ -f "${B}/vde-Ab3dEf/inner/new" && "${OUT}" == *"too young"* ]]; then test_pass "Y2"; else test_fail "Y2" "out=${OUT}"; fi

    test_start "N1 names the project does not make are never touched, and a vde-* stranger is reported"
    new_base
    typeset -a STRANGERS=( vde-Ab3dEfg vde-Ab3d vde-session-roots.txt notvde-Ab3dEf Ab3dEf vde-test-lock-excl-abc )
    for n in "${STRANGERS[@]}"; do make_old_dir "${B}/${n}"; done
    reap --base "${B}" --min-age 3600 --apply
    typeset -a LEFT2=( "${B}"/*(N) )
    if (( ${#LEFT2} == ${#STRANGERS} )) && [[ "${OUT}" == *"not a name the project makes"*"vde-Ab3dEfg"* ]]; then test_pass "N1"; else test_fail "N1" "left=${#LEFT2} out=${OUT}"; fi

    test_start "N2 a regular file with a good name is kept: only real directories are removed"
    new_base; print x > "${B}/vde-Ab3dEf"; old "${B}/vde-Ab3dEf"
    reap --base "${B}" --min-age 3600 --apply
    if [[ -f "${B}/vde-Ab3dEf" && "${OUT}" == *"not a directory"* ]]; then test_pass "N2"; else test_fail "N2" "out=${OUT}"; fi

    test_start "S1 a symlink with a good name is kept and its target is untouched"
    new_base; mkdir -p "${SCRATCH}/precious/d"; print keep > "${SCRATCH}/precious/d/f"; old "${SCRATCH}/precious/d/f" "${SCRATCH}/precious/d" "${SCRATCH}/precious"
    ln -s "${SCRATCH}/precious" "${B}/vde-Ab3dEf"; old "${B}/vde-Ab3dEf"
    reap --base "${B}" --min-age 3600 --apply
    if [[ -L "${B}/vde-Ab3dEf" && -f "${SCRATCH}/precious/d/f" && "${OUT}" == *"symlink"* ]]; then test_pass "S1"; else test_fail "S1" "out=${OUT}"; fi

    test_start "S2 a symlink INSIDE an old directory is removed as a link: its target is untouched"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; ln -s "${SCRATCH}/precious" "${B}/vde-Ab3dEf/link"; old "${B}/vde-Ab3dEf/link" "${B}/vde-Ab3dEf"
    reap --base "${B}" --min-age 3600 --apply
    if [[ ! -e "${B}/vde-Ab3dEf" && -f "${SCRATCH}/precious/d/f" ]]; then test_pass "S2"; else test_fail "S2" "out=${OUT}"; fi

    test_start "U1 a directory a process uses is kept: working directory, command line, open file; removed once the process ends"
    new_base; make_old_dir "${B}/vde-AaAaAa"; make_old_dir "${B}/vde-BbBbBb"; make_old_dir "${B}/vde-CcCcCc"
    typeset UP1 UP2 UP3
    ( cd "${B}/vde-AaAaAa/inner" && exec zsh -c 'zmodload zsh/zselect; zselect -t 3000' ) >/dev/null 2>&1 </dev/null &!
    UP1=$!; STARTED_PIDS+=( "${UP1}" )
    zsh -c 'zmodload zsh/zselect; zselect -t 3000' "${B}/vde-BbBbBb/inner" >/dev/null 2>&1 </dev/null &!
    UP2=$!; STARTED_PIDS+=( "${UP2}" )
    zsh -c 'zmodload zsh/zselect; zselect -t 3000' 7< "${B}/vde-CcCcCc/inner/f" >/dev/null 2>&1 </dev/null &!
    UP3=$!; STARTED_PIDS+=( "${UP3}" )
    zmodload zsh/zselect; zselect -t 30
    reap --base "${B}" --min-age 3600 --apply
    typeset -a USED=( "${B}"/*(N/) )
    if (( ${#USED} == 3 )) && [[ "${OUT}" == *"in use by pid ${UP1}"* && "${OUT}" == *"in use by pid ${UP2}"* && "${OUT}" == *"in use by pid ${UP3}"* ]]; then
        kill -KILL "${UP1}" "${UP2}" "${UP3}" 2>/dev/null; wait_dead "${UP1}"; wait_dead "${UP2}"; wait_dead "${UP3}"
        reap --base "${B}" --min-age 3600 --apply
        typeset -a USED2=( "${B}"/*(N) )
        (( ${#USED2} == 0 )) && test_pass "U1" || test_fail "U1" "not removed after the processes ended: ${USED2[*]:t}"
    else
        test_fail "U1" "kept=${#USED} out=${OUT}"
    fi

    test_start "W1 an old directory that holds a git work tree or repository (at any of the first three levels) is kept: it may hold work nobody saved"
    new_base; make_old_dir "${B}/vde-AaAaAa"; make_old_dir "${B}/vde-BbBbBb"; make_old_dir "${B}/vde-CcCcCc"
    print "gitdir: /elsewhere" > "${B}/vde-AaAaAa/inner/.git"; mkdir -p "${B}/vde-BbBbBb/inner/deeper/.git"; mkdir -p "${B}/vde-CcCcCc/.git"
    old "${B}/vde-AaAaAa/inner/.git" "${B}/vde-BbBbBb/inner/deeper/.git" "${B}/vde-BbBbBb/inner/deeper" "${B}/vde-BbBbBb/inner" "${B}/vde-CcCcCc/.git" "${B}/vde-AaAaAa/inner" "${B}/vde-AaAaAa" "${B}/vde-BbBbBb" "${B}/vde-CcCcCc"
    reap --base "${B}" --min-age 3600 --apply
    typeset -a GITKEPT=( "${B}"/*(N/) )
    if (( ${#GITKEPT} == 3 )) && [[ "${OUT}" == *"vde-AaAaAa (holds a git work tree"* ]]; then test_pass "W1"; else test_fail "W1" "kept=${#GITKEPT} out=${OUT}"; fi

    test_start "G1 a stale test ssh-agent under a project-made name is stopped and its directory removed"
    new_short_base; make_old_dir "${B}/vde-TE8dci"
    start_agent "${B}/vde-TE8dci/a.sock"; old "${B}/vde-TE8dci/a.sock" "${B}/vde-TE8dci"
    typeset G1PID="${APID}"
    zselect -t 250
    if [[ -z "${G1PID}" ]]; then test_fail "G1" "could not start a test ssh-agent"; else
        reap --base "${B}" --min-age 1 --apply
        if ! alive "${G1PID}" && [[ ! -e "${B}/vde-TE8dci" && "${OUT}" == *"stopped pid ${G1PID}"* ]]; then test_pass "G1"; else test_fail "G1" "alive=$(alive ${G1PID} && print yes || print no) dir=$([[ -e ${B}/vde-TE8dci ]] && print yes || print no) out=${OUT}"; fi
    fi

    test_start "G2 a young ssh-agent keeps itself and its old directory"
    new_short_base; make_old_dir "${B}/vde-TE8dci"
    start_agent "${B}/vde-TE8dci/a.sock"; old "${B}/vde-TE8dci/a.sock" "${B}/vde-TE8dci"
    typeset G2PID="${APID}"
    reap --base "${B}" --min-age 3600 --apply
    if alive "${G2PID}" && [[ -d "${B}/vde-TE8dci" ]]; then test_pass "G2"; else test_fail "G2" "out=${OUT}"; fi
    kill -KILL "${G2PID}" 2>/dev/null

    test_start "G3 an old ssh-agent whose socket directory is gone is stopped (the orphan case)"
    new_short_base; mkdir -p "${B}/vde-OrPhan"
    start_agent "${B}/vde-OrPhan/agent.sock"; typeset G3PID="${APID}"
    rm -rf -- "${B}/vde-OrPhan"
    zselect -t 250
    reap --base "${B}" --min-age 1 --apply
    if [[ -n "${G3PID}" ]] && ! alive "${G3PID}" && [[ "${OUT}" == *"stopped pid ${G3PID}"* ]]; then test_pass "G3"; else test_fail "G3" "pid=${G3PID} out=${OUT}"; fi

    test_start "G4 an ssh-agent whose socket is NOT under a name the project makes is never touched"
    new_short_base; mkdir -p "${B}/mine"
    start_agent "${B}/mine/agent.sock"; typeset G4PID="${APID}"
    zselect -t 250
    reap --base "${B}" --min-age 1 --apply
    if [[ -n "${G4PID}" ]] && alive "${G4PID}"; then test_pass "G4"; else test_fail "G4" "pid=${G4PID} out=${OUT}"; fi
    kill -KILL "${G4PID}" 2>/dev/null

    test_start "G5 a process that is not an ssh-agent is never stopped, whatever its command line names"
    new_short_base; make_old_dir "${B}/vde-Other1"
    zsh -c 'zmodload zsh/zselect; zselect -t 3000' "-a ${B}/vde-Other1/home/agent.sock" >/dev/null 2>&1 </dev/null &!
    typeset G5PID=$!; STARTED_PIDS+=( "${G5PID}" )
    zselect -t 250
    reap --base "${B}" --min-age 1 --apply
    if alive "${G5PID}" && [[ -d "${B}/vde-Other1" ]]; then test_pass "G5"; else test_fail "G5" "out=${OUT}"; fi
    kill -KILL "${G5PID}" 2>/dev/null

    test_start "G4b an orphan ssh-agent (socket directory gone) under a name the project does NOT make is never touched"
    new_short_base; mkdir -p "${B}/mine"
    start_agent "${B}/mine/agent.sock"; typeset G4BPID="${APID}"
    rm -rf -- "${B}/mine"
    zselect -t 250
    reap --base "${B}" --min-age 1 --apply
    if [[ -n "${G4BPID}" ]] && alive "${G4BPID}"; then test_pass "G4b"; else test_fail "G4b" "pid=${G4BPID} out=${OUT}"; fi
    kill -KILL "${G4BPID}" 2>/dev/null

    test_start "G6 a process that only CALLS itself ssh-agent (its program name) is not stopped: the program name is read again before the signal"
    new_short_base; mkdir -p "${B}/vde-Spoof1"
    ( exec -a ssh-agent zsh -c 'zmodload zsh/zselect; zselect -t 3000' -a "${B}/vde-Spoof1/agent.sock" ) >/dev/null 2>&1 </dev/null &!
    typeset G6PID=$!; STARTED_PIDS+=( "${G6PID}" )
    zselect -t 250
    reap --base "${B}" --min-age 1 --apply
    if alive "${G6PID}" && [[ "${OUT}" != *"stopped pid ${G6PID}"* ]]; then test_pass "G6"; else test_fail "G6" "out=${OUT}"; fi
    kill -KILL "${G6PID}" 2>/dev/null

    test_start "B1 a refused base removes nothing and exits 2: root, a relative path, a missing path, a symlink, the real home"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; ln -s "${B}" "${SCRATCH}/baselink"
    typeset -a BAD=( / relative/dir "${SCRATCH}/nonexistent" "${SCRATCH}/baselink" "${HOME}" )
    typeset bad bad_ok=1
    for bad in "${BAD[@]}"; do
        reap --base "${bad}" --min-age 3600 --apply
        (( RC == 2 )) || { bad_ok=0; print -r -- "  base ${bad}: rc=${RC}"; }
    done
    if (( bad_ok )) && [[ -d "${B}/vde-Ab3dEf" ]]; then test_pass "B1"; else test_fail "B1" "a refused base was accepted or the fixture changed"; fi

    # V: the push gate runs the test runner, which calls this reaper, under a SCRATCH HOME inside /tmp (githooks/gate-tree.zsh). The guard
    # compared that scratch HOME with the base, found it inside /tmp and refused, so the backstop never ran in the gate (found 2026-12-14:
    # "reaper failed (ignored): --base: refused: the real home or a parent of it"). The gate now passes the real home as VDE_REAL_HOME and the
    # guard checks that when it is a real absolute directory.
    reap_with() {  # reap_with HOME_VALUE REAL_HOME_VALUE|- ARGS...: the reaper under that HOME (and that VDE_REAL_HOME, unless "-")
        typeset h="$1" rh="$2"; shift 2
        if [[ "${rh}" == - ]]; then OUT="$(env -u VDE_REAL_HOME HOME="${h}" "${REAPER}" "$@" 2>&1)"; RC=$?
        else OUT="$(env HOME="${h}" VDE_REAL_HOME="${rh}" "${REAPER}" "$@" 2>&1)"; RC=$?; fi
    }
    test_start "V1 a scratch HOME inside the base is accepted when VDE_REAL_HOME names the real home outside it, and the reaper works"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; mkdir -p "${B}/home" "${SCRATCH}/realhome${CASE}"
    reap_with "${B}/home" "${SCRATCH}/realhome${CASE}" --base "${B}" --min-age 3600 --apply
    if (( RC == 0 )) && [[ ! -e "${B}/vde-Ab3dEf" ]]; then test_pass "V1"; else test_fail "V1" "rc=${RC}, old directory still there: $([[ -e "${B}/vde-Ab3dEf" ]] && print yes || print no); ${OUT[1,160]}"; fi

    test_start "V2 the real home is still guarded: VDE_REAL_HOME equal to the base, or inside it, is refused and removes nothing"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; mkdir -p "${B}/home" "${SCRATCH}/elsewhere${CASE}"
    typeset v2_ok=1 v2_rh
    for v2_rh in "${B}" "${B}/home"; do
        reap_with "${SCRATCH}/elsewhere${CASE}" "${v2_rh}" --base "${B}" --min-age 3600 --apply
        (( RC == 2 )) || { v2_ok=0; print -r -- "  VDE_REAL_HOME=${v2_rh}: rc=${RC}"; }
    done
    if (( v2_ok )) && [[ -d "${B}/vde-Ab3dEf" ]]; then test_pass "V2"; else test_fail "V2" "a real home inside the base was accepted, or the fixture changed"; fi

    test_start "V3 a VDE_REAL_HOME that is not an absolute, existing, non-symlink directory is ignored: the scratch HOME inside the base is then refused"
    new_base; make_old_dir "${B}/vde-Ab3dEf"; mkdir -p "${B}/home" "${SCRATCH}/target${CASE}"
    ln -s "${SCRATCH}/target${CASE}" "${SCRATCH}/rhlink${CASE}"
    typeset v3_ok=1 v3_rh
    # relative/dir: relative and missing; "." : relative and it exists; the next: absolute and missing; the link: absolute, exists, a symlink; "": empty
    for v3_rh in relative/dir . "${SCRATCH}/no-such-dir${CASE}" "${SCRATCH}/rhlink${CASE}" ""; do
        reap_with "${B}/home" "${v3_rh}" --base "${B}" --min-age 3600 --apply
        (( RC == 2 )) || { v3_ok=0; print -r -- "  VDE_REAL_HOME='${v3_rh}': rc=${RC}"; }
    done
    if (( v3_ok )) && [[ -d "${B}/vde-Ab3dEf" ]]; then test_pass "V3"; else test_fail "V3" "an unusable VDE_REAL_HOME was trusted, or the fixture changed"; fi

    # X1 (named W1 in the first version; the id was already taken by the git work tree case above). Review of #929: the gate must record the RESOLVED
    # home (a symlinked HOME is refused by the reaper's own guard and would silently turn the backstop off again) and must always pass its own
    # capture, never an inherited VDE_REAL_HOME (a relative, missing or symlinked inherited value is ignored by the reaper, with the same effect).
    test_start "X1 the gate hands its steps the real home: githooks/gate-tree.zsh records the resolved HOME before the scrub and always passes that as VDE_REAL_HOME"
    typeset gt="${ROOT}/githooks/gate-tree.zsh" x1_set x1_pass x1_line x1_inherit
    x1_set="$(grep -n -F '_GATE_REAL_HOME="${HOME:A}"' "${gt}" | head -1 | cut -d: -f1)"
    x1_line="$(grep -n -F '_GATE_SCRATCH="$(vde_test_env_dir)"' "${gt}" | head -1 | cut -d: -f1)"
    x1_pass="$(grep -c -F 'VDE_REAL_HOME="${_GATE_REAL_HOME}"' "${gt}")"
    x1_inherit="$(grep -c -F 'VDE_REAL_HOME:-' "${gt}")"
    if [[ -n "${x1_set}" && -n "${x1_line}" ]] && (( x1_set < x1_line )) && (( x1_pass == 1 )) && (( x1_inherit == 0 )); then test_pass "X1"
    else test_fail "X1" "resolved home recorded at line '${x1_set}' (scratch HOME is made at '${x1_line}'), passed in ${x1_pass} place(s), an inherited value is read in ${x1_inherit} place(s)"; fi

    test_start "B2 a bad option or a bad age exits 2 and removes nothing"
    new_base; make_old_dir "${B}/vde-Ab3dEf"
    typeset ok2=1
    for bad in "--bogus" "--min-age" "--min-age abc" "--min-age -5" "--min-age 1.5" "--base"; do
        reap --base "${B}" ${=bad} --apply
        (( RC == 2 )) || { ok2=0; print -r -- "  ${bad}: rc=${RC}"; }
    done
    if (( ok2 )) && [[ -d "${B}/vde-Ab3dEf" ]]; then test_pass "B2"; else test_fail "B2" "an option was accepted"; fi

    test_start "B3 the default minimum age is a whole day: a two-hour-old directory is kept, a three-day-old one is removed"
    new_base; make_old_dir "${B}/vde-AaAaAa"; mkdir -p "${B}/vde-BbBbBb"; touch -d '2 hours ago' "${B}/vde-BbBbBb"
    reap --base "${B}" --apply
    if [[ ! -e "${B}/vde-AaAaAa" && -d "${B}/vde-BbBbBb" ]]; then test_pass "B3"; else test_fail "B3" "out=${OUT}"; fi

    test_start "B4 the summary line counts what was removed, stopped and kept"
    new_base; make_old_dir "${B}/vde-AaAaAa"; mkdir -p "${B}/vde-BbBbBb"
    reap --base "${B}" --min-age 3600 --apply
    if [[ "${OUT}" == *"reaper: removed 1 entries, stopped 0 processes, kept 1"* ]]; then test_pass "B4"; else test_fail "B4" "out=${OUT}"; fi

    # ---------------------------------------------------------------------------
    # R: the runner calls the reaper at its start (a copy of the runner in a stub fixture)
    # ---------------------------------------------------------------------------
    make_runner_fixture() {
        local f="${SCRATCH}/$1"
        mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" "${f}/state" "${f}/tmproot" || return 1
        cp "${ROOT}/tests/run-sovereign-tests.zsh" "${f}/tests/run-sovereign-tests.zsh" || return 1
        cp "${ROOT}/lib/vde-test-env" "${f}/lib/vde-test-env" || return 1
        print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh" || return 1
        print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
        print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
        print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker" || return 1
        print -l -- '# Serial unit suites (fixture): header only' > "${f}/tests/serial-unit-suites.txt" || return 1
        print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/unit/a-clean.test.zsh" || return 1
        chmod +x "${f}/bin/vde-enforce-uap.zsh" "${f}/tests/integration/vm-lifecycle-integration.test.zsh" "${f}/stubs/docker" "${f}/tests/unit/a-clean.test.zsh" || return 1
    }
    # stub_reaper FIXTURE STATUS: a reaper that records its arguments and prints a summary line.
    stub_reaper() {
        print -l -- '#!/usr/bin/env zsh' 'print -r -- "$*" >> "${RP_STATE}/reaper-args"' 'print -r -- "reaper: removed 3 entries, stopped 1 processes, kept 2"' "exit ${2:-0}" > "${SCRATCH}/$1/bin/vde-reap-scratch.zsh"
        chmod +x "${SCRATCH}/$1/bin/vde-reap-scratch.zsh"
    }
    run_runner() {
        local fix="${SCRATCH}/$1" raw
        shift
        raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" VDE_TEST_JOBS=1 "$@" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
        RC="${raw##*RC=}"; OUT="${raw%RC=*}"
    }

    test_start "R1 the runner calls the reaper with --apply once, at its start, and prints its summary line"
    make_runner_fixture r1 && stub_reaper r1 0
    run_runner r1
    typeset -a R1ARGS=( "${(@f)$(<"${SCRATCH}/r1/state/reaper-args" 2>/dev/null)}" )
    if (( ${#R1ARGS} == 1 )) && [[ "${R1ARGS[1]}" == "--apply" && "${OUT}" == *"reaper: removed 3 entries, stopped 1 processes, kept 2"* ]]; then test_pass "R1"; else test_fail "R1" "args=${R1ARGS[*]} rc=${RC} out=${OUT[1,400]}"; fi

    test_start "R2 a reaper that fails never fails the run"
    make_runner_fixture r2 && stub_reaper r2 1
    run_runner r2
    if [[ "${RC//[[:space:]]/}" == 0 && -f "${SCRATCH}/r2/state/reaper-args" ]]; then test_pass "R2"; else test_fail "R2" "rc=${RC} out=${OUT[1,400]}"; fi

    test_start "R3 VDE_REAP_SCRATCH=0 turns the call off, and a fixture without the reaper runs as before"
    make_runner_fixture r3 && stub_reaper r3 0
    run_runner r3 VDE_REAP_SCRATCH=0
    # the disabled runner's own exit code, taken BEFORE the next fixture's run overwrites RC (review of #929: judging only r4's code let a
    # disabled runner that crashed before reaching the reaper pass, with r3called still 0)
    typeset r3rc="${RC//[[:space:]]/}"
    typeset r3called=0; [[ -f "${SCRATCH}/r3/state/reaper-args" ]] && r3called=1
    make_runner_fixture r4
    run_runner r4
    if (( r3called == 0 )) && [[ "${r3rc}" == 0 ]] && [[ "${RC//[[:space:]]/}" == 0 ]]; then test_pass "R3"; else test_fail "R3" "called=${r3called} disabled-runner rc=${r3rc} plain-runner rc=${RC}"; fi
}

main "$@"

print -P "\nPassed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
