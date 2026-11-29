# docs/governance/bash-exceptions.md
<!-- @forge (Mandate C vendor-installer exception allowlist) -->
# Mandate C Exceptions: Vendor Shell Installers

Mandate C (ZSH ONLY) forbids `bash`/`sh` in VDE. The only exceptions are the
third-party installers below and the CI steps that install zsh itself (a runner has no
zsh until they have run). Each vendor ships a Bash or POSIX-sh script and no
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
| `.github/workflows/vde-ci.yml` | `shell: bash` | CI bootstrap: the six `Install dependencies` steps (jobs security, lint, sovereign-tests, coverage, image-build, summary) install zsh itself with one apt-get line. A runner image has no zsh until that step has run, so the step cannot run in zsh. Every later step of those jobs uses `shell: zsh {0}`. |
| `.github/workflows/paired-update-check.yml` | `shell: bash` | CI bootstrap: the `Install dependencies` step of job paired-update installs zsh with one apt-get line, for the same reason. |
| `.github/workflows/update-stable-alias.yml` | `shell: bash` | CI bootstrap: the `Install dependencies` step of job update-stable installs zsh with one apt-get line, for the same reason; the step that force-pushes the stable branch then runs in zsh. |

Resolved, no longer exceptions: `js-init.zsh` (NodeSource) configures the signed
apt repository directly in zsh (Signet #594).

Adding an entry requires a Signet, a reason that no zsh-native path exists, and
a call-site comment referencing this file.

In `.github/workflows/`, a step may use bash or sh only when it is named `Install dependencies`, installs zsh, and
carries a comment `# Mandate C exception (CI bootstrap)` that points to this file. Every other `run:` step sets
`shell: zsh {0}`: a step with no `shell:` key runs in the runner's default bash, so it is a violation too.
`tests/unit/setup-bash-allowlist.test.zsh` pins this for bash, sh, dash and ksh in any spelling of the `shell:` value
(a path, quotes, arguments) and for a `run:` step with no `shell:` key. A workflow row that no line of its file
matches is stale. The check reads the files of `.github/workflows/` as text. It does not evaluate `defaults:` inherited from elsewhere
(it accepts a `defaults.run.shell` of zsh in the file itself), and it does not look at composite actions or reusable
workflows: there are none today, and adding one means extending the check first.
