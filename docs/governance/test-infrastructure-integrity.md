# Integrity and security stance of the test infrastructure
<!-- @forge (Governance Sentinel) -->

This document covers the integrity and security stance of the test infrastructure: the unit test runner, its run history, the quarantine list, the test report and the pre-push gate that runs them. Each rule has one row in the table below, with the files that enforce or state it and the tests that pin it, and one paragraph after the table that explains it. A unit test, `tests/unit/integrity-stance-wiring.test.zsh`, checks the header and the shape of the table, that every named path exists (in the rule table and in the overlap table under "Where documents overlap"), that every pinned test is a unit suite or a feature, that the testing policy and the agent rules link here, that this document has no mythos word or agent handle, the Proof of Life sentence and the rule 4 row. It does not check that a file still enforces its rule: a reviewer checks that.

## The rules

| Rule | Enforced or stated by | Pinned by |
|---|---|---|
| 1. Test input is data, never code | `tests/run-sovereign-tests.zsh`, `bin/vde-test-report.zsh` | `tests/unit/runner-history.test.zsh`, `tests/unit/test-report.test.zsh`, `tests/unit/runner-quarantine.test.zsh` |
| 2. Controls fail closed | `tests/run-sovereign-tests.zsh`, `tests/flaky-quarantine.txt` | `tests/unit/runner-quarantine.test.zsh`, `tests/unit/runner-flaky.test.zsh` |
| 3. A failure is reported, not hidden | `tests/run-sovereign-tests.zsh` | `tests/unit/runner-flaky.test.zsh`, `tests/unit/runner-quarantine.test.zsh` |
| 4. The Proof of Life stays whole | `docs/development/testing.md`, `githooks/gate-tree.zsh`, `lib/vde-gate-commits`, `lib/vde-pol-stamp` | `tests/unit/testing-policy-wiring.test.zsh`, `tests/unit/pre-push-gate-commits.test.zsh`, `tests/unit/pre-push-gate-suite.test.zsh` |
| 5. Records are local, append-only and versioned | `tests/run-sovereign-tests.zsh`, `bin/vde-test-report.zsh` | `tests/unit/runner-history.test.zsh`, `tests/unit/test-report.test.zsh` |
| 6. Tests are written not to touch the real record or the caller's home | `lib/vde-test-env`, `tests/run-sovereign-tests.zsh` | `tests/unit/runner-history.test.zsh`, `tests/unit/test-env-isolation.test.zsh`, `tests/unit/runner-flaky.test.zsh` |
| 7. Evidence is deterministic | `lib/vde-test-env`, `bin/vde-test-report.zsh`, `tests/run-sovereign-tests.zsh` | `tests/unit/runner-timing.test.zsh`, `tests/unit/runner-history.test.zsh`, `tests/unit/test-report.test.zsh` |
| 8. Every change is expected to show its evidence | `docs/development/testing.md`, `bin/vde-check-pr-evidence.zsh`, `.github/workflows/pr-evidence.yml` | `tests/unit/pr-evidence-check.test.zsh` |
| 9. A human approves every merge | `CLAUDE.md`, `.gemini/instructions.md` | `tests/unit/agent-merge-method.test.zsh` |
| 10. Weakness detail never goes into public text before its fix has shipped | `docs/governance/security-process.md`, `.gemini/RULES/security.md`, `.gemini/RULES/security-preamble.md` | `tests/unit/security-plan-wiring.test.zsh` |

Where a pin covers only part of a rule, the paragraph for that rule says which part.

**1. Test input is data, never code.** Suite names and other input (quarantine reasons, history lines, paths) are never evaluated as code, so a name taken from a file cannot run as a command. The pins are `tests/unit/test-report.test.zsh` S13 (a suite name holding command syntax stays data) and `tests/unit/runner-quarantine.test.zsh` E15 (a reason holding glob characters stays literal). The history report prints names with no expansion. The parsers read the shapes the tools write. List and quarantine entries fail closed: an unreadable entry is an error before anything runs. The report states how many history lines it could not use (pinned by `tests/unit/test-report.test.zsh`).

