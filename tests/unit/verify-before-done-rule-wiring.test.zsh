#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The owner ordered (2027-01-01, #1012) that every agent verifies its actions before it says a change is done: a passing test
# and an empty temporary folder are not enough, because a running process or an open socket is not a file. The rule is written
# once (.gemini/RULES/verify-before-done.md) and must be in each place an agent loads: the sub-agent preamble, the reading
# locations of both entry files, and the reviewer's own checklist, which must also block a change that hides tool errors
# (.gemini/RULES/tool-errors.md). The cleanliness rule also keeps two standing orders: records kept for the life of the project
# are never deleted, and agent memory holds the current truth only.
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"

typeset -ga VERIFY_RULE_FRAGMENTS=( 'before-list' 'ssh-agents' 'open unix sockets' 'lsof -U' 'docker ps -a' 'trailing slash' 'Windows (through WSL2), Linux and macOS' 'vde-wider-checks.zsh' 'what each check showed' "caller's own socket" 'wherever you can; where the platforms truly differ (security most of all)' )
# Review findings on #1016, each proved on a real run first: `ss -xl` misses a connected socket, a caller's socket variable does
# not stop ensure_ssh_agent outside lib/vde-actions, a retry of an interrupted task takes a new before-list that counts the
# orphan as baseline, and a concurrent edit changes the tree between the suite and the wider checks.
typeset -ga SWEEP_FIXES=( 'ss -xa' 'ensure_ssh_agent' 'kills the agent it started' 'that was interrupted and is run again' 'cksum' )
typeset -g PLATFORMS='Windows (through WSL2), Linux and macOS'
typeset -g DIFFER='wherever you can; where the platforms truly differ (security most of all)'
typeset -ga CLEANLINESS_FRAGMENTS=( 'memory-backup' 'permanent and read-only' 'current truth only' 'superseded' 'change it with an exact-text replace' )

# lacks_fragments FILE FRAGMENT...: print each fragment the file does not hold; nothing when the file holds them all.
lacks_fragments() {
    local file="${ROOT}/$1" fragment
    shift
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    for fragment in "$@"; do
        grep -qiF -- "${fragment}" "${file}" || print -r -- "${file:t} lacks '${fragment}'"
    done
}

# lacks_rule_name FILE NAME: print a line when the file does not name the rule file NAME.
lacks_rule_name() { lacks_fragments "$1" "$2"; }

main() {
    feature "Every agent verifies its actions before it says a change is done"

    scenario "The rule is written once and states what to check"
    it_finds_nothing "The verify-before-done rule holds every required statement" lacks_fragments .gemini/RULES/verify-before-done.md "${VERIFY_RULE_FRAGMENTS[@]}"

    scenario "The rule is in every place an agent loads"
    it_finds_nothing "The preamble that starts every code sub-agent prompt names the rule" lacks_fragments .gemini/RULES/testing-preamble.md verify-before-done.md "15. Verify before done:"
    it_finds_nothing "The instructions every agent reads list the rule" lacks_rule_name .gemini/instructions.md verify-before-done.md
    it_finds_nothing "The agents file lists the rule" lacks_rule_name AGENTS.md verify-before-done.md

    it_finds_nothing "The rule lists every sweep and verification detail proved on a real run" lacks_fragments .gemini/RULES/verify-before-done.md "${SWEEP_FIXES[@]}"

    scenario "Sub-agents that do not write code also verify before they say done"
    it_finds_nothing "The preamble that starts every sub-agent prompt, code or not, carries the rule" lacks_fragments .gemini/RULES/security-preamble.md "13. Verify before done:" verify-before-done.md

    scenario "Every agent knows VDE supports Windows, Linux and macOS"
    it_finds_nothing "The preamble that starts every code sub-agent prompt states the platforms" lacks_fragments .gemini/RULES/testing-preamble.md "${PLATFORMS}" "${DIFFER}"
    it_finds_nothing "The preamble that starts every sub-agent prompt, code or not, states the platforms" lacks_fragments .gemini/RULES/security-preamble.md "${PLATFORMS}" "${DIFFER}"
    it_finds_nothing "The instructions every agent reads state the platforms" lacks_fragments .gemini/instructions.md "${PLATFORMS}" "${DIFFER}"
    it_finds_nothing "The agents file states the platforms" lacks_fragments AGENTS.md "${PLATFORMS}" "${DIFFER}"

    scenario "The reviewer blocks a change that hides tool errors or skips the verification"
    it_finds_nothing "The reviewer procedure names the tool-errors rule" lacks_rule_name .gemini/SKILLS/reviewer.md tool-errors.md
    it_finds_nothing "The reviewer procedure names the verify-before-done rule" lacks_rule_name .gemini/SKILLS/reviewer.md verify-before-done.md
    it_finds_nothing "The review rules name the tool-errors rule" lacks_rule_name .gemini/RULES/review.md tool-errors.md
    it_finds_nothing "The review rules name the verify-before-done rule" lacks_rule_name .gemini/RULES/review.md verify-before-done.md
    it_finds_nothing "The reviewer procedure blocks evidence that omits the change's own suite result" lacks_fragments .gemini/SKILLS/reviewer.md "own suite result"
    it_finds_nothing "The review rules block evidence that omits the change's own suite result" lacks_fragments .gemini/RULES/review.md "own suite result"

    scenario "The cleanliness rule keeps the standing orders for kept backups and for agent memory"
    it_finds_nothing "The cleanliness rule states both standing orders" lacks_fragments .gemini/RULES/scratch.md "${CLEANLINESS_FRAGMENTS[@]}"

    spec_summary
}
main
exit $?
