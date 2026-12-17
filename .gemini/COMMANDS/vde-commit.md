---
# @forge (Governance Sentinel)
name: vde-commit
description: "Verified git finalization under the UAP pre-flight gates: stages and cleans changes, then commits with a type: description message. Does not push without authorization."
---
# /vde-commit Command (UAP Edition)
<!-- @forge (Governance Sentinel) -->

> **Security (binding):** every action here is bound by [.gemini/RULES/security-preamble.md](../RULES/security-preamble.md). NO AID TO THE ENEMY: nothing public about unfixed weaknesses; when unsure, keep it private.

Verified Git Finalization following Phase 5 UAP mandates.

## Usage
/vde-commit <structured message>

## Pre-Flight Checks (MANDATORY)
1.  **Supervisor Gate**: `/vde-enforce` returned PASS.
2.  **Reviewer Gate**: not needed for a local commit; `/vde-review` must return APPROVED before the push (`.gemini/RULES/review.md`).
3.  **User Gate**: User explicitly approved the commit, or granted standing permission for that named work.
4.  **Test Gate**: Relevant tests pass for the changed scope.

## Execution Flow
1.  **Clean**: Remove the temporary files and diagnostic scripts this run created; they live outside the repository and the rule is in `.gemini/RULES/scratch.md`.
2.  **Stage**: Stage each changed file by name (`git add <file>`), then read `git status` for anything staged that this run created.
3.  **Commit**: Execute with mandatory `<type>: <description>` format.

## Post-Commit
- Update `.gemini/STATE/MEMORY.md`.
- **DO NOT PUSH** without authorization.