**2. Controls fail closed.** A quarantine entry that is bad, expired, stale, duplicate or excluded stops the run before any test runs. An impossible flake threshold or a bad option also stops it: case F6 of `tests/unit/runner-flaky.test.zsh` checks that `VDE_FLAKE_RERUN=2` is refused with exit 2 before any suite runs, and that an empty value is treated as unset. Case T1 of `tests/unit/runner-quarantine.test.zsh` checks that a flake threshold above the flake window is refused with exit 2 before any suite runs, and case R11 of the same file checks that a window or threshold of 0, 10000 or a non-number is refused the same way. A control that is wrong must be seen as wrong, because a control that is silently ignored gives a false sense of safety.

**3. A failure is reported, not hidden.** A failing suite is rerun once in a fresh scratch HOME. It is reported FLAKY only when it passes on that rerun, and then the report shows that it failed first. A suite that fails both attempts is reported as a failure and fails the run. With `VDE_FLAKE_RERUN=0` there is no rerun, and the first failure is reported as a failure. The repeat-flake gate fails the run when a suite is FLAKY in the threshold number of recent runs. The gate counts this run from memory and the earlier runs from the history. Each quarantine entry needs an owner, an issue and an expiry date, which the runner checks. Keeping the list short is held by review. A quarantine applies to unit suites only.

The one deliberate exception is a quarantine. A quarantined suite that fails still runs and is reported as QUARANTINED, and it does not fail the run. Case Q1 of `tests/unit/runner-quarantine.test.zsh` pins this. A quarantine is a visible, dated exception to this rule, not a way to hide a failure.

**4. The Proof of Life stays whole.** The pre-push gate runs the Proof of Life in full on each pushed tip, unless the stamp below applies. The only reuse is the stamp of a full pass on the identical clean tree, which lasts `VDE_POL_STAMP_TTL` seconds (default 1800, 30 minutes).

The runner never reruns, quarantines or reports FLAKY the Proof of Life, because the Proof of Life is not part of the unit test runner. The Flake policy sentence in `docs/development/testing.md` states this, and `tests/unit/testing-policy-wiring.test.zsh` pins it. That the Proof of Life is never shortened, mocked or run in parallel is held by review, and a cheaper stand-in would prove less about the student environment.

**5. Records are local, append-only and versioned.** Each write adds one line: the runner only appends to the history, and the report only reads it. By default the history is in the git common directory, which git never tracks or pushes. The report never writes to the history.

**6. Tests are written not to touch the real record or the caller's home.** By default (`VDE_TEST_HISTORY_FILE` unset), a copy of the runner writes history only into the git repository whose top level it sits at, and never into another repository's history; a fixture that is its own repository writes into its own history. The Projects base comes from `lib/vde-test-env`, and `tests/unit/test-env-isolation.test.zsh` pins it. Every suite that runs in the pool gets its own scratch HOME made by `tests/run-sovereign-tests.zsh`, and a rerun gets a fresh scratch HOME (pinned by `tests/unit/runner-flaky.test.zsh` F10).

**7. Evidence is deterministic.** Durations come from `vde_test_now` in `lib/vde-test-env`, which reads the monotonic clock from Linux `/proc/uptime`.

The runner-timing pin has static checks: 6h, that the durations call `vde_test_now`, and 6i, that one shared formatter is used. Case 6j is behavioural: an LD_PRELOAD shim jumps the wall clock by +3600 s mid-run, and every row and the total must stay under 10 s. Case 6j runs only when a C compiler (`cc`) is available; without one it prints SKIP, and a skip is not a pass.

The times in the records (the history `ts` and the run id) are written in UTC. Console lines show the local time of day. Numbers use a dot as the decimal separator in every locale. The dot decimal is pinned behaviourally under a comma-decimal locale (`en_DK.utf8`) by `tests/unit/test-report.test.zsh` S10, `tests/unit/runner-history.test.zsh` H8 and `tests/unit/runner-flaky.test.zsh` F8; each of those cases skips loudly when the locale is missing, and a skip is not a pass.

