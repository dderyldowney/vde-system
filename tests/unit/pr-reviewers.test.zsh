#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests (small, OFFLINE): bin/vde-pr-reviewers.zsh (issue #854). Everything here runs without network, as the
# Testing Policy requires of a unit suite: the argument checks, the require-live switch, the CI wiring and the
# documentation pins. The cases that read real GitHub with the real `gh` are a separate suite of size "live",
# tests/live/pr-reviewers-live.test.zsh, which the runner never discovers and only the dedicated CI step runs. Its header
# holds the recorded facts and what to do when it goes RED: check the format first.
#   exit 2 on a usage error (judged before GitHub is asked).

typeset -r ROOT="${0:A:h:h:h}"
typeset -r TOOL="${ROOT}/bin/vde-pr-reviewers.zsh"
typeset -r LIVE_SUITE="${ROOT}/tests/live/pr-reviewers-live.test.zsh"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

# run the tool on the given arguments; sets OUT (stdout and stderr) and RC
typeset OUT="" RC=0
run_tool() { OUT="$(zsh "${TOOL}" "$@" 2>&1)"; RC=$?; }

# expect <id> <wanted rc> <fragment>... -- <tool args...>: every fragment must appear in the output
expect() {
    typeset id="$1" want_rc="$2" frag; shift 2
    typeset -a frags=()
    while [[ "$1" != "--" ]]; do frags+=("$1"); shift; done
    shift
    test_start "${id}"
    run_tool "$@"
    if (( RC != want_rc )); then test_fail "${id}" "exit ${RC}, wanted ${want_rc}; output: ${OUT}"; return; fi
    for frag in "${frags[@]}"; do
        if [[ "${OUT}" != *"${frag}"* ]]; then test_fail "${id}" "output lacks '${frag}': ${OUT}"; return; fi
    done
    test_pass "${id}"
}

# --- offline cases: the arguments are judged before GitHub is asked ---------------------------------------------
expect "T1 no argument is a usage error" 2 "usage" --
expect "T2 a non-numeric pull request number is refused" 2 "usage" -- abc
expect "T3 two pull requests are refused" 2 "usage" -- 1 2
expect "T4 a malformed --repo is refused (no shell metacharacters reach a path)" 2 "usage" -- --repo 'a/b;c' 877
expect "T5 --repo without a value is refused" 2 "usage" -- 877 --repo
expect "T6 an unknown option is refused" 2 "usage" -- --nope 877

# The live cases are only worth something where they RUN. With VDE_REQUIRE_LIVE_GH=1 (set by the CI step for the live
# suite) a live case that cannot reach GitHub FAILS instead of skipping, so a missing token cannot pass silently and a
# change in how GitHub reports checks cannot go unnoticed. This case runs the live suite in a clean environment (no
# token, no gh configuration of any kind, scratch HOME, the switch on) and demands a failure from a live case. It stays
# offline: with no credentials the CLI refuses before it opens a connection.
test_start "T17 with VDE_REQUIRE_LIVE_GH=1 and no credentials the live cases fail instead of skipping"
typeset INNER_HOME="$(mktemp -d "${TMPDIR:-/tmp}/vde-prrev-inner-XXXXXX")"
OUT="$(env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN -u GH_CONFIG_DIR -u XDG_CONFIG_HOME HOME="${INNER_HOME}" VDE_REQUIRE_LIVE_GH=1 zsh "${LIVE_SUITE}" 2>&1)"; RC=$?
rm -rf -- "${INNER_HOME}"
# the failure must come from a LIVE case itself (T7), with the reason, not from some unrelated case
if (( RC == 1 )) && [[ "${OUT}" == *"[FAIL] T7 #877"* && "${OUT}" == *"VDE_REQUIRE_LIVE_GH is set"* ]]; then test_pass "T17"
else test_fail "T17" "exit ${RC}, wanted 1 with '[FAIL] T7 #877' and 'VDE_REQUIRE_LIVE_GH is set'; tail: ${OUT[-300,-1]}"; fi

