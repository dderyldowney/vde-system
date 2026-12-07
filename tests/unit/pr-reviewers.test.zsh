#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-pr-reviewers.zsh (issue #854). The tool says, for the CURRENT head of one pull request, which
# review sentinels (Sourcery, CodeQL) reviewed that head and which did not. It replaces the by-hand check.
#
# This suite runs the REAL tool with the REAL `gh` against REAL merged pull requests of this repository ("Well
# documented, empirically tested"); there is no stand-in for `gh`. The expected verdicts come from facts read from
# GitHub on 2026-12-07 (the heads of merged pull requests never change):
#   #877 head e6d91aeb  Sourcery check success; NO review object on the head (the bot had nothing new to say), yet its
#                       comments were updated inside the head's check window: the head WAS reviewed.
#   #869 head 73c12dc7  Sourcery check success; its linked-issues comment still says "Checked at" an older commit, so
#                       that line must not decide the verdict.
#   #855 head a42a0512  Sourcery check success; no linked-issues comment exists at all.
#   #849, #853          Sourcery check "skipped" (the review-budget notice): not reviewed.
# `gh` keeps its login under the real home (the keyring), which the scrubbed suite cannot see, so the live cases need
# GH_TOKEN in the environment (CI sets it). Without it they are SKIPPED LOUDLY as UNVERIFIED, never silently passed.
# IF THIS SUITE GOES RED, check the format first. The expected verdicts above are what GitHub reported on 2026-12-07; a
# RED is one of three things, to be told apart in this order before anything is changed:
#   1. ACCESS: "cannot run and VDE_REQUIRE_LIVE_GH is set" or "could not read GitHub" = no token, no network or a missing
#      permission. The service was not judged: fix the environment, leave the tool and the test alone.
#   2. GITHUB CHANGED how it reports: a field, a check name, an app slug, or the wording the tool matches ("review budget").
#      Dump the raw rows with the three commands in docs/development/testing.md (subsection "A test that reads a live
#      service goes RED: check the format first (binding)") and compare them with the recorded facts: check runs
#      "Sourcery review" (app sourcery-ai) and "CodeQL" (app github-advanced-security), fields name, status, conclusion,
#      started_at, completed_at, app.slug; comments by sourcery-ai[bot] with updated_at; a budget notice on #849 and #853.
#      If a fact no longer holds, change the tool and these facts TOGETHER, show the dump before and after in the pull
#      request, and say plainly that GitHub changed.
#   3. THE TOOL is wrong: only when the raw data still matches the recorded facts. Reproduce it with a test first.
# Never weaken an expected verdict, add a skip or a quarantine entry to make it green. Verifying the format is always allowed.
#   exit 0 every sentinel reviewed the head; 1 some sentinel did not (skipped, absent, failed or unverified);
#   2 usage error; 3 a sentinel is still pending; 4 GitHub could not be read.

typeset -r ROOT="${0:A:h:h:h}"
typeset -r TOOL="${ROOT}/bin/vde-pr-reviewers.zsh"
typeset -r REPO="dderyldowney/vde-system"
typeset TESTS_PASSED=0 TESTS_FAILED=0 TESTS_SKIPPED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
# A live case that cannot run is SKIPPED LOUDLY, unless VDE_REQUIRE_LIVE_GH is set (CI): then it is a failure.
test_skip() {
    if [[ -n "${VDE_REQUIRE_LIVE_GH:-}" ]]; then
        test_fail "$1" "live case cannot run and VDE_REQUIRE_LIVE_GH is set: $2"
        return
    fi
    print -P "${YELLOW}[SKIP]${RESET} UNVERIFIED: $1 ($2)"; TESTS_SKIPPED=$(( TESTS_SKIPPED + 1 ))
}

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

# --- live cases: real gh, real pull requests --------------------------------------------------------------------
typeset LIVE=1 LIVE_WHY=""
if ! command -v gh >/dev/null 2>&1; then LIVE=0; LIVE_WHY="gh is not installed"
elif ! gh api "repos/${REPO}/pulls/877" --jq .head.sha >/dev/null 2>&1; then
    LIVE=0; LIVE_WHY="gh cannot read GitHub here: no GH_TOKEN in the environment, or offline"
fi

live() {
    if (( LIVE )); then expect "$@"; else test_skip "$1" "${LIVE_WHY}"; fi
}

live "T7 #877: head e6d91aeb reviewed by both sentinels although it has no review object" 0 \
    "head e6d91aeb" "Sourcery: reviewed" "CodeQL: reviewed" -- --repo "${REPO}" 877
