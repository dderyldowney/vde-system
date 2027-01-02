#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-conformance-matrix-check.zsh: checks a conformance matrix file (issue #1023).
#
# Usage: vde-conformance-matrix-check.zsh [--full] [--root DIR] FILE
#   --full      FILE is the full matrix, which is kept outside the repository: a row may also have the status "not met". A FILE
#               inside the repository is refused with --full (a usage error).
#   --root DIR  the repository that the evidence files are looked up in (default: the repository this script is in).
#
# The matrix is a markdown table with six columns (see MATRIX_HEADER). The standards-conformance rule
# (.gemini/RULES/standards-conformance.md) asks for the requirement, its status, the evidence and the date; the
# standard with its version and the primary source that was read are the parts of the record that item 4 of the rule asks for.
# Each row is checked for:
#   - six fields, none of them empty;
#   - a status from the list (met, not applicable, documented deviation; "not met" only with --full);
#   - a date that exists on the calendar, written YYYY-MM-DD;
#   - a standard that gives its version (a digit, or the words "no version") and a source that gives the day it was read;
#   - evidence: at least one thing between backticks, each backtick with its partner; each thing is a file or folder that exists
#     under the root, or a named command that starts with "gh " or "git " (shown, not looked up);
#   - a documented deviation gives its reason in the Evidence field as "Reason: ...".
# The public matrix (docs/governance/conformance-matrix.md) is checked without --full, so a row that is not met cannot be put in it.
# The table is strict, so that no row can slip past the checks by its shape: after the separator every line up to the first
# blank line is a row and starts with a bar in the first column, and a line above the header or after the table holds no "|".
# A cell holds no "|" character. A good file prints nothing.
#
# Exit codes: 0 the file is good, 1 a problem was found (each is printed as FILE:LINE: text), 2 usage error.

typeset -g _VDE_SELF="${0:A}"
typeset -g ROOT="${_VDE_SELF:h:h}" MATRIX_FILE=""
typeset -gi FULL=0 PROBLEMS=0 ROWS_SEEN=0

typeset -g MATRIX_BACKTICK='`'
typeset -g MATRIX_HEADER='| Requirement | Status | Evidence | Date | Standard and version | Primary source read |'
typeset -g MATRIX_SEPARATOR='| --- | --- | --- | --- | --- | --- |'
typeset -ga FIELD_NAMES=( Requirement Status Evidence Date 'Standard and version' 'Primary source read' )
typeset -ga PUBLIC_STATUSES=( met 'not applicable' 'documented deviation' )
typeset -ga MONTH_LENGTHS=( 31 28 31 30 31 30 31 31 30 31 30 31 )

usage() {
    print -r -- "Usage: ${_VDE_SELF:t} [--full] [--root DIR] FILE" >&2
}

# report_a_problem LINE_NUMBER TEXT: print one problem and count it.
report_a_problem() {
    print -r -- "${MATRIX_FILE:t}:$1: $2"
    (( ++PROBLEMS ))
}

# trimmed TEXT: the text without the spaces at its start and end.
trimmed() {
    setopt local_options extended_glob
    print -rn -- "${${1##[[:space:]]#}%%[[:space:]]#}"
}

