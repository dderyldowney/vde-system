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
typeset -ga RUN_ENV=()      # extra NAME=value words for the next run of the tool

# A repository with one commit on a branch called develop, and a base folder that stands in for /tmp.
build_the_repository() {
    mkdir -p "${BASE}" "${REPO}" || return 1
    git -C "${REPO}" init -q -b develop || return 1
    print -r -- "*.log" > "${REPO}/.gitignore"
    print -r -- "tracked" > "${REPO}/tracked.txt"
    git -C "${REPO}" add .gitignore tracked.txt || return 1
    git -C "${REPO}" -c user.name=Test -c user.email=test@example.invalid commit -q -m first || return 1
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
    raw="$(cd "${SCRATCH}" && env ${RUN_ENV[@]} "${ZSH_BIN:-zsh}" "${TOOL}" "$@" 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
}

the_tool_ended_with() { [[ "${RC}" == "$1" ]] }
the_report_has_the_text() { [[ "${OUT}" == *"$1"* ]] }
this_path_is_gone() { [[ ! -e "$1" ]] }
this_path_is_still_there() { [[ -e "$1" ]] }
the_report_lacks_the_text() { [[ "${OUT}" != *"$1"* ]] }
this_file_still_holds() { [[ "$(<"$1")" == "$2" ]] }
the_repository_no_longer_lists_the_worktree() { [[ "$(git -C "${REPO}" worktree list)" != *"$1"* ]] }

# The suite's three parts (suite_run, tests/lib/suite-vocabulary.zsh): the cleanup runs on every way the suite can end.
set_up() {
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/worktree-finish.XXXXXX")" || return 1
    BASE="${SCRATCH}/base"
    REPO="${SCRATCH}/repo"
    build_the_repository
}

# A folder the tests made read-only (one scenario) is made writable again first; a folder that cannot be removed fails the suite.
clean_up() {
    [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] || return 0
    chmod -R u+w "${SCRATCH}" && rm -rf -- "${SCRATCH}"
}

