#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: Mandate E reads the same in every file that states it (Signet #857).
#
# The rule in practice: the main agent edits one file per step; a swarm is used for multi-file work only when each
# file's job is large enough to be worth the helper's measured cost; the cost of every swarm is reported in the same
# turn. Measured 2026-12-04: six helpers for 2 to 4 line edits used 519,921 tokens. The old wording (a swarm is
# MANDATORY for more than one file) must be gone from every file that states the rule, because the enforcement skills
# read it and would block the practice.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset NEW="only when each file's job is large enough to be worth the helper's measured cost"
typeset -a RULE_FILES=(
    .gemini/instructions.md
    AGENTS.md
    .gemini/RULES/subagent_mcp_mandate.md
    .gemini/SKILLS/supervisor.md
    .gemini/SKILLS/rule-enforcer.md
    .gemini/SKILLS/planner.md
    .gemini/STATE/handoff.md
)
typeset f
for f in "${RULE_FILES[@]}"; do
    test_start "W1: ${f} states the rule in practice"
    if grep -q -F -- "${NEW}" "${ROOT}/${f}"; then test_pass "W1 ${f}"; else test_fail "W1 ${f}" "the sentence is missing: ${NEW}"; fi
done

# the old, unconditional wording: (file, phrase)
typeset -a OLD=(
    ".gemini/instructions.md|You MUST spawn a Swarm for multi-file tasks"
    "AGENTS.md|Spawn a coder sub-agent swarm. **DO NOT PROCEED DIRECTLY.**"
    "AGENTS.md|Does NOT write multi-file code UNLESS sub-agents are technically unavailable"
    ".gemini/RULES/subagent_mcp_mandate.md|MANDATORY swarm"
    ".gemini/RULES/subagent_mcp_mandate.md|Spawn implementation swarm"
    ".gemini/RULES/subagent_mcp_mandate.md|Spawn coder sub-agent swarm. Do NOT proceed directly."
    ".gemini/SKILLS/supervisor.md|MUST be delegated to a swarm by the Main Agent"
    ".gemini/SKILLS/rule-enforcer.md|MUST be delegated to a swarm by the Main Agent"
    ".gemini/STATE/handoff.md|should be one-file-per-agent swarms (Mandate E)"
)
typeset entry file phrase
for entry in "${OLD[@]}"; do
    file="${entry%%|*}"; phrase="${entry#*|}"
    test_start "W2: ${file} no longer says: ${phrase}"
    if grep -q -F -- "${phrase}" "${ROOT}/${file}"; then test_fail "W2 ${file}" "the old wording is still there: ${phrase}"; else test_pass "W2 ${file}"; fi
done

# The wider doctrine of the same file (Core Mandate, MCP priority, the pre-task checklist and the phase workflow) says what is
# done in practice: the main agent works directly by default; helpers and MCP services are used where they are worth their cost.
typeset DOC=.gemini/RULES/subagent_mcp_mandate.md
test_start "W4: ${DOC} says helpers and MCP services are used where they are worth their cost"
if grep -q -F -- "Use sub-agents and MCP services where they are worth their cost" "${ROOT}/${DOC}"; then test_pass "W4"; else test_fail "W4" "the Core Mandate sentence is missing"; fi
typeset -a OLD_DOCTRINE=(
    "ALL work MUST use sub-agents"
    "Single-agent direct execution is forbidden"
    "never does the work"
    "ALWAYS first choice"
    "MCP services are ALWAYS preferred"
    "sub-agents MUST be spawned before any direct tool use begins"
    "Spawn scout swarm"
    "Each phase MUST begin with"
    "Main agent doing research"
    "Single-agent test runs"
)
for phrase in "${OLD_DOCTRINE[@]}"; do
    test_start "W5: ${DOC} no longer says: ${phrase}"
    if grep -q -F -- "${phrase}" "${ROOT}/${DOC}"; then test_fail "W5 ${phrase}" "the old doctrine is still there"; else test_pass "W5 ${phrase}"; fi
done

# the term the state-file suite pins must survive in the handoff
test_start "W3: handoff.md still names Mandate E (tests/unit/agent-state-files.test.zsh pins it)"
if grep -q -F -- "Mandate E" "${ROOT}/.gemini/STATE/handoff.md"; then test_pass "W3"; else test_fail "W3" "Mandate E is no longer named in handoff.md"; fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
