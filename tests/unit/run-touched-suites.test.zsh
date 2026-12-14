#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-run-touched-suites.zsh (Refs #830).
#
# Before a commit, every unit suite that names a file the change touches must be run (the practice that cost an 18-minute
# gate failure on #829 and a second failure on 2026-12-13). The tool lists those suites, and with --run runs them.
#
# The tool runs in a fixture git repository (stub suites, no network, no docker).
#
#   R1  a changed file is matched to the suites that name it: exactly that set.
#   R2  a changed suite is listed itself (exactly).
#   R3  an untracked new file is found (it is part of the change before it is staged).
#   R4  the name is matched as a fixed string, never as a pattern (exactly one suite).
#   R5  --run: passing suites give exit 0 and PASS lines; with two changed files, each suite is run and judged: the passing
#       one is PASS, the failing one is FAIL with its first FAIL text, exit 1.
#   R6  --run gives each suite a scratch HOME and TMPDIR under one per-run /tmp/vde-XXXXXX root, not the caller's, and the
#       whole root is gone afterwards.
#   R7  nothing changed: a plain message and exit 0.
#   R8  a bad option is refused with exit 2 and runs nothing.
#   R9  the caller's Git selection and configuration variables do not reach the tool's git or the suites.
#   R10 a discovery command that fails (a corrupt index, an unreadable suite) fails the tool with exit 2, never "no changed files".
#   R11 an inherited VDE_ROOT_DIR does not reach a suite: the suite sees the checkout the tool runs in.
#   R12 a suite that exits 0 but leaves a file in its TMPDIR is reported as a failure that names the leftover.
#   R13 a suite that ignores the termination signal is killed after the kill-after time, and the run ends.
#   R14 a renamed file counts under its old path too (a suite that names only the old path is found).
#   R15 a hang-up signal removes the scratch root before the tool exits.
#   R16 a suite whose text holds the file's directory and a glob that matches the file name is listed (R17 a glob that does not match,
#       R18 a glob in another directory, R19 a glob over a subdirectory level, R20 an extension glob and R21 a directory name with
#       regular-expression characters are judged the same way; R22 a glob search that fails fails the tool with exit 2; R23 a directory
#       that is only the tail of a longer word does not match; R24 a suite name with a colon is listed whole; R25 a failing read of one
#       candidate suite fails the tool with exit 2 and names that suite).

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

zmodload zsh/datetime zsh/zselect
typeset ROOT="${0:A:h:h:h}"
typeset TOOL_SRC="${ROOT}/bin/vde-run-touched-suites.zsh"
typeset -g OUT='' RC=0
typeset -ga XENV=()
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN=$'\e[32m' RED=$'\e[31m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/touched-suites.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

typeset RUNROOT='/tmp/vde-[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9]'   # the shape of the root the tool makes; never this test's own vde-test-projects.* base
typeset -a GIT=( git -c user.name=t -c user.email=t@t -c init.defaultBranch=develop )

