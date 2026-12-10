#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the terminology rule (owner's standing order, 2026-12-10): agents write plain words, never the mythos
# vocabulary, and use three formal terms for the three tag words: armor = Toolset, forge = Governance, shared-law = Shared.
# The rule is stated in one rule file and reaches every agent through the files that all of them read. The engine (the rule
# files and the Contract in .gemini/instructions.md) stays bound by the mythos; what the engine outputs (commit messages, code
# comments, pull requests, replies, Project text) uses professional industry wording.
#
# Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
#   T0  .gemini/RULES/terminology.md exists and carries every required statement.
#   T1  .gemini/RULES/security-preamble.md (every sub-agent prompt begins with it) carries the rule and names the rule file.
#   T2  .gemini/instructions.md, AGENTS.md and CLAUDE.md (the files every agent reads) point at the rule file.
#   T3  .gemini/instructions.md says the engine stays bound by the mythos and its output uses industry wording.
#   T4  negative controls on in-memory texts: a removed statement is reported, a complete sample is not flagged, and the
#       substitution really changed the text.
#
# Read-only: it reads the listed files and never writes.

typeset -g ROOT="" RULE_FILE='.gemini/RULES/terminology.md'
typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''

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

main() {
    if [[ -z "${VDE_ROOT_DIR:-}" ]]; then
        export VDE_ROOT_DIR="${_VDE_SELF:h:h:h}"
    fi
    ROOT="${VDE_ROOT_DIR}"
    if [[ -t 1 ]]; then
        GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
    fi

    expect_frags "T0 the rule file exists and states the rule" "${RULE_FILE}" "${RULE_FRAGS[@]}"
    expect_frags "T1 the security preamble (read by every sub-agent) carries the rule" .gemini/RULES/security-preamble.md \
        'terminology.md' 'Toolset' 'Governance' 'Shared' 'professional industry wording' 'nothing is renamed'
    expect_frags "T2a .gemini/instructions.md points at the rule file" .gemini/instructions.md 'terminology.md' 'Terminology'
    expect_frags "T2b AGENTS.md points at the rule file" AGENTS.md 'terminology.md' 'Terminology'
    expect_frags "T2c CLAUDE.md points at the rule file" CLAUDE.md 'terminology.md' 'TERMINOLOGY'
    expect_frags "T3 .gemini/instructions.md says the engine stays bound and its output uses industry wording" .gemini/instructions.md \
        'stays bound' 'industry wording'

    # T4: the checker bites
    test_start "T4 controls: a removed statement is reported and a complete sample is clean"
    local sample="${(j: :)RULE_FRAGS}" broken
    broken="${sample/stays bound/}"
    if [[ "${broken}" == "${sample}" ]]; then test_fail "T4" "the substitution changed nothing (vacuous control)"
    elif [[ -n "$(missing_frags "${sample}" "${RULE_FRAGS[@]}")" ]]; then test_fail "T4" "a complete sample was flagged"
    elif [[ "$(missing_frags "${broken}" "${RULE_FRAGS[@]}")" != 'stays bound' ]]; then test_fail "T4" "the removed statement was not the one reported"
    else test_pass "T4"; fi

    print -r -- "terminology-wiring: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
