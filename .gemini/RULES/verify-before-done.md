# Verify Before Done (binding for every agent)
<!-- @forge (Governance Sentinel) -->

Standing order from the owner (2027-01-01, #1012). An agent does not say a change is done until it has verified the whole effect of what it did, not only the files it meant to change. A passing suite and an empty temporary folder are not enough: a running process or an open socket is not a file, and a test that starts one leaves nothing in the folder to see.

## The Rule
1. Before the change is tested, take a before-list of four things: the running ssh-agents (`ps -e -o pid,command`), the open unix sockets (`ss -xa` on Linux and WSL2, which lists connected sockets as well as listening ones, `lsof -U` on macOS), the containers (`docker ps -a`), and the scratch folders (`find /tmp/ -maxdepth 1 -name 'vde-*'`, and the same for `tmp.*`). Name a directory with a trailing slash when you list it: on macOS `/tmp` is a symlink, and `find /tmp` lists the link, not its contents. The macOS commands have not yet been run on a Mac (unverified); the Linux ones were run.
VDE supports Windows (through WSL2), Linux and macOS, so every command a rule or a script names must work on all three: prefer options that GNU and BSD tools share, and say "unverified" for anything that was run on only one of them. Keep one common version wherever you can; where the platforms truly differ (security most of all), write each platform's own version and say which is which.
2. Run the change's own suite alone, then the wider checks (`zsh bin/vde-wider-checks.zsh --root DIR`). Read the result of each. Work in your own worktree, and fingerprint the tree before the first check and again before you report (`{ git status --porcelain; git diff; } | cksum`): if the two differ, something edited the tree between the checks, so run them again.
3. Take the after-list the same way and compare it with the before-list. Anything new that is yours is removed by its exact name or id, and anything you did not start is never touched. Save the before-list in a file in your scratch root, outside the repository, before the first check. A task that was interrupted and is run again reads that file instead of taking a new before-list, so what the interrupted attempt started still counts as new; when the file is gone, tell the User about any agent, socket or container that sits under this task's scratch paths instead of counting it as already there.
4. Report what each check showed, in the same message that says the work is done: the suite result, the wider-checks result, and the sweep (what was there before, what is there now).
5. A test that reaches code which starts an ssh-agent or a container removes what that code started. Only `lib/vde-actions` honours a caller's own socket (`VDE_HOST_SSH_AUTH_SOCK=/caller/own.sock` skips its agent preflight). Every other caller of `ensure_ssh_agent`, `docker_test_setup` included, starts an agent whatever that variable says (shown in the sandbox on 2027-01-01), so that test kills the agent it started, by its pid, on every exit path, and the sweep confirms that it is gone.

## Why
On #1009 the new tests started a real ssh-agent in the test's scratch home. The suite passed and the temporary folder was empty. Only the wider checks' leak detector found it, and only because it was run. Leftover agents, sockets, containers and folders use up process slots, sockets and disk.

## Enforcement
- The reviewer (`.gemini/SKILLS/reviewer.md`, `.gemini/RULES/review.md`) returns BLOCKED for a change whose evidence lacks the change's own suite result, the sweep or the wider-checks result.
- Every sub-agent prompt, code or not, carries it through item 13 of `.gemini/RULES/security-preamble.md`, and every code sub-agent prompt also through item 15 of `.gemini/RULES/testing-preamble.md`.
- It is listed in READING LOCATIONS of `.gemini/instructions.md` and `AGENTS.md`.
- `tests/unit/verify-before-done-rule-wiring.test.zsh` pins all of it.

Related: `.gemini/RULES/scratch.md` (clean as you go) and `.gemini/RULES/tool-errors.md`.
