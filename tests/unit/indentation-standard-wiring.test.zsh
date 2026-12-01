#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the indentation standard: shell scripts use 4 spaces, 2 is the exception for YAML, JSON and
# Dockerfiles. The standard is stated in the documents and config that must agree with it, and the tracked zsh
# scripts must follow it.
#
# Cases:
#   D1  STYLE_GUIDE.md: the section `### Indentation and Formatting` (its body runs up to the next heading) states
#       4 spaces for shell, and no clause of that body says 2 spaces for shell. Clauses are split on `;` and `,`. A
#       clause that says 2 spaces is the exception only when it names YAML or JSON and does not also name shell, zsh or
#       bash (the YAML section's own 2 spaces stays; `4 spaces for shell; YAML and JSON use 2 spaces` passes).
#   D2  docs/development/setup.md states 4 spaces for shell indentation and has no 2 spaces statement that is not
#       about YAML or JSON (the same clause rule as D1). The 4-space statement must belong to the shell rules: its bullet
#       group (consecutive lines with no blank line) holds `All shell scripts must use zsh`, or the line names shell or
#       zsh. Negative control: a 4-space statement under a Python bullet only is flagged.
#   D3  .editorconfig: the section `[*.{sh,zsh}]` has indent_style = space and indent_size = 4; the sections
#       `[*.{yml,yaml}]` and `[*.json]` keep indent_size = 2. Sections are parsed properly: a section ends at the next
#       line that starts with [.
#   D4  negative controls on in-memory copies of the three real texts with the old 2-space shell rule: each copy is
#       flagged with its own diagnostic (`states 2 spaces for shell`, not merely some problem; the substitution is checked
#       to have changed the text, so a control cannot pass vacuously). The YAML section's 2 spaces is not flagged, and
#       the in-memory line `Indentation: 2 spaces for shell (YAML too)` is flagged while `YAML and JSON use 2 spaces`
#       is not.
#   D5  over every tracked shell script (a *.zsh file, or a regular file whose first line is a zsh, sh or bash shebang)
#       that has an indented first line, 100 percent have a first indent of exactly 4 spaces. Buckets: 4, 2, other widths and tab (a first indent
#       whose leading whitespace contains any tab is a tab-led violation and is in the denominator). Negative control:
#       the in-memory first indent `    <tab>code` lands in the tab bucket. This is the standard itself (#777 step 2
#       conformed the last two-space scripts).
#   D6  .shfmt.json (JSON with a leading # comment) sets `"indent": 4`, with or without a trailing comma and any amount
#       of whitespace; negative controls: an in-memory `"indent": 2` (with or without a comma) is flagged.
#   D7  no tracked file under .gemini/ states `2-space indent` or `2 spaces` (lines that name YAML or JSON are the
#       exception); negative controls: the in-memory line `Style: 2-space indent` is flagged and `YAML uses 2 spaces`
#       is not.
#
# Read-only: it reads the three documents, .editorconfig, .shfmt.json, the tracked .gemini/ files and the git index,
# and never writes. A missing document is a FAIL with a message, never a crash.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi
typeset ROOT="${VDE_ROOT_DIR}"

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

typeset -r STYLE_DOC='STYLE_GUIDE.md'
typeset -r SETUP_DOC='docs/development/setup.md'
typeset -r EDITORCONFIG='.editorconfig'
typeset -r SHFMT_CONFIG='.shfmt.json'
typeset -r GEMINI_DIR='.gemini'
typeset -r STYLE_HEADING='### Indentation and Formatting'
typeset -r SHELL_SECTION='[*.{sh,zsh}]'
typeset -r YAML_SECTION='[*.{yml,yaml}]'
typeset -r JSON_SECTION='[*.json]'
typeset -r D5_MIN_PERCENT=100