live "T8 #869: a stale 'Checked at' line does not decide the verdict" 0 \
    "head 73c12dc7" "Sourcery: reviewed" -- --repo "${REPO}" 869
live "T9 #855: no linked-issues comment is not a missing review" 0 \
    "head a42a0512" "Sourcery: reviewed" -- --repo "${REPO}" 855
live "T10 #849: a skipped Sourcery check is not reviewed, and the budget notice is named" 1 \
    "head 0c97b11f" "Sourcery: NOT reviewed" "skipped" "budget notice" "CodeQL: reviewed" -- --repo "${REPO}" 849
live "T11 #853: the same on a second budget-skipped head" 1 \
    "Sourcery: NOT reviewed" "skipped" -- --repo "${REPO}" 853
live "T12 a pull request that does not exist: GitHub could not be read (exit 4, not 'not reviewed')" 4 \
    "could not read GitHub: " "Not Found" -- --repo "${REPO}" 99999999
live "T13 the repository is derived from the origin remote when --repo is not given" 0 \
    "Sourcery: reviewed" -- 877
# A comment-writing sentinel is judged by activity on the head: with a login that never commented, the same real
# success check cannot be confirmed and must fail closed as unverified.
if (( LIVE )); then
    test_start "T14 a success check without comment activity of the sentinel is unverified (fails closed)"
    OUT="$(VDE_PR_REVIEWERS_SOURCERY_LOGIN='nobody-at-all[bot]' zsh "${TOOL}" --repo "${REPO}" 877 2>&1)"; RC=$?
    if (( RC == 1 )) && [[ "${OUT}" == *"Sourcery: NOT reviewed"* && "${OUT}" == *"unverified"* ]]; then test_pass "T14"
    else test_fail "T14" "exit ${RC}, wanted 1 with 'Sourcery: NOT reviewed' and 'unverified'; output: ${OUT}"; fi
else
    test_skip "T14 unverified branch" "${LIVE_WHY}"
fi

# A check run is trusted by the app that owns it, not by its name (a name is free text: any workflow job can be called
# "Sourcery review"). Read from GitHub on 2026-12-07: the real run is owned by app `sourcery-ai`, the real CodeQL run by
# `github-advanced-security`, and 16 other runs on the same head by `github-actions`. With a different expected app the
# same real run is an impostor and must not count.
if (( LIVE )); then
    test_start "T16 a check run with the right name from the wrong app is not a review (fails closed)"
    OUT="$(VDE_PR_REVIEWERS_SOURCERY_APP='github-actions' zsh "${TOOL}" --repo "${REPO}" 877 2>&1)"; RC=$?
    if (( RC == 1 )) && [[ "${OUT}" == *"Sourcery: NOT reviewed"* && "${OUT}" == *"from app 'sourcery-ai'"* && "${OUT}" == *"expected 'github-actions'"* ]]; then test_pass "T16"
    else test_fail "T16" "exit ${RC}, wanted 1 with 'Sourcery: NOT reviewed', \"from app 'sourcery-ai'\" and \"expected 'github-actions'\"; output: ${OUT}"; fi
else
    test_skip "T16 wrong-app check run" "${LIVE_WHY}"
fi

# The live cases are only worth something where they RUN. With VDE_REQUIRE_LIVE_GH=1 (set by the CI step for this suite)
# a live case that cannot reach GitHub FAILS instead of skipping, so a missing token cannot pass silently and a change
# in how GitHub reports checks cannot go unnoticed. This case runs the suite itself in a clean environment (no token,
# scratch HOME, the switch on) and demands a failure. VDE_PRR_INNER stops the inner run from recursing.
if [[ -z "${VDE_PRR_INNER:-}" ]]; then
    test_start "T17 with VDE_REQUIRE_LIVE_GH=1 and no token the live cases fail instead of skipping"
    typeset INNER_HOME="$(mktemp -d "${TMPDIR:-/tmp}/vde-prrev-inner-XXXXXX")"
    OUT="$(env -u GH_TOKEN -u GITHUB_TOKEN HOME="${INNER_HOME}" VDE_REQUIRE_LIVE_GH=1 VDE_PRR_INNER=1 zsh "${0:A}" 2>&1)"; RC=$?
    rm -rf -- "${INNER_HOME}"
    # the failure must come from a LIVE case itself (T7), with the reason, not from some unrelated case
    if (( RC == 1 )) && [[ "${OUT}" == *"[FAIL] T7 #877"* && "${OUT}" == *"VDE_REQUIRE_LIVE_GH is set"* ]]; then test_pass "T17"
    else test_fail "T17" "exit ${RC}, wanted 1 with '[FAIL] T7 #877' and 'VDE_REQUIRE_LIVE_GH is set'; tail: ${OUT[-300,-1]}"; fi
