#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-special-names-check.zsh: a special zsh name must not be a variable of a script (#1021, rule
# .gemini/RULES/special-zsh-names.md). In zsh a plain word such as path, status or argv is a parameter the shell owns: a
# loop `for path in ...` or `read first second path` changes the command search path, and `status=1` ends the script.
#
#   vde-special-names-check.zsh [--root DIR] [--names FILE]
#
# Judged: every tracked zsh script (a *.zsh file, or a file whose first line is a zsh shebang) and every zsh or shell example
# in a tracked Markdown file (a fenced block labelled zsh, sh, bash or shell, or not labelled).
# A name becomes a variable of the script when it is: a for or select loop variable, a read target, a name declared with local,
# typeset, declare, integer, float, readonly, private or export, the left side of an assignment (also in front of a command), or
# the target of print -v or printf -v. Setting one element of a special table (options[extglob]=on, functions[name]=body) is the
# table used for its own job and is not judged. What each kind of name may do is in .gemini/RULES/special-zsh-names.txt.
# Not judged: comments, the text inside quotes and here-document bodies. A command substitution inside a
# double-quoted string is not looked into, and a loop variable set by a read that sits in such a string is missed.
# There is no list of exceptions: a finding is fixed by choosing a descriptive name.
# Exit: 0 clean, 1 findings, 2 bad argument.
#===============================================================================
setopt extended_glob

# The names list, filled from the names file: each name's kind and attribute.
typeset -gA NAME_KIND NAME_ATTRIBUTE

# What each kind of name may be used for. A form not listed for its kind is a finding.
typeset -gA ALLOWED_FORMS=(
    never   ''
    own-job 'declaration assignment export'
    result  'declaration assignment export read print-v'
)

# How a finding names each form of binding.
typeset -gA FORM_TEXT=(
    for-loop    'a for loop'
    select-loop 'a select loop'
    read        'a read target'
    print-v     'a print -v target'
    declaration 'a declaration'
    export      'an export'
    assignment  'an assignment'
)

# What the scanner remembers from one line to the next.
typeset -g OPEN_QUOTE=''            # the quote a string is still inside at the end of the line: ' or " or $'
typeset -g HEREDOC_END=''           # the word that ends the here-document being skipped
typeset -gi HEREDOC_STRIPS_TABS=0   # 1 for <<-, where the ending word may be indented with tabs
typeset -g CODE=''                  # the line being judged, without quoted text and comments
typeset -g REST=''                  # the part of the line not cut into code yet
typeset -g NAME_FOUND=''            # the variable name the last word started with
typeset -ga WORDS                   # the words of the simple command being judged
typeset -ga FILES                   # the files to judge, relative to the root
typeset -g FILE_LABEL=''            # the name a finding gives for the file being judged
typeset -gi FINDING_COUNT=0

print_the_problem() { print -u2 -r -- "vde-special-names-check: $1"; }

# --- The names ------------------------------------------------------------------------------------------------------------
load_the_names() {      # load_the_names NAMES_FILE: fills NAME_KIND and NAME_ATTRIBUTE; fails when the file cannot be read
    local names_file="$1" line
    local -a fields
    [[ -f "${names_file}" && -r "${names_file}" ]] || return 1
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" == [[:space:]]#('#'*|) ]] && continue
        fields=( ${=line} )
        NAME_KIND[${fields[1]}]="${fields[2]}"
        NAME_ATTRIBUTE[${fields[1]}]="${fields[3]}"
    done < "${names_file}"
}

say_what_the_name_is() {      # say_what_the_name_is NAME: the attribute of the name, in words
    local attribute="${NAME_ATTRIBUTE[$1]}"
    case "${attribute}" in
        readonly)  print -r -- 'read-only' ;;
        tied:*)    print -r -- "tied to ${attribute#tied:}" ;;
        module:*)  print -r -- "special while the module ${attribute#module:} is loaded" ;;
        setting)   print -r -- 'a shell setting' ;;
        *)         print -r -- "${attribute}" ;;
    esac
}

