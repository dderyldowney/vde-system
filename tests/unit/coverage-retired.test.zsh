#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Tests for the retirement of the coverage job (issue #874). Measured there: kcov supports bash and Python, not zsh, so the
# job reported an empty report (0 lines in 0 files) on every run while it passed. It is retired; nothing in the repository
# may claim to measure zsh coverage, and nothing of the machinery may stay behind. The names of the removed files are built
# from fragments below, so this suite does not itself name a removed path.

typeset REPO="${0:A:h:h:h}"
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

# the word and the tool, in fragments
typeset W="cover""age" K="k""cov"

# Files that must be gone
typeset -a GONE=(
    "bin/${W}.zsh"
    "tests/ci-${W}-exclusions.txt"
    ".github/scripts/ci-install-${K}.zsh"
    "tests/unit/ci-install-${K}.test.zsh"
    "tests/unit/${W}-honesty.test.zsh"
    "tests/unit/${W}-real-${K}.test.zsh"
)
typeset g present=""
for g in "${GONE[@]}"; do [[ -e "${REPO}/${g}" ]] && present+="[${g}] "; done
check "the coverage script, its exclusion list, the kcov installer and the suites that judged them are gone" "[[ -z \"\${present}\" ]]" "still present: ${present}"

# The workflows: no coverage job, no kcov, no coverage report, no coverage result in the CI summary
typeset WF_HITS
WF_HITS="$(grep -r -n -i -E "${K}|Code Co""verage|${W}-report|needs\.${W}|COVER""AGE_RESULT" "${REPO}/.github" 2>/dev/null | cut -c1-120 | head -5)"
check "no workflow or CI script mentions kcov, a coverage job, a coverage report or a coverage result" "[[ -z \"\${WF_HITS}\" ]]" "found: ${WF_HITS}"

# The Makefile: no coverage target
typeset MK_HITS
MK_HITS="$(grep -n -i -E "${K}|${W}" "${REPO}/Makefile" 2>/dev/null | cut -c1-100 | head -5)"
check "the Makefile has no coverage target and does not mention kcov" "[[ -z \"\${MK_HITS}\" ]]" "found: ${MK_HITS}"

# The test library: no kcov probe
typeset LIB_HITS
LIB_HITS="$(grep -n -i "${K}" "${REPO}/lib/vde-test-env" 2>/dev/null | cut -c1-100 | head -3)"
check "lib/vde-test-env has no kcov helper" "[[ -z \"\${LIB_HITS}\" ]]" "found: ${LIB_HITS}"

# The serial list, the ignore file and the scripts reference: nothing stale
typeset STALE
STALE="$(grep -n -i -E "${W}-honesty|${W}\.zsh|ci-${W}-exclusions|${K}" "${REPO}/tests/serial-unit-suites.txt" "${REPO}/.gitignore" "${REPO}/docs/reference/scripts.md" 2>/dev/null | cut -c1-110 | head -5)"
check "the serial list, .gitignore and the scripts reference name no removed file and no kcov" "[[ -z \"\${STALE}\" ]]" "found: ${STALE}"

# Every serial-list entry still names a suite that exists (the runner refuses a stale entry)
typeset entry name missing=""
for entry in "${(@f)$(grep -v -E '^[[:space:]]*(#|$)' "${REPO}/tests/serial-unit-suites.txt")}"; do
    name="${entry%% *}"
    [[ -f "${REPO}/tests/unit/${name}" ]] || missing+="[${name}] "
done
check "every suite named in the serial list exists" "[[ -z \"\${missing}\" ]]" "missing: ${missing}"

#-------------------------------------------------------------------------------
echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
