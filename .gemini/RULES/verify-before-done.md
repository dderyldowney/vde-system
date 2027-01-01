# Verify Before Done (binding for every agent)
<!-- @forge (Governance Sentinel) -->

Standing order from the owner (2027-01-01, #1012). An agent does not say a change is done until it has verified the whole effect of what it did, not only the files it meant to change. A passing suite and an empty temporary folder are not enough: a running process or an open socket is not a file, and a test that starts one leaves nothing in the folder to see.

## The Rule
1. Before the change is tested, take a before-list of four things: the running ssh-agents (`ps -e -o pid,command`), the open unix sockets (`ss -xl` on Linux and WSL2, `lsof -U` on macOS), the containers (`docker ps -a`), and the scratch folders (`find /tmp/ -maxdepth 1 -name 'vde-*'`, and the same for `tmp.*`). Name a directory with a trailing slash when you list it: on macOS `/tmp` is a symlink, and `find /tmp` lists the link, not its contents. The macOS commands have not yet been run on a Mac (unverified); the Linux ones were run.
VDE supports Windows (through WSL2), Linux and macOS, so every command a rule or a script names must work on all three: prefer options that GNU and BSD tools share, and say "unverified" for anything that was run on only one of them. Keep one common version wherever you can; where the platforms truly differ (security most of all), write each platform's own version and say which is which.
2. Run the change's own suite alone, then the wider checks (`zsh bin/vde-wider-checks.zsh --root DIR`). Read the result of each.
3. Take the after-list the same way and compare it with the before-list. Anything new that is yours is removed by its exact name or id, and anything you did not start is never touched.
4. Report what each check showed, in the same message that says the work is done: the suite result, the wider-checks result, and the sweep (what was there before, what is there now).
5. A test that reaches code which starts an ssh-agent or a container names a caller's own socket (`VDE_HOST_SSH_AUTH_SOCK=/caller/own.sock`) so that code does not start one of its own.

## Why
On #1009 the new tests started a real ssh-agent in the test's scratch home. The suite passed and the temporary folder was empty. Only the wider checks' leak detector found it, and only because it was run. Leftover agents, sockets, containers and folders use up process slots, sockets and disk.

## Enforcement
- The reviewer (`.gemini/SKILLS/reviewer.md`, `.gemini/RULES/review.md`) returns BLOCKED for a change whose evidence lacks the sweep or the wider-checks result.
- Every code sub-agent prompt carries it through item 15 of `.gemini/RULES/testing-preamble.md`.
- It is listed in READING LOCATIONS of `.gemini/instructions.md` and `AGENTS.md`.
- `tests/unit/verify-before-done-rule-wiring.test.zsh` pins all of it.

Related: `.gemini/RULES/scratch.md` (clean as you go) and `.gemini/RULES/tool-errors.md`.
