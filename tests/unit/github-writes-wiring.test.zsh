#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the GitHub writes rule (owner's standing order, 2026-12-10): the `gh` on the maintainer's machine is 2.45.0, the
# newest the Ubuntu package archive offers. It asks GitHub for PullRequest.projectCards, a field GitHub removed with the Projects
# (classic) sunset, so every `gh` command that loads the whole pull request or issue object fails (observed: `gh pr edit`, plain
# `gh pr view`, plain `gh issue view`). Writes that edit a pull request or an issue therefore go through the REST API with `gh api`;
# `gh pr create`, `gh pr merge`, `gh pr close` and `gh run rerun` were shown to work and stay; reads use `--json <fields>`. The rule
# is stated in one rule file and reaches every agent through the files that all of them read. A newer `gh` may not fix it (a fix is
# reported in 2.82.1 and disputed), so the rule is kept and re-tested, not removed, when `gh` is upgraded.
#
# Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
#   G0  .gemini/RULES/github-writes.md exists and carries every required statement.
#   G1  .gemini/RULES/security-preamble.md (every sub-agent prompt begins with it) carries the rule and names the rule file.
#   G2  .gemini/instructions.md, AGENTS.md and CLAUDE.md (the files every agent reads) point at the rule file.
#   G3  no skill, command or other rule file tells an agent to run `gh pr edit` or `gh issue edit` (the two files that must name them
#       to forbid them are excluded).
#   G4  negative controls on in-memory texts: a removed statement is reported, a complete sample is not flagged, and a planted
#       instruction to run a failing command is found.
#
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="" RULE_FILE='.gemini/RULES/github-writes.md'
typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''

typeset -a RULE_FRAGS=(
    '2.45.0'
    'projectCards'
    'gh api -X PATCH'
    'gh pr edit'
    'gh issue edit'
    '--json'
    'gh pr create'
    'gh pr merge'
    'match-head-commit'
    'sha='
    'Projects v2'
    'review-thread'
    'is re-tested'
    'REST'
)

test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

# missing_frags TEXT FRAG...: prints each fragment that TEXT lacks, one per line
missing_frags() {
    local text="$1"; shift
    local f
    for f in "$@"; do [[ "${text}" == *"${f}"* ]] || print -r -- "${f}"; done
}
# expect_frags LABEL REL FRAG...: the file holds every fragment
expect_frags() {
    local label="$1" rel="$2"; shift 2
    local text miss
    test_start "${label}"
    [[ -f "${ROOT}/${rel}" ]] || { test_fail "${label}" "${rel} is missing or not a regular file"; return; }
    text="$(<"${ROOT}/${rel}")"
    miss="$(missing_frags "${text}" "$@")"
    [[ -z "${miss}" ]] && test_pass "${label}" || test_fail "${label}" "${rel} lacks: ${miss//$'\n'/ | }"
}
# runs_failing_command TEXT: TEXT holds an instruction that runs a failing subcommand
runs_failing_command() { [[ "$1" == *'gh pr edit'* || "$1" == *'gh issue edit'* ]]; }

main() {
    if [[ -z "${VDE_ROOT_DIR:-}" ]]; then
        export VDE_ROOT_DIR="${_VDE_SELF:h:h:h}"
    fi
    ROOT="${VDE_ROOT_DIR}"
    if [[ -t 1 ]]; then
        GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
    fi

    expect_frags "G0 the rule file exists and states the rule" "${RULE_FILE}" "${RULE_FRAGS[@]}"
    expect_frags "G1 the security preamble (read by every sub-agent) carries the rule" .gemini/RULES/security-preamble.md \
        'github-writes.md' 'REST' 'gh api' '2.45.0'
    expect_frags "G2a .gemini/instructions.md points at the rule file" .gemini/instructions.md 'github-writes.md' 'GitHub writes'
    expect_frags "G2b AGENTS.md points at the rule file" AGENTS.md 'github-writes.md' 'GitHub writes'
    expect_frags "G2c CLAUDE.md points at the rule file" CLAUDE.md 'github-writes.md' 'GITHUB WRITES'

    # G3: nothing that agents follow tells them to run a failing subcommand
    test_start "G3 no skill, command or rule file (apart from the two that forbid it) tells an agent to run gh pr edit or gh issue edit"
    local f bad=""
    for f in ${(0)"$(cd "${ROOT}" && git ls-files -z -- .gemini/SKILLS .gemini/COMMANDS .gemini/RULES)"}; do
        [[ "${f}" == "${RULE_FILE}" || "${f}" == .gemini/RULES/security-preamble.md ]] && continue
        [[ -f "${ROOT}/${f}" ]] || continue
        runs_failing_command "$(<"${ROOT}/${f}")" && bad+="${f} "
    done
    [[ -z "${bad}" ]] && test_pass "G3" || test_fail "G3" "these files tell an agent to run a failing subcommand: ${bad}"

    # G4: the checks bite
    test_start "G4 controls: a removed statement is reported, a complete sample is clean, a planted failing command is found"
    local sample="${(j: :)RULE_FRAGS}" broken
    broken="${sample/projectCards/}"
    if [[ "${broken}" == "${sample}" ]]; then test_fail "G4" "the substitution changed nothing (vacuous control)"
    elif [[ -n "$(missing_frags "${sample}" "${RULE_FRAGS[@]}")" ]]; then test_fail "G4" "a complete sample was flagged"
    elif [[ "$(missing_frags "${broken}" "${RULE_FRAGS[@]}")" != 'projectCards' ]]; then test_fail "G4" "the removed statement was not the one reported"
    elif ! runs_failing_command $'step 3: run gh pr edit 12 --body-file b.md'; then test_fail "G4" "a planted failing command was not found"
    elif runs_failing_command $'step 3: run gh api -X PATCH repos/o/r/pulls/12 -F body=@b.md'; then test_fail "G4" "the REST form was flagged"
    else test_pass "G4"; fi

    print -r -- "github-writes-wiring: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
