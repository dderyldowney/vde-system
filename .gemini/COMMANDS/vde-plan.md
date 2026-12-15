---
# @forge (Governance Sentinel)
name: vde-plan
description: "Plan a VDE feature or fix following the Phase 0-1 UAP mandates, starting with the Main Agent's own discovery. Use it to plan a feature or fix before implementation begins."
---
# /vde-plan Command (UAP Edition)
<!-- @forge (Governance Sentinel) -->

> **Security (binding):** every action here is bound by [.gemini/RULES/security-preamble.md](../RULES/security-preamble.md). NO AID TO THE ENEMY: nothing public about unfixed weaknesses; when unsure, keep it private.


Plan a VDE feature or fix following the Phase 0-1 UAP mandates.

## Usage
/vde-plan <description>

## Execution Flow

### Phase 0: Discovery (Direct by Default)
The Main Agent establishes ground truth itself. It uses a scout swarm only when the search is large enough to be worth the helper's measured cost, and reports that cost in the same turn:
- Scout Agent (or the Main Agent directly): Explore codebase for DRY reuse opportunities.
- Memory MCP: Query cross-session context.
- sequential-thinking MCP: Analyze requirements against docs/governance/vde-spec.md.

### Phase 1: Plan Construction
Using the Phase 0 findings, the Planner Agent designs a strategy that includes:
1.  **TDD Plan**: Explicit identification of failing test scenarios.
2.  **DRY Analysis**: List of existing functions to extend vs. new parameterized ones.
3.  **Swarm Config**: The Main Agent edits one file per step. An implementation swarm for Phase 2 is named only when each file's job is large enough to be worth the helper's measured cost; otherwise the plan says none. When the swarm runs, report the Phase 2 helper's actual measured token use to the User in the same turn.

## Exit Gate (MANDATORY)
**HARD STOP**: Present the plan and wait for explicit **User Approval** before proceeding to Phase 2 (Implementation).