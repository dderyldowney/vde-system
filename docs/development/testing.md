# VDE Testing Strategy - 1.5.7 (The Sovereign Baseline)
<!-- @shared-law (Sovereign Law) -->

This document defines the absolute empirical standards for the Virtual Development Environment (VDE). All functional code MUST be verified by this suite.

## Testing Policy (binding)

This section is the single source of truth for how the project tests. Other documents link here and state no competing rule. The numbered sections below (1 to 7) describe the suites and how to run them; this policy states the obligations around them.

The integrity and security stance of the test infrastructure, with the file that enforces or states each rule and the test that pins it, is in [docs/governance/test-infrastructure-integrity.md](../governance/test-infrastructure-integrity.md).

### Scope and authority

The principle behind every rule in this policy is **Well documented, empirically tested** (the section "THE PRINCIPLE: WELL DOCUMENTED, EMPIRICALLY TESTED" in `.gemini/instructions.md`): prove the issue before choosing a remedy, then prove the remedy, document everything, and call anything not checked unverified. The rules below are how that principle is applied to tests, evidence and the gate.

This policy binds every maintainer and every agent, sub-agents included. It governs every change to code, tests, the gate and the test tooling. The agent-facing obligations are in `.gemini/RULES/testing.md`, and the preamble every sub-agent prompt for code work begins with is `.gemini/RULES/testing-preamble.md`. Those files are derived summaries of this section for agents: they point here and restate no rule values, and where one of them differs from this section, this section wins.

The numbers are in `tests/test-policy.conf`, which mirrors the tooling defaults: the tooling does not read the file, and `tests/unit/testing-policy-wiring.test.zsh` fails if they drift. The table under "Policy numbers" below mirrors that file. The layer that enforces each rule is shown under "Which layer enforces which rule". A rule that is marked Planned is not yet enforced by the tooling, and the pull request that changes code must not claim otherwise.

### Standards followed

This policy uses the vocabulary of ISO/IEC/IEEE 29119 (software testing) and of the ISTQB glossary. Test sizes (small, medium, large) follow the Google style. The test pyramid guides the mix: many small tests, fewer medium tests, and few large tests. Non-determinism is handled as described in Fowler's "Eradicating Non-Determinism in Tests". Delivery health will be reported with the DORA measures that the run history supports (lead time for changes, to which the pipeline duration contributes, and change failure rate), through the history and reporting work (#779, #784); no DORA measure is computed today. Secure development follows NIST SSDF practices PW.7 (review and analyze human-readable code) and PW.8 (test executable code). The OpenSSF Scorecard Pinned-Dependencies check is the reference for the planned pinned test environment (#780); GitHub Actions are pinned by tag today, not by commit hash.

### Test sizes

| Size | Resources and limits | Where it runs | Examples today | Budget |
|------|----------------------|---------------|----------------|--------|
| Small | No containers, no network, no fixed sleeps. Must be safe to run in parallel. | The unit suites `tests/unit/*.test.zsh`, run by `tests/run-sovereign-tests.zsh` in the continuous integration job. | `tests/unit/vde-actions.test.zsh`, `tests/unit/test-runner-coverage.test.zsh` | `UNIT_SUITE_BUDGET_SECONDS` per suite |
| Medium | May start Spokes, never more than `MAX_RUNNING_SPOKES` at once (Rule K in `.gemini/instructions.md`). Runs serially. | Not in the continuous integration unit job, so not in the Sovereign suite runner's unit run. | `tests/integration/spoke-smoke-matrix.test.zsh` | No separate budget in the policy numbers |
| Large | The full lifecycle of a Spoke, end to end. Runs serially. | The pre-push full certification of the pushed tip. | The Proof of Life contract, `tests/features/core-infrastructure/proof-of-life-the-contract.feature` | Counts toward `FULL_TIER_BUDGET_SECONDS` |
| Live | Reads a real external service (today GitHub, with the real `gh`) and needs a credential. Never part of a unit run, never in the pre-push gate. A missing credential FAILS it in CI (`VDE_REQUIRE_LIVE_GH=1`), and a loud skip locally. | `tests/live/*.test.zsh`, outside `tests/unit` so the runner never discovers them; run by a dedicated continuous integration step that alone receives the token. | `tests/live/pr-reviewers-live.test.zsh` | No separate budget in the policy numbers |

