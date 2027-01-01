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
Entry: `/vde-enforce` PASS (Phase 3) | Action: Run the reviewer on unstaged changes (`/vde-review` for the full VDE-aware review, or the `/code-review` skill) | Exit Gate: Requires BOTH reviewer approval and user approval | Violation Protocol: Proceeding without both approvals → STOP immediately
## Phase 5: Git Hygiene
Entry: Reviewer approval AND user approval (Phase 4) | Action: Verify tests, verify `/vde-enforce` PASS, verify reviewer | Commit: Use `/vde-commit` for a verified commit | **Push: DO NOT push to origin unless User explicitly authorizes** | Exit Gate: Changes committed to repository | Violation Protocol: Skipping verification steps → STOP immediately
Project: the item stays in the owner's private Project through the PR (Waiting on = You at the approval halt, Done at the merge; if an update fails, retry it before any other work); only the main agent records it (`.gemini/RULES/project-isolation.md`).

## Branch workspace (binding)
Every Strike branch gets its own git worktree, so a push gate on one branch never blocks work on another and the main checkout stays free.
- **Create:** `git worktree add -b <type>/<slug> <root>/<slug> develop`, where `<root>` is one per-session scratch root made with `mktemp -d /tmp/vde-XXXXXX` (outside the repository; `.gemini/RULES/scratch.md`) and each Strike gets its own directory under it, named by its slug (two Strikes cannot share one path). Not `git checkout -b` in the main checkout.
- **Push:** from the branch's own worktree (its own hook runs there). Run one gate at a time: two gates at once break the Proof of Life because they share the `vde-python` Spoke. Work in the other worktrees while a gate runs.
- **Track:** `wo branches` lists every worktree and local branch with its head, clean or dirty and pushed or not (local only, as of the last git fetch). Read it before saying a branch is pushed.
- **Finish:** run `zsh bin/vde-worktree-finish.zsh <root>/<slug>`: it removes the worktree (it refuses one that holds work that would be lost: uncommitted changes, edits git hides, or ignored files other than `.cache` and `.docker-state`, unless `--discard-ignored`) and then `<root>` when nothing else is left in it, and names what is left when something is (exit 3). Then delete the branch (`git branch -D`, and on the remote `gh api -X DELETE repos/dderyldowney/vde-system/git/refs/heads/<branch>` when `--delete-branch` could not). Run the finish tool before the documented merge command runs (the merge deletes the branch), or the local delete fails and the remote delete is skipped. Commits are safe in the main repository either way; uncommitted edits exist only in the worktree directory.
- **Before every commit:** run `bin/vde-run-touched-suites.zsh --run`. It runs every unit suite that names a file the change touches (a rule file or an entry point is pinned by suites that live elsewhere), each with its own scratch HOME and TMPDIR. Read every FAIL before committing. It costs about a minute; the push gate finds the same failure after 10 to 15 minutes.