# two_space_bad LINE: returns 0 when a clause of LINE states 2 spaces and is a problem. Clauses are split on ; and ,.
# A 2-space clause is the YAML or JSON exception only when it names YAML or JSON and does not also name shell, zsh or
# bash, so `4 spaces for shell; YAML and JSON use 2 spaces` passes while `2 spaces for shell (YAML too)` does not.
two_space_bad() {
    local clause text="${1//,/;}"
    local -a clauses
    clauses=("${(@s:;:)text}")
    for clause in "${clauses[@]}"; do
        [[ "${clause}" == *'2 spaces'* ]] || continue
        if [[ "${clause}" != *YAML* && "${clause}" != *JSON* ]]; then
            return 0
        fi
        if [[ "${clause}" == *shell* || "${clause}" == *zsh* || "${clause}" == *bash* ]]; then
            return 0
        fi
    done
    return 1
}

# indent_problems_style_guide TEXT: prints one PROBLEM line per defect in the Indentation and Formatting section.
indent_problems_style_guide() {
    local line
    local -i in=0 seen_heading=0 seen_four=0
    while IFS= read -r line; do
        if [[ "${line}" == "${STYLE_HEADING}" ]]; then
            in=1
            seen_heading=1
            continue
        fi
        if (( in )) && [[ "${line}" == '#'* ]]; then
            in=0
        fi
        (( in )) || continue
        if [[ "${line}" == *'4 spaces'* && "${line}" == *shell* ]]; then
            seen_four=1
        fi
        if two_space_bad "${line}"; then
            print -r -- "PROBLEM: ${STYLE_DOC} section states 2 spaces for shell: ${line}"
        fi
    done < <(print -r -- "$1")
    if (( ! seen_heading )); then
        print -r -- "PROBLEM: ${STYLE_DOC} has no section [${STYLE_HEADING}]"
    elif (( ! seen_four )); then
        print -r -- "PROBLEM: ${STYLE_DOC} section does not state 4 spaces for shell"
    fi
}

# indent_problems_setup TEXT: prints one PROBLEM line per 2-space statement not about YAML or JSON (the clause rule of
# two_space_bad), and a problem when no 4-space shell statement is found. A 4-space statement counts when its bullet
# group (a run of lines with no blank line or heading) holds `All shell scripts must use zsh`, or when the line itself
# names shell or zsh. A 4-space statement under a non-shell bullet alone does not count.
indent_problems_setup() {
    local line
    local -i seen_four=0 group_shell=0 group_four=0
    while IFS= read -r line; do
        if [[ -z "${line}" || "${line}" == '#'* ]]; then
            if (( group_shell && group_four )); then
                seen_four=1
            fi
            group_shell=0
            group_four=0
        fi
        if [[ "${line}" == *'All shell scripts must use zsh'* ]]; then
            group_shell=1
        fi
        if [[ "${line}" == *'**Indentation**: 4 spaces'* ]]; then
            if [[ "${line}" == *shell* || "${line}" == *zsh* ]]; then
                seen_four=1
            else
                group_four=1
            fi
        fi
        if two_space_bad "${line}"; then
            print -r -- "PROBLEM: ${SETUP_DOC} states 2 spaces for shell: ${line}"
        fi
    done < <(print -r -- "$1")
    if (( group_shell && group_four )); then
        seen_four=1
    fi
    (( seen_four )) || print -r -- "PROBLEM: ${SETUP_DOC} does not state 4 spaces for shell"
}

# indent_editorconfig_rows TEXT: prints SECTION|KEY|VALUE for each key under a section header; a section runs to the
# next line that starts with [; comment lines and lines without = are skipped.
indent_editorconfig_rows() {
    setopt localoptions extendedglob
    local line key val section=''
    while IFS= read -r line; do
        if [[ "${line}" == '#'* ]]; then
            continue
        fi
        if [[ "${line}" == '['* ]]; then
            section="${line%%[[:space:]]#}"
            continue
        fi
        [[ "${line}" == *=* ]] || continue
        key="${line%%=*}"
        key="${key//[[:space:]]/}"
        val="${line#*=}"
        val="${val##[[:space:]]#}"
        val="${val%%[[:space:]]#}"
        print -r -- "${section}|${key}|${val}"
    done < <(print -r -- "$1")
}

