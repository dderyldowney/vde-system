# Available Scripts
<!-- @shared-law (Sovereign Law) -->

Overview of all scripts included with VDE.

[← Back to README](../../README.md)

---

## Core Scripts

### VDE Unified Command (Recommended)

The `vde` command is the canonical entry point for the **Sovereign Evolution**. It wraps all infrastructure logic in the `vde_run` safety layer, ensuring Zsh purity and system integrity.

| Command | Purpose | Usage |
| --------- | --------- | ------- |
| `vde init` | **The Initialization Ritual**: Hydrate infrastructure, SSH keys, networks, and build vde-base. | `vde init` |
| `vde create <vm>` | Create a new VM Spoke from the Beskar Registry. | `vde create python` |
| `vde path-of-the-foundling` | **The Path of the Foundling**: Interactive onboarding ritual for new students. | `vde path-of-the-foundling` |
| `vde rebuild <vm>` | Re-forge a Spoke's Docker image (uses Docker cache by default; pass `--no-cache` for a clean rebuild). | `vde rebuild python` |
| `vde start <vm>` | Ignite a VM Spoke. Performs "System Breath" resource check. | `vde start python` |
| `vde stop <vm>` | Quench (stop) a running VM. | `vde stop postgres` |
| `vde restart <vm>` | Restart one or more active Spokes. | `vde restart rust` |
| `vde remove <vm>` | Dissolve (remove) a VM instance and its locks. (Aliases: `rm`, `delete`) | `vde remove rust` |
| `vde nuke` | **The Great Quench**: Remove VDE's own state; **preserves** `projects/` and `data/` (offers to move them first). | `vde nuke` |
| `vde set-projects-dir [<path>]` | Re-point the Projects base: move per-alias subfolders, update `.env` (`VDE_PROJECTS_DIR`), regenerate compose configs. | `vde set-projects-dir "$HOME/Projects"` |
| `vde exec <vm> <cmd>` | Execute a command inside a Spoke without a full login shell. | `vde exec go "go version"` |
| `vde enter <vm>` | The Sovereign Handshake: Enter a Spoke's login shell. (Alias: `ssh`) | `vde enter rust` |
| `vde add <name>` | Dynamic Expansion: Register a new Spoke type. | `vde add --pkgs "htop" myvm` |
| `vde uninstall <vm>` | Permanent Removal: Remove a Spoke type from the Registry. | `vde uninstall elixir` |
| `vde list` | Audit all predefined and custom Spokes. | `vde list` |
| `vde ps` | List all running VDE-managed containers. (Alias: `status`) | `vde ps` |
| `vde vision` | **The Archivist’s Vision**: Real-time Markdown-based status grid. | `vde vision` |
| `vde inspect <vm>` | Inspect container metadata and labels. | `vde inspect python` |
| `vde logs <vm>` | Tail the logs of a specific Spoke. | `vde logs redis` |
| `vde images` | List all VDE-managed Docker images. | `vde images` |
| `vde stats` | View real-time resource usage of active Spokes. | `vde stats` |
| `vde health` | Run the System Spine health check. | `vde health` |
| `vde audit` | Verify the structural integrity of the Sovereign Artifact Set. | `vde audit` |
| `vde check-tetrad` | **The Tetrad Check**: Verify Zsh, Git, Docker, and SSH pillars. (Alias: `spine-check`) | `vde check-tetrad` |
| `vde cluster <cmd>` | Orchestrate multi-VM clusters (Tech Stacks). | `vde cluster start python-stack` |
| `vde ssh-setup` | Manage VDE SSH environment (keys, agent, config). | `vde ssh-setup init` |
| `vde ssh-sync` | Sync VDE SSH public keys to the build context. | `vde ssh-sync` |
| `vde networks` | Audit and manage the `vde-net` Docker bridges. | `vde networks` |
| `vde validate` | Verify the integrity of the Beskar Registry (JSON schemas). | `vde validate` |
| `vde prune` | **Repository Housekeeping**: Default/dry-run plans only. `--apply` deletes old repository housekeeping files and archives old plans/scripts/release records, prompting unless `--yes` is supplied. Student `logs/` and `backup/` are excluded. Timeframes: `7d` (default), `3d`, `24h`, `12h`. Use `vde clean` for Docker disk cleanup. | `vde prune [--timeframe 7d] [--dry-run | --apply] [--yes]` |
| `vde rebuild-cache` | Force a re-smelt of the internal VM cache. | `vde rebuild-cache` |
| `vde sync-version` | Synchronize versioning across the Hub and Spokes. | `vde sync-version` |
| `vde port <alias>` | Retrieve the assigned SSH port for a Spoke. | `vde port python` |
| `vde info` | Detailed system and environment diagnostic dump. | `vde info` |
| `vde dns-check` | **The Handshake Ritual**: Verify cross-Spoke DNS resolution. | `vde dns-check <src> <tgt> [port]` |
| `vde usb-map` | **The Socket Ledger**: Report stable per-port names for attached USB serial boards. | `vde usb-map <name> [name ...]` |
| `vde matrix-audit` | Exhaustive verification of every registered VM type (Serialized). | `vde matrix-audit` |
| `vde matrix-rebuild` | Comprehensive non-cached re-forging of the absolute Spoke matrix. | `vde matrix-rebuild` |
| `vde-enforce-uap.zsh` | **The Rule Spine**: Enforce Universal Agent Protocol compliance. | `bin/vde-enforce-uap.zsh` |
| `vde-spine-check.zsh` | **The Tetrad Check**: Verify Zsh, Git, Docker, and SSH pillars. | `bin/vde-spine-check.zsh` |
| `vde-gospel-audit.zsh` | **The Gospel Auditor**: Verify structural integrity of the Sovereign Artifact Set. | `bin/vde-gospel-audit.zsh` |
| `vde-heal-docs.zsh` | **The Self-Healer**: Autonomously synchronize Gospel documentation with the physical Forge. | `bin/vde-heal-docs.zsh` |

