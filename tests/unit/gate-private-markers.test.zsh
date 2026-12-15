#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Tests for issue #834: the push gate must enforce the private-word check of tests/unit/agent-state-files.test.zsh.
# The gate runs every suite under a scratch HOME (githooks/gate-tree.zsh), so a suite cannot find the private word list
# under the real home and used to skip the check. The gate now resolves the list from the REAL home before the scrub and
# hands its path to the suites; the scrub itself stays.
#
# Cases:
#   R1-R8  lib/vde-security-dir: vde_private_markers_resolve prints the list path and returns 0 when the list is usable;
#          10 when the private directory does not exist (a fork, CI: shapes only); 11 when the directory exists but the
#          list is missing, empty (comments only) or unreadable; an explicit VDE_PRIVATE_MARKERS_FILE that is unusable is
#          also 11 (an explicit request fails closed).
#   G1-G2  the real gate-tree hands the suites VDE_PRIVATE_MARKERS_FILE while their HOME stays the scratch HOME.
#   G3     a MISSING list is a loud notice (shapes only), never a block: a fork or fresh machine must keep working; with
#          VDE_REQUIRE_PRIVATE_MARKERS=1 (the maintainer's setting) a missing list blocks.
#   G4-G5  an empty or unreadable list blocks the push (rc 4), loudly, and no
#          suite runs.
#   G6     no private directory: the gate goes on, says loudly that only the shapes are checked, and the suite sees no list.
#   G7     end to end: the real agent-state-files suite under the real gate FAILS (rc 3) when a state file holds a word
#          from the list, and passes when it does not.
#
# The words used here are synthetic. Nothing private is written in this file.

# Hermetic: the push gate exports VDE_PRIVATE_MARKERS_FILE to every suite (that is the point of #834), and a caller may
# set VDE_SECURITY_DIR or VDE_REQUIRE_PRIVATE_MARKERS (the maintainer's own setting). This test builds its own private
# directories and sets what it needs inline, so it must not inherit any of them.
unset VDE_PRIVATE_MARKERS_FILE VDE_SECURITY_DIR VDE_REQUIRE_PRIVATE_MARKERS

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi
typeset ROOT="${VDE_ROOT_DIR}"

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }
test_skip()  { print -r -- "[SKIP] $1"; }
# verdict <label> <status> <detail>: pass when status is 0.
verdict() { if (( $2 == 0 )); then test_pass "$1"; else test_fail "$1" "$3"; fi }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)"
[[ -n "$SCRATCH" ]] || { print -r -- "no scratch directory"; exit 1; }
typeset BASE="${SCRATCH}/gate-markers"
mkdir -p "$BASE"

# ---------------------------------------------------------------------------------------------------- the resolver
test_start "R: the resolver in lib/vde-security-dir"
if [[ -f "${ROOT}/lib/vde-security-dir" ]]; then
    source "${ROOT}/lib/vde-security-dir"
fi
typeset -i have_resolver=0
(( $+functions[vde_private_markers_resolve] )) && have_resolver=1
verdict "R0 the resolver function exists" $(( have_resolver ? 0 : 1 )) "vde_private_markers_resolve is not defined by lib/vde-security-dir"

# mk_secdir <name> <list contents or NONE>: a private directory with (or without) the list; prints its path.
mk_secdir() {
    local d="${BASE}/sec-$1"
    mkdir -p "$d"
    chmod 700 "$d"
    if [[ "$2" != NONE ]]; then
        print -r -- "$2" > "${d}/state-private-markers.txt"
        chmod 600 "${d}/state-private-markers.txt"
    fi
    print -r -- "$d"
}
typeset GOODLIST=$'# synthetic list\nzz-planted-private-word'

