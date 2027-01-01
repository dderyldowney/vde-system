#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: the conformance matrix (issue #1023). The standards-conformance rule (#1019) says conformance is recorded in a
# matrix: the requirement, its status, the evidence and the date, with the standard, its version and the source that was read.
# The matrix is two files. The public one (docs/governance/conformance-matrix.md) holds matches and fixed items only, because a
# gap is weakness detail and stays private until its fix has shipped. The full one is kept outside the repository and is checked
# by the same tool with --full. The tool is bin/vde-conformance-matrix-check.zsh; these scenarios run it on the real public file
# and on fixture files that each break one rule, to show that every check can fail.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g TOOL="${ROOT}/bin/vde-conformance-matrix-check.zsh"
typeset -g PUBLIC_MATRIX="${ROOT}/docs/governance/conformance-matrix.md"
typeset -g RULE_FILE="${ROOT}/.gemini/RULES/standards-conformance.md"
typeset -g FIX="" OUT=""
typeset -gi RC=0

typeset -g HEADER='| Requirement | Status | Evidence | Date | Standard and version | Primary source read |'
typeset -g SEPARATOR='| --- | --- | --- | --- | --- | --- |'
typeset -g GOOD_ROW='| The rule is written in the key words of BCP 14 | met | `present.md` | 2027-01-01 | BCP 14 (RFC 2119, RFC 8174) | The RFC Editor texts of both RFCs, read 2027-01-01 |'

# write_matrix ROW...: a fixture matrix file (the header, the separator and the rows given) and the evidence file it points at.
write_matrix() {
    mkdir -p "${FIX}/docs"
    print -r -- "present" > "${FIX}/present.md"
    print -rl -- "# Fixture" "" "${HEADER}" "${SEPARATOR}" "$@" > "${FIX}/docs/matrix.md"
}

# run_the_tool ARG...: run the checker on the fixture matrix with the fixture as the repository root.
run_the_tool() {
    OUT="$(zsh "${TOOL}" --root "${FIX}" "$@" "${FIX}/docs/matrix.md" 2>&1)"
    RC=$?
}

# the_last_run_found_a_problem_saying WORDS: the last run ended with exit 1 (a problem found) and its report holds WORDS.
the_last_run_found_a_problem_saying() {
    (( RC == 1 )) || { print -r -- "expected exit 1, got ${RC}: ${OUT}"; return 1; }
    [[ "${OUT}" == *"$1"* ]] || { print -r -- "the report does not say '$1': ${OUT}"; return 1; }
}

# the_tool_rejects_the_row ROW WORDS [ARG...]: the tool exits 1 for a matrix holding ROW, and its report holds WORDS.
the_tool_rejects_the_row() {
    local row="$1" words="$2"
    shift 2
    write_matrix "${row}"
    run_the_tool "$@"
    the_last_run_found_a_problem_saying "${words}"
}

# the_tool_accepts_the_row ROW [ARG...]: the tool exits 0 for a matrix holding ROW.
the_tool_accepts_the_row() {
    local row="$1"
    shift
    write_matrix "${row}"
    run_the_tool "$@"
    (( RC == 0 )) || { print -r -- "expected exit 0, got ${RC}: ${OUT}"; return 1; }
}

the_tool_checks_the_real_public_matrix() {
    [[ -f "${PUBLIC_MATRIX}" ]] || { print -r -- "the public matrix is missing: ${PUBLIC_MATRIX}"; return 1; }
    [[ -f "${TOOL}" ]] || { print -r -- "the tool is missing: ${TOOL}"; return 1; }
    zsh "${TOOL}" --root "${ROOT}" "${PUBLIC_MATRIX}"
}

the_tool_refuses_a_missing_file() {
    OUT="$(zsh "${TOOL}" --root "${FIX}" "${FIX}/no-such-file.md" 2>&1)"
    RC=$?
    (( RC == 2 )) || { print -r -- "expected exit 2, got ${RC}: ${OUT}"; return 1; }
}

# the_tool_refuses_a_file_made_of WORDS LINE...: the tool finds a problem in a file made of exactly these lines, and says WORDS.
the_tool_refuses_a_file_made_of() {
    local words="$1"
    shift
    write_matrix
    print -rl -- "$@" > "${FIX}/docs/matrix.md"
    run_the_tool
    the_last_run_found_a_problem_saying "${words}"
}

the_tool_refuses_a_matrix_with_no_rows() {
    write_matrix
    run_the_tool
    the_last_run_found_a_problem_saying "no rows"
}

the_rule_points_at_the_matrix() {
    local fragment
    for fragment in 'docs/governance/conformance-matrix.md' 'bin/vde-conformance-matrix-check.zsh'; do
        grep -qF -- "${fragment}" "${RULE_FILE}" || print -r -- "the rule does not name ${fragment}"
    done
    ! grep -qiF -- 'until it exists' "${RULE_FILE}" || print -r -- "the rule still says the matrix does not exist"
    return 0
}