# indent_ec_value ROWS SECTION KEY: prints the value of KEY in SECTION (the last one wins), or nothing.
indent_ec_value() {
    local row
    local -a f
    local v=''
    for row in "${(@f)1}"; do
        f=("${(@s:|:)row}")
        if [[ "${f[1]}" == "$2" && "${f[2]}" == "$3" ]]; then
            v="${f[3]}"
        fi
    done
    print -r -- "${v}"
}

# indent_problems_editorconfig TEXT: prints one PROBLEM line per wrong value in the three indentation sections.
indent_problems_editorconfig() {
    local rows
    rows="$(indent_editorconfig_rows "$1")"
    local got
    got="$(indent_ec_value "${rows}" "${SHELL_SECTION}" indent_style)"
    [[ "${got}" == space ]] || print -r -- "PROBLEM: ${EDITORCONFIG} ${SHELL_SECTION} indent_style is '${got}', want space"
    got="$(indent_ec_value "${rows}" "${SHELL_SECTION}" indent_size)"
    [[ "${got}" == 4 ]] || print -r -- "PROBLEM: ${EDITORCONFIG} ${SHELL_SECTION} indent_size is '${got}', want 4"
    got="$(indent_ec_value "${rows}" "${YAML_SECTION}" indent_size)"
    [[ "${got}" == 2 ]] || print -r -- "PROBLEM: ${EDITORCONFIG} ${YAML_SECTION} indent_size is '${got}', want 2"
    got="$(indent_ec_value "${rows}" "${JSON_SECTION}" indent_size)"
    [[ "${got}" == 2 ]] || print -r -- "PROBLEM: ${EDITORCONFIG} ${JSON_SECTION} indent_size is '${got}', want 2"
}

# indent_first_indent FILE: for the first indented line, prints tab when its leading whitespace contains any tab, and
# spaces:N (N is the leading whitespace width, all spaces) otherwise; none when the file has no indented line.
indent_first_indent() {
    setopt localoptions extendedglob
    local line lead
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" == [[:blank:]]* ]] || continue
        lead="${line%%[^[:blank:]]*}"
        if [[ "${lead}" == *$'\t'* ]]; then
            print -r -- tab
        else
            print -r -- "spaces:${#lead}"
        fi
        return 0
    done < "$1"
    print -r -- none
}

# shfmt_problems TEXT: prints one PROBLEM line per `"indent": N` (with or without a trailing comma, any whitespace) that
# is not 4, a problem when the JSON body does not open with {, and a problem when there is no indent key. Leading #
# comment lines are skipped, so the file may open with its comment.
shfmt_problems() {
    local line
    local -i seen=0 body=0
    while IFS= read -r line; do
        [[ "${line}" == '#'* ]] && continue
        if (( ! body )); then
            body=1
            [[ "${line}" == '{' ]] || print -r -- "PROBLEM: ${SHFMT_CONFIG} JSON body does not open with {"
        fi
        if [[ "${line}" =~ '"indent"[[:space:]]*:[[:space:]]*([0-9]+)[[:space:]]*([,}]|$)' ]]; then
            seen=1
            if (( match[1] != 4 )); then
                print -r -- "PROBLEM: ${SHFMT_CONFIG} indent is ${match[1]}, want 4: ${line}"
            fi
        fi
    done < <(print -r -- "$1")
    (( seen )) || print -r -- "PROBLEM: ${SHFMT_CONFIG} has no \"indent\" key"
}

