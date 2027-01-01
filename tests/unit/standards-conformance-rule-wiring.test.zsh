#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The owner ordered (2027-01-01, #1019) that every agent keeps looking for ways to conform to the industry standards, reads the
# primary source of each standard it names and never writes one from memory. The rule is written once
# (.gemini/RULES/standards-conformance.md), in the key words of RFC 2119 as clarified by RFC 8174 (BCP 14), and it must be in each
# place an agent loads: the sub-agent preambles, the reading locations of both entry files, and the reviewer's own checklist, which
# blocks a conformance claim whose source was not read. The change that introduces the rule carries its own conformance record.
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"

typeset -g KEYWORD_SENTENCE='The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 [RFC2119] [RFC8174] when, and only when, they appear in all capitals, as shown here.'
typeset -ga CONFORMANCE_RULE_FRAGMENTS=( 'RFC 2119' 'RFC 8174' 'BCP 14' 'primary source' 'never from memory' 'conforms to' 'complies with' 'conformance record' 'documented deviation' 'personal circumstances' 'unverified' 'conformance matrix' )
# The requirement sentences themselves, so that removing one cannot hide behind a phrase the rule repeats elsewhere.
typeset -ga CONFORMANCE_REQUIREMENTS=( 'A deviation MUST be written in the repository' 'personal circumstances MUST NOT appear in any document' 'MUST carry a conformance record for itself' 'Conformance MUST be recorded in the conformance matrix' 'MUST be labelled unverified' )

# lacks_fragments FILE FRAGMENT...: print each fragment the file does not hold; nothing when the file holds them all.
lacks_fragments() {
    local file="${ROOT}/$1" fragment
    shift
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    for fragment in "$@"; do
        grep -qiF -- "${fragment}" "${file}" || print -r -- "${file:t} lacks '${fragment}'"
    done
}

# lacks_capital_keyword FILE KEYWORD: print a line when the file never writes KEYWORD in capitals, as a whole word.
lacks_capital_keyword() {
    local file="${ROOT}/$1"
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    grep -qE -- "(^|[^A-Za-z])$2([^A-Za-z]|\$)" "${file}" || print -r -- "${file:t} never writes '$2' in capitals"
}

# lacks_rule_name FILE NAME: print a line when the file does not name the rule file NAME.
lacks_rule_name() { lacks_fragments "$1" "$2"; }

main() {
    feature "Every agent conforms to the industry standards and shows the source it read"

    scenario "The rule is written once, in the key words of RFC 2119 and RFC 8174"
    it_finds_nothing "The rule holds every required statement" lacks_fragments .gemini/RULES/standards-conformance.md "${CONFORMANCE_RULE_FRAGMENTS[@]}"
    it_finds_nothing "The rule states each requirement as a MUST sentence" lacks_fragments .gemini/RULES/standards-conformance.md "${CONFORMANCE_REQUIREMENTS[@]}"
    it_finds_nothing "The rule carries the key-word sentence of BCP 14 exactly" lacks_fragments .gemini/RULES/standards-conformance.md "${KEYWORD_SENTENCE}"
    it_finds_nothing "The rule writes MUST in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md MUST
    it_finds_nothing "The rule writes MUST NOT in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md 'MUST NOT'
    it_finds_nothing "The rule writes SHOULD in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md SHOULD

    scenario "The rule is in every place an agent loads"
    it_finds_nothing "The instructions every agent reads list the rule" lacks_rule_name .gemini/instructions.md standards-conformance.md
    it_finds_nothing "The agents file lists the rule" lacks_rule_name AGENTS.md standards-conformance.md
    it_finds_nothing "The preamble that starts every sub-agent prompt carries the rule" lacks_fragments .gemini/RULES/security-preamble.md "14. Standards conformance:" standards-conformance.md
    it_finds_nothing "The preamble that starts every code sub-agent prompt carries the rule" lacks_fragments .gemini/RULES/testing-preamble.md "17. Standards conformance:" standards-conformance.md

    scenario "The reviewer blocks a conformance claim whose source was not read"
    it_finds_nothing "The reviewer procedure names the rule and blocks a claim with no source read" lacks_fragments .gemini/SKILLS/reviewer.md standards-conformance.md "no source read"
    it_finds_nothing "The review rules name the rule and block a claim with no source read" lacks_fragments .gemini/RULES/review.md standards-conformance.md "no source read"

    spec_summary
}
main
exit $?
