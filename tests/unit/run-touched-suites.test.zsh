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
#   R1  a changed file is matched to the suites that name it, and only those.
#   R2  a changed suite is listed itself.
#   R3  an untracked new file is found (it is part of the change before it is staged).
#   R4  the name is matched as a fixed string, never as a pattern.
#   R5  --run: passing suites give exit 0 and PASS lines; a failing one gives exit 1, a FAIL line and its first FAIL text.
#   R6  --run gives each suite a scratch HOME that is not the caller's, and leaves nothing behind.
#   R7  nothing changed: a plain message and exit 0.
#   R8  a bad option is refused with exit 2 and runs nothing.

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

typeset ROOT="${0:A:h:h:h}"
typeset TOOL_SRC="${ROOT}/bin/vde-run-touched-suites.zsh"
typeset -g OUT='' RC=0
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

typeset -a GIT=( git -c user.name=t -c user.email=t@t -c init.defaultBranch=develop )

new_repo() {  # new_repo NAME -> SCRATCH/NAME: a repository with the tool, five stub suites and four library files, all committed
    local r="${SCRATCH}/$1"
    mkdir -p "${r}/bin" "${r}/tests/unit" "${r}/lib" "${r}/home" "${r}/tmp" || return 1
    "${GIT[@]}" init -q "${r}" || return 1
    cp "${TOOL_SRC}" "${r}/bin/vde-run-touched-suites.zsh" 2>/dev/null
    local f
    for f in alpha beta g.h gxh; do print -r -- "${f}" > "${r}/lib/${f}"; done
    print -l -- '#!/usr/bin/env zsh' '# names lib/alpha' 'print -r -- "HOME-SEEN ${HOME} TMP-SEEN ${TMPDIR}" >> "${RT_STATE}/seen"' 'exit 0' > "${r}/tests/unit/a.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/beta' 'print -r -- "[FAIL] b broke: lib/beta"' 'exit 1' > "${r}/tests/unit/b.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names nothing' 'exit 0' > "${r}/tests/unit/c.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/g.h' 'exit 0' > "${r}/tests/unit/d.test.zsh"
    print -l -- '#!/usr/bin/env zsh' '# names lib/gxh' 'exit 0' > "${r}/tests/unit/e.test.zsh"
    "${GIT[@]}" -C "${r}" add -A && "${GIT[@]}" -C "${r}" commit -q -m base || return 1
}

run_tool() {  # run_tool FIXTURE ARGS...: OUT and RC; a clean environment, the fixture's own HOME and TMPDIR
    local r="$1" raw
    shift
    raw="$(cd "${r}" && env -i HOME="${r}/home" PATH="${PATH}" TMPDIR="${r}/tmp" RT_STATE="${r}" zsh bin/vde-run-touched-suites.zsh "$@" 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
}

# R1
test_start "R1 a changed file is matched to the suites that name it, and only those"
R1="${SCRATCH}/r1"; new_repo r1
print -r -- more >> "${R1}/lib/alpha"
run_tool "${R1}" --base HEAD
if (( RC == 0 )) && [[ "${OUT}" == *"tests/unit/a.test.zsh"* && "${OUT}" != *"b.test.zsh"* && "${OUT}" != *"c.test.zsh"* ]]; then
    test_pass "R1 lib/alpha lists a.test.zsh only"
else
    test_fail "R1 lib/alpha lists a.test.zsh only" "rc ${RC}: ${OUT}"
fi

# R2
test_start "R2 a changed suite is listed itself"
R2="${SCRATCH}/r2"; new_repo r2
print -r -- '# touched' >> "${R2}/tests/unit/c.test.zsh"
run_tool "${R2}" --base HEAD
if (( RC == 0 )) && [[ "${OUT}" == *"tests/unit/c.test.zsh"* ]]; then
    test_pass "R2 the changed suite c.test.zsh is listed"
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
if (( RC == 0 )) && [[ "${OUT}" == *"tests/unit/c.test.zsh"* ]]; then
    test_pass "R3 the untracked lib/newfile finds c.test.zsh"
else
    test_fail "R3 untracked file" "rc ${RC}: ${OUT}"
fi

# R4
test_start "R4 the name is matched as a fixed string, never as a pattern"
R4="${SCRATCH}/r4"; new_repo r4
print -r -- more >> "${R4}/lib/g.h"
run_tool "${R4}" --base HEAD
if (( RC == 0 )) && [[ "${OUT}" == *"tests/unit/d.test.zsh"* && "${OUT}" != *"e.test.zsh"* ]]; then
    test_pass "R4 lib/g.h lists d.test.zsh and not e.test.zsh (the dot is not a wildcard)"
else
    test_fail "R4 fixed string" "rc ${RC}: ${OUT}"
fi

# R5
test_start "R5 --run: passing suites exit 0 with PASS lines; a failing one exits 1 with FAIL and its first FAIL text"
R5="${SCRATCH}/r5"; new_repo r5
print -r -- more >> "${R5}/lib/alpha"
run_tool "${R5}" --base HEAD --run
r5ok=0; (( RC == 0 )) && [[ "${OUT}" == *"PASS tests/unit/a.test.zsh"* ]] && r5ok=1
print -r -- more >> "${R5}/lib/beta"
run_tool "${R5}" --base HEAD --run
if (( r5ok )) && (( RC == 1 )) && [[ "${OUT}" == *"FAIL tests/unit/b.test.zsh"* && "${OUT}" == *"b broke: lib/beta"* ]]; then
    test_pass "R5 pass gives rc 0 and PASS; a failing suite gives rc 1, FAIL and its first FAIL line"
else
    test_fail "R5 run" "first run ok=${r5ok}; second rc ${RC}: ${OUT}"
fi

# R6
test_start "R6 --run gives each suite a scratch HOME and TMPDIR, not the caller's, and leaves nothing behind"
R6="${SCRATCH}/r6"; new_repo r6
print -r -- more >> "${R6}/lib/alpha"
run_tool "${R6}" --base HEAD --run
seen6="$(<"${R6}/seen")"
left6=( "${R6}/tmp"/*(N) )
if [[ "${seen6}" == "HOME-SEEN "* && "${seen6}" != *"HOME-SEEN ${R6}/home "* && "${seen6}" != *"TMP-SEEN ${R6}/tmp "* && "${seen6}" == *"TMP-SEEN ${R6}/tmp/"* ]] && (( ${#left6} == 0 )); then
    test_pass "R6 the suite saw its own HOME and a TMPDIR inside the caller's, and ${#left6} entries remain"
else
    test_fail "R6 scratch" "seen: ${seen6}; left in TMPDIR: ${left6[*]}"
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
if (( RC == 2 )) && [[ ! -e "${R8}/seen" ]]; then
    test_pass "R8 unknown option: rc 2, nothing run"
else
    test_fail "R8 usage" "rc ${RC}: ${OUT}"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
