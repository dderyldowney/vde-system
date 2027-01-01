#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-worktree-finish.zsh: removes the worktree of a finished Strike, then the session scratch root that held it (#978, layer 3).
# The merge step used to remove only the worktree and leave an empty /tmp/vde-XXXXXX folder behind for every pull request.
#
# Usage: vde-worktree-finish.zsh [--base DIR] [--discard-ignored] WORKTREE
#   WORKTREE           a linked worktree (never the main checkout). The branch is not touched: the merge deletes it
#                      (`gh pr merge --delete-branch`). When the worktree is already gone (a retry after an interrupted run),
#                      its scratch root is still cleaned up.
#   --base DIR         where session scratch roots live (default /tmp). WORKTREE's parent is removed only when it is a direct
#                      child of DIR named vde-XXXXXX (six letters or digits) and nothing else is left in it.
#   --discard-ignored  delete the ignored files of the worktree too. Without it the tool refuses a worktree that holds an
#                      ignored file other than the regenerable .cache and .docker-state folders (a local .env, for example).
#
# Nothing is removed from a worktree that has uncommitted changes, files marked assume-unchanged or skip-worktree (git hides
# their edits from `git status`), or ignored files (see --discard-ignored).
#
# Exit codes: 0 done; 1 refused, the worktree holds work that would be lost (the reason is printed); 2 usage error or not a
# linked worktree; 3 the worktree was removed but the scratch root still holds other things (they are named); 4 git could not
# remove the worktree; 5 the worktree was removed but the scratch root could not be.

# Ignored folders every worktree of this project gets from a gate run and can get back: not work to keep.
typeset -ga _REGENERABLE_IGNORED=( .cache/ .docker-state/ )

_usage() {
    print -u2 -r -- "Usage: vde-worktree-finish.zsh [--base DIR] [--discard-ignored] WORKTREE"
}

# _is_a_linked_worktree <path>: status 0 when the path is a git worktree that is not the main checkout.
_is_a_linked_worktree() {
    local git_dir common_dir
    git_dir="$(git -C "$1" rev-parse --path-format=absolute --git-dir)" || return 1
    common_dir="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)" || return 1
    [[ "${git_dir}" != "${common_dir}" ]]
}

# _is_a_session_root <folder> <base>: status 0 when the folder is a direct child of the base named the way mktemp names it.
_is_a_session_root() {
    [[ "${1:h}" == "$2" && "${1:t}" =~ '^vde-[A-Za-z0-9]{6}$' ]]
}

# _work_that_would_be_lost <worktree> <discard ignored: 0 or 1>: prints why the worktree must not be removed, and returns 0;
# returns 1 (printing nothing) when nothing would be lost.
_work_that_would_be_lost() {
    local worktree="$1" discard_ignored="$2" entry
    local -a hidden=() ignored=()
    if [[ -n "$(git -C "${worktree}" status --porcelain)" ]]; then
        print -r -- "has changes that are not committed"
        return 0
    fi
    # git status hides the edits of a file marked assume-unchanged (lower case) or skip-worktree (S).
    hidden=( ${(M)${(f)"$(git -C "${worktree}" ls-files -v)"}:#[a-zS]\ *} )
    if (( ${#hidden} )); then
        print -r -- "has files marked assume-unchanged or skip-worktree, whose edits git hides (${hidden[1]#* })"
        return 0
    fi
    (( discard_ignored )) && return 1
    for entry in ${${(M)${(f)"$(git -C "${worktree}" status --porcelain --ignored)"}:#'!! '*}#'!! '}; do
        (( ${_REGENERABLE_IGNORED[(Ie)${entry}]} )) || ignored+=( "${entry}" )
    done
    if (( ${#ignored} )); then
        print -r -- "has ignored files that would be deleted with it (${(j:, :)ignored[1,3]}): pass --discard-ignored to delete them"
        return 0
    fi
    return 1
}

# _remove_the_root_if_empty <root>: removes it when nothing is left (rmdir never removes what a folder holds); otherwise names
# what is left and returns 3. Returns 5 when the root holds nothing and still cannot be removed.
_remove_the_root_if_empty() {
    local root="$1" rmdir_message
    local -a left
    if rmdir_message="$(rmdir -- "${root}" 2>&1)"; then
        print -r -- "removed the scratch root ${root}"
        return 0
    fi
    left=( "${root}"/*(ND) )
    (( ${#left} )) || { print -u2 -r -- "${rmdir_message}"; return 5; }
    print -r -- "left in ${root}: ${(j:, :)${left:t}}"
    return 3
}

main() {
    local base="/tmp" worktree="" root common_dir reason
    local -i discard_ignored=0
    # A hook's git variables would point git at another repository than the worktree's.
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX
    while (( $# )); do
        case "$1" in
            --base) (( $# >= 2 )) || { _usage; return 2; }; base="$2"; shift 2 ;;
            --discard-ignored) discard_ignored=1; shift ;;
            -*) _usage; return 2 ;;
            *) [[ -z "${worktree}" ]] || { _usage; return 2; }; worktree="$1"; shift ;;
        esac
    done
    [[ -n "${worktree}" ]] || { _usage; return 2; }
    worktree="${worktree:A}"
    root="${worktree:h}"
    if [[ ! -d "${worktree}" ]]; then
        if [[ -d "${root}" ]] && _is_a_session_root "${root}" "${base:A}"; then
            print -r -- "the worktree ${worktree} is already gone"
            _remove_the_root_if_empty "${root}"
            return $?
        fi
        print -u2 -r -- "${worktree} is not a folder"
        return 2
    fi
    _is_a_linked_worktree "${worktree}" || { print -u2 -r -- "${worktree} is not a linked worktree"; return 2; }
    if reason="$(_work_that_would_be_lost "${worktree}" "${discard_ignored}")"; then
        print -u2 -r -- "${worktree} ${reason}: nothing was removed"
        return 1
    fi
    # Run from the repository's own git folder: git does not remove the worktree it is run from. --force is needed only for
    # the ignored files the checks above allowed.
    common_dir="$(git -C "${worktree}" rev-parse --path-format=absolute --git-common-dir)" || return 2
    git --git-dir="${common_dir}" worktree remove --force "${worktree}" || return 4
    print -r -- "removed the worktree ${worktree}"
    if _is_a_session_root "${root}" "${base:A}"; then
        _remove_the_root_if_empty "${root}"
        return $?
    fi
    print -r -- "${root} is not a session scratch root under ${base}: left alone"
}

main "$@"
exit $?
