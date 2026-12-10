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
#   G3  no skill, command or rule file (the rule file and the preamble included, tracked or not) has a line that names `gh pr edit` or
#       `gh issue edit` without forbidding it, explaining its failure or confining it to the re-test; G3b plants files to show the scan bites.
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
    'Never run `gh pr edit` or `gh issue edit`'
    'gh issue create'
    'markPullRequestReadyForReview'
    'updated_at'
    'The re-test is the one case'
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
# instructs_failing_command LINE: LINE names a failing subcommand (gh pr edit, gh issue edit) in a context that does not forbid it,
# explain its failure, or confine it to the re-test: a mention with none of those words reads as an instruction to run it
instructs_failing_command() {
    local l="${(L)1}"
    [[ "${l}" == *'gh pr edit'* || "${l}" == *'gh issue edit'* ]] || return 1
    [[ "${l}" == *never* || "${l}" == *fail* || "${l}" == *forbid* || "${l}" == *observed* || "${l}" == *' not '* \
       || "${l}" == *re-test* || "${l}" == *'shares the loader'* ]] && return 1
    return 0
}
# scan_dirs DIR...: prints each file (found on disk, tracked or not) that has a line instructing a failing subcommand
scan_dirs() {
    local f line
    for f in ${^@}/**/*(N.); do
        while IFS= read -r line || [[ -n "${line}" ]]; do
            instructs_failing_command "${line}" && { print -r -- "${f}"; break; }
        done < "${f}"
    done
}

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

    # G3: nothing that agents follow tells them to run a failing subcommand: every skill, command and rule file on disk (tracked or
    # not), the rule file and the preamble included, is scanned line by line
    test_start "G3 no skill, command or rule file instructs an agent to run gh pr edit or gh issue edit"
    local bad; bad="$(scan_dirs "${ROOT}/.gemini/SKILLS" "${ROOT}/.gemini/COMMANDS" "${ROOT}/.gemini/RULES")"
    [[ -z "${bad}" ]] && test_pass "G3" || test_fail "G3" "these files instruct an agent to run a failing subcommand: ${bad//$'\n'/ }"

    # G3b: the scan bites, on planted files in a scratch tree that is not a repository (so they are untracked)
    test_start "G3b the scan finds a planted instruction (untracked file), and passes a planted prohibition and a re-test sentence"
    local tmp; tmp="$(mktemp -d "$(vde_test_env_dir)/gw.XXXXXX")" || { test_fail "G3b" "cannot make scratch"; return; }
    mkdir -p "${tmp}/bad" "${tmp}/ok"
    print -r -- $'step 3: run gh pr edit 12 --body-file b.md' > "${tmp}/bad/skill.md"
    print -r -- $'step 4: then gh issue edit 7 --title x' > "${tmp}/bad/second.md"
    print -r -- $'never run gh pr edit; it fails on this version\nthe re-test of gh issue edit happens after an upgrade' > "${tmp}/ok/rule.md"
    local found_bad found_ok; found_bad="$(scan_dirs "${tmp}/bad")"; found_ok="$(scan_dirs "${tmp}/ok")"
    if [[ "${found_bad}" != *skill.md* || "${found_bad}" != *second.md* ]]; then test_fail "G3b" "a planted instruction was not found: [${found_bad}]"
    elif [[ -n "${found_ok}" ]]; then test_fail "G3b" "a prohibition or re-test sentence was flagged: [${found_ok}]"
    else test_pass "G3b"; fi
    rm -rf -- "${tmp}"

    # G4: the checks bite
    test_start "G4 controls: a removed statement is reported, a complete sample is clean, a planted failing command is found"
    local sample="${(j: :)RULE_FRAGS}" broken
    broken="${sample/projectCards/}"
    if [[ "${broken}" == "${sample}" ]]; then test_fail "G4" "the substitution changed nothing (vacuous control)"
    elif [[ -n "$(missing_frags "${sample}" "${RULE_FRAGS[@]}")" ]]; then test_fail "G4" "a complete sample was flagged"
    elif [[ "$(missing_frags "${broken}" "${RULE_FRAGS[@]}")" != 'projectCards' ]]; then test_fail "G4" "the removed statement was not the one reported"
    elif ! instructs_failing_command $'step 3: run gh pr edit 12 --body-file b.md'; then test_fail "G4" "a planted failing command was not found"
    elif instructs_failing_command $'step 3: run gh api -X PATCH repos/o/r/pulls/12 -F body=@b.md'; then test_fail "G4" "the REST form was flagged"
    else test_pass "G4"; fi

    print -r -- "github-writes-wiring: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
