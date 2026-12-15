---
# @forge (Governance Sentinel)
name: vde-enforce
description: "Runs the UAP Universal Supervisor audit on described work to verify Phase 0-5 lifecycle and TDD, DRY, and Swarm+MCP compliance; returns PASS or BLOCKED."
---
# /vde-enforce Command (UAP Edition)
<!-- @forge (Governance Sentinel) -->

> **Security (binding):** every action here is bound by [.gemini/RULES/security-preamble.md](../RULES/security-preamble.md). NO AID TO THE ENEMY: nothing public about unfixed weaknesses; when unsure, keep it private.

Universal Supervisor Pass. Verifies compliance with Phase 0-5 lifecycle and UAP mandates.

## Usage
/vde-enforce [description of work]

## What This Does
The Rule Enforcer (Supervisor) performs an automated audit of the 3 core rules:
1.  **Rule 1: TDD**: Checks for red state existence, minimal implementation, and fake test prohibition.
2.  **Rule 2: DRY**: Checks for duplicated logic or assertion patterns.
3.  **Rule 3: Swarm+MCP**: Verifies Phase 0 discovery, that a swarm was used only when a swarm is worth the helper's measured cost (a swarm that was not worth it is not a compliance point), and Pre-Edit Gate compliance.

## Execution
Main Agent spawns Rule Enforcer Agent with:
- description of work
- `git status --short`
- `git diff HEAD`

## Results
- **PASS**: Lifecycle proceeds.
- **BLOCKED**: STOP immediately. All violations MUST be fixed. No work can proceed until PASS is returned.