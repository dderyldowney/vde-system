# Agent Handoff
<!-- @shared-law (Forge Component) -->

Written 2026-11-21 and refreshed 2026-12-03 (Signet #851) at the end of long working sessions, for ANY AI agent (not only Claude) taking over VDE-SYSTEM. It says what was done, what is going on, what comes next, and the rules and traps that cost time. It is a snapshot: **verify every fact below with the commands given before you act on it.**

State snapshot: 2026-12-03

## 1. Start here

1. Read, in order: `CLAUDE.md`, `.gemini/instructions.md`, `AGENTS.md`, `.gemini/RULES/security.md`, `.gemini/STATE/MEMORY.md`, `.gemini/STATE/session_handover.md`, then this file.
2. The Contract in `.gemini/instructions.md` binds any agent that works here.
3. Check the world before trusting this file or running any lifecycle test:
   - `git fetch origin && git log --oneline -8 origin/develop`
   - `git ls-remote origin develop stable main` and `git rev-parse '1.5.7^{commit}'`
   - `gh pr list --state open` and `gh issue list --state open`
   - `ps -eo pid,args | grep -E '[b]ehave|[p]re-push|[v]de-rebuild'` (stop strays by exact PID, never with a pattern kill; do not start Proof of Life while another run is active)
   - `docker ps -a` (a `vde-python` container and old `vde-*-probe-1` containers are normal residue of an interrupted Proof of Life)
4. **Main agent only** (sub-agents inherit certification and MUST skip this step, per `AGENTS.md`): once the process check above shows no active run, run the startup ritual in order: `bin/vde-enforce-uap.zsh`, `bin/vde-spine-check.zsh`, and the Proof of Life (`python3 -m behave tests/features/core-infrastructure/proof-of-life-the-contract.feature`, ~15 minutes). Note that a direct `behave` run does **not** write the pre-push stamp (`lib/vde-pol-stamp`), so a later push will rerun the gate unless you rely on the pre-push gate itself or invoke Proof of Life through `vde_pol_run_and_stamp` from `lib/vde-pol-stamp` on a clean tree.

## 2. How work is done here (the Strike protocol)

Every unit of work: open an Issue (the Signet) BEFORE any code; branch from `develop`; work on the branch only; open a PR into `develop` (the Chronicle); **stop and get the User's written approval before any merge** (Rule R); merge only after checks and review feedback are clean. Never commit implementation to `develop`. **Branch promotions are exempt from the branch-from-`develop` / PR-into-`develop` rule**: `develop` -> `stable` promotes from `develop` into `stable`, and `stable` -> `main` promotes from `stable` into `main` (never from `develop`).

- Approvals are specific. A written approval covers the named step only. Outward steps (a release, a tag, `main`, editing a published GitHub Release body) always need their own written approval.
- Do not open new Issues for side findings without the User's approval; keep a parked list instead.
- Code PRs show the Issue's tests, a literal RED run from the code before the fix, and a literal GREEN run from the branch.
- Prove tests can fail: break the code on purpose and watch the test catch it.
- Review feedback (Sourcery, CI, a formal `/code-review`) is read in full, answered thread by thread, and fixed when it can plausibly lose a user's file or break the product in ordinary use. Purely theoretical races are answered with a reason. Do not chase the reviewer forever.
- Do not reply to a review thread with a commit that is not yet on the PR's remote head.
- After any Proof of Life or image build: `docker builder prune --all -f` (never prune images).
- Test runs must scrub the real `HOME` (VDE scripts write real `~/.zshrc` and SSH lines). Tests that run the router or the Spine need the REAL home for the SSH identity.
- Do NOT add a `Co-Authored-By` line (or a "Generated with" line) to commit messages or PR bodies: the tooling adds it automatically. Write a neutral message and `Refs #N` / `Closes #N`.
- Public text that discloses an unfixed weakness (a bot review, a comment) is handled by the standing order in `.gemini/RULES/security.md` rule 10: save a private copy in the private security directory, then delete it; hide only what cannot be deleted. Scan every bot review, including the review body, before merging; answer each review thread.
- The private security directory is `~/.vde-security/` (or `VDE_SECURITY_DIR`), created by the Forge at mode 0700 through `lib/vde-security-dir` (called from `bin/vde-enforce-uap.zsh`). Ledger and evidence live there, never in the repository.
- **NO AID TO THE ENEMY.** The repository is public: nothing about the inner workings or failings of unfixed code goes into any public text, and when unsure it stays private. Every agent, however activated, obeys `.gemini/RULES/security-preamble.md`, and every sub-agent prompt begins with it. Security-item branches are named `fix/sec-item-NN` (NN = the item number in the neutral issue title). New findings go to the private ledger first; the public issue is created neutral from the start.

## 3. Branches, releases and tags

- `develop` is where work lands. `stable` is what students clone: release plus updates. `main` is certified releases only.
- Flow: `develop` -> `stable` (promotion PR targeting `stable`; merge commit, never squash or rebase) -> `main` (promotion PR targeting `main`; merge commit) -> `gh release create <tag> --target main`.
- **Every PR merges with a merge commit**, never a squash or a rebase (both are disabled in the repository settings, since squash drops a branch's own commits from `develop`): `gh pr merge N --merge --delete-branch --match-head-commit <the approved head sha> --subject "$SUBJECT" --body "$BODY"`, where `SUBJECT` ("Merge pull request #N: <PR title>") and `BODY` (what it changes, what it closes, the review outcome, see PR #N) are shell variables: PR titles are untrusted input and are never pasted into the command text. For a promotion PR (its head is `develop` or `stable`, a permanent branch) omit `--delete-branch`. A merge needs the User's explicit written approval for that PR, for the head commit they approved; an approval for one PR does not cover another. A security item's merge body stays neutral (item NN, no mechanism).
- **A published tag is never moved.** Documentation fixes made after a release go to `develop` and wait for the next roll; `main` is not re-rolled for them.
- `.github/workflows/update-stable-alias.yml` updates `stable` to `main` on pushes to `main`. So after a release `stable` equals `main`; a roll without a release leaves `stable` ahead of `main` until the next release. (A parked workflow hardening item is queued for 1.5.8; details stay out of public state files until shipped.)
- The Release body is built from the approved format in section 6.

## 4. What happened (as of 2026-12-03)

- **1.5.7 is released** (tag `1.5.7` on `main`, GitHub Release live), the baseline of record. `develop` has moved on; read its tip with `git log -1 origin/develop`.
- Test infrastructure (umbrella #782, still open) is largely in place: parallel unit suites, flake rerun and history, JUnit and CI job summary, delivery-health report, and a two-tier pre-push gate. What is still planned (coverage format, SARIF output, a pinned test environment, mutation checks, the coverage ratchet) is listed with its status in the layer table of `docs/development/testing.md`.
- The security infrastructure program (umbrella #804) is under way: the pinned security-tool installer, ownership tags on every tracked file (#802 PRs 1 and 2), and the removal of the retired-code archive directory. Its findings and plans are private by design; public text stays neutral.
- 2026-12-01 and 2026-12-02: #817 re-indented 17 shell scripts to the 4-space standard and widened the indentation check to every tracked shell script (#777 step 2; #777 stays open for step 3); #820 fixed `bin/generate_video` (#818: records zsh, handles its arguments, cleans up); #828 stated the test-first rule in the Testing Policy and every agent instruction file and pinned it with `tests/unit/test-first-commit-order.test.zsh` (#821). #835 made the push gate enforce the private-word check under its scratch HOME and made every suite that runs the real gate hermetic (#834).
- `vde upgrade [--dry-run]` (#679) and the earlier items are unchanged. Verify current state with `gh pr list` and `git log`.
- 2026-12-03: #841 made the push gate record every gate step's time (audit, Proof of Life total and each scenario, documentation audit) in `vde-gate-history.jsonl`, and `bin/vde-test-report.zsh` reports a trend per gate step. #845 (issue #842) moved every CI package install to one shared script, `.github/scripts/ci-apt-install.py`, and retired the CI bash bootstrap exception; its first CI run of the reworked install steps passed. #846 (issue #844) recorded clean as you go and isolation for every agent (section 9). #843, the sandbox and clean-up safety work, is open and is worked in three pull requests. The first (#849, merged) added the sandbox `bin/vde-sandbox` and the rule that every script under test and every probe runs through it. The second (#850, merged) gave every suite its own `TMPDIR` in the runner and fails a suite that leaves a file behind in it, or a process whose command line names that directory (the pool also checks the suite's own `HOME`; the serial first run does not, because its `HOME` is the caller's real one), with exit code 70 when the suite would otherwise have passed (a suite that already failed keeps its own code), the leftovers named in the log, and a suite that leaked is not rerun; a process whose command line names neither is not detected; on its first full run it found two real leaks, both fixed. The third is not built (unverified until built): the age-based reaper for killed runs, then the detector (run the unit suites once inside the sandbox). The second and the third are planned, not built (unverified until built).

## 5. What comes next, in order (as of 2026-12-03)

Pull requests in flight are listed by `gh pr list`. The order of work, which the User sets (ask before changing it):

1. **#843**, safety first, in three pull requests: the sandbox `bin/vde-sandbox` with its rule and the fail-closed standard for destructive tools (first, #849, merged), then a per-suite scratch and process check that fails the suite that leaves files or processes behind (second, #850, merged), then a reaper for killed runs and the detector (third, next).
2. **#830**, one loud command that runs the suites that police the tree, with two standards: name no removed path anywhere, and run the suites that police the files you touched.
3. **#833**, a stale-state report at session start (the snapshot date against the merges on `develop`).
4. **#836**, the reporting and file-format contract that the security scans share (findings, the SBOM, the self-audit report, the database-freshness record), before any scan is used.
5. **A general private-information scan** (its own Strike, right after #834) covering every commit of a push range, message and diff, not only the tip.
6. **A change of evidence format** (its own Strike): commits and pull requests carry the behaviour story per check (a table of the behaviour, RED and GREEN) and the full literal output sits in the pull request in a collapsed block.
7. **#823**, the standards map, built as a system diagram: practice area, standard, where it is wired, enforced or memory-dependent, open loops; the yardstick is the classroom and onboarding use.
8. **One pull request that conforms the community files to where the community looks for them**, one commit per item: #824 CONTRIBUTING, #825 CODE_OF_CONDUCT.md, #826 CODEOWNERS, #827 a root CHANGELOG.md. "Require review from Code Owners" is a repository setting (outward): confirm with the User first.
9. **#815 the threat model** and **#801 the scanner and vulnerability scanning standard**, each in its OWN new session: their documents and output are private; issues and pull requests stay neutral.
10. **#802** PRs 3 and 4, **#777** step 3 (the last pull request on it says `Closes`), **#814**, then the **#804** umbrella.
11. **Roadmap:** 1.5.8 is the SECURITY release (its fixes resume only after the security preflight passes; nothing about them goes in public text before they ship), 1.5.9 the DOCS release (scope in `.gemini/STATE/session_handover.md`), 1.6.0 a major refactor, 1.6.x the rest, then VDE2, a complete rewrite in Rust with VDE1 as the reference and test oracle. Conforming to industry standards is a primary goal.

Merged and closed: #834 (the push gate enforces the private-word check) in pull request #835, #832 (the mantra) in pull request #838, #837 (the push gate records every gate step's time) in pull request #841, #842 (one shared CI install script) in pull request #845, and #844 (clean as you go and isolation for every agent) in pull request #846.

## 6. Release notes format (approved, standing)

Marketing-style hero and headline; "What's new" as short benefit blocks in second person; "Fixes and hardening in detail" grouped, every item with its Issue or PR number as a link; "Get VDE <version>" with install and upgrade steps; "Known limits"; a footer with an ABSOLUTE link to `docs/releases/<version>.md`. The repo record ends with an "About this record" section. Mirror the same content into `docs/releases/<version>.md`. Show the User the draft before publishing. Do not add a README to `docs/releases/` (the version sync tool lists every `.md` there as a release).

## 7. Technical traps (each cost real time)

- The Sovereign Audit forbids `sleep N` in ANY zsh file ("use polling"): use `zmodload zsh/zselect; zselect -t <centiseconds>` or `bin/vde-poll`. Run `VDE_SHIB_REFRESH_BASE=1 zsh bin/vde-enforce-uap.zsh --quiet; echo $?` BEFORE every push; it must print 0.
- A pre-push gate that fails prints its reason in the first lines; do not cut push output with `tail`. Run `git push > log 2>&1; echo PUSHRC=$? >> log`, and judge success by the REMOTE sha, never by a background task saying "completed".
- Every zsh file needs the shibboleth line `typeset _ZSH_PURE=${(%):-%x}` in the first 20 lines. Style: 4-space indent (the standard; STYLE_GUIDE.md), a `main()` entry point, `print -P` for colour. Never call `jq` directly. No `bash` or `sh` outside the documented exceptions.
- `"${${(f)"$(cmd)"}[1]}"` returns the first CHARACTER, not the first line: put the lines in an array first. `status` is a read-only zsh variable.
- `claim_lock` writes `PID:PGID:TIMESTAMP` to a lock's `pid` file; per-Spoke locks live under `${VDE_LOCKS_DIR:-<root>/.locks}/vms/<name>.lock`, and `vde start` uses `<root>/.locks`.
- Older git (CI) refuses to overwrite an identical untracked or ignored file in a merge; newer git silently overwrites ignored files.
- Tests are tagged `@forge` unless the Proof of Life needs them (reviewers keep suggesting `@armor`; the repo rule stands).
- Shell commands that match a process pattern (`pkill -f`) can match your own command line. `rm -rf` on temp directories is blocked by a safety check; use `mktemp` inside the scratchpad and leave it. `git push --delete` is blocked; use the merge command from CLAUDE.md step 6 (it carries `--delete-branch`). `gh pr edit` fails on the deprecated Projects field; use `gh api -X PATCH repos/dderyldowney/vde-system/pulls/N -f title=...`. PR titles must not start with an uppercase subject. A running git worktree must not be edited while its pre-push gate runs.
- If the permission classifier denies a merge or a kill, stop and report; the User will say "retry".
- Multi-file edits are made one file per step by the main agent (Mandate E); a swarm is used only when each file's job is large enough to be worth the helper's measured cost, and its measured token use is reported in the same turn.
- In zsh an unquoted separator such as `=====` starts a command substitution and fails: quote separators like `'-----'`.
- A background shell command is capped at 10 minutes; a ~15 minute pre-push gate can outlive it. Judge a push by the REMOTE sha (`git ls-remote --heads origin <branch>`), not by a task notification. Do not start a second Proof of Life while one is running (they collide on Docker state and locks): wait for the first, then push.
- A task notification that says a background command "completed" only means the wrapper shell exited; check the log file or process list for the real result.
- `gh pr checks --watch` waits for every check, including the final summary job; use it before merging.
- A sub-agent's output is not a commit: review every diff yourself.
- Running an integration test by hand (tests/integration/jupyterlab-spoke, tech-stack-empirical) ignites real Spokes and the latter runs `vde stop all -f`: stop any Spoke you started afterwards, or the next Proof of Life fails Rule K (3 Spokes max).

- A test that resets its own failure counter to keep a control quiet swallows the failure (the run printed a `[FAIL]` and still exited 0): run the inner call in `$(...)` and check its status instead. `${var## #}` does not trim whitespace in a script without `extendedglob`: use `${var//[[:space:]]/}`. `typeset -A` arrays do not keep order: do not depend on it.
- Editing a pull request body re-triggers `pr-evidence` and cancels the older run: before a merge, read the LATEST `pr-evidence` run (`gh run list --workflow pr-evidence.yml --branch <branch>`); a CANCELLED row can be a superseded run. `gh pr edit` can fail on a Projects-classic warning: use `gh api -X PATCH repos/<owner>/<repo>/pulls/N -F body=@file`. Split compound `gh api ... --jq` commands into simple `gh pr view --json ... --jq` calls if the permission layer denies them.
- `git commit -F <file>` carries a long message; the pre-commit hook runs the Universal Script Parity check. A pushed commit message cannot be rewritten (no force-push), so write the RED and GREEN output into it in full the first time.
- A path that was removed from the repository must not be named in ANY tracked file, including these state files (a unit test fails the push): describe the removal in words ("the retired-code archive directory") without writing the path. Before a push, run the unit suites that police the files you touched, not only the ones you think relate: the full gate found this one, and a failed gate costs about 18 minutes.
- A worker's "blocker" can be timing (it checked a file another worker had not finished). Verify every worker claim with the test and `git diff`.

## 8. Parked, not yet Issues

Needs the User's approval to file. Security-related parked items (queued for 1.5.8 alongside `#726`) are kept out of public state files until fixed; refer to them by issue number once filed. Non-security parked items include minor CLI and script follow-ups (`vde upgrade` retry rebuild guidance, `bin/add-vm-type` quiet-flag forwarding, `bin/cleanup-ports` counter arithmetic under `set -e`, and other non-security backlog items deferred past 1.5.8/1.5.9).

## 9. Standing decisions (the User's rulings, 2026-11 to 2026-12)

Each is a binding rule, not a suggestion. The reason is given so you can apply it to a case this file does not name.

- **The mantra:** "Well documented, empirically tested." It governs how you make your selection of what to do: document everything; prove the issue before choosing a remedy (a bot review, a CI result or a memory of an earlier session is a report to prove, not a fact), then prove the remedy; a remedy is something that works. What you have not checked is unverified and is never stated as fact. The full text, with its six domains, is the section "THE PRINCIPLE: WELL DOCUMENTED, EMPIRICALLY TESTED" in `.gemini/instructions.md`.
- **Clean as you go and stay isolated.** (the project owner, 2026-12-03: leaving stuff behind is a security and health issue) Whatever a run creates, the run removes when it is done; scratch lives outside the repository in one per-run root made with `mktemp -d /tmp/vde-XXXXXX` (`.gemini/RULES/scratch.md`, no longer an in-repo `.scratch/`); a sub-agent removes what it created and reports anything it left; never run, by hand or as a probe, a script that installs, deletes or changes anything outside scratch on a real path, other than the project's own startup ritual, push gate and test runner, which are designed to run on a real machine under their own gates (recorded in pull request #846, issue #844). The sandbox is `bin/vde-sandbox` (issue #843, first pull request, #849): every script under test and every probe runs through it. The per-suite scratch and process check is built (#850). The reaper for killed runs (own name prefixes, owned by the developer, never a symlink, not in use, the same strict rule for processes) and the detector are the rest of #843, open and not built (unverified until built); its first job is the old entries in the system temporary directory and the test `ssh-agent` processes that predate the check: remove only what is proven ours and dead, look at each name, never remove by pattern.
- **Follow standard team practice**, even as a team of one. When we choose a practice, name the industry standard and where to read it; write every deviation down with its reason, in the repository (the rules must be readable by students and new developers, not only in an agent's memory). The standards map (#823) collects them.
- **Test-first evidence.** Tests are written first and run on the current code (RED); the implementation is reworked until they pass, never by weakening or faking a test; tests are committed with the implementation they judge, so every pushed commit passes the gate (bisectable) and the tip is green; the full literal RED and GREEN runs go in the commit message AND the pull request. Why: the tests are the specification, and the history is the provenance for tracing and security audits. Source of truth: the subsection `Test-first evidence (binding)` in `docs/development/testing.md`.
- The unit of work is **one problem per pull request**, with as many commits as the problem needs. You must never stack pull requests: GitHub closes a pull request whose base branch `--delete-branch` removed (this closed #819); open the follow-up against `develop` after the first merge.
- There is **no force-push**: a fix is a new commit.
- An **approval is bound to** one pull request and one head sha. A push moves the head and voids the approval: ask again naming the new sha. Before merging, re-read the live state (head, checks, bot review) and hold while any check is pending; merge with `--match-head-commit <sha>`.
- Pull requests merge with **merge commits only**: `gh pr merge N --merge --delete-branch --match-head-commit <sha> --subject "$SUBJECT" --body "$BODY"`. Squash and rebase are disabled in the repository settings because squash drops a branch's own commits from `develop`; every commit made during the work stays individually in `develop`. A promotion pull request (its head is `develop` or `stable`) omits `--delete-branch`: permanent branches are never deleted.
- **Scope of VDE1:** VDE1 is a classroom and new-developer onboarding toolset and is not to become a business or lab-grade product; "professional" for VDE1 means a disciplined, solid, stable, secure framework. The business or lab-grade version is VDE2 (the Rust rewrite, with VDE1 as the reference and test oracle). Do not propose lab-readiness work, multi-user governance or central administration for VDE1.
- **Evidence format (a recorded deviation, 2026-12-02):** commits and pull requests carry the behaviour story per check (a table of the behaviour, RED and GREEN, with counts, exit statuses and the mutation table); the full literal output sits in the pull request in a collapsed block. The reason: raw output was 73 to 84 percent of recent commit messages and pull request bodies and buried the story. The tests are committed with the code, so RED reproduces by running the new test on the parent commit. The Test-first evidence wording is updated by its own Strike.
- **The pre-push gate** certifies the full suite and the Proof of Life on the pushed tip (about 18 minutes) and every commit at a fast tier. Never shorten, cache, mock, rerun or parallelize the Proof of Life. Never stop a healthy gate; a dead or hung one may be killed, then clean up (stop Spokes, remove locks and scratch, `docker builder prune --all -f`).
- **Rule K** (at most 3 Spokes) is this machine's tested limit: never propose raising it. **Free mixing** on `vde-net` is a design principle (`docs/governance/vde-spec.md` section 6.1): never add inter-Spoke authentication as a fix.
- **Mandate E in practice:** write the test yourself, then make each edit yourself, one file per step, and verify with the test and `git diff`; the reviewer checks before every commit; sub-agents never commit. A swarm is used only when each file's job is large enough to be worth the helper's measured cost: six `worker` helpers for edits of 2 to 4 lines used 519,921 tokens (83,000 to 88,000 each; the built-in `worker` as it was used had all tools, the project's instruction files in its context and a loose prompt, and the cause is unverified), where the same edits cost a few thousand tokens done directly (measured 2026-12-04, Signet #857). The owner's diagnosis: swarms were not implemented correctly, a helper needs minimal context and explicit commands; a purpose-built one (`omitClaudeMd`, tools Read and Edit, a small model, the exact old and new text as its whole task) took 10,438 tokens for a one-line edit, about a ninth of the built-in `worker` (measured 2026-12-04, definition kept in the owner's personal `~/.claude/agents/`, not in the repo); the main agent's own cost for that edit is an estimate, not a measurement. A swarm prompt begins with the security preamble, then the testing preamble, and names the exact phrases the test requires.
- **Style:** zsh only, 4-space indentation, `print -P` / `print -r --` (never `echo -e`), no `sleep` (use `zselect`), scratch outside the repository in one per-run root (`mktemp -d /tmp/vde-XXXXXX`, see `.gemini/RULES/scratch.md`). In human-facing docs at 1.5.9 say "Toolset" for the Armor.
- **Security is a Forge-only, private program** (umbrella #804): tools, scans, models and findings live in the private directory; public text stays neutral (NO AID TO THE ENEMY). The preflight must pass before the 1.5.8 fixes resume.
- **Working with the User:** plain words, no jargon (explain a term the first time); start each reply with one line saying what, if anything, waits on the User; end a turn with a short recap (done, waiting on you, next); ask one question at a time with a recommendation; park side findings instead of filing issues unasked.
- **Review bots (Sourcery):** read the review for disclosure first, then fix each finding with a named commit or decline it with evidence, reply on every thread. A reasoned decline is accepted and remembered by the bot. Reviews are capped for now: a skipped review is temporarily not a blocker; check each pull request head for a review, never drop the bot, and say plainly when a head was not reviewed.

## 10. Keeping this file in sync with an agent's private memory (sanitized)

Some agents keep a private memory outside the repository. This repository is public, so the flow into these files is one-way and filtered:

1. **Classify** every memory item. Public-safe (the current state, a standing rule or decision, a trap, the order of work) belongs in the state files. Private (anything personal about a person, contact details, credentials, paths into a person's home directory, the file names or contents of the private security directory, advisory ids, any detail of an unfixed weakness) is never copied. When unsure, it stays private.
2. **Sanitize by rewriting**, not by pasting: state the rule or fact in neutral words, refer to issues and pull requests by number, and name the private directory only as a directory.
3. **Refresh through a normal Strike** (issue, branch, pull request, review) at the end of a work session or when a standing decision changes. The four state files change together: this file, `.gemini/STATE/MEMORY.md`, `.gemini/STATE/session_handover.md` and `plans/session_handover_remediation.md` (the pair rule).
4. **A mechanism checks it**, not vigilance: `tests/unit/agent-state-files.test.zsh` fails when required content is missing, when a private word appears, and when a private shape appears (an email address, a home path, a file inside the private directory, a credential). A new kind of private detail adds its pattern to that test first, shown failing, before any file is changed. The private WORDS themselves (personal details, names of private files) are never written in the repository, not even in that test: they sit in a list inside the private security directory, which the test reads when it exists (without it only the shapes are checked and the run says so). The push gate resolves the list from the real home before it scrubs HOME and hands its path to the suites, so the word check runs under the gate on a machine that has the list. A missing list is a loud notice that only the shapes are checked (a fork or a fresh machine); a list that exists but is unusable blocks the push; set VDE_REQUIRE_PRIVATE_MARKERS=1 on a machine that must have the list, so a missing one blocks too. A matched word is reported by its position in the list, never as the word. The gate checks the tip of a push in full; an earlier commit of a push range that changes no unit suite is not checked yet (the general private-information scan closes that).
5. **Never the other way automatically.** Nothing from the repository is imported into a private memory without being read; the memory keeps pointers to these files instead of copies, so the two cannot drift apart.
6. **Use them every session.** Read these files at the start of every session: they are the source of truth for the state and the standing decisions. An agent's private next-session prompt only points to them and must not hold anything public-safe that is missing here. Refresh them at the end of a session, and after any Strike that changes the order of work or a standing decision; bundle the refresh into the last pull request of the session; it still rides in a pull request that has its own issue and review. A fact found wrong is corrected in the pull request that found it. A refresh that was skipped is a defect to report, not a thing to leave for later.

## 11. Working practice in detail (what experience taught, so you need not relearn it)

Read this as if the agent who wrote it will never run again: nothing here depends on anyone's private memory.

**Before a merge**
- Read the pull request's Files Changed (`gh pr diff`, `gh pr view --json files`) and confirm every hunk is intended. Never port a document by whole-file checkout from an old branch (it silently reverted newer work once); apply targeted edits.
- Multi-pull-request items: every pull request except the one that merges LAST says `Refs #N`; the last says `Closes dderyldowney/vde-system#N` (full cross-repo reference). After the merge, verify the issue really closed.
- Verify, never assume: before saying a mandate is enforced, read the actual check and show it failing on a violating fixture. Report any gap between a written rule and its mechanism at once and prominently.

**While working**
- A problem that affects the feature under work is fixed in that work, whatever issue it came from.
- An open issue that other merged work provably resolved is closed with a comment holding a per-item proof table (file and line, commit or pull request, test run), verified against the current `develop` by execution or search, never from memory. Close it through the REST API (`gh api -X PATCH repos/<owner>/<repo>/issues/N -f state=closed -f state_reason=completed`), because `gh issue edit` can fail on a Projects-classic warning.
- Installer changes (`scripts/setup/*-init.zsh` and the shared installer helpers): run the real `bin/vde rebuild --no-cache <spoke>` for each touched Spoke, check the tools inside the image as `devuser`, and get a code review before the commit. Stubbed tests cannot prove an installer works. Never run `docker image prune -a` before those rebuilds; prune only the build cache.
- After a green run, regenerate the baseline configs (`bin/generate-all-configs --force`) once the Proof of Life has finished (it regenerates and uninstalls fixtures itself), check `git diff`, and commit them. Check `git status` for local edits to the generated configs before regenerating (the generator with `--force` rewrites them): commit or stash your own edits first.
- Convert `echo -e` to `print -P` in every file you touch (`print -r --` for content that may hold `%`); a sibling doing it wrong is no reason to copy it.
- Tag a new test `@forge` unless the Proof of Life needs it; reviewers keep suggesting `@armor` and the repository rule stands. The end state is two repositories with the Armor as a submodule of the Forge; do not restructure for it yet.
- Every test and scratch environment installs `locales` and a comma-decimal locale (for example `de_DE.UTF-8`), because locale-dependent code can only be proven where such a locale exists.
- Teach as you go: say briefly what a code path does and why, tied to the file you touch.

**Before and after a push**
- Commit locally as often as needed and push only when a Strike or pull request is ready to close: the push runs the full gate.
- Run `docker ps` first and stop (not remove) any Spoke you started, so at most 2 run and the gate's `vde-python` has a slot (Rule K).
- `.git/hooks/pre-push` and `pre-commit` are symlinks to `githooks/`; a linked worktree runs the pushing worktree's own `githooks/proof-of-life-hook.zsh`, so a branch's gate logic applies without a reinstall.
- Judge a push by the remote sha (`git ls-remote origin <branch>`), then `docker builder prune --all -f`.

**Releases**
- Chain: bump the version, `develop` to `stable` (promotion pull request, merge commit), `stable` to `main` (promotion pull request, merge commit), then `gh release create <tag> --target main`, with the User's written approval at each outward step. Verify the tag points at the tip of `main` before creating the Release.
- After the push to `main`, `git ls-remote origin main stable` must show the same sha; if `stable` did not move, start with `.github/workflows/update-stable-alias.yml`.
- No early release: never ship a partial release, or release to escape a failed gate or red CI. Stop, tell the User, fix on `develop`, and wait.

**Tools you may need**
- **What already measures what.** The run history is `vde-test-history.jsonl` in the git common directory, one line per suite per run (#779). `bin/vde-test-report.zsh` reads it for the slowest suites, the flakiest ones, the run-time trend and the pipeline duration. The gate prints a line per step and a PROOF OF LIFE TIMING table; since #841 each gate step's time is saved in `vde-gate-history.jsonl` next to the suite history (the PROOF OF LIFE TIMING table is still printed too). Timing facts (#774): on 2026-12-02 a full-tier gate took about 1100 s and the Proof of Life about 930 to 944 s of that; the suites run in parallel, so their wall time is far below the sum of their seconds. Rule: before you say a measurement does not exist, check the repository and `docs/development/testing.md`.
- `bin/generate_video` makes GIFs of terminal sessions with VHS (installed from the Charm apt repository, with `ttyd` and `ffmpeg`; the User runs the apt steps). Check a GIF by extracting several frames (`ffmpeg -i x.gif -vsync 0 f_%03d.png`), never only the first.
- The role skills in `.gemini/SKILLS/` (reviewer, coder, tester, planner, scout and the rest) are procedures; run the reviewer before every commit.

## 12. Starting the next session

Begin with sections 1 and 5 of this file, then run the startup ritual (main agent only). One-line starters the User can paste into a fresh session:
- `Read .gemini/STATE/handoff.md, then start #843 part 3, the reaper and the detector.`
- `Read .gemini/STATE/handoff.md and start #823, the standards map.`
- `Read .gemini/STATE/handoff.md and start #815, the threat model.` (its own new session; the document is private)
- `Read .gemini/STATE/handoff.md and start #801, the security and vulnerability scanning work.` (its own new session; output is private)

**This is the Way.**
