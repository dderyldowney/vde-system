#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# vde-mutation-catalogues.zsh [FOLDER]: lists the mutation catalogues for the CI matrix (issue #983).
#
# Prints one line, catalogues=["name","name",...], holding the name of every FOLDER/NAME.mut file in byte order (FOLDER defaults
# to tests/mutations). When GITHUB_OUTPUT names a file (GitHub Actions sets it), the line is appended to that file instead of
# printed, so a later job can read it with fromJSON. It refuses to plan when:
#   - there is no catalogue file (a matrix with no legs runs nothing and looks green);
#   - there are more than 256 (GitHub Actions rejects a matrix with more legs than that);
#   - a name holds anything but letters, digits, dot, underscore and hyphen (the name becomes part of a path in the workflow).

typeset -gi MATRIX_LEG_LIMIT=256
typeset -ga CATALOGUE_NAMES=()

# list_catalogue_names FOLDER: fills CATALOGUE_NAMES with the stem of every FOLDER/*.mut file, sorted by byte, not by locale.
list_catalogue_names() {
    local folder="$1"
    local LC_ALL=C
    local -a files=( "${folder}"/*.mut(N.) )
    CATALOGUE_NAMES=( ${(o)files:t:r} )
}

# refuse_a_plan_that_cannot_run FOLDER: prints why and returns 1 when the list found cannot be a matrix.
refuse_a_plan_that_cannot_run() {
    local folder="$1" name
    if (( ${#CATALOGUE_NAMES} == 0 )); then
        print -r -- "no catalogue (*.mut) found in ${folder}" >&2
        return 1
    fi
    if (( ${#CATALOGUE_NAMES} > MATRIX_LEG_LIMIT )); then
        print -r -- "${#CATALOGUE_NAMES} catalogues found in ${folder}: more than the ${MATRIX_LEG_LIMIT} legs a matrix may have" >&2
        return 1
    fi
    for name in "${CATALOGUE_NAMES[@]}"; do
        if [[ "${name}" == *[^A-Za-z0-9._-]* ]]; then
            print -r -- "catalogue name not allowed (letters, digits, dot, underscore and hyphen only): ${name}" >&2
            return 1
        fi
    done
}

main() {
    local folder="${1:-tests/mutations}" line
    list_catalogue_names "${folder}"
    refuse_a_plan_that_cannot_run "${folder}" || return 1
    line="catalogues=[\"${(j:",":)CATALOGUE_NAMES}\"]"
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
        print -r -- "${line}" >> "${GITHUB_OUTPUT}"
    else
        print -r -- "${line}"
    fi
}

main "$@"