## Merge protocol (binding)
Every agent merges a pull request this way. These steps are for a pull request whose head branch is in this repository; for one from a fork, read its head repository with `gh pr view N --json headRepository,isCrossRepository` and check and delete the branch there, never in this repository. The documented merge command itself is in `CLAUDE.md` step 6.
1. **The halt.** Set Waiting on to You before the halt (`wo set pr N waiting You` for a pull request; `wo set N waiting You` for an issue), then stop. Present three things: the State (head sha, checks, unresolved review threads, mergeable), What it changes (files, the issue it refs or closes, the review outcome, anything not reviewed), and the exact sentence to approve.
2. **The approval.** It is exactly `approve merging #N at head <sha8>`: the pull request number and the first 8 characters of its head. A bare "merge", "go ahead" or "yes" is not it: ask again. It covers that pull request at that head only; a push moves the head and voids it.
3. **Before the merge.** Re-read the live state: the head, the required checks, the unresolved threads and the mergeability. Hold while any check is pending or has failed (GitHub stops a merge only for a required check, so a failed check that is not required is stopped by you) or mergeability is UNKNOWN. The approved head is on the remote: check it with `git ls-remote --heads origin <branch>`, never by what a background task said.
4. **The command.** Finish the branch's worktree first with `zsh bin/vde-worktree-finish.zsh <worktree>` (the merge deletes the branch). Run the merge from a zsh script file that sets `SHA`, `SUBJECT` and `BODY` as shell variables (the title is untrusted input: read it at run time inside the script, for example `SUBJECT="Merge pull request #N: $(gh pr view N --json title --jq .title)"`, and never write a title into the script text; and a long quoted command given directly has been refused by the permission guards (observed)); the script reads the live head and stops if it is not the approved one. This adds to the command in `CLAUDE.md` step 6; it does not replace it.
5. **After the merge.** `wo set pr N status Done` (it also marks Done every mapped issue the merge closed: the workflow `close-linked-issues.yml` closes each issue named after a closing keyword (close, closes, closed, fix, fixes, fixed, resolve, resolves, resolved) as a plain `#N` of this repository in the body of a pull request merged into `develop`, and the Project then marks it Done by itself; a promotion PR into `main` or `stable` closes none, and an `owner/repo#N` reference is not read, so close those by hand; run this after the workflow's run has finished (`gh run list --workflow close-linked-issues.yml --limit 1`); `wo reconcile` does the same step alone, and a difference in the Project is never fixed by hand), then `wo verify` (it must show 0 differences; if the update fails, retry it before any other work), fast-forward the main checkout's `develop`, confirm the local and remote branches are gone and that the issue is in the state you expect, and remove the session scratch root.

## Pull request evidence (binding)
- Fill the template's sections in plain words. RED and GREEN appear as whole words, and at least one closed fenced block holds the literal output (a collapsed `<details>` block is fine). Redact any credential or personal data in the literal output (write [REDACTED] in its place) and say that you did. Check the body before you create or edit the pull request: run `bin/vde-check-pr-evidence.zsh` with `VDE_PR_BODY`, `VDE_PR_AUTHOR`, `VDE_PR_HEAD_REF`, `VDE_PR_HEAD_REPO` and `VDE_PR_BASE_REPO` set.
- A refactor that must not change behaviour has no failing run. It shows a passing characterization run of the unchanged behaviour before the change and again after it (Fowler, Refactoring), and it states the structural change; never present a made-up failing run as evidence. In the pull request write `RED: not applicable (refactor)` so the evidence check still finds the word, and paste the characterization runs as the literal output. Owner's ruling, 2026-12-15.
- Be honest about what the gate, CI and the reviewer found, and about anything that was not reviewed; label what you did not check unverified. After a review round, refresh the counts (files, checks, threads, passing and failing runs) and add the new RED and GREEN. Editing the body re-runs `pr-evidence`.

## Review bot findings (binding)
- A finding is a report, not a fact: prove each finding before you fix it (read the code, run it, see it fail). Fix the real ones test-first. Decline the others with the evidence in the reply, and open the rule a finding cites before you decline it.
- Read every review for anything non-public before you reply (`.gemini/RULES/security.md`).
- Reply and resolve a thread for a fixed finding only after the remote head shows the fix, and name the commit in the reply. A finding you proved false is declined with the evidence in the reply and its thread is resolved too; there is no commit to name. Resolve with GraphQL (it has no REST form). The bot's automatic notes under your replies are not findings. After each push, read the review of the new head.

## Tests that must fail for the right reason (binding)
- A RED run counts only when it fails for the right reason: read each FAIL line. An error prints no PASS or FAIL, so a crash can look like a clean run. Run a suite that sets read-only `VDE_*` variables in a fresh zsh, reset state before the GREEN run, and show that a pin bites by mutating the fix and watching the suite fail.
- In a zsh test, a backtick inside double quotes runs a command and leaves an empty phrase, and `grep -F ''` matches everything: escape the backtick or use single quotes, and check that no phrase is empty.
- Mutation catalogues: a survivor is a finding about the test. `FIND` is a unique single line. A stale mutant is re-aimed at the new line, never dropped. The judge suite must not require a file that git does not track. A guard line that no test can exercise (a hermeticity line, for example) has no mutant: say so in the pull request instead of faking one. A new catalogue is added to the CI matrix.

## Waiting (binding)
- Wait on CI, a push gate, a deploy or any other pending state with a background zsh script, never by running a status command turn after turn. Start it as a background command with a timeout longer than the wait (the 10-minute cap is for foreground commands), so the harness wakes the session when it exits: no model turn is spent while it waits (observed on #931 and #932; the token figure itself is not measured).
- The script runs `zmodload zsh/zselect` first and stops with a message if that fails, then polls (`gh pr checks N`, or the gate's log) with `zselect -t` (never `sleep`; when its timer expires it returns 1, so a timeout returns 1 and is normal, not a failure). It exits only when the check list for the current head is not empty and nothing is pending and, for a pull request, `mergeable` is no longer UNKNOWN (GitHub computes it lazily). It prints only the final counts, the checks that did not pass, and `mergeable` and `mergeStateStatus`.
- Say once that the watcher is running, then stop. A check that fails ends the wait: report it, do not retry it silently.

## Gates and commits
- To fix a mistake, amend a commit that is not pushed rather than add a repair commit, so no pushed commit fails the gate. Never commit on a branch while its push is in the gate.
- The gate can refuse for a suite the touched tool did not name. Before every commit also run the audit (`bin/vde-enforce-uap.zsh`), the suites that name a sibling of the changed file, and, for a workflow change, `actionlint` (it lives in `~/go/bin`, which must be on `PATH`) and `bin/vde-lint-yaml.zsh`.
- When you touch a zsh script, convert it to a `main()` entry point in the same pull request: heredocs and multi-line strings go at the top, the PASS lines are identical before and after, and the test id is unique.