new_repo() {  # new_repo NAME -> SCRATCH/NAME: a repository with the tool, its scratch library, ten stub suites and library files, all committed
    local r="${SCRATCH}/$1"
    mkdir -p "${r}/bin" "${r}/tests/unit" "${r}/lib" "${r}/home" "${r}/tmp" "${r}-state" || return 1
    "${GIT[@]}" init -q "${r}" || return 1
    cp "${TOOL_SRC}" "${r}/bin/vde-run-touched-suites.zsh" 2>/dev/null
    cp "${ROOT}/lib/vde-test-env" "${r}/lib/vde-test-env"
    local f
    for f in alpha beta g.h gxh leaky stuck hang envfile; do print -r -- "${f}" > "${r}/lib/${f}"; done
    print -l -- '#!/usr/bin/env zsh' '# names lib/alpha' 'print -r -- "HOME-SEEN ${HOME} TMP-SEEN ${TMPDIR}" >> "${RT_STATE}/seen"' 'exit 0' > "${r}/tests/unit/a.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/beta' 'print -r -- "[FAIL] b broke: lib/beta"' 'exit 1' > "${r}/tests/unit/b.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names nothing' 'exit 0' > "${r}/tests/unit/c.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/g.h' 'exit 0' > "${r}/tests/unit/d.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/gxh' 'exit 0' > "${r}/tests/unit/e.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/leaky' 'print -r -- x > "${TMPDIR}/leftover"' 'exit 0' > "${r}/tests/unit/leak.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/stuck' "trap '' TERM" 'zmodload zsh/zselect' 'for i in {1..300}; do zselect -t 10; done' 'exit 0' > "${r}/tests/unit/stuck.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/hang' 'print -r -- "${TMPDIR}" > "${RT_STATE}/hang-ready"' 'zmodload zsh/zselect' 'for i in {1..150}; do print -r -- "${i}" > "${RT_STATE}/hang-beat"; zselect -t 10; done' 'exit 0' > "${r}/tests/unit/hang.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/envfile' 'print -r -- "ROOT ${VDE_ROOT_DIR-unset} GITVARS ${(j:,:)${(M)${(f)"$(env)"}:#GIT_*}}" >> "${RT_STATE}/envseen"' 'exit 0' > "${r}/tests/unit/env.test.zsh"
    "${GIT[@]}" -C "${r}" add -A && "${GIT[@]}" -C "${r}" commit -q -m base || return 1
}

run_tool() {  # run_tool FIXTURE ARGS...: OUT and RC; a clean environment (plus XENV), the fixture's own HOME and TMPDIR
    local r="$1" raw
    shift
    raw="$(cd "${r}" && env -i HOME="${r}/home" PATH="${PATH}" TMPDIR="${r}/tmp" RT_STATE="${r}-state" "${XENV[@]}" timeout 60 zsh bin/vde-run-touched-suites.zsh "$@" 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
}

