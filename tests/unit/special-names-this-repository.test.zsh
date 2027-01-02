#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The rule against special zsh names as variable names (#1021, .gemini/RULES/special-zsh-names.md) holds for this repository:
# bin/vde-special-names-check.zsh finds no special name used as a variable in any tracked zsh script, and none in any zsh
# or shell example of a tracked Markdown file. The tool itself is proved on small trees by tests/unit/special-names-check.test.zsh;
# this suite is apart because the run over the whole repository takes a while, and the mutation runs of the tool need not repeat it.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"

this_repository_holds_no_special_name_as_a_variable() {
    local output
    output="$(zsh "${ROOT}/bin/vde-special-names-check.zsh" --root "${ROOT}" 2>&1)" || print -r -- "${output}"
}

setup() { :; }
cleanup() { :; }
tests() {
    feature "No special zsh name is a variable of this repository"

    scenario "Every tracked zsh script and every zsh example is judged"
    it_finds_nothing "No script and no example binds a special zsh name" this_repository_holds_no_special_name_as_a_variable

    spec_summary
}

main() {
    suite_run setup tests cleanup
}

main "$@"
exit $?
