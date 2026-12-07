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
# print -P (STYLE_GUIDE.md): the colours are prompt escapes, and every message has its own % doubled so it prints literally
if [[ -t 1 ]]; then
    typeset GREEN='%F{green}' RED='%F{red}' YELLOW='%F{yellow}' RESET='%f'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} ${1//\%/%%}"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} ${1//\%/%%}"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { print -P -- "${RED}[FAIL]${RESET} ${1//\%/%%}: ${2//\%/%%}"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }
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

# A measuring job under any name: a job key (or a step or artifact key) that contains the word, with no kcov and no label that
# the scan above knows ("measuring job under different identifiers", review of the pull request for #874)
typeset WF_KEYS
WF_KEYS="$(grep -r -n -i "${W}" "${REPO}/.github/workflows" 2>/dev/null | cut -c1-120 | head -5)"
check "the word coverage appears nowhere in the workflows (no job, step, artifact or result under any key; a legitimate use changes this pin in its own review)" "[[ -z \"\${WF_KEYS}\" ]]" "found: ${WF_KEYS}"

# The Makefile: no coverage target, no kcov; make clean removes the obsolete output of the retired job
typeset MK_HITS
MK_HITS="$(grep -n -i -E "^[A-Za-z0-9_.-]*${W}[A-Za-z0-9_.-]*:|${K}" "${REPO}/Makefile" 2>/dev/null | cut -c1-100 | head -5)"
check "the Makefile has no coverage target and does not mention kcov" "[[ -z \"\${MK_HITS}\" ]]" "found: ${MK_HITS}"
typeset MKD
MKD="$(mktemp -d "${TMPDIR:-/tmp}/coverage-retired.XXXXXX")"
cp "${REPO}/Makefile" "${MKD}/Makefile"
mkdir -p "${MKD}/${W}/merged" "${MKD}/tests/.test-tmp"
print -r -- stale > "${MKD}/${W}/merged/index.html"
( cd "${MKD}" && make clean >/dev/null 2>&1 ); typeset MK_RC=$?
check "make clean removes the obsolete output directory of the retired job (a checkout with old output stays clean)" "[[ \${MK_RC} == 0 && ! -e '${MKD}/${W}' ]]" "rc=${MK_RC} left: $(ls "${MKD}" | tr '\n' ' ')"
rm -r -- "${MKD}"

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
