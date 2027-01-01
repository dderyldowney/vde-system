#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: bin/vde-worktree-finish.zsh (issue #978, layer 3). The merge step used to remove the worktree and leave its
# session scratch root behind: an empty /tmp/vde-XXXXXX folder per pull request. The tool removes the worktree of a finished
# Strike and then its scratch root, and says what is left when the root holds anything else. These scenarios run the real tool
# against a throwaway git repository, with a fixture folder standing in for /tmp (the tool's --base), so nothing real is touched.

typeset -g TOOL="${_VDE_SELF:A:h:h:h}/bin/vde-worktree-finish.zsh"
typeset -g SCRATCH="" BASE="" REPO="" OUT=""
typeset -gi RC=0

# A repository with one commit on a branch called develop, and a base folder that stands in for /tmp.
build_the_repository() {
    mkdir -p "${BASE}" "${REPO}" || return 1
    git -C "${REPO}" init -q -b develop || return 1
    git -C "${REPO}" -c user.name=Test -c user.email=test@example.invalid commit -q --allow-empty -m first || return 1
}

# a_session_root <name>: a scratch root under the base, named the way the workflow names it (vde-XXXXXX).
a_session_root() {
    mkdir -p "${BASE}/$1"
}

a_worktree_in_the_root() {      # a_worktree_in_the_root <root name> <slug>
    git -C "${REPO}" worktree add -q -b "feat/$2" "${BASE}/$1/$2" develop
}

run_the_tool() {
    local raw
    raw="$(cd "${SCRATCH}" && "${ZSH_BIN:-zsh}" "${TOOL}" "$@" 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
}

the_tool_ended_with() { [[ "${RC}" == "$1" ]] }
the_report_has_the_text() { [[ "${OUT}" == *"$1"* ]] }
this_path_is_gone() { [[ ! -e "$1" ]] }
this_path_is_still_there() { [[ -e "$1" ]] }
the_repository_no_longer_lists_the_worktree() { [[ "$(git -C "${REPO}" worktree list)" != *"$1"* ]] }

clean_up() {
    [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] && rm -rf -- "${SCRATCH}"
}

main() {
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/worktree-finish.XXXXXX")" || exit 1
    BASE="${SCRATCH}/base"
    REPO="${SCRATCH}/repo"
    trap clean_up EXIT
    build_the_repository || { print -r -- "cannot build the repository"; exit 1; }

    feature "The finish tool removes a finished Strike's worktree and the scratch root that held it"

    scenario "When the root holds only the worktree"
    a_session_root vde-aaaaaa
    a_worktree_in_the_root vde-aaaaaa alpha
    run_the_tool --base "${BASE}" "${BASE}/vde-aaaaaa/alpha"
    it "the tool ends well" the_tool_ended_with 0
    it "the worktree is gone" this_path_is_gone "${BASE}/vde-aaaaaa/alpha"
    it "the repository no longer lists the worktree" the_repository_no_longer_lists_the_worktree "${BASE}/vde-aaaaaa/alpha"
    it "the scratch root is gone" this_path_is_gone "${BASE}/vde-aaaaaa"
    it "the report says the worktree and the root were removed" the_report_has_the_text "removed the scratch root"
    it "the branch is left for the merge to delete" git -C "${REPO}" rev-parse --verify -q feat/alpha

    scenario "When the root also holds another worktree"
    a_session_root vde-bbbbbb
    a_worktree_in_the_root vde-bbbbbb beta
    a_worktree_in_the_root vde-bbbbbb gamma
    run_the_tool --base "${BASE}" "${BASE}/vde-bbbbbb/beta"
    it "the tool says something is left" the_tool_ended_with 3
    it "the finished worktree is gone" this_path_is_gone "${BASE}/vde-bbbbbb/beta"
    it "the other worktree is untouched" this_path_is_still_there "${BASE}/vde-bbbbbb/gamma"
    it "the root is kept" this_path_is_still_there "${BASE}/vde-bbbbbb"
    it "the report names what is left in the root" the_report_has_the_text "left in ${BASE}/vde-bbbbbb: gamma"

    scenario "When the worktree has changes nobody saved"
    a_session_root vde-cccccc
    a_worktree_in_the_root vde-cccccc delta
    print -r -- "unsaved" > "${BASE}/vde-cccccc/delta/notes.txt"
    run_the_tool --base "${BASE}" "${BASE}/vde-cccccc/delta"
    it "the tool refuses" the_tool_ended_with 1
    it "the report says why" the_report_has_the_text "has changes that are not committed"
    it "the worktree is kept with its file" this_path_is_still_there "${BASE}/vde-cccccc/delta/notes.txt"
    it "the root is kept" this_path_is_still_there "${BASE}/vde-cccccc"

    scenario "When the path is the main checkout"
    run_the_tool --base "${BASE}" "${REPO}"
    it "the tool refuses" the_tool_ended_with 2
    it "the report says it is not a linked worktree" the_report_has_the_text "not a linked worktree"
    it "the checkout is untouched" this_path_is_still_there "${REPO}/.git"

    scenario "When the path is not a folder"
    run_the_tool --base "${BASE}" "${BASE}/no-such-folder"
    it "the tool refuses" the_tool_ended_with 2
    it "the report says it is not a folder" the_report_has_the_text "is not a folder"

    scenario "When the worktree sits in a folder that is not a session root"
    mkdir -p "${BASE}/my-own-folder"
    git -C "${REPO}" worktree add -q -b feat/epsilon "${BASE}/my-own-folder/epsilon" develop
    run_the_tool --base "${BASE}" "${BASE}/my-own-folder/epsilon"
    it "the tool ends well" the_tool_ended_with 0
    it "the worktree is gone" this_path_is_gone "${BASE}/my-own-folder/epsilon"
    it "the folder is left alone" this_path_is_still_there "${BASE}/my-own-folder"
    it "the report says the folder is not a session root" the_report_has_the_text "not a session scratch root"

    scenario "When no path is given"
    run_the_tool --base "${BASE}"
    it "the tool refuses" the_tool_ended_with 2
    it "the report shows the usage" the_report_has_the_text "Usage:"

    spec_summary
}
main
exit $?
