#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
typeset _zsh_compliance_flag=${(z):-"zsh native parameter expansion"}

# Unit tests for the honesty of bin/coverage.zsh (Signet #725).
#
# bin/coverage.zsh derives its root from $0, so every case copies the REAL
# bin/coverage.zsh into a fixture tree <root>/bin/coverage.zsh, creates tiny
# fake *.test.zsh scripts under <root>/tests/{unit,integration}, and runs the
# script the way CI does: cd <root> && ./bin/coverage.zsh <mode>, with a scratch
# HOME and stdin from /dev/null.
#
# The REAL kcov runs (Signet #872; no stub). The kcov first on PATH is a pass-through wrapper: it logs every
# call to $KCOV_LOG and runs the real kcov ($KCOV_REAL) with the same arguments, so the script sees the real
# tool's behaviour. Only two failure paths cannot be made to happen on demand with the real kcov, so the
# wrapper has two fault switches and nothing else: KCOV_FAIL_MERGE=1 makes a --merge call exit 1 without
# running, and KCOV_DROP_INDEX=1 removes the index.html a --merge call wrote. Where kcov cannot start here
# (not installed, or this suite runs inside the coverage job's own kcov) the suite does not run and says so
# loudly (UNVERIFIED): see vde_test_kcov_usable in lib/vde-test-env.
#
# Cases 2-7 pin the behaviour the script must keep: a failing test fails the run,
# the exported root survives, the merge takes every directory, the exclusions
# file is validated. Each was shown failing against the pre-fix script (#725).

typeset REPO="${0:A:h:h:h}"
typeset REAL_COV="${REPO}/bin/coverage.zsh"
typeset REAL_EXCL="${REPO}/tests/ci-coverage-exclusions.txt"

typeset TESTS_PASSED=0
typeset TESTS_FAILED=0
typeset -i TEST_NO=0

if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi

test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }

# check <description> <condition> [detail]
# Numbers each check, evaluates the condition string, and reports PASS or FAIL.
check() {
    typeset desc="$1" cond="$2" detail="${3:-}"
    TEST_NO+=1
    test_start "${TEST_NO}: ${desc}"
    if eval "${cond}"; then
        test_pass "${desc}"
    else
        test_fail "${desc}" "${detail}"
    fi
}

if ! vde_test_kcov_usable; then
    print -r -- "[SKIP] UNVERIFIED: kcov cannot start here (not installed, or this suite runs inside kcov), so the coverage-honesty cases did NOT run (CI builds kcov in .github/scripts/ci-install-kcov.zsh; the Sovereign Tests job and the local gate run this suite)."
    print -r -- "Passed: 0  Failed: 0  Skipped: all (kcov unusable)"
    exit 0
fi

typeset SCRATCH
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/coverage-honesty.XXXXXX") || { echo "mktemp failed"; exit 1; }
SCRATCH="${SCRATCH:A}"
trap 'rm -rf -- "${SCRATCH}"' EXIT

export HOME="${SCRATCH}/home"
mkdir -p "${HOME}"

# The pass-through kcov wrapper: see the header comment for its contract.
typeset KCOV_REAL
KCOV_REAL="$(command -v kcov)"
typeset STUBS="${SCRATCH}/wrapper"
mkdir -p "${STUBS}"
cat > "${STUBS}/kcov" <<'EOF'
#!/usr/bin/env zsh
print -r -- "$*" >> "${KCOV_LOG}"
if [[ "${1}" == "--merge" && "${KCOV_FAIL_MERGE:-0}" == 1 ]]; then
    exit 1
fi
"${KCOV_REAL}" "$@"
typeset rc=$?
if [[ "${1}" == "--merge" && "${KCOV_DROP_INDEX:-0}" == 1 ]]; then
    rm -f -- "${2}/index.html"
fi
exit ${rc}
EOF
chmod +x "${STUBS}/kcov"

# new_root <name> -> prints the fixture root, with the real coverage script in bin/
new_root() {
    typeset root="${SCRATCH}/$1"
    mkdir -p "${root}/bin" "${root}/tests/unit" "${root}/tests/integration"
    cp "${REAL_COV}" "${root}/bin/coverage.zsh"
    chmod +x "${root}/bin/coverage.zsh"
    # The cap of VDE_TEST_JOBS is read from the real policy file (Signet #872)
    cp "${REPO}/tests/test-policy.conf" "${root}/tests/test-policy.conf"
    ln -sfn "${REPO}/lib" "${root}/lib"
    print -r -- "${root}"
}

