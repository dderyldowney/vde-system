#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# ci-install-kcov.zsh: builds kcov from source and installs it (Signet #872).
#
# kcov has no apt package on Ubuntu 24.04, so CI builds it. The Sovereign Tests job and the coverage job both need it
# and both call this script, so the build lives in one place. The build packages (cmake, libcurl4-openssl-dev,
# libelf-dev, libdw-dev, binutils-dev) are installed first by .github/scripts/ci-apt-install.py in the same job.
# Every step must succeed: the first failure stops the script with its exit status, and kcov --version is the last
# step, so a kcov that cannot report its version fails the job. The only thing this script deletes is its own scratch
# directory, made under RUNNER_TEMP (or TMPDIR, or /tmp), on every exit path. The source is cloned from kcov's default
# branch, as the coverage job always did.

# script-level, not local: the EXIT trap runs after main has returned, when a local would already be gone
typeset work=""

main() {
    # Fail closed (Testing Policy, "Tools that change the system fail closed"): this installs kcov system-wide with sudo, so
    # it runs only in CI (GITHUB_ACTIONS exactly "true") or for a local run that opted in (VDE_CI_KCOV_ALLOW_LOCAL exactly
    # "1"). Anywhere else it stops with status 2 before it runs or makes anything.
    if [[ "${GITHUB_ACTIONS:-}" != true && "${VDE_CI_KCOV_ALLOW_LOCAL:-}" != 1 ]]; then
        print -u2 -r -- "ci-install-kcov: refusing to run outside CI: it installs kcov system-wide with sudo (set VDE_CI_KCOV_ALLOW_LOCAL=1 to run it on purpose)"
        return 2
    fi
    work="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/vde-kcov-XXXXXX")" || {
        print -u2 -r -- "ci-install-kcov: cannot make a scratch directory"
        return 1
    }
    trap 'rm -r -- "${work}"' EXIT
    git clone --quiet https://github.com/SimonKagstrom/kcov.git "${work}/kcov" || return 1
    cd "${work}/kcov" || return 1
    cmake . || return 1
    make || return 1
    sudo make install || return 1
    kcov --version || return 1
}

main "$@"
