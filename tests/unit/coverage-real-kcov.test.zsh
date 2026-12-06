#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for bin/coverage.zsh against the REAL kcov (Signet #872).
#
# tests/unit/coverage-honesty.test.zsh drives the script with a stub kcov, which proves the script's own logic but not what
# the real tool does. This suite runs the real kcov, no stub: the exit status it passes through, two runs at the same time,
# its merge, and the real bin/coverage.zsh on fixture suites run through the pool. It makes no claim about the coverage
# percentage (kcov may not instrument tiny fixture scripts).
#
# kcov is not packaged for Ubuntu 24.04: CI builds it from source in the coverage job. Without kcov on PATH this suite does
# not run and says so loudly (UNVERIFIED), and exits 0: the Sovereign Tests job of CI has no kcov. The coverage job runs
# every unit suite under kcov and has it, but this suite starts kcov itself, so it is listed in
# tests/ci-coverage-exclusions.txt: the job it would run in is the real run.
#
# VDE_COV_UNDER_TEST names another copy of bin/coverage.zsh to judge (used to show the RED run against the old script).

typeset REPO="${0:A:h:h:h}"
typeset REAL_COV="${VDE_COV_UNDER_TEST:-${REPO}/bin/coverage.zsh}"

if ! command -v kcov >/dev/null 2>&1; then
    print -r -- "[SKIP] UNVERIFIED: kcov is not installed, so the real-kcov cases did NOT run (CI builds kcov in its coverage job)."
    print -r -- "Passed: 0  Failed: 0  Skipped: all (kcov missing)"
    exit 0
fi

typeset TESTS_PASSED=0 TESTS_FAILED=0
typeset -i TEST_NO=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }
check() {
    typeset desc="$1" cond="$2" detail="${3:-}"
    TEST_NO+=1
    test_start "${TEST_NO}: ${desc}"
    if eval "${cond}"; then test_pass "${desc}"; else test_fail "${desc}" "${detail}"; fi
}

typeset SCRATCH
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/coverage-real-kcov.XXXXXX") || { echo "mktemp failed"; exit 1; }
SCRATCH="${SCRATCH:A}"
trap 'rm -rf -- "${SCRATCH}"' EXIT
export HOME="${SCRATCH}/home"
mkdir -p "${HOME}"

#-------------------------------------------------------------------------------
# Direct kcov cases: the tool itself
typeset D="${SCRATCH}/direct"
mkdir -p "${D}"
print -r -- 'print hi-3; exit 3' > "${D}/t3.zsh"
print -r -- 'print hi-0; exit 0' > "${D}/t0.zsh"
print -r -- 'print one; if true; then print two; fi' > "${D}/ta.zsh"
print -r -- 'print alpha; for i in 1 2; do print $i; done' > "${D}/tb.zsh"
typeset RC3 RC0 RA RB RM
( cd "${D}" && kcov '--exclude-pattern=/usr/*' o3 zsh t3.zsh >/dev/null 2>&1 ); RC3=$?
( cd "${D}" && kcov '--exclude-pattern=/usr/*' o0 zsh t0.zsh >/dev/null 2>&1 ); RC0=$?
check "kcov passes the exit status of a failing suite through (3)" "[[ \${RC3} == 3 ]]" "rc=${RC3}"
check "kcov passes the exit status of a passing suite through (0)" "[[ \${RC0} == 0 ]]" "rc=${RC0}"
( cd "${D}" && kcov '--exclude-pattern=/usr/*' oa zsh ta.zsh >/dev/null 2>&1 ) &
typeset PA=$!
( cd "${D}" && kcov '--exclude-pattern=/usr/*' ob zsh tb.zsh >/dev/null 2>&1 ) &
typeset PB=$!
wait ${PA}; RA=$?
wait ${PB}; RB=$?
( cd "${D}" && kcov --merge merged oa ob >/dev/null 2>&1 ); RM=$?
check "two kcov runs at the same time, into separate directories, both succeed" "[[ \${RA} == 0 && \${RB} == 0 ]]" "rc=${RA} rc=${RB}"
check "kcov --merge of the two succeeds and writes merged/index.html" "[[ \${RM} == 0 && -f '${D}/merged/index.html' ]]" "rc=${RM}"