lines_are() {  # lines_are WANT...: succeeds when OUT is exactly those lines, in order
    local -a got=( ${(f)OUT} )
    [[ "${got[*]}" == "$*" && ${#got} == $# ]]
}

main() {
    # R1
    test_start "R1 a changed file is matched to the suites that name it: exactly that set"
    R1="${SCRATCH}/r1"; new_repo r1
    print -r -- more >> "${R1}/lib/alpha"
    run_tool "${R1}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/a.test.zsh; then
        test_pass "R1 lib/alpha lists exactly a.test.zsh"
    else
        test_fail "R1 lib/alpha lists exactly a.test.zsh" "rc ${RC}: ${OUT}"
    fi

    # R2
    test_start "R2 a changed suite is listed itself"
    R2="${SCRATCH}/r2"; new_repo r2
    print -r -- '# touched' >> "${R2}/tests/unit/c.test.zsh"
    run_tool "${R2}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/c.test.zsh; then
        test_pass "R2 exactly the changed suite c.test.zsh is listed"
    else
        test_fail "R2 changed suite listed" "rc ${RC}: ${OUT}"
    fi

    # R3
    test_start "R3 an untracked new file named by a suite is found"
    R3="${SCRATCH}/r3"; new_repo r3
    print -r -- '# also names lib/newfile' >> "${R3}/tests/unit/c.test.zsh"
    "${GIT[@]}" -C "${R3}" add -A && "${GIT[@]}" -C "${R3}" commit -q -m names-new
    print -r -- fresh > "${R3}/lib/newfile"
    run_tool "${R3}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/c.test.zsh; then
        test_pass "R3 the untracked lib/newfile finds exactly c.test.zsh"
    else
        test_fail "R3 untracked file" "rc ${RC}: ${OUT}"
    fi

    # R4
    test_start "R4 the name is matched as a fixed string, never as a pattern"
    R4="${SCRATCH}/r4"; new_repo r4
    print -r -- more >> "${R4}/lib/g.h"
    run_tool "${R4}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/d.test.zsh; then
        test_pass "R4 lib/g.h lists exactly d.test.zsh (the dot is not a wildcard, so e.test.zsh is absent)"
    else
        test_fail "R4 fixed string" "rc ${RC}: ${OUT}"
    fi

    # R5
    test_start "R5 --run: passing suites exit 0 with PASS lines; with two changed files each suite is judged"
    R5="${SCRATCH}/r5"; new_repo r5
    print -r -- more >> "${R5}/lib/alpha"
    run_tool "${R5}" --base HEAD --run
    r5ok=0; (( RC == 0 )) && [[ "${OUT}" == *"PASS tests/unit/a.test.zsh"* ]] && r5ok=1
    print -r -- more >> "${R5}/lib/beta"
    run_tool "${R5}" --base HEAD --run
    if (( r5ok )) && (( RC == 1 )) && [[ "${OUT}" == *"PASS tests/unit/a.test.zsh"* && "${OUT}" == *"FAIL tests/unit/b.test.zsh"* && "${OUT}" == *"b broke: lib/beta"* && "${OUT}" == *"suites run: 2, failed: 1"* ]]; then
        test_pass "R5 pass gives rc 0 and PASS; two changed files run both suites: a PASS, b FAIL with its first FAIL line, rc 1"
    else
        test_fail "R5 run" "first run ok=${r5ok}; second rc ${RC}: ${OUT}"
    fi

    # R6
    test_start "R6 --run gives each suite a scratch HOME and TMPDIR under one /tmp/vde- root, not the caller's, and removes the root"
    R6="${SCRATCH}/r6"; new_repo r6
    print -r -- more >> "${R6}/lib/alpha"
    run_tool "${R6}" --base HEAD --run
    seen6="$(<"${R6}-state/seen")"
    h6="${${seen6#HOME-SEEN }%% TMP-SEEN*}"
    t6="${seen6##*TMP-SEEN }"
    root6="/${${(s:/:)t6}[1]}/${${(s:/:)t6}[2]}"
    left6=( "${R6}/tmp"/*(N) )
    if [[ "${root6}" == ${~RUNROOT} && "${t6}" == "${root6}/"* && "${h6}" == "${root6}/"* && "${h6}" != "${R6}/home" && "${t6}" != "${R6}/tmp"* && "${h6}" != "${t6}" ]] \
        && [[ ! -e "${root6}" && ! -e "${h6}" && ! -e "${t6}" ]] && (( ${#left6} == 0 )); then
        test_pass "R6 HOME ${h6:t} and TMPDIR ${t6:t} sat under ${root6}, which is gone, and the caller's TMPDIR holds ${#left6} entries"
    else
        test_fail "R6 scratch" "HOME ${h6}; TMPDIR ${t6}; root ${root6} exists=$([[ -e "${root6}" ]] && print yes || print no); left in caller TMPDIR: ${left6[*]}"
        [[ "${root6}" == ${~RUNROOT} ]] && rm -rf -- "${root6}"
    fi

    # R7
    test_start "R7 nothing changed: a plain message and exit 0"
    R7="${SCRATCH}/r7"; new_repo r7
    run_tool "${R7}" --base HEAD
    if (( RC == 0 )) && [[ "${OUT}" == *"no changed files"* ]]; then
        test_pass "R7 clean tree: 'no changed files', rc 0"
    else
        test_fail "R7 clean tree" "rc ${RC}: ${OUT}"
    fi

    # R8
    test_start "R8 a bad option is refused with exit 2 and runs nothing"
    R8="${SCRATCH}/r8"; new_repo r8
    print -r -- more >> "${R8}/lib/alpha"
    run_tool "${R8}" --frobnicate
    if (( RC == 2 )) && [[ ! -e "${R8}-state/seen" ]]; then
        test_pass "R8 unknown option: rc 2, nothing run"
    else
        test_fail "R8 usage" "rc ${RC}: ${OUT}"
    fi

    # R9
    test_start "R9 the caller's Git selection and configuration variables do not reach the tool's git or the suites"
    R9="${SCRATCH}/r9"; new_repo r9
    print -r -- more >> "${R9}/lib/envfile"
    XENV=( GIT_OBJECT_DIRECTORY=/nonexistent GIT_CONFIG_COUNT=1 GIT_NAMESPACE=caller GIT_TEMPLATE_DIR=/nonexistent )
    run_tool "${R9}" --base HEAD --run
    XENV=()
    seen9="$(<"${R9}-state/envseen" 2>/dev/null)"
    if (( RC == 0 )) && [[ "${seen9}" == *"GITVARS "  && "${OUT}" == *"PASS tests/unit/env.test.zsh"* ]]; then
        test_pass "R9 the suite saw no GIT_ variable and the tool's own git ran "
    else
        test_fail "R9 git environment" "rc ${RC}; suite saw: ${seen9}; ${OUT}"
    fi

    # R10
    test_start "R10 a discovery command that fails fails the tool with exit 2, never 'no changed files'"
    R10="${SCRATCH}/r10"; new_repo r10
    print -r -- more >> "${R10}/lib/alpha"
    print -r -- 'not an index' > "${R10}/.git/index"
    run_tool "${R10}" --base HEAD
    rc10a=${RC}; out10a="${OUT}"
    R10b="${SCRATCH}/r10b"; new_repo r10b
    print -r -- more >> "${R10b}/lib/alpha"
    chmod 000 "${R10b}/tests/unit/c.test.zsh"
    run_tool "${R10b}" --base HEAD
    chmod 644 "${R10b}/tests/unit/c.test.zsh"
    # the unreadable suite must be reported by the search for the file's own name, with the file named (the glob search that follows
    # has a check of its own, R22; if that one alone fired, removing this one would go unnoticed)
    if (( rc10a == 2 )) && [[ "${out10a}" != *"no changed files"* ]] && (( RC == 2 )) && [[ "${OUT}" == *"cannot search the unit suites for lib/alpha"* ]]; then
        test_pass "R10 a corrupt index and an unreadable suite both give rc 2, the second naming lib/alpha"
    else
        test_fail "R10 discovery failure" "corrupt index: rc ${rc10a}: ${out10a}; unreadable suite: rc ${RC}: ${OUT}"
    fi

    # R11
    test_start "R11 an inherited VDE_ROOT_DIR does not reach a suite"
    R11="${SCRATCH}/r11"; new_repo r11
    print -r -- more >> "${R11}/lib/envfile"
    XENV=( VDE_ROOT_DIR=/some/other/checkout )
    run_tool "${R11}" --base HEAD --run
    XENV=()
    seen11="$(<"${R11}-state/envseen" 2>/dev/null)"
    if (( RC == 0 )) && [[ "${seen11}" == "ROOT ${R11} "* ]]; then
        test_pass "R11 the suite saw VDE_ROOT_DIR=${R11:t}, the checkout the tool ran in"
    else
        test_fail "R11 VDE_ROOT_DIR" "rc ${RC}; suite saw: ${seen11}"
    fi

    # R12
    test_start "R12 a suite that exits 0 but leaves a file in its TMPDIR is reported as a failure that names the leftover"
    R12="${SCRATCH}/r12"; new_repo r12
    print -r -- more >> "${R12}/lib/leaky"
    run_tool "${R12}" --base HEAD --run
    if (( RC == 1 )) && [[ "${OUT}" == *"FAIL tests/unit/leak.test.zsh"* && "${OUT}" == *"leftover"* && "${OUT}" == *"failed: 1"* ]]; then
        test_pass "R12 the leaking suite is FAIL and the leftover file is named"
    else
        test_fail "R12 leak" "rc ${RC}: ${OUT}"
    fi

    # R13
    test_start "R13 a suite that ignores the termination signal is killed after the kill-after time and the run ends"
    R13="${SCRATCH}/r13"; new_repo r13
    print -r -- more >> "${R13}/lib/stuck"
    XENV=( VDE_TOUCHED_TIMEOUT=1 VDE_TOUCHED_KILL_AFTER=1 )
    typeset -F t13a=${EPOCHREALTIME}
    run_tool "${R13}" --base HEAD --run
    typeset -F t13b=${EPOCHREALTIME}
    XENV=()
    if (( RC == 1 )) && [[ "${OUT}" == *"FAIL tests/unit/stuck.test.zsh"* ]] && (( t13b - t13a < 15 )); then
        test_pass "R13 the stuck suite is FAIL after ${$(( t13b - t13a ))[1,5]}s (timeout 1 plus kill-after 1)"
    else
        test_fail "R13 stuck suite" "rc ${RC} after ${$(( t13b - t13a ))[1,5]}s: ${OUT}"
    fi

    # R14
    test_start "R14 a renamed file counts under its old path too"
    R14="${SCRATCH}/r14"; new_repo r14
    "${GIT[@]}" -C "${R14}" mv lib/beta lib/beta2
    run_tool "${R14}" --base HEAD
    if (( RC == 0 )) && [[ "${OUT}" == *"tests/unit/b.test.zsh"* ]]; then
        test_pass "R14 lib/beta renamed to lib/beta2 still finds b.test.zsh, which names the old path"
    else
        test_fail "R14 rename" "rc ${RC}: ${OUT}"
    fi

    # R15
    test_start "R15 a hang-up signal removes the scratch root before the tool exits"
    R15="${SCRATCH}/r15"; new_repo r15
    print -r -- more >> "${R15}/lib/hang"
    pid15=''
    ( cd "${R15}" && exec env -i HOME="${R15}/home" PATH="${PATH}" TMPDIR="${R15}/tmp" RT_STATE="${R15}-state" zsh bin/vde-run-touched-suites.zsh --base HEAD --run </dev/null >"${R15}/out" 2>&1 ) &
    pid15=$!
    zmodload zsh/zselect 2>/dev/null
    for (( i15 = 0; i15 < 100; i15++ )); do [[ -s "${R15}-state/hang-ready" ]] && break; zselect -t 10; done
    t15="$(<"${R15}-state/hang-ready" 2>/dev/null)"
    typeset -F t15a=${EPOCHREALTIME}
    kill -HUP "${pid15}" 2>/dev/null
    wait "${pid15}" 2>/dev/null
    typeset -F t15b=${EPOCHREALTIME}
    root15="/${${(s:/:)t15}[1]}/${${(s:/:)t15}[2]}"
    zselect -t 15
    beat15a="$(<"${R15}-state/hang-beat" 2>/dev/null)"
    zselect -t 40
    beat15b="$(<"${R15}-state/hang-beat" 2>/dev/null)"
    if [[ -n "${t15}" && ! -e "${t15}" && ! -e "${root15}" && -n "${beat15a}" && "${beat15a}" == "${beat15b}" ]] && (( t15b - t15a < 8 )); then
        test_pass "R15 SIGHUP stopped the tool in ${$(( t15b - t15a ))[1,5]}s (the suite it ran would have taken 15s), stopped that suite and removed the scratch root"
    else
        test_fail "R15 hang-up" "after ${$(( t15b - t15a ))[1,5]}s the TMPDIR of the running suite exists=$([[ -e "${t15}" ]] && print yes || print no), root exists=$([[ -e "${root15}" ]] && print yes || print no)"
        [[ "${root15}" == ${~RUNROOT} ]] && rm -rf -- "${root15}"
    fi


    # R16 to R20: a suite that reaches a file through a glob (found 2026-12-14: tests/unit/ci-apt-install.test.zsh loops over
    # .github/workflows/*.yml, so a change to vde-ci.yml did not list it and the push gate was the first to fail).
    # add_glob_suite REPO TEXT: a stub suite whose text holds TEXT, committed, so only the file the case then adds is changed
    add_glob_suite() {
        print -l -- '#!/usr/bin/env zsh' "# ${2}" 'exit 0' > "${1}/tests/unit/glob.test.zsh"
        "${GIT[@]}" -C "${1}" add -A && "${GIT[@]}" -C "${1}" commit -q -m glob-suite
    }

    test_start "R16 a suite whose text holds the file's directory and a glob that matches the file name is listed"
    R16="${SCRATCH}/r16"; new_repo r16
    add_glob_suite "${R16}" 'loops over "${ROOT}"/lib/z*(N)'
    print -r -- fresh > "${R16}/lib/zeta"
    run_tool "${R16}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/glob.test.zsh; then
        test_pass "R16 the new lib/zeta finds exactly glob.test.zsh through lib/z*"
    else
        test_fail "R16 glob match" "rc ${RC}: ${OUT}"
    fi

    test_start "R17 a glob in the right directory that does not match the file name does not list the suite"
    R17="${SCRATCH}/r17"; new_repo r17
    add_glob_suite "${R17}" 'loops over lib/q*'
    print -r -- fresh > "${R17}/lib/zeta"
    run_tool "${R17}" --base HEAD
    if (( RC == 0 )) && lines_are "no unit suite names a changed file"; then
        test_pass "R17 lib/q* does not name lib/zeta"
    else
        test_fail "R17 glob without a match" "rc ${RC}: ${OUT}"
    fi

    test_start "R18 a glob in another directory does not list the suite"
    R18="${SCRATCH}/r18"; new_repo r18
    add_glob_suite "${R18}" 'loops over other/z*'
    print -r -- fresh > "${R18}/lib/zeta"
    run_tool "${R18}" --base HEAD
    if (( RC == 0 )) && lines_are "no unit suite names a changed file"; then
        test_pass "R18 other/z* does not name lib/zeta"
    else
        test_fail "R18 glob in another directory" "rc ${RC}: ${OUT}"
    fi

    test_start "R19 a glob over a subdirectory level (lib/*/zeta) does not list a file of lib itself"
    R19="${SCRATCH}/r19"; new_repo r19
    add_glob_suite "${R19}" 'loops over lib/*/zeta'
    print -r -- fresh > "${R19}/lib/zeta"
    run_tool "${R19}" --base HEAD
    if (( RC == 0 )) && lines_are "no unit suite names a changed file"; then
        test_pass "R19 lib/*/zeta does not name lib/zeta"
    else
        test_fail "R19 glob over a subdirectory" "rc ${RC}: ${OUT}"
    fi

    test_start "R22 a glob search that fails fails the tool with exit 2 and says so, never 'no unit suite names a changed file'"
    R22="${SCRATCH}/r22"; new_repo r22
    add_glob_suite "${R22}" 'loops over lib/z*(N)'
    print -r -- fresh > "${R22}/lib/zeta"
    # a grep that fails only for the glob search (its pattern holds the glob character class), so the file-name search before it passes
    mkdir -p -- "${R22}-shim"
    print -l -- "#!${commands[zsh]}" 'for a in "$@"; do [[ "$a" == *"[*?]"* ]] && exit 2; done' "exec ${commands[grep]} \"\$@\"" > "${R22}-shim/grep"
    chmod +x "${R22}-shim/grep"
    XENV=( PATH="${R22}-shim:${PATH}" )
    run_tool "${R22}" --base HEAD
    XENV=()
    if (( RC == 2 )) && [[ "${OUT}" == *"cannot search the unit suites for a glob over lib"* && "${OUT}" != *"no unit suite names a changed file"* ]]; then
        test_pass "R22 the failing glob search gives rc 2 and names the directory"
    else
        test_fail "R22 glob search failure" "rc ${RC}: ${OUT}"
    fi

    test_start "R23 the directory must start a path component: otherlib/z* does not reach lib/zeta"
    R23="${SCRATCH}/r23"; new_repo r23
    add_glob_suite "${R23}" 'loops over otherlib/z*(N)'
    print -r -- fresh > "${R23}/lib/zeta"
    run_tool "${R23}" --base HEAD
    if (( RC == 0 )) && lines_are "no unit suite names a changed file"; then
        test_pass "R23 otherlib/z* does not name lib/zeta"
    else
        test_fail "R23 directory as the tail of a longer word" "rc ${RC}: ${OUT}"
    fi

    test_start "R24 a suite whose file name holds a colon is listed under its whole name"
    R24="${SCRATCH}/r24"; new_repo r24
    print -l -- '#!/usr/bin/env zsh' '# loops over lib/z*(N)' 'exit 0' > "${R24}/tests/unit/a:b.test.zsh"
    "${GIT[@]}" -C "${R24}" add -A && "${GIT[@]}" -C "${R24}" commit -q -m colon-suite
    print -r -- fresh > "${R24}/lib/zeta"
    run_tool "${R24}" --base HEAD
    if (( RC == 0 )) && lines_are "tests/unit/a:b.test.zsh"; then
        test_pass "R24 tests/unit/a:b.test.zsh is listed whole"
    else
        test_fail "R24 colon in a suite name" "rc ${RC}: ${OUT}"
    fi

    test_start "R25 a failing read of one candidate suite fails the tool with exit 2 and names that suite"
    R25="${SCRATCH}/r25"; new_repo r25
    add_glob_suite "${R25}" 'loops over lib/z*(N)'
    print -r -- fresh > "${R25}/lib/zeta"
    # a grep that fails only when it prints matches (-o) for the glob search: the search that only lists names passes first
    mkdir -p -- "${R25}-shim"
    print -l -- "#!${commands[zsh]}" 'for a in "$@"; do [[ "$a" == *"[*?]"* ]] && typeset -g hit=1; [[ "$a" == -oE ]] && typeset -g only=1; done' '(( hit && only )) && exit 2' "exec ${commands[grep]} \"\$@\"" > "${R25}-shim/grep"
    chmod +x "${R25}-shim/grep"
    XENV=( PATH="${R25}-shim:${PATH}" )
    run_tool "${R25}" --base HEAD
    XENV=()
    if (( RC == 2 )) && [[ "${OUT}" == *"cannot search tests/unit/glob.test.zsh for a glob over lib"* ]]; then
        test_pass "R25 the failing read names tests/unit/glob.test.zsh and gives rc 2"
    else
        test_fail "R25 candidate read failure" "rc ${RC}: ${OUT}"
    fi

    test_start "R21 a directory name with regular-expression characters is matched literally"
    R21="${SCRATCH}/r21"; new_repo r21
    add_glob_suite "${R21}" 'loops over d[1]+x/z*(N)'
    mkdir -p -- "${R21}/d[1]+x"
    print -r -- fresh > "${R21}/d[1]+x/zeta"
    run_tool "${R21}" --base HEAD
    if (( RC == 0 )) && lines_are tests/unit/glob.test.zsh; then
        test_pass "R21 d[1]+x/zeta finds exactly glob.test.zsh through d[1]+x/z*"
    else
        test_fail "R21 directory with regex characters" "rc ${RC}: ${OUT}"
    fi

    test_start "R20 an extension glob lists the suite for a .cfg file and not for a .txt file"
    R20="${SCRATCH}/r20"; new_repo r20
    add_glob_suite "${R20}" 'loops over lib/*.cfg(N)'
    print -r -- fresh > "${R20}/lib/one.cfg"
    run_tool "${R20}" --base HEAD
    typeset r20_cfg_rc=${RC} r20_cfg_out="${OUT}"
    rm -f -- "${R20}/lib/one.cfg"
    print -r -- fresh > "${R20}/lib/one.txt"
    run_tool "${R20}" --base HEAD
    if (( r20_cfg_rc == 0 )) && [[ "${r20_cfg_out//$'\n'/}" == "tests/unit/glob.test.zsh" ]] && (( RC == 0 )) && lines_are "no unit suite names a changed file"; then
        test_pass "R20 lib/*.cfg names lib/one.cfg and not lib/one.txt"
    else
        test_fail "R20 extension glob" "cfg: rc ${r20_cfg_rc} ${r20_cfg_out}; txt: rc ${RC} ${OUT}"
    fi
}

main "$@"
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
