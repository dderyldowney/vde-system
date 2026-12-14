#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for the PR Evidence workflow's handling of the review bot's body edits (Refs #782).
#
# Shown on #921 and #922: Sourcery edits the pull request body about five seconds after every push. The edit fires the `edited`
# trigger, starts a second run, and `cancel-in-progress` cancels the run the push had started, so every head carried a CANCELLED
# pr-evidence row beside its green one (gh pr view and wo read it as a failure). The fix keeps the owner's body edits meaningful
# (an edit still re-runs the check and still supersedes an older run) and takes the bot's edit out of that picture: it runs in a
# concurrency group of its own, so it cannot cancel the push's run, and its job is skipped, because the bot only appends a summary
# and the evidence the checker reads is the owner's text.
#
# This suite pins the workflow text (a unit suite cannot run GitHub's concurrency); the behaviour is shown on a real pull request.

typeset -r ROOT="${0:A:h:h:h}"
typeset -r WF="${ROOT}/.github/workflows/pr-evidence.yml"
typeset -r REVIEWERS="${ROOT}/bin/vde-pr-reviewers.zsh"
typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P -- "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

# check <id> <description of what is wanted> <command...>: pass when the command succeeds
check() {
    typeset id="$1" want="$2"; shift 2
    test_start "${id}"
    if "$@"; then test_pass "${id}"; else test_fail "${id}" "${want}"; fi
}

main() {
    # the bot's login as the review-sentinel report reads it (default of VDE_PR_REVIEWERS_SOURCERY_LOGIN)
    typeset login
    login="$(grep -oE 'VDE_PR_REVIEWERS_SOURCERY_LOGIN:-[^}]+' "${REVIEWERS}" | head -1)"
    login="${login#VDE_PR_REVIEWERS_SOURCERY_LOGIN:-}"
    test_start "T0: the bot login is read from bin/vde-pr-reviewers.zsh"
    if [[ -n "${login}" ]]; then test_pass "T0: the bot login is read from bin/vde-pr-reviewers.zsh (${login})"
    else test_fail "T0" "no default login found in ${REVIEWERS:t}"; return; fi

    typeset bot_edit="github.event.action == 'edited' && github.event.sender.login == '${login}'"
    typeset group_line if_line
    group_line="$(grep -E '^[[:space:]]+group: ' "${WF}" | head -1)"
    if_line="$(grep -E '^    if: ' "${WF}" | head -1)"

    # T1: the trigger still re-runs the check when the owner edits the body (that is how evidence is added or fixed)
    check "T1: the workflow still fires on opened, edited, synchronize and reopened" "types line changed" \
        grep -qxF '    types: [opened, edited, synchronize, reopened]' "${WF}"
    # T2: a newer run still supersedes an older run of the same group
    check "T2: cancel-in-progress stays on, so an owner's later edit supersedes an older run" "cancel-in-progress is not true" \
        grep -qxF '  cancel-in-progress: true' "${WF}"
    # T3: the group splits the bot's edit away from everything else
    test_start "T3a: the concurrency group keeps the pull request number"
    if [[ "${group_line}" == *'${{ github.event.pull_request.number }}'* ]]; then test_pass "T3a: the concurrency group keeps the pull request number"
    else test_fail "T3a" "group line: ${group_line:-<none>}"; fi
    test_start "T3b: the group puts the bot's edit in a group of its own"
    if [[ "${group_line}" == *"${bot_edit}"* && "${group_line}" == *"'-bot-edit'"* ]]; then test_pass "T3b: the group puts the bot's edit in a group of its own"
    else test_fail "T3b" "the group line lacks the bot condition for '${login}' or the '-bot-edit' suffix: ${group_line:-<none>}"; fi
    # T4: the bot's edit does not run the check (it only appends a summary)
    test_start "T4: the job is skipped for the bot's edit and for nothing else"
    if [[ "${if_line}" == "    if: \${{ !(${bot_edit}) }}" ]]; then test_pass "T4: the job is skipped for the bot's edit and for nothing else"
    else test_fail "T4" "job if line: ${if_line:-<none>}"; fi
    # T5: the owner's own edits are not mistaken for the bot's: the login is compared with ==, never with a prefix or a contains
    test_start "T5: the bot is recognised by its exact login"
    if [[ "${group_line}" != *startsWith* && "${group_line}" != *contains* && "${if_line}" != *startsWith* && "${if_line}" != *contains* ]]; then
        test_pass "T5: the bot is recognised by its exact login"
    else test_fail "T5" "a prefix or contains test would also match another account"; fi
}

main "$@"
print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