# is_a_calendar_date TEXT: true for YYYY-MM-DD when that day exists (leap years included).
is_a_calendar_date() {
    local date_text="$1"
    local -i year month day last_day
    [[ "${date_text}" =~ '^([0-9]{4})-([0-9]{2})-([0-9]{2})$' ]] || return 1
    year=$(( 10#${match[1]} ))
    month=$(( 10#${match[2]} ))
    day=$(( 10#${match[3]} ))
    (( month >= 1 && month <= 12 )) || return 1
    last_day=${MONTH_LENGTHS[month]}
    (( month == 2 && (year % 4 == 0 && year % 100 != 0 || year % 400 == 0) )) && last_day=29
    (( day >= 1 && day <= last_day ))
}

# the_allowed_statuses: the statuses this run accepts, one per line.
the_allowed_statuses() {
    print -rl -- "${PUBLIC_STATUSES[@]}"
    (( FULL )) && print -r -- "not met"
    return 0
}

check_the_status() {      # check_the_status LINE_NUMBER STATUS
    local -a allowed=( "${(@f)$(the_allowed_statuses)}" )
    (( ${allowed[(Ie)$2]} )) || report_a_problem "$1" "status '$2' is not one of: ${(j:, :)allowed}"
}

check_the_date() {        # check_the_date LINE_NUMBER DATE
    is_a_calendar_date "$2" || report_a_problem "$1" "date '$2' is not a day on the calendar written YYYY-MM-DD"
}

# check_the_standard_gives_a_version LINE_NUMBER TEXT: the standard names its version (a digit), or says the publisher shows none.
# Only the form is checked here; whether the named standard and version are right is for the reviewer.
check_the_standard_gives_a_version() {
    [[ "$2" =~ '[0-9]' || "$2" == *"no version"* ]] || report_a_problem "$1" "the standard gives no version; write the version, or 'no version' when the publisher shows none"
}

# check_the_source_gives_a_read_date LINE_NUMBER TEXT: the source names the day it was read, written YYYY-MM-DD.
check_the_source_gives_a_read_date() {
    [[ "$2" =~ '[0-9]{4}-[0-9]{2}-[0-9]{2}' ]] || report_a_problem "$1" "the source gives no date it was read (YYYY-MM-DD)"
}

# check_the_evidence LINE_NUMBER CELL: each piece of text between backticks must be a file or folder under the root.
check_the_evidence() {
    local line_number="$1" remaining="$2" backticks="${2//[^${MATRIX_BACKTICK}]/}"
    local -i pieces_named=0
    (( ${#backticks} % 2 == 0 )) || report_a_problem "${line_number}" "the evidence has a backtick with no partner"
    while [[ "${remaining}" =~ '`([^`]*)`' ]]; do
        check_one_piece_of_evidence "${line_number}" "${match[1]}"
        [[ -z "${match[1]}" ]] || (( ++pieces_named ))
        remaining="${remaining#*"${MATCH}"}"
    done
    (( pieces_named )) || report_a_problem "${line_number}" "the evidence names no file or command between backticks"
}

# check_one_piece_of_evidence LINE_NUMBER PIECE: a piece is a file or folder under the root, or a named command (it starts with
# "gh " or "git ") that is shown and not looked up.
check_one_piece_of_evidence() {
    local piece="$2"
    if [[ -z "${piece}" ]]; then
        report_a_problem "$1" "the evidence has an empty pair of backticks"
    elif [[ "${piece}" == (gh|git)\ * ]]; then
        return 0
    elif [[ ! -e "${ROOT}/${piece}" ]]; then
        report_a_problem "$1" "evidence '${piece}' does not exist under the repository root"
    fi
}

# check_the_deviation_reason LINE_NUMBER EVIDENCE: a documented deviation gives its reason in the Evidence field.
check_the_deviation_reason() {
    [[ "$2" =~ 'Reason: [^ ]' ]] || report_a_problem "$1" "a documented deviation gives its reason in the Evidence field as 'Reason: ...'"
}

# check_the_row LINE_NUMBER ROW: the whole row, field by field.
check_the_row() {
    local line_number="$1" row_text="$2" cell
    local -a cells
    local -i index
    row_text="${row_text#\|}"
    row_text="${row_text%\|}"
    cells=( "${(@s:|:)row_text}" )
    (( ${#cells} == 6 )) || { report_a_problem "${line_number}" "the row has ${#cells} fields, it needs six fields"; return 0; }
    for (( index = 1; index <= 6; index++ )); do
        cells[index]="$(trimmed "${cells[index]}")"
        [[ -n "${cells[index]}" ]] || report_a_problem "${line_number}" "the field '${FIELD_NAMES[index]}' is empty"
    done
    [[ -z "${cells[2]}" ]] || check_the_status "${line_number}" "${cells[2]}"
    [[ "${cells[2]}" != "documented deviation" ]] || check_the_deviation_reason "${line_number}" "${cells[3]}"
    [[ -z "${cells[4]}" ]] || check_the_date "${line_number}" "${cells[4]}"
    [[ -z "${cells[5]}" ]] || check_the_standard_gives_a_version "${line_number}" "${cells[5]}"
    [[ -z "${cells[6]}" ]] || check_the_source_gives_a_read_date "${line_number}" "${cells[6]}"
    check_the_evidence "${line_number}" "${cells[3]}"
    return 0
}

# check_a_line_outside_the_table LINE_NUMBER TEXT: the matrix is one table and nothing else may look like a row, so a line
# outside it holds no "|" (a row that sat above the header or after the table would otherwise never be checked).
check_a_line_outside_the_table() {
    [[ "$2" != *"|"* ]] || report_a_problem "$1" "a line outside the table holds a '|' character; the matrix is one table and nothing else may look like a row"
}

# check_a_line_inside_the_table LINE_NUMBER TEXT: a blank line ends the table; every other line is a row and must start with
# a bar in the first column (a row that is indented, or has no leading bar, would otherwise never be checked).
check_a_line_inside_the_table() {
    if [[ "$2" == \|* ]]; then
        (( ++ROWS_SEEN ))
        check_the_row "$1" "$2"
    else
        report_a_problem "$1" "a line inside the table does not start with a bar in the first column"
    fi
}

# check_the_table: find the header, then check the separator, then every line until the first blank line as a row, and every
# line after that as text that holds no "|".
check_the_table() {
    local row_text table_part=before_header
    local -i line_number=0 header_line_number=0
    while IFS= read -r row_text || [[ -n "${row_text}" ]]; do
        (( ++line_number ))
        case "${table_part}" in
            before_header)
                if [[ "${row_text}" == "${MATRIX_HEADER}" ]]; then
                    header_line_number=${line_number}
                    table_part=separator
                else
                    check_a_line_outside_the_table "${line_number}" "${row_text}"
                fi ;;
            separator)
                [[ "${row_text}" == "${MATRIX_SEPARATOR}" ]] || report_a_problem "${line_number}" "the line under the header is not the separator ${MATRIX_SEPARATOR}"
                table_part=rows ;;
            rows)
                if [[ -z "${row_text//[[:space:]]/}" ]]; then
                    table_part=after_table
                else
                    check_a_line_inside_the_table "${line_number}" "${row_text}"
                fi ;;
            after_table)
                check_a_line_outside_the_table "${line_number}" "${row_text}" ;;
        esac
    done < "${MATRIX_FILE}"
    (( header_line_number )) || { report_a_problem 1 "the matrix header is missing; it is exactly: ${MATRIX_HEADER}"; return 0; }
    (( ROWS_SEEN )) || report_a_problem "${header_line_number}" "the matrix has no rows"
    return 0
}

read_the_arguments() {
    while (( $# )); do
        case "$1" in
            --full) FULL=1 ;;
            --root) (( $# >= 2 )) || { usage; return 2; }; ROOT="$2"; shift ;;
            -*) usage; return 2 ;;
            *) [[ -z "${MATRIX_FILE}" ]] || { usage; return 2; }; MATRIX_FILE="$1" ;;
        esac
        shift
    done
    [[ -n "${MATRIX_FILE}" ]] || { usage; return 2; }
    [[ -f "${MATRIX_FILE}" ]] || { print -r -- "${_VDE_SELF:t}: not a file: ${MATRIX_FILE}" >&2; return 2; }
    [[ -d "${ROOT}" ]] || { print -r -- "${_VDE_SELF:t}: not a folder: ${ROOT}" >&2; return 2; }
    if (( FULL )) && [[ "${MATRIX_FILE:A}" == "${ROOT:A}"/* ]]; then
        print -r -- "${_VDE_SELF:t}: --full is for the full matrix, which is kept outside the repository: ${MATRIX_FILE} is inside ${ROOT}" >&2
        return 2
    fi
}

main() {
    read_the_arguments "$@" || return $?
    check_the_table
    (( PROBLEMS == 0 ))
}
main "$@"
exit $?
