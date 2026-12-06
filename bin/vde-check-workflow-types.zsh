#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-check-workflow-types.zsh - Workflow activity-type check (Signet #868)
#
# Judges every `types:` entry of a pull_request or pull_request_target event in the workflow files of a directory
# (.yml and .yaml; default: this repository's .github/workflows) against GitHub's documented activity types (GitHub
# Docs, "Events that trigger workflows", pull_request). Other events keep their own types and are not judged.
#
# The files are DATA: they are read line by line and never executed or evaluated. There is no YAML library in the
# Unyielding Tetrad, so the reader is text based. It is indentation-independent and judges each entry as a whole
# scalar. Forms handled: block lists at any indent (items indented or level with `types:`), quoted items, trailing
# comments, inline `[a, b]` lists, multi-line `[...]` lists and the one-line event map `pull_request: { types: [...] }`.
#
#   exit 0  pass: every judged type is documented
#   exit 1  an invalid type; one line per type, FILE: invalid pull_request type 'X'
#   exit 2  usage error (more than one argument, no such directory, or no workflow files in it)
#===============================================================================

typeset -r REPO_ROOT="${0:A:h:h}"
typeset -ra VALID_TYPES=("assigned" "unassigned" "labeled" "unlabeled" "opened" "edited" "closed" "reopened"
    "synchronize" "converted_to_draft" "locked" "unlocked" "enqueued" "dequeued" "milestoned" "demilestoned"
    "ready_for_review" "review_requested" "review_request_removed" "auto_merge_enabled" "auto_merge_disabled")

# Print each entry of a comma list that is not a documented type (whole value, quotes and comments removed).
check_csv() {
    local item
    for item in "${(@s:,:)1}"; do
        item="${item%%\#*}"
        item="${item//[[:space:]\"\']/}"
        [[ -n "${item}" ]] || continue
        (( ${VALID_TYPES[(Ie)${item}]} )) || print -r -- "${item}"
    done
}

# Print every invalid type of one workflow file, one per line.
check_file() {
    local file="$1" line trimmed rest flow="" in_flow=0 indent ev_indent=-1 types_indent=-1
    while IFS= read -r line; do
        trimmed="${line#"${line%%[![:space:]]*}"}"
        [[ -n "${trimmed}" && "${trimmed}" != \#* ]] || continue
        indent=$(( ${#line} - ${#trimmed} ))
        if (( in_flow )); then
            flow+=" ${trimmed}"
            if [[ "${trimmed}" == *\]* ]]; then in_flow=0; check_csv "${flow%%\]*}"; fi
            continue
        fi
        # the one-line event map, wherever it sits
        if [[ "${trimmed}" =~ '(pull_request|pull_request_target):[[:space:]]*\{[^}]*types:[[:space:]]*\[([^]]*)\]' ]]; then
            check_csv "${match[2]}"
        fi
        if (( ev_indent >= 0 && indent <= ev_indent )); then ev_indent=-1; types_indent=-1; fi
        if (( types_indent >= 0 && indent <= types_indent )) && [[ "${trimmed}" != -* ]]; then types_indent=-1; fi
        if [[ "${trimmed}" =~ '^(pull_request|pull_request_target):' ]]; then
            ev_indent="${indent}"; types_indent=-1
            continue
        fi
        (( ev_indent >= 0 )) || continue
        if [[ "${trimmed}" =~ '^types:[[:space:]]*(.*)$' ]]; then
            rest="${match[1]}"
            if [[ "${rest}" == \[* ]]; then
                rest="${rest#\[}"
                if [[ "${rest}" == *\]* ]]; then check_csv "${rest%%\]*}"; else in_flow=1; flow="${rest}"; fi
            elif [[ -z "${rest}" || "${rest}" == \#* ]]; then
                types_indent="${indent}"
            else
                check_csv "${rest}"
            fi
        elif (( types_indent >= 0 )) && [[ "${trimmed}" =~ '^-[[:space:]]*(.*)$' ]]; then
            check_csv "${match[1]}"
        fi
    done < "${file}"
}

main() {
    emulate -L zsh
    setopt localoptions nullglob

    if (( $# > 1 )); then
        print -r -- "usage: vde-check-workflow-types.zsh [DIRECTORY]  (default: .github/workflows of this repository)" >&2
        return 2
    fi

    local dir="${1:-${REPO_ROOT}/.github/workflows}"
    local -a files
    if [[ ! -d "${dir}" ]]; then
        print -r -- "usage: no such directory: ${dir}" >&2
        return 2
    fi
    files=("${dir}"/*.yml "${dir}"/*.yaml)
    if (( ${#files} == 0 )); then
        print -r -- "usage: no workflow files (.yml or .yaml) in ${dir}" >&2
        return 2
    fi

    local file bad type failed=0
    for file in "${files[@]}"; do
        bad="$(check_file "${file}")"
        [[ -z "${bad}" ]] && continue
        failed=1
        for type in "${(@f)bad}"; do
            print -r -- "${file:t}: invalid pull_request type '${type}'"
        done
    done
    if (( failed )); then
        return 1
    fi

    print -r -- "pass: every pull_request type in ${#files} workflow files is a documented activity type"
    return 0
}

main "$@"