# make_test <file> <exit-status> [extra body line]
# A fake test: records its own name to $MARK_FILE, runs the optional body line,
# then exits with the given status.
make_test() {
    typeset file="$1" rc="$2" body="${3:-}"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- 'print -r -- "${0:t}" >> "${MARK_FILE}"'
        if [[ -n "${body}" ]]; then
            print -r -- "${body}"
        fi
        print -r -- "exit ${rc}"
    } > "${file}"
}

# run_coverage <root> <mode> [VAR=value ...] -> sets COV_OUT and COV_RC
run_coverage() {
    typeset root="$1" mode="$2"
    shift 2
    COV_OUT=$(cd "${root}" && env -u VDE_ROOT_DIR MARK_FILE="${root}/markers" KCOV_LOG="${root}/kcov.log" KCOV_REAL="${KCOV_REAL}" PATH="${STUBS}:${PATH}" HOME="${HOME}" "$@" timeout 120 ./bin/coverage.zsh "${mode}" </dev/null 2>&1)
    COV_RC=$?
}

# marked <root> <test name>: that fake test ran
marked() { [[ -f "$1/markers" ]] && grep -qxF -- "$2" "$1/markers"; }

# ran_any <root>: at least one fake test ran
ran_any() { [[ -s "$1/markers" ]]; }

