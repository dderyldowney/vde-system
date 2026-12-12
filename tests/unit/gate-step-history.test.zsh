#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
zmodload zsh/datetime
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The gate exports the private word list path and the maintainer may set the require flag; this suite builds its own fixtures.
vde_test_env_clear_private_list

# Unit Tests for Signet #837: the gate records every step's time in its own history file (vde-gate-history.jsonl).
#
#   lib/vde-gate-history   vde_gate_history_init sets GATE_HISTORY_FILE (from VDE_GATE_HISTORY_FILE; "off" = none; else
#                          <git common dir>/vde-gate-history.jsonl), GATE_HISTORY_RUN_ID, GATE_HISTORY_TREE, GATE_HISTORY_DIRTY.
#                          vde_gate_history_note <tier> <step> <seconds> <pass|fail> appends ONE JSON line and ALWAYS returns 0;
#                          a write failure prints one warning (once per process) on stderr and the caller goes on.
#   lib/vde-junit-timing   vde_junit_timing_rows <dir> prints "<seconds>TAB<testcase name>" per testcase of the JUnit XML files.
#   githooks/gate-tree.zsh _gate_timed records every step; the Proof of Life records one line per scenario ("pol: <name>").
#   bin/vde-test-report.zsh  section "(5) GATE STEPS" (mean, longest, runs per step) and json key "gate_steps"; the suite
#                          history numbers (sections 1-4) do not change when the gate history is present.
#
# Cases:
#   H1   a note writes exactly one line with every field, and the line matches the v1 shape
#   H2   a step name with a quote, a backslash and a tab stays ONE physical line, escaped
#   H3   a history path that cannot be written (a directory) still returns 0 for each note, prints ONE warning for two
#        notes, and the caller's own exit status is unchanged
#   H4   VDE_GATE_HISTORY_FILE=off writes nothing and returns 0
#   H5   the seconds field is a dot decimal under a comma-decimal locale (de_DE.UTF-8; SKIP when the locale is absent)
#   H6   the real gate (a stub fixture, as tests/unit/pre-push-gate-suite.test.zsh drives it) writes one line per step with the
#        expected names, and its exit status is identical when the history path is unwritable
#   H5b  a seconds value given with a comma ("1,5") is never written with a comma (locale-independent)
#   H7   vde_junit_timing_rows on a fixture JUnit directory prints "<seconds>TAB<pass|fail>TAB<name>" per testcase (dot decimal,
#        a failing child = fail, a skipped child = pass, a newline in a name = one row)
#   H12  the gate with a failing behave stub records "pol: <name>" with fail for the failing scenario and pass for the passing one
#   H13  a step with a DEL character is written escaped (no raw DEL) and section (5) of the report reads it back
#   H14  section (5) and the json gate_steps carry a per-step trend (the section (3) rule over the gate-run window): a steady
#        step, a slower step, a faster step and the two steps on the 5.0 percent band edges (+5.0 and -5.0, both steady) over
#        six runs, and a step in three runs reports not enough runs (need 4)
#   H8   the report: a fixture gate history of three runs gives section (5) with the right mean, longest and runs, and the
#        json key; with no gate history section (5) says (none recorded) and sections 1-4 equal the embedded golden text
#   H9   the suite history numbers (sections 1-4) do NOT change when a gate history with large values is present
#   H10  negative controls: each defect (missing field, unescaped quote, nonzero note status, wrong mean) is flagged by its
#        own checker on in-memory text; each control proves the mutation changed the text and the original passes
#   H11  the gate does not depend on the history library: with lib/vde-gate-history removed, the passing and the failing
#        gate keep the same exit status and the same [gate] step lines, write no history, and print at most one notice
#        line mentioning the history (none when the library is present)
#
#   H15  a RELATIVE VDE_GATE_HISTORY_FILE is made absolute at init: a note after a cd lands in the file under the original directory
#   H16  gate-only history (no suite history, empty or absent): section (5) still prints the steps and trends after the
#        "No test history yet" line (text), and the json has gate_steps
#   H17  a SHA-256 tree id (64 lowercase hex) is read; 40-hex is read; 41 and 63 hex are skipped as unreadable
#   H18  same-second runs (run ids differ only in pid and nonce, pids out of order) are ordered by FILE order: the --runs window
#        and the trend use the file order
#   H19  fast and full rows of one step are labelled "<step> (fast)" and "<step> (full)" when both tiers are in the window (text
#        and json), and unlabelled when only one tier is
#   H20  an empty step name: a note writes nothing, returns 0 and warns once naming the empty step; a history line with "step":""
#        is skipped and counted as unreadable by the report (exit 0, no stderr)
#   H21  an unreadable gate history (a directory in its place) prints "gate history unreadable: <path>" in section (5); the json
#        adds gate_history_unreadable:true and gate_lines_skipped:N only when those hold; a readable file with no skips adds neither
#   H22  the checks themselves: row_ok compares the columns exactly, the json checks parse the JSON; finding 2 (the default gate
#        path beside a --file suite history) is declined by design and pinned by one case
#
# Timestamps are checked by shape only (no clock is read). Nothing here waits, and no network or container is used.
# Logs and fixtures go under the scratch area of lib/vde-test-env (run with TMPDIR inside the worktree's .scratch).

