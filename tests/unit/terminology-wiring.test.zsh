#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The words this suite reads in (#937), and the shared wiring-check helpers (missing_frags_bare, #935).
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1
source "${_VDE_SELF:A:h:h}/lib/wiring-check.zsh" || exit 1

# Wiring test for the terminology rule (owner's standing order, 2026-12-10): agents write plain words, never the mythos
# vocabulary, and use three formal terms for the three tag words: armor = Toolset, forge = Governance, shared-law = Shared.
# The rule is stated in one rule file and reaches every agent through the files that all of them read. The engine (the rule
# files and the Contract in .gemini/instructions.md) stays bound by the mythos; what the engine outputs (commit messages, code
# comments, pull requests, replies, Project text) uses professional industry wording.
#
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="" RULE_FILE='.gemini/RULES/terminology.md'

typeset -a RULE_FRAGS=(
    '`armor` = **Toolset**'
    '`forge` = **Governance**'
    '`shared-law` = **Shared**'
    'commit messages'
    'pull request'
    'replies'
    'sub-agent'
    'industry wording'
    'stays bound'
    'not renamed'
    'uses professional industry wording'
    'Do not use the mythos vocabulary'
    'quoted as it is'
    'is its own work item'
)

# lacking REL FRAG...: prints what is wrong when the file REL does not hold every fragment.
lacking() {
    local rel="$1" text miss
    shift
    [[ -f "${ROOT}/${rel}" ]] || { print -r -- "${rel} is missing or not a regular file"; return; }
    text="$(<"${ROOT}/${rel}")"
    miss="$(missing_frags_bare "${text}" "$@")"
    [[ -z "${miss}" ]] || print -r -- "${rel} lacks: ${miss//$'\n'/ | }"
}

# checker_bites: the check reports exactly a statement removed from a sample, and nothing on a complete sample.
checker_bites() {
    local sample="${(j: :)RULE_FRAGS}" broken
    broken="${sample/stays bound/}"
    [[ "${broken}" != "${sample}" ]] || { print -r -- "the substitution changed nothing"; return; }
    [[ -z "$(missing_frags_bare "${sample}" "${RULE_FRAGS[@]}")" ]] || { print -r -- "a complete sample was flagged"; return; }
    [[ "$(missing_frags_bare "${broken}" "${RULE_FRAGS[@]}")" == 'stays bound' ]] \
        || print -r -- "the removed statement was not the one reported"
}

main() {
    ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:h:h:h}}"
    export VDE_ROOT_DIR="${ROOT}"

    feature "Agents write what others read in plain, professional terms"

    scenario "One rule says which words to use"
    it_finds_nothing "The rule names Toolset, Governance and Shared as the formal terms and says where they apply" \
        lacking "${RULE_FILE}" "${RULE_FRAGS[@]}"

    scenario "Every agent is given the rule"
    it_finds_nothing "A sub-agent receives it with the security preamble" \
        lacking .gemini/RULES/security-preamble.md \
        'terminology.md' 'Toolset' 'Governance' 'Shared' 'professional industry wording' 'nothing is renamed'
    it_finds_nothing "The project instructions point to it" lacking .gemini/instructions.md 'terminology.md' 'Terminology'
    it_finds_nothing "AGENTS.md points to it" lacking AGENTS.md 'terminology.md' 'Terminology'
    it_finds_nothing "CLAUDE.md points to it" lacking CLAUDE.md 'terminology.md' 'TERMINOLOGY'
    it_finds_nothing "The instructions say the rule changes what is written, not the rules an agent follows" \
        lacking .gemini/instructions.md 'stays bound' 'industry wording'

    scenario "A missing statement would be noticed"
    it_finds_nothing "Taking one statement out of the rule is reported, and a complete rule is not" checker_bites

    spec_summary
}

main "$@"
exit $?
