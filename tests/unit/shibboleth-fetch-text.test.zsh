#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: the text lib/vde-shibboleth keeps from a failed base-branch fetch (item 27, #972).
# The audit prints that text beside its "unavailable" message. These scenarios run the REAL library function against a
# git that fails the way a broken fetch does, and judge the normalized text it keeps.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g WORK="" KEPT_TEXT=""

source "${ROOT}/lib/vde-shibboleth" || exit 1

# A git whose fetch fails with a mix of lines: a trace line, an error that names an address, and an error with colour
# codes and a bell. Every other call goes to the real git.
write_failing_git() {
    local real_git
    real_git="$(command -v git)"
    mkdir -p "${WORK}/bin"
    cat > "${WORK}/bin/git" <<'FAKE_GIT'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
if [[ " $* " == *" fetch "* ]]; then
    print -u2 "trace: the noisy line MARKER75"
    print -u2 "fatal: unable to access 'https://someone:MARKER75@host.invalid/org/repo.git/': it failed"
    print -u2 $'error: \e[31mred\e[0m words\a'
    exit 128
fi
exec REAL_GIT "$@"
FAKE_GIT
    sed -i "s#REAL_GIT#${real_git}#" "${WORK}/bin/git"
    chmod +x "${WORK}/bin/git"
}

# fetch_and_keep_the_text: runs the library's fetch with the failing git and keeps the text it kept.
fetch_and_keep_the_text() {
    git init -q "${WORK}/repo"
    (
        PATH="${WORK}/bin:${PATH}" _vde_shib_net_fetch "${WORK}/repo" origin +develop:refs/remotes/origin/develop
        print -r -- "${VDE_SHIB_FETCH_ERROR}" > "${WORK}/kept"
    )
    KEPT_TEXT="$(<"${WORK}/kept")"
}

the_kept_text_lacks() {
    [[ "${KEPT_TEXT}" != *"$1"* ]] || { print -r -- "the kept text was: ${KEPT_TEXT}"; return 1; }
}

the_kept_text_says() {
    [[ "${KEPT_TEXT}" == *"$1"* ]] || { print -r -- "the kept text was: ${KEPT_TEXT}"; return 1; }
}

the_kept_text_has_no_control_character() {
    [[ "${KEPT_TEXT}" != *[[:cntrl:]]* ]] || { print -r -- "the kept text was: ${KEPT_TEXT}"; return 1; }
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-fetch-text-XXXXXX")" || exit 1
    trap 'rm -rf -- "${WORK}"' EXIT
    write_failing_git
    fetch_and_keep_the_text

    feature "The text kept from a failed base-branch fetch is in a normalized form"

    scenario "A fetch fails with a mix of lines"
    it "the kept text lacks the test marker" the_kept_text_lacks "MARKER75"
    it "the kept text says what failed" the_kept_text_says "fatal: unable to access"
    it "the kept text names the host and path" the_kept_text_says "https://***@host.invalid/org/repo.git"
    it "the kept text drops the trace line" the_kept_text_lacks "trace:"
    it "the kept text has no control character" the_kept_text_has_no_control_character

    spec_summary
}
main
exit $?
