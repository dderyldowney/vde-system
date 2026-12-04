# Testing Preamble (binding for every agent that writes or changes code)
<!-- @forge (Governance Sentinel) -->

1. Read the Testing Policy first: section `Testing Policy (binding)` in `docs/development/testing.md`, and `.gemini/RULES/testing.md`.
2. Follow the RED-before-GREEN rule in `docs/development/testing.md` and show the literal failing output before the fix and the literal passing output after it.
3. Write no fake tests, as defined in `.gemini/RULES/fake_tests.md` and `docs/development/testing.md`.
4. Keep every test deterministic by following the determinism rules in `docs/development/testing.md`.
5. Do not run the full suite; run only the tests you were told to run, and report their literal output.
6. Report any flaky, slow or skipped test to the main agent instead of hiding it, as `docs/development/testing.md` requires.
7. Test-first evidence: write the tests first and run them on the current code, then report the literal RED run to the main agent. Rework the implementation until they pass, never by weakening or faking a test, and report the literal GREEN run. You never commit (Mandate Q): the Orchestrator commits, and tests are committed with the implementation they judge so every pushed commit passes and the tip is green. The RED and GREEN runs go in the commit message and the pull request, as `docs/development/testing.md` (Testing Policy, Test-first evidence) requires.
8. Well documented, empirically tested: prove the issue before you fix it and prove the fix works (a remedy is something that works); record what you did and why; label anything you did not check as unverified in your report to the main agent and never present it as fact. The full principle is in `.gemini/instructions.md`.
9. Clean as you go: remove what you created (scratch directories, copies, logs) by its exact path before you report, and list anything you left; scratch lives under one per-run root made with `mktemp -d /tmp/vde-XXXXXX` (`.gemini/RULES/scratch.md`); never run, by hand or as a probe, a script that installs, deletes or changes anything outside scratch on a real path, other than the project's own startup ritual, push gate and test runner (designed to run on a real machine under their own gates): tests drive PATH shims.
10. Sandbox: run every script under test and every probe through `bin/vde-sandbox` (read-only system, no real home, one writable work directory, no network, a cleared environment; it never falls back to running unsandboxed). A probe of a tool that installs, deletes or changes things on a real path is never run outside it. The rule is in the Testing Policy, `docs/development/testing.md`, subsection `Sandbox for probes and scripts under test (binding)`.

Every sub-agent prompt for code work begins with .gemini/RULES/security-preamble.md and then this preamble, because sub-agents skip the startup reading.
