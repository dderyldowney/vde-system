# VDE Session Handover: 2026-12-16
# @shared-law (Forge Component)

> **Handing over to another agent? Start with `.gemini/STATE/handoff.md`:** the rules, the current state, the sequence and the traps, written for any AI agent. Verify its facts with the commands it gives.

State snapshot: 2026-12-16

## Paired Update Policy
This file is one half of a pair with [plans/session_handover_remediation.md](../../plans/session_handover_remediation.md). A change that touches either file MUST touch the other in the same PR, so accomplishments (here) and outstanding debt (there) cannot drift apart. `bin/paired_update_enforcer` (CI workflow "Paired Update Check") compares the files a PR changed against its base and fails when only one of the two changed.

## SOVEREIGN STATE
- **Baseline**: 1.5.7 (Sovereign Baseline) — RELEASED 2026-11-21, tag 1.5.7 on `main` (daffb810; code baseline `c4560371`): https://github.com/dderyldowney/vde-system/releases/tag/1.5.7
- **develop**: read the tip with `git log -1 origin/develop` (advances past the 1.5.7 roll as code and doc PRs merge)
- **main**: `daffb810` (production — 1.5.7, Merge PR #675 stable → main)
- **stable**: read the tip with `git ls-remote origin stable`; after the 1.5.7 release it equalled `main` (PR #674 rolled develop into it at 66a04308; the Update Stable Alias workflow then reset it to `main` on the #675 push). `stable` is for release plus updates; it may sit ahead of `main` between releases.
- **Status**: 100% GREEN
- **Heartbeat**: 6/6 scenarios, 73/73 steps
- **Gospel Audit**: GOSPEL-SUCCESS
- **Ownership tags (Signet #802, in progress)**: PR 1 puts an ownership tag on every tracked text file in `configs/`, `conductor/`, `plans/` and the repository root and makes the audit judge those places; the checks that each tag is the RIGHT owner follow in PR 2 and PR 3. Merged on 2026-11-30: #807 (USB remap helper now zsh) and #809 (`githooks/gate-tree.zsh` mode 100755).

## NEXT STRIKE
Done as of 2026-11-21: 1.5.7 released; `vde upgrade` (#679), the 1.5.7 record (#678), the state files (#681, #686), the `vde upgrade` review fixes (#684, Signet #683) and two develop -> stable rolls without a release (#682, #687). Since then (2026-11-22): the fail-closed audit and check scripts (#724, Signet #719), the security process (#738, Signet #736) and the private security directory (#739, Signet #737: the Forge creates `~/.vde-security/`, or the path in `VDE_SECURITY_DIR`, with mode 0700 through `lib/vde-security-dir`, called from the Sovereign Audit; nothing on the student install or upgrade path calls it), and the coverage job that fails when a test fails (#725, PR #743; that coverage job was retired in #875, zsh coverage is not measured). This state refresh is Signet #740. VERIFY with `gh pr list --state merged --limit 10` before relying on this line.
Also done since: #817 (Signet #777 step 2, 4-space indentation), #820 (Signet #818, `bin/generate_video`) and #828 (Signet #821, the test-first evidence rule, pinned by `tests/unit/test-first-commit-order.test.zsh`). Signet #829 (the agent state files, PR #831) adds the standing decisions, the working practice and the sync procedure to `.gemini/STATE/handoff.md`. #834 (merged in PR #835): the push gate enforces the private-word check under its scratch HOME, and every suite that runs the real gate is hermetic. #832 (merged in PR #838): the mantra is a binding principle in every file agents load. #841 (merged 2026-12-03): the push gate records every gate step's time (audit, Proof of Life total and each scenario, documentation audit) in the run history `vde-gate-history.jsonl`, and the test report shows a trend per gate step. #845 (issue #842, merged 2026-12-03): CI package installs go through one shared script `.github/scripts/ci-apt-install.py`, and the CI bash bootstrap exception is retired. #846 (issue #844, merged 2026-12-03): clean as you go and isolation are recorded for every agent. These state files were refreshed again in Signet #851, after #853, #855 and #858 in Signet #860 (#861), and aligned to the updated work order in Signet #862. #853 (issue #843): the age-based reaper for scratch left by killed runs. #855 (issue #843): the isolation-leak detector `bin/vde-sandbox-detect.zsh` and the nine leaks it found, eight of them fixed (the ninth, the real permission change in `tests/unit/vde-build-cache.test.zsh`, was fixed in #865 (issue #864), which closed #843). #858 (issue #856): the build cache of the frequently used images is kept warm (cap 7722MB) and trimmed by age and by disk usage; the Proof of Life takes 577 s against about 910 s. #859 (Signet #857, Mandate E wording, with the remaining rule documents aligned) and #869 are merged.
Since 2026-12-06: #877 removed the remaining coverage claims from these state files; #878 made the pull request report name which review sentinels reviewed the current head; #882 added the mutation harness and proved it on its own suite and the sentinel report; #883 put the gate and the runner timing code under it; #884 adopted `plans/VDE-SYSTEM-TEST-SUITE-REFACTORING.md` as the one work order for the testing refactoring; #886 (closes #885) put the Project lifecycle into the Strike steps (item at the Signet, the PR added to it, Waiting on = You before the halt, Done at the merge). Work on tests, the gate, the runner or the CI test jobs starts from the refactoring plan, and #778 and #779 are item TS-10 on its board.
Since 2026-12-10: #889 enforces the unit suite time budget (150 s) with a justification list and #892 the full tier budget (1500 s) in the pre-push gate; #893 added the size checker `bin/vde-test-size.zsh` (containers, network, sleeps) with a shrink-only exceptions list; #894 and #898 made `shibboleth-check` and `git-fixture-isolation` fast (CI 212.8 s to about 21 s and 397 to 538 s to about 101 s) and emptied the budget exceptions list; #900 carries the test run history between CI runs (`bin/vde-test-history.zsh`, bounded and size-checked) and with it #779 is closed. #891 is one terminology rule for every agent; #896 names the owner as code owner (`.github/CODEOWNERS`, closing #826); #897 is the GitHub writes rule (edits and comments through the REST API, reads with `--json`, because the installed `gh` 2.45.0 fails on whole-item loads); #899 recovers the CI zsh install when apt shows no install candidate; #901 and the 2026-12-10 deletion of the public GitHub Project board leave the private Project as the only project in scope. #902 (merged, Refs #778) adds the exact-second and sub-second upper-bound kind to the size checker; #904 (merged, Refs #856) makes the push gate record Docker's build cache size before and after the Proof of Life (outside the timed step, under a deadline); #905 (merged) adds `bin/vde-pol-cache-report.zsh`, a read-only report on whether slow Proof of Life runs start with a smaller cache (it says too few readings until the gate has run for a few days with #904); #903 refreshed these state files. #778 was kept open for the table of the ten determinism rules (each enforced by a named check or kept as a review rule) and a killed mutant for each enforced rule (the layer-removal proof); both are done, see the baseline-study bullet of 2026-12-12 to 2026-12-14.
Since 2026-12-12: 2026-12-12 to 2026-12-14: the test-health baseline ran and the baseline study is complete (the last 50 failed CI runs classified, literal pins, mutation coverage and timing variance measured, the ten determinism rules tabled on #778, the project scored against the outside benchmarks; the notes and the ranked list stay private). Adoption order the User set: the Dependabot commit-message setting (#911), the pull request template with RED and GREEN (#908), then actionlint and yamllint in CI (done, #922). Also merged: #909 (killed mutants for determinism rules 4 and 7), #910 (one worktree per Strike branch, and `bin/vde-run-touched-suites.zsh`), and the push gate work #913 (commits the remote already holds are not certified again), #915 (the hook fetches the remote first), #917 (the Proof of Life keeps its build cache between gates, gate-only cap 16000MB; about 320 s warm and 600 s cold) and #920 (a changed base image is built under a private tag and checked; the gate never touches `vde-base:latest`, but the Proof of Life still rebuilds `vde-python:latest` on the local Docker: an open gap, parked). The active-use loop (a scheduled report whose findings become Project items that only a pull request can close) is designed, not built (it attaches to #784; its first slice starts with the User's go-ahead); #801 and #815 stay PAUSED until the baseline is in active use.
Since then (2026-12-14, Refs #782): #921 (the state refresh, its review answered), #922 (`bin/vde-lint-yaml.zsh`: actionlint on the workflow files and yamllint on every YAML file but `templates/` as a blocking CI step, both at pinned versions through `.github/actions/lint-tools`; the nine errors the old advisory step hid were fixed; adoption step 3 is done), #923 (the review bot's body edit no longer cancels the push's `pr-evidence` run: it runs the real check in a group unique to its run, and `pr-evidence`, a required check, is never skipped, because GitHub counts a skipped job as a success) and #924 (`bin/vde-run-touched-suites.zsh` also lists a suite that reaches a file through a glob, and errs toward listing more). #925 gave the `lint-yaml` suite a `main()` entry point and #926 refreshed these files. 2026-12-15: #927 (a kill's "first failure" in `bin/vde-mutate.zsh` is the first line that starts with a failure marker, not a passing line that mentions the word), #928 (every determinism rule names its enforcer, and #778 is closed), #929 (the push gate hands its resolved real home to the scratch reaper, so the reaper now runs inside the gate) and #930 (agent rules that contradicted each other or named things that do not exist were fixed, pinned by `tests/unit/agent-rule-conflicts.test.zsh` and a mutation catalogue). The rules the process depends on are now written down: `.gemini/RULES/workflow.md` holds the merge protocol (the approval is exactly `approve merging #N at head <sha8>`), pull request evidence, review bot findings, tests that must fail for the right reason, and gates and commits; `.gemini/STATE/handoff.md` holds the CI and settings lessons, asking and parking, and reporting. Three repository rulesets protect the branches: two require `pr-evidence` (and `paired-update` on `develop`) and all three block deleting `develop`, `main` and `stable`, with no bypass; see `.gemini/STATE/handoff.md` section 7.
Since then (2026-12-15 to 2026-12-16): #931 wrote down the rules the process depends on and refreshed these files; #932 the rule that waiting on CI and the gate is done by a background watcher; #933 the refactor evidence ruling, the third ruleset and the definition of active use; #934 the schema suite asserts that the validation function exists with one real check; #936 each diagnostic needle is built from the checker's message builder; #939 (closes #935) one shared helper library `tests/lib/wiring-check.zsh` with its own suite and a mutation catalogue `tests/mutations/wiring-check.mut` (10 unit suites rewired onto it with identical output, independent wording pins added to five suites); #941 states the standing order in the Testing Policy that suites read as living documentation (a feature with scenarios, display text apart from the check code, a guide line only when a test backs it, no mythos wording in display text), pinned by `tests/unit/living-documentation-wiring.test.zsh`. The rulesets `defaults` and `pr-evidence on main` both carry `non_fast_forward` (listed live on 2026-12-16; the rule was proven with a throwaway ruleset). NOT built yet (#937 stays open): the scenario vocabulary, the markdown formatter, the guard against trivial checks and the conversion of the existing suites; the guides are still produced by `tests/scripts/generate_user_guide.py` from hand-written introductions. #940 (a roadmap feature that reports which steps are done) is open.
Since then (2026-12-17 to 2026-12-29): #943 `bin/vde-guide-roadmap.zsh` reports which steps of the guide-generation plan are done; #944 every shell line is indented by 4 spaces and all of them are checked; #945 the shared vocabulary `tests/lib/suite-vocabulary.zsh` lets a suite read as living documentation (the conversion of the unit suites, #937, continues); #949 (closes #947) `vde init` says that the SSH key sync can rebuild the vde-base image and take several minutes, shows its output and stops with an error naming the exit status when the sync fails, and Proof of Life Lifecycle Step 1 requires that notice (catalogue `init-ssh-visibility`); #950 (closes #948) the owner's order of 2026-12-29 that every agent adds a refactoring pass to the code it generates (cleaner, more readable, more efficient, never weakening a test) is in `.gemini/instructions.md`, `.gemini/RULES/testing.md` and item 12 of `.gemini/RULES/testing-preamble.md`, pinned by a wiring suite and the catalogue `refactor-pass-rule`. #953 (closes #671, refs #538) `vde add` checks the alias and takes its `.bak` snapshot inside the global registry lock, so two simultaneous adds of one alias cannot both win; the SSH port allocator `find_available_ssh_port` reads the registry before any lock or probe, records its owner pid at once, gives back the lock of a failed probe and reclaims abandoned port locks (`vde_port_reap_stale_locks`, grace `VDE_PORT_LOCK_GRACE`, default 120 s), and `find_available_port` in `lib/vm-common`, a second copy of it, now calls it (suite `tests/unit/vde-add-allocation.test.zsh` with a real two-process alias race, catalogue `add-allocation`). Issue #538 was closed by a closing keyword in #953 and reopened: only its items 1, 6 and 7 are done. By the owner's order of 2026-12-29 the Sourcery review is set aside (its budget is spent); the other sentinels still count. Unverified: the original init wait was traced to the silent base rebuild by reading the code and was not reproduced on a real build.
**NEXT ACTION: the baseline study is complete (2026-12-14); #801 and #815 stay paused until the baseline is in active use (details in `.gemini/STATE/handoff.md` section 5). Next, its own Strike started only with the User's go-ahead on its first slice: the active-use loop (attached to #784); adoption step 3 is merged in #922. Any other item is also its own Strike, started only with the User's go-ahead. #843 is closed (the sandbox #849, the per-suite check #850, the reaper #853, the detector #855 and its last leak fix #865, merged for issue #864); the build-cache policy (#858) is merged. #859 (Mandate E wording, Signet #857) and #869 (the workflow event-type fix, issue #868) are merged. The state files were refreshed on 2026-12-14 (Refs #778; earlier refreshes Signet #887, #870 and #866).** Ask the User before starting anything not listed. The full order of work, the standing decisions and how these files are kept in sync with an agent's private memory are in `.gemini/STATE/handoff.md` (sections 5, 9 and 10).
**Active workset (the User, 2026-12-11): bring the whole project into conformity and compliance before product work resumes. In scope: dependency and vulnerability scanning, secret scanning and an SBOM on every merge (#801 the scanner standard, #836 the shared findings and SBOM format, #815 the threat model), the standard community and release files (#824 CONTRIBUTING, #825 CODE_OF_CONDUCT.md, #827 a root CHANGELOG.md, #823 the standards map; #826 CODEOWNERS is done), and the support infrastructure (tests, gate, CI, reporting, Project tooling) that turns this into a usable toolset. Agreed order: #801 and #815 each start in their own new session (their output is private; issues and pull requests stay neutral); the community files go in one pull request, one commit per item. Decision (the User, in writing, 2026-12-11): required code-owner review is not used, because there is one code owner and GitHub does not let a code owner review their own pull request; CODEOWNERS stays a review request only until a second maintainer joins. Test-health baseline (the User, 2026-12-11; done 2026-12-14, see the completion record above): a read-only study that classifies the last 50 CI failures (defect, infrastructure or flake), counts suites that pin literal prose, dates or counts, lists tools with no mutation catalogue and ranks suites by timing variance, ending in a ranked list of brittle spots with evidence. It also tests two hypotheses, not decisions: for each failure and brittle spot, whether a named conventional tool would have prevented it (free local tools or GitHub-native features only), and how the project scores against an outside benchmark (the OpenSSF Scorecard and the NIST secure software development framework; sources checked before anything is adopted), with the expectations of a developer joining from any firm (reproducible setup, branch and commit conventions, CI, test strategy, review, security basics, release engineering, documentation, governance files) and DORA-style health measures as the checklist. The User decides adoption per tool.**
**Next (the User, 2026-12-14): the baseline study is complete; #801 and #815 stay paused until the baseline is in active use (details in `.gemini/STATE/handoff.md` section 5).**
Queue, in the User's order:
1. #854 (independent pull request reviewers so no single bot's cap leaves a pull request unreviewed, starting by classifying a sample of resolved review threads), #830 one loud command that runs the suites that police the tree, #833 a stale-state report at session start, then #836 the reporting and file-format contract that the security scans share.
2. A general private-information scan (its own Strike, covering every commit of a push range), then a change of evidence format (its own Strike: the behaviour story per check in commits and pull requests, the full literal output collapsed in the pull request).
3. #823 the standards map, then one pull request that conforms the community files (#824 CONTRIBUTING, #825 CODE_OF_CONDUCT.md, #827 CHANGELOG.md; #826 CODEOWNERS is done in #896).
4. #815 the threat model and #801 the scanner standard, each in its own new session; then #802 PRs 3 and 4, #777 step 3, #814 and the #804 umbrella. The 1.5.8 security release (strictly security-related work, details private until shipped) resumes after the security preflight passes; 1.5.9 is the docs release.

Done and not in the queue: #837 (merged in PR #841), the push gate's per-step timing in the run history.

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

Everything below this line is HISTORY (2026-11 and earlier), kept for the record only. It is not a work queue: the current state and the order of work are in the sections above and in `.gemini/STATE/handoff.md`.

## HISTORY: USB hardware access for embedded work (done)

Students plug development boards into the Hub and use them from inside a Spoke.

- **PR #527** (Signet #526) — USB serial passthrough for `python`, `rust`, `c`, `cpp` ✅ MERGED
- **PR #529** (Signet #528) — stable per-port device names ✅ MERGED
- **PR #535** (Signet #533) — the `embed` Spoke: Python, C, C++, Rust, full LLVM suite ✅ MERGED
- **PR #536** (Signet #534) — ten defects in `vde add` / `vde uninstall` ✅ MERGED

Boards surface as `/dev/ttyUSB<n>` and `/dev/ttyACM<n>`: eight and four slots, hotplug tolerant, enumerated device-cgroup rules (no wildcards), stable names under `/dev/vde/by-port/` keyed to the physical socket. See `docs/guides/usb-serial-boards.md` and `docs/guides/embedded-development.md`.

## DEFERRED: #539 (hardware-gated)

- **#539** — USB debug-probe access (SWD/JTAG) for `vde-embed` only. Grants bus 1 (128 enumerated rules on major 189) plus `/dev/bus/usb:ro`; bus 7 (the T2 virtual controller holding every internal device) stays kernel-refused. Includes udev rules installed on the Hub and `devuser` added to `dialout` and `plugdev`. **Gated on an STM32F3DISCOVERY arriving 2026-10-12 to 2026-10-14**; the mechanism is provable before then, the probe-specific behaviour is not.

## OPEN, DEFERRED BY THE CLAN LEADER

Not actionable until open issues are reviewed as a set:

- **#530** Gospel audit's script check silently skips on a stale doc path
- **#531** `templates/compose-language.yml` has drifted from its 32 generated files
- **#532** `dns-check` shifts argv the dispatcher already consumed
- **#537** the Proof of Life never builds what it adds, leaving add→create uncertified
- **#538** 17 deferred findings from the #534 review
- **#540** this handover refresh

Pre-dating the programme: **#441** function-trace JSONL export, **#442** Ollama daemon connection.

## RECENT STRIKES (1.5.6 Sovereign Baseline)
- **PR #462** — chore(release): VDE 1.5.6 Sovereign Baseline ✅ MERGED
- **PR #460** — fix(docker): pre-create host projects/data/logs dirs to prevent root-owned bind mounts ✅ MERGED
- **PR #458** — fix(docker): stop entrypoint from corrupting host docker.sock group ownership ✅ MERGED
- **PR #455** — feat(base): inject TERM override for ghostty into devuser ~/.zshrc ✅ MERGED

## PRIOR STRIKES (1.5.5 Sovereign Baseline)
- **PR #452** — docs(wsl2): establish WSL2 locks remediation plan and test coverage ✅ MERGED
- **PR #427** — fix(ci): resolve prune syntax error and add Bot Feedback Mandate ✅ MERGED
- **PR #425** — release(vde): bump to 1.5.5 Sovereign Baseline ✅ MERGED
- **PR #423** — fix(docs): correct docs/operations/ to match implementation ✅ MERGED
- **PR #422** — fix(docs): correct docs/reference/ and docs/api/ to match implementation ✅ MERGED
- **PR #419** — fix(governance): reconcile vde-spec.md with implementation reality ✅ MERGED
- **PR #417** — chore(docs): update development docs to current state ✅ MERGED
- **PR #415** — chore(docs): update PROJECT_STATUS.md Proof of Life date ✅ MERGED
- **PR #411** — chore(docs): update SECURITY.md to 1.5.4 Sovereign Baseline standards ✅ MERGED
- **PR #409** — fix(docs): purge stale 1.5.2 references and update session handover ✅ MERGED
- **PR #408** — fix(docs): purge stale 1.5.2 references ✅ MERGED

## BRANCHING STRATEGY
Feature work on `develop` → merge to `stable` (QA) → merge to `main` (Release)
Retag + GitHub Release always on `main`

## TAGS POLICY
Tags (X.X.X) and GitHub Releases occur EXCLUSIVELY on `main`. No tags on `develop` or `stable`.

## NEXT STEPS
- Forge standing watch on `develop`

## DEFERRED: #441 and #442 (after the queue above)
- **#442** — feat(forge): establish canonical connection to local Ollama daemon
- **#441** — feat(governance): enhance function-trace with JSONL export and secure dry-run

**This is the Way.**

## PENDING WSL2 LOCKS REMEDIATION (Longterm Wait)
**Status:** Deferred pending WSL2 beta tester volunteers

### Completed
- Tactical sweep updated to clean queue directories
- 5 scenario test coverage for WSL2 lock conditions
- 12 WSL2 test step definitions added

### Deferred (awaiting WSL2 beta testers)
- WSL2 environment detection (`lib/vde-constants`) — cannot safely implement without WSL2 test environment
- Enhanced `zshexit` hook — race condition risks without WSL2 testing
- Pre-flight lock health check — premature cleanup risks without WSL2 environment
- Root `bin/vde` caller ID check — WSL2-specific logic not yet validated

**Volunteers needed:** WSL2 users to test and validate lock robustness fixes.

**This is the Way.**