---

## Maintenance & Development Scripts

These scripts provide specialized maintenance, automation, and development support.

| Script | Purpose |
| -------- | --------- |
| `vde-bootstrap` | Initial Hub installation and dependency check. |
| `vde-set-projects-dir` | **@armor Engine Core** (zsh): Re-point the Projects base — resolve/create/validate the new base, move per-alias subfolders (skipping collisions), update `.env` `VDE_PROJECTS_DIR`, and regenerate compose configs via `generate-all-configs`. |
| `generate-all-configs` | Smelt all Spoke compose and SSH configurations. Invoked by `vde-set-projects-dir` after the base changes. |
| `cleanup-ports` | Purge stale or orphaned entries from the port registry. |
| `vde-prune.zsh` | Repository housekeeping maintenance: default/dry-run planning; interactive `--apply` or scripted `--apply --yes`; student `logs/`/`backup/` excluded; historical `docs/releases` retain prune behavior; current baseline protected. Supported timeframes `7d`, `3d`, `24h`, `12h`. Docker disk cleanup is handled by `vde clean`. |
| `vde-upgrade.zsh` | Brings the install up to date with the branch it is on: fetches that branch from `origin` and fast-forwards to it; `--dry-run` previews; refuses (changing nothing) on a non-git install, a detached HEAD, no `origin`, a branch `origin` lacks or an `origin` that cannot be reached (exit 3), while a rebuild or start is running (exit 9), diverged history, or local edits to files the update also changes; reads the Dockerfiles in the new version and advises `vde rebuild base <spoke> ...` when the base image's inputs changed, `vde rebuild <spoke> ...` when only Spoke inputs did, and nothing otherwise. |
| `validate-schemas.zsh` | Verify Beskar Registry integrity against JSON schemas. |
| `vde-tactical-sweep.zsh` | Perform a project-wide cleanup of containers and locks. |
| `vde-poll` | Continuous health monitoring of the Spoke ecosystem. |
| `install-githooks` | Install the VDE Sentinel and Gatekeeper git hooks. |
| `check-zsh-shebang.zsh` | CI ritual to enforce the Zsh-only mandate. |
| `targeted-test.zsh` | Execute specific BDD or unit test suites. |
| `vde-test-report.zsh` | Report on the local test-run history (`vde-test-history.jsonl` in the git common directory) that the Sovereign runner records: slowest suites, flakiest suites and the run-time trend over the newest runs. It also prints a delivery-health section with the DORA measures that test runs can show: pipeline duration, change failure rate and recovery time (in `--format json` the object `dora`). Deployment frequency and lead time are not reported, because they need deployment data. Options: `--file`, `--runs`, `--top`, `--format text\|json`. Skips unreadable lines; reads the history only, writes nothing. |
| `vde-sandbox` | **@forge** (zsh): Run a command inside bubblewrap so a script under test or a probe cannot touch the real machine: the system is read-only, there is no real home, there is one writable work directory (a fresh `/tmp/vde-XXXXXX` removed on exit, or `--work DIR`), no network (`--net` allows it), no sudo or docker socket, and a cleared environment. `--ro DIR` and `--rw DIR` add one more directory. Refuses to start without `bwrap` (exit 3) and never falls back to running unsandboxed; usage errors and refused directories exit 2; otherwise the command's own exit status. |
| `vde-reap-scratch.zsh` | **@forge** (zsh): The age-based backstop for scratch that killed runs left behind (#843). A dry run unless given `--apply`; cleans one base (`--base`, default `/tmp`) and nothing younger than `--min-age` seconds (default 86400). It removes only a direct child whose name the project makes, that is a real directory (never a symlink), owned by you, holds no git work tree, is old (so is the newest file inside) and is used by no process; it stops a test `ssh-agent` only when its socket sits under such a name and it is old enough. A refused base or bad option exits 2. The test runner calls it with `--apply` at its start (`VDE_REAP_SCRATCH=0` turns that off). Rules and proof: `docs/development/testing.md`, `tests/unit/vde-reap-scratch.test.zsh`. |
| `vde-sandbox-detect.zsh` | **@forge** (zsh): The isolation-leak detector (#843). Runs test suites through `vde-sandbox` (the repository and the system read-only, the real home hidden) and names every suite whose output holds "Read-only file system" (any letter case) as a `LEAK`, also when the suite swallowed the error and passed (no suite is exempted by name; only `[TEST]` and `[PASS]` title lines are not read as evidence); a suite that fails there for another reason is listed `FAIL` and not judged. Usage: `vde-sandbox-detect.zsh [--timeout SECONDS] [suite.test.zsh ...]` (no suite: every `tests/unit/*.test.zsh`; default timeout 600 seconds a suite). Exit 0 every suite judged and none leaks, 1 a leak was found, 4 no leak but a suite was not judged (it failed for another reason), 2 usage error, 3 bwrap missing. Not seen: a suppressed write error with exit 0, writes into `/tmp` or `/run`, and "Permission denied" on paths that are not the caller's. Run by hand, not in the push gate. |
| `vde-pol-cache-report.zsh` | Read-only report on the gate history: for each full-tier run the build cache size recorded just before the Proof of Life and the Proof of Life time, the median, the slow runs (more than 1.5 times the median) and a verdict on whether slow runs start with a smaller cache. `--file FILE`, `--last N`. Needs the cache readings the push gate records. Tested by `tests/unit/pol-cache-report.test.zsh`. |
| `vde-test-history.zsh` | Everything the CI does to the test run history file: `bound`, `merge` (chronological, no duplicates, bounded), `since` (one run's lines) and `check` (size limit). Tested by `tests/unit/test-history-script.test.zsh`. |
| `vde-test-size.zsh` | Reports a unit suite that runs `sleep`, a network client or a container command, or asserts an exact second or a sub-second upper bound on a duration, unless `tests/unit-size-exceptions.txt` lists it with a maximum that only goes down; `tests/unit/test-size.test.zsh` runs it on the real tree. |
| `vde-run-touched-suites.zsh` | Lists, and with `--run` runs, every unit suite that names a file the change touches (Refs #830): the files that differ from `--base REF` (default: the merge base with `origin/develop`) plus untracked files, each matched as a fixed string; a changed suite is listed itself. A renamed file counts under both paths. `--run` gives each suite its own scratch HOME and TMPDIR under one `/tmp/vde-XXXXXX` root (removed on every exit, including a hang-up), clears the caller's Git variables, sets `VDE_ROOT_DIR` to the checkout, fails a suite that leaves a file or process behind, and kills one that outlives `VDE_TOUCHED_TIMEOUT` (900 s) plus `VDE_TOUCHED_KILL_AFTER` (30 s). A discovery step that fails ends the run with exit 2. Run it before every commit (`.gemini/RULES/workflow.md`); `tests/unit/run-touched-suites.test.zsh` covers it. |
| `vde-guide-roadmap.zsh` | Reports which of the ten steps of the plan to generate the guides from the test suites are done (Refs #940, #937): one line per step, `Step N done`, `Step N in progress` (part of its work exists) or `Step N not built yet`, the last two with the reason, judged from the live tree and never from a stored status, then `Steps done: X of 10`. A step that builds a file counts only when a unit suite uses it and, for a script or library, a mutation catalogue targets it; a file built under another name is reported. `--root DIR` judges another tree; `tests/unit/guide-roadmap.test.zsh` runs it on fixture trees and `tests/features/governance/guide-roadmap.feature` shows the report as one scenario per step. |
| `vde-conflict-markers.zsh` | Reports every leftover merge-conflict marker in tracked and new files; exit 1 when one is found. |
| `vde-repeat-suite.zsh` | Runs one unit suite again and again (`--runs N`, default 10), each time in a fresh scratch HOME and TMPDIR under a deadline (`VDE_REPEAT_TIMEOUT`, default 300 seconds), and prints one line per run; a failed run names its first `[FAIL]` line, or the last two lines of its output when the suite printed none (Refs #967, #962). Exit 1 when any run failed. The manual workflow `.github/workflows/repeat-suite.yml` runs it on a CI runner; `tests/unit/vde-repeat-suite.test.zsh` runs it on fixture suites. |
| `vde-gate-clock.zsh` | Shows the progress of a running push gate in one status line (run it in a second terminal; Ctrl-C stops it): the time elapsed against the time expected, the step in progress, the suites running, and whether the Proof of Life is expected to be warm or cold, with the reason. Each step's estimate is the median of that step's last 10 passing measurements in the gate history (`GC_WINDOW` changes the window); a failed measurement is left out, and a run that failed late still contributes its earlier passing steps. It watches the repository it is run from, or the repository named as its argument. |
| `vde-wider-checks.zsh` | Runs the checks that are run before a push, as one command: the Sovereign Audit, the indentation check, the special-names check, the mutation catalogue check, the suites that name touched files, the Gospel audit and the test size check. It always runs all of them; a passing step shows the last line of its output, and a failing step shows its whole output, so the reason is where the failure is. `--root DIR` picks the repository, `--only STEP[,STEP...]` runs some steps. Exit 0 when no step failed, 1 when one did, 2 for a usage error. |
| `vde-worktree-finish.zsh` | **@forge** (zsh): Removes the worktree of a finished Strike, then the session scratch root (a direct child of `--base`, default `/tmp`, named `vde-` and six letters or digits) that held it when nothing else is left in it (#978). Usage: `vde-worktree-finish.zsh [--base DIR] [--discard-ignored] WORKTREE`. Refuses the main checkout and a worktree that holds work that would be lost (uncommitted changes, files marked assume-unchanged or skip-worktree, ignored files other than `.cache` and `.docker-state` unless `--discard-ignored`); a retry after the worktree is gone still cleans the root; leaves the branch for the merge to delete. Exit 0 done, 1 refused (work would be lost), 2 usage error or not a linked worktree, 3 the root still holds other things (named), 4 git could not remove the worktree, 5 the root could not be removed. Tested by `tests/unit/vde-worktree-finish.test.zsh`. |
| `vde-mutation-catalogues.zsh` | Lists the mutation catalogues for the CI matrix (Refs #983): the name of every `tests/mutations/*.mut` file (or of the folder given as its argument) as `catalogues=["a","b"]`, in byte order. With `GITHUB_OUTPUT` set (GitHub Actions) the line is appended to that file; the CI job "Mutation catalogues (plan)" runs it and the mutation job takes its matrix from the result. It refuses (exit 1) a folder with no catalogue, more than 256 catalogues (the most legs a matrix may have), and a name with anything but letters, digits, dot, underscore and hyphen. `tests/unit/ci-mutation-matrix.test.zsh` runs it. |
| `vde-indent-check.zsh` | Judges every indented line of every tracked shell script against the 4-space standard (#777): a tab or a width that is not a multiple of 4 is a stray line. Comments, here-document bodies and continuation lines are not judged. There is no list of exceptions. `--root DIR` judges another git tree; `tests/unit/indent-check.test.zsh` runs it. |
| `vde-special-names-check.zsh` | Finds a special zsh name (`path`, `status`, `argv` and the others on the list `.gemini/RULES/special-zsh-names.txt`, taken from the zsh manual) used as a variable of a script: a `for` or `select` loop variable, a `read`, `vared` or `getopts` target, a name declared with `local`, `typeset`, `declare`, `integer`, `float`, `readonly`, `private` or `export`, an assignment (also an element such as `path[1]=x`, and `let`), or a `print -v` target (#1021, rule `.gemini/RULES/special-zsh-names.md`). It judges every tracked zsh script and every zsh or shell example in a tracked Markdown file (fenced with backticks or tildes); a line continued with a backslash is judged as one line, and a file it could not search ends the run with status 2, never as clean. Comments, quoted text and here-document bodies are not judged. A setting set on purpose (`PATH=dir command`, `local IFS`) is not a finding. There is no list of exceptions. `--root DIR` judges another tree, `--names FILE` another names list; exit 0 clean, 1 findings, 2 bad argument or a file that could not be searched. `tests/unit/special-names-check.test.zsh` runs it on small trees and `tests/unit/special-names-this-repository.test.zsh` on this repository. |
| `vde-test-budget.zsh` | Judges the unit suites of a Sovereign run against `UNIT_SUITE_BUDGET_SECONDS` and the justified exceptions in `tests/unit-budget-exceptions.txt`; the runner calls it and fails the run on an unjustified suite over budget. |
| `vde-test-summary.zsh` | Markdown summary that reads the JUnit XML results file written by `tests/run-sovereign-tests.zsh` (`VDE_TEST_JUNIT_FILE`). Prints the result, counts, failed, flaky and skipped suites, slowest suites and the PER-SUITE time budget status: each unit suite is compared with `UNIT_SUITE_BUDGET_SECONDS`, and suites over it are listed; the parallel pool wall time is information only. Options: `--junit PATH`, `--top N`, `--budget SECONDS` (the per-suite budget). Exit codes: 0 printed, 2 usage error, or a file that is missing, unreadable, truncated or not a results file of the runner. Used by the CI job summary (Signet #784). |
| [`vde-security-tools.zsh`](../../bin/vde-security-tools.zsh) | Pinned installer for the security tools (Forge only). Commands: `install [NAME...]`, `verify [NAME...]`, `list`, and the option `--pins FILE`. Reads `.gemini_security/tools.pins` (name, version, https url, sha256, member), downloads each tool and compares its sha256 with the pin BEFORE unpacking; a mismatch is refused (exit 1, nothing installed). Installs under `tools/pinned` in the private security directory (outside the repository, mode 0700) and never overwrites anything outside `tools/pinned`. `verify` also reports a program changed after install. Exit codes: 0 done, 1 a download, pin or installed program did not check out, 2 usage error or a bad pins file. Installs run one at a time (a lock in `tools/pinned`). A new version is staged and swapped in, so a failed install leaves the previous one untouched. The pinned programs are Linux x86_64 only, and other hosts are refused before any download. |
| `paired_update_enforcer` | Paired-update check (Signet #641): `.gemini/STATE/session_handover.md` and `plans/session_handover_remediation.md` must carry the Paired Update Policy and link to each other, and a PR that changes one must change the other (diff against `VDE_PAIRED_BASE`, default `origin/develop`; `VDE_PAIRED_DIFF=skip` for promotions into main/stable). |
| `add-vm-type` | Low-level script to register a new VM type in the Beskar Registry. |
| `list-vms` | Low-level script to audit registered VM types. |
| `uninstall-vm-type` | Low-level script to permanently remove a VM type. |
| `ssh-setup` | Orchestrate local SSH key generation and configuration. |
| `ssh-agent-setup` | Secure initialization of the SSH agent for the Forge. |
| `ssh-sync` | Synchronize SSH public keys to the Docker build context. |
| `ssh-vm` | Primary bridge logic for connecting to Spoke SSH servers. |
| `vde-check-tetrad.zsh` | Fast technical gate for verifying core dependencies. |
| `vde-check-workflow-types.zsh` | Workflow activity-type check: fails a workflow whose `pull_request` or `pull_request_target` `types:` list names a type GitHub does not document (for example `synchronized`, the name is `synchronize`). Takes an optional directory, default `.github/workflows`; exit 0 pass, 1 an invalid type, 2 usage error. Run by `tests/unit/workflow-pr-types.test.zsh`. |
| `vde-lint-yaml.zsh` | Workflow and YAML lint check (Refs #782): runs actionlint on the workflow files and yamllint on every YAML file git carries except those under `templates/`, and fails on an error of either (yamllint warnings are not shown or counted). Takes an optional `--root DIR` (default: this repository). Exit 0 pass, 1 an error reported, 2 usage error, 3 a required tool is not installed (fails closed). CI runs it as a blocking step and installs both tools at pinned versions with `.github/actions/lint-tools`; `tests/unit/lint-yaml.test.zsh` runs the real tools on fixtures. |
| `vde-mutate.zsh` | Mutation checks (issue #879): applies each defect named in a catalogue (`tests/mutations/*.mut`, tab-separated `ID FILE FIND REPLACE SUITE`) to a scratch copy of the tree, runs the named suite there under a scratch `HOME`/`TMPDIR` and a deadline (`VDE_MUTATE_TIMEOUT`), and reports `KILLED` (with the suite's first failing line), `SURVIVED` (the suite does not notice it: a defect in the test) or `STALE` (the catalogue no longer matches the code, or the file resolves outside the tree), each with its seconds. Usage `vde-mutate.zsh [--check] [--record FILE] [--root DIR] CATALOGUE...` (`--check` runs no suite; `--record` appends JSON lines for tracking). Exit 0 all killed, 1 a survivor or a stale mutant, 2 usage, 3 malformed catalogue (an empty one too), 4 a suite fails unmutated or a mutant cannot be written, 5 the `--record` file could not be written. Never edits the tree it judges. Run by the CI job "Mutation checks"; rule and format in the Testing Policy subsection "Mutation checks (binding)". |
| `vde-pr-reviewers.zsh` | Review-sentinel report for one pull request head: says whether Sourcery and CodeQL reviewed the CURRENT head (the check run on the head sha, plus Sourcery's comment activity inside that check's window), or were skipped for budget, absent, failed, unverified or pending. Usage `vde-pr-reviewers.zsh [--repo OWNER/NAME] PR_NUMBER` (repo defaults to the origin remote); reads GitHub through `gh`. Exit 0 every sentinel reviewed, 1 one did not, 2 usage error, 3 pending, 4 GitHub could not be read. Proven by two suites: the offline unit suite `tests/unit/pr-reviewers.test.zsh` (usage, CI wiring, documentation pins) and the live suite `tests/live/pr-reviewers-live.test.zsh` (size "Live"; real `gh` on real merged pull requests; its cases need `GH_TOKEN`, else they skip loudly as UNVERIFIED; CI runs it in its own step, "Review sentinel report (live GitHub)", with the job token and `VDE_REQUIRE_LIVE_GH=1`, which turns a skip into a failure). A check run is trusted by its owning app (`sourcery-ai`, `github-advanced-security`), not by its name. If its suite goes RED, check the format first (GitHub may have changed how it reports): see the Testing Policy subsection "A test that reads a live service goes RED: check the format first (binding)". |
| `vde-check-pr-evidence.zsh` | Pull request evidence check: fails a pull request body that lacks RED and GREEN output in a fenced block (reads VDE_PR_BODY, VDE_PR_AUTHOR, VDE_PR_HEAD_REF, VDE_PR_HEAD_REPO, VDE_PR_BASE_REPO; run by `.github/workflows/pr-evidence.yml`). |
| `vde-conformance-matrix-check.zsh` | Conformance matrix check: `vde-conformance-matrix-check.zsh [--full] [--root DIR] FILE` fails a matrix row that lacks one of its six fields, has a status outside the list (`not met` only with `--full`), a date that is not a day on the calendar, a standard with no version (or "no version"), a source with no read date, evidence that is missing or names a file that does not exist, a documented deviation that gives no `Reason:`, or a line of the table that does not start with a bar; `--full` is refused for a file inside the repository; a good file prints nothing (exit 0; 1 a problem; 2 usage). It checks `docs/governance/conformance-matrix.md` (suite `tests/unit/conformance-matrix.test.zsh`). |
| `vde-security-audit.zsh` | Execute deep security and privacy audits across the Forge. |
| `vde-matrix-audit.zsh` | Logic for exhaustive verification of the Spoke matrix. |
| `vde-matrix-rebuild.zsh` | Logic for comprehensive re-forging of all Spoke images. |
| `demo-schema-updates.zsh` | Ritual to demonstrate and verify registry schema evolution. |
| `generate_video` | Render a console GIF of typed commands with VHS (zsh shell) so a command can be shown, not only described. Usage: `generate_video <output.gif> "Type 'vde list'; Enter; Sleep 2s;"`; commands may also come from stdin; the font is DejaVu Sans Mono unless `VDE_VIDEO_FONT` names another installed font. |
| `remediate-installation-ambiguity.zsh` | Patch script to resolve installation path drift. |
| `remediate-phase24-sleep.zsh` | Tactical remediation for forbidden sleep calls. |
| `migrate-configs-to-categories.zsh` | Migrate Spoke configurations to new categorized structure. |
| `vde-armor-heal.zsh` | Emergency healing script for Project 1 (Armor) components. |
| `vde-purify-paths.zsh` | Mass path purification utility. Replaces absolute path derivation logic (:a) with Zsh-native relative derivation. |
| `vde-sync-context` | Review and refresh VDE context documentation against the current codebase state. |
| `nuke-vde` | **The Great Quench**: Remove VDE's own state (Spokes, images, Docker network/volumes, SSH config+keys at `$HOME/.ssh/vde`, logs, env-files, caches, locks). **Preserves** `projects/` and `data/` and offers to move them to a safe location first. |

---

## Script Locations

The VDE repository follows a strict structural mandate. All binaries reside in `bin/` and rely on the libraries in `lib/`.

```
VDE_ROOT/
├── bin/
│   ├── vde                     # Unified Command Entry Point (THE WAY)
│   ├── vde-init                # Infrastructure Ritual Logic
│   ├── vde-rebuild             # Image Re-forging Logic
│   ├── vde-vision              # Observability Dashboard Logic
│   ├── vde-networks            # Bridge Management
│   ├── vde-ps / vde-logs       # Docker Proxy Tools
│   ├── vde-enforce-uap.zsh     # The Rule Spine (Compliance)
│   ├── install-githooks        # Activation Ritual for Forge Laws
│   └── ...                     # Specialized lifecycle scripts
├── githooks/
│   ├── pre-commit              # The Pre-Strike Sentinel (Purity Gate)
│   └── ...                     # Tracked Git hooks
├── lib/
```

**This is the Way.**
