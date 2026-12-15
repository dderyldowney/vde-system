# DEVELOPMENT WORKFLOW PHASES
<!-- @forge (Governance Sentinel) -->

## Pre-Edit Gate (MANDATORY — applies to ALL phases)

Before EVERY direct Edit, Write, or Bash call that modifies files:
1. STATE: "I am about to make [N] direct edit(s) to [files]."
2. COUNT: Is N > 1? → MAIN AGENT: edit one file per step (name it, edit it, then the next); use a swarm only when each file's job is large enough to be worth the helper's measured cost, and report that cost to the User in the same turn. SUB-AGENT: YES = STOP, report back "This task requires >1 file edit. Split into a swarm or re-assign." NO = proceed directly.
3. AFTER: Run `/vde-enforce` to verify compliance.

This gate applies to ALL agents in ALL phases. Skipping the gate is a Rule 3 violation.

## Phase 1: Plan Mode
Entry: User requests implementation | Action: Use `EnterPlanMode`, analyze with sequential-thinking, generate step-by-step plan | Exit Gate: HARD STOP for explicit user approval | Violation Protocol: Proceeding without approval → STOP immediately, return to Plan Mode
## Phase 2: Code Mode
Entry: Plan approved | Action: Switch to Code Mode. Implement strictly in sequence | Edit Gate: the main agent edits one file per step and never applies several files in a single batch. | Constraint: No unauthorized refactoring or optimizations | Violation Protocol: Changes beyond approved plan → Return to Phase 1, get approval for revised plan
## Phase 3: Audit
Entry: Code changes complete (Phase 2) | Action: Run `/vde-enforce` on all changes | Loop: If it fails, fix and re-run until PASS | Constraint: No git actions allowed during this phase | Exit Gate: `/vde-enforce` returns PASS (zero violations) | Violation Protocol: Git actions during audit → STOP immediately
## Phase 4: Code Review
Entry: `/vde-enforce` PASS (Phase 3) | Action: Run `code-reviewer` agent on unstaged changes (use `/vde-review` for full VDE-aware review) | Exit Gate: Requires BOTH `code-reviewer` approval and user approval | Violation Protocol: Proceeding without both approvals → STOP immediately
## Phase 5: Git Hygiene
Entry: Code-reviewer approval AND user approval (Phase 4) | Action: Verify tests, verify `/vde-enforce` PASS, verify reviewer | Commit: Use `/vde-commit` for a verified commit | **Push: DO NOT push to origin unless User explicitly authorizes** | Exit Gate: Changes committed to repository | Violation Protocol: Skipping verification steps → STOP immediately
Project: the item stays in the owner's private Project through the PR (Waiting on = You at the approval halt, Done at the merge; if an update fails, retry it before any other work); only the main agent records it (`.gemini/RULES/project-isolation.md`).

## Branch workspace (binding)
Every Strike branch gets its own git worktree, so a push gate on one branch never blocks work on another and the main checkout stays free.
- **Create:** `git worktree add -b <type>/<slug> <root>/<slug> develop`, where `<root>` is one per-session scratch root made with `mktemp -d /tmp/vde-XXXXXX` (outside the repository; `.gemini/RULES/scratch.md`) and each Strike gets its own directory under it, named by its slug (two Strikes cannot share one path). Not `git checkout -b` in the main checkout.
- **Push:** from the branch's own worktree (its own hook runs there). Run one gate at a time: two gates at once break the Proof of Life because they share the `vde-python` Spoke. Work in the other worktrees while a gate runs.
- **Track:** `wo branches` lists every worktree and local branch with its head, clean or dirty and pushed or not (local only, as of the last git fetch). Read it before saying a branch is pushed.
- **Finish:** after the merge, `git worktree remove <root>/<slug>`, when the session's last worktree is gone `rmdir <root>` (it fails while anything is left in it, which is the check), and delete the branch (`git branch -D`, and on the remote `gh api -X DELETE repos/dderyldowney/vde-system/git/refs/heads/<branch>` when `--delete-branch` could not). Remove the worktree before the documented merge command runs (it deletes the branch), or the local delete fails and the remote delete is skipped. Commits are safe in the main repository either way; uncommitted edits exist only in the worktree directory.
- **Before every commit:** run `bin/vde-run-touched-suites.zsh --run`. It runs every unit suite that names a file the change touches (a rule file or an entry point is pinned by suites that live elsewhere), each with its own scratch HOME and TMPDIR. Read every FAIL before committing. It costs about a minute; the push gate finds the same failure after 10 to 15 minutes.