the_scenarios() {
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
    it "the checkout keeps its repository" this_path_is_still_there "${REPO}/.git"
    it "the checkout keeps its files" this_file_still_holds "${REPO}/tracked.txt" "tracked"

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

    scenario "When the worktree holds an ignored file that is not regenerable (a local .env, here a .log)"
    a_session_root vde-dddddd
    a_worktree_in_the_root vde-dddddd zeta
    print -r -- "secret" > "${BASE}/vde-dddddd/zeta/local.log"
    run_the_tool --base "${BASE}" "${BASE}/vde-dddddd/zeta"
    it "the tool refuses" the_tool_ended_with 1
    it "the report names the ignored file and the way to delete it" the_report_has_the_text "local.log): pass --discard-ignored"
    it "the file is kept" this_file_still_holds "${BASE}/vde-dddddd/zeta/local.log" "secret"
    run_the_tool --base "${BASE}" --discard-ignored "${BASE}/vde-dddddd/zeta"
    it "with --discard-ignored the tool ends well" the_tool_ended_with 0
    it "and the worktree is gone" this_path_is_gone "${BASE}/vde-dddddd/zeta"

    scenario "When the worktree holds only the folders a gate run regenerates (.cache, .docker-state)"
    a_session_root vde-eeeeee
    a_worktree_in_the_root vde-eeeeee eta
    mkdir -p "${BASE}/vde-eeeeee/eta/.cache" "${BASE}/vde-eeeeee/eta/.docker-state"
    print -r -- "x" > "${BASE}/vde-eeeeee/eta/.cache/a" && print -r -- "x" > "${BASE}/vde-eeeeee/eta/.docker-state/b"
    printf '.cache/\n.docker-state/\n' >> "${REPO}/.git/info/exclude"
    run_the_tool --base "${BASE}" "${BASE}/vde-eeeeee/eta"
    it "the tool ends well" the_tool_ended_with 0
    it "the worktree and its root are gone" this_path_is_gone "${BASE}/vde-eeeeee"

    scenario "When a tracked file is edited but marked assume-unchanged, so git status does not show it"
    a_session_root vde-ffffff
    a_worktree_in_the_root vde-ffffff theta
    git -C "${BASE}/vde-ffffff/theta" update-index --assume-unchanged tracked.txt
    print -r -- "my edit" > "${BASE}/vde-ffffff/theta/tracked.txt"
    run_the_tool --base "${BASE}" "${BASE}/vde-ffffff/theta"
    it "the tool refuses" the_tool_ended_with 1
    it "the report says why" the_report_has_the_text "assume-unchanged or skip-worktree"
    it "the edit is kept" this_file_still_holds "${BASE}/vde-ffffff/theta/tracked.txt" "my edit"

    scenario "When two worktree paths are given"
    a_session_root vde-gggggg
    a_worktree_in_the_root vde-gggggg iota
    a_worktree_in_the_root vde-gggggg kappa
    run_the_tool --base "${BASE}" "${BASE}/vde-gggggg/iota" "${BASE}/vde-gggggg/kappa"
    it "the tool refuses" the_tool_ended_with 2
    it "neither worktree is removed" this_path_is_still_there "${BASE}/vde-gggggg/iota"
    it "the second is kept too" this_path_is_still_there "${BASE}/vde-gggggg/kappa"

    scenario "When --base is the last word and has no folder after it"
    run_the_tool "${BASE}/vde-gggggg/iota" --base
    it "the tool ends with the usage error" the_tool_ended_with 2
    it "the report shows the usage" the_report_has_the_text "Usage:"

    scenario "When the worktree sits in a folder named vde- and six characters that mktemp never makes"
    mkdir -p "${BASE}/vde-ab.cd_"
    git -C "${REPO}" worktree add -q -b feat/lambda "${BASE}/vde-ab.cd_/lambda" develop
    run_the_tool --base "${BASE}" "${BASE}/vde-ab.cd_/lambda"
    it "the worktree is gone" this_path_is_gone "${BASE}/vde-ab.cd_/lambda"
    it "the folder is left alone" this_path_is_still_there "${BASE}/vde-ab.cd_"

    scenario "When git's own variables in the environment point at the main checkout (a hook's GIT_DIR)"
    a_session_root vde-hhhhhh
    a_worktree_in_the_root vde-hhhhhh mu
    RUN_ENV=( "GIT_DIR=${REPO}/.git" "GIT_WORK_TREE=${REPO}" )
    run_the_tool --base "${BASE}" "${BASE}/vde-hhhhhh/mu"
    RUN_ENV=()
    it "the tool ends well" the_tool_ended_with 0
    it "the worktree is gone" this_path_is_gone "${BASE}/vde-hhhhhh/mu"

    scenario "When the root holds an entry whose name begins with two dots"
    a_session_root vde-iiiiii
    a_worktree_in_the_root vde-iiiiii nu
    mkdir -p "${BASE}/vde-iiiiii/..hidden"
    run_the_tool --base "${BASE}" "${BASE}/vde-iiiiii/nu"
    it "the tool says something is left" the_tool_ended_with 3
    it "the report names the entry" the_report_has_the_text "left in ${BASE}/vde-iiiiii: ..hidden"

    scenario "When the worktree is already gone and its root is empty (a retry after an interrupted run)"
    a_session_root vde-jjjjjj
    run_the_tool --base "${BASE}" "${BASE}/vde-jjjjjj/xi"
    it "the tool ends well" the_tool_ended_with 0
    it "the root is gone" this_path_is_gone "${BASE}/vde-jjjjjj"

    scenario "When git cannot remove the worktree (it is locked)"
    a_session_root vde-kkkkkk
    a_worktree_in_the_root vde-kkkkkk omicron
    git -C "${REPO}" worktree lock "${BASE}/vde-kkkkkk/omicron"
    run_the_tool --base "${BASE}" "${BASE}/vde-kkkkkk/omicron"
    it "the tool ends with the git failure status" the_tool_ended_with 4
    it "the worktree is kept" this_path_is_still_there "${BASE}/vde-kkkkkk/omicron"
    git -C "${REPO}" worktree unlock "${BASE}/vde-kkkkkk/omicron"

    scenario "When the root is empty and cannot be removed (its folder is read-only)"
    a_session_root vde-llllll
    a_worktree_in_the_root vde-llllll pi
    chmod a-w "${BASE}"
    run_the_tool --base "${BASE}" "${BASE}/vde-llllll/pi"
    chmod u+w "${BASE}"
    it "the tool ends with the root removal status" the_tool_ended_with 5
    it "the worktree is gone" this_path_is_gone "${BASE}/vde-llllll/pi"

    scenario "When no path is given"
    run_the_tool --base "${BASE}"
    it "the tool refuses" the_tool_ended_with 2
    it "the report shows the usage" the_report_has_the_text "Usage:"

    spec_summary
}

main() {
    suite_run set_up the_scenarios clean_up
}
main "$@"
exit $?