# state_two_space_problems LABEL TEXT: prints one PROBLEM line per line that states 2-space indent or 2 spaces, unless
# the line names YAML or JSON.
state_two_space_problems() {
    local line
    local -i ln=0
    while IFS= read -r line; do
        ln=$(( ln + 1 ))
        if [[ "${line}" == *'2-space indent'* || "${line}" == *'2 spaces'* ]]; then
            if [[ "${line}" != *YAML* && "${line}" != *JSON* ]]; then
                print -r -- "PROBLEM: $1:${ln} states 2-space indent or 2 spaces: ${line}"
            fi
        fi
    done < <(print -r -- "$2")
}

# Report one case as a pass or a fail, from a problem list.
report() {  # report LABEL PROBLEMS: passes when PROBLEMS is empty
    if [[ -z "$2" ]]; then
        test_pass "$1"
    else
        test_fail "$1" "$2"
    fi
}

# read_doc FILE: prints the file text, or nothing and returns 1 when the file cannot be read.
read_doc() {
    [[ -r "${ROOT}/$1" ]] || return 1
    print -r -- "$(<"${ROOT}/$1")"
}

test_d1() {
    test_start "D1 STYLE_GUIDE.md Indentation and Formatting states 4 spaces for shell, no 2-space shell rule"
    local text
    if ! text="$(read_doc "${STYLE_DOC}")"; then
        test_fail "D1" "${STYLE_DOC} cannot be read"
        return
    fi
    report "D1" "$(indent_problems_style_guide "${text}")"
}

test_d2() {
    test_start "D2 docs/development/setup.md states 4 spaces for shell in its shell bullet group; a Python-only 4-space bullet is flagged"
    local text problems control
    local -i ok=1
    if ! text="$(read_doc "${SETUP_DOC}")"; then
        test_fail "D2" "${SETUP_DOC} cannot be read"
        return
    fi
    problems="$(indent_problems_setup "${text}")"
    if [[ -n "${problems}" ]]; then
        test_fail "D2" "${problems}"
        ok=0
    fi
    control="$(print -rl -- '- **Python**: PEP 8 style' '- **Indentation**: 4 spaces (see the Python guide)')"
    problems="$(indent_problems_setup "${control}")"
    if [[ "${problems}" != *'does not state 4 spaces for shell'* ]]; then
        test_fail "D2 control" "the 4-space statement under a Python bullet only was NOT flagged: ${problems}"
        ok=0
    fi
    (( ok )) && test_pass "D2 ${SETUP_DOC} states 4 spaces for shell in its shell bullet group; the Python-only control is flagged"
}

test_d3() {
    test_start ".editorconfig: [*.{sh,zsh}] is space/4, YAML and JSON keep 2"
    local text
    if ! text="$(read_doc "${EDITORCONFIG}")"; then
        test_fail "D3" "${EDITORCONFIG} cannot be read"
        return
    fi
    report "D3" "$(indent_problems_editorconfig "${text}")"
}

# count_problems TEXT: prints how many PROBLEM lines a checker reports (used by the controls).
count_lines() {
    local out="$1"
    local -i n=0
    local line
    while IFS= read -r line; do
        [[ -n "${line}" ]] && n=$(( n + 1 ))
    done < <(print -r -- "${out}")
    print -r -- "${n}"
}

