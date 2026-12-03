# docs/governance/bash-exceptions.md
<!-- @forge (Mandate C vendor-installer exception allowlist) -->
# Mandate C Exceptions: Vendor Shell Installers

Mandate C (ZSH ONLY) forbids `bash`/`sh` in VDE. The only exceptions are the
third-party installers below. Each vendor ships a Bash or POSIX-sh script and no
zsh-native or binary alternative, so the script is the unavoidable path. This
file is the ONE list. `tests/unit/setup-bash-allowlist.test.zsh` fails on any
`bash`/`sh` invocation in `scripts/setup/*.zsh` that is not listed here, and on
any entry here that no longer matches a line (stale).

Each call site also carries a comment pointing back to this file.

Columns: script, a literal fragment of the invocation line (the match key), reason.

| Script | Match | Reason |
|--------|-------|--------|
| `kotlin-init.zsh` | `bash "${_sdkman_installer}"` | SDKMAN is Bash; its installer and generated sdkman-init.sh require Bash. Downloaded with `-fSL` and verified non-empty before running. |
| `csharp-init.zsh` | `bash /tmp/dotnet-install.sh` | Microsoft's dotnet-install.sh uses bashisms and pipefail; no native installer. |
| `embed-init.zsh` | `sh "${_installer}"` | probe-rs ships only a cargo-dist POSIX-sh installer; the alternative is a ~15-minute source build. |

Resolved, no longer exceptions: `js-init.zsh` (NodeSource) configures the signed
apt repository directly in zsh (Signet #594). The workflow CI-bootstrap exception (`shell: bash` in `.github/workflows/`) was resolved by Signet #842: every workflow install step now runs under `shell: python3 {0}` through `.github/scripts/ci-apt-install.py`.

Adding an entry requires a Signet, a reason that no zsh-native path exists, and
a call-site comment referencing this file.

In `.github/workflows/`, no step is allowed to run bash, sh, dash or ksh. Every `run:` step sets `shell: zsh {0}`, except the
bootstrap steps that install zsh itself: those set `shell: python3 {0}` and call `.github/scripts/ci-apt-install.py`
(retries, a per-attempt timeout, validated package names, no shell). Python is not a shell, so these steps need no
Mandate C exception. A step with no `shell:` key runs in the runner's default bash, so it is a violation too.
`tests/unit/setup-bash-allowlist.test.zsh` pins the shell rule for bash, sh, dash and ksh in any spelling of the `shell:` value
(a path, quotes, arguments) and for a `run:` step with no `shell:` key; `tests/unit/ci-apt-install.test.zsh` pins the install steps.
A workflow row that no line of its file matches is stale. The check reads the files of `.github/workflows/` as text.
It does not evaluate `defaults:` inherited from elsewhere (it accepts a `defaults.run.shell` of zsh in the file itself),
and it does not look at composite actions or reusable workflows: there are none today, and adding one means extending the check first.