# --- The findings ---------------------------------------------------------------------------------------------------------
note_a_binding() {      # note_a_binding NAME FORM LINE_NUMBER: a finding when the form is not allowed for this kind of name
    local name="$1" form="$2" line_number="$3"
    local kind="${NAME_KIND[${name}]:-}"
    [[ -n "${kind}" ]] || return 0
    [[ " ${ALLOWED_FORMS[${kind}]} " == *" ${form} "* ]] && return 0
    (( ++FINDING_COUNT ))
    print -r -- "${FILE_LABEL}:${line_number}: '${name}' is a special zsh parameter ($(say_what_the_name_is "${name}")) and is bound by ${FORM_TEXT[${form}]}; use a descriptive name"
}

# --- Quotes, comments and here-documents ----------------------------------------------------------------------------------
# A line is cut into its code: the text inside quotes becomes one letter Q, and a comment is dropped. The one thing kept from a
# quoted text is the name in front of the question mark of a prompt, as in read "reply?Go on? ", because that name is a target.
typeset -g NEXT_SPECIAL_CHARACTER=$'^([^\'"\\\\#]*)([\'"\\\\#])(.*)$'
typeset -g DOUBLE_QUOTE_END=$'^([^\\\\"]*)(["\\\\])(.*)$'
typeset -g ANSI_QUOTE_END=$'^([^\\\\\']*)([\'\\\\])(.*)$'
typeset -g ANYTHING_TO_CUT=$'*[\'"\\\\#]*'
typeset -g PROMPT_NAME=$'^([A-Za-z_][A-Za-z_0-9]*)\\?'

forget_what_the_last_line_left_open() {
    OPEN_QUOTE=''
    HEREDOC_END=''
    HEREDOC_STRIPS_TABS=0
}

# skip_the_quoted_text: the text of REST up to and including the closing quote is dropped; fails when the quote stays open.
skip_the_quoted_text() {
    local end_pattern
    case "${OPEN_QUOTE}" in
        "'")
            [[ "${REST}" == *"'"* ]] || { REST=''; return 1; }
            REST="${REST#*\'}"; OPEN_QUOTE=''; return 0 ;;
        '"')   end_pattern="${DOUBLE_QUOTE_END}" ;;
        *)     end_pattern="${ANSI_QUOTE_END}" ;;
    esac
    while [[ "${REST}" =~ ${end_pattern} ]]; do
        REST="${match[3]}"
        if [[ "${match[2]}" == '\' ]]; then
            REST="${REST:1}"            # a backslash protects the next character
        else
            OPEN_QUOTE=''
            return 0
        fi
    done
    REST=''
    return 1
}

# start_a_quote QUOTE_CHARACTER BEFORE: opens a quote after the text BEFORE; a quote that follows a dollar sign is the $' kind.
start_a_quote() {
    local quote_character="$1" before="$2"
    if [[ "${quote_character}" == "'" && "${before}" == *'$' ]]; then
        OPEN_QUOTE="\$'"
        CODE+="${before%\$}"
        return
    fi
    OPEN_QUOTE="${quote_character}"
    CODE+="${before}"
    [[ "${REST}" =~ ${PROMPT_NAME} ]] && CODE+="${match[1]}?"
}

# a_hash_starts_a_comment BEFORE: true when the hash that follows the text BEFORE begins a comment (it begins a word).
a_hash_starts_a_comment() {
    local code_so_far="${CODE}${1}" ends_a_word='*[[:space:];|&(]'
    [[ -z "${code_so_far}" || "${code_so_far}" == ${~ends_a_word} ]]
}

cut_the_line_into_code() {      # cut_the_line_into_code LINE: sets CODE, and OPEN_QUOTE when the line ends inside a string
    REST="$1"
    CODE=''
    # Most lines hold no quote, backslash or hash, and need no cutting.
    if [[ -z "${OPEN_QUOTE}" && "${REST}" != ${~ANYTHING_TO_CUT} ]]; then
        CODE="${REST}"
        return
    fi
    while true; do
        if [[ -n "${OPEN_QUOTE}" ]]; then
            skip_the_quoted_text || break
            CODE+='Q'
            continue
        fi
        if ! [[ "${REST}" =~ ${NEXT_SPECIAL_CHARACTER} ]]; then
            CODE+="${REST}"
            break
        fi
        local before="${match[1]}" special="${match[2]}"
        REST="${match[3]}"
        case "${special}" in
            '#')
                a_hash_starts_a_comment "${before}" && { CODE+="${before}"; break; }
                CODE+="${before}#" ;;
            '\')      CODE+="${before}x"; REST="${REST:1}" ;;
            *)        start_a_quote "${special}" "${before}" ;;
        esac
    done
}

