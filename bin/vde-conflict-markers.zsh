#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-conflict-markers.zsh: reports every line that is a leftover merge-conflict marker, in tracked and new files.
# A line of equals signs alone is not judged: it is also a Markdown underline.
#
#   vde-conflict-markers.zsh [--root DIR]
#
# Exit: 0 none found, 1 markers found, 2 bad argument or the tree could not be searched.
#===============================================================================

main() {
    local root="${${(%):-%x}:A:h:h}" out
    while (( $# )); do
        case "$1" in
            --root)
                [[ -n "${2:-}" ]] || { print -u2 -r -- "vde-conflict-markers: --root needs a directory"; return 2; }
                root="$2"; shift 2 ;;
            *) print -u2 -r -- "vde-conflict-markers: unknown argument: $1"; return 2 ;;
        esac
    done
    [[ -d "$root" ]] || { print -u2 -r -- "vde-conflict-markers: not a directory: $root"; return 2; }
    local -i rc=0
    out="$(git -C "$root" grep --untracked -nIE '^(<{7}|>{7}|\|{7})( |$)' 2>/dev/null)" || rc=$?
    # git grep: 0 found, 1 nothing found, anything else is a failed search.
    (( rc <= 1 )) || { print -u2 -r -- "vde-conflict-markers: cannot search: $root"; return 2; }
    [[ -z "$out" ]] || print -r -- "$out"
    print -r -- "conflict markers: ${#${(f)out}} line(s)"
    [[ -z "$out" ]] || return 1
    return 0
}

main "$@"
exit $?
