# Remediation Plan: Session Handover
<!-- @forge (Remediation Plan) -->

> **Handing over to another agent? Start with `.gemini/STATE/handoff.md`:** the rules, the current state, the sequence and the traps, written for any AI agent. Verify its facts with the commands it gives.

State snapshot: 2026-12-04

## Paired Update Policy
This file is one half of a pair with [.gemini/STATE/session_handover.md](../.gemini/STATE/session_handover.md). A change that touches either file MUST touch the other in the same PR, so accomplishments (there) and outstanding debt (here) cannot drift apart. `bin/paired_update_enforcer` (CI workflow "Paired Update Check") compares the files a PR changed against its base and fails when only one of the two changed.

## High-Priority Architectural Debt
- **Documentation Migration Complete**: All 40+ documentation files migrated to industry-standard category structure (guides/, reference/, architecture/, development/, operations/, api/, governance/, changelogs/).
- **Cross-Reference Audit**: All code paths (bin/, lib/, tests/, .gemini/) updated to reference new documentation locations.
- **Sovereign Artifact Set**: All 9 SAS files relocated and all internal/external cross-references synchronized.

## Remediation Goals
- **Zero Broken Links**: Verify all markdown cross-references resolve to existing files across the entire docs/ tree.
- **Proof of Life Certified**: every scenario passes (6/6 at the 1.5.7 baseline, 73/73 steps; read the current figure from the last certified run).
- **UAP Compliance**: Enforcer returns PASS (CLEAN) — 0 violations, 0 warnings.
- **Startup Integrity**: All AGENTS.md and .gemini/instructions.md startup file references verified and resolved.