test_d4() {
    test_start "D4 negative controls: old 2-space shell rule is flagged in each copy; YAML 2 spaces is not"
    local sg setup ec old
    local problems
    local -i ok=1

    if ! sg="$(read_doc "${STYLE_DOC}")" || ! setup="$(read_doc "${SETUP_DOC}")" || ! ec="$(read_doc "${EDITORCONFIG}")"; then
        test_fail "D4" "a real document cannot be read, so the controls cannot run"
        return
    fi

    # Copy 1: STYLE_GUIDE.md with the old 2-space shell rule (the substitution must change the text).
    old="${sg//"4 spaces for shell (no tabs); YAML and JSON use 2 spaces (see their sections)"/"2 spaces (no tabs)"}"
    if [[ "${old}" == "${sg}" ]]; then
        test_fail "D4 STYLE_GUIDE copy" "the old-rule substitution did not apply, so the control is void"
        ok=0
    else
        problems="$(indent_problems_style_guide "${old}")"
        if [[ "${problems}" != *'states 2 spaces for shell'* ]]; then
            test_fail "D4 STYLE_GUIDE copy" "the old 2-space shell rule was NOT flagged: ${problems}"
            ok=0
        else
            print -r -- "       flagged: ${problems}"
        fi
    fi

    # Copy 2: setup.md with the old 2-space shell rule.
    old="${setup//"**Indentation**: 4 spaces (see"/"**Indentation**: 2 spaces (see"}"
    if [[ "${old}" == "${setup}" ]]; then
        test_fail "D4 setup copy" "the old-rule substitution did not apply, so the control is void"
        ok=0
    else
        problems="$(indent_problems_setup "${old}")"
        if [[ "${problems}" != *'states 2 spaces for shell'* ]]; then
            test_fail "D4 setup copy" "the old 2-space shell rule was NOT flagged by its own diagnostic (states 2 spaces for shell): ${problems}"
            ok=0
        else
            print -r -- "       flagged: ${problems}"
        fi
    fi

    # Copy 3: .editorconfig with the shell section at indent_size = 2.
    local ec_from ec_to
    ec_from=$'[*.{sh,zsh}]\nindent_style = space\nindent_size = 4'
    ec_to=$'[*.{sh,zsh}]\nindent_style = space\nindent_size = 2'
    old="${ec//"${ec_from}"/"${ec_to}"}"
    if [[ "${old}" == "${ec}" ]]; then
        test_fail "D4 editorconfig copy" "the old-rule substitution did not apply, so the control is void"
        ok=0
    else
        problems="$(indent_problems_editorconfig "${old}")"
        if [[ -z "${problems}" ]]; then
            test_fail "D4 editorconfig copy" "the old 2-space shell rule was NOT flagged"
            ok=0
        elif (( $(count_lines "${problems}") != 1 )); then
            test_fail "D4 editorconfig copy" "expected exactly one problem (the shell indent_size), got: ${problems}"
            ok=0
        else
            print -r -- "       flagged: ${problems}"
        fi
    fi

    # YAML 2 spaces must not be flagged: a style guide with only the 4-space shell line and the YAML section's 2 passes.
    local yaml_ok
    yaml_ok="$(indent_problems_style_guide "$(print -rl -- '### Indentation and Formatting' '- **Indentation**: 4 spaces for shell (no tabs); YAML and JSON use 2 spaces (see their sections)' '' '## YAML Standards' '### General' '- **Indentation**: 2 spaces')")"
    if [[ -n "${yaml_ok}" ]]; then
        test_fail "D4 YAML exception" "the YAML 2 spaces line was flagged: ${yaml_ok}"
        ok=0
    fi

    # Clause controls for D1: a 2-space shell statement that also names YAML is flagged; a YAML-only 2-space clause is not.
    local clause_bad clause_ok
    clause_bad="$(indent_problems_style_guide "$(print -rl -- '### Indentation and Formatting' '- Indentation: 2 spaces for shell (YAML too)' '- Indentation: 4 spaces for shell')")"
    if [[ "${clause_bad}" != *'states 2 spaces for shell'* ]]; then
        test_fail "D4 clause control" "'Indentation: 2 spaces for shell (YAML too)' was NOT flagged: ${clause_bad}"
        ok=0
    fi
    clause_ok="$(indent_problems_style_guide "$(print -rl -- '### Indentation and Formatting' '- Indentation: 4 spaces for shell' '- YAML and JSON use 2 spaces')")"
    if [[ -n "${clause_ok}" ]]; then
        test_fail "D4 clause control" "'YAML and JSON use 2 spaces' was flagged: ${clause_ok}"
        ok=0
    fi

    (( ok )) && test_pass "D4 controls: each old-rule copy flagged, YAML 2 spaces not flagged"
}

# is_shell_shebang LINE: returns 0 when LINE is a zsh, sh or bash shebang, directly or through env (env options such as
# -S are allowed). fish and every other interpreter is not a match.
is_shell_shebang() {
    [[ "$1" =~ '^#![[:space:]]*(/[^[:space:]]*/)?(env[[:space:]]+(-[[:alnum:]-]+[[:space:]]+)*)?(zsh|sh|bash)([[:space:]]|$)' ]]
}

test_d5() {
    test_start "D5 every tracked space-indented shell script has a 4-space first indent"
    local sample ctl
    for sample in $'    \tcode' $'\t    code'; do
        ctl="$(indent_first_indent <(print -r -- "${sample}"))"
        if [[ "${ctl}" != tab ]]; then
            test_fail "D5 control" "the in-memory first indent '${sample}' landed in '${ctl}', want tab"
            return
        fi
    done
    ctl="$(indent_first_indent <(print -r -- '    code'))"
    if [[ "${ctl}" != 'spaces:4' ]]; then
        test_fail "D5 control" "the in-memory first indent of four plain spaces landed in '${ctl}', want spaces:4"
        return
    fi
    local shebang
    for shebang in '#!/usr/bin/env zsh' '#!/bin/sh' '#!/bin/bash -e' '#!/usr/bin/env -S zsh -f' '#!/usr/bin/env -S bash'; do
        if ! is_shell_shebang "${shebang}"; then
            test_fail "D5 control" "the shell shebang '${shebang}' was NOT recognised"
            return
        fi
    done
    for shebang in '#!/usr/bin/fish' '#!/usr/bin/env python3' '# zsh' '#!/usr/bin/env -S fish'; do
        if is_shell_shebang "${shebang}"; then
            test_fail "D5 control" "the non-shell line '${shebang}' was recognised as a shell shebang"
            return
        fi
    done
    local listing
    if ! listing="$(git -C "${ROOT}" ls-files -z 2>/dev/null)"; then
        test_fail "D5" "git ls-files failed for ${ROOT}"
        return
    fi
    local -a tracked
    tracked=("${(@0)listing}")
    local f kind first
    local -i four=0 two=0 other=0 tab=0 scanned=0 percent=0 total=0
    for f in "${tracked[@]}"; do
        [[ -n "${f}" && -f "${ROOT}/${f}" && ! -L "${ROOT}/${f}" ]] || continue
        if [[ "${f}" != *.zsh ]]; then
            first=''
            IFS= read -r first < "${ROOT}/${f}" 2>/dev/null
            is_shell_shebang "${first}" || continue
        fi
        kind="$(indent_first_indent "${ROOT}/${f}")"
        case "${kind}" in
            spaces:4) four=$(( four + 1 )) ;;
            spaces:2) two=$(( two + 1 )) ;;
            spaces:*) other=$(( other + 1 )) ;;
            tab) tab=$(( tab + 1 )) ;;
        esac
        scanned=$(( scanned + 1 ))
    done
    total=$(( four + two + other + tab ))
    if (( total == 0 )); then
        test_fail "D5" "no tracked zsh scripts with an indented first line were found (scanned ${scanned})"
        return
    fi
    percent=$(( four * 100 / total ))
    if (( four * 100 >= D5_MIN_PERCENT * total )); then
        test_pass "D5 ${four} of ${total} space-indented shell scripts use a 4-space first indent (${percent} percent; counts: 4=${four}, 2=${two}, other=${other}, tab=${tab}; ${scanned} zsh files scanned)"
    else
        test_fail "D5" "only ${four} of ${total} (${percent} percent) shell scripts use a 4-space first indent; need at least ${D5_MIN_PERCENT} percent (counts: 4=${four}, 2=${two}, other=${other}, tab=${tab})"
    fi
}

