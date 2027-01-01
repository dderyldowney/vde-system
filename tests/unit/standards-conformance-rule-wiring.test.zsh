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
# They are checked with the exact capitals: a lowercase "must" is not a requirement under BCP 14 (RFC 8174).
typeset -ga CONFORMANCE_REQUIREMENTS=( 'A deviation MUST be written in the repository' 'personal circumstances MUST NOT appear in any document' 'MUST carry a conformance record for itself' 'Conformance MUST be recorded in the conformance matrix' 'MUST be labelled unverified' 'through the normal Strike steps' 'the four fields of item 3' 'requires it, naming that source' 'MUST explain to the owner, in plain words, what the standard requires and why it exists' 'MUST look for ways to conform to them' 'MUST change whatever the repository needs to align' )
# The rule's own conformance record (its "Basis" section) gives the status and explains the standard in plain words, as issue #1019 asks of the change that introduces the rule.
typeset -ga CONFORMANCE_RECORD_PARTS=( '- Status: met (2027-01-01). This rule file conforms to BCP 14' "- In plain words: BCP 14 is the IETF's rule" )
# What each reviewer file must direct: block a claim about the repository, a change or a component, and block one that leaves out a part of the record.
# Each starts with the words that come before it, so that "and do not BLOCK a claim ..." or "- Do not block a claim ..." does not pass.
typeset -g REVIEWER_BLOCK_DIRECTIVE='and BLOCK a claim that the repository, a change or a component conforms to a standard'
typeset -g REVIEW_BLOCK_DIRECTIVE='- Block a claim that the repository, a change or a component conforms to a standard'
typeset -g CLAIM_PARTS_DIRECTIVE='leaves out the standard, its version or its publisher'

# lacks_fragments FILE FRAGMENT...: print each fragment the file does not hold; nothing when the file holds them all.
lacks_fragments() { lacks_fragments_matching -qiF "$@"; }

# lacks_exact_fragments FILE FRAGMENT...: like lacks_fragments, but the capitals must match (a lowercase "must" does not count).
lacks_exact_fragments() { lacks_fragments_matching -qF "$@"; }

# lacks_fragments_matching GREP_FLAGS FILE FRAGMENT...: the one loop behind both; GREP_FLAGS says whether the capitals count.
lacks_fragments_matching() {
    local grep_flags="$1" file="${ROOT}/$2" fragment
    shift 2
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    for fragment in "$@"; do
        grep "${grep_flags}" -- "${fragment}" "${file}" || print -r -- "${file:t} lacks '${fragment}'"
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
    it_finds_nothing "The rule states each requirement as a MUST sentence" lacks_exact_fragments .gemini/RULES/standards-conformance.md "${CONFORMANCE_REQUIREMENTS[@]}"
    it_finds_nothing "The rule carries the key-word sentence of BCP 14 exactly" lacks_exact_fragments .gemini/RULES/standards-conformance.md "${KEYWORD_SENTENCE}"
    it_finds_nothing "The rule's own record states its status and explains BCP 14 in plain words" lacks_exact_fragments .gemini/RULES/standards-conformance.md "${CONFORMANCE_RECORD_PARTS[@]}"
    it_finds_nothing "The rule writes MUST in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md MUST
    it_finds_nothing "The rule writes MUST NOT in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md 'MUST NOT'
    it_finds_nothing "The rule writes SHOULD in capitals" lacks_capital_keyword .gemini/RULES/standards-conformance.md SHOULD

    scenario "The rule is in every place an agent loads"
    it_finds_nothing "The instructions every agent reads list the rule" lacks_rule_name .gemini/instructions.md standards-conformance.md
    it_finds_nothing "The agents file lists the rule" lacks_rule_name AGENTS.md standards-conformance.md
    it_finds_nothing "The preamble that starts every sub-agent prompt carries the rule" lacks_fragments .gemini/RULES/security-preamble.md "14. Standards conformance:" standards-conformance.md
    it_finds_nothing "The preamble that starts every code sub-agent prompt carries the rule" lacks_fragments .gemini/RULES/testing-preamble.md "17. Standards conformance:" standards-conformance.md

    scenario "The reviewer blocks a conformance claim whose source was not read or whose record is incomplete"
    it_finds_nothing "The reviewer procedure names the rule and blocks a claim about the repository, a change or a component with no source read or a missing version or publisher" lacks_exact_fragments .gemini/SKILLS/reviewer.md standards-conformance.md "no source read" "${REVIEWER_BLOCK_DIRECTIVE}" "${CLAIM_PARTS_DIRECTIVE}"
    it_finds_nothing "The review rules name the rule and block a claim about the repository, a change or a component with no source read or a missing version or publisher" lacks_exact_fragments .gemini/RULES/review.md standards-conformance.md "no source read" "${REVIEW_BLOCK_DIRECTIVE}" "${CLAIM_PARTS_DIRECTIVE}"

    spec_summary
}
main
exit $?
