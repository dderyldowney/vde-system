#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-worktree-finish.zsh: removes the worktree of a finished Strike, then the session scratch root that held it (#978, layer 3).
# The merge step used to remove only the worktree and leave an empty /tmp/vde-XXXXXX folder behind for every pull request.
#
# Usage: vde-worktree-finish.zsh [--base DIR] WORKTREE
#   WORKTREE    a linked worktree (never the main checkout) with nothing uncommitted. The branch is not touched: the merge
#               deletes it (`gh pr merge --delete-branch`).
#   --base DIR  where session scratch roots live (default /tmp). WORKTREE's parent is removed only when it is a direct child
#               of DIR named vde-XXXXXX and nothing else is left in it.
#
# Exit codes: 0 done; 1 refused, the worktree has changes that are not committed; 2 usage error or not a linked worktree;
# 3 the worktree was removed but the scratch root still holds other things (they are named).

usage() {
    print -u2 -r -- "Usage: vde-worktree-finish.zsh [--base DIR] WORKTREE"
}

# is_a_linked_worktree <path>: status 0 when the path is a git worktree that is not the main checkout.
is_a_linked_worktree() {
    local git_dir common_dir
    git_dir="$(git -C "$1" rev-parse --path-format=absolute --git-dir)" || return 1
    common_dir="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)" || return 1
    [[ "${git_dir}" != "${common_dir}" ]]
}

# is_a_session_root <folder> <base>: status 0 when the folder is a direct child of the base named the way the workflow names it.
is_a_session_root() {
    [[ "${1:h}" == "$2" && "${1:t}" == vde-?????? ]]
}

# remove_the_root_if_empty <root>: removes it when nothing is left; otherwise names what is left and returns 3.
remove_the_root_if_empty() {
    local root="$1"
    local -a left=( "${root}"/*(N) "${root}"/.[^.]*(N) )
    if (( ${#left} == 0 )); then
        rmdir -- "${root}" || return 1
        print -r -- "removed the scratch root ${root}"
        return 0
    fi
    print -r -- "left in ${root}: ${(j:, :)${left:t}}"
    return 3
}

main() {
    local base="/tmp" worktree root common_dir
    while (( $# )); do
        case "$1" in
            --base) base="${2:?--base needs a folder}"; shift 2 ;;
            -*) usage; return 2 ;;
            *) worktree="$1"; shift ;;
        esac
    done
    [[ -n "${worktree}" ]] || { usage; return 2; }
    [[ -d "${worktree}" ]] || { print -u2 -r -- "${worktree} is not a folder"; return 2; }
    worktree="${worktree:A}"
    is_a_linked_worktree "${worktree}" || { print -u2 -r -- "${worktree} is not a linked worktree"; return 2; }
    if [[ -n "$(git -C "${worktree}" status --porcelain)" ]]; then
        print -u2 -r -- "${worktree} has changes that are not committed: nothing was removed"
        return 1
    fi
    # Run from the repository's own git folder: git does not remove the worktree it is run from.
    common_dir="$(git -C "${worktree}" rev-parse --path-format=absolute --git-common-dir)" || return 2
    git --git-dir="${common_dir}" worktree remove "${worktree}" || return 2
    print -r -- "removed the worktree ${worktree}"
    root="${worktree:h}"
    if is_a_session_root "${root}" "${base:A}"; then
        remove_the_root_if_empty "${root}"
        return $?
    fi
    print -r -- "${root} is not a session scratch root under ${base}: left alone"
}

main "$@"
exit $?
