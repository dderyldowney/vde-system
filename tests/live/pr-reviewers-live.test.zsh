#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Live Tests: bin/vde-pr-reviewers.zsh (issue #854). SIZE: live (Testing Policy, "Test sizes"): this suite reads a real
# external service, so it is NOT a unit suite: tests/run-sovereign-tests.zsh never discovers it, and only the dedicated CI
# step "Review sentinel report (live GitHub)" runs it. The offline cases (usage errors, CI wiring, documentation pins and
# the require-live switch) are in tests/unit/pr-reviewers.test.zsh.
#
# The tool says, for the CURRENT head of one pull request, which review sentinels (Sourcery, CodeQL) reviewed that head
# and which did not. It replaces the by-hand check. This suite runs the REAL tool with the REAL `gh` against REAL merged
# pull requests of this repository ("Well documented, empirically tested"); there is no stand-in for `gh`. The expected
# verdicts come from facts read from GitHub on 2026-12-07 (the heads of merged pull requests never change):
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

print -r -- ""
print -r -- "pr-reviewers-live: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed, ${TESTS_SKIPPED} skipped (UNVERIFIED)"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
