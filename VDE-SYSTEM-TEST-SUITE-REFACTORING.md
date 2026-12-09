# VDE-SYSTEM Test Suite Refactoring Work Order
<!-- @forge (Governance Sentinel) -->

**Purpose:** What still has to be done to make the VDE-SYSTEM test suite complete, honest, and industry-correct. This file is the **driver** of the testing refactoring: every agent that works on tests, the gate, the runner, the mutation catalogues or the CI test jobs reads it at session start and works from its status board (section 6).
**Supersedes:** `VDE-TEST-REMEDIATION-WORK-ORDER.md` (Dec 8, written from a shallow GitHub clone; that file is not in this repository). This version is based on the local checkout.
**This file is temporary.** When the refactoring is complete (every box of section 8 is true and TS-22 is done) the file and every pointer to it are removed in one closing pull request. Agents and humans alike: do not link to it from anything permanent, and do not rely on it after that PR. Anything lasting that it taught goes into `docs/development/testing.md` first (TS-22).
**Primary source of truth** for the test suite refactoring (owner's ruling, 2026-12-09): when this file and any other plan, handoff or note disagree about the refactoring, this file is corrected or the other is, in the same pull request; nobody works around it.
**Snapshot:** branch `feat/781-gate-mutants`, last pushed head `1762925a`, PR #883 open against `develop`. `develop` is `1cef9809` (PR #882 merged). First surveyed 2026-12-09; revised the same day after every claim was re-checked (section 1).

## How to read this document

**Verification labels.** Every finding carries one of these:

- **[CHECKED]**: read directly from files in the local checkout with grep, ls, wc or sed. Nothing was executed.
- **[RUN]**: a command or test was executed locally and its output read.
- **[CI]**: read from the log of a GitHub Actions job on PR #883 (run 48381073149 and its successors). The job and the number are named.
- **[NOT EXECUTED]**: no test, make target, or CI job was run. Nothing here says what passes today or how long it takes.
- **[UNVERIFIED]**: inferred or not confirmed. Confirm it before acting on it.

**Not covered by this survey:**
- I did not read the product code in `bin/` (67 files, 14,046 lines) or `lib/` (37 files, 13,633 lines) [CHECKED: counts]. This survey audits test wiring and tooling. It cannot say which product behaviours lack a test. TS-07 produces that answer.
- Repository settings (branch protection, required checks, secret scanning, Dependabot state) are not visible from files.

**Rules for whoever implements this (every agent, however activated):**

1. Follow the repo's own rules exactly: `CLAUDE.md`, `AGENTS.md`, `.gemini/instructions.md`, and the Testing Policy in `docs/development/testing.md`. They override anything below if they conflict. Sub-agent prompts for code work begin with the security preamble and then the testing preamble.
2. **Implement, do not remove.** If a test, target, or suite is broken or unwired, make it real. Deleting is allowed only with a written reason in the PR, and never for security tests.
3. Test-first. Each item has a RED/GREEN plan. Show the literal RED output before the fix and the literal GREEN output after it, in the commit message and in the PR, as the PR evidence check expects.
4. One item per PR, using the repo's `Refs #NNN` convention. Do the paired updates listed on each item. The Strike protocol applies (issue, branch, PR, written approval naming the head sha before any merge). **No new GitHub issue is opened without the owner's approval:** an item with no issue number below waits for that approval.
5. A guard is proven by a mutation (testing.md "Mutation checks (binding)"). When an item adds a guard, add its mutants to a catalogue in `tests/mutations/`.
6. A check that reports a measurement must be shown to measure (testing.md, binding). A target that prints success must be able to print failure.
7. If a finding turns out wrong, record that in the PR and fix this document in the same PR. Do not work around it.
8. **Update the status board (section 6) in the PR that changes an item's state.** A state is "Done" only when the item's acceptance is met and the CI evidence is read from the job log, not inferred from a green tick.
9. Before a push, run the suites that police the files you touched, not only the suites you wrote (#830). The pre-push gate runs them, and it refused PR #883's first push for exactly this (lesson L5).
10. A mutation catalogue is run with the CI environment before it is trusted (lesson L1), and each kill's first failure line is read (lesson L2).

## 1. Corrections to the earlier reports and to the first version of this document

| Earlier claim | Corrected finding |
|---|---|
| "All 5 integration suites are wired to nothing." (Dec 8) | **Wrong.** [CHECKED] `make test-integration` globs `tests/integration/*.sh` and `*.zsh`, so it runs all five locally. `tests/run-sovereign-tests.zsh` (line 933) also runs `vm-lifecycle-integration.test.zsh` in CI, and deliberately skips suites that call `docker run/start`. The real gap is narrower: the other four are in no CI job. See TS-05. |
| "BDD is not in CI at all." (Dec 8) | **Partly right.** [CHECKED] The pre-push gate (`githooks/gate-tree.zsh`, `_gate_behave`) runs `python3 -m behave` on one feature, `proof-of-life-the-contract.feature`. No workflow under `.github/workflows/` mentions `behave`, and the runner does not either. The other 33 feature files and most of the 161 scenarios are not run by the gate or by CI. See TS-04. |
| "43 step modules" (first version of this document) | **Wrong.** [CHECKED] `tests/features/steps/` holds 30 Python modules (33 `.py` files under `tests/features/` including `environment.py` and the package files). |
| "Snapshot: 1 commit ahead of origin" | Outdated. [CHECKED] `git rev-list --count origin/feat/781-gate-mutants..HEAD` is 0: `1762925a` is pushed. |
| B2: "I grepped the runner only for the word integration. Confirm before building" | **Now confirmed.** [CHECKED] `jupyterlab-spoke`, `runner-timing-docker`, `spoke-smoke-matrix` and `tech-stack-empirical` are named nowhere in `.github/`, the runner, `githooks/`, `bin/` or the Makefile. They are reached only by the `make test-integration` glob. |
| C: "#778 and #779 are the issues that track the unenforced rules" | **Incomplete.** [CHECKED] `gh issue view`: #778 and #779 are both **CLOSED**, yet `docs/development/testing.md` still says "Planned (#778)" for the test-size rule check (lines 33 and 194) and "budgets are not yet enforced ... Planned (#779)" (lines 81 and 206). The enforcement was not built. See decision D-1 in section 9. |
| "Every one of the 126 mutants targets test tooling, the gate, the runner or docs" | **Confirmed.** [CHECKED] by the FILE column: `bin/vde-mutate.zsh` 26, `githooks/gate-tree.zsh` 20, `lib/vde-gate-commits` 19, `lib/vde-pol-stamp` 18, `tests/run-sovereign-tests.zsh` 17, `githooks/proof-of-life-hook.zsh` 12, `.github/workflows/vde-ci.yml` 5, `bin/vde-pr-reviewers.zsh` 5, `.gemini/RULES/testing.md` 2, `docs/development/testing.md` 2. No product file. |

Findings that were checked and **stand unchanged**: 105 unit suites, 5 integration suites, 34 features, 161 scenarios [CHECKED]; 126 mutants in 5 catalogues (`gate-hook` 32, `gate-runner` 17, `gate-stamp` 37, `pr-reviewers` 8, `vde-mutate` 32) [CHECKED]; `tests/security/` absent and `make test-security` loops over nothing [CHECKED, recipe at Makefile line 63]; the eight dangling script paths in the Makefile (listed in A2) [CHECKED: each path tested with `-e`]; `tests/README.md` 683 lines and `tests/GITHUB_CI_RESTRICTIONS.md` 124 lines, both naming absent scripts, the latter claiming "158/158 scenarios passing" [CHECKED]; `yamllint ... || true` at `vde-ci.yml` line 110 [CHECKED]; `summary` needs `[lint, sovereign-tests, mutation-checks, image-build]` (line 301) and not `security` [CHECKED]; no `# CATEGORY:` header in any unit suite [CHECKED: 0 of 105]; `tests/performance/` holds one file and no baseline logic [CHECKED]; no fuzz or property-based tests [CHECKED]; `tests/compatibility/run_all_shells.zsh` is run only by `make test-compatibility`, not by CI [CHECKED]; benchmarks are not in CI [CHECKED]; `shfmt` is installed in the lint job (lines 84 to 86) and never run [CHECKED]; no `sarif` in any workflow file [CHECKED]; every action is pinned by tag (`actions/checkout@v7`, `github-script@v9`, `action-semantic-pull-request@v6`, `claude-code-action@v1`) [CHECKED]; the 15 largest product files and their line counts [CHECKED: `wc -l`]; `UNIT_SUITE_BUDGET_SECONDS=150` and `FULL_TIER_BUDGET_SECONDS=1500` in `tests/test-policy.conf` [CHECKED].

## 2. What is done (do not redo)

[CHECKED] against `docs/development/testing.md` ("Which layer enforces which rule") and the files:

- **Mutation testing engine and catalogues (#781, #879 phases 1 and 2).** `bin/vde-mutate.zsh` plus 5 catalogues in `tests/mutations/` holding **126 mutants** (merged part: PR #882; the gate catalogues: PR #883, open). They run as a matrix job `mutation-checks` with one runner per catalogue file and `fail-fast: false`, and that job is in `summary: needs:`, so it gates, and a cancelled job fails the summary. `tests/unit/vde-mutate.test.zsh` (T19c) fails when a catalogue file in `tests/mutations/` is not named in the matrix. The mutator is mutation-tested by itself.
- **CI results of the phase 2 catalogues** [CI, PR #883, head `1762925a`]: `gate-stamp` 37 of 37 killed in 13.3 s (leg 1m01s); `pr-reviewers` 8 of 8 (63.7 s, leg 1m24s); `gate-hook` 32 of 32 in 405.6 s (leg 7m11s), no kill by timeout, each kill's first failure names its own guarding case; `gate-runner` 16 of 17 in 685.0 s (leg 12m00s): **`RT-TOTAL-NOT-SUMMED` survived** (finding F-1 below). `vde-mutate` leg (14m02s, the longest): **31 killed of 31 tried, 0 survived, 1 stale** in 756.9 s (`VM-HOME-NOT-ISOLATED`, finding F-4). One kill is by timeout by design: `VM-DEADLINE-REMOVED` removes the deadline, so the only way to kill it is the hang that the case `T12` detects (its first failure is `T12`, exit 124).
- Flake rerun with FLAKY report, run history (`vde-test-history.jsonl`), repeat-flake threshold and quarantine file, history report (`bin/vde-test-report.zsh`, with DORA-style delivery health), gate step history, JUnit output, CI job summary with per-suite budget status.
- Suite discovery with a test that proves nothing is skipped (`test-runner-coverage.test.zsh`), parallel unit pool, per-suite scratch cleanup, sandbox (`bin/vde-sandbox`), reaper, isolation-leak detector.
- Two-tier pre-push gate with stamps. PR evidence check workflow. Test-first commit-order check. Policy numbers pinned to `tests/test-policy.conf`.
- Interrupt handling of the pre-push hook is tested both ways: the hook alone (cleanup and message) and the whole process group (a hung check is stopped; `group TERM` and `group INT` cases, run under `setsid`, SKIP with a stated reason where `setsid` is missing).
- 105 unit suites, 5 integration suites, 34 `.feature` files, 161 scenarios, 30 step modules.

**Observation that shapes the plan.** Every one of the 126 mutants targets test tooling, the gate, the runner, workflow wiring or docs. **None targets product code** (`lib/vde-parser`, `vde-core`, `vm-common`, `vde-ssh`, `vde-docker`, or anything in `bin/` that users run). Mutation testing proves the harness bites. It does not yet prove the product tests bite. TS-08 addresses this.

## 3. Lessons that bind new work (each was found by running something, not by reasoning)

- **L1. Run a catalogue with the CI environment before trusting it.** CI exports `VDE_ROOT_DIR` for the whole job, and the unit suites test the tree it names. The first CI run of the gate catalogues killed **0 of 37** mutants (every one "SURVIVED", 0.5 s each) while the same catalogue killed 37 of 37 locally. The harness now sets `VDE_ROOT_DIR` to the scratch copy (case T31, mutant `VM-ROOT-DIR-NOT-POINTED`). Any new catalogue is run locally with `VDE_ROOT_DIR="$PWD"` exported, and the CI leg's log is read. [RUN and CI]
- **L2. A kill is evidence only when the first failing line names the right case.** Read each KILLED line's first failure. A kill by a case that fails for every mutant is not a kill that counts, and a kill by timeout counts only when the mutant is one that can only be detected by a hang (`VM-DEADLINE-REMOVED`, first failure `T12`). [CI: 0 kills by timeout in `gate-hook`, `gate-stamp`, `gate-runner`; 1 by design in `vde-mutate`.]
- **L3. A test that skips on the CI host proves nothing there.** `RT-TOTAL-NOT-SUMMED` was killed locally by case 5c, which runs only when a decimal-comma locale (`en_DK.utf8`) exists. CI has none, so 5a to 5d skip and pass, and the mutant survived. The fix is a case in the default locale (`1e2`). The same exposure exists wherever a suite SKIPs for a missing locale, compiler, `setsid`, `python3` or `GH_TOKEN` (TS-20). [RUN and CI]
- **L4. A suite that judges a mutant must run in seconds.** A mutant costs one suite run, and CI gives each run 120 s. `pre-push-gate-commits.test.zsh` took 130 s because zsh runs a trap only when its foreground child ends and the test released the blocked stub after waiting for the hook; releasing it right after the signal gives 9.6 s with the same cases passing (171 before and after). [RUN]
- **L5. The gate runs more suites than the ones you wrote.** The first push of PR #883 was refused: `gate-private-markers` (rule G11: a suite that runs a gate must call `vde_test_env_clear_private_list`) and `paired-update-enforcer` (case 14c: a job name may not be an expression, so the matrix job keeps a static name). Both were found by the gate, not by the author's checks (#830). [RUN]
- **L6. Matrix legs are told apart by name in the UI, and the name is static.** The job is named `Mutation checks`; GitHub shows its legs as `Mutation checks (<catalogue>)` [CI: `gh pr checks`]. Required-check settings (TS-18) must name the legs that exist.
- **L7. Count with a fixed-string tool.** `bin/vde-mutate.zsh --check` over 124 mutants took 1:30.13 because `count_in` matched whole files as a zsh pattern; a fixed-string `grep -oF` takes 0.526 s. [RUN]
- **L8. Measure the wall time of a CI leg, do not estimate it.** The gate catalogues were estimated at about 20 minutes serially; the matrix legs took 1m01s (`gate-stamp`), 1m24s (`pr-reviewers`), 7m11s (`gate-hook`), 12m00s (`gate-runner`) and 14m02s (`vde-mutate`) [CI]. The longest leg has 16 minutes of headroom under the 30 minute limit. A new catalogue gets its own leg (TS-08).
- **L9. After editing a file that a catalogue mutates, run `--check` on every catalogue.** The unit suite checks every catalogue except `vde-mutate.mut` (a harness mutant would make that one look stale inside its own copy, which once produced eight fake kills), so a re-worded line in `bin/vde-mutate.zsh` left `VM-HOME-NOT-ISOLATED` stale and only the CI leg noticed. `zsh bin/vde-mutate.zsh --check tests/mutations/*.mut` takes 0.5 s. [CI and RUN]

## 4. Open findings

### A. Things that print success without proof (highest priority)

**A1. `make test-security` passes with no tests.** [CHECKED]
`tests/security/` does not exist. The Makefile loops over `tests/security/*.sh tests/security/*.zsh`, finds nothing, skips on the `-f` guard, and prints `✓ Security tests passed`. Zero tests run and the target reports success.

**A2. The Makefile calls scripts that do not exist.** [CHECKED] These paths are referenced and absent:

- `tests/integration/test_ai_api_integration.sh`
- `tests/integration/test_docker_lifecycle.zsh`
- `tests/integration/test_integration_comprehensive.zsh`
- `tests/integration/test_real_ai_api.sh`
- `tests/run-docker-free-tests.zsh`
- `tests/run-docker-required-tests.sh`
- `tests/test-bdd-in-container.sh`
- `tests/unit/test_vde_ai_api.sh`

Targets `test-ai-api`, `test-real-ai-api`, `test-docker-lifecycle`, `test-docker-free`, `test-docker-required`, `test-bdd` and `test-e2e` point at some of these. `make test-bdd` and `make test-bdd-no-build` cannot run (both call `tests/test-bdd-in-container.sh`).

**A3. Stale test documents.** [CHECKED] `tests/README.md` (683 lines) and `tests/GITHUB_CI_RESTRICTIONS.md` (124 lines) reference scripts that do not exist, including `tests/run-all-known-tests.sh`, `tests/bug-fix-validation.test.sh`, `tests/unit/vde-parser.test.sh`, `tests/unit/vm-common.test.sh`, and `tests/integration/vm-lifecycle-integration.test.sh` (each tested with `-e`: absent; each named in those two files).

**A4. Failure swallowed in CI.** [CHECKED] `vde-ci.yml` line 110: `yamllint ... || true`, in a step that runs under `shell: zsh {0}`.

### B. Tests that exist but do not run where they should

**B1. BDD:** one of 34 features runs in the gate; none run in CI. [CHECKED] See section 1.
**B2. Integration:** four of five suites are in no CI job (`jupyterlab-spoke`, `runner-timing-docker`, `spoke-smoke-matrix`, `tech-stack-empirical`). [CHECKED] Named nowhere but reached by the `make test-integration` glob.
**B3. Security job does not gate the summary.** [CHECKED] `summary` has `needs: [lint, sovereign-tests, mutation-checks, image-build]` (line 301). The `security` job (line 36, `bin/vde-security-audit.zsh`) is not in the list, so "CI Pipeline Passed" can show while the audit is red. Whether a red `security` check blocks merge depends on branch protection, which I cannot see.
**B4. Compatibility matrix is local only.** [CHECKED] `tests/compatibility/run_all_shells.zsh` is run by `make test-compatibility` and by no workflow.

### C. Rules written down but not enforced

All [CHECKED] against the "Which layer enforces which rule" table and the files:

| Rule | State | Issue (state) |
|---|---|---|
| Unit suite must not start a container, use the network, or sleep | Not enforced. Two known exceptions: `vde-agent-sock.test.zsh`, `spine-git-env-isolation.test.zsh` (testing.md line 33) | #778 (**closed**, work not done) |
| Time budgets (`UNIT_SUITE_BUDGET_SECONDS=150`, `FULL_TIER_BUDGET_SECONDS=1500`) | Reported in the CI summary but not enforced as a failure (testing.md line 81) | #779 (**closed**, work not done) |
| 4-space indentation | `shfmt` is installed in the lint job and never run | #777 (open) |
| Audit findings as SARIF 2.1.0 | No `sarif` anywhere in `.github/workflows/` | #784 (open) |
| Pinned test environment | Actions pinned by tag, not commit SHA | #780 (open) |
| Repeat-flake detection on CI | History file does not persist on a fresh checkout, so only the current run counts (testing.md: "a later step") | #779 (closed); flake tooling: #880 (open) |
| shellcheck | Referenced only in Makefile install hints, not run in CI | none |
| A mutation score may not drop; every suite declares its mutants | Planned (testing.md line 108) | #879 phases 5 and 6 (open) |

### D. Measurement gaps

**D1. No coverage figure and no substitute for product code.** [CHECKED] kcov does not support zsh (#874, closed), and the job is retired. Mutation (D2) is the intended substitute and does not yet reach product code. #881 (open) covers mutation score, traced reach and a rule-to-test map.
**D2. No product mutants.** [CHECKED] See section 2.
**D3. Suite categories not declared.** [CHECKED] 0 of 105 unit suites carry a `# CATEGORY:` header, so "105 unit suites" cannot be split into product, governance and tooling by tooling. An earlier estimate that about 40% are product-facing was hand-sorted, not derived.
**D4. Benchmark has no baseline.** [CHECKED] No `baseline`, `threshold` or `regress` logic in `tests/performance/` (one file, `benchmark_suite.zsh`). It is run only by `make test-benchmark`, which CI does not call. A performance regression cannot fail anything.
**D5. No fuzz or property-based tests.** [CHECKED] No hits in `tests/`, `lib/`, `bin/`. The natural-language parser (`lib/vde-parser`, 1,140 lines) is the obvious target.
**D6. Absent categories.** [CHECKED, weak evidence] Keyword hits in `tests/` are 0 to 3 files each for idempotency, rollback, migration, upgrade, resource exhaustion; 0 for stress, SBOM, contract and snapshot tests. A keyword miss does not prove absence. TS-07 settles it.
**D7. Product-to-suite map does not exist.** Nothing says which `bin/` and `lib/` behaviours have no test. This is the question "is the suite complete?" actually asks.

### E. Largest product files (priority order for TS-07 and TS-08)

[CHECKED, line counts only] `lib/vm-common` 1538, `lib/vde-parser` 1140, `lib/vde-core` 1138, `lib/vde-ssh` 1019, `bin/nuke-vde` 851 (destructive), `lib/vde-shibboleth` 727, `bin/vde-init` 681, `bin/uninstall-vm-type` 622, `bin/vde-health` 572, `lib/vde-docker` 550, `lib/vde-commands` 536, `bin/vde-set-projects-dir` 523, `bin/add-vm-type` 506, `lib/vde-actions` 499, `bin/vde-upgrade.zsh` 422.

### F. Found while building phase 2 (new)

**F-1. `RT-TOTAL-NOT-SUMMED` survives in CI.** [CI: `gate-runner` leg, "16 killed of 17 tried, 1 survived", `SURVIVED RT-TOTAL-NOT-SUMMED (gate-runner.mut:6, 37.7s)`] Cause (L3): the only case that checks the Total line's seconds, 5c, skips on a host without `en_DK.utf8`. A fix is committed locally and not yet pushed: case `1e2` in `tests/unit/runner-timing.test.zsh` (Passed: 38, Failed: 0 locally). Status board: TS-21.
**F-4. A stale self-catalogue mutant reached CI.** [CI: `vde-mutate` leg, `STALE VM-HOME-NOT-ISOLATED (vde-mutate.mut:11): text not found in bin/vde-mutate.zsh`] My own edit to the line the mutant targets (adding `VDE_ROOT_DIR=` to the suite launcher) made its FIND text vanish, and I had checked only the new mutant, not every catalogue (L9). Re-aimed locally: `--check` 126 mutants, 0 stale; the mutant is killed by `T7c` with `VDE_ROOT_DIR` exported. Committed locally, unpushed. Status board: TS-21.
**F-2. Closed issues whose work is not done.** #778 and #779 (section 1 and C). Decision D-1.
**F-3. This file was untracked in the repository root.** [CHECKED] `.gemini/instructions.md` says nothing AI-specific is added to the root; this file is a test-suite document, not an agent file, so the root is allowed. The owner approved committing it (2026-12-09) on the condition that it holds no private or security information (scanned: no email, home path, token or key; TS-01 reworded to be generic). It is committed together with the pointers to it in `AGENTS.md`, `.gemini/instructions.md`, `.gemini/RULES/testing.md` and `.gemini/RULES/testing-preamble.md`, on a branch of its own, referencing #879 (no new issue).

## 5. Work items

### Wave 1: make existing claims true

Nothing else is trustworthy until these land.

**TS-01. Implement `tests/security/` and make `test-security` fail closed.** (A1)
- Implement real suites. Do not delete the target.
- Candidate subjects, **[UNVERIFIED]**, chosen after reading the code and kept generic here on purpose: how secrets and keys are handled, the boundaries of `bin/vde-sandbox`, input validation, guards on destructive commands, and the checks `bin/vde-security-audit.zsh` already makes (each should have a test that proves it fires).
- The target must exit non-zero when it finds zero security tests.
- RED: a fixture with an empty `tests/security/` makes `make test-security` fail. GREEN: real suites run and pass.
- Mutants: add to a catalogue so a skipped or emptied suite is killed.
- Paired updates: `Makefile`, `tests/security/*`, `docs/development/testing.md`, a new unit suite for the target's fail-closed behaviour.
- Security rule: nothing about an unfixed weakness goes into a public commit, PR, test name or this document (NO AID TO THE ENEMY); a finding goes to a private draft advisory. This file holds no private data and no security findings, and must stay that way.

**TS-02. Repair every dangling Makefile and doc reference.** (A2, A3, A4; #830 "name no removed path")
- For each of the 8 missing scripts decide per target: implement it, or repoint the target at an existing suite. Record the decision. Removal needs a written reason.
- Add a suite, modelled on `test-runner-coverage.test.zsh`, that fails when the Makefile, `tests/README.md`, or `docs/development/*.md` names a `tests/...` path that does not exist.
- Rewrite `tests/README.md` and `tests/GITHUB_CI_RESTRICTIONS.md` to match the real tree. Remove or regenerate claims like "158/158 passing".
- Remove `|| true` from the yamllint step, then fix whatever it reveals.
- RED: the reference-checker fails on the current tree. GREEN: it passes after repair.

**TS-03. Make `security` gate the CI summary.** (B3)
- Add `security` to `summary: needs:` and to the aggregate result check (a cancelled job fails it, as for the others).
- Add a mutant for removing it, in the style of `VM-MUTATION-JOB-NOT-AWAITED`.
- Paired updates: `.github/workflows/vde-ci.yml`, `tests/mutations/vde-mutate.mut`, `tests/unit/vde-mutate.test.zsh` (T19b names the needs list).

**TS-04. Run the BDD suite in an automated tier.** (B1)
- Install `behave` in CI. Run all 34 features. Put results into the JUnit file and the job summary.
- Run the suite first and **report real failures before fixing anything**. Do not tag away or skip scenarios to get green. Tier by cost if needed: Proof of Life stays in the gate, the rest runs in a CI job.
- Acceptance: every `.feature` file runs in at least one automated tier, and a test fails if a new feature file is in no tier.
- Fix or replace `make test-bdd` (its script is missing, A2).
- Measure the run time first (open question 1).

**TS-05. Put the remaining integration suites in CI.** (B2)
- They need Docker, so this is a separate job from the unit pool. Which of them need real hardware is open question 2.
- Acceptance: every file in `tests/integration/` runs in CI, and a check fails if a new one does not.

### Wave 2: measure what the suite covers

**TS-06. Declare and derive suite categories.** (D3)
- Add `# CATEGORY: product|governance|tooling` to all 105 unit suite headers. Enforce it the way `ownership-tag-coverage.test.zsh` enforces ownership tags.
- Generate the split in `docs/development/testing.md` from the tags. Do not type it by hand. Add a category breakdown to `bin/vde-test-report.zsh`.
- If the derived split shows thin product coverage in an area, raise it with the owner (no new issue without approval).
- RED: an untagged fixture suite fails the check. GREEN: the full tree is tagged and the split prints.

**TS-07. Build the behaviour-to-test gap matrix.** (D6, D7; #881 "rule-to-test map") This is the item that answers "is it complete?"
- Read every file in `bin/` and `lib/`. List each public command, function, flag, exit code and failure mode. Map each to the unit, integration or BDD scenario that covers it. Output a table, committed to `docs/development/`, with one row per behaviour and an explicit `UNCOVERED` marker.
- Do this by reading code. Do not infer coverage from file names.
- Output feeds TS-08, TS-12, TS-13 and TS-14. Each cluster of uncovered behaviour is raised with the owner as its own issue.

**TS-08. Extend mutation testing to product code.** (D2; #879 phases 3 to 6, #781)
- Add catalogues for the largest, highest-risk product files in this order: `lib/vde-parser`, `lib/vde-core`, `lib/vm-common`, `lib/vde-ssh`, `lib/vde-docker`, `bin/nuke-vde`, `bin/vde-init`, `bin/uninstall-vm-type`. One catalogue file per target, so each gets its own CI leg (L8); add the name to the `mutation-checks` matrix (T19c refuses a catalogue the matrix does not name).
- Method, proven on phase 2: write 15 to 35 mutants per file; run them against the covering suite; every survivor gets a new case that fails against the mutant and passes against the real code (RED then GREEN, literal); read each kill's first failure (L2); run with `VDE_ROOT_DIR` exported (L1); check the suite is fast enough to judge a mutant (L4).
- Mutants must change behaviour. No equivalent mutants (testing.md). Each names the suite that must kill it.
- Add the no-drop ratchet and the shrink-only baseline testing.md lists as Planned (#879 phases 5 and 6).
- Watch CI time: split the matrix further instead of raising the job limit.
- Phase map of #879: 3 systematic operators, 4 accepted survivors, 5 declaration and enforcement, 6 gate and ratchet, 7 records and reporting, 8 flake interplay (#880) and reach link (#881).

**TS-09. Add a function-reachability signal.** (D1; #881 "traced reach")
- Trace which functions defined in `lib/` and `bin/` are called during the suites, and diff against all defined functions. Report unreached functions. This is a coverage-shaped signal, not line coverage, and the doc must say so.
- `lib/vde-function-trace` and `lib/vde-trace-bootstrap` and `docs/development/function-tracing.md` exist [CHECKED]. **[UNVERIFIED]** whether they can be reused; the doc describes them as a dry-run command tracer, a different purpose.
- Must not claim coverage (testing.md "Coverage" says none is claimed). Use a new name and wording.

**TS-10. Enforce test size, determinism and budgets.** (C; #778 and #779 are closed, see D-1)
- Detect a unit suite that starts a container, uses the network, or calls `sleep`. Move the two known exceptions to the medium tier or justify them in a list that only shrinks.
- Make the unit budget (150 s) and full-tier budget (1500 s) fail the run. Budgets only go down (testing.md).
- Persist run history in CI (cache or artifact) so repeat-flake detection works there (#880).

**TS-11. Benchmark baseline and regression gate.** (D4)
- Record a baseline per benchmark, compare each run to it, and fail past a stated tolerance.
- Run it in CI on a schedule or on changes to hot paths. Because shared runners are noisy, report the variance method and do not use a single sample.

### Wave 3: industry-standard hardening

**TS-12. Fuzz and property tests for input handling.** (D5)
- Targets: `lib/vde-parser` (natural-language input), the router's argument handling, path resolution.
- Use a deterministic seeded generator so runs reproduce. Save failing inputs as permanent regression fixtures. Keep it medium tier, bounded in time.
- Acceptance: malformed, empty, very long, control-character and injection-shaped inputs never crash, hang, or execute unintended commands.

**TS-13. Fill the absent test categories.** (D6) Scope each from the TS-07 matrix before building.
- **Idempotency:** running `vde-init`, `add-vm-type`, `vde-set-projects-dir` twice leaves the same state.
- **Rollback and failure injection:** partial failure in `add-vm-type`, `uninstall-vm-type`, `vde-upgrade.zsh`; state is restored or clearly reported.
- **Upgrade and migration:** `vde-upgrade.zsh` from a recorded older state (keep a fixture of real old state).
- **Concurrency stress:** the lock code under parallel callers, beyond unit-testing a single lock.
- **Resource exhaustion:** disk full, missing Docker, unreachable SSH host; errors must be clear and non-destructive.
- **Interrupts:** signals to the whole process group, not only to the lead process (the pattern of the `group TERM` / `group INT` cases).
- **Documentation executability:** commands in the docs are run in a sandbox, not only checked for consistency.

**TS-14. Golden and contract tests for CLI output and exit codes.**
- Pin the user-visible output and exit status of each `vde` command, so an accidental change fails a test. Exit-status correctness was a 1.5.7 release item, so this protects it.

**TS-15. Static analysis in CI.** (C; #777)
- Run `shfmt` in check mode (the config files exist, the step does not). Run `shellcheck` where it supports zsh, and state plainly which files it cannot check. Do not suppress findings to get green.

**TS-16. Supply chain and reporting.** (C; #780, #784)
- Pin GitHub Actions by commit SHA with a Dependabot or Renovate update path. Pin the test environment (OpenSSF Pinned-Dependencies, which testing.md already cites).
- Emit audit findings as SARIF 2.1.0 and upload them to the GitHub security tab.
- Consider an SBOM for the container images and an OpenSSF Scorecard run.

**TS-17. Cross-environment matrix.** (B4)
- `tests/compatibility/` exists and CI does not run it [CHECKED]. Run the unit tier across the zsh versions and platforms the project claims to support (Linux, macOS). State the supported matrix in the docs (open question 3).

### Added from the phase 2 work

**TS-19. A local mutation target that matches CI.** (L1)
- `make test-mutation` (or a script) first runs `--check` on every catalogue (L9), then runs every catalogue exactly as the CI leg does: `VDE_ROOT_DIR` exported, the live-suite switch where the catalogue needs it, one catalogue per invocation, and non-zero on any survivor or stale mutant. It must fail when it finds no catalogue (A1 pattern).
- RED: with `VDE_ROOT_DIR` exported to the real tree and the harness fix reverted, the target reports survivors. GREEN: all killed.

**TS-20. Report and bound skipped tests.** (L3)
- The runner reports, per run, how many `[SKIP]` lines the suites printed and which suites printed them, in the JUnit file and the job summary. A suite that guards a mutation-catalogued behaviour must not skip on the CI host: either it provides what it needs (a built scratch locale, as T15g does where it can) or the guard is also covered by a case that never skips (as `1e2` now does).
- Measure first: how many skips CI prints today is **[UNVERIFIED]**.
- RED: a fixture suite that always SKIPs shows up in the report. GREEN: the report names it.

**TS-21. Close F-1 and F-4.** (`RT-TOTAL-NOT-SUMMED`, `VM-HOME-NOT-ISOLATED`)
- Case `1e2` (F-1) and the re-aimed mutant (F-4) are committed locally, unpushed. Push them with PR #883, then read both legs in CI: `gate-runner` must show 17 of 17 killed with `1e2` as the first failure of `RT-TOTAL-NOT-SUMMED`, and `vde-mutate` must show 0 stale. Locally: `RT-TOTAL-NOT-SUMMED` killed by `1e2` (1 of 1, 74.8 s, `VDE_ROOT_DIR` exported); `VM-HOME-NOT-ISOLATED` killed by `T7c` (1 of 1, 40.8 s).

### Closing

**TS-22. Retire this file.** Done last, in its own pull request, only when section 8 holds and the owner says the refactoring is complete.
- First move anything lasting into the permanent documents: the lessons L1 to L9 that are not yet in `docs/development/testing.md`, the final mutation catalogue list, and the decisions D-1 to D-2.
- Then delete `VDE-SYSTEM-TEST-SUITE-REFACTORING.md` and remove every pointer to it. Find them with `grep -rn 'VDE-SYSTEM-TEST-SUITE-REFACTORING' .` (at writing: `AGENTS.md`, `.gemini/instructions.md` (the same block, a test keeps the two equal), `.gemini/RULES/testing.md`, `.gemini/RULES/testing-preamble.md` item 11). The grep must print nothing afterwards.
- RED: after deleting the file and leaving a pointer, the dangling-reference check of TS-02 fails. GREEN: file and pointers gone, every suite that polices those four files passes.
- Notice: the pull request names the removal in its title, and the closing commit message tells agents and humans that the file is gone and where its lasting content went.

### Needs a person (not code)

**TS-18. Repository settings.** Required status checks on the default branch (including `security` and the five `Mutation checks (<catalogue>)` legs, L6), branch protection, secret scanning with push protection, Dependabot alerts, and confirmation that CodeQL and Sourcery are configured. The pr-reviewers tool already expects the last two. testing.md notes the PR evidence check "is a repository setting outside the code". These cannot be verified or changed from the repo.

## 6. Status board (agents update this in the PR that changes a state)

States: **Open** (nothing started), **In progress** (a branch or PR exists), **Done** (acceptance met and the CI evidence read from the job log), **Waiting** (needs the owner).

| Item | State | Issue | PR / evidence |
|---|---|---|---|
| Phase 1 of #879 (harness, 2 catalogues) | Done | #879 | #882 merged `1cef9809` |
| Phase 2 of #879 (gate and runner catalogues) | In progress | #781, #879 | #883 open, head `1762925a`; CI legs read: `gate-stamp` 37/37, `pr-reviewers` 8/8, `gate-hook` 32/32, `gate-runner` 16/17 (F-1), `vde-mutate` 31/31 with 1 stale (F-4) |
| TS-22 (retire this file) | Open | none | last, when section 8 holds |
| TS-21 (close F-1 and F-4) | In progress | #781 | two fixes committed locally (`8fa63d35`, `274f680b`), push in progress |
| Adopt this file as the driver | In progress | #879 (related) | branch `docs/test-refactoring-driver`; the file and four pointers; owner approved committing it |
| TS-01 | Open | none | |
| TS-02 | Open | #830 (related) | |
| TS-03 | Open | none | |
| TS-04 | Open | none | |
| TS-05 | Open | none | |
| TS-06 | Open | none | |
| TS-07 | Open | #881 (related) | |
| TS-08 | Open | #879 phases 3 to 8 | |
| TS-09 | Open | #881 | |
| TS-10 | Waiting | #778, #779 closed | decision D-1 |
| TS-11 | Open | none | |
| TS-12 | Open | none | |
| TS-13 | Open | none | |
| TS-14 | Open | none | |
| TS-15 | Open | #777 | |
| TS-16 | Open | #780, #784 | |
| TS-17 | Open | none | |
| TS-18 | Waiting | none | needs the owner |
| TS-19 | Open | none | |
| TS-20 | Open | none | |

## 7. Suggested order

1. Finish phase 2 (PR #883): push the two TS-21 fixes, read all five legs again, Sourcery, then ask for approval naming the head sha. CI Summary is red until then.
2. Wave 1 in this order: TS-01, TS-02, TS-03, TS-04, TS-05. TS-01 and TS-02 first, because they make the existing targets honest.
3. TS-07 (the gap matrix) in parallel with Wave 1. It is read-only analysis and unblocks Wave 2 and 3 scoping.
4. TS-19 and TS-20 early in Wave 2: they protect every later catalogue.
5. Wave 2, then Wave 3. TS-08 and TS-12 benefit most from the TS-07 matrix.
6. TS-18 whenever a person has repository admin access.
7. TS-22 last: this file and its pointers are removed.

The standing instruction from the owner remains: work only on #879 until it is complete. Items outside it start when the owner releases them.

## 8. Definition of done for "full and professional"

The suite meets that bar when all of these hold. Each is checkable.

- Every `make test-*` target either runs real tests or fails. None prints success on an empty set.
- No path named in the Makefile or docs is missing, and a test enforces that.
- Every `.feature`, integration suite, and unit suite runs in an automated tier, and a check fails when a new file is in none.
- Every unit suite carries a category, and the documented split is generated.
- Every public behaviour in `bin/` and `lib/` appears in the gap matrix with a covering test or an open issue.
- Mutation catalogues cover the high-risk product files, with a no-drop ratchet, and every catalogue leg is read green in CI with no kill by timeout.
- Budgets, test-size rules and formatting are enforced as failures, not reports.
- A skipped test is counted and reported, and no catalogued guard depends on a test that skips in CI.
- The parser and input handlers have fuzz or property tests with saved regressions.
- Idempotency, rollback, upgrade, concurrency and failure-injection tests exist for the commands that change system state.
- Performance has a baseline and a gate.
- Actions and the test environment are pinned, and SARIF reaches the security tab.
- Branch protection requires the security and mutation checks (TS-18).

## 9. Open questions and decisions for the owner

1. Should the full BDD set run on every PR or on a schedule? That choice depends on how long the 34 features take, and nobody has measured it.
2. Which of the four unwired integration suites need real Docker or hardware (`jupyterlab-spoke`, `spoke-smoke-matrix`, `tech-stack-empirical`, `runner-timing-docker`) and so need a separate runner?
3. Is a macOS or multi-zsh-version matrix a real support commitment or an aspiration? TS-17 depends on that.
4. **D-1.** #778 and #779 are closed but the test-size rule check and the budget enforcement they planned are not built, and `docs/development/testing.md` still says "Planned" for both. Reopen them, or approve new issues, or approve changing the document to say they were dropped?
5. **D-2 (decided).** Commit this file and the pointers to it: approved by the owner on 2026-12-09, on the condition that no private or security information is in it.