#-------------------------------------------------------------------------------
# Case 1: all tests pass
typeset R1
R1=$(new_root case1)
make_test "${R1}/tests/unit/a.test.zsh" 0
make_test "${R1}/tests/unit/c.test.zsh" 0
make_test "${R1}/tests/integration/i.test.zsh" 0
run_coverage "${R1}" all
check "all passing: exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "all passing: a, c and i all ran" "marked '${R1}' a.test.zsh && marked '${R1}' c.test.zsh && marked '${R1}' i.test.zsh" "markers=$(cat "${R1}/markers" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# Case 2: one failing test is reported honestly and every test still runs
typeset R2
R2=$(new_root case2)
make_test "${R2}/tests/unit/a.test.zsh" 0
make_test "${R2}/tests/unit/b.test.zsh" 1 'print -r -- BOOM-OUTPUT'
make_test "${R2}/tests/unit/c.test.zsh" 0
make_test "${R2}/tests/integration/i.test.zsh" 0
run_coverage "${R2}" all
check "one failing test: exit status is non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "one failing test: c and i still ran" "marked '${R2}' c.test.zsh && marked '${R2}' i.test.zsh" "markers=$(cat "${R2}/markers" 2>/dev/null | tr '\n' ' ')"
check "one failing test: the failing test's output is shown" "[[ \"\${COV_OUT}\" == *BOOM-OUTPUT* ]]" "out=${COV_OUT}"
check "one failing test: the run names b.test.zsh" "[[ \"\${COV_OUT}\" == *b.test.zsh* ]]" "out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 3: an exported, absolute VDE_ROOT_DIR is honoured even after cd /
typeset R3
R3=$(new_root case3)
typeset ROOT_BODY='cd / && print -r -- "ROOT=${VDE_ROOT_DIR}" >> "${MARK_FILE}" && [[ -f "${VDE_ROOT_DIR}/bin/coverage.zsh" ]] || exit 1'
make_test "${R3}/tests/unit/a.test.zsh" 0 "${ROOT_BODY}"
make_test "${R3}/tests/unit/c.test.zsh" 0 "${ROOT_BODY}"
make_test "${R3}/tests/integration/i.test.zsh" 0 "${ROOT_BODY}"
run_coverage "${R3}" all "VDE_ROOT_DIR=${R3}"
typeset ROOT_LINES BAD_ROOTS=""
ROOT_LINES=$(grep '^ROOT=' "${R3}/markers" 2>/dev/null)
if [[ -n "${ROOT_LINES}" ]]; then
    BAD_ROOTS=$(print -r -- "${ROOT_LINES}" | grep -v '^ROOT=/')
fi
check "exported VDE_ROOT_DIR: exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "exported VDE_ROOT_DIR: every test saw an absolute root" "[[ -n \"\${ROOT_LINES}\" && -z \"\${BAD_ROOTS}\" ]]" "roots=${ROOT_LINES} bad=${BAD_ROOTS}"

#-------------------------------------------------------------------------------
# Case 4: merge takes every coverage directory, and does not copy itself
typeset R4
R4=$(new_root case4)
make_test "${R4}/tests/unit/a.test.zsh" 0
make_test "${R4}/tests/unit/b.test.zsh" 0
make_test "${R4}/tests/unit/c.test.zsh" 0
run_coverage "${R4}" unit
typeset MERGE_LINES BOTH_LINE BAD_MERGE=""
MERGE_LINES=$(grep '^--merge' "${R4}/kcov.log" 2>/dev/null)
BOTH_LINE=$(print -r -- "${MERGE_LINES}" | grep 'coverage/b.test.zsh' | grep 'coverage/c.test.zsh')
if [[ -n "${MERGE_LINES}" ]]; then
    # A call reads `--merge <dest> <source>...`: the destination may live under merged/, a SOURCE may not.
    typeset _ml; typeset -a _mw
    for _ml in "${(@f)MERGE_LINES}"; do
        _mw=( ${=_ml} )
        BAD_MERGE+=$(print -rl -- "${(@)_mw[3,-1]}" | grep -E '/merged(/|$)')
    done
fi
check "merge: one --merge call carries both the b and c coverage directories" "[[ -n \"\${BOTH_LINE}\" ]]" "merge calls: ${MERGE_LINES}"
check "merge: no merge SOURCE is the merged directory or inside it" "[[ -z \"\${BAD_MERGE}\" ]]" "bad args: ${BAD_MERGE}"
check "merge: merge output was not copied into itself" "[[ ! -e '${R4}/coverage/merged/merged' ]]" "merged/merged exists"
check "merge: merged/index.html exists after the run" "[[ -f '${R4}/coverage/merged/index.html' ]]" "merged/index.html missing"
check "merge: a, b and c each have their own kcov directory" "[[ -d '${R4}/coverage/a.test.zsh' && -d '${R4}/coverage/b.test.zsh' && -d '${R4}/coverage/c.test.zsh' ]]" "merged/ contents: $(ls -A "${R4}/coverage/merged" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# Case 5: comprehensive mode fails loudly on a missing named file and runs all named files
typeset R5A R5B
R5A=$(new_root case5a)
run_coverage "${R5A}" comprehensive
check "comprehensive: missing named files make the run exit non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"

R5B=$(new_root case5b)
make_test "${R5B}/tests/unit/test_vde_parser_comprehensive.sh" 0
make_test "${R5B}/tests/unit/test_vde_commands_comprehensive.sh" 0
make_test "${R5B}/tests/integration/test_integration_comprehensive.sh" 0
run_coverage "${R5B}" comprehensive
check "comprehensive: all three named files exist and pass, so exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "comprehensive: all three named files ran" "marked '${R5B}' test_vde_parser_comprehensive.sh && marked '${R5B}' test_vde_commands_comprehensive.sh && marked '${R5B}' test_integration_comprehensive.sh" "markers=$(cat "${R5B}/markers" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# Case 6: the exclusions file
typeset R6A R6B R6C

R6A=$(new_root case6a)
make_test "${R6A}/tests/unit/a.test.zsh" 0
make_test "${R6A}/tests/integration/i.test.zsh" 0
print -r -- '# CI coverage exclusions' > "${R6A}/tests/ci-coverage-exclusions.txt"
print -r -- '' >> "${R6A}/tests/ci-coverage-exclusions.txt"
print -r -- 'integration/i.test.zsh needs Docker' >> "${R6A}/tests/ci-coverage-exclusions.txt"
run_coverage "${R6A}" all
check "exclusion with a reason: exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "exclusion with a reason: the excluded test does not run" "! marked '${R6A}' i.test.zsh" "markers=$(cat "${R6A}/markers" 2>/dev/null | tr '\n' ' ')"
check "exclusion with a reason: the reason is shown" "[[ \"\${COV_OUT}\" == *'needs Docker'* ]]" "out=${COV_OUT}"

R6B=$(new_root case6b)
make_test "${R6B}/tests/unit/a.test.zsh" 0
make_test "${R6B}/tests/integration/i.test.zsh" 0
print -r -- 'integration/i.test.zsh' > "${R6B}/tests/ci-coverage-exclusions.txt"
run_coverage "${R6B}" all
check "exclusion without a reason: exit non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "exclusion without a reason: no test ran" "! ran_any '${R6B}'" "markers=$(cat "${R6B}/markers" 2>/dev/null | tr '\n' ' ')"

R6C=$(new_root case6c)
make_test "${R6C}/tests/unit/a.test.zsh" 0
make_test "${R6C}/tests/integration/i.test.zsh" 0
print -r -- 'integration/ghost.test.zsh some reason' > "${R6C}/tests/ci-coverage-exclusions.txt"
run_coverage "${R6C}" all
check "exclusion naming a missing file: exit non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "exclusion naming a missing file: no test ran" "! ran_any '${R6C}'" "markers=$(cat "${R6C}/markers" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# Case 7: static checks against the real repository
typeset REAL_ENTRIES="" ENTRY_COUNT=0 ENTRY_NAMES="" BLANK_REASONS=0
typeset WANT_NAMES=$'integration/jupyterlab-spoke.test.zsh\nintegration/spoke-smoke-matrix.test.zsh\nintegration/tech-stack-empirical.test.zsh\nunit/git-fixture-isolation.test.zsh'
if [[ -f "${REAL_EXCL}" ]]; then
    REAL_ENTRIES=$(grep -Ev '^[[:space:]]*(#|$)' "${REAL_EXCL}")
fi
ENTRY_COUNT=$(print -r -- "${REAL_ENTRIES}" | grep -c .)
ENTRY_NAMES=$(print -r -- "${REAL_ENTRIES}" | sed -E 's/[[:space:]].*$//' | sort)
typeset line n r
while IFS= read -r line; do
    read -r n r <<< "${line}"
    [[ -n "${r//[[:space:]]/}" ]] || BLANK_REASONS+=1
done <<< "${REAL_ENTRIES}"

check "static: tests/ci-coverage-exclusions.txt exists" "[[ -f '${REAL_EXCL}' ]]" "missing: ${REAL_EXCL}"
check "static: exactly four non-comment entries" "[[ \${ENTRY_COUNT} == 4 ]]" "count=${ENTRY_COUNT}"
check "static: the entries are the jupyterlab, spoke-smoke-matrix, tech-stack and git-fixture tests (the real-kcov suites skip themselves where kcov cannot start, so they need no entry)" "[[ \"\${ENTRY_NAMES}\" == \"\${WANT_NAMES}\" ]]" "names=${ENTRY_NAMES}"
check "static: every entry has a non-empty reason" "[[ \${BLANK_REASONS} == 0 ]]" "entries without a reason: ${BLANK_REASONS}"
check "static: all four named test files exist" "[[ -f '${REPO}/tests/integration/jupyterlab-spoke.test.zsh' && -f '${REPO}/tests/integration/spoke-smoke-matrix.test.zsh' && -f '${REPO}/tests/integration/tech-stack-empirical.test.zsh' && -f '${REPO}/tests/unit/git-fixture-isolation.test.zsh' ]]" "a named test file is missing"

#-------------------------------------------------------------------------------
# Case 8: a failed merge is reported honestly
typeset R8
R8=$(new_root case8)
make_test "${R8}/tests/unit/a.test.zsh" 0
make_test "${R8}/tests/unit/b.test.zsh" 0
make_test "${R8}/tests/unit/c.test.zsh" 0
run_coverage "${R8}" unit "KCOV_FAIL_MERGE=1"
check "merge failure: exit status is non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "merge failure: the output mentions merge" "[[ \"\${COV_OUT}\" == *merge* ]]" "out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 9: a missing report is reported honestly (the merged report has no index.html)
typeset R9
R9=$(new_root case9)
make_test "${R9}/tests/unit/a.test.zsh" 0
make_test "${R9}/tests/unit/b.test.zsh" 0
make_test "${R9}/tests/unit/c.test.zsh" 0
run_coverage "${R9}" unit "KCOV_DROP_INDEX=1"
check "missing report: exit status is non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Cases 10-15 (Signet #872): the unit suites run through a pool, the way tests/run-sovereign-tests.zsh runs them
# (VDE_TEST_JOBS at a time, a suite named in tests/serial-unit-suites.txt alone), instead of one after another. A slow
# fake suite logs "S <name> <epoch>" before and "E <name> <epoch>" after a pause to <root>/markers.t; overlap_pairs reads
# that log and prints one "<name> <name>" line per pair of suites whose runs overlapped in time. Cases 11, 13 and 14
# are controls that pass on the one-after-another script too: they keep the pool from buying speed with a wrong result.
# Cases 10, 12 and 15 are the new behaviour and fail on the one-after-another script (RED).
typeset SLOW_BODY='zmodload zsh/datetime zsh/zselect; print -r -- "S ${0:t} ${EPOCHREALTIME}" >> "${MARK_FILE}.t"; zselect -t 80; print -r -- "E ${0:t} ${EPOCHREALTIME}" >> "${MARK_FILE}.t"'

# overlap_pairs <root>: a pair of DIFFERENT suites whose runs overlapped, one "<name> <name>" line each
overlap_pairs() {
    typeset f="$1/markers.t" kind name ts
    typeset -A open
    typeset -a iname=() istart=() iend=()
    typeset -F s1 e1 s2 e2
    typeset -i i j
    [[ -f "${f}" ]] || return 0
    while read -r kind name ts; do
        if [[ "${kind}" == S ]]; then
            open[${name}]="${ts}"
        elif [[ "${kind}" == E && -n "${open[${name}]:-}" ]]; then
            iname+=("${name}"); istart+=("${open[${name}]}"); iend+=("${ts}")
            unset "open[${name}]"
        fi
    done < <(sort -g -k3 "${f}")
    for (( i = 1; i <= ${#iname}; i++ )); do
        for (( j = i + 1; j <= ${#iname}; j++ )); do
            [[ "${iname[i]}" == "${iname[j]}" ]] && continue
            s1="${istart[i]}"; e1="${iend[i]}"; s2="${istart[j]}"; e2="${iend[j]}"
            (( s1 < e2 && s2 < e1 )) && print -r -- "${iname[i]} ${iname[j]}"
        done
    done
    return 0
}

#-------------------------------------------------------------------------------
# Case 10: two slow unit suites with two jobs run at the same time
typeset R10
R10=$(new_root case10)
make_test "${R10}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_test "${R10}/tests/unit/b.test.zsh" 0 "${SLOW_BODY}"
run_coverage "${R10}" unit "VDE_TEST_JOBS=2"
check "pool: exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "pool: a and b both ran" "marked '${R10}' a.test.zsh && marked '${R10}' b.test.zsh" "markers=$(cat "${R10}/markers" 2>/dev/null | tr '\n' ' ')"
check "pool: a and b ran at the same time (VDE_TEST_JOBS=2)" "[[ -n \"\$(overlap_pairs '${R10}')\" ]]" "no overlap in $(cat "${R10}/markers.t" 2>/dev/null | tr '\n' ';')"
check "pool: a and b each have their own kcov directory and the merged report exists" "[[ -d '${R10}/coverage/a.test.zsh' && -d '${R10}/coverage/b.test.zsh' && -f '${R10}/coverage/merged/index.html' ]]" "merged: $(ls "${R10}/coverage/merged" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# Case 11 (control): one job runs them one after another, so the overlap check is not always true
typeset R11
R11=$(new_root case11)
make_test "${R11}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_test "${R11}/tests/unit/b.test.zsh" 0 "${SLOW_BODY}"
run_coverage "${R11}" unit "VDE_TEST_JOBS=1"
check "one job: exit 0 and both ran" "[[ \${COV_RC} == 0 ]] && marked '${R11}' a.test.zsh && marked '${R11}' b.test.zsh" "rc=${COV_RC} out=${COV_OUT}"
check "one job: nothing overlaps" "[[ -z \"\$(overlap_pairs '${R11}')\" ]]" "overlaps: $(overlap_pairs "${R11}" | tr '\n' ';')"

#-------------------------------------------------------------------------------
# Case 12: a suite in tests/serial-unit-suites.txt runs alone while the others use the pool
typeset R12
R12=$(new_root case12)
make_test "${R12}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_test "${R12}/tests/unit/b.test.zsh" 0 "${SLOW_BODY}"
make_test "${R12}/tests/unit/s.test.zsh" 0 "${SLOW_BODY}"
print -r -- 's.test.zsh loads every core and must run alone' > "${R12}/tests/serial-unit-suites.txt"
run_coverage "${R12}" unit "VDE_TEST_JOBS=3"
check "serial list: exit 0 and all three ran" "[[ \${COV_RC} == 0 ]] && marked '${R12}' a.test.zsh && marked '${R12}' b.test.zsh && marked '${R12}' s.test.zsh" "rc=${COV_RC} out=${COV_OUT}"
check "serial list: the pool suites a and b ran at the same time" "overlap_pairs '${R12}' | grep -qE '^(a|b)\\.test\\.zsh (a|b)\\.test\\.zsh\$'" "overlaps: $(overlap_pairs "${R12}" | tr '\n' ';')"
check "serial list: s.test.zsh overlapped no other suite" "! overlap_pairs '${R12}' | grep -q 's\\.test\\.zsh'" "overlaps: $(overlap_pairs "${R12}" | tr '\n' ';')"

#-------------------------------------------------------------------------------
# Case 13 (control): a failing suite in the pool still fails the run, shows its output and does not stop the others
typeset R13
R13=$(new_root case13)
make_test "${R13}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_test "${R13}/tests/unit/b.test.zsh" 1 "${SLOW_BODY}; print -r -- POOL-BOOM"
make_test "${R13}/tests/unit/c.test.zsh" 0 "${SLOW_BODY}"
run_coverage "${R13}" unit "VDE_TEST_JOBS=3"
check "pool failure: exit status is non-zero" "[[ \${COV_RC} != 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "pool failure: a and c still ran" "marked '${R13}' a.test.zsh && marked '${R13}' c.test.zsh" "markers=$(cat "${R13}/markers" 2>/dev/null | tr '\n' ' ')"
check "pool failure: the output names b.test.zsh and shows its output" "[[ \"\${COV_OUT}\" == *b.test.zsh* && \"\${COV_OUT}\" == *POOL-BOOM* ]]" "out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 14 (control): an excluded suite does not run in the pool either
typeset R14
R14=$(new_root case14)
make_test "${R14}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_test "${R14}/tests/unit/x.test.zsh" 0 "${SLOW_BODY}"
print -r -- 'unit/x.test.zsh needs Docker' > "${R14}/tests/ci-coverage-exclusions.txt"
run_coverage "${R14}" unit "VDE_TEST_JOBS=2"
check "pool exclusion: exit 0, a ran, x did not" "[[ \${COV_RC} == 0 ]] && marked '${R14}' a.test.zsh && ! marked '${R14}' x.test.zsh" "rc=${COV_RC} markers=$(cat "${R14}/markers" 2>/dev/null | tr '\n' ' ') out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 15: an invalid VDE_TEST_JOBS stops the run before any suite runs, as it does in the runner
typeset R15
R15=$(new_root case15)
make_test "${R15}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
run_coverage "${R15}" unit "VDE_TEST_JOBS=banana"
check "bad VDE_TEST_JOBS: exit non-zero and no suite ran" "[[ \${COV_RC} != 0 ]] && ! ran_any '${R15}'" "rc=${COV_RC} markers=$(cat "${R15}/markers" 2>/dev/null | tr '\n' ' ') out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 16: an interrupted run leaves no worker, kcov or suite process behind (Testing Policy: clean up on every exit path,
# interruption included). One suite runs for 30 s; the run gets SIGTERM while it is running.
zmodload zsh/zselect
typeset R16 PID16 WAIT16 LEFT16 LEFT16_AFTER RC16 p16
R16=$(new_root case16)
make_test "${R16}/tests/unit/a.test.zsh" 0 'zmodload zsh/datetime zsh/zselect; print -r -- "S ${0:t} ${EPOCHREALTIME}" >> "${MARK_FILE}.t"; zselect -t 800'
( cd "${R16}" && exec env -u VDE_ROOT_DIR MARK_FILE="${R16}/markers" KCOV_LOG="${R16}/kcov.log" KCOV_REAL="${KCOV_REAL}" PATH="${STUBS}:${PATH}" HOME="${HOME}" VDE_TEST_JOBS=2 ./bin/coverage.zsh unit </dev/null >"${R16}/out.log" 2>&1 ) &
PID16=$!
for (( WAIT16 = 0; WAIT16 < 100; WAIT16++ )); do
    [[ -s "${R16}/markers.t" ]] && break
    zselect -t 20
done
kill -TERM "${PID16}" 2>/dev/null
wait "${PID16}" 2>/dev/null; RC16=$?
# the leftovers: a zsh or kcov process whose command line names the suite
left_pids() { ps -eo pid,args | awk -v p="${R16}/tests/unit/a.test.zsh" 'index($0, p) && $2 ~ /(^|\/)(zsh|kcov)$/ {print $1}'; }
# Give the run 1.5 s to stop its own processes (zselect -t counts in hundredths of a second: 15 x 0.1 s). The suite runs for 8 s,
# so a process that is still there after this was NOT stopped by the run, it has not finished by itself.
for (( WAIT16 = 0; WAIT16 < 15; WAIT16++ )); do
    [[ -z "$(left_pids)" ]] && break
    zselect -t 10
done
LEFT16="$(left_pids | tr '\n' ' ')"
# clean up after a failing run: stop what it left (exact pids, until none is left: an orphaned worker starts its next stage)
for (( WAIT16 = 0; WAIT16 < 40; WAIT16++ )); do
    [[ -z "$(left_pids)" ]] && break
    for p16 in $(left_pids); do kill -KILL "${p16}" 2>/dev/null; done
    zselect -t 25
done
check "interrupted run: the suite had started before the signal" "[[ -s '${R16}/markers.t' ]]" "no marker: $(cat "${R16}/out.log" 2>/dev/null | head -5)"
check "interrupted run: coverage.zsh exits 143 on SIGTERM" "[[ \${RC16} == 143 ]]" "rc=${RC16}"
check "interrupted run: no zsh or kcov process of the suite is left running" "[[ -z \"\${LEFT16}\" ]]" "left running: ${LEFT16}"

#-------------------------------------------------------------------------------
# Case 17: a serial list that cannot be read stops the run before any suite runs (it must not be treated as empty, which
# would run the suites that must run alone at the same time)
typeset R17
R17=$(new_root case17)
make_test "${R17}/tests/unit/a.test.zsh" 0
print -r -- 'a.test.zsh must run alone' > "${R17}/tests/serial-unit-suites.txt"
chmod 000 "${R17}/tests/serial-unit-suites.txt"
if [[ -r "${R17}/tests/serial-unit-suites.txt" ]]; then
    print -r -- "[SKIP] UNVERIFIED: this user can read a mode 000 file (root), so the unreadable-serial-list case did NOT run."
else
    run_coverage "${R17}" unit
    check "unreadable serial list: exit non-zero, no suite ran, the output names the serial list" "[[ \${COV_RC} != 0 ]] && ! ran_any '${R17}' && [[ \"\${COV_OUT}\" == *serial* ]]" "rc=${COV_RC} markers=$(cat "${R17}/markers" 2>/dev/null | tr '\n' ' ') out=${COV_OUT}"
fi

#-------------------------------------------------------------------------------
# Case 18: the unit-pool settings stop only the modes that use the unit pool: an invalid VDE_TEST_JOBS does not stop an
# integration-only run
typeset R18
R18=$(new_root case18)
make_test "${R18}/tests/unit/a.test.zsh" 0
make_test "${R18}/tests/integration/i.test.zsh" 0
run_coverage "${R18}" integration VDE_TEST_JOBS=banana
check "integration mode with an invalid VDE_TEST_JOBS: exit 0, the integration suite ran, the unit suite did not" "[[ \${COV_RC} == 0 ]] && marked '${R18}' i.test.zsh && ! marked '${R18}' a.test.zsh" "rc=${COV_RC} markers=$(cat "${R18}/markers" 2>/dev/null | tr '\n' ' ') out=${COV_OUT}"

#-------------------------------------------------------------------------------
# Case 19 (static): coverage-honesty starts coverage.zsh with its own pool and kcov workers, so it runs alone: it is on the
# serial list, with a reason, and so cannot push the outer pool past the measured cap
typeset SERIAL_ENTRY
SERIAL_ENTRY=$(grep -E '^coverage-honesty\.test\.zsh[[:space:]]+[^[:space:]#]' "${REPO}/tests/serial-unit-suites.txt" 2>/dev/null)
check "static: tests/serial-unit-suites.txt lists coverage-honesty.test.zsh with a reason" "[[ -n \"\${SERIAL_ENTRY}\" ]]" "no entry"

#-------------------------------------------------------------------------------
echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