set_up() {
    FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-matrix-fix-XXXXXX")" || return 1
}
clean_up() {
    [[ -z "${FIX}" ]] || rm -rf -- "${FIX}"
}

the_scenarios() {
    feature "The conformance matrix shows how the project conforms to each standard"

    scenario "The public matrix lists matches with their evidence and the source that was read"
    it_finds_nothing "Every row of the public matrix has all six fields, a status that is not a gap, an ISO date and evidence that exists" the_tool_checks_the_real_public_matrix

    scenario "The tool accepts a well-formed row"
    it "A row with six fields, a listed status, an ISO date and existing evidence passes" the_tool_accepts_the_row "${GOOD_ROW}"

    it "A row whose status is not applicable passes" the_tool_accepts_the_row "${GOOD_ROW/| met |/| not applicable |}"
    it "A row whose status is a documented deviation passes" the_tool_accepts_the_row "${GOOD_ROW/| met |/| documented deviation |}"
    it "A row dated on a leap day passes" the_tool_accepts_the_row "${GOOD_ROW/2027-01-01 | BCP/2028-02-29 | BCP}"

    scenario "The tool rejects a row that breaks one rule"
    it "A row missing a field is rejected" the_tool_rejects_the_row '| The rule is written in the key words of BCP 14 | met | `present.md` | 2027-01-01 | BCP 14 (RFC 2119, RFC 8174) |' "six fields"
    it "A row with an empty source is rejected" the_tool_rejects_the_row "${GOOD_ROW/The RFC Editor texts of both RFCs, read 2027-01-01/ }" "empty"
    it "A row with a status outside the list is rejected" the_tool_rejects_the_row "${GOOD_ROW/| met |/| probably |}" "status"
    it "A row that is not met is rejected in the public matrix" the_tool_rejects_the_row "${GOOD_ROW/| met |/| not met |}" "status"
    it "A row with a date that is not ISO is rejected" the_tool_rejects_the_row "${GOOD_ROW/2027-01-01 | BCP/01.01.2027 | BCP}" "date"
    it "A row with a date that does not exist is rejected" the_tool_rejects_the_row "${GOOD_ROW/2027-01-01 | BCP/2027-13-45 | BCP}" "date"
    it "A row with a day that the month does not have is rejected" the_tool_rejects_the_row "${GOOD_ROW/2027-01-01 | BCP/2027-02-30 | BCP}" "date"
    it "A row whose evidence file does not exist is rejected" the_tool_rejects_the_row "${GOOD_ROW/present.md/absent.md}" "absent.md"
    it "A row that names no standard version is rejected" the_tool_rejects_the_row "${GOOD_ROW/BCP 14 \(RFC 2119, RFC 8174\)/ }" "empty"
    it "A file with no matrix header is rejected" the_tool_refuses_a_file_made_of "header" "# Nothing here"
    it "A matrix with a changed header is rejected" the_tool_refuses_a_file_made_of "header" "${HEADER/Date/When}" "${SEPARATOR}" "${GOOD_ROW}"
    it "A matrix whose separator line is wrong is rejected" the_tool_refuses_a_file_made_of "separator" "${HEADER}" "| :-- | :-- |" "${GOOD_ROW}"

    scenario "The tool does not let a row slip past by its shape"
    it "An indented row inside the table is rejected" the_tool_refuses_a_file_made_of "first column" "${HEADER}" "${SEPARATOR}" "${GOOD_ROW}" "  ${GOOD_ROW/| met |/| not met |}"
    it "A row with no leading bar inside the table is rejected" the_tool_refuses_a_file_made_of "first column" "${HEADER}" "${SEPARATOR}" "${GOOD_ROW}" "${GOOD_ROW#\|}"
    it "A row above the header is rejected" the_tool_refuses_a_file_made_of "outside the table" "${GOOD_ROW/| met |/| not met |}" "${HEADER}" "${SEPARATOR}" "${GOOD_ROW}"
    it "A row after the table is rejected" the_tool_refuses_a_file_made_of "outside the table" "${HEADER}" "${SEPARATOR}" "${GOOD_ROW}" "" "${GOOD_ROW/| met |/| not met |}"
    it "A matrix with no rows is rejected" the_tool_refuses_a_matrix_with_no_rows
    it "A file that does not exist is refused with a usage error" the_tool_refuses_a_missing_file

    scenario "The full private matrix may list gaps, the public one may not"
    it "A row that is not met passes with --full" the_tool_accepts_the_row "${GOOD_ROW/| met |/| not met |}" --full
    it "A row with a status outside the list is still rejected with --full" the_tool_rejects_the_row "${GOOD_ROW/| met |/| probably |}" "status" --full

    scenario "The standards-conformance rule names the matrix"
    it_finds_nothing "The rule names the public matrix file and the tool that checks it, and no longer says the matrix does not exist" the_rule_points_at_the_matrix

    spec_summary
}

main() {
    suite_run set_up the_scenarios clean_up
}
main "$@"
exit $?