#-------------------------------------------------------------------------------
# The real bin/coverage.zsh with the real kcov, on fixture suites
typeset SLOW_BODY='zmodload zsh/datetime zsh/zselect; print -r -- "S ${0:t} ${EPOCHREALTIME}" >> "${0:A:h:h:h}/markers.t"; zselect -t 80; print -r -- "E ${0:t} ${EPOCHREALTIME}" >> "${0:A:h:h:h}/markers.t"'

new_root() {
    typeset root="${SCRATCH}/$1"
    mkdir -p "${root}/bin" "${root}/tests/unit" "${root}/tests/integration"
    cp "${REAL_COV}" "${root}/bin/coverage.zsh"
    chmod +x "${root}/bin/coverage.zsh"
    ln -sfn "${REPO}/lib" "${root}/lib"
    cp "${REPO}/tests/test-policy.conf" "${root}/tests/test-policy.conf"
    print -r -- "${root}"
}
# make_suite <file> <exit status> [body]
make_suite() {
    { print -r -- '#!/usr/bin/env zsh'; [[ -n "${3:-}" ]] && print -r -- "$3"; print -r -- "exit $2"; } > "$1"
}
run_coverage() {
    typeset root="$1"
    shift
    COV_OUT=$(cd "${root}" && env -u VDE_ROOT_DIR HOME="${HOME}" "$@" timeout 240 ./bin/coverage.zsh unit </dev/null 2>&1)
    COV_RC=$?
}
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

typeset R1
R1=$(new_root pool)
make_suite "${R1}/tests/unit/a.test.zsh" 0 "${SLOW_BODY}"
make_suite "${R1}/tests/unit/b.test.zsh" 0 "${SLOW_BODY}"
make_suite "${R1}/tests/unit/c.test.zsh" 0 "${SLOW_BODY}"
run_coverage "${R1}" VDE_TEST_JOBS=3
check "real coverage.zsh with the real kcov: exit 0" "[[ \${COV_RC} == 0 ]]" "rc=${COV_RC} out=${COV_OUT}"
check "real coverage.zsh: every suite has its own kcov directory and the merged report exists" "[[ -d '${R1}/coverage/a.test.zsh' && -d '${R1}/coverage/b.test.zsh' && -d '${R1}/coverage/c.test.zsh' && -f '${R1}/coverage/merged/index.html' ]]" "coverage/: $(ls "${R1}/coverage" 2>/dev/null | tr '\n' ' ')"
check "real coverage.zsh: suites ran at the same time under the real kcov (VDE_TEST_JOBS=3)" "[[ -n \"\$(overlap_pairs '${R1}')\" ]]" "no overlap in $(cat "${R1}/markers.t" 2>/dev/null | tr '\n' ';')"

typeset R2
R2=$(new_root failing)
make_suite "${R2}/tests/unit/a.test.zsh" 0
make_suite "${R2}/tests/unit/b.test.zsh" 1 'print -r -- REAL-BOOM'
make_suite "${R2}/tests/unit/c.test.zsh" 0
run_coverage "${R2}" VDE_TEST_JOBS=3
check "real coverage.zsh: a failing suite fails the run, names the suite and shows its output" "[[ \${COV_RC} != 0 && \"\${COV_OUT}\" == *b.test.zsh* && \"\${COV_OUT}\" == *REAL-BOOM* ]]" "rc=${COV_RC} out=${COV_OUT}"
check "real coverage.zsh: the passing suites still got their kcov directories" "[[ -d '${R2}/coverage/a.test.zsh' && -d '${R2}/coverage/c.test.zsh' ]]" "coverage/: $(ls "${R2}/coverage" 2>/dev/null | tr '\n' ' ')"

#-------------------------------------------------------------------------------
echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
