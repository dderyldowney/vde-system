# Scratch Work Lives Outside The Project
<!-- @forge (Governance Sentinel) -->

## Where Scratch Work Goes
Scratch work lives outside the repository: never inside the project and never in the user's real home. Each run makes ONE scratch root with `mktemp -d /tmp/vde-XXXXXX` (mode 700). The path is kept short because unix socket paths are limited to about `104` characters.
`/var/tmp` is used only for something that must survive a reboot, and nothing in scratch should.

## Layout
- `<root>/h` is the scratch HOME.
- `<root>/p` is the scratch projects directory.
- Worktrees, sandbox work directories, logs and evidence go in `<root>`, one subdirectory per task.
- Anything private to a security item goes in the private security directory instead, not here.

## Clean as you go
Clean as you go: leaving scratch behind is a security and health problem, not only untidiness. A leftover directory can hold private output or a copy of a tree, and piles of them hide isolation leaks.
- Rule for runs: a run removes its own root when it is done, on every exit path, a failing one included.
- Rule for sub-agents: a sub-agent removes what it created and reports anything it left.
- Rule for killed runs: the age-based reaper is a backstop for runs that were killed, never the plan. It is `bin/vde-reap-scratch.zsh`: a dry run unless given `--apply`; it only ever removes a name the project makes, a real directory that is old, owned by you and used by no process, and it leaves any directory that holds a git work tree for a person to look at (the rules are in `docs/development/testing.md`).
- Removal is by the exact path that was created, never through a variable that could be empty, and never the whole of `/tmp`.
- A test suite or tool that leaves anything in its private temporary directory is a defect.

## Stay isolated
- Never touch the real user's `~/.ssh`, `~/.zshrc`, real HOME or real projects directory from a test or a run.
- Point HOME at `<root>/h` and VDE_PROJECTS_DIR at `<root>/p` instead.
- Rule for probes: never run, by hand or as a probe, a script that installs, deletes or changes anything outside scratch on a real path, other than the project's own startup ritual, push gate and test runner (they are designed to run on a real machine and are governed by their own gates). Tests drive PATH shims. Run every probe and every script under test through `bin/vde-sandbox`: it hides the real home, mounts the system read-only, gives one writable work directory (a fresh `/tmp/vde-XXXXXX` that it removes on exit) and never falls back to running unsandboxed.
- The private security directory (`VDE_SECURITY_DIR`, default `~/.vde-security`) is a separate, permanent location and is not scratch. Under a scratch HOME the default `$HOME/.vde-security` would be created inside the per-run root and removed with it, deleting private records, so a run must set VDE_SECURITY_DIR to the permanent private security directory when HOME is a scratch HOME. The private directory is never scratch and never created or removed by a run. Ledger entries, issue maps and evidence that names an unfixed weakness go there, never in scratch or the repository.
- Backups of agent memory and other records kept for the life of the project (for example `~/.vde-security/memory-backup-*`) are permanent and read-only: no agent deletes, moves or overwrites one, and no cleanup or scratch sweep touches one. To restore something, copy it out of the backup; a new consolidation makes its own dated backup beside the old one.
- Agent memory holds the current truth only, one note per fact: when a fact changes the note is edited in place, and a wholly obsolete note is deleted (its history stays in the backup and in git). No "superseded" marker is left behind, so no later agent has to read dead text. Re-read a note just before you change it and change it with an exact-text replace, never by writing the whole file back from an earlier copy: when another agent edited the note in the meantime, an exact-text replace fails and you read the note again, while a whole-file write silently drops that agent's fact (shown on a real run, 2027-01-01).

## Retired
The earlier in-repo `.scratch/` rule is retired. The `/.scratch/` entry in `.gitignore` stays until the tools are moved (#843), and an old `.scratch/` is removed by its owner.

## Applies to
Every agent and every test run in this repository.