note_a_here_document() {      # note_a_here_document LINE: when the line starts a here-document, its body is skipped
    local line="$1"
    [[ "${CODE}" == *'<<'* && "${CODE}" != *'(('* ]] || return 0
    [[ "${line}" =~ $'(^|[^<])<<(-?)[[:space:]]*["\'\\\\]?([A-Za-z_][A-Za-z_0-9]*)' ]] || return 0
    HEREDOC_END="${match[3]}"
    [[ "${match[2]}" == '-' ]] && HEREDOC_STRIPS_TABS=1
    return 0
}

a_here_document_ends_on() {      # a_here_document_ends_on LINE: true when the line is the word that ends the here-document
    local line="$1"
    (( HEREDOC_STRIPS_TABS )) && line="${line##$'\t'#}"
    [[ "${line}" == "${HEREDOC_END}" ]]
}

# --- Judging the code -----------------------------------------------------------------------------------------------------
an_identifier() { [[ "$1" == [A-Za-z_][A-Za-z_0-9]# ]]; }

# find_the_name_in WORD: sets NAME_FOUND to the variable name a word starts with (read "reply?prompt", local x=1, options[k]=v);
# fails when the word does not start with one.
find_the_name_in() {
    NAME_FOUND="${1%%[=\[?]*}"
    an_identifier "${NAME_FOUND}"
}

note_the_loop_variables() {      # note_the_loop_variables FORM LINE_NUMBER WORD...: the names between the keyword and "in"
    local form="$1" line_number="$2" word
    shift 2
    for word in "$@"; do
        [[ "${word}" == in ]] && return 0
        an_identifier "${word}" && note_a_binding "${word}" "${form}" "${line_number}"
    done
}

# note_the_read_targets LINE_NUMBER WORD...: the words after the options of read, up to a redirection. The number that follows
# an option such as -u or -t is not a name, so it is never taken for one.
note_the_read_targets() {
    local line_number="$1" word
    shift
    for word in "$@"; do
        [[ "${word}" == [0-9]#[\<\>]* ]] && return 0
        [[ "${word}" == -* ]] && continue
        find_the_name_in "${word}" && note_a_binding "${NAME_FOUND}" read "${line_number}"
    done
}

# note_the_declared_names FORM LINE_NUMBER WORD...: the names a declaration gives a value or a place, not the ones it prints.
note_the_declared_names() {
    local form="$1" line_number="$2" word
    shift 2
    for word in "$@"; do
        [[ "${word}" == -[[:alpha:]]#[pfT]* ]] && return 0      # printing, function and tie modes bind no variable of ours
        [[ "${word}" == [-+]* ]] && continue
        find_the_name_in "${word}" && note_a_binding "${NAME_FOUND}" "${form}" "${line_number}"
    done
}

note_the_print_target() {      # note_the_print_target LINE_NUMBER WORD...: the name after the -v option of print or printf
    local line_number="$1" word take_next=0
    shift
    for word in "$@"; do
        if (( take_next )); then
            find_the_name_in "${word}" && note_a_binding "${NAME_FOUND}" print-v "${line_number}"
            return 0
        fi
        [[ "${word}" == -[[:alpha:]]#v ]] && take_next=1
    done
}

# The words that are NAME=value in front of a command are assignments. An assignment to one element, options[extglob]=on or
# functions[name]=body, is the special table used for its own job, so it is not judged.
note_the_command_prefix_assignments() {
    local line_number="$1"
    while (( ${#WORDS} )) && [[ "${WORDS[1]}" =~ $'^([A-Za-z_][A-Za-z_0-9]*)(\\[[^]]*\\])?\\+?=' ]]; do
        [[ -n "${match[2]}" ]] || note_a_binding "${match[1]}" assignment "${line_number}"
        WORDS[1]=()
    done
}

# note_the_bindings_of STATEMENT LINE_NUMBER: one simple command, cut out of the line.
note_the_bindings_of() {
    local statement="$1" line_number="$2" command_name
    WORDS=( ${=statement} )
    while (( ${#WORDS} )) && [[ "${WORDS[1]}" == (then|do|else|elif|if|while|until|'!'|time|builtin|command|noglob|nocorrect|exec) ]]; do
        WORDS[1]=()
    done
    note_the_command_prefix_assignments "${line_number}"
    (( ${#WORDS} )) || return 0
    command_name="${WORDS[1]}"
    WORDS[1]=()
    case "${command_name}" in
        for)                    note_the_loop_variables for-loop "${line_number}" "${WORDS[@]}" ;;
        select)                 note_the_loop_variables select-loop "${line_number}" "${WORDS[@]}" ;;
        read)                   note_the_read_targets "${line_number}" "${WORDS[@]}" ;;
        local|typeset|declare|integer|float|readonly|private)
                                note_the_declared_names declaration "${line_number}" "${WORDS[@]}" ;;
        export)                 note_the_declared_names export "${line_number}" "${WORDS[@]}" ;;
        print|printf)           note_the_print_target "${line_number}" "${WORDS[@]}" ;;
    esac
}

# a_line_that_can_bind_a_name CODE: a cheap test that skips the lines with no loop, read, declaration, print -v or assignment.
a_line_that_can_bind_a_name() {
    [[ "$1" == *(for|select|read|local|typeset|declare|integer|float|readonly|private|export|print)* || "$1" == *=* ]]
}

# note_the_bindings_in_the_code LINE_NUMBER: CODE is cut into simple commands at ; | & ( ) { } and each one is judged.
note_the_bindings_in_the_code() {
    local line_number="$1" code="${CODE}" statement
    local separators='[;|&(){}]'
    a_line_that_can_bind_a_name "${code}" || return 0
    code="${code//${~separators}/;}"
    for statement in "${(@s:;:)code}"; do
        note_the_bindings_of "${statement}" "${line_number}"
    done
}

# --- The files ------------------------------------------------------------------------------------------------------------
judge_one_line_of_code() {      # judge_one_line_of_code LINE LINE_NUMBER
    local line="$1" line_number="$2"
    if [[ -n "${HEREDOC_END}" ]]; then
        a_here_document_ends_on "${line}" && { HEREDOC_END=''; HEREDOC_STRIPS_TABS=0; }
        return 0
    fi
    # A blank line or a comment line is not code, whatever the lines before it left open... unless a string is still open.
    [[ -z "${OPEN_QUOTE}" && "${line}" == [[:space:]]#('#'*|) ]] && return 0
    cut_the_line_into_code "${line}"
    note_the_bindings_in_the_code "${line_number}"
    note_a_here_document "${line}"
}

judge_a_script() {      # judge_a_script FILE LABEL
    local file="$1" line
    local -a lines
    local -i line_number=0
    FILE_LABEL="$2"
    forget_what_the_last_line_left_open
    lines=( "${(@f)$(<"${file}")}" )
    for line in "${lines[@]}"; do
        judge_one_line_of_code "${line}" $(( ++line_number ))
    done
}

# a_fence_label_is_judged LABEL: the examples written in zsh, sh, bash or shell, or with no label, are code.
a_fence_label_is_judged() { [[ "$1" == (|zsh|sh|bash|shell) ]]; }

judge_a_document() {      # judge_a_document FILE LABEL: the fenced examples of a Markdown file
    local file="$1" line label
    local -a lines
    local -i line_number=0 inside_fence=0 fence_is_judged=0
    FILE_LABEL="$2"
    forget_what_the_last_line_left_open
    lines=( "${(@f)$(<"${file}")}" )
    for line in "${lines[@]}"; do
        (( ++line_number ))
        if [[ "${line}" == *'```'* && "${line}" =~ $'^[[:space:]]*```[[:space:]]*([A-Za-z0-9_+-]*)' ]]; then
            label="${match[1]}"
            if (( inside_fence )); then
                inside_fence=0
            else
                inside_fence=1
                a_fence_label_is_judged "${label}" && fence_is_judged=1 || fence_is_judged=0
            fi
            forget_what_the_last_line_left_open
            continue
        fi
        (( inside_fence && fence_is_judged )) && judge_one_line_of_code "${line}" "${line_number}"
    done
}

a_zsh_script() {      # a_zsh_script FILE: a *.zsh file, or a file whose first line is a zsh shebang
    local file="$1" first_line=''
    [[ "${file}" == *.zsh ]] && return 0
    IFS= read -r first_line < "${file}" || [[ -n "${first_line}" ]]
    [[ "${first_line}" == '#!'*zsh* ]]
}

# the_files_that_may_bind_a_name: prints, NUL separated, the files of FILES that hold a line shaped like a binding of a listed
# name. It only rules files out, so the judge stays the one that decides; a file it rules out holds no loop, read, declaration,
# print -v or assignment of a listed name.
the_files_that_may_bind_a_name() {      # the_files_that_may_bind_a_name ROOT
    local root="$1" names="${(j:|:)${(@k)NAME_KIND}}" shaped_like_a_binding file
    local -a full_names
    shaped_like_a_binding="(^|[[:space:];&|({])(for|select|read|local|typeset|declare|integer|float|readonly|private|export|print|printf)[[:space:]]+(.*[^A-Za-z0-9_])?(${names})([^A-Za-z0-9_]|\$)|(^|[[:space:];&|({])(${names})(\+?=|\[)"
    for file in "${FILES[@]}"; do
        full_names+=( "${root}/${file}" )
    done
    (( ${#full_names} )) || return 0      # grep with no file to read would wait for input
    grep -l --null -E -e "${shaped_like_a_binding}" -- "${full_names[@]}"
}

# list_the_files ROOT: fills FILES with the tracked files. A folder that is not a git tree, or a git tree that tracks nothing
# yet (the mutation harness copies the tree into a new one), is judged file by file: reporting "clean" with no file judged
# would be a false pass.
list_the_files() {
    local root="$1"
    FILES=()
    git -C "${root}" rev-parse --git-dir >/dev/null 2>&1 && FILES=( ${(0)"$(git -C "${root}" ls-files -z)"} )
    (( ${#FILES} )) && return 0
    FILES=( ${root}/**/*(.DN) )
    FILES=( ${FILES#${root}/} )
    FILES=( ${FILES:#(|*/).git/*} )
}

main() {
    local root="${${(%):-%x}:A:h:h}" names_file="${${(%):-%x}:A:h:h}/.gemini/RULES/special-zsh-names.txt" file
    local -i judged=0
    while (( $# )); do
        case "$1" in
            --root)
                [[ -n "${2:-}" ]] || { print_the_problem "--root needs a directory"; return 2; }
                root="$2"; shift 2 ;;
            --names)
                [[ -n "${2:-}" ]] || { print_the_problem "--names needs a file"; return 2; }
                names_file="$2"; shift 2 ;;
            *)       print_the_problem "unknown argument: $1"; return 2 ;;
        esac
    done
    [[ -d "${root}" ]] || { print_the_problem "not a directory: ${root}"; return 2; }
    load_the_names "${names_file}" || { print_the_problem "cannot read the names file: ${names_file}"; return 2; }

    list_the_files "${root}"
    local -a candidates
    candidates=( ${(0)"$(the_files_that_may_bind_a_name "${root}")"} )
    for file in "${candidates[@]#${root}/}"; do
        [[ -f "${root}/${file}" && ! -L "${root}/${file}" ]] || continue
        if [[ "${file}" == *.md ]]; then
            judge_a_document "${root}/${file}" "${file}"
        elif a_zsh_script "${root}/${file}"; then
            judge_a_script "${root}/${file}" "${file}"
        else
            continue
        fi
        (( ++judged ))
    done

    local noun='findings'
    (( FINDING_COUNT == 1 )) && noun='finding'
    print -r -- "${FINDING_COUNT} special-name ${noun} in ${judged} files judged"
    (( FINDING_COUNT == 0 ))
}

main "$@"
exit $?
