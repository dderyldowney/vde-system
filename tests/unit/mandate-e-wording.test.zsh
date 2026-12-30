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
    .gemini/RULES/workflow.md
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
    ".gemini/RULES/workflow.md|YES = STOP, spawn coder sub-agent swarm"
    ".gemini/RULES/workflow.md|spawn coder sub-agent swarm BEFORE direct edits"
    ".gemini/COMMANDS/vde-debug.md|using a parallel swarm"
    ".gemini/COMMANDS/vde-debug.md|with a parallel swarm"
    ".gemini/COMMANDS/vde-plan.md|discovery scout swarm"
    ".gemini/COMMANDS/vde-debug.md|Debug Swarm (spawn simultaneously)"
    ".gemini/COMMANDS/vde-spec.md|Compliance Swarm (spawn simultaneously per spec section)"
    ".gemini/COMMANDS/vde-test.md|Execute (Swarm"
    ".gemini/COMMANDS/vde-new-vm.md|Template Discovery (Swarm"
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

# The rest of the doctrine that the review of PR 859 found still saying the old thing (Signet #857): the main agent edits one
# file per step, MCP is used where it supplies something local tools lack (a local tool used directly is never a
# violation), Git, GitHub and Docker commands run through their own command lines, and the phase-end re-audit and the
# Phase 0 discovery are run by the main agent unless a helper is worth its measured cost.
# (file|phrase) pairs that must be GONE:
typeset -a OLD_REST=(
    "AGENTS.md|The Main Agent MUST NOT write implementation code if it spans >1 file"
    "AGENTS.md|Main Agent is Orchestrator ONLY"
    "AGENTS.md|conclude with a supervised re-audit swarm"
    "AGENTS.md|Always prefer MCP services"
    "AGENTS.md|All operations must go through"
    "AGENTS.md|Spawn \`scout\` and \`security-auditor\` agents"
    "AGENTS.md|Swarms must be launched simultaneously"
    ".gemini/RULES/tools_mcp.md|before local tools"
    ".gemini/RULES/tools_mcp.md|PRIMARY - Use First"
    ".gemini/RULES/tools_mcp.md|ALWAYS use first"
    ".gemini/SKILLS/supervisor.md|MCP services MUST be tried before local or internal tools"
    ".gemini/SKILLS/supervisor.md|gather context via MCP first"
    ".gemini/SKILLS/rule-enforcer.md|MCP services MUST be tried before local or internal tools"
    ".gemini/SKILLS/rule-enforcer.md|gather context via MCP first"
    ".gemini/COMMANDS/vde-plan.md|The Main Agent MUST spawn a scout swarm"
    ".gemini/RULES/subagent_mcp_mandate.md|before it did anything"
    ".gemini/SKILLS/planner.md|tokens to start"
    ".gemini/STATE/handoff.md|a few thousand tokens done directly (measured"
)
for entry in "${OLD_REST[@]}"; do
    file="${entry%%|*}"; phrase="${entry#*|}"
    test_start "W6: ${file} no longer says: ${phrase}"
    if grep -q -F -- "${phrase}" "${ROOT}/${file}"; then test_fail "W6 ${file}" "the old wording is still there: ${phrase}"; else test_pass "W6 ${file}"; fi
done

# (file|phrase) pairs that must be PRESENT:
typeset -a NEW_REST=(
    "AGENTS.md|Main Agent edits one file per step"
    "AGENTS.md|Phase-End Re-Audit (Procedure B)"
    "AGENTS.md|Using a local tool is never a violation"
    "AGENTS.md|Git, GitHub (\`gh\`) and Docker commands are run through their own command lines"
    "AGENTS.md|The Main Agent maps dependencies and security posture itself"
    ".gemini/RULES/tools_mcp.md|where they supply facts or a capability that local tools lack"
    ".gemini/SKILLS/supervisor.md|a local tool used directly is not a violation"
    ".gemini/SKILLS/rule-enforcer.md|a local tool used directly is not a violation"
    ".gemini/COMMANDS/vde-plan.md|only when each file's job is large enough to be worth the helper's measured cost"
    ".gemini/SKILLS/planner.md|SWARM CONFIG: <none"
    ".gemini/SKILLS/planner.md|report the Phase 2 helper's actual measured token use to the User in the same turn"
    ".gemini/COMMANDS/vde-plan.md|report the Phase 2 helper's actual measured token use to the User in the same turn"
    ".gemini/RULES/subagent_mcp_mandate.md|has not been measured"
    ".gemini/STATE/handoff.md|the direct cost is an estimate, not a measurement"
    ".gemini/COMMANDS/vde-debug.md|worth the helper's measured cost"
    ".gemini/COMMANDS/vde-spec.md|worth the helper's measured cost"
    ".gemini/COMMANDS/vde-test.md|worth the helper's measured cost"
    ".gemini/COMMANDS/vde-new-vm.md|worth the helper's measured cost"
)
for entry in "${NEW_REST[@]}"; do
    file="${entry%%|*}"; phrase="${entry#*|}"
    test_start "W7: ${file} says: ${phrase}"
    if grep -q -F -- "${phrase}" "${ROOT}/${file}"; then test_pass "W7 ${file}"; else test_fail "W7 ${file}" "the sentence is missing: ${phrase}"; fi
done

# Every file that states the rule keeps all its clauses, not only the one sentence W1 pins: the one-file-per-step
# clause everywhere, and the cost-reporting clause (a swarm's measured tokens go to the User in the same turn) wherever
# the file gives the rule in full.
typeset -a STEP_FILES=(.gemini/instructions.md AGENTS.md .gemini/RULES/subagent_mcp_mandate.md .gemini/SKILLS/supervisor.md .gemini/SKILLS/rule-enforcer.md .gemini/SKILLS/planner.md .gemini/STATE/handoff.md .gemini/RULES/workflow.md)
for f in "${STEP_FILES[@]}"; do
    test_start "W8: ${f} keeps the one-file-per-step clause"
    if grep -q -i -F -- "one file per step" "${ROOT}/${f}"; then test_pass "W8 ${f}"; else test_fail "W8 ${f}" "the one-file-per-step clause is missing"; fi
done
typeset -a COST_FILES=(.gemini/instructions.md AGENTS.md .gemini/RULES/subagent_mcp_mandate.md .gemini/SKILLS/supervisor.md .gemini/SKILLS/rule-enforcer.md .gemini/STATE/handoff.md .gemini/RULES/workflow.md)
for f in "${COST_FILES[@]}"; do
    test_start "W9: ${f} keeps the cost-reporting clause"
    if grep -q -F -- "same turn" "${ROOT}/${f}"; then test_pass "W9 ${f}"; else test_fail "W9 ${f}" "the same-turn cost-reporting clause is missing"; fi
done

# the term the state-file suite pins must survive in the handoff
test_start "W3: handoff.md still names Mandate E (tests/unit/agent-state-files.test.zsh pins it)"
if grep -q -F -- "Mandate E" "${ROOT}/.gemini/STATE/handoff.md"; then test_pass "W3"; else test_fail "W3" "Mandate E is no longer named in handoff.md"; fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