test_d6() {
    test_start ".shfmt.json (JSON with a leading # comment) sets indent to 4; an in-memory indent 2 is flagged"
    local text problems control
    local -i ok=1
    if ! text="$(read_doc "${SHFMT_CONFIG}")"; then
        test_fail "D6" "${SHFMT_CONFIG} cannot be read"
        return
    fi
    problems="$(shfmt_problems "${text}")"
    if [[ -n "${problems}" ]]; then
        test_fail "D6" "${problems}"
        ok=0
    fi
    control=$'# VDE ARCHITECTURAL RECORD\n{\n  "indent": 2,\n  "binary-next-line": true\n}'
    problems="$(shfmt_problems "${control}")"
    if [[ "${problems}" != *'indent is 2, want 4'* ]]; then
        test_fail "D6 control" "the in-memory indent 2 was NOT flagged: ${problems}"
        ok=0
    fi
    local form
    for form in '  "indent": 2' '  "indent": 2,'; do
        problems="$(shfmt_problems "$(print -rl -- '{' "${form}" '}')")"
        if [[ "${problems}" != *'indent is 2, want 4'* ]]; then
            test_fail "D6 control" "the in-memory form '${form}' was NOT flagged: ${problems}"
            ok=0
        fi
    done
    for form in '  "indent": 4' '  "indent": 4,' '  "indent":    4   ,' '  "indent":4'; do
        problems="$(shfmt_problems "$(print -rl -- '{' "${form}" '}')")"
        if [[ -n "${problems}" ]]; then
            test_fail "D6 control" "the in-memory form '${form}' was flagged: ${problems}"
            ok=0
        fi
    done
    (( ok )) && test_pass "D6 ${SHFMT_CONFIG} indent is 4 (with or without a trailing comma); in-memory indent 2 forms are flagged"
}