The small-tier rule is enforced (#778): `bin/vde-test-size.zsh` reads every unit suite and reports a line in command position that runs `sleep`, a network client (`curl`, `wget`, `nc`, `ncat`, `telnet`, `ssh`, `scp`, `ssh-keyscan`) or a container command (`docker run`, `create`, `start`, `exec`, `build`, `pull`, or `docker compose` `up`, `create`, `run`, `start`). A command may follow assignments or a wrapper (`env`, `time`, `command`, `exec`, `nohup`, `sudo`, `nice`), be named by its path, or be continued over a backslash-newline; a comment, the text of a quoted string, a heredoc body (a stub script written into a fixture) and a `<<` inside quotes or an arithmetic expression are not command position, and one line can count for several kinds. The check is static: it sees the lines of the suite itself, not a command a helper runs for it. A suite that must break the rule is listed in `tests/unit-size-exceptions.txt` with a maximum number of lines, an owner, an issue and an expiry; the list only shrinks (a raised maximum, a stale entry, an expired entry or a missing suite is an error). The suite `tests/unit/test-size.test.zsh` runs the checker on the real tree in every Sovereign run. Today two suites are listed, each with one line: `vde-agent-sock.test.zsh` (one `docker run`) and `compose-agent-socket-no-autocreate.test.zsh` (one `docker compose create`, skipped when docker is missing); moving each to the medium tier is the way to delete its entry. Changes to these lists, the gate, the policy documents and the CI workflows ask the owner for review through `.github/CODEOWNERS` (kept sound by `tests/unit/codeowners.test.zsh`). That is a request only: no ruleset rule requires a code owner's approval, and the owner's merge approval is a project process outside GitHub.

### Determinism rules

- Do not use `sleep`. Wait on a condition or a timer through `zsh/zselect` (`zmodload zsh/zselect && zselect -t <hundredths>`). Enforced (#778) for the unit suites by `bin/vde-test-size.zsh` (the kind `sleep`), `tests/unit/test-size.test.zsh` and the mutants in `tests/mutations/test-size.mut`.
- Do not assert an exact second or a sub-second timing edge. Assert with a margin. Enforced (#778): `bin/vde-test-size.zsh` reports, as the kind `second`, a duration (a name holding `secs`, `seconds`, `elapsed`, `duration` or `took`, or `SECONDS`) compared for equality with a number, or bounded from above by a literal under one second. A whole-number upper bound (`< 10`) and any lower bound (`>= 0.9` after a one second wait) are margins: a loaded machine only makes a duration longer, so only an upper bound can flake.
- Output must not change under `LC_ALL`. Helpers pin their own formatting. Review rule: the reviewer checks it (the Testing Policy step of `.gemini/SKILLS/reviewer.md`); no tool does, because a check needs a comma-decimal locale in every environment that runs it, which the standing decision in `.gemini/STATE/handoff.md` (section 11) asks for and which has not been verified to be installed everywhere.
- Small tests use their own scratch `HOME` and scratch directories. `lib/vde-test-env` provides a scratch Projects base and a scratch directory, not a scratch `HOME`. The pre-push gate runs the suites under a scratch `HOME`, and a test that touches `HOME` must set its own scratch home, never the caller's. Medium tests use a scratch Projects base for their workspaces, with one documented read exception: they may READ the caller's SSH key directory (`VDE_SSH_DIR`, default under `HOME`), as the Spoke smoke matrix shows. Spokes started by a medium test keep their own data and log directories; this exception to the no-leftover rule is tracked separately. The large Proof of Life runs with the caller's `HOME` because the real tooling it exercises needs it; the gate records this in [github-lifecycle.md](github-lifecycle.md) section 6. These are the only deliberate exceptions, and any other test that needs the caller's `HOME` or writes outside scratch must say why in the pull request. Partly enforced: the Sovereign runner gives every suite that runs in the parallel pool, and its rerun, its own `HOME` (`tests/run-sovereign-tests.zsh`, `tests/unit/runner-suite-home.test.zsh`, the mutants `DR4-*` in `tests/mutations/gate-runner.mut`). A suite listed in `tests/serial-unit-suites.txt` runs serially with the runner's `HOME` (under the push gate that is already a scratch `HOME`); for those suites this is a review rule.
- Small tests use no network. Medium and large tests use only the local container runtime and what the project itself starts. A test that needs a real external service is neither: it is a Live test (see the test sizes table), kept outside `tests/unit`. Partly enforced: `bin/vde-test-size.zsh` (the kind `network`, with its mutants in `tests/mutations/test-size.mut`) reports a fixed list of clients (`curl`, `wget`, `nc`, `ncat`, `telnet`, `ssh`, `scp`, `ssh-keyscan`), so a request through any other client, a language library for instance, is a review rule. For anything an agent runs under test, `bin/vde-sandbox` has no network.
- No test depends on or changes shared mutable host state. Partly enforced: `bin/vde-sandbox-detect.zsh` runs the unit suites inside the sandbox and names a write outside scratch as a LEAK (`tests/unit/vde-sandbox-detect.test.zsh`); it is run by hand, not in the gate, and a read of shared state is not detected. The rest is a review rule (the reviewer checklist).
- A test leaves no process, container or file behind. Partly enforced: the runner's per-suite `TMPDIR` check fails a suite, with exit code 70, that leaves a file in its scratch directory or a process whose command line names that directory or its `HOME` (`tests/unit/suite-scratch-check.test.zsh`, the mutants `DR7-*` in `tests/mutations/gate-runner.mut`); a process whose command line names neither is not detected. A container left behind is not checked. `bin/vde-test-size.zsh` reports Docker commands only, so another container runtime is a review rule, and the two suites that run one container each (`tests/unit-size-exceptions.txt`, with a reason and an expiry) run alone after the pool. A suite makes its scratch folder with `mktemp` and removes it with an EXIT trap set at the top level of the script: zsh runs a trap that is set inside a function when that function returns, not when the script ends. `lib/vde-test-env` removes the scratch Projects base, and stops the processes that name it (also when something else removed the folder first), only in the shell that entered it, so the subshell that runs a sentence's check never removes the folder its suite is still using. A suite that runs a script which starts the VDE agent (the spine check does, under the HOME it is given) gives that script a home of its own inside its scratch folder and, before removing the folder, calls `vde_test_stop_recorded_agent <home>`: it stops the agent whose pid the home recorded in `.ssh/vde/agent_env`, only while that pid is still an `ssh-agent` naming the home (`tests/unit/test-scratch-leaks.test.zsh`, the mutants `TSL-*` in `tests/mutations/test-scratch-leaks.mut`).
- Randomness, when a test needs it, uses a fixed seed. Review rule: the reviewer checks it; no tool does.
- No test depends on the order in which other tests run. Review rule: the reviewer checks it; no tool does.
- Measure a duration with `vde_test_now` from `lib/vde-test-env`, which reads a clock that a wall-clock step cannot move where `/proc/uptime` is readable (otherwise it falls back to the wall clock, a documented limitation). `$SECONDS` and `EPOCHREALTIME` both follow the wall clock in zsh 5.9 (measured: a one-hour step moved both by 3601 seconds), so `$SECONDS` is not a monotonic clock and a step during a run would corrupt a duration built on either. Format a number with `vde_test_fmt1` from the same file, which prints a dot in any locale. Review rule: the reviewer checks it; no tool does, and some older suites still read a raw clock (found by the 2026-12 baseline study, not changed here).

### Flake policy

A flaky test is a test that both passes and fails on the same code.

The specified behaviour is this. A suite that fails is rerun once (`FLAKE_RERUN_ON_FAIL`). A suite that passes on the rerun is reported as FLAKY, never as a plain pass, and the flake is recorded. A suite that flakes `FLAKE_FAIL_THRESHOLD` times within the last `FLAKE_WINDOW_RUNS` runs fails the run until the flake is fixed or the test is quarantined. A quarantine entry needs a reason, an owner, an issue number and an expiry date. An expired or stale quarantine entry is an error.

Status: the rerun and the FLAKY report are Implemented (#779, step A) in `tests/run-sovereign-tests.zsh`. A suite that fails is rerun once. A pass on the rerun is reported FLAKY, never as a plain pass: the flaky suite counts as passed, is listed in the summary with its first exit code, and the run still exits 0 with a warning. A failure on the rerun is a real failure. The rerun gets its own SUITE TIMING row named `<suite>[rerun]`. In the parallel pool the rerun happens inside the worker, and a worker that died is not rerun. `VDE_FLAKE_RERUN=0` switches the rerun off for debugging, `1` switches it on, and any other non-empty value exits 2 (an empty value counts as unset). The default is `FLAKE_RERUN_ON_FAIL`, held in the runner constant `VDE_FLAKE_RERUN_DEFAULT`, which `tests/unit/testing-policy-wiring.test.zsh` pins.

Run history: Implemented (#779, step B) in `tests/run-sovereign-tests.zsh`. After each suite is reported, the runner appends one JSON line to `vde-test-history.jsonl` in the git common directory. The file is local, untracked, never pushed and append-only, with one line per write, so a killed run keeps the lines it had already written. Each line has the fields `v`, `run`, `ts` (UTC), `tree`, `dirty`, `suite`, `seconds`, `containers`, `result` (`pass`, `fail` or `flaky`) and `flaky`. The sovereign-audit and BDD-Metadata rows are recorded too, and a failed audit still records its line. A rerun's seconds fold into the suite's single line. `VDE_TEST_HISTORY_FILE` names another file, and `off` disables the record. A copy of the runner that is not the top level of its repository writes nothing by default. A history that cannot be written prints one warning; the write failure does not change the result of the suites, while the repeat-flake count (below) still includes this run.

Repeat flakes and quarantine: Implemented (#779, step C) in `tests/run-sovereign-tests.zsh`. A suite that is FLAKY in this run and was FLAKY in `FLAKE_FAIL_THRESHOLD` or more of the last `FLAKE_WINDOW_RUNS` runs fails the run, with the message and the `[REPEAT FLAKE: n of the last m runs]` entry. The count takes this run from memory and only the previous runs from the history file, up to `FLAKE_WINDOW_RUNS` minus one distinct run ids, so a history that cannot be written or read does not hide a repeat flake. The check is skipped ONLY when `VDE_TEST_HISTORY_FILE=off`. When the history is missing, unreadable or unavailable (no git, a fixture copy of the runner, a failed write), only this run is counted, from memory, so a threshold of 1 still fails a flake and the default of 3 needs earlier runs in the file. On CI the history persists (#779, step 4; see "CI run history" below), so the repeat-flake threshold applies there too, counted over the runs the carried file holds; on a first run, or after the size check dropped the file, only this run counts. A suite that does not flake in this run is not judged, so a fixed suite stops failing at once. `VDE_FLAKE_WINDOW_RUNS` and `VDE_FLAKE_FAIL_THRESHOLD` override the defaults, which are the runner constants `VDE_FLAKE_WINDOW_RUNS_DEFAULT` and `VDE_FLAKE_FAIL_THRESHOLD_DEFAULT` (pinned by `tests/unit/testing-policy-wiring.test.zsh`). Each override takes a whole number from 1 to 9999, and any other value exits 2. A threshold larger than the window exits 2, because such a pair could never fail. The window is the previous runs ordered by run id (UTC start time), and the number of suites per run is not assumed. The quarantine is `tests/flaky-quarantine.txt`, with one line per entry: `<suite> <owner> <#issue> <expiry YYYY-MM-DD> <reason>`. The expiry must be a real calendar date (not only the `YYYY-MM-DD` shape). A quarantined suite still runs and reports; its failure is shown as QUARANTINED and does not fail the run. An entry with a missing field, a bad issue or date, an expiry date in the past (UTC) or a suite that does not exist is an error before anything runs. A reason must not contain a backslash or a control character, and an entry for a suite that is also in `tests/ci-unit-exclusions.txt` is an error, because an excluded suite never runs. Quarantine applies only to unit suites, so the Proof of Life is never quarantined.

History report: Implemented (#779, step D) in [`bin/vde-test-report.zsh`](../../bin/vde-test-report.zsh). It reads the run history described under "Run history" above and prints four sections: the slowest suites by mean seconds over the runs in which each suite appears, the flakiest suites with their flaky and fail counts, and the run-time trend (the sum of the suite seconds of each run, oldest first), with the mean of the first half of the runs compared against the mean of the second half. The fourth section is delivery health (#784, step 3): the pipeline duration (the mean and the longest run's seconds, where a run's duration is the sum of its suite seconds), the change failure rate (the runs of the window with at least one failed suite, over all runs of the window; a quarantined failure counts as a failed suite because the history records it as fail, and a dirty-tree run counts like any other), and the recovery time (from the first failing run of a streak to the next run without a failure; a streak still open at the newest run is reported as currently failing). Deployment frequency and lead time for changes, the other two DORA measures, need deployment data that test runs do not hold, so they are not reported. The JSON output carries this section as the object `dora`. The options are `--file PATH` (the history file; by default `VDE_TEST_HISTORY_FILE` when it is set and is not empty or `off`, otherwise `vde-test-history.jsonl` in the git common directory, and that default is used only when the report's own checkout is the top level of its git repository; otherwise the report exits 2 and asks for `--file`), `--runs N` (the newest N runs, 1 to 9999, default 20), `--top N` (the rows in the slowest and flakiest tables, 1 to 999, default 10) and `--format text|json` (text by default, or one JSON line). A line is read only when it has exactly the v1 shape the runner writes: the run id is `<UTC time>-<pid>-<5 digits>` (the UTC time as `YYYYMMDDTHHMMSSZ`), `ts` is a UTC timestamp, `tree` is 40 lowercase hex digits or `unknown`, `seconds` is a JSON number with one decimal and no leading zero, `containers` is a count, `n/a` or `256+`, `result` is `pass`, `fail` or `flaky`, and `flaky` is `true` exactly when the result is `flaky`. Any other line is skipped, and the number of skipped lines is printed. The suite name is the only field that takes a backslash, and only the JSON escapes `\"`, `\\`, `\/`, `\b`, `\f`, `\n`, `\r`, `\t` and `\uXXXX` are accepted there; a line with any other backslash sequence, a backslash in the `run`, `ts`, `tree` or `containers` field, or a raw control character is skipped and counted, so every printed field is one clean line and the JSON output is always valid. The history holds one line per suite per run. If a hand-edited file lists a suite twice in one run, the report sums that run's seconds for the suite (both lines together) into one value, counts the run once in `runs`, and uses that summed value for the `mean` and the `max`; a flaky or fail result on either line marks the run for that suite. The flakiest table counts runs, but the trend's flaky and fail columns count lines. The report reads the history only, and it prints decimals with a dot in any locale. A run killed before every suite was reported stays in the history as a short run, with one line for each suite that finished, because the runner writes each line when its suite is reported and writes no completion marker. The trend compares the mean of the older half of the window with the mean of the newer half: a change within 5 percent, inclusive, is `steady`, and a larger rise or fall is `slower` or `faster`. With fewer than 4 runs the verdict is `not-enough-runs` and both means are null. When the older-half mean is 0 the change is null, and the verdict is `slower` if the newer-half mean is above 0 and `steady` otherwise. The JSON writes these as `trend_summary` (`first_half_mean`, `second_half_mean`, `change_percent`, `verdict`); `change_percent` has no leading plus sign, for example `-12.5` or `129.0`. The report reads the whole file on every call, at about 6 seconds per 20 000 lines, so a very large history is slower. Example: [`bin/vde-test-report.zsh`](../../bin/vde-test-report.zsh) `--runs 20 --top 10`.

CI run history: Implemented (#779, step 4) in the Sovereign Tests job of `.github/workflows/vde-ci.yml`, pinned by `tests/unit/ci-run-history.test.zsh`; everything done to the file is [`bin/vde-test-history.zsh`](../../bin/vde-test-history.zsh), tested by `tests/unit/test-history-script.test.zsh`. A CI checkout is fresh, so the job points the runner at one file (`VDE_TEST_HISTORY_FILE`, under the runner temp directory) and carries it between runs in the cache, in two scopes: the BASE history, saved only by runs on the default branch (`develop`; readable by every pull request, so a pull request sees newer base runs), and a run's OWN scope (a pull request's own cache is visible only to itself). Before the runner the two are merged (chronological order of run id, exact duplicates dropped) and the result is bound by bytes and by lines: at most the last 4 MiB (the first line of a cut file is dropped), only lines of a plausible v1 shape of at most 600 characters (a v1 line is about 250), then the last 7000 lines, about 60 runs. A failure to build the file is a warning and the run starts without a history. After the runner, only when it FINISHED (success or failure; a cancelled or skipped runner persists nothing, because an interrupted run has recorded only some of its suites and the repeat-flake rule counts a run with a missing row as a run without that flake): this run's lines are extracted for the artifact, the newest base history is restored again and merged with the file (so runs that overlapped this one, and base runs newer than the first restore, are not lost), and the size is checked against 5 MiB, which fails the job loudly; the cache save and the artifact upload run only when that check passed. The cache is saved as `test-history-base-...` on the default branch and `test-history-pr-...` elsewhere; the artifact (`test-run-history-<run id>-<attempt>`, 90 days) holds only that run's lines; the history report (`bin/vde-test-report.zsh --file`) is printed into the job summary, and a report that cannot be produced fails its step. The cache and artifact steps do not fail the job on a service outage (`continue-on-error`) and run even when the tests failed. The three actions are pinned to full commit SHAs with their release in a comment. The workflow has a top-level `concurrency`: the runs of one pull request cancel the superseded run, and every other run has its own group (the run id), so no commit's CI is skipped. Known limit: two runs that save at almost the same moment on the same scope still keep the last saved snapshot, narrowed by the merge before the save; the artifacts hold every run's own lines. The history is data: it is read with a strict line shape and anything else is skipped.

The Proof of Life is never rerun, never quarantined and never reported FLAKY: a Proof of Life that fails is a defect in the core, not a flake.

### Timing and budgets

Every run is timed. The runner prints a start time and a duration for each suite and a SUITE TIMING table. The pre-push gate prints the time of each step. After the Proof of Life, pass or fail, the gate also prints a PROOF OF LIFE TIMING table with every scenario's time, slowest first; this is step 1b of issue #774, and the numbers decide what steps 2 and 3 build. The per-suite and per-step timing is step 1 of issue #774 (PR #783) and is Implemented. Each run also reports how many containers each suite created, read from the container runtime's event stream for the suite's time window (the count is daemon-wide, and a window that reaches the runtime's event-history cap shows `256+`).

Budgets:

- `UNIT_SUITE_BUDGET_SECONDS` applies to each unit suite.
- `FULL_TIER_BUDGET_SECONDS` applies to the full certification of a tip.
- Budgets only go down. This is a ratchet: a budget may be lowered, never raised to hide a slow suite.
- A suite over its budget must be fixed, or the pull request must justify it.

The first measurement, one run, kept for history: on 2026-11-26 the full tier took 1398.0 s, made up of the audit at 7.5 s, the suite at 452.7 s, the Proof of Life at 937.7 s and the documentation audit (`bin/vde-gospel-audit.zsh`) at 0.1 s. The slowest unit suite took 129.2 s. The current figures are the means that `bin/vde-test-report.zsh` prints in section (5) GATE STEPS. On 2026-12-02 two gate runs took 1110.4 s and 1094.3 s, with the Proof of Life at 943.7 s and 930.1 s and the Sovereign suite at about 158 s (the suites run in parallel, so their wall time is well below the sum of their seconds). The number of containers each suite creates is measured and printed.

Unit suites run in parallel. `tests/run-sovereign-tests.zsh` runs up to `VDE_TEST_JOBS` unit suites at once, by default the lower of 4 and the number of online CPUs. Each parallel suite has its own scratch `HOME`, and its output is printed as one block, so blocks do not interleave. The runner does not start Spokes. A suite that creates a container of any kind is listed in `tests/serial-unit-suites.txt` and runs alone after the parallel pool has drained, so its container count stays per-suite. Today that is two suites, `vde-agent-sock.test.zsh` and `spine-git-env-isolation.test.zsh` (through the spine check), each of which starts a throwaway `docker run --rm` alpine container that exits at once. Measured, all 72 unit and integration suites took 145 s at 4 at a time against 456 s serially, with no failures in two runs. Values above 4 were not measured, so 4 is the tested maximum, and a larger value is clamped to 4. `VDE_TEST_JOBS=1` is the old serial behavior. A suite in the pool shows `n/a` in the containers column, because the daemon-wide count cannot be attributed to one suite while others run. The Proof of Life is never run in parallel and is never shortened or replaced.

Gate step times (#837): Implemented. The pre-push gate (`githooks/gate-tree.zsh`) appends one JSON line per gate step (the audit, the Sovereign suite, the Proof of Life, the documentation audit, and the unit suites of the fast tier) and one per Proof of Life scenario (`pol: <scenario>`) to `vde-gate-history.jsonl` in the git common directory, through `lib/vde-gate-history`. `VDE_GATE_HISTORY_FILE` names another file, and `off` writes none. A history that cannot be written never changes a gate result; it prints one warning on stderr. A gate without the library prints one notice and runs unchanged. The file is separate from `vde-test-history.jsonl` on purpose: the report sums suite seconds per run, and the Sovereign-suite step contains those suites. `bin/vde-test-report.zsh` prints it as section (5) GATE STEPS and, with `--format json`, as the key `gate_steps` (present only when a gate history exists). `lib/vde-junit-timing` provides `vde_junit_timing_rows` for the scenario rows, and `tests/unit/gate-step-history.test.zsh` pins the behaviour. The gate also records the size of Docker's build cache just before and just after the Proof of Life as two lines, `pol-cache before: <size>` and `pol-cache after: <size>` (`unknown` when Docker cannot say), read with the library's read-only `vde_build_cache_size`; it is a measurement to tell a cold build cache from a slow Proof of Life, never a check; each read runs outside the timed step, in its own process under a deadline of 20 s (`VDE_GATE_CACHE_READ_SECONDS`; a late answer is `unknown`); the cache is shared daemon state, so a build or prune by another process between the readings also shows up in them, and the report lists the readings next to the Proof of Life time, not as steps, and without `lib/vde-build-cache` no line is written (`tests/unit/gate-step-history.test.zsh` H14, mutants in `tests/mutations/gate-pol-cache.mut`). `bin/vde-pol-cache-report.zsh` reads those lines (read only) and says whether the slow Proof of Life runs started with a smaller cache (`tests/unit/pol-cache-report.test.zsh`, mutants in `tests/mutations/pol-cache-report.mut`).

Status of enforcement: the unit suite budget is enforced (#779): the Sovereign runner calls `bin/vde-test-budget.zsh`, and a unit suite over `UNIT_SUITE_BUDGET_SECONDS` fails the run unless `tests/unit-budget-exceptions.txt` lists it with a cap, an owner, an issue, an expiry and a reason (a suite may not exceed its own cap; an expired, stale or malformed entry is an error; a raised cap is an error when the base list is known: the runner reads it from the git ref `VDE_BUDGET_BASE_REF`, default `origin/develop`, and prints "ratchet not checked" when that ref does not resolve, as in a shallow CI checkout that did not fetch it). The full tier budget is enforced too (#779): `githooks/gate-tree.zsh full` judges the whole full tier against `VDE_FULL_TIER_BUDGET_SECONDS` (default 1500, the tooling default that `FULL_TIER_BUDGET_SECONDS` mirrors; the gate does not read the policy file), and a full tier that passed every step but took longer than the budget exits 6, which `vde_gate_step_name` names as the full tier budget (a failing step keeps its own exit code; the fast tier is not judged; a value that is not a whole number above zero is exit 4). There is no exceptions list for the full tier: a real run over the budget is fixed, not excused. `tests/unit/gate-full-tier-budget.test.zsh` pins it and `tests/mutations/gate-full-tier-budget.mut` holds its mutants.

### Coverage

Line coverage of the zsh code is **not measured**. The project has no coverage job, no coverage figure and no minimum, and it claims none. The reason is that there is no tool. kcov, the tool the project used, supports compiled programs, Python scripts and Bash scripts, but not zsh. Measured in issue #874: run on a zsh script, kcov recorded none of the script's lines, so the coverage job it fed reported an empty report (0 lines in 0 files) on every run while it passed; the job is retired. A web search found no mature line-coverage tool for zsh, and the project will not write its own coverage tool.

What stands in for coverage, and what it does not give: every new or changed test is shown failing before the change and passing after it (see the next subsection), and a rule that guards behaviour is shown to bite on a violating fixture or a mutation. These show that a test can fail. They do not measure how much code the tests run.

### Test quality and evidence

Every test must be able to fail. A new or changed test is shown failing before the change (RED) and passing after it (GREEN), with the literal output in the pull request, using the evidence section of the pull request template. The pull request evidence check (`bin/vde-check-pr-evidence.zsh`) requires the words RED and GREEN and at least one fenced block of literal output; reviewers still judge the quality of the evidence.

A rule that guards behaviour is shown to bite: a violating fixture or a mutation makes it fail. Code that carries the gate or the test tooling also carries a mutation proof (run by `bin/vde-mutate.zsh`, see the next subsection).

### Mutation checks (binding)

A test that has only ever passed proves nothing, and "I broke it by hand and it failed" is not a record. `bin/vde-mutate.zsh` makes the proof repeatable: it applies one small named defect (a mutant) to a scratch copy of the tree, runs the suite named for it, and demands that the suite FAIL.

- **The catalogue.** Mutants live in `tests/mutations/*.mut`, one per line, five tab-separated fields: `ID`, `FILE`, `FIND`, `REPLACE`, `SUITE`. `FIND` must occur exactly once in `FILE`. `SUITE` must pass on the unmutated tree, else the run stops with no verdict (exit 4): a broken suite is never counted as killing anything. A catalogue that does not parse is exit 3, and `--check` (offline, runs no suite) is the cheap stale test used by the unit gate.
- **The verdicts.** `KILLED`: the suite failed, and the line names its first failure (`first failure: ...`). `SURVIVED`: the suite still passed, so the guard it names does not guard; this is a defect in the test, fixed in the same pull request, never ignored. `STALE`: `FIND` is absent or ambiguous, so the catalogue no longer matches the code; an error, never a kill.
- **Read the kill, not only the count.** A kill that names the wrong test is not evidence. Read the `first failure` line: it must be the test that guards that behaviour. It is the first line of the suite's output that starts with a failure marker (`[FAIL]` or `FAIL`, after any colour codes), else the first line that mentions FAIL anywhere, so a suite whose passing lines hold the word does not hide the real failure; a suite that prints another marker falls back to the word. (A harness mutant once "died" only because its own catalogue entry went stale inside the mutated copy; the first-failure line is what showed it.)
- **An equivalent mutant** changes the text but not the behaviour, so no test can kill it. Do not keep one in a catalogue: drop it, or replace it with a mutant that changes behaviour. A marked "accepted survivor" with a recorded reason is Planned (#879).
- **Isolation.** The harness never edits the tree it judges: it works on a copy (a git work tree keeps the root's `origin` remote, and has no history), with a fresh scratch `HOME` and `TMPDIR` for every suite run, under a deadline (`VDE_MUTATE_TIMEOUT`, a positive whole number of seconds, a hang is a kill; `VDE_MUTATE_KILL_AFTER` seconds later a suite that ignores TERM is killed outright), and removes the copy on every exit path. It refuses a `TMPDIR` inside the root, treats a catalogue file that resolves outside the tree through a symlink as `STALE`, gives no verdict (exit 4) when a mutant cannot be written into the copy or restored, and treats a catalogue with no mutant as malformed.
- **Timing and records.** Every verdict carries the seconds the suite took, the summary the seconds of the whole run. `--record FILE` appends one JSON line per mutant (`id`, `verdict`, `seconds`, `suite`, `file`, `killed_by`, `utc`, `tree`, `snapshot`) and one summary line, so a mutation score and its cost can be kept per run and tracked. `tree` is the root's git HEAD; `snapshot` is the git tree of the copy that was actually tested, so a dirty root is told apart from its HEAD. Durations use the monotonic clock and a dot decimal in any locale; the run is timed from the start, baselines included. A record file that cannot be written is a usage error (exit 2) before anything runs, and a write that fails during the run exits 5.
- **Who runs it.** The CI job "Mutation checks" (its own job, one runner per catalogue file in a matrix that the job "Mutation catalogues (plan)" generates from `tests/mutations/*.mut` on every run, so a new catalogue is a new file and nothing else, each with a 30 minute limit and in parallel with the others, because each harness mutant runs a whole unit suite and the catalogues together would not fit one 30 minute job; `tests/unit/ci-mutation-matrix.test.zsh` pins the planner and the wiring, and a folder with no catalogue fails the plan instead of running nothing) runs every catalogue, with the job token and `VDE_REQUIRE_LIVE_GH=1` for the live suites (a skipped live suite would pass and let a mutant survive). A new or changed guard adds its mutants to a catalogue in the same pull request, with the literal run in the evidence.
- **The harness is held to its own rule**: `tests/mutations/vde-mutate.mut` holds mutants of the harness, judged by its own unit suite.

Status: the engine, the catalogue for the sentinel report, the catalogue for the harness and the three gate catalogues (`gate-stamp`, `gate-hook`, `gate-runner`: the stamp store, the commit certification, the hook, `gate-tree.zsh` and the runner timing code) are implemented (#879, #781); the CI job runs one catalogue per runner. Planned (#879): catalogues for the product code, systematic mutant generation, accepted survivors, every suite declaring its mutants (a shrink-only baseline), the pre-push step and a no-drop ratchet, and the mutation section of the test report.

Fake tests are forbidden. The rule and its examples are in `.gemini/RULES/fake_tests.md`; this policy does not restate them.

The full suite and the Proof of Life run at the push are the certification. Do not hand-run them first in place of the certification.

An independent review must pass before a push; when it happens and what counts is stated in `.gemini/RULES/review.md`. The review checklist is Implemented as the Testing Policy step in the reviewer skill (`.gemini/SKILLS/reviewer.md`). A reviewer applies that step; no tool checks that the review took place.

### A check that reports a measurement must be shown to measure (binding)

A job or tool that reports a measurement (coverage, a count, a size, a score, a trend) is judged by what its output CONTAINS, never by whether it passed or how fast it ran. Before such a check is trusted, and again whenever it is changed, it is run once and its output is read: the output must hold the repository's own files or data, and a figure above zero for code known to run. The check must also fail when its output is empty (no repository file in the report, a zero total, a missing figure), so that a green result can never mean an empty measurement. A tool is not assumed to support a language: the claim is shown first, with the real tool run on a small script of that language, and a control that is known to work.

Why: the coverage job passed on every run while its report held 0 lines in 0 files (issue #874). kcov does not support zsh, nothing noticed, and the job was made faster and wrapped in suites that tested the tool, not the claim. A warning on the way ("could not extract coverage percentage", an empty figure) was recorded as unexplained and not followed.

Status: binding rule. No measuring job exists today, so there is no empty-output check to build yet; the first measuring job added carries its own empty-output check and a test that shows it failing on an empty report.

### A test that reads a live service goes RED: check the format first (binding)

A suite that proves a tool against a live service (today `tests/live/pr-reviewers-live.test.zsh`, size "Live" in the test sizes table, which runs `bin/vde-pr-reviewers.zsh` with the real `gh` on real merged pull requests) can go RED for three different reasons. Tell them apart in this order BEFORE any code or expected value is changed:

1. **Access.** Output such as "live case cannot run and VDE_REQUIRE_LIVE_GH is set" or "could not read GitHub" means no token, no network or a missing permission: the service was not judged. Fix the environment. Do not touch the tool or the test.
2. **The service changed how it reports.** If GitHub or a bot renamed a field, a check, an app slug, or changed the wording a tool matches, the tool misjudges although its logic did not change. Dump the raw data the tool reads and compare it with the facts recorded in the suite header (read on 2026-12-07). With OWNER/NAME, a pull request number N and the head sha SHA from the first command:

   ```
   gh api repos/OWNER/NAME/pulls/N --jq .head.sha
   gh api repos/OWNER/NAME/commits/SHA/check-runs --paginate --jq '.check_runs[] | [.name, .status, (.conclusion // "-"), (.started_at // "-"), (.completed_at // "-"), (.app.slug // "-")] | @tsv'
   gh api repos/OWNER/NAME/issues/N/comments --paginate --jq '.[] | [.user.login, .updated_at, (.body | test("review budget") | tostring)] | @tsv'
   ```

   Recorded facts: the check runs are named `Sourcery review` and `CodeQL`, owned by the apps `sourcery-ai` and `github-advanced-security`; each row carries a name, status, conclusion, start and end time and an app slug; Sourcery's comments are written by `sourcery-ai[bot]` and its budget notice contains the words "review budget" (a budget-skipped pull request is #849 or #853). If a recorded fact no longer holds, change the tool and the recorded facts together in one pull request, show the dump before and after, and say plainly that GitHub changed.
3. **The tool is wrong.** Only when the raw data still matches the recorded facts is the tool the suspect. Then the usual rule applies: reproduce it with a test first, then fix it.

Never weaken an expected verdict, add a skip or add a quarantine entry to turn the suite green. Verifying the format first costs a minute and is always allowed.

Why: the expected verdicts are what GitHub reported on 2026-12-07 for merged pull requests, whose heads never change. A RED on them is therefore access, a changed report format, or a defect in the tool, and the first two are the cheapest to rule out. CI runs the suite in its own step with the job token and `VDE_REQUIRE_LIVE_GH=1`, so a change in how GitHub reports fails loudly there instead of passing unseen.

Status: binding rule, pinned by T20 and T21 of the offline `tests/unit/pr-reviewers.test.zsh`.

### Test-first evidence (binding)

This is standard test-driven development (Kent Beck, *Test-Driven Development: By Example*). The tests are written first and run on the current code, and that run must fail (RED). The implementation is then reworked until the same tests pass (GREEN). A test is never weakened or faked to reach GREEN.

The commit history follows what `git bisect` needs:

- The rule: tests are committed with the implementation they judge, so every pushed commit passes the gate and stays bisectable, and the tip is green.
- The literal RED run (from the current code) and the literal GREEN run (on the committed implementation) are recorded in the commit message and in the pull request.
- A behaviour-preserving refactor has no failing run to show: it shows a passing characterization run of the unchanged behaviour before and after the change (Martin Fowler, *Refactoring*), and the pull request says `RED: not applicable (refactor)`. This is the owner's ruling of 2026-12-15.

Why the history matters: the tests are the specification, stating what is wanted and how the code is judged, including that it works. The history is the provenance: a diagnostic trace or a security audit can follow code back to the commits and tests that introduced it.

The unit of work is one problem, one problem domain per pull request. A problem may take as many commits as it takes. Merges use a merge commit, so every commit made during the work stays individually in `develop`.

The project follows standard team practice even as a small team. When it chooses an industry standard, it names that standard. Every deviation from standard practice is written down with its reason.

The reviewer skill blocks a change whose commit message or pull request lacks the RED run or the GREEN run. No tool checks commit contents yet, so today this is enforced by review only.

### Trace the reported problem first (binding)

Every agent, the main agent and every sub-agent, traces a reported problem on a real run before it chooses a fix. A report names a symptom; the trace shows where that symptom sits in what the command really does. Fixing at the first place that looks related has cost rework: the `vde init` pause was first answered with a notice at one step (#949), and a traced run then showed three base image builds with a notice before only the last (#973, #974).

1. **Run the real command.** Run the command the reporter ran, from its real entry point and not one function of it, in the sandbox (`bin/vde-sandbox`) with stand-ins: a `docker` shim that logs every call, and a scratch home. The sandbox sets its own PATH, so a shim that is only on the caller's PATH is not found (the real `docker` runs instead): put the shim in the sandbox's work folder and set the PATH inside it, `bin/vde-sandbox --work DIR -- env PATH="DIR/shim:/usr/local/bin:/usr/bin:/bin" COMMAND`.
2. **Read the output in order.** Read it from the first step to the last, and find where the symptom sits in that order.
3. **Record the trace.** Report it verbatim, as the command printed it: what ran, in which order, and where the symptom appears. The one change allowed is that a credential, token, key or personal detail the output printed is replaced with `[REDACTED]`, visibly, and nothing else is altered. Put it in the issue or the pull request. The trace of a suspected vulnerability is the exception: it is never put in an issue, a pull request, a commit message or any other public text before its fix has shipped (`.gemini/RULES/security.md`). It is recorded verbatim and in full in the private places the security process names: the private ledger (`~/.vde-security/`, or the path in `VDE_SECURITY_DIR`) and, for a confirmed Vulnerability, the advisory's temporary private fork, whose pull request holds the RED and GREEN traces. The public issue says only that the trace is recorded privately, and gives the item number.
4. **Choose the fix, then test it against the same trace.** The run that showed the problem now shows it gone. A fix chosen from reading the code alone is not yet a remedy.
5. **Make the output a trace.** The output of a command is the trace for a student learning the system and for a maintainer diagnosing it. A step that takes long, or that a reader could take for a hang, announces itself before it starts, and what a command prints is exactly what happened, in the order it happened.

Where a real run cannot show the symptom, the trace says so and the finding is marked unverified. That is the case when the symptom depends on real Docker or network behaviour that a stand-in does not reproduce, and when the report names no command to run (a static finding): the evidence is then the code that was read, recorded as that, and the fix is not called a remedy until a safe real run shows the symptom gone.

### Sandbox for probes and scripts under test (binding)

Anything an agent executes under test, whether a script under test or a probe of a tool that installs, deletes or changes things, runs through `bin/vde-sandbox`. A rule written in a prompt is not a mechanism: on 2026-12-03 a probe of a cleanup step ran against a real system path, and only the fact that the directory was owned by root stopped it.

`bin/vde-sandbox` is a thin zsh wrapper around bubblewrap (`bwrap`) with fixed properties, each shown by `tests/unit/vde-sandbox.test.zsh`:

- the system is mounted read-only, so a write outside the work area fails with "Read-only file system";
- there is no real home: `/home` is an empty tmpfs, so the developer's `.ssh`, shell files and private security directory do not exist inside;
- there is one writable work directory (a fresh `/tmp/vde-XXXXXX` that the wrapper removes on exit, or one given with `--work`), and the work tree is bound read-only;
- there is no network (`--net` allows it), no `sudo` and no docker socket;
- there is a cleared environment, with HOME and TMPDIR inside the work directory;
- it refuses to start without `bwrap` and never falls back to running unsandboxed.

Run every script under test and every probe through `bin/vde-sandbox`. The unit suites keep their own hermetic scratch home; the sandbox covers what they do not: ad-hoc probes, review agents and a script run by hand. The Proof of Life needs docker by design and is out of scope, and so is the CI runner (it is already disposable). The detector is [`bin/vde-sandbox-detect.zsh`](../../bin/vde-sandbox-detect.zsh): it runs the unit suites (or the suites you name) through the sandbox, where the repository and the system are read-only, and names every suite whose output holds "Read-only file system" (any letter case) as a LEAK, also when the suite swallowed the error and passed. No suite is exempted by name: only the lines the suite's own harness prints as a test title (`[TEST]` or `[PASS]`, with or without colour codes) are not read as evidence, so a title may quote the message, and a `[FAIL]` line or a tool's error line always counts. A suite that fails there for another reason (it needs docker, the network or a running agent, which the sandbox removes) is listed as FAIL and not judged: it may still hide a leak, so a person looks at it. It reads a suite's stderr apart from its stdout: any matching line on stderr counts, and only on stdout are title lines skipped. It exits 1 when it finds a leak, and 4 when it found no leak but a suite could not be judged (a suite that was not judged is not a pass). What it does not see: a failed write whose message the suite suppresses and whose exit status is 0, a write into `/tmp` or `/run` (the sandbox gives those as writable scratch), and a "Permission denied" on a path that is not the caller's. It is run by hand and is not part of the push gate (a serial run of every suite took about 8.5 minutes on 2026-12-04); a leak it finds is fixed in its own change. The per-suite scratch check and the reaper for killed runs are described in the next subsection.

### Every suite cleans up after itself (binding)

The runner (`tests/run-sovereign-tests.zsh`) gives every suite its own private `TMPDIR`, a short directory under the run's scratch base, and checks it when the suite ends (`vde_suite_scratch_make` and `vde_suite_scratch_finish` in `lib/vde-test-env`). A suite that leaves a **file** in it, or a **process** whose command line names that directory or the suite's own `HOME` (a test's `ssh-agent` keeps its socket there), FAILS: a suite that would have passed gets exit code 70, and a suite that already failed keeps its own exit code; either way the report names the suite and each leftover (`[SCRATCH-LEAK]`), and the runner then stops the process and removes the directory. A suite that leaked is not rerun (a clean rerun must not hide a leak), and a suite whose private directory cannot be made is failed and not run. A leftover is a failure, not a list, because a pile of leftovers hides real isolation leaks and a leftover directory can hold private output. `vde_test_env_leave` stops the processes that name the scratch base it removes. A test that starts a long-lived process stops it itself on every exit path. The check only touches paths of the shapes the library makes (`s.*`, `vde-test-projects.*`, `jobhome.*`, `rerunhome.*`). Shown by `tests/unit/suite-scratch-check.test.zsh`.

The backstop for a run that was killed before it could clean up is `bin/vde-reap-scratch.zsh`, never the plan (a run removes its own scratch). It is a dry run unless given `--apply`, it cleans one base directory (`--base`, default `/tmp`) and nothing younger than `--min-age` seconds (default 86400, a day). It removes a direct child of the base only when the name is one the project makes (`vde-XXXXXX`, `vde-<label>.XXXXXX`, `vde-<label>-XXXXXX`, `vde-ssh-test-<pid>`, `vde-test-lock-excl-<pid>[.queue]`), it is a real directory and not a symlink, it belongs to the caller, it holds no git work tree or repository within three levels (that may hold unsaved work, so it is reported and left to a person), it and the newest thing inside it are older than the minimum age, and no process of the caller uses it (working directory, command line or open file). A test `ssh-agent` is stopped only when its socket sits under such a name, it is older than the minimum age and, when the directory still exists, the directory is reapable too; its program name is read again right before the signal. Every entry gets one line saying what was done or why it was kept, and a base that is the root, the real home, a parent of it, a symlink or not absolute is refused with exit code 2. Every entry is judged before any agent is stopped, because a stopped agent removes its socket and that touches the directory. The runner (`tests/run-sovereign-tests.zsh`) calls it with `--apply` once at its start and prints its summary line; a missing or failing reaper never fails the run, and `VDE_REAP_SCRATCH=0` turns the call off. Shown by `tests/unit/vde-reap-scratch.test.zsh`.

### Tools that change the system fail closed (binding)

Tools that change the system (they install packages, or delete or change files outside the repository) must fail closed outside their intended environment: when they cannot show that they run where they are meant to run, they stop and change nothing. The paths such tools delete can be overridden only in a test mode, and overrides are refused when they point at a home or system directory. The wiring test `tests/unit/sandbox-rule-wiring.test.zsh` pins this standard and the sandbox rule.

### Suites read as living documentation (binding)

A suite reads like the Proof of Life: a feature, its scenarios, and plain sentences about what is true of the project (not about what the test checks). This is the standing order for every new suite and for every suite that is converted.

- **The display text is written apart from the check code.** The sentence a reader sees is stored separately from the rule it invokes, so the output of a run can be written to a markdown file. The User's Guide, the Getting Started guide and the Developer's Handbook are to be generated from that output once the formatter exists. The existing guides give only the structure (the headings and their order) that the generated text fills in; their prose is not carried over unless a test backs it.
- **A line enters a guide only when it is backed by a test.** The test comes first and its sentence becomes the line; a hand-written line with no test behind it is a finding, not a pass. A sentence is published only when its check was shown to fail on a violating fixture (see "Mutation checks"); a scenario whose check cannot fail is not published, because it would put an unproven claim in a guide.
- **Display text that feeds a guide uses no mythos wording.** Write the plain terms (Toolset for armor, Governance for forge, Shared for shared-law) and no project lore. The mythos wording stays in the engine files only and is removed from a suite's text when that suite is converted.
- **A suite is setup, tests and cleanup (#978).** A new or converted suite names its three parts, its `main` calls `suite_run set_up the_scenarios clean_up`, and the file ends with `main "$@"` and `exit $?` (`tests/lib/suite-vocabulary.zsh`; the converted `tests/unit/vde-wider-checks.test.zsh` is the model). The cleanup runs once, on every way the suite can end: the tests finish, a sentence fails, the tests call `exit`, the setup fails half way (so the cleanup must cope with a setup that did only part of its work), or INT, TERM or HUP arrives (the suite then ends with 128 plus the signal). A cleanup that fails fails the suite, also when the tests called `exit 0`: while a suite runs, `exit` is a function that runs the cleanup first (before the exit hooks, so the cleanup still has the test environment's scratch base) and ends with the cleanup's status when the tests asked for 0. `builtin exit` bypasses that function; an exit hook, first in the list, still runs the cleanup. An `EXIT` trap set inside `main` is not the pattern: zsh does not run it when the suite is killed by TERM. Measured on a real run, killing the old wider-checks suite with TERM in the middle of a scenario left 2 folders and 3 processes; the converted suite left none. A signal that arrives while the suite waits for a program it started in the foreground is handled when that program ends.
- **Status.** The scenario vocabulary is `tests/lib/suite-vocabulary.zsh` (`feature`, `scenario`, `it`, `it_finds_nothing`, `spec_summary`); a new or converted suite uses it. The markdown formatter and the guard against trivial checks are not built yet (issue #937), and most suites are not converted. Until they exist, the existing generator `tests/scripts/generate_user_guide.py` stays as it is, including the hand-written introductions it reads from `docs/guides/user-guide-intros.yml`: those lines are not test-backed yet and are retired when the guides are generated from suite output (#937, #940). Write a new suite so its sentences already read this way and convert the existing suites one commit each under #937. Nothing here changes what a suite must prove: the evidence rules above (RED, GREEN, mutation) still apply.

### Which layer enforces which rule

| Rule | Enforced by | Status |
|------|-------------|--------|
| Suite discovery and exclusions with a reason | `tests/run-sovereign-tests.zsh` and `tests/unit/test-runner-coverage.test.zsh` | Implemented |
| Parallel unit suites (Sovereign runner, VDE_TEST_JOBS, tests/serial-unit-suites.txt) | `tests/run-sovereign-tests.zsh` and `tests/serial-unit-suites.txt` | Implemented |
| Test-size and determinism rule checks (a unit suite that starts a container, uses the network, sleeps or asserts an exact second or a sub-second upper bound is detected) | `bin/vde-test-size.zsh`, `tests/unit-size-exceptions.txt`, `tests/unit/test-size.test.zsh`, `tests/mutations/test-size.mut` | Implemented |
| Timing printed every run and per-step gate timing | `tests/run-sovereign-tests.zsh`, `githooks/gate-tree.zsh` and `lib/vde-junit-timing` (per-scenario Proof of Life timing); per-step timing (PR #783) | Implemented |
| Two-tier pre-push gate, stamps and no early release | `githooks/*`, `lib/vde-pol-stamp` and `lib/vde-gate-commits` (#770) | Implemented |
| Policy numbers match the tooling defaults | `tests/unit/testing-policy-wiring.test.zsh` | Implemented |
| Flake rerun once and FLAKY report | `tests/run-sovereign-tests.zsh`, `tests/unit/runner-flaky.test.zsh` | Implemented |
| Run history (one JSON line per suite per run) | `tests/run-sovereign-tests.zsh`, `tests/unit/runner-history.test.zsh` | Implemented |
| CI run history (the history file carried between CI runs in the cache, bound to 4 MiB and 7000 lines, size-checked at 5 MiB, this run's lines uploaded per run) | `.github/workflows/vde-ci.yml`, `tests/unit/ci-run-history.test.zsh` | Implemented |
| Repeat-flake threshold and quarantine | `tests/run-sovereign-tests.zsh`, `tests/flaky-quarantine.txt` and `tests/unit/runner-quarantine.test.zsh` | Implemented |
| History report (slowest, flakiest, run-time trend, delivery health: pipeline duration, change failure rate, recovery time) | [`bin/vde-test-report.zsh`](../../bin/vde-test-report.zsh) and [`tests/unit/test-report.test.zsh`](../../tests/unit/test-report.test.zsh) | Implemented |
| Gate step times (#837: one JSON line per gate step and per Proof of Life scenario; section (5) of the history report) | `lib/vde-gate-history`, `githooks/gate-tree.zsh`, `bin/vde-test-report.zsh`, `tests/unit/gate-step-history.test.zsh` | Implemented |
| JUnit XML results file (`VDE_TEST_JUNIT_FILE`: one testcase per suite, whose classname names its phase (`vde-sovereign.unit`, `.integration`, `.audit`, `.bdd`), failure, flakyFailure, skipped with reason; the pool's wall time is a property) | `tests/run-sovereign-tests.zsh` and `tests/unit/runner-junit.test.zsh` | Implemented |
| CI job summary (result, counts, failed/flaky/skipped suites, slowest suites, per-suite budget status (each unit suite against UNIT_SUITE_BUDGET_SECONDS; the time of a suite that was rerun is its first run plus the rerun), written to the GitHub job summary) | [`bin/vde-test-summary.zsh`](../../bin/vde-test-summary.zsh), the `Test results summary` step of `.github/workflows/vde-ci.yml` and `tests/unit/test-summary.test.zsh` | Implemented |
| Audit findings as SARIF 2.1.0 | Not yet in the tooling | Planned (#784) |
| Unit suite time budget enforcement | `bin/vde-test-budget.zsh`, `tests/unit-budget-exceptions.txt`, `tests/unit/test-budget.test.zsh`, `tests/unit/runner-budget.test.zsh`, `tests/mutations/test-budget.mut` | Implemented |
| Full tier time budget enforcement | `githooks/gate-tree.zsh`, `lib/vde-gate-commits`, `tests/unit/gate-full-tier-budget.test.zsh`, `tests/mutations/gate-full-tier-budget.mut` | Implemented |
| Pinned test environment | Not yet in the tooling | Planned (#780) |
| Mutation checks (engine, sentinel, harness and gate catalogues) | `bin/vde-mutate.zsh`, `tests/mutations/` | Implemented |
| Style (4-space indentation) conformance | Not yet in the tooling | Planned (#777) |
| Reviewer checklist (Testing Policy step in the reviewer skill) | `.gemini/SKILLS/reviewer.md` | Implemented |
| Determinism rules that no tool checks, so they are review rules, each marked "Review rule" in its bullet above (output under `LC_ALL`, a fixed seed, order independence, the duration clock, and the parts of the shared-state and leave-nothing-behind rules that no tool covers) | the reviewer checklist, `.gemini/SKILLS/reviewer.md`, and `tests/unit/determinism-enforcers.test.zsh` (every determinism rule names its enforcer, and the enforcer is a file that exists or the reviewer; `tests/mutations/determinism-enforcers.mut`) | Implemented |
| Test-first evidence in commits and pull requests (rule wording in every document agents load) | `docs/development/testing.md`, `.gemini/instructions.md`, `AGENTS.md`, `.gemini/RULES/testing.md`, `.gemini/RULES/testing-preamble.md`, the reviewer, coder and tester skills, and `tests/unit/test-first-commit-order.test.zsh` | Implemented |
| Pull request evidence check (RED and GREEN output in the body) | `bin/vde-check-pr-evidence.zsh` and `.github/workflows/pr-evidence.yml` (the workflow's check is a job that runs on every pull request and is never skipped; it is a required check on the default branch through the repository ruleset `defaults`, which accepts it only from the GitHub Actions app; the ruleset is a repository setting, outside the code) | Implemented |
| Every suite leaves nothing behind (per-suite `TMPDIR`, file and process check) | `lib/vde-test-env`, `tests/run-sovereign-tests.zsh`, `tests/unit/suite-scratch-check.test.zsh` | Implemented |
| Sandbox for anything an agent executes under test (`bin/vde-sandbox`, the rule in the preambles and rules, and the fail-closed standard) | `bin/vde-sandbox`, `tests/unit/vde-sandbox.test.zsh` and `tests/unit/sandbox-rule-wiring.test.zsh` | Implemented |
| The reaper for scratch and processes left by killed runs (`bin/vde-reap-scratch.zsh`, dry run unless `--apply`; the runner calls it with `--apply` at its start; in the push gate, whose steps run under a scratch `HOME`, the gate passes the real home as `VDE_REAL_HOME` and the reaper checks that instead, so the backstop runs there too) | `bin/vde-reap-scratch.zsh`, `githooks/gate-tree.zsh`, `tests/unit/vde-reap-scratch.test.zsh`, `tests/mutations/reaper-real-home.mut` | Implemented |
| The isolation-leak detector (`bin/vde-sandbox-detect.zsh`: the unit suites run inside the sandbox, a write outside scratch is named as a LEAK; run by hand, not in the gate) | `bin/vde-sandbox-detect.zsh`, `tests/unit/vde-sandbox-detect.test.zsh` | Implemented |

### Policy numbers

The values below are the same as `tests/test-policy.conf`. The wiring test `tests/unit/testing-policy-wiring.test.zsh` fails if they differ.

| Key | Value | Meaning |
|-----|-------|---------|
| `UNIT_SUITE_BUDGET_SECONDS` | `150` | Time budget for one unit suite. Budgets only go down. |
| `FULL_TIER_BUDGET_SECONDS` | `1500` | Time budget for the full certification of a tip. |
| `STAMP_TTL_SECONDS` | `1800` | How long a passed certification stamp stays valid for a push. Equals the default in `lib/vde-pol-stamp`. |
| `DOCKER_EVENTS_TIMEOUT_SECONDS` | `10` | Timeout for watching Docker events. Equals the default in `tests/run-sovereign-tests.zsh`. |
| `TEST_PARALLEL_JOBS` | `4` | The maximum number of unit suites run at once; the measured maximum, never raised without a new measurement. |
| `MAX_RUNNING_SPOKES` | `3` | Most Spokes that may run at once (Rule K). |
| `FLAKE_RERUN_ON_FAIL` | `1` | Whether a failing suite is rerun once before it is reported (1 = yes, 0 = no). `VDE_FLAKE_RERUN` overrides it for one run. |
| `FLAKE_WINDOW_RUNS` | `20` | How many recent runs are counted when judging flakes. |
| `FLAKE_FAIL_THRESHOLD` | `3` | Flakes within the window that fail the run. |

## 1. THE SUPREME GATE: @SYSTEM-SPINE
The System Spine tetrad is the foundational audit gate. If any pillar fails, the system triggers an immediate **Protocol Blockade**.

| Pillar | Technology | Verification Method |
|--------|------------|---------------------|
| I      | **Zsh**    | `zsh --version` (Voice of the Tribe) |
| II     | **Git**    | `git init` in transient workspace (The Chronicler) |
| III    | **Docker** | `docker run --rm` diagnostic probe (The World-Forge) |
| IV     | **SSH**    | `ssh-add -l` identity check (The Bridge) |

## 2. BDD PERFORMANCE METRICS (measured on the 1.5.6 baseline)
Measured on **2026-09-30** at commit `6308fe33`: full run of `behave tests/features/` on Linux with Docker 29.8.2 (6 min 17 s, the Python `jsonschema` module available to subprocesses). The suite is **not** at 100%.

| Metric | Count | Status |
|--------|-------|--------|
| **Total Features** | 28 (26 passed, 2 failed) | ❌ 2 FAILING |
| **Total Scenarios** | 116 (107 passed, 9 failed) | ❌ 9 FAILING |
| **Total Steps** | 720 (638 passed, 9 failed, 73 skipped) | ❌ 9 FAILING |
| **Undefined Steps** | 0 | ✅ NONE |
| **Scenario Pass Rate** | 92.2% (107 of 116) | ❌ BELOW 100% |

The Proof of Life (`proof-of-life-the-contract.feature`) passed 6 of 6 scenarios in this run. The CI-safe Sovereign Tests runner (`./tests/run-sovereign-tests.zsh`) passed 12 of 12 suites with `jsonschema` available and 11 of 12 without it (tracked in #492).

Failing scenarios at this commit, with the cause seen in the run log:

- `student-guidance/next-steps-guidance.feature` (8 scenarios, lines 14-78): the shared step `the Hub is synchronized to version 1.5.3` fails with `Sync error: Hub at 1.5.6, expected 1.5.3`, so none of them reaches the command under test. The version is hard-coded in the feature.
- `governance/gospel-audit.feature:20` "Detection of Undocumented Scripts": the audit printed `[GOSPEL-SUCCESS]` instead of `[CRITICAL FAILURE] Undocumented scripts detected`. `bin/vde-gospel-audit.zsh` skips its undocumented-script check when `docs/available-scripts.md` is missing, and that file does not exist in the repository.

Running the full suite against a Docker host is not side-effect free. In this measurement it removed the 4 stopped `vde-*` containers that existed beforehand (seen by comparing `docker ps -a` before and after; the responsible scenario was not identified) and re-dated tracked documents through the doc-sync scripts. Run it on a disposable host, or commit first and review `git status` afterwards.

## 3. CORE INFRASTRUCTURE SUITE
Located in `tests/features/core-infrastructure/` (22 feature files at commit `6308fe33`; the following is a non-exhaustive selection):

- **proof-of-life-the-contract.feature**: Verifies the 8 lifecycle states (create, rebuild, start, enter, stop, remove, add, uninstall).
- **system-spine.feature**: Hardens the 4 Pillars and deterministic Hub-to-Spoke ignition.
- **gateway-pillars.feature**: Verifies the Four Pillars Gateway before Proof of Life ignition.
- **jupyterlab-spoke.feature**: Certifies the Data Science stack and background service ignition.
- **tech-stack-cluster.feature**: Verifies parallel ignition of Python, PostgreSQL, and Redis as a unit.
- **usp-validation.feature**: Enforces Universal Script Parity across all registered VM setup scripts.
- **technical-integrity.feature**: Validates core technical integrity guards.
- **student-daily-usage.feature**: Verifies the student daily workflow end-to-end.
- **vde-init-empirical.feature**: Empirical verification of `vde init` lifecycle.
- **ssh-config-version.feature**: Validates SSH config versioning and synchronization.
- **sovereign-scope.feature**: Certifies VDE_ROOT_DIR relative pathing and portability.
- **location-blind-portability.feature**: Verifies location-blind execution from any working directory.
- **armor-integrity.feature**: Validates the Armor product runtime integrity.
- **armor-autonomy.feature**: Certifies AI-blind, Hub-blind student autonomy.
- **spoke-to-spoke-ssh.feature**: Verifies inter-Spoke SSH connectivity.
- **locking-recursion-fix.feature**: Validates config lock recursion prevention.
- **concurrency-queue.feature**: Verifies the 3-VM concurrent limit and queue behavior.
- **rust-path-repro.feature**: Validates Rust toolchain path resolution.
- **error-handling.feature**: Certifies error messaging and recovery paths.

## 4. EXECUTION PROTOCOLS

The commands below are for focused runs during work; these sections defer to the Testing Policy (binding), under which full-suite certification belongs to the pre-push gate.

### Full BDD Strike
```zsh
# Execute the complete behavior suite
behave
```

### Full System Test (Unit + Integration + BDD)
```zsh
# Standard Make target
make test
```

### Targeted Spine Check
```zsh
# Verify the 4 non-negotiable pillars
behave --tags @system-spine
```

## 5. HARDENED MANDATES

These mandates defer to the Testing Policy (binding) and to the fake-test rule in `.gemini/RULES/fake_tests.md` where they differ.

- **Zero Placeholder Policy**: No "pink" steps permitted. Every assertion MUST verify physical file existence, container state, or network response.
- **Auto-Cleanup**: The `after_scenario` hook in `environment.py` ensures 100% removal of test containers (labeled `vde.test=true`).
- **USP Compliance**: Every hydration script in `scripts/setup/` must pass the `usp-validation` suite before it is considered production Beskar.

## 6. ROUTER UNIT TESTS

`bin/vde` and `lib/vde-actions` are covered by Docker-free unit tests (run one with `zsh tests/unit/<name>.test.zsh`):

| File | Covers |
|------|--------|
| `vde-actions.test.zsh` | The eight action handlers in a sandbox with a stub `docker`: usage errors, unknown aliases, absent/present containers, failing docker operations, exit statuses, `function-trace` transparency. |
| `vde-router-exit-status.test.zsh` | Unknown command and bare `vde` exit 2; `vde help` exits 0. |
| `vde-router-delegate-args.test.zsh` | Typed arguments reach `audit`, `check-tetrad`/`spine-check`, `heal` and `dns-check`. |

How to verify a router change (characterization against a stub `docker`, trace comparison, mutation checks):
[router-handlers](router-handlers.md#8-verifying-a-change-to-the-router).

## 7. HOW CI FINDS THE UNIT TESTS

CI's "Sovereign Tests" job runs `tests/run-sovereign-tests.zsh`, which DISCOVERS every `tests/unit/*.test.zsh` and runs it: a new suite needs no edit to the runner. The only exclusions are the suites named in `tests/ci-unit-exclusions.txt`, one `<suite> <reason>` per line. A reason is mandatory and an entry naming a suite that does not exist is an error, so the list cannot rot silently; prefer a suite that skips loudly inside itself over an entry there.

- `zsh tests/run-sovereign-tests.zsh --list` prints the plan (`run  <suite>` / `skip <suite> :: <reason>`) and exits before the audit and before running anything.
- `tests/unit/test-runner-coverage.test.zsh` is the drift guard: every suite on disk is either run or excluded with a reason. The runner refuses to start on an exclusion with no reason (an inline `#` comment is not a reason), one that does not name a `*.test.zsh` suite, one for a suite that does not exist, or a suite listed twice.
- A suite passes or fails by its exit status alone.

---
**Status:** SYSTEM CERTIFIED (1.5.7)