## Open Items
- **plans/session_handover_remediation.md**: Restored from git history (was missing pre-migration).
- Ownership tags (Signet #802): PRs 1 (#811) and 2 (#813) are merged; PRs 3 and 4 remain (see the bullet below).
- Standards map (#823): for each practice area, the industry standard, where it is wired here, and every deviation with its reason. First pass: commits, branching, pull requests and review, test-first evidence, versions, tags and releases. Not started; the User says when to start.
- Community files (#824 CONTRIBUTING, #825 CODE_OF_CONDUCT.md, #826 CODEOWNERS, #827 root CHANGELOG.md): one pull request, one commit per item. "Require review from Code Owners" is a repository setting: confirm with the User first.
- Agent skills that describe TDD without the commit-evidence rule (planner, supervisor, rule-enforcer): to be brought in line when the standards map is written (the test-first rule landed in #828).
- Ownership tags (#802): PRs 3 and 4 (tag syntax per file format, then expected-owner rules).
- Indentation (#777): step 3, the enforcement check; the last pull request on it says `Closes`.
- Agent state files (Signet #829): refreshed to 2026-12-03 in Signet #851; the pair is refreshed together with `.gemini/STATE/handoff.md` and `.gemini/STATE/MEMORY.md`, and `tests/unit/agent-state-files.test.zsh` pins their content and keeps them free of private details.
- Push gate and the private-word check (#834): merged in #835. The gate resolves the private word list from the real home before it scrubs HOME; a fork or a fresh machine gets a loud "only the shapes" notice and is not blocked; an unusable list blocks. Still open from its reviews: the general private-information scan over every commit of a push range, and a refusal of a push whose tip moved while the gate certified it.
- Mantra as a binding principle (#832): merged in PR #838 ("Well documented, empirically tested", stated concretely in every file agents load and pinned by a wiring test).
- Policing suites (#830): one loud command that runs the suites that police the tree; two standards (name no removed path anywhere; run the suites that police the files you touched).
- Gate step times (#837): merged in #841. The push gate records every gate step's time (audit, Proof of Life total and each scenario, documentation audit) in the run history (`vde-gate-history.jsonl`); the test report shows a trend per gate step; the Proof of Life estimate and a time-remaining countdown can now read data.
- CI package installs (#842): merged in #845. One shared script, `.github/scripts/ci-apt-install.py`, runs every CI package install (bounded attempts, each step under root's own `timeout`, a best-effort `dpkg --configure -a` after a timed-out attempt, validated package names, fails closed outside CI, deletes nothing). The CI bash bootstrap exception is retired; the first CI run of the reworked steps passed.
- Clean as you go and isolation (#844): merged in #846. Every agent records both: scratch lives outside the repository in `mktemp -d /tmp/vde-XXXXXX`, and no agent probes real paths except the project's own startup ritual, push gate and test runner. The enforcing tools (sandbox, per-suite scratch check, reaper) are tracked in #843.
- Sandbox, per-suite scratch check and reaper (#843): worked in three pull requests. The sandbox `bin/vde-sandbox`, the rule that every script under test and every probe runs through it, and the fail-closed standard for destructive tools are the first; the per-suite scratch and process check is the second (#850, merged, with the sandbox in #849); the reaper for killed runs and the detector are planned, not built (unverified until built). It is first in the order of work: #843, then #830, #833, #836.
- Stale-state report (#833): the snapshot date against the merges on `develop`, loud at session start, not a blocking gate.
- A general private-information scan (its own Strike): every commit of a push range, message and diff, not only the tip.
- A change of evidence format (its own Strike): commits and pull requests carry the behaviour story per check; the full literal output sits in the pull request in a collapsed block; the Test-first evidence wording is updated.
- The reporting and file-format contract that the security scans share (#836): findings, the SBOM, the self-audit report, the vulnerability-database freshness record that fails closed, one exception register; it must exist before any scan is used.

## Sovereign Baseline: 1.5.7 (full-suite figures below measured 2026-09-30 at commit `6308fe33`, the 1.5.6 baseline)
- Version: 1.5.7 (The Sovereign Baseline); Proof of Life re-certified 2026-11-21, 6 of 6 scenarios, 73 of 73 steps; released as tag 1.5.7 on `main` (daffb810; code baseline `c4560371`); `stable` (read its tip with `git ls-remote origin stable`; it follows `main` after a release and may run ahead of it between releases)
- Heartbeat: Proof of Life 6 of 6 scenarios passed. Full BDD suite: 107 of 116 scenarios passed, 9 failed (details in `docs/development/testing.md`).
- Enforcer: `bin/vde-enforce-uap.zsh` success, exit 0.
- Documentation: not re-verified for 1.5.7. Known gap: the 1.5.5 entries in `docs/changelogs/current.md` are dead links.

## 1.5.9 Programme (approved by the User, 2026-11-21): the docs release (renumbered from 1.5.8)
Done: 1.5.7 released; `vde upgrade` (#679), the 1.5.7 record (#678), the state files (#681, #686), the `vde upgrade` review fixes (#684) and two `develop` -> `stable` rolls without a release (#682, #687); since then (2026-11-22) the fail-closed audit and check scripts (#724), the security process (#738, Signet #736) and the private security directory (#739, Signet #737; created by the Forge at `~/.vde-security/` or `VDE_SECURITY_DIR`, mode 0700), and this state refresh (Signet #740). #725 (tests that can fail, and the coverage job) is DONE in PR #743; next is the 1.5.8 security items (#707-#718, #722, #723, #726, #727-#735, #742) in the severity order the User approves. Next: the security release 1.5.8 (#726, which replaced #668, plus the security-related parked items; it follows the project security process in `docs/governance/security-process.md` and `.gemini/RULES/security.md`, Signet #736), then the docs release 1.5.9. `stable` equalled `main` after the 1.5.7 release, because `.github/workflows/update-stable-alias.yml` updates `stable` to `main` on pushes to `main`, and a develop -> stable roll leaves `stable` ahead of `main` until the next release. The approved scope (the same text is in `.gemini/STATE/MEMORY.md` and `.gemini/STATE/session_handover.md`):

1.5.9 is all about documentation. Each part is its own Strike (Signet first).
- **Audience and voice.** Rewrite the docs for BOTH students AND VDE developers in a plain, direct, 1970s helper-manual voice: second person, concrete payoff first, short declarative sentences, a verification line in every step ("you should now see X; if not, see <page>"), dry wit sparingly. The excitement comes from competence transfer, not enthusiasm.
- **No mythos outside the AI.** Remove ALL mythos from everything student-facing AND developer-facing, including the VDE developer documentation. The mythos lives only in agent-facing files (`CLAUDE.md`, `AGENTS.md`, `.gemini/`). Use industry terms (Signet = Issue, Chronicle = Pull request, Strike = change, etc.). KEEP: Hub and Spoke (the real design philosophy) and the command `vde path-of-the-foundling` (the init + teaching path).
- **Real, true commands.** Every command, flag and path in a rewritten doc is verified by running it or by reading the code that parses it. Show how to pass flags.
- **Inside vs outside the container.** Explain what lives in a Spoke and what lives on the host, where a student's projects really are, and how to change it at install time (`--projects-dir` / `VDE_PROJECTS_DIR`; bootstrap has no prompt) and afterwards (`vde set-projects-dir`).
- **Link the docs to the code.** Pages that describe a library file or script link to that file (`lib/`, `bin/`, `scripts/`, `configs/`, `tests/`) so developers can open it. Surfacing the code means access from the docs, not relocating files. Docs heavily outweigh code today: take a census (code vs docs vs vendored) first; the vendored zsh manual (`docs/shell_manuals/zsh/zsh_5_9_us.md`, 31,344 lines) is 54% of all markdown and the retired-code archive (592 KB) was removed in #812. Move or delete NOTHING without the User's decision; check `tests/` and the files that named the retired-code archive first.
- **Simplify.** A full docs / doctree audit so information is easier to find and use.
**Version plan** (the User, 2026-11-21): **1.5.7 is the CURRENT RELEASE** (tag on `main` at daffb810). **1.5.8 = the security release** (#726, which replaced #668, plus the security-related items parked earlier; only security-related work enters it; the details stay in the issues, not here). **1.5.9 = the docs release** (the programme below; it was first planned as 1.5.8). Versions are MAJOR.MINOR.STEP, so there is no 1.5.7.x. Order: security (1.5.8) FIRST, then docs (1.5.9); the User confirmed security before docs even if session time is mixed. What is already merged stays; the 1.5.8 notes name it plainly (the `vde upgrade` command and its hardening) and headline the security items. Expect major changes to the docs in 1.5.9.
- **Priority split (refinement, 2026-11-21).** FIRST the docs a new student or onboarding developer reads (README, quick start, install, getting started, commands, upgrade and rebuild guidance, inside/outside the container). SECOND the VDE-developer docs. The mythos stays COMPLETELY for the AIs and is never the voice of a human-facing doc; but the developer docs MUST explain it in plain language: why it exists, how and why it is applied, which files carry it (`.gemini/`, `CLAUDE.md`, `AGENTS.md`, the rules, skills and state), which hooks and tests pin it, and how to maintain it. Verify every path, hook, test and command named there.
- **THE MANTRA: "Well documented, empirically tested."** The project-wide principle, stated in full in `.gemini/instructions.md`. For the 1.5.9 docs release it means every command, flag, path and ordering is run, or traced through the code that parses it, before it is written down, and a page is done only when that has been done.