test_d7() {
    test_start "D7 no tracked .gemini/ file states 2-space indent or 2 spaces (YAML and JSON lines excepted); controls checked"
    local listing f text got problems=''
    local -i ok=1 scanned=0
    local -a files
    if ! listing="$(git -C "${ROOT}" ls-files -- "${GEMINI_DIR}" 2>/dev/null)"; then
        test_fail "D7" "git ls-files failed for ${GEMINI_DIR}"
        return
    fi
    files=("${(@f)listing}")
    for f in "${files[@]}"; do
        [[ -n "${f}" && -f "${ROOT}/${f}" ]] || continue
        grep -Iq . "${ROOT}/${f}" || continue
        text="$(<"${ROOT}/${f}")"
        scanned=$(( scanned + 1 ))
        got="$(state_two_space_problems "${f}" "${text}")"
        if [[ -n "${got}" ]]; then
            problems+="${got}"$'\n'
        fi
    done
    if (( scanned == 0 )); then
        test_fail "D7" "no tracked text files under ${GEMINI_DIR} were read"
        ok=0
    elif [[ -n "${problems}" ]]; then
        test_fail "D7" "${problems%$'\n'}"
        ok=0
    fi

    got="$(state_two_space_problems "control" $'Style: 2-space indent')"
    if [[ "${got}" != *'states 2-space indent'* ]]; then
        test_fail "D7 control" "the in-memory line 'Style: 2-space indent' was NOT flagged"
        ok=0
    fi
    got="$(state_two_space_problems "control" $'YAML uses 2 spaces')"
    if [[ -n "${got}" ]]; then
        test_fail "D7 control" "the in-memory line 'YAML uses 2 spaces' was flagged: ${got}"
        ok=0
    fi
    (( ok )) && test_pass "D7 ${scanned} tracked text files under ${GEMINI_DIR} state no 2-space indent; controls checked"
}

test_d1
test_d2
test_d3
test_d4
test_d5
test_d6
test_d7

echo ""
echo "Results: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
exit $(( TESTS_FAILED > 0 ? 1 : 0 ))