# Fixture isolation (Signet #656): the GIT_* variables that select a repository would make the fixtures write into the enclosing one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi
typeset ROOT="${VDE_ROOT_DIR}"
typeset LIB="${ROOT}/lib/vde-gate-history"
typeset GATE="${ROOT}/githooks/gate-tree.zsh"
typeset REPORT_NEW="${ROOT}/bin/vde-test-report.zsh"

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
# test_skip counts as a pass with a visible SKIP line, like the other suites.
test_skip()  { print -r -- "[SKIP] $1: $2"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
# check LABEL DETAIL STATUS: passes when STATUS is 0, else fails with DETAIL.
check() { if (( $3 == 0 )); then test_pass "$1"; else test_fail "$1" "$2"; fi }

# The v1 shape of a gate-history line (issue #837): run id, ts, tree (40 lowercase hex), dirty, tier, step (JSON string), seconds
# (one decimal, dot), result. The step is a JSON string: no raw quote or control character, only valid escapes.
typeset GATE_RE='^\{"v":1,"run":"[0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{5}","ts":"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z","tree":"[0-9a-f]{40}","dirty":(true|false),"tier":"(fast|full)","step":"([^"\\]|\\.)*","seconds":[0-9]+\.[0-9]+,"result":"(pass|fail)"\}$'
typeset STEP_RE='"step":"([^"\\]|\\.)*","seconds":'
typeset ZTREE="$(printf '%040d' 0)"

# --- checkers (pure functions over text; used by the real cases and by the H10 controls) ---------------------------
gate_line_ok()  { [[ "$1" =~ $GATE_RE ]] }
step_escape_ok() { [[ "$1" =~ $STEP_RE ]] }
note_rc_ok()    { [[ "$1" == *'r1=0 r2=0'* ]] }
# row_ok TEXT NAME MEAN MAX RUNS: some line of TEXT is a section (5) row whose first three columns are exactly MEAN, MAX and RUNS
# and whose remaining columns are exactly NAME (compared as written: a mean of 120.0 never satisfies 20.0).
row_ok() {
    local line
    local -a words
    for line in "${(@f)1}"; do
        words=( ${=line} )
        (( ${#words} >= 4 )) || continue
        [[ "${words[1]}" == "$3" && "${words[2]}" == "$4" && "${words[3]}" == "$5" ]] || continue
        [[ "${(j: :)words[4,-1]}" == "$2" ]] && return 0
    done
    return 1
}
# json_gate_ok TEXT DOC: passes when TEXT parses as JSON and its gate_steps equals the gate_steps of DOC (both parsed).
json_gate_ok() {
    python3 -I -c 'import json, sys
try:
    got = json.loads(sys.argv[1])["gate_steps"]
    want = json.loads(sys.argv[2])["gate_steps"]
except Exception:
    sys.exit(1)
sys.exit(0 if got == want else 1)' "$1" "$2"
}
# json_field TEXT KEY: REPLY is the value of KEY in TEXT as JSON ("<absent>" when missing, "<not json>" when TEXT does not parse).
json_field() {
    REPLY="$(python3 -I -c 'import json, sys
try:
    d = json.loads(sys.argv[1])
except Exception:
    print("<not json>")
    sys.exit(0)
print(json.dumps(d[sys.argv[2]], sort_keys=True) if sys.argv[2] in d else "<absent>")' "$1" "$2")"
}
# json_is TEXT KEY VALUE: passes when json_field gives VALUE.
json_is() { json_field "$1" "$2"; [[ "${REPLY}" == "$3" ]] }
# The H10 checker for the mean case: Proof of Life must show mean 20.0, longest 30.0 and 3 runs.
c4_row_ok() { row_ok "$1" "Proof of Life" "20.0" "30.0" "3" }

# control LABEL ORIGINAL MUTANT CHECK: the checker passes the original, the mutant differs from the original, and the
# checker flags the mutant. A control whose mutation changed nothing is vacuous and fails.
control() {
    local label="$1" orig="$2" mut="$3" chk="$4"
    if [[ "${orig}" == "${mut}" ]]; then test_fail "${label}" "the mutation changed nothing (vacuous control)"; return 0; fi
    if ! "${chk}" "${orig}"; then test_fail "${label}" "the checker rejects the original, so the control has no baseline"; return 0; fi
    if "${chk}" "${mut}"; then test_fail "${label}" "the checker accepts the defective text"; return 0; fi
    test_pass "${label}"
}

# line_count FILE: the number of physical lines in FILE (0 when it is missing or empty).
line_count() {
    local t
    local -a ls
    if [[ -f "$1" ]]; then
        t="$(<"$1")"
        if [[ -n "${t}" ]]; then ls=("${(@f)t}"); print -r -- "${#ls}"; else print -r -- 0; fi
    else
        print -r -- 0
    fi
}

# nonempty_lines TEXT: the number of non-empty lines of TEXT.
nonempty_lines() {
    local l
    typeset -i n=0
    for l in "${(@f)1}"; do [[ -n "${l}" ]] && n+=1; done
    print -r -- "${n}"
}

# ---------------------------------------------------------------------------------------------------- the scratch area
typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || { print -r -- "no scratch directory"; exit 1; }
SCRATCH="$(mktemp -d "${SCRATCH}/gate-history.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT
mkdir -p "${SCRATCH}/home" || exit 1

# The git fixture every library case runs in (the history file lives in its git common directory).
typeset REPO="${SCRATCH}/repo"
mkdir -p "${REPO}" || exit 1
if ! ( cd -- "${REPO}" && git init -q . && git -c user.name=fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m fixture ); then
    print -r -- "cannot build the git fixture under ${REPO}"
    exit 1
fi

# lib_script HIST SNIPPET: runs SNIPPET in a fresh zsh, inside the fixture repository, after sourcing lib/vde-gate-history and
# vde_gate_history_init. Extra environment (LIB_ENV) is passed last, so it can override the locale. Sets OUT, ERR and RC.
typeset -a LIB_ENV=()
lib_script() {
    local hist="$1" snippet="$2"
    ( cd -- "${REPO}" && env -i HOME="${REPO}/home" PATH="${PATH}" LC_ALL=C VDE_GATE_HISTORY_FILE="${hist}" "${LIB_ENV[@]}" \
        zsh -c "source \"${LIB}\" && vde_gate_history_init && ${snippet}" ) > "${SCRATCH}/lib.out" 2> "${SCRATCH}/lib.err"
    RC=$?
    OUT="$(<"${SCRATCH}/lib.out")"
    ERR="$(<"${SCRATCH}/lib.err")"
}

# ---------------------------------------------------------------------------------------------------- helper control
test_start "control: line_count counts physical lines (one 7-character line = 1, three lines = 3, empty = 0)"
typeset LC1="${SCRATCH}/lc-one.txt" LC3="${SCRATCH}/lc-three.txt" LC0="${SCRATCH}/lc-empty.txt"
print -r -- "abcdefg" > "${LC1}"
printf 'a\nb\nc\n' > "${LC3}"
: > "${LC0}"
typeset lc_detail="" lc_status=0
if (( $(line_count "${LC1}") != 1 )); then lc_status=1; lc_detail="one 7-character line counts $(line_count "${LC1}"), expected 1"; fi
if (( $(line_count "${LC3}") != 3 )); then lc_status=1; lc_detail="${lc_detail}; three lines count $(line_count "${LC3}"), expected 3"; fi
if (( $(line_count "${LC0}") != 0 )); then lc_status=1; lc_detail="${lc_detail}; empty counts $(line_count "${LC0}"), expected 0"; fi
check "control line_count: 1 / 3 / 0" "${lc_detail}" ${lc_status}

# ---------------------------------------------------------------------------------------------------- H1
test_start "H1 a note writes exactly one line with every field, in the v1 shape"
HIST1="${SCRATCH}/h1.jsonl"
rm -f -- "${HIST1}"
lib_script "${HIST1}" 'vde_gate_history_note full "Sovereign Audit" 1.5 pass'
L1="$(<"${HIST1}" 2>/dev/null)"
h1_status=0; h1_detail=''
if (( RC != 0 )); then h1_status=1; h1_detail="the note exited ${RC} (${ERR[1,200]})"
elif (( $(line_count "${HIST1}") != 1 )); then h1_status=1; h1_detail="the file has $(line_count "${HIST1}") lines, expected 1"
elif ! gate_line_ok "${L1}"; then h1_status=1; h1_detail="the line does not match the v1 shape: ${L1[1,200]}"
elif [[ "${L1}" != *'"tier":"full"'* || "${L1}" != *'"step":"Sovereign Audit"'* || "${L1}" != *'"seconds":1.5,"result":"pass"}'* ]]; then
    h1_status=1; h1_detail="tier, step or seconds/result is not as written: ${L1[1,200]}"
fi
check "H1 one line, every field, v1 shape" "${h1_detail}" ${h1_status}

# ---------------------------------------------------------------------------------------------------- H2
test_start "H2 a step name with a quote, a backslash and a tab stays one physical line, escaped"
HIST2="${SCRATCH}/h2.jsonl"
rm -f -- "${HIST2}"
LIB_ENV=( "GT_STEP=say \"hi\" \\ back	tab" )
rm -f -- "${HIST2}"
lib_script "${HIST2}" 'vde_gate_history_note full "$GT_STEP" 2.0 pass'
LIB_ENV=()
L2="$(<"${HIST2}" 2>/dev/null)"
h2_status=0; h2_detail=''
if (( $(line_count "${HIST2}") != 1 )); then h2_status=1; h2_detail="the file has $(line_count "${HIST2}") physical lines, expected 1"
elif [[ "${L2}" != *'"step":"say \"hi\" \\ back\ttab"'* ]]; then h2_status=1; h2_detail="the step is not escaped as written: ${L2[1,200]}"
elif ! gate_line_ok "${L2}"; then h2_status=1; h2_detail="the line does not match the v1 shape: ${L2[1,200]}"
fi
check "H2 one physical line, step escaped (quote, backslash, tab)" "${h2_detail}" ${h2_status}

# ---------------------------------------------------------------------------------------------------- H3
test_start "H3 an unwritable history path: each note returns 0, one warning for two notes, the caller's status unchanged"
HIST3="${SCRATCH}/h3-is-a-directory.jsonl"
mkdir -p -- "${HIST3}"
lib_script "${HIST3}" 'vde_gate_history_note full a 1.0 pass; r1=$?; vde_gate_history_note full b 2.0 pass; r2=$?; print -r -- "r1=$r1 r2=$r2"; exit 3'
h3_status=0; h3_detail=''
if ! note_rc_ok "${OUT}"; then h3_status=1; h3_detail="the notes did not both return 0: [${OUT[1,200]}]"
elif (( RC != 3 )); then h3_status=1; h3_detail="the caller's exit status changed: ${RC}, expected 3 (${ERR[1,200]})"
elif (( $(nonempty_lines "${ERR}") != 1 )); then h3_status=1; h3_detail="stderr has $(nonempty_lines "${ERR}") lines, expected exactly one warning: ${ERR[1,200]}"
fi
check "H3 both notes return 0, one warning, caller exit 3 kept" "${h3_detail}" ${h3_status}

# ---------------------------------------------------------------------------------------------------- H4
test_start "H4 VDE_GATE_HISTORY_FILE=off writes nothing and returns 0"
lib_script "off" 'vde_gate_history_note full a 1.0 pass; print -r -- "r=$? f=[${GATE_HISTORY_FILE}] literal=$([[ -e off ]] && print yes || print no)"; rm -f -- off'
h4_status=0; h4_detail=''
if [[ "${OUT}" != *'r=0'* ]]; then h4_status=1; h4_detail="the note did not return 0: [${OUT[1,200]}] (${ERR[1,200]})"
elif [[ "${OUT}" != *'f=[]'* ]]; then h4_status=1; h4_detail="off left a history file set: [${OUT[1,200]}]"
elif [[ "${OUT}" == *'literal=yes'* ]]; then h4_status=1; h4_detail="off was taken as a file name and a file called off was written"
elif [[ -e "${REPO}/.git/vde-gate-history.jsonl" ]]; then h4_status=1; h4_detail="a history file was written under off"
elif (( $(nonempty_lines "${ERR}") != 0 )); then h4_status=1; h4_detail="off printed on stderr: ${ERR[1,200]}"
fi
check "H4 off: nothing written, return 0, silent" "${h4_detail}" ${h4_status}

# ---------------------------------------------------------------------------------------------------- H5
test_start "H5 the seconds field is a dot decimal under a comma-decimal locale"
if locale -a 2>/dev/null | grep -qi '^de_DE\.utf-\{0,1\}8$'; then
    HIST5="${SCRATCH}/h5.jsonl"
    rm -f -- "${HIST5}"
    LIB_ENV=( LC_ALL=de_DE.UTF-8 LC_NUMERIC=de_DE.UTF-8 )
    lib_script "${HIST5}" 'vde_gate_history_note full "Gospel Audit" 1.5 pass'
    LIB_ENV=()
    L5="$(<"${HIST5}" 2>/dev/null)"
    h5_status=0; h5_detail=''
    if (( RC != 0 )); then h5_status=1; h5_detail="the note exited ${RC} (${ERR[1,200]})"
    elif [[ "${L5}" != *'"seconds":1.5,'* ]]; then h5_status=1; h5_detail="the seconds field is not a dot decimal: ${L5[1,200]}"
    elif ! gate_line_ok "${L5}"; then h5_status=1; h5_detail="the line does not match the v1 shape: ${L5[1,200]}"
    fi
    check "H5 dot decimal under de_DE.UTF-8" "${h5_detail}" ${h5_status}
else
    test_skip "H5 comma-decimal locale" "UNVERIFIED on this machine: no comma-decimal locale installed (de_DE.UTF-8 is not in locale -a)"
fi

# ---------------------------------------------------------------------------------------------------- H5b
test_start "H5b an invalid seconds value (1,5 / abc / empty / -1) is never written, warns once, returns 0; a valid one after it is written"
HIST5B="${SCRATCH}/h5b.jsonl"
rm -f -- "${HIST5B}"
lib_script "${HIST5B}" 'vde_gate_history_note full "Comma Step" "1,5" pass; r1=$?; vde_gate_history_note full "Text Step" "abc" pass; r2=$?; vde_gate_history_note full "Empty Step" "" pass; r3=$?; vde_gate_history_note full "Negative Step" "-1" pass; r4=$?; vde_gate_history_note full "Good Step" "1.5" pass; r5=$?; print -r -- "rc=$r1$r2$r3$r4$r5"'
L5B=""; [[ -f "${HIST5B}" ]] && L5B="$(<"${HIST5B}")"
h5b_status=0; h5b_detail=''
if [[ "${OUT}" != *'rc=00000'* ]]; then h5b_status=1; h5b_detail="a note did not return 0: [${OUT[1,120]}] (${ERR[1,200]})"
elif (( $(line_count "${HIST5B}") != 1 )); then h5b_status=1; h5b_detail="expected exactly ONE written line (the valid one), got $(line_count "${HIST5B}"): ${L5B[1,300]}"
elif [[ "${L5B}" != *'"step":"Good Step"'* || "${L5B}" != *'"seconds":1.5'* ]]; then h5b_status=1; h5b_detail="the one written line is not the valid step: ${L5B[1,200]}"
elif [[ "${L5B}" == *'Comma Step'* || "${L5B}" == *'Text Step'* || "${L5B}" == *'Empty Step'* || "${L5B}" == *'Negative Step'* ]]; then h5b_status=1; h5b_detail="an invalid-seconds step was written: ${L5B[1,200]}"
elif (( $(nonempty_lines "${ERR}") != 1 )) || [[ "${ERR}" != *'invalid seconds'* ]]; then h5b_status=1; h5b_detail="expected exactly one stderr warning naming invalid seconds, got: ${ERR[1,300]}"
fi
check "H5b invalid seconds never written, one warning, returns 0" "${h5b_detail}" ${h5b_status}

# ---------------------------------------------------------------------------------------------------- H6
# norm_times TEXT: REPLY is TEXT with only the seconds of each "finished in <n>.<d>s" line replaced by <t>.
norm_times() {
    local l
    local -a outl=()
    for l in "${(@f)1}"; do
        if [[ "${l}" =~ '^(.*finished in )[0-9.]+s(.*)$' ]]; then l="${match[1]}<t>s${match[2]}"; fi
        # The gate stamps its announcement lines with the wall-clock time of day ([HH:MM:SS]); two runs a second
        # apart (any slow run, e.g. under kcov) must still compare equal.
        while [[ "${l}" =~ '^(.*\[)[0-9]{2}:[0-9]{2}:[0-9]{2}(\].*)$' ]]; do l="${match[1]}<hh:mm:ss>${match[2]}"; done
        outl+=( "${l}" )
    done
    REPLY="${(F)outl}"
}
# Control (kcov flake, reproduced): two outputs that differ ONLY in the wall-clock stamp and the seconds compare equal
# after normalising; a different step name does not.
test_start "H10 C7 norm_times ignores the wall-clock stamp and the seconds but not a different line"
c7_a=$'[SENTINEL ACTIVE] [10:00:01] Running Sovereign Audit (Rule A)...\n[gate] Sovereign Audit finished in 7.5s'
c7_b=$'[SENTINEL ACTIVE] [10:00:02] Running Sovereign Audit (Rule A)...\n[gate] Sovereign Audit finished in 9.1s'
c7_c=$'[SENTINEL ACTIVE] [10:00:02] Running Gospel Audit (Phase 32)...\n[gate] Sovereign Audit finished in 9.1s'
norm_times "${c7_a}"; c7_na="${REPLY}"; norm_times "${c7_b}"; c7_nb="${REPLY}"; norm_times "${c7_c}"; c7_nc="${REPLY}"
if [[ "${c7_a}" == "${c7_b}" ]]; then test_fail "H10 C7" "the control texts are identical (vacuous control)"
elif [[ "${c7_na}" != "${c7_nb}" ]]; then test_fail "H10 C7" "outputs that differ only in the time of day and the seconds still differ after normalising: [${c7_na}] vs [${c7_nb}]"
elif [[ "${c7_nb}" == "${c7_nc}" ]]; then test_fail "H10 C7" "a different line is not told apart after normalising"
else test_pass "H10 C7 norm_times ignores the wall-clock stamp and the seconds but not a different line"; fi
# gate_lines TEXT: REPLY is the lines of TEXT that start with "[gate] ".
gate_lines() {
    local l
    local -a g=()
    for l in "${(@f)1}"; do [[ "${l}" == "[gate] "* ]] && g+=( "${l}" ); done
    REPLY="${(F)g}"
}

test_start "H6 the real gate writes one line per step; its exit status does not depend on the history path"
GFIX="${SCRATCH}/gate-fix"
mkdir -p "${GFIX}/githooks" "${GFIX}/lib" "${GFIX}/bin" "${GFIX}/tests/features/core-infrastructure" "${GFIX}/tests" "${GFIX}/stubs" "${GFIX}/callerhome" || exit 1
cp "${GATE}" "${GFIX}/githooks/" || exit 1
for f in vde-test-env vde-gate-commits vde-junit-timing vde-security-dir; do cp "${ROOT}/lib/${f}" "${GFIX}/lib/" || exit 1; done
h6_lib_status=0
if [[ -f "${LIB}" ]]; then cp "${LIB}" "${GFIX}/lib/" || exit 1; else h6_lib_status=1; fi
print -r -- 'feature stub' > "${GFIX}/tests/features/core-infrastructure/proof-of-life-the-contract.feature"
print -r -- '#!/usr/bin/env zsh
exit 0' > "${GFIX}/bin/vde-enforce-uap.zsh"
print -r -- '#!/usr/bin/env zsh
print -r -- "all suites passed"
exit 0' > "${GFIX}/tests/run-sovereign-tests.zsh"
# The behave stand-in writes a one-scenario JUnit report into the directory given after --junit-directory.
cat > "${GFIX}/stubs/python3" <<'STUB'
#!/usr/bin/env zsh
if [[ "$1" == -c ]]; then exit 0; fi
typeset d="" i
for (( i = 1; i <= $#; i++ )); do
    if [[ "${argv[i]}" == --junit-directory ]]; then d="${argv[i+1]}"; fi
done
if [[ -n "${d}" ]]; then
    print -r -- '<?xml version="1.0"?>' '<testsuite name="pol"><testcase classname="pol" name="Scenario one" status="passed" time="0.5"/></testsuite>' > "${d}/behave.xml"
fi
exit 0
STUB
chmod +x "${GFIX}/stubs/python3" "${GFIX}/bin/vde-enforce-uap.zsh" "${GFIX}/tests/run-sovereign-tests.zsh" || exit 1
( cd -- "${GFIX}" && git init -q . && git -c user.name=fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m fixture ) || exit 1

# run_fixture_gate HIST: the full tier in the fixture with the stubs first on PATH. Sets OUT and RC.
run_fixture_gate() {
    OUT="$( cd -- "${GFIX}" && env -i HOME="${GFIX}/callerhome" PATH="${GFIX}/stubs:${PATH}" TMPDIR="${SCRATCH}" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null VDE_GATE_HISTORY_FILE="$1" \
        zsh githooks/gate-tree.zsh full < /dev/null 2>&1 )"
    RC=$?
}

HOK="${SCRATCH}/gate-ok.jsonl"
rm -f -- "${HOK}"
run_fixture_gate "${HOK}"
RC_OK=${RC}
OUT_OK="${OUT}"
HBAD="${SCRATCH}/gate-unwritable.jsonl"
mkdir -p -- "${HBAD}"
run_fixture_gate "${HBAD}"
RC_BAD=${RC}
OUT_BAD="${OUT}"

if (( h6_lib_status != 0 )); then
    test_fail "H6 the library is in the gate fixture" "lib/vde-gate-history does not exist yet (the gate cannot record steps)"
fi
for name in "Sovereign Audit" "Sovereign suite" "Proof of Life" "pol: Scenario one" "Gospel Audit"; do
    test_start "H6 one line for the step: ${name}"
    typeset -i cnt=0
    needle="\"step\":\"${name}\""
    for l in "${(@f)$(<"${HOK}" 2>/dev/null)}"; do [[ "${l}" == *"${needle}"* ]] && cnt+=1; done
    if (( cnt == 1 )); then test_pass "one line for '${name}'"; else test_fail "H6 step ${name}" "${cnt} lines in ${HOK} (the gate ended with ${RC_OK}; ${OUT_OK[1,200]})"; fi
done
test_start "H6 every line of the full tier says tier full"
typeset -i not_full=0
for l in "${(@f)$(<"${HOK}" 2>/dev/null)}"; do [[ -z "${l}" || "${l}" == *'"tier":"full"'* ]] || not_full+=1; done
check "H6 tier full on every line" "${not_full} line(s) without tier full" $(( not_full == 0 ? 0 : 1 ))
test_start "H6 the printed [gate] lines are identical with a writable and an unwritable history path (times normalised)"
norm_times "${OUT_OK}"; GN_OK="${REPLY}"
norm_times "${OUT_BAD}"; GN_BAD="${REPLY}"
gate_lines "${GN_OK}"; GL_OK="${REPLY}"
gate_lines "${GN_BAD}"; GL_BAD="${REPLY}"
h6_lines_status=0
if [[ -z "${GL_OK}" || "${GL_OK}" != "${GL_BAD}" ]]; then h6_lines_status=1; fi
check "H6 [gate] lines identical (writable vs unwritable)" "writable: ${GL_OK[1,200]} | unwritable: ${GL_BAD[1,200]}" ${h6_lines_status}
test_start "H6 the exit status is identical with a writable and an unwritable history path (certified: 0)"
check "H6 exit status identical and 0 (writable ${RC_OK}, unwritable ${RC_BAD})" "writable ${RC_OK}, unwritable ${RC_BAD}; the unwritable run: ${OUT[1,200]}" $(( RC_OK == RC_BAD && RC_BAD == 0 ? 0 : 1 ))

# ---------------------------------------------------------------------------------------------------- H12
test_start "H12 the gate with a failing behave stub: pol: Scenario bad is fail, pol: Scenario one is pass"
H12F="${SCRATCH}/gate-h12"
rm -rf -- "${H12F}" && cp -R -- "${GFIX}" "${H12F}" || exit 1
cat > "${H12F}/stubs/python3" <<'STUB'
#!/usr/bin/env zsh
if [[ "$1" == -c ]]; then exit 0; fi
typeset d="" i
for (( i = 1; i <= $#; i++ )); do
    if [[ "${argv[i]}" == --junit-directory ]]; then d="${argv[i+1]}"; fi
done
if [[ -n "${d}" ]]; then
    print -r -- '<?xml version="1.0"?>' '<testsuite name="pol">' '<testcase classname="pol" name="Scenario one" status="passed" time="0.5"/>' '<testcase classname="pol" name="Scenario bad" status="failed" time="0.7"><failure message="boom"/></testcase>' '</testsuite>' > "${d}/behave.xml"
fi
exit 1
STUB
chmod +x "${H12F}/stubs/python3" || exit 1
H12HIST="${SCRATCH}/gate-h12.jsonl"
rm -f -- "${H12HIST}"
( cd -- "${H12F}" && env -i HOME="${H12F}/callerhome" PATH="${H12F}/stubs:${PATH}" TMPDIR="${SCRATCH}" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null VDE_GATE_HISTORY_FILE="${H12HIST}" \
    zsh githooks/gate-tree.zsh full < /dev/null > "${SCRATCH}/h12.out" 2>&1 )
H12RC=$?
H12OUT="$(<"${SCRATCH}/h12.out")"
typeset -i bad_ok=0 one_ok=0 pol_step_fail=0 audit_step_pass=0
for l in "${(@f)$(<"${H12HIST}" 2>/dev/null)}"; do
    [[ "${l}" == *'"step":"pol: Scenario bad"'* && "${l}" == *'"result":"fail"'* ]] && bad_ok+=1
    [[ "${l}" == *'"step":"pol: Scenario one"'* && "${l}" == *'"result":"pass"'* ]] && one_ok+=1
    [[ "${l}" == *'"step":"Proof of Life"'* && "${l}" == *'"result":"fail"'* ]] && pol_step_fail+=1
    [[ "${l}" == *'"step":"Sovereign Audit"'* && "${l}" == *'"result":"pass"'* ]] && audit_step_pass+=1
done
h12_detail="failing scenario lines with fail: ${bad_ok}, passing scenario lines with pass: ${one_ok}, Proof of Life step lines with fail: ${pol_step_fail}, Sovereign Audit step lines with pass: ${audit_step_pass} (gate exit ${H12RC}: ${H12OUT[1,200]})"
h12_status=0
if (( bad_ok != 1 || one_ok != 1 || pol_step_fail != 1 || audit_step_pass != 1 )); then h12_status=1; fi
check "H12 pol: Scenario bad is fail, pol: Scenario one is pass, the failed Proof of Life step is fail and the Sovereign Audit step is pass" "${h12_detail}" ${h12_status}

# H14 (the Proof of Life cache reading): the gate records the size of Docker's build cache just before and just after the Proof of Life,
# so a slow Proof of Life can be told apart from a cold cache. The reading is the library's read-only vde_build_cache_size.
#   H14a  with the library and a docker that reports a size: one line "pol-cache before: <size>" and one "pol-cache after: <size>", both pass
#   H14b  a docker that cannot report: the lines say unknown, and the gate's status and printed [gate] lines do not change
#   H14c  without the library the gate records no cache line and runs as before
h14_run() {  # h14_run DIR HIST DOCKERBODY WITHLIB: runs the full tier in a copy of the fixture; sets H14RC
    typeset dir="$1" hist="$2" body="$3" withlib="$4" extra="${5:-VDE_FIXTURE_NONE=1}"
    rm -rf -- "${dir}" && cp -R -- "${GFIX}" "${dir}" || exit 1
    if [[ "${withlib}" == yes ]]; then cp -- "${ROOT}/lib/vde-build-cache" "${dir}/lib/" || exit 1; fi
    print -rl -- '#!/usr/bin/env zsh' "${body}" > "${dir}/stubs/docker"
    chmod +x "${dir}/stubs/docker" || exit 1
    rm -f -- "${hist}"
    ( cd -- "${dir}" && env -i HOME="${dir}/callerhome" PATH="${dir}/stubs:${PATH}" TMPDIR="${SCRATCH}" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null VDE_GATE_HISTORY_FILE="${hist}" "${extra}" \
        zsh githooks/gate-tree.zsh full < /dev/null > "${dir}.out" 2>&1 )
    H14RC=$?
}
h14_count() {  # h14_count HIST NEEDLE...: lines holding every needle
    typeset hist="$1" l n ok; typeset -i c=0
    shift
    for l in "${(@f)$(<"${hist}" 2>/dev/null)}"; do
        ok=1; for n in "$@"; do [[ "${l}" == *"${n}"* ]] || ok=0; done
        (( ok )) && c+=1
    done
    REPLY=${c}
}
test_start "H14a a docker that reports a build cache size: pol-cache before and after are recorded"
h14_run "${SCRATCH}/gate-h14a" "${SCRATCH}/gate-h14a.jsonl" 'typeset f="${0:A:h}/calls"; print -r -- x >> "${f}"; typeset -i n=$(wc -l < "${f}"); if (( n == 1 )); then print -r -- "Build Cache|4.855GB"; else print -r -- "Build Cache|5.100GB"; fi' yes
h14_count "${SCRATCH}/gate-h14a.jsonl" '"step":"pol-cache before: 4.855GB"' '"result":"pass"'; h14a_b=${REPLY}
h14_count "${SCRATCH}/gate-h14a.jsonl" '"step":"pol-cache after: 5.100GB"' '"result":"pass"'; h14a_a=${REPLY}
check "H14a one before line and one after line (rc ${H14RC}; before ${h14a_b}, after ${h14a_a})" "before ${h14a_b}, after ${h14a_a}, rc ${H14RC}; steps: ${(j: | :)${(@)${(@f)$(<"${SCRATCH}/gate-h14a.jsonl" 2>/dev/null)}##*\"step\":\"}}" $(( h14a_b == 1 && h14a_a == 1 && H14RC == 0 ? 0 : 1 ))
test_start "H14b a docker that cannot report: the lines say unknown and the gate still passes"
h14_run "${SCRATCH}/gate-h14b" "${SCRATCH}/gate-h14b.jsonl" 'exit 1' yes
h14_count "${SCRATCH}/gate-h14b.jsonl" '"step":"pol-cache before: unknown"'; h14b_b=${REPLY}
h14_count "${SCRATCH}/gate-h14b.jsonl" '"step":"pol-cache after: unknown"'; h14b_a=${REPLY}
check "H14b unknown before and after, gate status 0 (rc ${H14RC})" "before ${h14b_b}, after ${h14b_a}, rc ${H14RC}" $(( h14b_b == 1 && h14b_a == 1 && H14RC == 0 ? 0 : 1 ))
test_start "H14e a docker that stalls: the reading gives up at the deadline (unknown) and the gate does not wait for it"
typeset -F h14e_t0 h14e_t1
h14e_t0=${EPOCHREALTIME}
h14_run "${SCRATCH}/gate-h14e" "${SCRATCH}/gate-h14e.jsonl" 'zmodload zsh/zselect; zselect -t 900; print -r -- "Build Cache|4.855GB"' yes "VDE_GATE_CACHE_READ_SECONDS=1"
h14e_t1=${EPOCHREALTIME}
h14_count "${SCRATCH}/gate-h14e.jsonl" '"step":"pol-cache before: unknown"'; h14e_b=${REPLY}
h14_count "${SCRATCH}/gate-h14e.jsonl" '"step":"pol-cache after: unknown"'; h14e_a=${REPLY}
typeset -i h14e_stray=0
pgrep -f "${SCRATCH}/gate-h14e/stubs/docker" >/dev/null 2>&1 && h14e_stray=1
check "H14e unknown before and after, gate status 0, no stalled docker left behind (rc ${H14RC}, $(( h14e_t1 - h14e_t0 )) s)" "before ${h14e_b}, after ${h14e_a}, rc ${H14RC}, stray ${h14e_stray}" $(( h14e_b == 1 && h14e_a == 1 && H14RC == 0 && h14e_stray == 0 && (h14e_t1 - h14e_t0) < 60 ? 0 : 1 ))
test_start "H14c without the library the gate records no cache line"
h14_run "${SCRATCH}/gate-h14c" "${SCRATCH}/gate-h14c.jsonl" 'print -r -- "Build Cache|4.855GB"' no
h14_count "${SCRATCH}/gate-h14c.jsonl" 'pol-cache'; h14c_n=${REPLY}
check "H14c no pol-cache line, gate status 0 (rc ${H14RC})" "${h14c_n} pol-cache lines, rc ${H14RC}" $(( h14c_n == 0 && H14RC == 0 ? 0 : 1 ))
test_start "H14d the printed [gate] lines are the same with and without the reading"
gate_lines "$(<"${SCRATCH}/gate-h14a.out")"; h14_with="${REPLY}"
gate_lines "$(<"${SCRATCH}/gate-h14c.out")"; h14_without="${REPLY}"
norm_times "${h14_with}"; h14_with="${REPLY}"; norm_times "${h14_without}"; h14_without="${REPLY}"
typeset -i h14d_status=1
[[ -n "${h14_with}" && "${h14_with}" == "${h14_without}" ]] && h14d_status=0
check "H14d [gate] lines identical" "with: ${h14_with[1,160]} | without: ${h14_without[1,160]}" ${h14d_status}

# ---------------------------------------------------------------------------------------------------- H11
test_start "H11 the gate does not depend on the history library: without it the gate behaves the same"
# h11_fixture DIR WITH_LIB FAIL_SUITE: a copy of the H6 gate fixture in DIR; lib/vde-gate-history is removed unless WITH_LIB is 1;
# the Sovereign suite exits 3 when FAIL_SUITE is 1.
h11_fixture() {
    local dir="$1" with_lib="$2" fail_suite="$3"
    rm -rf -- "${dir}" && cp -R -- "${GFIX}" "${dir}" || return 1
    if (( with_lib == 0 )); then rm -f -- "${dir}/lib/vde-gate-history" || return 1; fi
    if (( fail_suite == 1 )); then
        print -r -- '#!/usr/bin/env zsh
exit 3' > "${dir}/tests/run-sovereign-tests.zsh" || return 1
        chmod +x "${dir}/tests/run-sovereign-tests.zsh" || return 1
    fi
    return 0
}
# h11_run DIR HIST OUT ERR: the full tier in DIR with the stubs first on PATH; sets H11_RC.
h11_run() {
    ( cd -- "$1" && env -i HOME="$1/callerhome" PATH="$1/stubs:${PATH}" TMPDIR="${SCRATCH}" \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null VDE_GATE_HISTORY_FILE="$2" \
        zsh githooks/gate-tree.zsh full < /dev/null > "$3" 2> "$4" )
    H11_RC=$?
}
# h11_steps FILE: the [gate] step names of FILE (the timing after "finished in" removed, so runs compare).
h11_steps() {
    local l
    for l in "${(@f)$(<"$1")}"; do
        [[ "${l}" == "[gate] "*" finished in "* ]] && print -r -- "${l%% finished in*}"
    done
    return 0
}
# h11_history_notices FILE: the number of lines of FILE that mention the history (case-insensitive).
h11_history_notices() {
    local l
    typeset -i n=0
    for l in "${(@f)$(<"$1")}"; do [[ "${(L)l}" == *history* ]] && n+=1; done
    print -r -- "${n}"
}

H11_PRESENT_OK="${SCRATCH}/h11-present-ok" ; H11_ABSENT_OK="${SCRATCH}/h11-absent-ok"
H11_PRESENT_FAIL="${SCRATCH}/h11-present-fail" ; H11_ABSENT_FAIL="${SCRATCH}/h11-absent-fail"
H11_HIST_P="${SCRATCH}/h11-present.jsonl" ; H11_HIST_A="${SCRATCH}/h11-absent.jsonl"
H11_HIST_PF="${SCRATCH}/h11-present-fail.jsonl" ; H11_HIST_AF="${SCRATCH}/h11-absent-fail.jsonl"
h11_fixture "${H11_PRESENT_OK}" 1 0 || exit 1
h11_fixture "${H11_ABSENT_OK}" 0 0 || exit 1
h11_fixture "${H11_PRESENT_FAIL}" 1 1 || exit 1
h11_fixture "${H11_ABSENT_FAIL}" 0 1 || exit 1
rm -f -- "${H11_HIST_P}" "${H11_HIST_A}" "${H11_HIST_PF}" "${H11_HIST_AF}"

h11_run "${H11_PRESENT_OK}" "${H11_HIST_P}" "${SCRATCH}/h11-p-ok.out" "${SCRATCH}/h11-p-ok.err"; RC_P_OK=${H11_RC}
h11_run "${H11_ABSENT_OK}" "${H11_HIST_A}" "${SCRATCH}/h11-a-ok.out" "${SCRATCH}/h11-a-ok.err"; RC_A_OK=${H11_RC}
h11_run "${H11_PRESENT_FAIL}" "${H11_HIST_PF}" "${SCRATCH}/h11-p-fail.out" "${SCRATCH}/h11-p-fail.err"; RC_P_FAIL=${H11_RC}
h11_run "${H11_ABSENT_FAIL}" "${H11_HIST_AF}" "${SCRATCH}/h11-a-fail.out" "${SCRATCH}/h11-a-fail.err"; RC_A_FAIL=${H11_RC}

# Passing gate: the same exit status and the same [gate] step lines with or without the library.
h11_pass_detail="present exit ${RC_P_OK}, absent exit ${RC_A_OK}; present steps: $(h11_steps "${SCRATCH}/h11-p-ok.out" | tr '\n' ' ')"
h11_pass_status=0
if (( RC_P_OK != 0 || RC_A_OK != RC_P_OK )); then h11_pass_status=1; fi
if [[ "$(h11_steps "${SCRATCH}/h11-p-ok.out")" != "$(h11_steps "${SCRATCH}/h11-a-ok.out")" ]] || [[ -z "$(h11_steps "${SCRATCH}/h11-p-ok.out")" ]]; then h11_pass_status=1; h11_pass_detail="${h11_pass_detail}; [gate] step lines differ or are empty"; fi
if [[ -e "${H11_HIST_A}" ]]; then h11_pass_status=1; h11_pass_detail="${h11_pass_detail}; a history file was written without the library"; fi
norm_times "$(<"${SCRATCH}/h11-p-ok.out")"; H11_NP="${REPLY}"
norm_times "$(<"${SCRATCH}/h11-a-ok.out")"; H11_NA="${REPLY}"
if [[ "${H11_NP}" != "${H11_NA}" ]]; then h11_pass_status=1; h11_pass_detail="${h11_pass_detail}; the full stdout differs with and without the library (times normalised)"; fi
check "H11 passing gate: same exit status, same [gate] steps, same stdout, no history without the library" "${h11_pass_detail}" ${h11_pass_status}

test_start "H11 failing gate: the failing step's exit code is unchanged without the library"
h11_fail_detail="present exit ${RC_P_FAIL}, absent exit ${RC_A_FAIL}"
h11_fail_status=0
if (( RC_P_FAIL == 0 || RC_A_FAIL != RC_P_FAIL )); then h11_fail_status=1; fi
if [[ "$(h11_steps "${SCRATCH}/h11-p-fail.out")" != "$(h11_steps "${SCRATCH}/h11-a-fail.out")" ]]; then h11_fail_status=1; h11_fail_detail="${h11_fail_detail}; [gate] step lines differ"; fi
if [[ -e "${H11_HIST_AF}" ]]; then h11_fail_status=1; h11_fail_detail="${h11_fail_detail}; a history file was written without the library"; fi
norm_times "$(<"${SCRATCH}/h11-p-fail.out")"; H11_FP="${REPLY}"
norm_times "$(<"${SCRATCH}/h11-a-fail.out")"; H11_FA="${REPLY}"
if [[ "${H11_FP}" != "${H11_FA}" ]]; then h11_fail_status=1; h11_fail_detail="${h11_fail_detail}; the full stdout differs with and without the library (times normalised)"; fi
check "H11 failing gate: exit code unchanged (present ${RC_P_FAIL}, absent ${RC_A_FAIL}), same stdout, no history without the library" "${h11_fail_detail}" ${h11_fail_status}

# h11_gate_prefixed FILE: the number of lines of FILE that mention the history and start with "[gate]" (a step-line look-alike).
h11_gate_prefixed() {
    local l
    typeset -i n=0
    for l in "${(@f)$(<"$1")}"; do [[ "${(L)l}" == *history* && "${l}" == "[gate]"* ]] && n+=1; done
    print -r -- "${n}"
}

test_start "H11 stderr: exactly one notice mentioning the history without the library, not a [gate] line; none with it; stdout silent about it"
H11_N_A="$(h11_history_notices "${SCRATCH}/h11-a-ok.err")"
H11_N_AF="$(h11_history_notices "${SCRATCH}/h11-a-fail.err")"
H11_N_P="$(h11_history_notices "${SCRATCH}/h11-p-ok.err")"
H11_N_PF="$(h11_history_notices "${SCRATCH}/h11-p-fail.err")"
H11_G_A="$(h11_gate_prefixed "${SCRATCH}/h11-a-ok.err")"
H11_G_AF="$(h11_gate_prefixed "${SCRATCH}/h11-a-fail.err")"
H11_O_A="$(h11_history_notices "${SCRATCH}/h11-a-ok.out")"
H11_O_AF="$(h11_history_notices "${SCRATCH}/h11-a-fail.out")"
h11_note_status=0
if (( H11_N_A != 1 || H11_N_AF != 1 )); then h11_note_status=1; fi
if (( H11_G_A != 0 || H11_G_AF != 0 )); then h11_note_status=1; fi
if (( H11_N_P != 0 || H11_N_PF != 0 || H11_O_A != 0 || H11_O_AF != 0 )); then h11_note_status=1; fi
check "H11 history notice: absent ${H11_N_A}/${H11_N_AF} (exactly 1), [gate]-prefixed ${H11_G_A}/${H11_G_AF} (0), present ${H11_N_P}/${H11_N_PF} (0), stdout ${H11_O_A}/${H11_O_AF} (0)" "absent-library ok run: ${H11_N_A}, absent-library fail run: ${H11_N_AF}, [gate]-prefixed: ${H11_G_A}/${H11_G_AF}, present: ${H11_N_P}/${H11_N_PF}, stdout: ${H11_O_A}/${H11_O_AF}" ${h11_note_status}

# ---------------------------------------------------------------------------------------------------- H7
test_start "H7 vde_junit_timing_rows prints seconds TAB pass|fail TAB name per testcase (dot decimal, name last, newline-safe)"
JD="${SCRATCH}/junit"
mkdir -p "${JD}" || exit 1
cat > "${JD}/behave.xml" <<'XML'
<?xml version="1.0"?>
<testsuite name="pol" tests="6">
  <testcase classname="pol" name="Scenario A" status="passed" time="0.5"/>
  <testcase classname="pol" name="Scenario B" status="passed" time="1.25"/>
  <testcase classname="pol" name="Scenario C" time="2.5"><failure message="boom"/></testcase>
  <testcase classname="pol" name="Scenario D" time="3.75"><skipped/></testcase>
  <testcase classname="pol" name="Scenario E
two" time="0.25"/>
  <testcase classname="pol" name="Scenario F" status="passed" time="4.0"/>
</testsuite>
XML
OUT7="$( ( source "${ROOT}/lib/vde-junit-timing" && vde_junit_timing_rows "${JD}" ) 2>&1 )"
RC7=$?
WANT7=$'0.5\tpass\tScenario A\n1.25\tpass\tScenario B\n2.5\tfail\tScenario C\n3.75\tpass\tScenario D\n0.25\tpass\tScenario E two\n4\tpass\tScenario F'
h7_status=0; h7_detail=''
if (( RC7 != 0 )); then h7_status=1; h7_detail="exit ${RC7}: ${OUT7[1,200]}"
elif [[ "${OUT7}" != "${WANT7}" ]]; then h7_status=1; h7_detail="the rows are not as expected (a failing child = fail, a skipped child = pass, a newline in a name = one row): ${OUT7[1,300]}"
fi
check "H7 six rows: seconds TAB pass|fail TAB name, failing child = fail, skipped = pass, newline = one row" "${h7_detail}" ${h7_status}

# ---------------------------------------------------------------------------------------------------- report fixtures
typeset M5='(5) GATE STEPS'
mkrun() {  # mkrun N: sets RID and RTS, a run id and a ts N seconds after 2026-12-03T00:00:00Z (N in 1..86399)
    local -i n="$1"
    printf -v RID '20261203T%02d%02d%02dZ-%d-%05d' $(( n / 3600 )) $(( n % 3600 / 60 )) $(( n % 60 )) $(( 4000 + n )) 1
    printf -v RTS '2026-12-03T%02d:%02d:%02dZ' $(( n / 3600 )) $(( n % 3600 / 60 )) $(( n % 60 ))
}
sline() {  # sline RUN TS SUITE SECONDS RESULT: one v1 suite-history line (tree 40 zeros, containers n/a, flaky false)
    print -r -- "{\"v\":1,\"run\":\"$1\",\"ts\":\"$2\",\"tree\":\"${ZTREE}\",\"dirty\":false,\"suite\":\"$3\",\"seconds\":$4,\"containers\":\"n/a\",\"result\":\"$5\",\"flaky\":false}"
}
gline() {  # gline RUN TS STEP SECONDS RESULT: one v1 gate-history line (tier full, tree 40 zeros)
    print -r -- "{\"v\":1,\"run\":\"$1\",\"ts\":\"$2\",\"tree\":\"${ZTREE}\",\"dirty\":false,\"tier\":\"full\",\"step\":\"$3\",\"seconds\":$4,\"result\":\"$5\"}"
}
# The suite history: three runs of two suites (the same for every case).
SH="${SCRATCH}/suite-history.jsonl"
{
    mkrun 1; sline "${RID}" "${RTS}" alpha.test.zsh 10.0 pass; sline "${RID}" "${RTS}" beta.test.zsh 5.0 pass
    mkrun 2; sline "${RID}" "${RTS}" alpha.test.zsh 20.0 pass; sline "${RID}" "${RTS}" beta.test.zsh 6.0 pass
    mkrun 3; sline "${RID}" "${RTS}" alpha.test.zsh 30.0 pass; sline "${RID}" "${RTS}" beta.test.zsh 7.0 fail
} > "${SH}"
# The gate history for H8: Proof of Life 10.0 20.0 30.0 (mean 20.0, longest 30.0, 3 runs); Gospel Audit 1.0 3.0 (mean 2.0, longest 3.0, 2 runs).
GH8="${SCRATCH}/gate-h8.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Proof of Life" 10.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 1.0 pass
    mkrun 2; gline "${RID}" "${RTS}" "Proof of Life" 20.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 3.0 pass
    mkrun 3; gline "${RID}" "${RTS}" "Proof of Life" 30.0 pass
} > "${GH8}"
# The gate history for H9: large values that must not reach sections 1-4.
GH9="${SCRATCH}/gate-h9.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Proof of Life" 999.9 pass
    mkrun 2; gline "${RID}" "${RTS}" "Proof of Life" 888.8 pass
    mkrun 3; gline "${RID}" "${RTS}" "Proof of Life" 777.7 pass
} > "${GH9}"
ABSENT="${SCRATCH}/absent-gate.jsonl"
EMPTY="${SCRATCH}/empty-gate.jsonl"
: > "${EMPTY}"
# strip_trailing_newlines TEXT: sets REPLY to TEXT with every trailing newline removed (one at a time, no global options).
# Embedded blank lines are kept. Used wherever a golden text is compared, so the comparison does not depend on EXTENDED_GLOB.
strip_trailing_newlines() {
    local t="$1"
    while [[ "${t}" == *$'\n' ]]; do t="${t%$'\n'}"; done
    REPLY="${t}"
}

# The golden text for sections 1-4: the output of the report BEFORE the gate-steps section existed, run on the H8/H9 suite history
# (gate-h8.jsonl). It is embedded here, not read from git, so it does not change when the report changes (a HEAD baseline would
# be circular once the new report is committed). The only normalised text is the fixture path, shown as <FIXTURE> (see s14_ok).
read -r -d '' GOLDEN_S14 <<'GOLDEN_EOF' || true
VDE test run history
file: <FIXTURE>
runs in window: 3 of 3 recorded
window dates: 2026-12-03T00:00:01Z to 2026-12-03T00:00:03Z
window runs on a dirty tree: 0
lines skipped as unreadable: 0

(1) SLOWEST SUITES (top 10: mean seconds over the runs in which the suite appears)
    mean      max  runs  suite
    20.0     30.0     3  alpha.test.zsh
     6.0      7.0     3  beta.test.zsh

(2) FLAKIEST SUITES (top 10: runs in the window with a flaky or a failed result)
flaky  fail  runs  suite
    0     1     3  beta.test.zsh

(3) RUN TIME TREND (oldest first: the sum of the suite seconds of each run)
run                              seconds  flaky   fail
20261203T000001Z-4001-00001         15.0      0      0
20261203T000002Z-4002-00001         26.0      0      0
20261203T000003Z-4003-00001         37.0      0      1
trend: not enough runs (need 4)

(4) DELIVERY HEALTH (the DORA measures that test runs can show)
pipeline duration: mean 26.0 s, longest 37.0 s over 3 runs
change failure rate: 1 of 3 runs had a failed suite (33.3%)
recovery time: no recovery in the window
currently failing: yes (the newest run has a failed suite)
deployment frequency and lead time: not measured here (they need deployment data, not test runs)
GOLDEN_EOF
strip_trailing_newlines "${GOLDEN_S14}"
GOLDEN_S14="${REPLY}"

# rep_run GATE_FILE SCRIPT ARGS...: runs SCRIPT with a clean environment and VDE_GATE_HISTORY_FILE=GATE_FILE. Sets OUT, ERR, RC.
rep_run() {
    local gf="$1" script="$2"
    shift 2
    ( cd -- "${SCRATCH}" && env -i HOME="${SCRATCH}/home" PATH="${PATH}" LC_ALL=C VDE_GATE_HISTORY_FILE="${gf}" \
        zsh "${script}" "$@" ) > "${SCRATCH}/rep.out" 2> "${SCRATCH}/rep.err"
    RC=$?
    OUT="$(<"${SCRATCH}/rep.out")"
    ERR="$(<"${SCRATCH}/rep.err")"
}

# before_marker TEXT MARK: REPLY is the lines of TEXT before the first line holding MARK, trailing newlines removed; status 1 when MARK is absent.
before_marker() {
    local line
    local -a keep=()
    local found=0
    for line in "${(@f)1}"; do
        if [[ "${line}" == *"$2"* ]]; then found=1; break; fi
        keep+=( "${line}" )
    done
    REPLY="${(F)keep}"
    strip_trailing_newlines "${REPLY}"
    (( found ))
}
# after_marker TEXT MARK: REPLY is the lines of TEXT after the first line holding MARK.
after_marker() {
    local line
    local -a keep=()
    local on=0
    for line in "${(@f)1}"; do
        if (( on )); then keep+=( "${line}" ); continue; fi
        [[ "${line}" == *"$2"* ]] && on=1
    done
    REPLY="${(F)keep}"
}

# s14_ok TEXT: passes when TEXT (the report's sections 1-4, trailing newlines removed) equals the golden text once the suite-history
# path is shown as <FIXTURE>. Used by the real cases and by the H10 control.
s14_ok() {
    local t="${1//${SH}/<FIXTURE>}"
    strip_trailing_newlines "${t}"
    [[ "${REPLY}" == "${GOLDEN_S14}" ]]
}

# ---------------------------------------------------------------------------------------------------- H8
test_start "H8 the report: section (5) with the right mean, longest and runs, and the json key"
rep_run "${GH8}" "${REPORT_NEW}" --file "${SH}"
RC8=${RC}
OUT8="${OUT}"
after_marker "${OUT8}" "${M5}"
SEC8="${REPLY}"
h8_status=0; h8_detail=''
if (( RC8 != 0 )); then h8_status=1; h8_detail="the report exited ${RC8} (${ERR[1,200]})"
elif ! before_marker "${OUT8}" "${M5}"; then h8_status=1; h8_detail="section ${M5} is missing"
elif ! s14_ok "${REPLY}"; then h8_status=1; h8_detail="sections 1-4 differ from the golden text"
elif ! row_ok "${SEC8}" "Proof of Life" "20.0" "30.0" "3"; then h8_status=1; h8_detail="no Proof of Life row with mean 20.0, longest 30.0, runs 3: ${SEC8[1,200]}"
elif ! row_ok "${SEC8}" "Gospel Audit" "2.0" "3.0" "2"; then h8_status=1; h8_detail="no Gospel Audit row with mean 2.0, longest 3.0, runs 2: ${SEC8[1,200]}"
elif [[ "${SEC8}" != *"Proof of Life"*"Gospel Audit"* ]]; then h8_status=1; h8_detail="the slowest step is not first: ${SEC8[1,200]}"
fi
check "H8 section (5) values, and sections 1-4 equal the golden text" "${h8_detail}" ${h8_status}
test_start "H8 the json report has the gate_steps key with the same numbers, on one line"
rep_run "${GH8}" "${REPORT_NEW}" --file "${SH}" --format json
RCJ=${RC}
OUTJ="${OUT}"
want_json='{"gate_steps":[{"step":"Proof of Life","mean":20.0,"max":30.0,"runs":3,"trend":{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"}},{"step":"Gospel Audit","mean":2.0,"max":3.0,"runs":2,"trend":{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"}}]}'
jh_status=0; jh_detail=''
if (( RCJ != 0 )); then jh_status=1; jh_detail="the json report exited ${RCJ} (${ERR[1,200]})"
elif (( $(nonempty_lines "${OUTJ}") != 1 )); then jh_status=1; jh_detail="the json report is not one line"
elif ! json_gate_ok "${OUTJ}" "${want_json}"; then jh_status=1; jh_detail="gate_steps is not as expected: ${OUTJ[1,200]}"
fi
check "H8 json gate_steps key" "${jh_detail}" ${jh_status}
test_start "H8 with no gate history section (5) says (none recorded), and sections 1-4 equal the golden text"
rep_run "${ABSENT}" "${REPORT_NEW}" --file "${SH}"
RCA=${RC}; OUTA="${OUT}"
rep_run "${EMPTY}" "${REPORT_NEW}" --file "${SH}"
RCE=${RC}; OUTE="${OUT}"
after_marker "${OUTA}" "${M5}"; SECA="${REPLY}"
after_marker "${OUTE}" "${M5}"; SECE="${REPLY}"
hn_status=0; hn_detail=''
if (( RCA != 0 || RCE != 0 )); then hn_status=1; hn_detail="the report exited ${RCA}/${RCE} without a gate history"
elif [[ "${SECA}" != *'(none recorded)'* ]]; then hn_status=1; hn_detail="an absent gate history does not say (none recorded): ${SECA[1,200]}"
elif [[ "${SECE}" != *'(none recorded)'* ]]; then hn_status=1; hn_detail="an empty gate history does not say (none recorded): ${SECE[1,200]}"
elif ! before_marker "${OUTA}" "${M5}"; then hn_status=1; hn_detail="section ${M5} is missing"
elif ! s14_ok "${REPLY}"; then hn_status=1; hn_detail="sections 1-4 differ from the golden text"
fi
check "H8 (none recorded) for absent and empty history; sections 1-4 equal the golden text" "${hn_detail}" ${hn_status}

# ---------------------------------------------------------------------------------------------------- H9
test_start "H9 the suite history numbers do not change when a gate history is present"
rep_run "${GH9}" "${REPORT_NEW}" --file "${SH}"
OUT9="${OUT}"
h9_status=0; h9_detail=''
if (( RC != 0 )); then h9_status=1; h9_detail="the report exited ${RC} (${ERR[1,200]})"
elif ! before_marker "${OUT9}" "${M5}"; then h9_status=1; h9_detail="section ${M5} is missing"
elif ! s14_ok "${REPLY}"; then h9_status=1; h9_detail="sections 1-4 changed when the gate history was present"
else
    after_marker "${OUT9}" "${M5}"
    if [[ "${REPLY}" != *"999.9"* ]]; then h9_status=1; h9_detail="section (5) does not show the gate values: ${REPLY[1,200]}"; fi
fi
check "H9 sections 1-4 unchanged with large gate values; section (5) shows them" "${h9_detail}" ${h9_status}

# ---------------------------------------------------------------------------------------------------- H13
test_start "H13 a step with a DEL character is written escaped (no raw DEL) and section (5) reads it back"
HIST13="${SCRATCH}/h13.jsonl"
rm -f -- "${HIST13}"
DEL13=$'\x7f'
LIB_ENV=( "GT_STEP=dl${DEL13}x" )
lib_script "${HIST13}" 'vde_gate_history_note full "$GT_STEP" 1.0 pass'
LIB_ENV=()
L13="$(<"${HIST13}" 2>/dev/null)"
h13_status=0; h13_detail=''
if (( RC != 0 )); then h13_status=1; h13_detail="the note exited ${RC} (${ERR[1,200]})"
elif [[ "${L13}" == *"${DEL13}"* ]]; then h13_status=1; h13_detail="the line holds a raw DEL character: ${L13[1,200]}"
elif [[ "${L13}" != *'"step":"dl\u007fx"'* ]]; then h13_status=1; h13_detail="the DEL is not written as \\u007f: ${L13[1,200]}"
elif ! gate_line_ok "${L13}"; then h13_status=1; h13_detail="the line does not match the v1 shape: ${L13[1,200]}"
else
    # The report reads the same escaped step: a fixture gate history holding exactly that line shape (the suite history window).
    GH13="${SCRATCH}/gate-h13.jsonl"
    { mkrun 1; gline "${RID}" "${RTS}" 'dl\u007fx' 1.0 pass; } > "${GH13}"
    rep_run "${GH13}" "${REPORT_NEW}" --file "${SH}"
    RC13=${RC}
    after_marker "${OUT}" "${M5}"; SEC13="${REPLY}"
    if (( RC13 != 0 )); then h13_status=1; h13_detail="the report exited ${RC13} (${ERR[1,200]})"
    elif [[ "${SEC13}" != *'dl\u007fx'* ]]; then h13_status=1; h13_detail="section (5) does not show the step: ${SEC13[1,200]}"
    elif [[ "${SEC13}" != *'gate lines skipped as unreadable: 0'* ]]; then h13_status=1; h13_detail="section (5) does not report 0 unreadable gate lines: ${SEC13[1,200]}"
    fi
fi
check "H13 no raw DEL, escaped as \\u007f, section (5) shows the step and 0 unreadable lines" "${h13_detail}" ${h13_status}

# ---------------------------------------------------------------------------------------------------- H14
# The expected trend values are written by hand (not computed by the report). Six gate runs, oldest first:
#   Slow Step    10 12 14 20 22 24   first half 12.0 (3 runs), second half 22.0 (3 runs), change (22.0-12.0)*100/12.0 = 83.3 %
#                slower (over +5.0 %); mean 102/6 = 17.0, longest 24.0, runs 6
#   Steady Step  10 10 10 10 10 10   first half 10.0, second half 10.0, change 0.0 % steady; mean 10.0, longest 10.0, runs 6
#   Fast Step    24 22 20 14 12 10   first half 22.0, second half 12.0, change (12.0-22.0)*100/22.0 = -45.5 % faster (under -5.0 %);
#                mean 102/6 = 17.0, longest 24.0, runs 6
#   Edge Step    20 20 20 21 21 21   first half 20.0, second half 21.0, change +5.0 % steady (the band edge, not over it);
#                mean 123/6 = 20.5, longest 21.0, runs 6
#   Edge Down Step 20 20 20 19 19 19 first half 20.0, second half 19.0, change -5.0 % steady (the lower band edge);
#                mean 117/6 = 19.5, longest 20.0, runs 6
#   Rare Step    5 5 5 (runs 4-6)    3 runs: not enough runs (need 4); mean 5.0, longest 5.0, runs 3
# Section (5) lists the steps by mean, slowest first, ties by name: Edge Step, Edge Down Step, Fast Step, Slow Step,
# Steady Step, Rare Step.
T14_EDGE='trend Edge Step: first half mean 20.0 s over 3 runs, second half mean 21.0 s over 3 runs, change +5.0% steady'
T14_EDGE_DOWN='trend Edge Down Step: first half mean 20.0 s over 3 runs, second half mean 19.0 s over 3 runs, change -5.0% steady'
T14_FAST='trend Fast Step: first half mean 22.0 s over 3 runs, second half mean 12.0 s over 3 runs, change -45.5% faster'
T14_SLOW='trend Slow Step: first half mean 12.0 s over 3 runs, second half mean 22.0 s over 3 runs, change +83.3% slower'
T14_STEADY='trend Steady Step: first half mean 10.0 s over 3 runs, second half mean 10.0 s over 3 runs, change +0.0% steady'
T14_RARE='trend Rare Step: not enough runs (need 4)'
W14_JSON='{"gate_steps":[{"step":"Edge Step","mean":20.5,"max":21.0,"runs":6,"trend":{"first_half_mean":20.0,"second_half_mean":21.0,"change_percent":5.0,"verdict":"steady"}},{"step":"Edge Down Step","mean":19.5,"max":20.0,"runs":6,"trend":{"first_half_mean":20.0,"second_half_mean":19.0,"change_percent":-5.0,"verdict":"steady"}},{"step":"Fast Step","mean":17.0,"max":24.0,"runs":6,"trend":{"first_half_mean":22.0,"second_half_mean":12.0,"change_percent":-45.5,"verdict":"faster"}},{"step":"Slow Step","mean":17.0,"max":24.0,"runs":6,"trend":{"first_half_mean":12.0,"second_half_mean":22.0,"change_percent":83.3,"verdict":"slower"}},{"step":"Steady Step","mean":10.0,"max":10.0,"runs":6,"trend":{"first_half_mean":10.0,"second_half_mean":10.0,"change_percent":0.0,"verdict":"steady"}},{"step":"Rare Step","mean":5.0,"max":5.0,"runs":3,"trend":{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"}}]}'
# has_line TEXT LINE: passes when some whole line of TEXT equals LINE.
has_line() {
    local l
    for l in "${(@f)1}"; do [[ "${l}" == "$2" ]] && return 0; done
    return 1
}
# h14_text_ok TEXT: the three trend lines of section (5) are present as whole lines (used by H14 and the H10 controls).
h14_text_ok() {
    has_line "$1" "${T14_EDGE}" && has_line "$1" "${T14_EDGE_DOWN}" && has_line "$1" "${T14_FAST}" \
        && has_line "$1" "${T14_SLOW}" && has_line "$1" "${T14_STEADY}" && has_line "$1" "${T14_RARE}"
}
# h14_json_ok TEXT: the json gate_steps key with the trends, as written above.
h14_json_ok() { json_gate_ok "$1" "${W14_JSON}" }
T14_TEXT="${T14_EDGE}"$'\n'"${T14_EDGE_DOWN}"$'\n'"${T14_FAST}"$'\n'"${T14_SLOW}"$'\n'"${T14_STEADY}"$'\n'"${T14_RARE}"
test_start "H14 the report gives each gate step a trend: the section (3) rule over the gate-run window (text and json)"
GH14="${SCRATCH}/gate-h14.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Slow Step" 10.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Fast Step" 24.0 pass; gline "${RID}" "${RTS}" "Edge Step" 20.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 20.0 pass
    mkrun 2; gline "${RID}" "${RTS}" "Slow Step" 12.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Fast Step" 22.0 pass; gline "${RID}" "${RTS}" "Edge Step" 20.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 20.0 pass
    mkrun 3; gline "${RID}" "${RTS}" "Slow Step" 14.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Fast Step" 20.0 pass; gline "${RID}" "${RTS}" "Edge Step" 20.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 20.0 pass
    mkrun 4; gline "${RID}" "${RTS}" "Slow Step" 20.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Rare Step" 5.0 pass; gline "${RID}" "${RTS}" "Fast Step" 14.0 pass; gline "${RID}" "${RTS}" "Edge Step" 21.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 19.0 pass
    mkrun 5; gline "${RID}" "${RTS}" "Slow Step" 22.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Rare Step" 5.0 pass; gline "${RID}" "${RTS}" "Fast Step" 12.0 pass; gline "${RID}" "${RTS}" "Edge Step" 21.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 19.0 pass
    mkrun 6; gline "${RID}" "${RTS}" "Slow Step" 24.0 pass; gline "${RID}" "${RTS}" "Steady Step" 10.0 pass; gline "${RID}" "${RTS}" "Rare Step" 5.0 pass; gline "${RID}" "${RTS}" "Fast Step" 10.0 pass; gline "${RID}" "${RTS}" "Edge Step" 21.0 pass; gline "${RID}" "${RTS}" "Edge Down Step" 19.0 pass
} > "${GH14}"
rep_run "${GH14}" "${REPORT_NEW}" --file "${SH}"
RC14=${RC}
OUT14="${OUT}"
after_marker "${OUT14}" "${M5}"
SEC14="${REPLY}"
h14_status=0; h14_detail=''
if (( RC14 != 0 )); then h14_status=1; h14_detail="the report exited ${RC14} (${ERR[1,200]})"
elif ! h14_text_ok "${SEC14}"; then h14_status=1; h14_detail="section (5) lacks one of the six trend lines (Edge Step, Edge Down Step, Fast Step, Slow Step, Steady Step, Rare Step):${SEC14[1,300]}"
fi
check "H14 section (5) trend lines: slower, steady, not enough runs" "${h14_detail}" ${h14_status}
test_start "H14 the json gate_steps carries the same trends, on one line"
rep_run "${GH14}" "${REPORT_NEW}" --file "${SH}" --format json
RCJ14=${RC}
OUTJ14="${OUT}"
h14j_status=0; h14j_detail=''
if (( RCJ14 != 0 )); then h14j_status=1; h14j_detail="the json report exited ${RCJ14} (${ERR[1,200]})"
elif (( $(nonempty_lines "${OUTJ14}") != 1 )); then h14j_status=1; h14j_detail="the json report is not one line"
elif ! h14_json_ok "${OUTJ14}"; then h14j_status=1; h14j_detail="gate_steps trends are not as expected: ${OUTJ14[1,300]}"
fi
check "H14 json gate_steps trends (83.3 slower, 0.0 steady, null not-enough-runs)" "${h14j_detail}" ${h14j_status}

# gtree TREE RUN TS STEP SECONDS RESULT: one gate-history line with the given tree id (tier full).
gtree() {
    print -r -- "{\"v\":1,\"run\":\"$2\",\"ts\":\"$3\",\"tree\":\"$1\",\"dirty\":false,\"tier\":\"full\",\"step\":\"$4\",\"seconds\":$5,\"result\":\"$6\"}"
}
# gtier TIER RUN TS STEP SECONDS RESULT: one gate-history line with the given tier (tree 40 zeros).
gtier() {
    print -r -- "{\"v\":1,\"run\":\"$2\",\"ts\":\"$3\",\"tree\":\"${ZTREE}\",\"dirty\":false,\"tier\":\"$1\",\"step\":\"$4\",\"seconds\":$5,\"result\":\"$6\"}"
}

# ---------------------------------------------------------------------------------------------------- H15
test_start "H15 a relative VDE_GATE_HISTORY_FILE is made absolute at init; a note after a cd lands in the file under the original directory"
lib_script 'rel-h15.jsonl' 'mkdir -p -- sub15 && cd -- sub15 && vde_gate_history_note full "Rel Step" 1.0 pass; r=$?; cd -- ..; print -r -- "r=$r f=${GATE_HISTORY_FILE}"'
h15_status=0; h15_detail=''
if (( RC != 0 )); then h15_status=1; h15_detail="the snippet exited ${RC} (${ERR[1,200]})"
elif [[ "${OUT}" != *'r=0 '* ]]; then h15_status=1; h15_detail="the note did not return 0: [${OUT[1,200]}]"
elif [[ "${OUT}" != *'f=/'* ]]; then h15_status=1; h15_detail="GATE_HISTORY_FILE is not absolute: [${OUT[1,200]}]"
elif (( $(line_count "${REPO}/rel-h15.jsonl") != 1 )); then h15_status=1; h15_detail="the note did not land in the file under the original directory (lines there: $(line_count "${REPO}/rel-h15.jsonl"))"
elif [[ -e "${REPO}/sub15/rel-h15.jsonl" ]]; then h15_status=1; h15_detail="a history file was written under the directory the note ran in"
elif ! gate_line_ok "$(<"${REPO}/rel-h15.jsonl")"; then h15_status=1; h15_detail="the line does not match the v1 shape"
fi
check "H15 relative history path made absolute; note lands under the original directory" "${h15_detail}" ${h15_status}

# ---------------------------------------------------------------------------------------------------- H16
test_start "H16 gate-only history: section (5) prints the steps and trends with no suite history (empty or absent); json has gate_steps"
GH16="${SCRATCH}/gate-h16.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Proof of Life" 10.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 1.0 pass
    mkrun 2; gline "${RID}" "${RTS}" "Proof of Life" 20.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 2.0 pass
    mkrun 3; gline "${RID}" "${RTS}" "Proof of Life" 30.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 3.0 pass
    mkrun 4; gline "${RID}" "${RTS}" "Proof of Life" 40.0 pass; gline "${RID}" "${RTS}" "Gospel Audit" 4.0 pass
} > "${GH16}"
T16_POL='trend Proof of Life: first half mean 15.0 s over 2 runs, second half mean 35.0 s over 2 runs, change +133.3% slower'
T16_GOS='trend Gospel Audit: first half mean 1.5 s over 2 runs, second half mean 3.5 s over 2 runs, change +133.3% slower'
W16_DOC='{"gate_steps":[{"step":"Proof of Life","mean":25.0,"max":40.0,"runs":4,"trend":{"first_half_mean":15.0,"second_half_mean":35.0,"change_percent":133.3,"verdict":"slower"}},{"step":"Gospel Audit","mean":2.5,"max":4.0,"runs":4,"trend":{"first_half_mean":1.5,"second_half_mean":3.5,"change_percent":133.3,"verdict":"slower"}}]}'
H16_ABS="${SCRATCH}/absent-suite-h16.jsonl"
# gate_only_text_ok TEXT: the "No test history yet" line comes first, then section (5) with both rows and both trend lines.
gate_only_text_ok() {
    [[ "$1" == *'No test history yet'* ]] || return 1
    before_marker "$1" "${M5}" || return 1
    [[ "${REPLY}" == *'No test history yet'* ]] || return 1
    after_marker "$1" "${M5}"
    row_ok "${REPLY}" "Proof of Life" "25.0" "40.0" "4" || return 1
    row_ok "${REPLY}" "Gospel Audit" "2.5" "4.0" "4" || return 1
    has_line "${REPLY}" "${T16_POL}" && has_line "${REPLY}" "${T16_GOS}"
}
rep_run "${GH16}" "${REPORT_NEW}" --file "${EMPTY}"; RC16E=${RC}; OUT16E="${OUT}"
rep_run "${GH16}" "${REPORT_NEW}" --file "${EMPTY}" --format json; RC16EJ=${RC}; OUT16EJ="${OUT}"
( cd -- "${SCRATCH}" && env -i HOME="${SCRATCH}/home" PATH="${PATH}" LC_ALL=C VDE_GATE_HISTORY_FILE="${GH16}" VDE_TEST_HISTORY_FILE="${H16_ABS}" \
    zsh "${REPORT_NEW}" ) > "${SCRATCH}/h16a.out" 2> "${SCRATCH}/h16a.err"; RC16A=$?; OUT16A="$(<"${SCRATCH}/h16a.out")"
( cd -- "${SCRATCH}" && env -i HOME="${SCRATCH}/home" PATH="${PATH}" LC_ALL=C VDE_GATE_HISTORY_FILE="${GH16}" VDE_TEST_HISTORY_FILE="${H16_ABS}" \
    zsh "${REPORT_NEW}" --format json ) > "${SCRATCH}/h16aj.out" 2> "${SCRATCH}/h16aj.err"; RC16AJ=$?; OUT16AJ="$(<"${SCRATCH}/h16aj.out")"
h16_status=0; h16_detail=''
if (( RC16E != 0 || RC16A != 0 || RC16EJ != 0 || RC16AJ != 0 )); then h16_status=1; h16_detail="exit codes ${RC16E}/${RC16A}/${RC16EJ}/${RC16AJ}"
elif ! gate_only_text_ok "${OUT16E}"; then h16_status=1; h16_detail="empty suite history: section (5) with the steps and trends is missing: ${OUT16E[1,300]}"
elif ! gate_only_text_ok "${OUT16A}"; then h16_status=1; h16_detail="absent suite history: section (5) with the steps and trends is missing: ${OUT16A[1,300]}"
elif ! json_gate_ok "${OUT16EJ}" "${W16_DOC}"; then h16_status=1; h16_detail="empty suite history: json gate_steps is not as expected: ${OUT16EJ[1,300]}"
elif ! json_gate_ok "${OUT16AJ}" "${W16_DOC}"; then h16_status=1; h16_detail="absent suite history: json gate_steps is not as expected: ${OUT16AJ[1,300]}"
fi
check "H16 gate-only history: section (5) text and json gate_steps with no suite history" "${h16_detail}" ${h16_status}

# ---------------------------------------------------------------------------------------------------- H17
test_start "H17 SHA-256 tree ids: 64 lowercase hex is read; 40-hex is read; 41 and 63 hex are skipped as unreadable"
Z64="a$(printf '%063d' 0)"; Z41="$(printf '%041d' 0)"; Z63="$(printf '%063d' 0)"
GH17="${SCRATCH}/gate-h17.jsonl"
{
    mkrun 1; gtree "${Z64}" "${RID}" "${RTS}" "Sha Step" 1.0 pass
    mkrun 2; gtree "${Z64}" "${RID}" "${RTS}" "Sha Step" 3.0 pass
    mkrun 3; gline "${RID}" "${RTS}" "Sha40" 5.0 pass
    mkrun 4; gtree "${Z41}" "${RID}" "${RTS}" "Bad Tree 41" 2.0 pass
    mkrun 5; gtree "${Z63}" "${RID}" "${RTS}" "Bad Tree 63" 2.0 pass
} > "${GH17}"
rep_run "${GH17}" "${REPORT_NEW}" --file "${SH}"
RC17=${RC}
after_marker "${OUT}" "${M5}"; SEC17="${REPLY}"
h17_status=0; h17_detail=''
if (( RC17 != 0 )); then h17_status=1; h17_detail="the report exited ${RC17} (${ERR[1,200]})"
elif ! row_ok "${SEC17}" "Sha Step" "2.0" "3.0" "2"; then h17_status=1; h17_detail="no 64-hex Sha Step row with mean 2.0, longest 3.0, runs 2: ${SEC17[1,300]}"
elif ! row_ok "${SEC17}" "Sha40" "5.0" "5.0" "1"; then h17_status=1; h17_detail="no 40-hex Sha40 row: ${SEC17[1,300]}"
elif [[ "${SEC17}" == *"Bad Tree"* ]]; then h17_status=1; h17_detail="a 41 or 63 hex tree was read: ${SEC17[1,300]}"
elif [[ "${SEC17}" != *'gate lines skipped as unreadable: 2'* ]]; then h17_status=1; h17_detail="expected 2 unreadable lines: ${SEC17[1,300]}"
fi
check "H17 64-hex and 40-hex tree ids read; 41 and 63 hex skipped" "${h17_detail}" ${h17_status}

# ---------------------------------------------------------------------------------------------------- H18
test_start "H18 same-second runs (ids differ only in pid and nonce, pids out of order) are ordered by file order: the window and the trend"
TS18="2026-12-03T00:00:01Z"
GH18A="${SCRATCH}/gate-h18a.jsonl"
{
    gline "20261203T000001Z-7003-00001" "${TS18}" "Tie Step" 100.0 pass
    gline "20261203T000001Z-7002-00002" "${TS18}" "Tie Step" 200.0 pass
    gline "20261203T000001Z-7001-00003" "${TS18}" "Tie Step" 300.0 pass
} > "${GH18A}"
GH18B="${SCRATCH}/gate-h18b.jsonl"
{
    gline "20261203T000001Z-7004-00001" "${TS18}" "Tie Step" 10.0 pass
    gline "20261203T000001Z-7003-00002" "${TS18}" "Tie Step" 10.0 pass
    gline "20261203T000001Z-7002-00003" "${TS18}" "Tie Step" 30.0 pass
    gline "20261203T000001Z-7001-00004" "${TS18}" "Tie Step" 30.0 pass
} > "${GH18B}"
rep_run "${GH18A}" "${REPORT_NEW}" --file "${SH}" --runs 2
RC18A=${RC}; after_marker "${OUT}" "${M5}"; SEC18A="${REPLY}"
rep_run "${GH18B}" "${REPORT_NEW}" --file "${SH}" --runs 4
RC18B=${RC}; after_marker "${OUT}" "${M5}"; SEC18B="${REPLY}"
h18_status=0; h18_detail=''
if (( RC18A != 0 || RC18B != 0 )); then h18_status=1; h18_detail="the report exited ${RC18A}/${RC18B}"
elif ! row_ok "${SEC18A}" "Tie Step" "250.0" "300.0" "2"; then h18_status=1; h18_detail="--runs 2 did not pick the two most recent by file order (want mean 250.0, longest 300.0): ${SEC18A[1,300]}"
elif ! row_ok "${SEC18B}" "Tie Step" "20.0" "30.0" "4"; then h18_status=1; h18_detail="the four same-second runs do not give mean 20.0, longest 30.0: ${SEC18B[1,300]}"
elif ! has_line "${SEC18B}" 'trend Tie Step: first half mean 10.0 s over 2 runs, second half mean 30.0 s over 2 runs, change +200.0% slower'; then h18_status=1; h18_detail="the trend does not follow the file order: ${SEC18B[1,300]}"
fi
check "H18 same-second runs: window and trend follow file order" "${h18_detail}" ${h18_status}

# ---------------------------------------------------------------------------------------------------- H19
test_start "H22 the report does not list the cache readings as timed steps (and does not build a trend for them)"
GH22="${SCRATCH}/gate-h20.jsonl"
{
    mkrun 1; gtier full "${RID}" "${RTS}" "Proof of Life" 300.0 pass; gtier full "${RID}" "${RTS}" "pol-cache before: 1.5GB" 0.0 pass; gtier full "${RID}" "${RTS}" "pol-cache after: 1.9GB" 0.0 pass
    mkrun 2; gtier full "${RID}" "${RTS}" "Proof of Life" 310.0 pass; gtier full "${RID}" "${RTS}" "pol-cache before: 2.5GB" 0.0 pass; gtier full "${RID}" "${RTS}" "pol-cache after: 2.9GB" 0.0 pass
} > "${GH22}"
rep_run "${GH22}" "${REPORT_NEW}" --file "${SH}" --runs 8
RC22=${RC}; after_marker "${OUT}" "${M5}"; SEC22="${REPLY}"
h22_status=0; h22_detail=''
if (( RC22 != 0 )); then h22_status=1; h22_detail="the report exited ${RC22}"
elif ! row_ok "${SEC22}" "Proof of Life" "305.0" "310.0" "2"; then h22_status=1; h22_detail="the Proof of Life row is missing: ${SEC22[1,300]}"
elif [[ "${SEC22}" == *pol-cache* ]]; then h22_status=1; h22_detail="a cache reading is listed as a step: ${SEC22[1,300]}"
fi
check "H22 no pol-cache row, no pol-cache trend, the Proof of Life row intact" "${h22_detail}" ${h22_status}
test_start "H19 fast and full rows of one step are labelled (fast) and (full) when both tiers are in the window; unlabelled when one"
GH19A="${SCRATCH}/gate-h19a.jsonl"
{
    mkrun 1; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 2.0 pass
    mkrun 2; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 2.0 pass
    mkrun 3; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 4.0 pass
    mkrun 4; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 4.0 pass
    mkrun 5; gtier full "${RID}" "${RTS}" "Sovereign Audit" 20.0 pass
    mkrun 6; gtier full "${RID}" "${RTS}" "Sovereign Audit" 20.0 pass
    mkrun 7; gtier full "${RID}" "${RTS}" "Sovereign Audit" 40.0 pass
    mkrun 8; gtier full "${RID}" "${RTS}" "Sovereign Audit" 40.0 pass
} > "${GH19A}"
GH19B="${SCRATCH}/gate-h19b.jsonl"
{
    mkrun 1; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 2.0 pass
    mkrun 2; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 2.0 pass
    mkrun 3; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 4.0 pass
    mkrun 4; gtier fast "${RID}" "${RTS}" "Sovereign Audit" 4.0 pass
} > "${GH19B}"
W19_DOC='{"gate_steps":[{"step":"Sovereign Audit (full)","mean":30.0,"max":40.0,"runs":4,"trend":{"first_half_mean":20.0,"second_half_mean":40.0,"change_percent":100.0,"verdict":"slower"}},{"step":"Sovereign Audit (fast)","mean":3.0,"max":4.0,"runs":4,"trend":{"first_half_mean":2.0,"second_half_mean":4.0,"change_percent":100.0,"verdict":"slower"}}]}'
rep_run "${GH19A}" "${REPORT_NEW}" --file "${SH}" --runs 8
RC19=${RC}; after_marker "${OUT}" "${M5}"; SEC19="${REPLY}"
rep_run "${GH19A}" "${REPORT_NEW}" --file "${SH}" --runs 8 --format json
OUTJ19="${OUT}"
rep_run "${GH19B}" "${REPORT_NEW}" --file "${SH}" --runs 4
RC19B=${RC}; after_marker "${OUT}" "${M5}"; SEC19B="${REPLY}"
h19_status=0; h19_detail=''
if (( RC19 != 0 || RC19B != 0 )); then h19_status=1; h19_detail="the report exited ${RC19}/${RC19B}"
elif ! row_ok "${SEC19}" "Sovereign Audit (fast)" "3.0" "4.0" "4"; then h19_status=1; h19_detail="no labelled fast row (mean 3.0, longest 4.0, runs 4): ${SEC19[1,300]}"
elif ! row_ok "${SEC19}" "Sovereign Audit (full)" "30.0" "40.0" "4"; then h19_status=1; h19_detail="no labelled full row (mean 30.0, longest 40.0, runs 4): ${SEC19[1,300]}"
elif ! has_line "${SEC19}" 'trend Sovereign Audit (fast): first half mean 2.0 s over 2 runs, second half mean 4.0 s over 2 runs, change +100.0% slower'; then h19_status=1; h19_detail="the fast trend line is missing: ${SEC19[1,300]}"
elif ! has_line "${SEC19}" 'trend Sovereign Audit (full): first half mean 20.0 s over 2 runs, second half mean 40.0 s over 2 runs, change +100.0% slower'; then h19_status=1; h19_detail="the full trend line is missing: ${SEC19[1,300]}"
elif ! json_gate_ok "${OUTJ19}" "${W19_DOC}"; then h19_status=1; h19_detail="json step labels or values are not as expected: ${OUTJ19[1,300]}"
elif ! row_ok "${SEC19B}" "Sovereign Audit" "3.0" "4.0" "4"; then h19_status=1; h19_detail="a single tier is not unlabelled: ${SEC19B[1,300]}"
elif [[ "${SEC19B}" == *'(fast)'* ]]; then h19_status=1; h19_detail="a single tier got a tier label: ${SEC19B[1,300]}"
fi
check "H19 fast and full kept apart (labelled when both tiers appear, unlabelled when one)" "${h19_detail}" ${h19_status}

# ---------------------------------------------------------------------------------------------------- H20
test_start "H20 an empty step name: the note writes nothing and warns once; a history line with an empty step is skipped and counted"
HIST20="${SCRATCH}/h20.jsonl"
lib_script "${HIST20}" 'vde_gate_history_note full "" 1.0 pass; r1=$?; vde_gate_history_note full "" 2.0 pass; r2=$?; print -r -- "rc=$r1$r2"'
h22_status=0; h22_detail=''
if [[ "${OUT}" != *'rc=00'* ]]; then h22_status=1; h22_detail="a note did not return 0: [${OUT[1,120]}] (${ERR[1,200]})"
elif (( $(line_count "${HIST20}") != 0 )); then h22_status=1; h22_detail="an empty step was written: $(line_count "${HIST20}") line(s)"
elif (( $(nonempty_lines "${ERR}") != 1 )) || [[ "${ERR}" != *'empty step'* ]]; then h22_status=1; h22_detail="expected one warning naming the empty step, got: ${ERR[1,300]}"
fi
check "H20 empty step: nothing written, return 0, one warning naming it" "${h22_detail}" ${h22_status}
GH22="${SCRATCH}/gate-h20.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Good Step" 1.0 pass
    mkrun 2; gline "${RID}" "${RTS}" "" 9.0 pass
    mkrun 3; gline "${RID}" "${RTS}" "Good Step" 3.0 pass
} > "${GH22}"
rep_run "${GH22}" "${REPORT_NEW}" --file "${SH}"
RC22=${RC}; ERR20="${ERR}"; after_marker "${OUT}" "${M5}"; SEC22="${REPLY}"
h20b_status=0; h20b_detail=''
if (( RC22 != 0 )); then h20b_status=1; h20b_detail="the report exited ${RC22} (${ERR20[1,200]})"
elif (( $(nonempty_lines "${ERR20}") != 0 )); then h20b_status=1; h20b_detail="the report wrote to stderr: ${ERR20[1,200]}"
elif [[ "${SEC22}" != *'gate lines skipped as unreadable: 1'* ]]; then h20b_status=1; h20b_detail="the empty-step line is not counted as unreadable: ${SEC22[1,300]}"
elif ! row_ok "${SEC22}" "Good Step" "2.0" "3.0" "2"; then h20b_status=1; h20b_detail="the other steps are not shown: ${SEC22[1,300]}"
fi
check "H20 empty step line in history: skipped and counted, exit 0, no stderr" "${h20b_detail}" ${h20b_status}

# ---------------------------------------------------------------------------------------------------- H21
test_start "H21 an unreadable gate history is reported (text and json); json counts skipped lines only when there are some"
GU21="${SCRATCH}/gate-h21-is-a-directory.jsonl"
mkdir -p -- "${GU21}" || exit 1
rep_run "${GU21}" "${REPORT_NEW}" --file "${SH}"
RC21=${RC}; ERR21="${ERR}"; after_marker "${OUT}" "${M5}"; SEC21="${REPLY}"
rep_run "${GU21}" "${REPORT_NEW}" --file "${SH}" --format json; OUTJ21="${OUT}"
GS21="${SCRATCH}/gate-h21-skipped.jsonl"
{
    mkrun 1; gline "${RID}" "${RTS}" "Good Step" 1.0 pass
    mkrun 2; gtree "${Z41}" "${RID}" "${RTS}" "Bad Tree 41" 2.0 pass
} > "${GS21}"
rep_run "${GS21}" "${REPORT_NEW}" --file "${SH}" --format json; OUTJ21S="${OUT}"
rep_run "${GH8}" "${REPORT_NEW}" --file "${SH}" --format json; OUTJ21R="${OUT}"
h21_status=0; h21_detail=''
if (( RC21 != 0 )); then h21_status=1; h21_detail="the report exited ${RC21} on an unreadable gate history (${ERR21[1,200]})"
elif [[ "${SEC21}" != *"gate history unreadable: ${GU21}"* ]]; then h21_status=1; h21_detail="section (5) does not say gate history unreadable: ${SEC21[1,300]}"
elif [[ "${SEC21}" == *'(none recorded)'* ]]; then h21_status=1; h21_detail="section (5) says (none recorded) for an unreadable file"
elif ! json_is "${OUTJ21}" gate_history_unreadable true; then h21_status=1; h21_detail="json lacks gate_history_unreadable true: ${OUTJ21[1,300]}"
elif ! json_is "${OUTJ21}" gate_lines_skipped '<absent>'; then h21_status=1; h21_detail="json adds gate_lines_skipped with 0 skipped lines: ${OUTJ21[1,300]}"
elif ! json_is "${OUTJ21S}" gate_lines_skipped 1; then h21_status=1; h21_detail="json lacks gate_lines_skipped 1: ${OUTJ21S[1,300]}"
elif ! json_is "${OUTJ21S}" gate_history_unreadable '<absent>'; then h21_status=1; h21_detail="json adds gate_history_unreadable to a readable file: ${OUTJ21S[1,300]}"
elif ! json_is "${OUTJ21R}" gate_lines_skipped '<absent>' || ! json_is "${OUTJ21R}" gate_history_unreadable '<absent>'; then h21_status=1; h21_detail="a readable file with no skips adds keys: ${OUTJ21R[1,300]}"
fi
check "H21 unreadable gate history reported; json keys only when they hold" "${h21_detail}" ${h21_status}

# ---------------------------------------------------------------------------------------------------- H22
test_start "H22 finding 2 (declined by design): with --file elsewhere, the gate history is read from beside that file"
SUBD="${SCRATCH}/elsewhere"
mkdir -p -- "${SUBD}" || exit 1
cp -- "${SH}" "${SUBD}/suite.jsonl" || exit 1
{ mkrun 1; gline "${RID}" "${RTS}" "Beside Step" 4.0 pass; } > "${SUBD}/vde-gate-history.jsonl"
( cd -- "${SCRATCH}" && env -i HOME="${SCRATCH}/home" PATH="${PATH}" LC_ALL=C zsh "${REPORT_NEW}" --file "${SUBD}/suite.jsonl" ) > "${SCRATCH}/h22.out" 2> "${SCRATCH}/h22.err"
RC22=$?; OUT22="$(<"${SCRATCH}/h22.out")"; after_marker "${OUT22}" "${M5}"; SEC22="${REPLY}"
h22_status=0; h22_detail=''
if (( RC22 != 0 )); then h22_status=1; h22_detail="the report exited ${RC22}"
elif ! row_ok "${SEC22}" "Beside Step" "4.0" "4.0" "1"; then h22_status=1; h22_detail="the gate history beside the --file suite history was not read: ${SEC22[1,300]}"
fi
check "H22 default gate path beside a --file suite history is pinned (finding 2 declined)" "${h22_detail}" ${h22_status}

# ---------------------------------------------------------------------------------------------------- H10
test_start "H10 negative controls: each defect is flagged by its own checker (in-memory text)"
GOOD='{"v":1,"run":"20261203T000001Z-4001-00001","ts":"2026-12-03T00:00:01Z","tree":"0000000000000000000000000000000000000000","dirty":false,"tier":"full","step":"Sovereign Audit","seconds":1.5,"result":"pass"}'
NODIRTY='{"v":1,"run":"20261203T000001Z-4001-00001","ts":"2026-12-03T00:00:01Z","tree":"0000000000000000000000000000000000000000","tier":"full","step":"Sovereign Audit","seconds":1.5,"result":"pass"}'
ESC_OK='{"v":1,"run":"20261203T000001Z-4001-00001","ts":"2026-12-03T00:00:01Z","tree":"0000000000000000000000000000000000000000","dirty":false,"tier":"full","step":"say \"hi\"","seconds":1.5,"result":"pass"}'
ESC_BAD='{"v":1,"run":"20261203T000001Z-4001-00001","ts":"2026-12-03T00:00:01Z","tree":"0000000000000000000000000000000000000000","dirty":false,"tier":"full","step":"say "hi"","seconds":1.5,"result":"pass"}'
control "H10 C1 a missing field is flagged (the v1 shape)" "${GOOD}" "${NODIRTY}" gate_line_ok
control "H10 C2 an unescaped quote in the step is flagged" "${ESC_OK}" "${ESC_BAD}" step_escape_ok
control "H10 C3 a nonzero note status is flagged" "r1=0 r2=0" "r1=1 r2=0" note_rc_ok
ROWS_OK=$'    20.0     30.0     3  Proof of Life'
ROWS_BAD=$'    19.0     30.0     3  Proof of Life'
ROWS_120=$'   120.0     30.0     3  Proof of Life'
control "H10 C4 a wrong mean is flagged" "${ROWS_OK}" "${ROWS_BAD}" c4_row_ok
control "H22 C15 a printed mean of 120.0 does not satisfy an expected 20.0 (exact column compare)" "${ROWS_OK}" "${ROWS_120}" c4_row_ok
GOLDEN_MUT="${GOLDEN_S14/20.0     30.0     3  alpha/19.0     30.0     3  alpha}"
control "H10 C5 one changed number in the golden text is flagged (sections 1-4)" "${GOLDEN_S14}" "${GOLDEN_MUT}" s14_ok
# H10 C6: the trailing-newline helper. 0, 1 and 3 trailing newlines normalise to the same text; embedded blank lines are kept.
test_start "H10 C6 strip_trailing_newlines: 0, 1 and 3 trailing newlines normalise alike; embedded blank lines kept"
strip_trailing_newlines $'a\n\nb'; NL_EMB="${REPLY}"
strip_trailing_newlines $'a\n\nb'; NL_EMB0="${REPLY}"
strip_trailing_newlines $'a\n\nb\n'; NL_EMB1="${REPLY}"
strip_trailing_newlines $'a\n\nb\n\n\n'; NL_EMB3="${REPLY}"
nl_status=0; nl_detail=''
if [[ "${NL_EMB0}" != $'a\n\nb' ]]; then nl_status=1; nl_detail="0 trailing newlines changed the text"
elif [[ "${NL_EMB1}" != "${NL_EMB0}" ]]; then nl_status=1; nl_detail="1 trailing newline does not normalise to the same text"
elif [[ "${NL_EMB3}" != "${NL_EMB0}" ]]; then nl_status=1; nl_detail="3 trailing newlines do not normalise to the same text"
elif [[ "${NL_EMB}" != *$'\n\n'* ]]; then nl_status=1; nl_detail="an embedded blank line was removed"
fi
check "H10 C6 strip_trailing_newlines normalises trailing newlines only" "${nl_detail}" ${nl_status}
# H10 C8-C11: the H14 checkers flag one wrong verdict word, one wrong mean, one wrong change percent and a wrong convention
# for a step with too few runs. Each mutant is built from the good text by replacing one exact piece (a vacuous mutant fails).
control "H10 C8 a wrong verdict word in the text trend is flagged" "${T14_TEXT}" "${T14_TEXT/'change +83.3% slower'/'change +83.3% steady'}" h14_text_ok
control "H10 C9 a wrong second-half mean in the text trend is flagged" "${T14_TEXT}" "${T14_TEXT/'second half mean 22.0 s'/'second half mean 21.0 s'}" h14_text_ok
C10_PAT='"change_percent":83.3'
C10_REP='"change_percent":83.4'
control "H10 C10 a wrong change_percent in the json trend is flagged" "${W14_JSON}" "${W14_JSON/"${C10_PAT}"/"${C10_REP}"}" h14_json_ok
C11_PAT='"runs":3,"trend":{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"'
C11_REP='"runs":3,"trend":{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"steady"'
control "H10 C11 a step with 3 runs given a verdict instead of not-enough-runs is flagged in the json" "${W14_JSON}" "${W14_JSON/"${C11_PAT}"/"${C11_REP}"}" h14_json_ok
# H10 C12-C14: the new H14 steps. Edge Step (+5.0) given slower, Fast Step (-45.5) given steady, and Fast Step's json verdict steady.
control "H10 C12 the +5.0 percent band edge given slower is flagged in the text" "${T14_TEXT}" "${T14_TEXT/'change +5.0% steady'/'change +5.0% slower'}" h14_text_ok
control "H10 C13 a faster step (-45.5 percent) given steady is flagged in the text" "${T14_TEXT}" "${T14_TEXT/'change -45.5% faster'/'change -45.5% steady'}" h14_text_ok
C14_PAT='"change_percent":-45.5,"verdict":"faster"'
C14_REP='"change_percent":-45.5,"verdict":"steady"'
control "H10 C14 a faster step given steady in the json is flagged" "${W14_JSON}" "${W14_JSON/"${C14_PAT}"/"${C14_REP}"}" h14_json_ok
control "H22 C16 non-JSON text around the expected gate_steps on one line is flagged" "${W14_JSON}" "report: ${W14_JSON}" h14_json_ok

# ---------------------------------------------------------------------------------------------------- report
print -r -- ""
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
