#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the isolation-leak detector (Signet #843, part 3).
#
# bin/vde-sandbox-detect.zsh runs test suites through bin/vde-sandbox. A suite that writes outside its scratch
# area gets "Read-only file system" there, and the detector names that suite as a LEAK and exits 1. A suite that
# fails for another reason is reported but not judged. Every case runs on small fixture suites made in this
# suite's own scratch directory; the leaking fixture writes to /etc, which is root-owned, so it can change nothing
# even if the sandbox were broken (the case then fails, because the message would read "Permission denied").

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
typeset ROOT="${0:A:h:h:h}"
typeset DETECT="${ROOT}/bin/vde-sandbox-detect.zsh"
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
SCRATCH="$(mktemp -d "${SCRATCH}/detect.XXXXXX")" || exit 1
cleanup() { rm -rf -- "${SCRATCH}"; }
trap cleanup EXIT

typeset -g OUT='' RC=0
# run_detect <args...>: runs the detector from the repository root, captures stdout+stderr and the status.
run_detect() {
    OUT="$(cd "${ROOT}" && zsh "${DETECT}" "$@" 2>&1)"
    RC=$?
}
# fixture <name> <body>: writes a fixture suite and prints its path.
fixture() {
    local f="${SCRATCH}/$1.test.zsh"
    print -r -- "#!/usr/bin/env zsh" >"${f}"
    print -r -- "$2" >>"${f}"
    print -r -- "${f}"
}

typeset CLEAN LEAK SWALLOW OTHER
CLEAN="$(fixture clean-fixture 'print -r -- "[PASS] fixture ok"; exit 0')"
LEAK="$(fixture leak-fixture ': >/etc/vde-detect-probe; exit 1')"
SWALLOW="$(fixture swallow-fixture ': >/etc/vde-detect-probe || true; print -r -- "[PASS] looks fine"; exit 0')"
OTHER="$(fixture other-fixture 'print -r -- "[FAIL] something unrelated"; exit 3')"

test_start "D1: a clean suite is reported OK and the detector exits 0"
run_detect "${CLEAN}"
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"clean-fixture"* && "${OUT}" == *"0 leaks"* ]]; then
    test_pass "D1"
else test_fail "D1 clean suite" "rc=${RC} out=${OUT}"; fi

test_start "D2: a suite that writes outside its scratch is named as a LEAK and the detector exits 1"
run_detect "${LEAK}"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"leak-fixture"* && "${(L)OUT}" == *"read-only file system"* && "${OUT}" == *"1 leaks"* ]]; then
    test_pass "D2"
else test_fail "D2 leaking suite" "rc=${RC} out=${OUT}"; fi

test_start "D3: a leak is named even when the suite swallows the failure and exits 0"
run_detect "${SWALLOW}"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"swallow-fixture"* ]]; then
    test_pass "D3"
else test_fail "D3 swallowed leak" "rc=${RC} out=${OUT}"; fi

test_start "D4: a suite that fails for another reason is reported, not judged a leak, and the exit status is 4 (not 0: it was not judged)"
run_detect "${OTHER}"
if (( RC == 4 )) && [[ "${OUT}" == *"FAIL"*"other-fixture"*"rc=3"* && "${OUT}" == *"0 leaks"* && "${OUT}" == *"1 failed for another reason"* ]]; then
    test_pass "D4"
else test_fail "D4 other failure" "rc=${RC} out=${OUT}"; fi

test_start "D5: several suites in one run: every leak is named and the summary counts them"
run_detect "${CLEAN}" "${LEAK}" "${OTHER}" "${SWALLOW}"
if (( RC == 1 )) && [[ "${OUT}" == *"4 suites, 2 leaks, 1 failed for another reason, 1 clean"* ]]; then
    test_pass "D5"
else test_fail "D5 summary" "rc=${RC} out=${OUT}"; fi

test_start "D6: a suite that is not a file is a usage error (exit 2) and nothing is run"
run_detect "${SCRATCH}/no-such.test.zsh"
if (( RC == 2 )) && [[ "${OUT}" != *"suites,"* ]]; then
    test_pass "D6"
else test_fail "D6 missing suite" "rc=${RC} out=${OUT}"; fi

test_start "D7: the suite runs in the sandbox: its HOME is not the caller's real home and the home's contents are hidden"
typeset HOMEPROBE
HOMEPROBE="$(fixture home-fixture '[[ "$HOME" == "'"${HOME}"'" ]] && { print -r -- "[FAIL] real home visible"; exit 4; }; [[ -e "'"${HOME}"'/.ssh" || -e "'"${HOME}"'/.zshrc" || -e "'"${HOME}"'/.claude" ]] && { print -r -- "[FAIL] home contents visible"; exit 5; }; exit 0')"
run_detect "${HOMEPROBE}"
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"home-fixture"* ]]; then
    test_pass "D7"
else test_fail "D7 home hidden" "rc=${RC} out=${OUT}"; fi

test_start "D8: a suite given as a relative path is found from the caller's directory, not from the repository root"
typeset REL
REL="$(fixture rel-fixture 'exit 0')"
OUT="$(cd "${SCRATCH}" && zsh "${DETECT}" "${REL:t}" 2>&1)"; RC=$?
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"rel-fixture"* ]]; then
    test_pass "D8"
else test_fail "D8 relative path" "rc=${RC} out=${OUT}"; fi