fi

# CI wiring: the one step that runs this suite gets the job token and the require-live switch; the general runner step
# does not get the token (least privilege: only this suite reads GitHub).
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
test_start "T18 the CI step that runs this suite sets GH_TOKEN (the job token) and VDE_REQUIRE_LIVE_GH"
typeset STEP="$(step_text 'tests/unit/pr-reviewers.test.zsh')"
if [[ -n "${STEP}" && "${STEP}" == *'GH_TOKEN: ${{ github.token }}'* && "${STEP}" == *"VDE_REQUIRE_LIVE_GH: '1'"* ]]; then test_pass "T18"
else test_fail "T18" "no step of ${CI_WORKFLOW:t} runs this suite with GH_TOKEN and VDE_REQUIRE_LIVE_GH; step text: ${STEP:-<none>}"; fi
test_start "T19 the general runner step does not receive GH_TOKEN (the token stays with this one suite)"
typeset RSTEP="$(step_text './tests/run-sovereign-tests.zsh')"
if [[ -n "${RSTEP}" && "${RSTEP}" != *GH_TOKEN* ]]; then test_pass "T19"
else test_fail "T19" "runner step missing or it receives GH_TOKEN: ${RSTEP:-<none>}"; fi

# Clean as you go: the tool's own temporary file is removed on the success path and on the error path.
if (( LIVE )); then
    test_start "T15 the tool leaves nothing in its TMPDIR (reviewed run, and the unreadable-GitHub run)"
    typeset LEAKDIR="$(mktemp -d "${TMPDIR:-/tmp}/vde-prrev-leak-XXXXXX")"
    TMPDIR="${LEAKDIR}" zsh "${TOOL}" --repo "${REPO}" 877 >/dev/null 2>&1
    TMPDIR="${LEAKDIR}" zsh "${TOOL}" --repo "${REPO}" 99999999 >/dev/null 2>&1
    typeset -a LEFT=("${LEAKDIR}"/*(N) "${LEAKDIR}"/.[^.]*(N))
    if (( ${#LEFT} == 0 )); then test_pass "T15"; else test_fail "T15" "left behind: ${(j: :)LEFT:t}"; fi
    rm -rf -- "${LEAKDIR}"
else
    test_skip "T15 no leftovers" "${LIVE_WHY}"
fi

# Documentation for the next agent (offline, always runs): a RED of this suite may mean GitHub changed how it reports
# checks, so the format is verified FIRST. The guidance must exist where an agent looks: the Testing Policy, the rules
# file every agent is told to read, the tool's header and this suite's own header.
check_has() {  # check_has <file> <fragment>...: every fragment appears in the file
    typeset file="$1" frag; shift
    [[ -r "${file}" ]] || { print -r -- "cannot read ${file}"; return 1; }
    for frag in "$@"; do
        [[ "$(<"${file}")" == *"${frag}"* ]] || { print -r -- "${file:t} lacks '${frag}'"; return 1; }
    done
    return 0
}
test_start "T20 the check-the-format-first guidance exists in the policy, the rules, the tool and this suite"
typeset DOCBAD=""
DOCBAD+="$(check_has "${ROOT}/docs/development/testing.md" \
    'A test that reads a live service goes RED: check the format first (binding)' \
    'commits/SHA/check-runs' 'issues/N/comments' 'review budget' 'tests/unit/pr-reviewers.test.zsh')"
# the rules file: the bullet's own lead line (anchored, so text elsewhere in the bullet cannot stand in for it)
[[ -n "$(grep -E '^- \*\*A test that reads a live service goes RED: check the format first\.\*\*' "${ROOT}/.gemini/RULES/testing.md")" ]] \
    || DOCBAD+="RULES/testing.md lacks the bullet 'A test that reads a live service goes RED: check the format first.'"
DOCBAD+="$(check_has "${TOOL}" 'IF tests/unit/pr-reviewers.test.zsh GOES RED' 'check the format first')"
# matched as header LINES (start of line), so this check's own source text cannot satisfy it
[[ -n "$(grep -E '^# IF THIS SUITE GOES RED' "${0:A}")" && -n "$(grep -E '^# .*check the format first' "${0:A}")" ]] || DOCBAD+="suite header lacks the RED guidance"
if [[ -z "${DOCBAD}" ]]; then test_pass "T20"; else test_fail "T20" "${DOCBAD}"; fi

print -r -- ""
print -r -- "pr-reviewers: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed, ${TESTS_SKIPPED} skipped (UNVERIFIED)"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