**8. Every change is expected to show its evidence.** A test is shown failing before the change and passing after it, with the literal output of both runs; that is held by review.

`bin/vde-check-pr-evidence.zsh` makes three separate checks on the pull request body. Rule (a): the whole words RED and GREEN appear anywhere in the body, case-insensitive. Rule (c): the unmodified template placeholder appears nowhere in the body. Rules (b) and (d): a closed fenced block (opened and closed by the same fence character, a backtick or a tilde, three or more in a row) holds at least one non-blank line. `tests/unit/pr-evidence-check.test.zsh` pins those checks.

`docs/development/testing.md` states that a rule that guards behaviour is shown to bite, by a violating fixture or a mutation, and that code carrying the gate or the test tooling carries a mutation proof. That requirement is held by review.

**9. A human approves every merge.** The instruction files state the rule: a merge needs the User's explicit written approval for that pull request and for that head commit, and bot findings must be queried and remediated before a pull request is merged or considered complete. The merge-command wording in `CLAUDE.md` (a merge commit only, `--match-head-commit`, and the phrase "explicit written approval for that PR") is pinned by `tests/unit/agent-merge-method.test.zsh`. An agent's report has no authority of its own, because it describes the work and does not approve it.

**10. Weakness detail never goes into public text before its fix has shipped.** The repository is public. Until the fix has shipped (or the User has decided on early disclosure), weakness detail stays out of every public text. A suspected vulnerability is entered in the security lead's private ledger, which lives outside the repository, straight away. `tests/unit/security-plan-wiring.test.zsh` pins that `.gemini/RULES/security.md` states that agents NEVER put weakness detail in public text, names the private draft GitHub Security Advisory, and says that agents NEVER publish. The rest of the rule is held by review: that a draft advisory is created only when the User asks, that a public issue stays neutral, that the early-disclosure exception is decided by the security lead and never by an agent, and that only the User publishes an advisory or requests a CVE.

## Where documents overlap

When two documents state the same thing, one defines it and the others either carry no rule value of their own (obligations only) or repeat it on purpose and point back. When two files that bind the same actor differ, the stricter applies until the difference is fixed, and the difference is reported to the security lead for security documents and to the User for testing documents. In this repository they are the same person, the maintainer; `.gemini/RULES/security.md` states it.

| Topic | Source of truth | Also stated in |
|---|---|---|
| Security procedure (roles, timings, steps) | `docs/governance/security-process.md` | `.gemini/RULES/security.md`, `.gemini/RULES/security-preamble.md`, `SECURITY.md`, `CLAUDE.md` |
| What an agent may do with a security finding | `.gemini/RULES/security.md` | `docs/governance/security-process.md`, `.gemini/RULES/security-preamble.md`, `CLAUDE.md` |
| Testing policy (rules and numbers) | `docs/development/testing.md` | `tests/test-policy.conf`, `.gemini/RULES/testing.md`, `.gemini/RULES/testing-preamble.md` |
| Test infrastructure integrity rules | `docs/governance/test-infrastructure-integrity.md` | `docs/development/testing.md`, `.gemini/RULES/testing.md` |

The unit test `tests/unit/integrity-stance-wiring.test.zsh` checks that every file named here exists; keeping the wording of the copies in step is a duty of the review.

## Changing a rule

A rule changes only in this document, in its enforcing file and in its pinning test, together, in one pull request that carries the evidence described in rule 8. A copy of a rule in another document listed in "Where documents overlap" changes in that same pull request. The unit test checks the points listed in the introduction (the table's shape, the named paths in both tables, the links, the mythos and handle check, the Proof of Life sentence and the rule 4 row). It does not check that the enforcing file still enforces the rule, so the reviewer of that pull request must confirm that it does.
