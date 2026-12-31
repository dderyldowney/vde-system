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
typeset -g POLICY_HEADING='### Trace the reported problem first (binding)'
# What the policy section must hold. 'credential': a trace is shared only after credentials and personal details are removed.
# 'private ledger' and 'private fork': the trace of a suspected vulnerability is recorded where the security process keeps
# private evidence, and the public text carries only the item number (NO AID TO THE ENEMY). 'unverified': a
# trace a stand-in cannot make is labelled so. 'env PATH=': the sandbox sets its own PATH, so the shim's PATH is set inside it.
typeset -ga WHOLE_RULE=( 'trace the reported problem' 'real command' 'sandbox' 'in order' 'symptom' 'announces itself'
    'verbatim' '[REDACTED]' 'credential' 'is the exception: it is never put in an issue' 'private ledger' 'private fork' 'item number'
    'unverified' 'env PATH=' )
typeset -ga POINTER=( 'trace the reported problem' )
# The preambles start every sub-agent prompt. Their item for this rule must carry the obligation, the privacy limits and the
# unverified label in the item itself, because the item is all a sub-agent reads of it.
typeset -g PREAMBLE_ITEM_START='Trace the reported problem first:'
typeset -ga PREAMBLE_RULE=( 'trace the reported problem' 'real command' 'sandbox' 'in order' 'symptom' 'announces itself'
    'verbatim' '[REDACTED]' 'credential' 'stays private' 'private ledger' 'item number' 'unverified' )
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

# The text of a section: its heading line up to the next heading of the same level. Nothing when the heading is not there.
section_text() {
    awk -v heading="$2" '$0 == heading { keep = 1; print; next } keep && /^### / { exit } keep { print }' "${ROOT}/$1"
}

# The line that holds the given text: the first line of the file that has it.
item_text() {
    awk -v start="$2" 'index($0, start) { print; exit }' "${ROOT}/$1"
}

# lacks_in_text LABEL TEXT FRAGMENT...: print each fragment the text does not hold (case ignored); a label with no text says so.
lacks_in_text() {
    local label="$1" text="$2" fragment
    shift 2
    [[ -n "${text}" ]] || { print -r -- "${label} was not found"; return 0; }
    for fragment in "$@"; do
        [[ "${(L)text}" == *"${(L)fragment}"* ]] || print -r -- "${label} lacks '${fragment}'"
    done
}

lacks_in_section() { lacks_in_text "the section '${2}' of ${1:t}" "$(section_text "$1" "$2")" "${@:3}"; }
lacks_in_item() { lacks_in_text "the item '${2}' of ${1:t}" "$(item_text "$1" "$2")" "${@:3}"; }

main() {
    feature "Every agent traces a reported problem on a real run before choosing a fix"

    scenario "The policy section holds the whole rule"
    it_finds_nothing "The testing policy section states the whole trace-first rule" lacks_in_section docs/development/testing.md "${POLICY_HEADING}" "${WHOLE_RULE[@]}"

    scenario "The rules and preambles every agent loads carry the obligation"
    it_finds_nothing "The testing rules state the trace-first rule" lacks_fragments .gemini/RULES/testing.md "${TESTING_RULE[@]}"
    it_finds_nothing "The testing preamble item states the rule, with its privacy limits" lacks_in_item .gemini/RULES/testing-preamble.md "${PREAMBLE_ITEM_START}" "${PREAMBLE_RULE[@]}"
    it_finds_nothing "The security preamble item states the rule, with its privacy limits" lacks_in_item .gemini/RULES/security-preamble.md "${PREAMBLE_ITEM_START}" "${PREAMBLE_RULE[@]}"

    scenario "The instructions every agent reads point to the rule"
    it_finds_nothing "The instructions state the trace-first rule" lacks_fragments .gemini/instructions.md "${POINTER[@]}"

    spec_summary
}
main
exit $?
