# VDE Memory: Standing Watch
# @shared-law (Forge Component)

> **Handing over to another agent? Start with `.gemini/STATE/handoff.md`:** the rules, the current state, the sequence and the traps, written for any AI agent. Verify its facts with the commands it gives.

> **Working on tests, the gate, the runner, the mutation catalogues or the CI test jobs? Read `plans/VDE-SYSTEM-TEST-SUITE-REFACTORING.md` first:** it is the one work order for the test suite refactoring (items, status board, rules, lessons). It is temporary and is removed, with its pointers, when the refactoring is complete.

State snapshot: 2026-12-16

## SOVEREIGN BASELINE: 1.5.7
- VDE 1.5.7 is the unique, global Sovereign Baseline (cut 2026-11-21 at the User's direction; Signet #672).
- All prior versions (1.5.6 and earlier) are of historical archival value only.
- Heartbeat Certified: 2026-11-21 (6/6 scenarios, 73/73 steps)
- **Latest Release**: Tag 1.5.7 on main (SHA daffb810, the stable-into-main merge; contains code baseline c4560371 from docs/releases/1.5.7.md), published 2026-11-21
- **develop HEAD**: read the tip with `git log -1 origin/develop` (advances past the 1.5.7 roll as code and doc PRs merge)
- **stable HEAD**: read it with `git ls-remote origin stable`. It equalled `main` after the 1.5.7 release because `.github/workflows/update-stable-alias.yml` updates `stable` to `main` on pushes to `main` (it moved stable from 66a04308 to daffb810, 13 s after PR #675). `stable` is for release plus updates, so a develop -> stable roll without a release is normal and leaves it ahead of `main` until the next release.

## RECENT STRIKES (2026-11-29 to 2026-12-16)
- #811 and #813 (Signet #802, PRs 1 and 2): every tracked file is owned by an ownership tag or by the ownership manifest; the audit judges coverage. #802 stays open for PRs 3 and 4.
- #816 (Signet #812): the retired-code archive directory and every rule that skipped it were removed.
- #817 (Signet #777, step 2): 17 shell scripts re-indented to the 4-space standard and the indentation check widened to every tracked shell script. #777 stays open for step 3.
- #820 (Signet #818): `bin/generate_video` records zsh, handles its arguments and cleans up.
- #828 (Signet #821): the test-first evidence rule is stated in the Testing Policy and every agent instruction file, and pinned by `tests/unit/test-first-commit-order.test.zsh`.
- Signet #829 (PR #831): the agent state files were brought to the 2026-12-02 state and `tests/unit/agent-state-files.test.zsh` pins their content and keeps them free of private details.
- #834 (merged in #835): the push gate resolves the private word list from the real home before it scrubs HOME and hands its path to the suites; every suite that runs the real gate is hermetic against the list variables; the state-files suite fails closed on an unusable list.
- #832 (merged in PR #838): "Well documented, empirically tested" is a binding principle in every file agents load (`.gemini/instructions.md`, `AGENTS.md`, the Testing Policy, the reviewer, the testing preamble, the handoff), pinned by `tests/unit/mantra-wiring.test.zsh`; #836 (the reporting and file-format contract the security scans share) is open.
- #841 (issue #837, merged 2026-12-03): the push gate records every gate step's time (audit, Proof of Life total and each scenario, documentation audit) in the run history `vde-gate-history.jsonl`; the test report shows a trend per gate step.
- #845 (issue #842, merged 2026-12-03): CI package installs go through one shared script `.github/scripts/ci-apt-install.py` (bounded attempts, each step under root's own `timeout`, a best-effort `dpkg --configure -a` after a timed-out attempt, validated package names, fails closed outside CI, deletes nothing); the CI bash bootstrap exception is retired; the first CI run of the reworked steps passed.
- #846 (issue #844, merged 2026-12-03): clean as you go and isolation are recorded for every agent (scratch outside the repository in `mktemp -d /tmp/vde-XXXXXX`; never probe real paths except the project's own startup ritual, push gate and test runner); the enforcing tools are issue #843 (open): the sandbox `bin/vde-sandbox` and its rule (#849, merged), the per-suite scratch and process check (#850, merged), then a reaper for killed runs and the detector (planned, not built: unverified until built).
- #849 and #850 (issue #843 parts 1 and 2, merged 2026-12-03): `bin/vde-sandbox` runs anything under test read-only with no real home and no network. The runner gives every suite its own `TMPDIR` and fails a suite that leaves a file behind in its private directory, or a process whose command line names that directory or its `HOME` (exit code 70 when the suite would otherwise have passed; a failing suite keeps its own code; the leftovers named; a leaker is not rerun; a process naming neither is not detected); its first full run found two real leaks (an exit hook that unwound before removing the scratch base, and a fake `ssh` that outlived its case), both fixed. Sourcery reviews are capped for now: a skipped review is temporarily not a blocker, so check each pull request head and say plainly when it was not reviewed.
- #864 (merged in #865): the `vde-build-cache` suite, the last leak the detector named, no longer changes the repository: its router cases run from a scratch copy, its cache, lock, state and SSH paths are in scratch, and a pin checks the repository's directories and state directories are unchanged. With it #843 is closed (#849, #850, #853, #855, #865).
- #859 (issue #857, merged): Mandate E reads one file per step by the main agent, a swarm only when each edit is worth its measured cost, and the rest of the rule documents say the same, pinned by `tests/unit/mandate-e-wording.test.zsh`. #869 (issue #868, merged): two workflows use the valid pull-request event type `synchronize`, and `bin/vde-check-workflow-types.zsh`, run by `tests/unit/workflow-pr-types.test.zsh`, judges every pull-request activity type in the workflow files.
- 2026-12-07 to 2026-12-09: #877 removed the remaining coverage claims from these state files; #878 made the pull request report name which review sentinels reviewed the current head; #882 added the mutation harness and proved it on its own suite and the sentinel report; #883 put the gate and the runner timing code under it; #884 adopted `plans/VDE-SYSTEM-TEST-SUITE-REFACTORING.md` as the one work order for the testing refactoring; #886 (closes #885) put the Project lifecycle into the Strike steps (item at the Signet, the PR added to it, Waiting on = You before the halt, Done at the merge). Signet #887 refreshed these state files and the refactoring board after them; #879 stays open.
- 2026-12-10 to 2026-12-11: #889 enforces the unit suite time budget (150 s) with a justification list and #892 the full tier budget (1500 s) in the pre-push gate; #893 added the size checker `bin/vde-test-size.zsh` (containers, network, sleeps) with a shrink-only exceptions list; #894 and #898 made `shibboleth-check` and `git-fixture-isolation` fast (CI 212.8 s to about 21 s and 397 to 538 s to about 101 s) and emptied the budget exceptions list; #900 carries the test run history between CI runs (`bin/vde-test-history.zsh`, bounded and size-checked) and with it #779 is closed. #891 is one terminology rule for every agent; #896 names the owner as code owner (`.github/CODEOWNERS`, closing #826); #897 is the GitHub writes rule (edits and comments through the REST API, reads with `--json`, because the installed `gh` 2.45.0 fails on whole-item loads); #899 recovers the CI zsh install when apt shows no install candidate; #901 and the 2026-12-10 deletion of the public GitHub Project board leave the private Project as the only project in scope. #902 (merged, Refs #778) adds the exact-second and sub-second upper-bound kind to the size checker; #904 (merged, Refs #856) makes the push gate record Docker's build cache size before and after the Proof of Life (outside the timed step, under a deadline); #905 (merged) adds `bin/vde-pol-cache-report.zsh`, a read-only report on whether slow Proof of Life runs start with a smaller cache (it says too few readings until the gate has run for a few days with #904); #906 records the VDE2 direction; #903 refreshed these state files. #778 was kept open for the table of the ten determinism rules (each enforced by a named check or kept as a review rule) and a killed mutant for each enforced rule (the layer-removal proof); both are done, see the baseline-study bullet of 2026-12-12 to 2026-12-14.
- 2026-12-12 to 2026-12-14: the test-health baseline ran and the baseline study is complete (the last 50 failed CI runs classified, literal pins, mutation coverage and timing variance measured, the ten determinism rules tabled on #778, the project scored against the outside benchmarks; the notes and the ranked list stay private). Adoption order the User set: the Dependabot commit-message setting (#911), the pull request template with RED and GREEN (#908), then actionlint and yamllint in CI (done, #922). Also merged: #909 (killed mutants for determinism rules 4 and 7), #910 (one worktree per Strike branch, and `bin/vde-run-touched-suites.zsh`), and the push gate work #913 (commits the remote already holds are not certified again), #915 (the hook fetches the remote first), #917 (the Proof of Life keeps its build cache between gates, gate-only cap 16000MB; about 320 s warm and 600 s cold) and #920 (a changed base image is built under a private tag and checked; the gate never touches `vde-base:latest`, but the Proof of Life still rebuilds `vde-python:latest` on the local Docker: an open gap, parked). The active-use loop (a scheduled report whose findings become Project items that only a pull request can close) is designed, not built (it attaches to #784; its first slice starts with the User's go-ahead); #801 and #815 stay PAUSED until the baseline is in active use.
- 2026-12-14 (later, Refs #782): #921 (the state refresh, its review answered), #922 (`bin/vde-lint-yaml.zsh`: actionlint on the workflow files and yamllint on every YAML file but `templates/` as a blocking CI step, both at pinned versions through `.github/actions/lint-tools`; the nine errors the old advisory step hid were fixed; adoption step 3 is done), #923 (the review bot's body edit no longer cancels the push's `pr-evidence` run: it runs the real check in a group unique to its run, and `pr-evidence`, a required check, is never skipped, because GitHub counts a skipped job as a success) and #924 (`bin/vde-run-touched-suites.zsh` also lists a suite that reaches a file through a glob, and errs toward listing more). #925 gave the `lint-yaml` suite a `main()` entry point and #926 refreshed these files. 2026-12-15: #927 (a kill's "first failure" in `bin/vde-mutate.zsh` is the first line that starts with a failure marker, not a passing line that mentions the word), #928 (every determinism rule names its enforcer, and #778 is closed), #929 (the push gate hands its resolved real home to the scratch reaper, so the reaper now runs inside the gate) and #930 (agent rules that contradicted each other or named things that do not exist were fixed, pinned by `tests/unit/agent-rule-conflicts.test.zsh` and a mutation catalogue). The rules the process depends on are now written down: `.gemini/RULES/workflow.md` holds the merge protocol (the approval is exactly `approve merging #N at head <sha8>`), pull request evidence, review bot findings, tests that must fail for the right reason, and gates and commits; `.gemini/STATE/handoff.md` holds the CI and settings lessons, asking and parking, and reporting. Three repository rulesets protect the branches: two require `pr-evidence` (and `paired-update` on `develop`) and all three block deleting `develop`, `main` and `stable`, with no bypass; see `.gemini/STATE/handoff.md` section 7.
- 2026-12-15 to 2026-12-16 (Refs #782, #937; checked against `git log origin/develop`, `gh pr list --state merged` and `gh api repos/dderyldowney/vde-system/rulesets` on 2026-12-16): #931 wrote down the rules the process depends on and refreshed these files; #932 the rule that waiting on CI and the gate is done by a background watcher; #933 the refactor evidence ruling, the third ruleset and the definition of active use; #934 the schema suite asserts that the validation function exists with one real check; #936 each diagnostic needle is built from the checker's message builder; #939 (closes #935) one shared helper library `tests/lib/wiring-check.zsh` with its own suite and a mutation catalogue `tests/mutations/wiring-check.mut` (10 unit suites rewired onto it with identical output, independent wording pins added to five suites); #941 states the standing order in the Testing Policy that suites read as living documentation (a feature with scenarios, display text apart from the check code, a guide line only when a test backs it, no mythos wording in display text), pinned by `tests/unit/living-documentation-wiring.test.zsh`. The rulesets `defaults` and `pr-evidence on main` both carry `non_fast_forward` (listed live on 2026-12-16; the rule was proven with a throwaway ruleset). NOT built yet (#937 stays open): the scenario vocabulary, the markdown formatter, the guard against trivial checks and the conversion of the existing suites; the guides are still produced by `tests/scripts/generate_user_guide.py` from hand-written introductions. #940 (a roadmap feature that reports which steps are done) is open.
- 2026-12-17 to 2026-12-29 (Refs #782, #937, #947, #948; checked against `git log origin/develop` and `gh pr list --state merged` on 2026-12-29): #943 `bin/vde-guide-roadmap.zsh` reports which steps of the guide-generation plan are done; #944 every shell line is indented by 4 spaces and all of them are checked; #945 the shared vocabulary `tests/lib/suite-vocabulary.zsh` lets a suite read as living documentation (the conversion of the unit suites, #937, continues); #949 (closes #947) `vde init` says that the SSH key sync can rebuild the vde-base image and take several minutes, shows its output and stops with an error naming the exit status when the sync fails, and Proof of Life Lifecycle Step 1 requires that notice (catalogue `init-ssh-visibility`); #950 (closes #948) the owner's order of 2026-12-29 that every agent adds a refactoring pass to the code it generates (cleaner, more readable, more efficient, never weakening a test) is in `.gemini/instructions.md`, `.gemini/RULES/testing.md` and item 12 of `.gemini/RULES/testing-preamble.md`, pinned by a wiring suite and the catalogue `refactor-pass-rule`. #953 (closes #671, refs #538) `vde add` checks the alias and takes its `.bak` snapshot inside the global registry lock, so two simultaneous adds of one alias cannot both win; the SSH port allocator `find_available_ssh_port` reads the registry before any lock or probe, records its owner pid at once, gives back the lock of a failed probe and reclaims abandoned port locks (`vde_port_reap_stale_locks`, grace `VDE_PORT_LOCK_GRACE`, default 120 s), and `find_available_port` in `lib/vm-common`, a second copy of it, now calls it (suite `tests/unit/vde-add-allocation.test.zsh` with a real two-process alias race, catalogue `add-allocation`). Issue #538 was closed by a closing keyword in #953 and reopened: only its items 1, 6 and 7 are done. By the owner's order of 2026-12-29 the Sourcery review is set aside (its budget is spent); the other sentinels still count. Unverified: the original init wait was traced to the silent base rebuild by reading the code and was not reproduced on a real build.
- 2026-12-11: the VDE2 direction is recorded (every zsh script that makes up VDE is rewritten in Rust for VDE2; the test infrastructure is ported wholesale; Rust is VDE2 only and Mandate C still binds all VDE1 work); the full text is in `.gemini/STATE/handoff.md` section 5 (PR #906).
- Signet #870 refreshed these state files after #859 and #869; Signet #866 had refreshed them after #865 and the close of #843; Signet #862 had aligned the order of work; Signet #860 (#861) had refreshed them after #853, #855 and #858 merged; Signet #851 after #849 and #850; #847 after #841, #845 and #846; and #839 and #840 after #838. Order of work now (each its own Strike, started only with the User's go-ahead): #854, #830, #833, #836; the User picks which one starts.
- Where to continue: `.gemini/STATE/handoff.md` (section 5, the order of work; section 9, the standing decisions; section 10, how these files are kept in sync with an agent's private memory without copying anything private).

## 2026-05-06
## Security Audit: Postgres Dev Secret Build Arg Exposure
**Date:** 2026-05-06
**Branch:** fix/dockerfile-dead-arg
**Severity:** Medium
**Status:** Fixed

### Problem
The variable `POSTGRES_DEV_PASSWORD` was being passed as a `build.arg` in all service 
docker-compose files (postgres, redis, mysql, mongodb, couchdb, rabbitmq, 
nginx, jupyterlab). This caused the secret to be baked into image layers 
at build time — a Docker Scout security violation.

Additionally, `ARG POSTGRES_DEV_PASSWORD` (defaulting to empty) was declared in 
`configs/docker/vde-lang.Dockerfile` with no legitimate build-time use.

### Fix
- Removed the password variable from `build.args` in all service compose files.
- Removed the dead `ARG` declaration from `configs/docker/vde-lang.Dockerfile`.
- Runtime injection correctly handled by existing `env_file` blocks in each 
  service compose file — these were not modified.

### Verification
```bash
grep -rn "POSTGRES_DEV_PASSWORD" configs/docker/services/
grep -n "POSTGRES_DEV_PASSWORD" configs/docker/vde-lang.Dockerfile
```
Both should return no results in `build.args` blocks.

### Lesson
Secrets belong in `env_file` at runtime, never in `build.args` at build time.

## BRANCHING MODEL (CRITICAL - MEMORIZE)
| Branch | Purpose | Users Clone? |
|--------|---------|--------------|
| `main` | Official releases only (immutable, frozen at release) | NO |
| `stable` | Official release + patches/updates (most current stable) | **YES** |
| `develop` | Bug fixes and new feature work | NO |

**Flow:** `develop` → `stable` → `main`
- `stable` receives patches and updates continuously
- `main` only updated when `stable` is rolled into it for a release
- Users ALWAYS clone `stable` for most current stable code

## INSTALLATION (CORRECT)
```bash
git clone -b stable https://github.com/dderyldowney/vde-system.git VDE
cd VDE
bin/vde path-of-the-foundling
```

## WSL2 LOCKS REMEDIATION STATUS
**Phase:** Longterm Wait — Pending WSL2 Beta Tester Volunteers

### Completed (Safe, Environment-Agnostic)
- Tactical sweep (`bin/vde-tactical-sweep.zsh`) now cleans queue directories
- 5 scenario BDD test coverage (`tests/features/core-infrastructure/wsl2-locks-remediation.feature`)
- 12 WSL2 test step definitions simulating dead PID conditions
- All 72 Proof of Life steps passing

### Deferred (Requires WSL2 Testing Environment)
- WSL2 detection flag (`VDE_WSL2_DETECTED` in `lib/vde-constants`) — cannot validate false-positive detection
- Enhanced `zshexit` hook — race condition risks without WSL2
- Pre-flight lock health check — premature cleanup risks without WSL2
- Root `bin/vde` caller ID validation — WSL2-specific logic unvalidated

### Why Deferred
Per VDE Protocol: No environment-specific logic shall be implemented without empirical testing on target environment. WSL2 fixes blocked pending volunteer beta testers.

## WORK ORDER
The order of work is kept in `.gemini/STATE/handoff.md` (section 5) and `.gemini/STATE/session_handover.md` ("NEXT STRIKE"). The queue that stood here in 2026-11 is retired; do not use it. Pull requests in flight are listed by `gh pr list`.

### Version plan (the User, 2026-11-21)
**1.5.7 is the CURRENT RELEASE** (tag on `main` at daffb810). **1.5.8 = the security release** (#726, which replaced #668, plus the security-related items parked earlier; only security-related work enters it; the details stay in the issues, not here). **1.5.9 = the docs release** (the programme below; it was first planned as 1.5.8). Versions are MAJOR.MINOR.STEP, so there is no 1.5.7.x. Order: security (1.5.8) FIRST, then docs (1.5.9); the User confirmed security before docs even if session time is mixed. What is already merged stays; the 1.5.8 notes name it plainly (the `vde upgrade` command and its hardening) and headline the security items. Expect major changes to the docs in 1.5.9.

### 1.5.9 = THE DOCS RELEASE (scope APPROVED by the User, 2026-11-21; renumbered from 1.5.8)
1.5.9 is all about documentation. Each part is its own Strike (Signet first).
- **Audience and voice.** Rewrite the docs for BOTH students AND VDE developers in a plain, direct, 1970s helper-manual voice: second person, concrete payoff first, short declarative sentences, a verification line in every step ("you should now see X; if not, see <page>"), dry wit sparingly. The excitement comes from competence transfer, not enthusiasm.
- **No mythos outside the AI.** Remove ALL mythos from everything student-facing AND developer-facing, including the VDE developer documentation. The mythos lives only in agent-facing files (`CLAUDE.md`, `AGENTS.md`, `.gemini/`). Use industry terms (Signet = Issue, Chronicle = Pull request, Strike = change, etc.). KEEP: Hub and Spoke (the real design philosophy) and the command `vde path-of-the-foundling` (the init + teaching path).
- **Real, true commands.** Every command, flag and path in a rewritten doc is verified by running it or by reading the code that parses it. Show how to pass flags.
- **Inside vs outside the container.** Explain what lives in a Spoke and what lives on the host, where a student's projects really are, and how to change it at install time (`--projects-dir` / `VDE_PROJECTS_DIR`; bootstrap has no prompt) and afterwards (`vde set-projects-dir`).
- **Link the docs to the code.** Pages that describe a library file or script link to that file (`lib/`, `bin/`, `scripts/`, `configs/`, `tests/`) so developers can open it. Surfacing the code means access from the docs, not relocating files. Docs heavily outweigh code today: take a census (code vs docs vs vendored) first; the vendored zsh manual (`docs/shell_manuals/zsh/zsh_5_9_us.md`, 31,344 lines) is 54% of all markdown and the retired-code archive (592 KB) was removed in #812. Move or delete NOTHING without the User's decision; check `tests/` and the files that named the retired-code archive first.
- **Simplify.** A full docs / doctree audit so information is easier to find and use.
- **Priority split (refinement, 2026-11-21).** FIRST the docs a new student or onboarding developer reads (README, quick start, install, getting started, commands, upgrade and rebuild guidance, inside/outside the container). SECOND the VDE-developer docs. The mythos stays COMPLETELY for the AIs and is never the voice of a human-facing doc; but the developer docs MUST explain it in plain language: why it exists, how and why it is applied, which files carry it (`.gemini/`, `CLAUDE.md`, `AGENTS.md`, the rules, skills and state), which hooks and tests pin it, and how to maintain it. Verify every path, hook, test and command named there.
- **THE MANTRA: "Well documented, empirically tested."** The project-wide principle, stated in full in `.gemini/instructions.md`. For the 1.5.9 docs release it means every command, flag, path and ordering is run, or traced through the code that parses it, before it is written down, and a page is done only when that has been done.