test_start "D9: every directory the detector and the sandbox make is removed (a mktemp shim records them)"
typeset SHIM="${SCRATCH}/shim" MADE="${SCRATCH}/made.list" REALMK
REALMK="$(command -v mktemp)"
mkdir -p "${SHIM}" && : >"${MADE}"
{
    print -r -- '#!/usr/bin/env zsh'
    print -r -- "typeset d"
    print -r -- "d=\$('${REALMK}' \"\$@\") || exit \$?"
    print -r -- "print -r -- \"\$d\" >>'${MADE}'"
    print -r -- "print -r -- \"\$d\""
} >"${SHIM}/mktemp"
chmod 755 "${SHIM}/mktemp"
OUT="$(cd "${ROOT}" && PATH="${SHIM}:${PATH}" zsh "${DETECT}" "${CLEAN}" "${LEAK}" 2>&1)"; RC=$?
typeset -a MADE_DIRS=( "${(@f)$(<"${MADE}")}" ) STILL=()
typeset d
for d in "${MADE_DIRS[@]}"; do [[ -n "${d}" && -e "${d}" ]] && STILL+=( "${d}" ); done
if (( RC == 1 && ${#MADE_DIRS} >= 2 && ${#STILL} == 0 )); then
    test_pass "D9"
else test_fail "D9 leftovers" "rc=${RC} made=${#MADE_DIRS} still=[${STILL[*]}] out=${OUT}"; fi

test_start "D10: a test TITLE that quotes the message is not a leak (the verdict judges error text, not titles)"
typeset TITLE
TITLE="$(fixture title-fixture 'print -r -- "[TEST] P3: every write says Read-only file system"; print -r -- "[PASS] P3: every write says Read-only file system"; exit 0')"
run_detect "${TITLE}"
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"title-fixture"* && "${OUT}" == *"0 leaks"* ]]; then
    test_pass "D10"
else test_fail "D10 title quoting the message" "rc=${RC} out=${OUT}"; fi

test_start "D11: a colour-coded title is a title too"
typeset COLOUR="${SCRATCH}/colour-fixture.test.zsh"
cat >"${COLOUR}" <<'FX'
#!/usr/bin/env zsh
print -r -- $'\e[0;32m[PASS]\e[0m P3: every write says Read-only file system'
exit 0
FX
run_detect "${COLOUR}"
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"colour-fixture"* ]]; then
    test_pass "D11"
else test_fail "D11 colour-coded title" "rc=${RC} out=${OUT}"; fi

test_start "D12: a real write error beside a title that quotes the message is still a LEAK"
typeset BOTH
BOTH="$(fixture both-fixture 'print -r -- "[PASS] a title says Read-only file system"; : >/etc/vde-detect-probe; exit 0')"
run_detect "${BOTH}"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"both-fixture"* && "${OUT}" != *"a title says"* ]]; then
    test_pass "D12"
else test_fail "D12 error beside a title" "rc=${RC} out=${OUT}"; fi

test_start "D13: a harness [FAIL] line that carries the error is still a LEAK"
typeset FAILLINE
FAILLINE="$(fixture failline-fixture 'print -r -- "[FAIL] scratch: mktemp: cannot create: Read-only file system"; exit 1')"
run_detect "${FAILLINE}"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"failline-fixture"* ]]; then
    test_pass "D13"
else test_fail "D13 [FAIL] line with the error" "rc=${RC} out=${OUT}"; fi

test_start "D14: the sandbox's own suite is judged for real, with no exemption: it passes because it passed"
run_detect "${ROOT}/tests/unit/vde-sandbox.test.zsh"
if (( RC == 0 )) && [[ "${OUT}" == *"OK"*"vde-sandbox.test"* ]]; then
    test_pass "D14"
else test_fail "D14 vde-sandbox.test judged for real" "rc=${RC} out=${OUT}"; fi

test_start "D15: a write error printed on a line that starts with a title tag is still a LEAK (stderr is judged apart from stdout)"
typeset PREFIXED
PREFIXED="$(fixture prefixed-fixture 'print -rn -- "[TEST] x: "; : >/etc/vde-detect-probe; exit 0')"
run_detect "${PREFIXED}"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"prefixed-fixture"* ]]; then
    test_pass "D15"
else test_fail "D15 prefixed write error" "rc=${RC} out=${OUT}"; fi

test_start "D16: a suite named vde-sandbox.test that really leaks is a LEAK (no name is exempt)"
mkdir -p "${SCRATCH}/named"
print -r -- ': >/etc/vde-detect-probe; exit 0' >"${SCRATCH}/named/vde-sandbox.test.zsh"
run_detect "${SCRATCH}/named/vde-sandbox.test.zsh"
if (( RC == 1 )) && [[ "${OUT}" == *"LEAK"*"vde-sandbox.test"* ]]; then
    test_pass "D16"
else test_fail "D16 named suite is judged" "rc=${RC} out=${OUT}"; fi

test_start "D17: a leak and an unjudged suite together: the leak status (1) wins over the unjudged status (4)"
run_detect "${LEAK}" "${OTHER}"
if (( RC == 1 )) && [[ "${OUT}" == *"2 suites, 1 leaks, 1 failed for another reason, 0 clean"* ]]; then
    test_pass "D17"
else test_fail "D17 leak beats unjudged" "rc=${RC} out=${OUT}"; fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