# CI wiring: the one step that runs the live suite gets the job token and the require-live switch, and its `run:` line
# really runs the suite; the general runner step does not get the token (least privilege: only that suite reads GitHub).
typeset -r CI_WORKFLOW="${ROOT}/.github/workflows/vde-ci.yml"
# step_text <substring of the run line>: the text of the workflow step whose lines contain it ("- name:" line to the next)
step_text() {
    typeset -a lines=("${(@f)$(<"${CI_WORKFLOW}")}")
    typeset -i hit=0 start=0 end=${#lines} i
    for (( i = 1; i <= ${#lines}; i++ )); do
        # a comment that names the suite is not the step that runs it
        [[ "${lines[i]}" == *"$1"* && ! "${lines[i]}" =~ '^[[:space:]]*#' ]] && { hit=i; break; }
    done
    (( hit )) || return 1
    for (( i = hit; i >= 1; i-- )); do [[ "${lines[i]}" =~ '^[[:space:]]*- name:' ]] && { start=i; break; }; done
    for (( i = hit + 1; i <= ${#lines}; i++ )); do [[ "${lines[i]}" =~ '^[[:space:]]*- name:' ]] && { end=$(( i - 1 )); break; }; done
    print -r -- "${(F)lines[start,end]}"
}
test_start "T18 the CI step that runs the live suite sets GH_TOKEN (the job token) and VDE_REQUIRE_LIVE_GH, and its run: line runs it"
typeset STEP="$(step_text 'tests/live/pr-reviewers-live.test.zsh')"
typeset STEP_RUN="$(print -r -- "${STEP}" | grep -E '^[[:space:]]*run:[[:space:]]+zsh tests/live/pr-reviewers-live\.test\.zsh[[:space:]]*$')"
if [[ -n "${STEP}" && -n "${STEP_RUN}" && "${STEP}" == *'GH_TOKEN: ${{ github.token }}'* && "${STEP}" == *"VDE_REQUIRE_LIVE_GH: '1'"* ]]; then test_pass "T18"
else test_fail "T18" "no step of ${CI_WORKFLOW:t} runs the live suite with 'run: zsh tests/live/pr-reviewers-live.test.zsh', GH_TOKEN and VDE_REQUIRE_LIVE_GH; step text: ${STEP:-<none>}"; fi
test_start "T19 the general runner step does not receive GH_TOKEN (the token stays with the live suite)"
typeset RSTEP="$(step_text './tests/run-sovereign-tests.zsh')"
if [[ -n "${RSTEP}" && "${RSTEP}" != *GH_TOKEN* ]]; then test_pass "T19"
else test_fail "T19" "runner step missing or it receives GH_TOKEN: ${RSTEP:-<none>}"; fi

# Documentation for the next agent (offline, always runs): a RED of the live suite may mean GitHub changed how it reports
# checks, so the format is verified FIRST. The guidance must exist where an agent looks: the Testing Policy, the rules
# file every agent is told to read, the tool's header and the live suite's own header.
check_has() {  # check_has <file> <fragment>...: every fragment appears in the file
    typeset file="$1" frag; shift
    [[ -r "${file}" ]] || { print -r -- "cannot read ${file}"; return 1; }
    for frag in "$@"; do
        [[ "$(<"${file}")" == *"${frag}"* ]] || { print -r -- "${file:t} lacks '${frag}'"; return 1; }
    done
    return 0
}
test_start "T20 the check-the-format-first guidance exists in the policy, the rules, the tool and the live suite"
typeset DOCBAD=""
DOCBAD+="$(check_has "${ROOT}/docs/development/testing.md" \
    'A test that reads a live service goes RED: check the format first (binding)' \
    'commits/SHA/check-runs' 'issues/N/comments' 'review budget' 'tests/live/pr-reviewers-live.test.zsh')"
# the rules file: the bullet's own lead line (anchored, so text elsewhere in the bullet cannot stand in for it)
[[ -n "$(grep -E '^- \*\*A test that reads a live service goes RED: check the format first\.\*\*' "${ROOT}/.gemini/RULES/testing.md")" ]] \
    || DOCBAD+="RULES/testing.md lacks the bullet 'A test that reads a live service goes RED: check the format first.'"
DOCBAD+="$(check_has "${TOOL}" 'IF tests/live/pr-reviewers-live.test.zsh GOES RED' 'check the format first')"
# matched as header LINES (start of line) of the live suite, so this check's own source text cannot satisfy it
[[ -n "$(grep -E '^# IF THIS SUITE GOES RED' "${LIVE_SUITE}")" && -n "$(grep -E '^# .*check the format first' "${LIVE_SUITE}")" ]] || DOCBAD+="live suite header lacks the RED guidance"
if [[ -z "${DOCBAD}" ]]; then test_pass "T20"; else test_fail "T20" "${DOCBAD}"; fi

# A unit suite uses no network (Testing Policy, "Test sizes"; Sourcery's finding on #878). Three pins: this file calls
# no `gh` itself, the live suite is not under tests/unit (the runner discovers every tests/unit/*.test.zsh), and the
# policy names the "live" size and where it runs.
test_start "T21 the unit suite is offline: no gh call here, the live suite lives outside tests/unit, the policy names the live size"
typeset NETBAD=""
[[ -z "$(grep -E '^[^#]*(\bgh api\b|\bgh (pr|run|auth)\b)' "${0:A}" | grep -v -E 'grep -E|GH_TOKEN')" ]] || NETBAD+="this suite calls gh; "
[[ -f "${LIVE_SUITE}" && "${LIVE_SUITE}" != */tests/unit/* ]] || NETBAD+="the live suite is missing or sits under tests/unit; "
[[ -n "$(grep -E '^\| Live \|' "${ROOT}/docs/development/testing.md")" ]] || NETBAD+="testing.md has no 'Live' size row; "
if [[ -z "${NETBAD}" ]]; then test_pass "T21"; else test_fail "T21" "${NETBAD}"; fi

print -r -- ""
print -r -- "pr-reviewers: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
