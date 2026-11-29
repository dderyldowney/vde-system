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
#       4 spaces for shell, and no line of that body says 2 spaces for shell. A line that says 2 spaces and also names
#       YAML or JSON is the exception and is allowed (the YAML section's own 2 spaces stays).
#   D2  docs/development/setup.md states 4 spaces for shell indentation and has no 2 spaces statement that is not
#       about YAML or JSON.
#   D3  .editorconfig: the section `[*.{sh,zsh}]` has indent_style = space and indent_size = 4; the sections
#       `[*.{yml,yaml}]` and `[*.json]` keep indent_size = 2. Sections are parsed properly: a section ends at the next
#       line that starts with [.
#   D4  negative controls on in-memory copies of the three real texts with the old 2-space shell rule: each copy is
#       flagged (the substitution is checked to have changed the text, so a control cannot pass vacuously); the YAML
#       section's 2 spaces is not flagged in a copy that has only that.
#   D5  sample: over the tracked *.zsh files under bin/, lib/, githooks/ and scripts/ that have an indented first line,
#       at least 90 percent have a first indent of exactly 4 spaces. Buckets: 4, 2, other widths and tab (a tab-led
#       first indent is a violation and is in the denominator). This is a tolerance, not the standard: until #777
#       step 2 conforms the rest, the 90 percent threshold is what the sample must reach.
#   D6  .shfmt.json (JSON with a leading # comment) sets `"indent": 4`; a negative control with an in-memory
#       `"indent": 2` is flagged.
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
typeset -r D5_MIN_PERCENT=90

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
        if [[ "${line}" == *'2 spaces'* && "${line}" != *YAML* && "${line}" != *JSON* ]]; then
            print -r -- "PROBLEM: ${STYLE_DOC} section states 2 spaces for shell: ${line}"
        fi
    done < <(print -r -- "$1")
    if (( ! seen_heading )); then
        print -r -- "PROBLEM: ${STYLE_DOC} has no section [${STYLE_HEADING}]"
    elif (( ! seen_four )); then
        print -r -- "PROBLEM: ${STYLE_DOC} section does not state 4 spaces for shell"
    fi
}

# indent_problems_setup TEXT: prints one PROBLEM line per 2-space statement not about YAML or JSON, and a problem
# when the document has no 4-space shell statement.
indent_problems_setup() {
    local line
    local -i seen_four=0
    while IFS= read -r line; do
        if [[ "${line}" == *'**Indentation**: 4 spaces'* ]]; then
            seen_four=1
        fi
        if [[ "${line}" == *'2 spaces'* && "${line}" != *YAML* && "${line}" != *JSON* ]]; then
            print -r -- "PROBLEM: ${SETUP_DOC} states 2 spaces for shell: ${line}"
        fi
    done < <(print -r -- "$1")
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

# indent_first_indent FILE: prints spaces:N for the first indented line when it starts with spaces (N is its leading
# space count), tab when it starts with a tab, or none when the file has no indented line.
indent_first_indent() {
    local line t
    local -i n
    while IFS= read -r line || [[ -n "${line}" ]]; do
        case "${line}" in
            ' '*)
                t="${line}"
                n=0
                while [[ "${t}" == ' '* ]]; do
                    t="${t# }"
                    n=$(( n + 1 ))
                done
                print -r -- "spaces:${n}"
                return 0
                ;;
            $'\t'*)
                print -r -- tab
                return 0
                ;;
        esac
    done < "$1"
    print -r -- none
}

# shfmt_problems TEXT: prints one PROBLEM line per `"indent": N,` that is not 4, a problem when the JSON body does not
# open with {, and a problem when there is no indent key. Leading # comment lines are skipped, so the file may open
# with its comment.
shfmt_problems() {
    local line
    local -i seen=0 body=0
    while IFS= read -r line; do
        [[ "${line}" == '#'* ]] && continue
        if (( ! body )); then
            body=1
            [[ "${line}" == '{' ]] || print -r -- "PROBLEM: ${SHFMT_CONFIG} JSON body does not open with {"
        fi
        if [[ "${line}" =~ '"indent": *([0-9]+),' ]]; then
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
    test_start "D2 docs/development/setup.md states 4 spaces for shell, no 2-space shell statement"
    local text
    if ! text="$(read_doc "${SETUP_DOC}")"; then
        test_fail "D2" "${SETUP_DOC} cannot be read"
        return
    fi
    report "D2" "$(indent_problems_setup "${text}")"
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
        if [[ -z "${problems}" ]]; then
            test_fail "D4 setup copy" "the old 2-space shell rule was NOT flagged"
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

    (( ok )) && test_pass "D4 controls: each old-rule copy flagged, YAML 2 spaces not flagged"
}

test_d5() {
    test_start "D5 at least 90 percent of the tracked space-indented zsh scripts in bin/, lib/, githooks/ and scripts/ have a 4-space first indent; until #777 step 2 conforms the rest this is a tolerance, not the standard"
    local listing
    if ! listing="$(git -C "${ROOT}" ls-files -- bin lib githooks scripts 2>/dev/null)"; then
        test_fail "D5" "git ls-files failed for ${ROOT}"
        return
    fi
    local -a tracked
    tracked=("${(@f)listing}")
    local f kind
    local -i four=0 two=0 other=0 tab=0 scanned=0 percent=0 total=0
    for f in "${tracked[@]}"; do
        [[ "${f}" == *.zsh ]] || continue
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
        test_pass "D5 ${four} of ${total} space-indented zsh scripts use a 4-space first indent (${percent} percent; counts: 4=${four}, 2=${two}, other=${other}, tab=${tab}; ${scanned} zsh files scanned)"
    else
        test_fail "D5" "only ${four} of ${total} (${percent} percent) zsh scripts use a 4-space first indent; need at least ${D5_MIN_PERCENT} percent (counts: 4=${four}, 2=${two}, other=${other}, tab=${tab})"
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
    (( ok )) && test_pass "D6 ${SHFMT_CONFIG} indent is 4; the in-memory indent 2 control is flagged"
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
