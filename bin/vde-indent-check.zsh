#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-indent-check.zsh: the project indents shell by 4 spaces (Refs #777). Every indented line of every tracked shell
# script (a *.zsh or *.sh file, or a file with a zsh, sh or bash shebang) must have a space-only indent that is a
# multiple of 4.
#
#   vde-indent-check.zsh [--root DIR]
#
# Not judged: comment lines, the bodies of here-documents, and a line that continues the one before it (after \, |
# or &&).
# There is no list of exceptions: any stray line fails.
# Exit: 0 clean, 1 findings, 2 bad argument.
#===============================================================================
setopt extended_glob

# The lexer behind stray_count. It follows quotes (also across lines), $( ), comments, arithmetic and here-documents,
# so that a mark inside a string or a comment is never mistaken for an operator. SQ is the single-quote character.
typeset -r LEXER='
NR == 1 && !named && $0 !~ /^#!.*([\/ ]|-S)(zsh|sh|bash)([ \t]|$)/ { other = 1; exit }
pending {
    body = $0; if (dash[head]) sub(/^\t+/, "", body)
    if (body == delim[head]) { head++; if (head > tail) pending = 0 }
    next
}
{
    ws = $0; sub(/[^ \t].*$/, "", ws); rest = substr($0, length(ws) + 1)
    if (!cont && rest != "" && substr(rest, 1, 1) != "#" && (ws ~ /\t/ || length(ws) % 4)) stray++
    code = ""; arith = 0; escaped = 0; len = length($0)
    for (i = 1; i <= len; i++) {
        c = substr($0, i, 1); two = substr($0, i, 2)
        if (q == SQ) { if (c == SQ) q = ""; continue }
        if (c == "\\") { if (i == len) escaped = 1; i++; code = code "x"; continue }
        if (q == "$") { if (c == SQ) q = ""; continue }
        if (q == "\"") {
            if (c == "\"") q = ""
            else if (two == "$(") { depth++; frame[depth] = q; q = ""; i++ }
            continue
        }
        if (two == "$" SQ) { q = "$"; i++; code = code "x"; continue }
        if (c == SQ || c == "\"") { q = c; code = code "x"; continue }
        if (c == "#" && (i == 1 || substr($0, i - 1, 1) ~ /[ \t;&|]/)) break
        if (two == "((" || two == "$[") { arith++; i++; code = code "x"; continue }
        if (two == "))" && arith) { arith--; i++; code = code "x"; continue }
        if (c == "]" && arith && two != "]]") { arith--; code = code "x"; continue }
        if (c == "(") { depth++; frame[depth] = "" }
        else if (c == ")" && depth) { q = frame[depth]; depth-- }
        if (substr($0, i, 3) == "<<<") { i += 2; code = code "x"; continue }
        if (two == "<<" && !arith) {
            i += 2; strip = 0
            if (substr($0, i, 1) == "-") { strip = 1; i++ }
            while (substr($0, i, 1) ~ /[ \t]/) i++
            word = ""; wq = ""
            for (; i <= len; i++) {
                d = substr($0, i, 1)
                if (wq != "") { if (d == wq) wq = ""; else word = word d; continue }
                if (d == SQ || d == "\"") { wq = d; continue }
                if (d == "\\") { i++; word = word substr($0, i, 1); continue }
                if (d ~ /[ \t;&|<>()]/) break
                word = word d
            }
            i--; code = code "x"
            if (word != "") { delim[++tail] = word; dash[tail] = strip; if (!head) head = 1 }
            continue
        }
        code = code c
    }
    cont = escaped || (code ~ /(\||\|&|&&)[ \t]*$/ && code !~ /;\|[ \t]*$/)
    if (tail >= head && tail) pending = 1
}
END { if (!other) print stray + 0 }
'

# stray_count FILE: prints the number of stray lines of a shell script, or nothing when FILE is not a shell script.
stray_count() {
    local file="$1"
    local -i named=0
    [[ "$file" == *.(zsh|sh) ]] && named=1
    awk -v named=$named -v SQ="'" "$LEXER" < "$file"
}

main() {
    local root="${${(%):-%x}:A:h:h}" count
    while (( $# )); do
        case "$1" in
            --root)
                [[ -n "${2:-}" ]] || { print -u2 -r -- "vde-indent-check: --root needs a directory"; return 2; }
                root="$2"; shift 2 ;;
            *) print -u2 -r -- "vde-indent-check: unknown argument: $1"; return 2 ;;
        esac
    done
    [[ -d "$root" ]] || { print -u2 -r -- "vde-indent-check: not a directory: $root"; return 2; }
    local -a files
    # NUL separated, so that a name holding a newline stays one name.
    files=( ${(0)"$(git -C "$root" ls-files -z 2>/dev/null)"} )
    # A copy of the tree with no tracked file (the mutation harness makes one) is judged file by file.
    if (( ! ${#files} )); then
        files=( ${root}/**/*(.DN) )
        files=( ${files#${root}/} )
        files=( ${files:#(|*/).git/*} )
    fi

    local f
    local -i total=0 hit=0
    for f in "${files[@]}"; do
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
