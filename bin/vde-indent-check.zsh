#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-indent-check.zsh: the project indents shell by 4 spaces (Refs #777). Every indented line of every tracked shell script
# (a *.zsh or *.sh file, or a file with a zsh, sh or bash shebang) must have a space-only indent that is a multiple of 4.
#
#   vde-indent-check.zsh [--root DIR]
#
# Not judged: comment lines, the bodies of here-documents, and a line that continues the one before it (after \, | or &&).
# There is no list of exceptions: any stray line fails.
# Exit: 0 clean, 1 findings, 2 bad argument.
#===============================================================================
setopt extended_glob

# stray_count FILE: prints the number of stray lines of a shell script, or nothing when FILE is not a shell script.
stray_count() {
    local file="$1" line ws end="" probe
    local -i n=0 first=1 cont=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        if (( first )); then
            first=0
            [[ "$file" == *.(zsh|sh) || "$line" =~ '^#!.*[/ ](zsh|sh|bash)( |$)' ]] || return 0
        fi
        if [[ -n "$end" ]]; then
            [[ "${line##[[:space:]]#}" == "$end" ]] && end=""
            continue
        fi
        ws="${line%%[^[:blank:]]*}"
        if (( ! cont )) && [[ "$line" != "$ws" && "${line#$ws}" != '#'* ]] && [[ "$ws" == *$'\t'* ]] || { (( ! cont && ${#ws} % 4 )) && [[ "$line" != "$ws" && "${line#$ws}" != '#'* ]]; }; then
            (( ++n ))
        fi
        probe="${line//'<<<'/}"
        if [[ "${line#$ws}" != '#'* && "$probe" != *'(('* && "$probe" =~ '<<-?[[:space:]]*[^A-Za-z_]?([A-Za-z_][A-Za-z0-9_]*)' ]]; then
            end="${match[1]}"
        fi
        cont=0
        [[ "$line" =~ '(\\|\||&&)[[:space:]]*$' ]] && cont=1
    done < "$file"
    print -r -- "$n"
}

main() {
    local root="${${(%):-%x}:A:h:h}" count
    while (( $# )); do
        case "$1" in
            --root) [[ -n "${2:-}" ]] || { print -u2 -r -- "vde-indent-check: --root needs a directory"; return 2; }; root="$2"; shift 2 ;;
            *) print -u2 -r -- "vde-indent-check: unknown argument: $1"; return 2 ;;
        esac
    done
    local files
    # A copy of the tree with no tracked file (the mutation harness makes one) is judged file by file.
    files="$(git -C "$root" ls-files 2>/dev/null)"
    if [[ -z "$files" ]]; then
        files="$(cd -- "$root" && for f in **/*(.DN); do [[ "$f" == .git/* || "$f" == */.git/* ]] || print -r -- "$f"; done)"
    fi

    local f
    local -i total=0 hit=0
    for f in "${(@f)files}"; do
        [[ -f "${root}/${f}" && ! -L "${root}/${f}" ]] || continue
        count="$(cd -- "$root" && stray_count "$f")"
        [[ -n "$count" ]] && (( count )) || continue
        (( total += count, ++hit ))
        print -r -- "${f}: ${count} stray line(s) (indent by a multiple of 4 spaces)"
    done
    print -r -- "indent: ${total} stray line(s) in ${hit} file(s)"
    (( total == 0 )) || return 1
    return 0
}

main "$@"
exit $?
