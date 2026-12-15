---
# @forge (Governance Sentinel)
name: vde-test
description: "Smart test runner that detects changed files and runs only the minimal appropriate tests, not the full suite during debugging. Pass a feature name to run it directly, or full for the whole suite."
---
# VDE-TEST
<!-- @forge (Governance Sentinel) -->

> **Security (binding):** every action here is bound by [.gemini/RULES/security-preamble.md](../RULES/security-preamble.md). NO AID TO THE ENEMY: nothing public about unfixed weaknesses; when unsure, keep it private.

Smart test runner — detects what changed and runs the minimal appropriate tests.

## Usage
/vde-test $ARGUMENTS

## Execution

**Step 1: Detect Changes**

```zsh
git diff --name-only HEAD
git diff --name-only --cached
```

**Step 2: Select Test Scope**

| Changed Files | Test Command |
|--------------|-------------|
| `lib/`, `bin/`, `configs/`, `data/`, a rule, skill, command or other agent instruction file | `zsh bin/vde-run-touched-suites.zsh --run` (every unit suite that names a changed file), then the feature file(s) that exercise it |
| `tests/features/steps/*.py` | Run the feature file(s) for those steps |
| `$ARGUMENTS` = feature name | Run that feature directly |
| `$ARGUMENTS` = `full` | Run `./tests/run-sovereign-tests.zsh` (the CI-safe suite), then `python3 -m behave tests/features/` (Docker required) |

**Step 3: Execute**
Run the command and read its output yourself. Spawn a test runner or log analyzer only when the job is large enough to be worth the helper's measured cost, and report that cost to the User in the same turn.

- Run the selected test command with `--no-capture` for a feature file
- Read the output for failures and for fake test patterns per `.gemini/RULES/fake_tests.md`

**Step 4: Report**

```
TEST SCOPE: <what was run and why>
RESULT: PASS/FAIL (<N> scenarios, <M> steps)
FAILURES: <list with file:line>
FAKE TEST VIOLATIONS: <any detected>
ACTION REQUIRED: <fix list or CLEAN>
```

**Never run full suite during debugging.** Isolate → fix → verify → full suite at end only.