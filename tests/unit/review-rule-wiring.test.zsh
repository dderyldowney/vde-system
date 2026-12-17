#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1
source "${_VDE_SELF:A:h:h}/lib/wiring-check.zsh" || exit 1

# Wiring test for when code is reviewed (owner's ruling, 2026-12-16). Read-only.
typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:h:h:h}}"
typeset -gr RULE='.gemini/RULES/review.md'

# lacking REL FRAG...: prints what is wrong when the file REL does not hold every fragment.
lacking() {
    local rel="$1" miss
    shift
    [[ -f "${ROOT}/${rel}" ]] || { print -r -- "${rel} is missing"; return; }
    miss="$(missing_frags_bare "$(<"${ROOT}/${rel}")" "$@")"
    [[ -z "${miss}" ]] || print -r -- "${rel} lacks: ${miss//$'\n'/ | }"
}

# holding REL FRAG: prints a line when the file REL still states the replaced rule.
holding() {
    [[ -f "${ROOT}/$1" ]] || { print -r -- "$1 is missing"; return; }
    [[ "$(<"${ROOT}/$1")" != *"$2"* ]] || print -r -- "$1 still says: $2"
}

main() {
    feature "Code is reviewed before it leaves the machine"

    scenario "Local commits are cheap, pushes are guarded"
    it_finds_nothing "Every batch of local commits is reviewed before it is pushed" \
        lacking "${RULE}" 'reviewed at least once before it is pushed'
    it_finds_nothing "A review counts only when it was carried out and its findings applied" \
        lacking "${RULE}" 'covers every commit in the batch' 'findings are applied'
    it_finds_nothing "Permission to commit locally never covers a push, a pull request or a merge" \
        lacking "${RULE}" 'never covers a push, pull request, issue change or merge'

    it_finds_nothing "The Proof of Life may be left out before a commit and never for a pull request" \
        lacking "${RULE}" 'needs the Proof of Life' 'never left out of a pull request'

    it_finds_nothing "A local commit that touches Spokes is given the Proof of Life" \
        lacking "${RULE}" 'A local commit that touches Spokes does need the Proof of Life'

    it_finds_nothing "The review before a push does not wait for the pull request's bots" \
        lacking "${RULE}" 'The review before a push is the reviewer procedure'
    it_finds_nothing "Standing permission satisfies the commit gate" lacking .gemini/instructions.md 'standing permission'
    it_finds_nothing "The commit command does not wait for a review" lacking .gemini/COMMANDS/vde-commit.md 'before the push'
    it_finds_nothing "The handoff sends an agent to the rule" holding .gemini/STATE/handoff.md 'reviewer before every commit'
    it_finds_nothing "The handoff's editing rule names the batch review too" \
        holding .gemini/STATE/handoff.md 'reviewer checks before every commit'

    scenario "Review bots stand in while there is one developer"
    it_finds_nothing "The bots on the pull request are the independent review for now" \
        lacking "${RULE}" 'interim' 'human developers' 'does not count'

    scenario "Every agent is sent to the same rule"
    it_finds_nothing "The project instructions point to it" lacking .gemini/instructions.md 'before any push' '.gemini/RULES/review.md'
    it_finds_nothing "The reviewer procedure points to it" lacking .gemini/SKILLS/reviewer.md '../RULES/review.md'
    it_finds_nothing "The commit procedure points to it" lacking .gemini/SKILLS/git-manager.md '../RULES/review.md'
    it_finds_nothing "AGENTS.md points to it" lacking AGENTS.md '.gemini/RULES/review.md'
    it_finds_nothing "AGENTS.md asks for the Proof of Life before a push, not before each commit" \
        holding AGENTS.md 'is mandatory before committing or pushing'
    it_finds_nothing "No testing rule still demands a review before every commit" \
        holding .gemini/RULES/testing.md 'before any commit'

    local page
    for page in .gemini/RULES/constraints.md .gemini/SKILLS/rule-enforcer.md .gemini/SKILLS/supervisor.md; do
        it_finds_nothing "${page:t} asks for the review before a push, not before a commit" lacking "${page}" 'before a push'
    done

    it_finds_nothing "The Testing Policy asks for the review before a push, not before a commit" \
        holding docs/development/testing.md 'review must pass before a commit'

    spec_summary
}

main "$@"
exit $?