# No "if the resolver exists" guard: with the resolver missing these cases must FAIL (rc 127), so each is shown failing first.
typeset d out rc
d="$(mk_secdir r1 "$GOODLIST")"
out="$(VDE_SECURITY_DIR="$d" vde_private_markers_resolve)"; rc=$?
[[ $rc -eq 0 && "$out" == "${d}/state-private-markers.txt" ]]; verdict "R1 a usable list: rc 0 and its path" $? "rc ${rc}, out [${out}]"
out="$(VDE_SECURITY_DIR="${BASE}/no-such-dir" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 10 ]]; verdict "R2 no private directory: rc 10" $? "rc ${rc}, out [${out}]"
d="$(mk_secdir r3 NONE)"
out="$(VDE_SECURITY_DIR="$d" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 10 ]]; verdict "R3 directory without a list: rc 10 (a fork or fresh machine, shapes only)" $? "rc ${rc}, out [${out}]"
out="$(VDE_REQUIRE_PRIVATE_MARKERS=1 VDE_SECURITY_DIR="$d" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 11 && "$out" == *"unusable: missing"* ]]; verdict "R3b the same, with VDE_REQUIRE_PRIVATE_MARKERS=1: rc 11, reason missing (the maintainer's setting fails closed)" $? "rc ${rc}, out [${out}]"
d="$(mk_secdir r4 $'# only a comment\n\n')"
out="$(VDE_SECURITY_DIR="$d" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 11 && "$out" == *"unusable: no marker in it"* ]]; verdict "R4 a list with no marker: rc 11, reason no marker in it" $? "rc ${rc}, out [${out}]"
if (( EUID == 0 )); then
    test_skip "R5 an unreadable list cannot be shown as root"
else
    d="$(mk_secdir r5 "$GOODLIST")"
    chmod 000 "${d}/state-private-markers.txt"
    out="$(VDE_SECURITY_DIR="$d" vde_private_markers_resolve 2>&1)"; rc=$?
    chmod 600 "${d}/state-private-markers.txt"
    [[ $rc -eq 11 && "$out" == *"unusable: unreadable"* ]]; verdict "R5 an unreadable list: rc 11, reason unreadable" $? "rc ${rc}, out [${out}]"
fi
out="$(VDE_PRIVATE_MARKERS_FILE="${BASE}/missing-explicit.txt" VDE_SECURITY_DIR="$(mk_secdir r6 "$GOODLIST")" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 11 && "$out" == *"unusable: missing"* ]]; verdict "R6 an explicit file that is missing: rc 11, reason missing (an explicit request fails closed)" $? "rc ${rc}, out [${out}]"
d="$(mk_secdir r9 "$GOODLIST")"
out="$(cd "$d" && VDE_PRIVATE_MARKERS_FILE=state-private-markers.txt vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 11 && "$out" == *"unusable: must be an absolute path"* ]]; verdict "R9 a relative explicit file is refused even where it exists relative to the cwd: rc 11, reason must be an absolute path" $? "rc ${rc}, out [${out}]"
d="$(mk_secdir r7 NONE)"; mkdir -p "${d}/state-private-markers.txt"
out="$(VDE_SECURITY_DIR="$d" vde_private_markers_resolve 2>&1)"; rc=$?
[[ $rc -eq 11 && "$out" == *"unusable: not a regular file"* ]]; verdict "R7 a directory in place of the list: rc 11, reason not a regular file" $? "rc ${rc}, out [${out}]"
out="$(VDE_SECURITY_DIR="$(mk_secdir r8 "$GOODLIST")" vde_private_markers_resolve 2>&1 >/dev/null)"
[[ "$out" != *zz-planted-private-word* ]]; verdict "R8 the resolver never prints the list content" $? "stderr: [${out}]"

# ---------------------------------------------------------------------------------------------------- the real gate
typeset GT="${BASE}/repo" GSTATE="${BASE}/state" CALLERHOME="${BASE}/callerhome" GT_STUBS="${BASE}/stubs"
mkdir -p "${GT}/githooks" "${GT}/lib" "${GT}/bin" "${GT}/tests/unit" "${GT}/.gemini/STATE" "${GT}/plans" "${GSTATE}" "${CALLERHOME}" "${GT_STUBS}"
typeset f
for f in githooks/gate-tree.zsh; do cp "${ROOT}/${f}" "${GT}/${f}"; done
for f in vde-test-env vde-gate-commits vde-junit-timing vde-security-dir vde-gate-history; do
    [[ -f "${ROOT}/lib/${f}" ]] && cp "${ROOT}/lib/${f}" "${GT}/lib/${f}"
done
# stubs: the audit passes; the suite runner lists one runnable suite (probe) and the real agent-state suite.
print -r -- $'#!/usr/bin/env zsh\nexit 0' > "${GT}/bin/vde-enforce-uap.zsh"
cat > "${GT}/tests/run-sovereign-tests.zsh" <<'EOF'
#!/usr/bin/env zsh
if [[ "$1" == --list ]]; then
    print -r -- "run probe.test.zsh"
    print -r -- "run agent-state-files.test.zsh"
    exit 0
fi
exit 0
EOF
# the probe suite records what it sees
cat > "${GT}/tests/unit/probe.test.zsh" <<'EOF'
#!/usr/bin/env zsh
typeset state="${GATE_PROBE_STATE}"
print -r -- "home=${HOME}" >> "${state}/probe.log"
print -r -- "markers=${VDE_PRIVATE_MARKERS_FILE-unset}" >> "${state}/probe.log"
if [[ -n "${VDE_PRIVATE_MARKERS_FILE}" && -r "${VDE_PRIVATE_MARKERS_FILE}" ]]; then
    print -r -- "lines=$(grep -c -v -E '^(#|$)' "${VDE_PRIVATE_MARKERS_FILE}")" >> "${state}/probe.log"
fi
exit 0
EOF
# the real state files and the real agent-state suite (with the shared helper library it sources), for the end-to-end case
for f in .gemini/STATE/handoff.md .gemini/STATE/MEMORY.md .gemini/STATE/session_handover.md plans/session_handover_remediation.md .gemini/instructions.md AGENTS.md tests/unit/agent-state-files.test.zsh tests/lib/wiring-check.zsh; do
    mkdir -p "${GT}/${f:h}"
    cp "${ROOT}/${f}" "${GT}/${f}"
done
(
    cd "${GT}" || exit 1
    env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git init -q . && git config user.email gate-test && git config user.name t \
        && git config commit.gpgsign false && git add -A && git commit -q -m base
) || { print -r -- "cannot build the gate fixture"; exit 1; }

# caller_private <list contents | NONE | ABSENT>: sets up the private directory under the CALLER's home, as on a real
# machine (no VDE_SECURITY_DIR variable: the default is $HOME/.vde-security, and the gate replaces HOME for the suites).
# Prints the path of the list it would use.
caller_private() {
    local d="${CALLERHOME}/.vde-security"
    if [[ -e "${d}/state-private-markers.txt" ]]; then
        chmod 600 "${d}/state-private-markers.txt"
        command rm -f "${d}/state-private-markers.txt"
    fi
    [[ -d "$d" ]] && rmdir "$d"
    if [[ "$1" != ABSENT ]]; then
        mkdir -p "$d"
        chmod 700 "$d"
        [[ "$1" == NONE ]] || { print -r -- "$1" > "${d}/state-private-markers.txt"; chmod 600 "${d}/state-private-markers.txt"; }
    fi
    print -r -- "${d}/state-private-markers.txt"
}

# gate_run: runs the real gate-tree (fast tier) on HEAD of the fixture; extra env as arguments (NAME=value ...).
typeset GATE_OUT="" GATE_RC=0
gate_run() {
    : > "${GSTATE}/probe.log"
    GATE_OUT="$(cd "${GT}" && env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE HOME="${CALLERHOME}" GATE_PROBE_STATE="${GSTATE}" VDE_GATE_HISTORY_FILE=off "$@" zsh githooks/gate-tree.zsh fast 2>&1)"
    GATE_RC=$?
}
# new_commit <suite basename> <note>: a commit that changes that suite, so the fast tier runs it.
new_commit() {
    print -r -- "# $2" >> "${GT}/tests/unit/$1"
    ( cd "${GT}" && env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git commit -q -am "$2" )
}
probe_has() { grep -q -F -- "$1" "${GSTATE}/probe.log"; }

# G1, G2: a usable list is handed to the suites, and the scrub stays.
test_start "G1/G2: the gate hands the suites the list path; their HOME stays the scratch HOME"
typeset list1="$(caller_private "$GOODLIST")"
new_commit probe.test.zsh g1
gate_run
[[ $GATE_RC -eq 0 ]]; verdict "G1 the gate passes (rc 0)" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
probe_has "markers=${list1}"; verdict "G1 the suite sees VDE_PRIVATE_MARKERS_FILE = the real list" $? "probe log: $(<"${GSTATE}/probe.log")"
probe_has "lines=1"; verdict "G2 the suite can read the list (1 marker)" $? "probe log: $(<"${GSTATE}/probe.log")"
! probe_has "home=${CALLERHOME}"; verdict "G2 the suite's HOME is NOT the caller's HOME (the scrub stays)" $? "probe log: $(<"${GSTATE}/probe.log")"

# G9: a list path with glob characters reaches the suites unchanged (a pin; a review claimed it would be expanded).
test_start "G9: a list path containing glob characters reaches the suites intact"
typeset globdir="${BASE}/gl[ob]*?dir"
mkdir -p "$globdir" && print -r -- "$GOODLIST" > "${globdir}/list.txt"
new_commit probe.test.zsh g9
gate_run VDE_PRIVATE_MARKERS_FILE="${globdir}/list.txt"
[[ $GATE_RC -eq 0 ]]; verdict "G9 the gate passes (rc 0)" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
probe_has "markers=${globdir}/list.txt"; verdict "G9 the suite sees the path with its glob characters unchanged" $? "probe log: $(<"${GSTATE}/probe.log")"

# G3: a MISSING list in an existing private directory (a fork, a fresh machine after the audit created the directory):
# a loud notice and the push goes on. With VDE_REQUIRE_PRIVATE_MARKERS=1 (the maintainer's setting) it blocks.
test_start "G3: the private directory exists but has no list: loud notice, the push goes on"
caller_private NONE >/dev/null
new_commit probe.test.zsh g3
gate_run
[[ $GATE_RC -eq 0 ]]; verdict "G3 rc 0 (a fork or fresh machine is not blocked)" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
[[ "$GATE_OUT" == *"only the shapes"* ]]; verdict "G3 the output says only the shapes are checked" $? "output: ${GATE_OUT[1,500]}"
probe_has "markers=unset"; verdict "G3 the suite sees no list" $? "probe log: $(<"${GSTATE}/probe.log")"

test_start "G3b: the same machine with VDE_REQUIRE_PRIVATE_MARKERS=1: the push is blocked"
new_commit probe.test.zsh g3b
gate_run VDE_REQUIRE_PRIVATE_MARKERS=1
[[ $GATE_RC -eq 4 ]]; verdict "G3b rc 4 (the gate could not run)" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
[[ "$GATE_OUT" == *"private word list"* ]]; verdict "G3b the message names the private word list" $? "output: ${GATE_OUT[1,400]}"
[[ ! -s "${GSTATE}/probe.log" ]]; verdict "G3b no suite ran" $? "probe log: $(<"${GSTATE}/probe.log")"

test_start "G4: the list holds no marker (comments only): the push is blocked (no variable needed)"
caller_private $'# only a comment\n' >/dev/null
new_commit probe.test.zsh g4
gate_run
[[ $GATE_RC -eq 4 ]]; verdict "G4 rc 4" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
[[ ! -s "${GSTATE}/probe.log" ]]; verdict "G4 no suite ran" $? "probe log: $(<"${GSTATE}/probe.log")"

test_start "G5: the list is unreadable: the push is blocked"
if (( EUID == 0 )); then
    test_skip "G5 an unreadable list cannot be shown as root"
else
    typeset list5="$(caller_private "$GOODLIST")"
    chmod 000 "${list5}"
    new_commit probe.test.zsh g5
    gate_run
    chmod 600 "${list5}"
    [[ $GATE_RC -eq 4 ]]; verdict "G5 rc 4" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
    [[ ! -s "${GSTATE}/probe.log" ]]; verdict "G5 no suite ran" $? "probe log: $(<"${GSTATE}/probe.log")"
fi

# G6: no private directory at all (a fork, CI): go on, loudly; shapes only.
test_start "G6: no private directory: the gate goes on and says loudly that only the shapes are checked"
caller_private ABSENT >/dev/null
new_commit probe.test.zsh g6
gate_run
[[ $GATE_RC -eq 0 ]]; verdict "G6 rc 0" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
[[ "$GATE_OUT" == *"only the shapes"* ]]; verdict "G6 the output says only the shapes are checked" $? "output: ${GATE_OUT[1,500]}"
probe_has "markers=unset"; verdict "G6 the suite sees no list" $? "probe log: $(<"${GSTATE}/probe.log")"

# G7: end to end with the real agent-state suite: a planted word from the list blocks the push.
test_start "G7: a state file holding a listed word fails the real agent-state suite under the gate; without it the suite passes"
caller_private "$GOODLIST" >/dev/null
new_commit agent-state-files.test.zsh g7-clean
gate_run
[[ $GATE_RC -eq 0 ]]; verdict "G7 clean state files: the gate passes" $? "rc ${GATE_RC}: ${GATE_OUT[1,600]}"
print -r -- "zz-planted-private-word" >> "${GT}/.gemini/STATE/handoff.md"
new_commit agent-state-files.test.zsh g7-planted
gate_run
[[ $GATE_RC -eq 3 ]]; verdict "G7 a planted listed word: the gate fails (rc 3)" $? "rc ${GATE_RC}: ${GATE_OUT[1,600]}"
[[ "$GATE_OUT" == *"agent-state-files.test.zsh"* && "$GATE_OUT" == *"private marker present"* ]]; verdict "G7 the output names the suite and the private marker" $? "output: ${GATE_OUT[1,800]}"
[[ "$GATE_OUT" != *"zz-planted-private-word"* ]]; verdict "G7 the failing output does NOT echo the private word (it names the list position)" $? "output: ${GATE_OUT[1,600]}"
[[ "$GATE_OUT" != *"[SKIP] C4 private words"* ]]; verdict "G7 the word check was NOT skipped" $? "output: ${GATE_OUT[1,500]}"

# G8: the fork-blocking regression found by the fresh-eyes review: the real audit creates the private directory, so on a
# machine without the list the SECOND push used to be blocked. The audit stub here does what the real one does.
test_start "G8: a fresh machine: the audit creates the private directory, and the next pushes are still not blocked"
caller_private ABSENT >/dev/null
print -r -- $'#!/usr/bin/env zsh\nmkdir -p "${HOME}/.vde-security" && chmod 700 "${HOME}/.vde-security"\nexit 0' > "${GT}/bin/vde-enforce-uap.zsh"
( cd "${GT}" && env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE git commit -q -am "g8 audit that creates the directory" )
new_commit probe.test.zsh g8-first
gate_run
[[ $GATE_RC -eq 0 && -d "${CALLERHOME}/.vde-security" ]]; verdict "G8 first push: rc 0 and the audit created the directory" $? "rc ${GATE_RC}, dir: $([[ -d ${CALLERHOME}/.vde-security ]] && print yes || print no): ${GATE_OUT[1,300]}"
new_commit probe.test.zsh g8-second
gate_run
[[ $GATE_RC -eq 0 ]]; verdict "G8 second push (the directory now exists, still no list): rc 0, not blocked" $? "rc ${GATE_RC}: ${GATE_OUT[1,400]}"
[[ "$GATE_OUT" == *"only the shapes"* ]]; verdict "G8 second push still says only the shapes are checked" $? "output: ${GATE_OUT[1,400]}"

# G10: the state-files suite itself fails closed when run by hand with an unusable list (the gate is protected by the
# resolver; a hand run used to print a SKIP and exit 0), and says loudly that only the shapes are checked when there is no list.
test_start "G10: run by hand, the state-files suite fails when the list it was given is unusable, and notices when there is none"
out="$(cd "${ROOT}" && VDE_PRIVATE_MARKERS_FILE="${BASE}/no-such-list.txt" zsh tests/unit/agent-state-files.test.zsh 2>&1)"; rc=$?
[[ $rc -ne 0 && "$out" == *"private word list unusable"* ]]; verdict "G10 an explicit list that is missing: the suite FAILS and says the list is unusable" $? "rc ${rc}: $(print -r -- "$out" | grep -E 'SKIP|unusable' | head -2)"
out="$(cd "${ROOT}" && env -u VDE_PRIVATE_MARKERS_FILE VDE_SECURITY_DIR="${BASE}/no-such-private-dir" zsh tests/unit/agent-state-files.test.zsh 2>&1)"; rc=$?
[[ $rc -eq 0 && "$out" == *"only the shapes"* ]]; verdict "G10 no list at all: the suite passes and says only the shapes are checked" $? "rc ${rc}: $(print -r -- "$out" | grep -E 'SKIP|FAIL' | head -2)"

# G11: every unit suite that runs the real gate (a non-comment reference to gate-tree.zsh or proof-of-life-hook.zsh) is
# hermetic against the private-list variables, through vde_test_env_clear_private_list or an inline unset. Without it,
# the maintainer's own VDE_REQUIRE_PRIVATE_MARKERS=1 made two gate suites fail (4 and 60 checks).
needs_hermetic() {   # needs_hermetic <suite text>: prints OFFENDER when it runs the gate and does not clear the variables
    local text="$1" code
    code="$(print -r -- "$text" | grep -v -E '^[[:space:]]*#')"
    if print -r -- "$code" | grep -q -E 'gate-tree\.zsh|proof-of-life-hook\.zsh' && ! print -r -- "$text" | grep -q -E 'vde_test_env_clear_private_list|unset VDE_PRIVATE_MARKERS_FILE'; then
        print -r -- OFFENDER
    fi
}
test_start "G11: every unit suite that runs the real gate clears the private-list variables"
typeset -a offenders=()
typeset suite_file
for suite_file in "${ROOT}"/tests/unit/*.test.zsh; do
    [[ -n "$(needs_hermetic "$(<"$suite_file")")" ]] && offenders+=("${suite_file:t}")
done
(( ${#offenders} == 0 )); verdict "G11 no gate-running suite is left inheriting the list variables" $? "offenders: ${(j:, :)offenders}"
[[ "$(needs_hermetic $'zsh githooks/gate-tree.zsh fast\nsource lib/x')" == OFFENDER ]]; verdict "G11 control: a suite that runs the gate and clears nothing is an offender" $? "not flagged"
[[ -z "$(needs_hermetic $'zsh githooks/gate-tree.zsh fast\nvde_test_env_clear_private_list')" ]]; verdict "G11 control: calling the helper is accepted" $? "flagged"
[[ -z "$(needs_hermetic $'zsh githooks/gate-tree.zsh fast\nunset VDE_PRIVATE_MARKERS_FILE VDE_SECURITY_DIR')" ]]; verdict "G11 control: an inline unset is accepted" $? "flagged"
[[ -z "$(needs_hermetic $'# gate-tree.zsh is mentioned only in a comment\necho hi')" ]]; verdict "G11 control: a comment-only mention is not an offender" $? "flagged"

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
