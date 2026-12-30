#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The owner ordered (2026-12-30, #976) that every agent traces a reported problem on a real run before choosing a fix: run the
# real command in the sandbox with stand-ins, read its output in order, find where the symptom sits, and only then decide.
# The policy section holds the whole rule; every file an agent loads points to it, and the preambles that start every
# sub-agent prompt carry the obligation, because sub-agents skip the startup reading.
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -ga WHOLE_RULE=( 'trace the reported problem' 'real command' 'sandbox' 'in order' 'symptom' 'announces itself' )
typeset -ga POINTER=( 'trace the reported problem' )
# The preambles and the testing rules also name the policy section, so each needs wording that appears once: the start of the
# obligation itself.
typeset -ga PREAMBLE_RULE=( "${WHOLE_RULE[@]}" 'reported problem first:' )
typeset -ga TESTING_RULE=( 'trace the reported problem' 'on a real run first' )

# lacks_fragments FILE FRAGMENT...: print each fragment the file does not hold; nothing when the file holds them all.
lacks_fragments() {
    local file="${ROOT}/$1" fragment
    shift
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    for fragment in "$@"; do
        grep -qiF -- "${fragment}" "${file}" || print -r -- "${file:t} lacks '${fragment}'"
    done
}

main() {
    feature "Every agent traces a reported problem on a real run before choosing a fix"

    scenario "The policy section holds the whole rule"
    it_finds_nothing "The testing policy states the trace-first rule" lacks_fragments docs/development/testing.md "${WHOLE_RULE[@]}"

    scenario "The rules and preambles every agent loads carry the obligation"
    it_finds_nothing "The testing rules state the trace-first rule" lacks_fragments .gemini/RULES/testing.md "${TESTING_RULE[@]}"
    it_finds_nothing "The testing preamble states the trace-first rule" lacks_fragments .gemini/RULES/testing-preamble.md "${PREAMBLE_RULE[@]}"
    it_finds_nothing "The security preamble states the trace-first rule" lacks_fragments .gemini/RULES/security-preamble.md "${PREAMBLE_RULE[@]}"

    scenario "The instructions every agent reads point to the rule"
    it_finds_nothing "The instructions state the trace-first rule" lacks_fragments .gemini/instructions.md "${POINTER[@]}"

    spec_summary
}
main
exit $?
