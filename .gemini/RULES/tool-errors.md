# Tool Errors Reach The User
<!-- @forge (Governance Sentinel) -->

Standing order from the owner (2027-01-01), binding for every agent however activated (main agent, sub-agent, skill or command), and for all code any of them writes or changes.

## The Rule
When VDE runs Docker, SSH, Git or any other tool and the tool fails, the tool's own error text reaches the user, so the user can diagnose the failure. A bare "Failed to do X" is not enough. A successful run stays quiet.

- Keep the output of a command that can fail. On failure print it to stderr, after the progress line has stopped, so it does not run into the spinner. The helper in `lib/vde-actions` (`_vde_run_keep_output`, `_vde_print_run_output`) does this.
- Never send the output of a docker, ssh, git or similar action to `/dev/null` (`>/dev/null 2>&1`, `2>/dev/null`, `&>/dev/null`), never filter it away, and never print only an exit code.
- Probes are the exception: a test whose answer is the exit status (for example `git rev-parse --verify -q REF`, `docker image inspect` used to ask whether an image exists) may be silent, because the failure is the answer. Say so in a comment when it is not obvious.
- A best-effort step that fails in a known, harmless way (`docker stop` on a container that does not exist) stays quiet for that one reason only; any other failure is shown.

## Why
On 2026-12-28 a Spoke failed to start because a path it mounts did not exist. Docker said so, but `vde start` threw the message away, so the failure looked like a broken SSH setup and a round of work chased a fault that was not there (#1009).

## Enforcement
The audit in #1011 classifies the existing lines, surfaces the errors of the actions, and adds a check with a shrink-only baseline so new code cannot add a hidden action. Until that check exists, the reviewer BLOCKs a change that hides the output of a docker, ssh or git action.
