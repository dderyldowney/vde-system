#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The owner ordered (2026-12-29, #948) that every agent adds a refactoring pass to the code it generates: cleaner, easier for a
# person to read, and more efficient at its job, with no test weakened. The owner added (2026-12-30) that cleaner is not the whole
# aim: the code is elegant and immensely readable: an intermediate programmer reads it like a book, functions are black boxes
# whose names say what they do, and names make the code read as plain sentences. The rule must be in each file an agent loads: the
# instructions every agent reads, the testing rules, and the preamble that starts every code sub-agent prompt.
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -ga RULE_FRAGMENTS=( 'refactoring pass' 'more readable for a person' 'efficient' 'never weakens a test' 'elegant' 'intermediate programmer' 'black box' 'tell the story' )

# lacks_rule FILE: print each fragment the file does not hold; nothing when the file carries the whole rule.
lacks_rule() {
    local file="${ROOT}/$1" fragment
    [[ -f "${file}" ]] || { print -r -- "$1 is not a file"; return 0; }
    for fragment in "${RULE_FRAGMENTS[@]}"; do
        grep -qiF -- "${fragment}" "${file}" || print -r -- "$1 lacks '${fragment}'"
    done
}

main() {
    feature "Every agent adds a refactoring pass to the code it generates"

    scenario "The rule is in every file an agent loads"
    it_finds_nothing "The instructions every agent reads state the refactoring pass" lacks_rule .gemini/instructions.md
    it_finds_nothing "The testing rules state the refactoring pass" lacks_rule .gemini/RULES/testing.md
    it_finds_nothing "The preamble that starts every code sub-agent prompt states the refactoring pass" lacks_rule .gemini/RULES/testing-preamble.md

    spec_summary
}
main
exit $?
