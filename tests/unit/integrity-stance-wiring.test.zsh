#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Wiring test for the test-infrastructure integrity stance: docs/governance/test-infrastructure-integrity.md
# is ONE table of ten rules. Each row names the files that enforce or state the rule and the tests that pin it; every
# named path must exist, every pinned path must be a unit suite or a feature, and both entry points of the
# testing policy must link to the document.
#
# Cases:
#   I1  the document exists, carries the @forge header marker, and is tracked (or new to git status)
#   I2  the table header is exactly `| Rule | Enforced or stated by | Pinned by |`; the table has exactly ten
#       data rows; each data row has exactly three cells (counted against the header, so extra or missing cells fail);
#       each has a Rule cell and backticked paths in the Enforced or stated by and Pinned by cells; every path exists;
#       every pinned path is a tests/unit suite or a tests/features feature; the Markdown separator row is the only row
#       skipped (a data row that merely contains --- is validated)
#   I3  every unit suite named in a Pinned by cell is a .test.zsh file in tests/unit and exists
#   I4  docs/development/testing.md and .gemini/RULES/testing.md link to the document by relative path
#   I5  the document uses no mythos word (Signet, Chronicle, Strike, Armorer, Mandalorian, Creed), no capitalised
#       Sovereign or Armor word, and no lower-case armor word, outside backticked spans (case-sensitive whole words:
#       `tests/run-sovereign-tests.zsh` and `bin/armor-thing` are not flagged; the mythos words are checked outside
#       backticked spans too, so `docs/creed.md` is not flagged but the prose word Creed is), and no @ agent handle:
#       the exact header marker text is removed from its line first, so a handle on the marker line is still a handle
#   I6  docs/development/testing.md states the Proof of Life sentence; the document's rule 4 row (the 4th data row)
#       mentions the Proof of Life
#   I7  negative controls: the checker flags a COPY of the table with a path that does not exist, and a copy with a
#       row that has no Pinned by cell
#   I8  the document has the section `## Where documents overlap` and the whole section (up to the next `## ` heading)
#       holds exactly ONE table, whose header is exactly `| Topic | Source of truth | Also stated in |` (a second table
#       in the section, or any table with another header, fails); every data row has exactly three cells; at least 4
#       data rows; each row has exactly one source-of-truth path (cell 2) and at least one also-stated-in path (cell 3);
#       cells 2 and 3 hold only comma-separated backticked paths; every path exists as a file; no source of truth is also
#       listed in its own also-stated-in cell; the topics Security procedure, agent may do, Testing policy and integrity
#       rules are present. Negative controls on in-memory copies of a clean sample table: a missing path, an empty
#       also-stated-in cell, a source of truth repeated in its own also-stated-in cell, a table missing the Testing policy
#       topic, a second table, an extra cell, a missing cell, and a data row holding --- with a missing path are each flagged.
#
# Read-only: it inspects files with grep, test and zsh string handling and never writes anywhere.
# It polls, bounded to 120 s with zselect (never sleep), for the document to appear. A missing file is a FAIL
# with a message, never a crash. The section check (I8) is a FAIL with a message while the section is absent; the
# negative controls run on the sample table and do not depend on the document.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

typeset -r INTEGRITY_DOC='docs/governance/test-infrastructure-integrity.md'
typeset -r INTEGRITY_MARKER='@forge (Governance Sentinel)'
typeset -r INTEGRITY_HEADER='| Rule | Enforced or stated by | Pinned by |'
typeset -r INTEGRITY_ROWS=10
typeset -r INTEGRITY_LINK_DEV='](../governance/test-infrastructure-integrity.md)'
typeset -r INTEGRITY_LINK_RULE='](../../docs/governance/test-infrastructure-integrity.md)'
typeset -r TESTING_DOC='docs/development/testing.md'
typeset -r TESTING_RULE='.gemini/RULES/testing.md'
typeset -r MYTHOS_RE='Signet|Chronicle|Strike|Armorer|Mandalorian|Creed'
typeset -r SOVEREIGN_WORD='Sovereign'
typeset -r ARMOR_RE='Armor|armor'
typeset -r PROOF_SENTENCE='The Proof of Life is never rerun, never quarantined and never reported FLAKY'
typeset -r OVERLAP_HEADING='## Where documents overlap'
typeset -r OVERLAP_HEADER='| Topic | Source of truth | Also stated in |'
typeset -r OVERLAP_MIN_ROWS=4
typeset -ra OVERLAP_TOPICS=('Security procedure' 'agent may do' 'Testing policy' 'integrity rules')
typeset -ra OVERLAP_SAMPLE_ROWS=(
    '| Security procedure | `docs/governance/security-process.md` | `.gemini/RULES/security.md`, `.gemini/RULES/security-preamble.md` |'
    '| What an agent may do with a security finding | `.gemini/RULES/security.md` | `.gemini/RULES/security-preamble.md`, `CLAUDE.md` |'
    '| Testing policy | `docs/development/testing.md` | `.gemini/RULES/testing.md` |'
    '| Test infrastructure integrity rules | `docs/governance/test-infrastructure-integrity.md` | `.gemini/RULES/testing.md`, `docs/development/testing.md` |'
)

# has FILE FIXED-STRING: 0 if FILE (relative to the root) contains the fixed string.
has() { grep -qF -- "$2" "${VDE_ROOT_DIR}/$1" 2>/dev/null; }
# expect_has LABEL FILE FIXED-STRING
expect_has() {
    if has "$2" "$3"; then test_pass "$1"; else test_fail "$1" "$2 does not contain [$3]"; fi
}
# integrity_trim TEXT: strips the spaces around TEXT.
integrity_trim() {
    setopt localoptions extendedglob
    local t="$1"
    t="${t##[[:space:]]#}"
    t="${t%%[[:space:]]#}"
    print -r -- "${t}"
}
# integrity_cell_paths CELL: one backticked path per line of a table cell (nothing else is a path).
integrity_cell_paths() {
    print -r -- "$1" | grep -oE '`[^`]+`' | tr -d '`'
}
# integrity_cell_residue CELL: what is left of a cell once its backticked spans, commas and spaces are removed.
# Empty for a cell that holds only comma-separated backticked paths.
integrity_cell_residue() {
    setopt localoptions extendedglob
    local r="$1"
    r="${r//\`[^\`]#\`/}"
    r="${r//[[:space:],]/}"
    print -r -- "${r}"
}
# sovereign_hits: reads text on stdin and prints LINE:Sovereign for each capitalised whole word Sovereign outside
# backticked spans. Case-sensitive (grep -F without -i), so lowercase sovereign inside a path is never a hit.
sovereign_hits() {
    sed -E 's/`[^`]*`//g' | grep -nowF -- "${SOVEREIGN_WORD}"
}
# armor_hits: reads text on stdin and prints LINE:WORD for each whole word Armor or armor (case-sensitive: no -i)
# outside backticked spans, so a path such as `bin/armor-thing` is never a hit.
armor_hits() {
    sed -E 's/`[^`]*`//g' | grep -nowE -- "${ARMOR_RE}"
}
# mythos_hits: reads text on stdin and prints each mythos word (case-insensitive whole word) found outside backticked
# spans, so a permitted path such as `docs/creed.md` is never a hit while the prose word Creed is.
mythos_hits() {
    sed -E 's/`[^`]*`//g' | grep -oiwE -- "${MYTHOS_RE}"
}
# handle_count: reads text on stdin and prints how many lines hold an @ once the exact header marker text is removed from
# each line, so an agent handle on the marker line is still counted.
handle_count() {
    local line
    local -i n=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        line="${line//"${INTEGRITY_MARKER}"/}"
        [[ "${line}" == *'@'* ]] && (( ++n ))
    done
    print -r -- "${n}"
}
# integrity_is_separator LINE: 0 only for the exact Markdown separator row, every cell of which is made only of dashes and
# colons (spaces allowed). A data row that merely contains --- is not a separator, so it is validated.
integrity_is_separator() {
    local inner="$1" c t
    local -a cells
    [[ "$1" == '|'* ]] || return 1
    inner="${inner#|}"
    inner="${inner%|}"
    cells=("${(@s:|:)inner}")
    (( ${#cells[@]} )) || return 1
    for c in "${cells[@]}"; do
        t="${c//[[:space:]]/}"
        [[ "${t}" == *-* && -z "${t//[-:]/}" ]] || return 1
    done
    return 0
}
# integrity_cell_count ROW: the total number of cells in a pipe-delimited row (its pipes minus one).
integrity_cell_count() {
    local p="${1//[^|]/}"
    print -r -- $(( ${#p} - 1 ))
}
# integrity_rows: reads a document on stdin and prints each data row of the Rule | Enforced or stated by | Pinned by table
# (the header row and the Markdown separator row are skipped; the table ends at the first non-table line after its rows).
integrity_rows() {
    local line
    local -i on=0 started=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if (( ! on )); then
            [[ "${line}" == "${INTEGRITY_HEADER}" ]] && on=1
            continue
        fi
        if [[ "${line}" != '|'* ]]; then
            (( started )) && break
            continue
        fi
        integrity_is_separator "${line}" && continue
        started=1
        print -r -- "${line}"
    done
}
# integrity_table_of FILE: the data rows of the table in FILE (relative to the root); nothing if FILE is absent.
integrity_table_of() {
    local f="${VDE_ROOT_DIR}/$1"
    [[ -f "${f}" ]] || return 0
    integrity_rows < "${f}"
}
# integrity_row_problems ROW: one problem per line for one table row. Lines start with [I2] or [I3] so a caller
# can select the case that a problem belongs to.
integrity_row_problems() {
    local row="$1" rule label cell p resid
    local -i want got
    local -a cells pl
    cells=("${(@s:|:)row}")
    rule="$(integrity_trim "${cells[2]:-}")"
    [[ -n "${rule}" ]] || print -r -- "[I2] a row has an empty Rule cell: ${row}"
    want="$(integrity_cell_count "${INTEGRITY_HEADER}")"
    got="$(integrity_cell_count "${row}")"
    if (( got != want )); then
        print -r -- "[I2] row [${rule:-?}] has ${got} cells, not ${want} (the table header has ${want})"
    fi
    for label in 'Enforced or stated by' 'Pinned by'; do
        if [[ "${label}" == 'Enforced or stated by' ]]; then
            cell="${cells[3]:-}"
        else
            cell="${cells[4]:-}"
        fi
        pl=("${(@f)$(integrity_cell_paths "${cell}")}")
        pl=("${(@)pl:#}")
        if (( ${#pl[@]} == 0 )); then
            print -r -- "[I2] row [${rule:-?}] has no backticked path in the ${label} cell"
            continue
        fi
        resid="$(integrity_cell_residue "${cell}")"
        if [[ -n "${resid}" ]]; then
            print -r -- "[I2] row [${rule}] ${label} cell holds more than comma-separated backticked paths: [${resid}]"
        fi
        for p in "${pl[@]}"; do
            [[ -f "${VDE_ROOT_DIR}/${p}" ]] || print -r -- "[I2] row [${rule}] ${label} path does not exist: ${p}"
            [[ "${label}" == 'Pinned by' ]] || continue
            if [[ "${p:h}" == tests/unit ]]; then
                if [[ "${p:t}" != *.test.zsh ]]; then
                    print -r -- "[I3] row [${rule}] names [${p}] as a unit suite, but it does not end .test.zsh"
                elif [[ ! -f "${VDE_ROOT_DIR}/${p}" ]]; then
                    print -r -- "[I3] row [${rule}] names unit suite [${p}] that does not exist"
                fi
            elif [[ "${p}" != tests/features/*.feature ]]; then
                print -r -- "[I2] row [${rule}] pinned path is neither a tests/unit suite nor a tests/features feature: ${p}"
            fi
        done
    done
}
# integrity_problems TEXT: the problems of a table given as TEXT (one row per line): the row count, then each row.
integrity_problems() {
    local text="$1" row
    local -a rows
    rows=("${(@f)text}")
    rows=("${(@)rows:#}")
    if (( ${#rows[@]} != INTEGRITY_ROWS )); then
        print -r -- "[I2] the table has ${#rows[@]} data rows, not ${INTEGRITY_ROWS}"
    fi
    for row in "${rows[@]}"; do
        integrity_row_problems "${row}"
    done
}
# integrity_pinned_units TEXT: every tests/unit path named in the Pinned by cells of the table TEXT, one per line.
integrity_pinned_units() {
    local text="$1" row
    local -a rows cells
    rows=("${(@f)text}")
    rows=("${(@)rows:#}")
    for row in "${rows[@]}"; do
        cells=("${(@s:|:)row}")
        integrity_cell_paths "${cells[4]:-}"
    done | grep -E '^tests/unit/'
}
# overlap_block: reads a document on stdin and prints EVERY table line of the whole OVERLAP_HEADING section (everything up
# to the next ## heading). A blank line is printed before each table after the first, so a second table stays visible
# as a second table. Prints nothing when the heading is absent.
overlap_block() {
    local line
    local -i on=0 inblock=0 ntables=0
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if (( ! on )); then
            [[ "${line}" == "${OVERLAP_HEADING}" ]] && on=1
            continue
        fi
        [[ "${line}" == '## '* ]] && break
        if [[ "${line}" == '|'* ]]; then
            if (( ! inblock )); then
                (( ntables )) && print ''
                (( ++ntables ))
            fi
            inblock=1
            print -r -- "${line}"
        else
            inblock=0
        fi
    done
}
# overlap_table_of FILE: the section table of FILE (relative to the root); nothing if FILE is absent.
overlap_table_of() {
    local f="${VDE_ROOT_DIR}/$1"
    [[ -f "${f}" ]] || return 0
    overlap_block < "${f}"
}
# overlap_table_text ROW...: the table text (header, separator, rows), one line each, in the shape overlap_block prints.
overlap_table_text() {
    local row
    print -r -- "${OVERLAP_HEADER}"
    print -r -- '|---|---|---|'
    for row in "$@"; do
        print -r -- "${row}"
    done
}
# overlap_row_problems ROW: one problem per line for one row of the section table. Lines start with [I8].
overlap_row_problems() {
    local row="$1" topic src also p resid
    local -i want got
    local -a cells sp ap
    cells=("${(@s:|:)row}")
    topic="$(integrity_trim "${cells[2]:-}")"
    src="${cells[3]:-}"
    also="${cells[4]:-}"
    [[ -n "${topic}" ]] || print -r -- "[I8] a row has an empty Topic cell: ${row}"
    want="$(integrity_cell_count "${OVERLAP_HEADER}")"
    got="$(integrity_cell_count "${row}")"
    if (( got != want )); then
        print -r -- "[I8] row [${topic:-?}] has ${got} cells, not ${want} (the table header has ${want})"
    fi
    sp=("${(@f)$(integrity_cell_paths "${src}")}")
    sp=("${(@)sp:#}")
    ap=("${(@f)$(integrity_cell_paths "${also}")}")
    ap=("${(@)ap:#}")
    if (( ${#sp[@]} != 1 )); then
        print -r -- "[I8] row [${topic}] must name exactly one source-of-truth path, not ${#sp[@]}"
    fi
    if (( ${#ap[@]} == 0 )); then
        print -r -- "[I8] row [${topic}] has no also-stated-in path"
    fi
    resid="$(integrity_cell_residue "${src}")"
    if [[ -n "${resid}" ]]; then
        print -r -- "[I8] row [${topic}] source-of-truth cell holds more than comma-separated backticked paths: [${resid}]"
    fi
    resid="$(integrity_cell_residue "${also}")"
    if [[ -n "${resid}" ]]; then
        print -r -- "[I8] row [${topic}] also-stated-in cell holds more than comma-separated backticked paths: [${resid}]"
    fi
    for p in "${sp[@]}" "${ap[@]}"; do
        [[ -f "${VDE_ROOT_DIR}/${p}" ]] || print -r -- "[I8] row [${topic}] path does not exist: ${p}"
    done
    for p in "${sp[@]}"; do
        if (( ${ap[(Ie)${p}]} )); then
            print -r -- "[I8] row [${topic}] lists its source of truth [${p}] in its also-stated-in cell"
        fi
    done
}
# overlap_problems TEXT: the problems of the section TEXT (as overlap_block prints it: its tables, blank-line separated), one
# per line, each [I8]. It counts the tables (exactly one), checks every table header, skips only the separator row of each
# table, then checks each data row (cell count, paths, topics).
overlap_problems() {
    local text="$1" row t line h
    local -i found ntables=0 intable=0
    local -a lines rows headers cells
    lines=("${(@f)text}")
    for line in "${lines[@]}"; do
        if [[ "${line}" != '|'* ]]; then
            intable=0
            continue
        fi
        if (( ! intable )); then
            intable=1
            (( ++ntables ))
            headers+=("${line}")
            continue
        fi
        integrity_is_separator "${line}" && continue
        rows+=("${line}")
    done
    if (( ntables != 1 )); then
        print -r -- "[I8] the section has ${ntables} tables, not 1"
    fi
    for h in "${headers[@]}"; do
        [[ "${h}" == "${OVERLAP_HEADER}" ]] || print -r -- "[I8] a section table header is not exactly [${OVERLAP_HEADER}]: [${h}]"
    done
    if (( ${#rows[@]} < OVERLAP_MIN_ROWS )); then
        print -r -- "[I8] the table has ${#rows[@]} data rows, fewer than ${OVERLAP_MIN_ROWS}"
    fi
    for row in "${rows[@]}"; do
        overlap_row_problems "${row}"
    done
    for t in "${OVERLAP_TOPICS[@]}"; do
        found=0
        for row in "${rows[@]}"; do
            cells=("${(@s:|:)row}")
            [[ "$(integrity_trim "${cells[2]:-}")" == *"${t}"* ]] && found=1
        done
        (( found )) || print -r -- "[I8] the table has no row for the topic [${t}]"
    done
}
# overlap_text_control LABEL NEEDLE TEXT: passes when the checker flags the section TEXT with a problem that contains NEEDLE.
overlap_text_control() {
    local label="$1" needle="$2" text="$3" probs
    probs="$(overlap_problems "${text}")"
    if [[ "${probs}" == *"${needle}"* ]]; then
        test_pass "negative control: ${label}"
    else
        test_fail "negative control: ${label}" "the checker did not flag it: ${probs//$'\n'/; }"
    fi
}
# overlap_control LABEL NEEDLE ROW...: passes when the checker flags the table built from ROW... with a problem that
# contains NEEDLE.
overlap_control() {
    local label="$1" needle="$2"
    shift 2
    overlap_text_control "${label}" "${needle}" "$(overlap_table_text "$@")"
}

# await_doc: polls, bounded to 120 one-second waits, until the document exists and is non-empty. Uses zselect
# (never sleep). Returns quietly when the document is already there.
await_doc() {
    local -i waited=0
    [[ -s "${VDE_ROOT_DIR}/${INTEGRITY_DOC}" ]] && return 0
    print -n -P "${YELLOW}[WAIT]${RESET} "; print -r -- "${INTEGRITY_DOC} is not there yet; polling for up to 120 s"
    if ! zmodload zsh/zselect 2>/dev/null; then
        echo "[WAIT] zsh/zselect is not available; no polling"
        return 0
    fi
    while [[ ! -s "${VDE_ROOT_DIR}/${INTEGRITY_DOC}" ]] && (( waited < 120 )); do
        zselect -t 100
        waited+=1
    done
}

test_i1() {
    test_start "I1: ${INTEGRITY_DOC} exists, carries the @forge header marker, and is tracked (or new to git status)"
    local f="${VDE_ROOT_DIR}/${INTEGRITY_DOC}" st
    if [[ ! -s "${f}" ]]; then
        test_fail "${INTEGRITY_DOC} exists and is non-empty" "missing or empty"
        return
    fi
    test_pass "${INTEGRITY_DOC} exists and is non-empty"
    if head -n 5 -- "${f}" | grep -qF -- "${INTEGRITY_MARKER}"; then
        test_pass "${INTEGRITY_DOC} carries the header marker [${INTEGRITY_MARKER}] in its first five lines"
    else
        test_fail "${INTEGRITY_DOC} carries the header marker [${INTEGRITY_MARKER}]" "absent from its first five lines"
    fi
    if git -C "${VDE_ROOT_DIR}" ls-files --error-unmatch -- "${INTEGRITY_DOC}" >/dev/null 2>&1; then
        test_pass "${INTEGRITY_DOC} is tracked"
    else
        st="$(git -C "${VDE_ROOT_DIR}" status --porcelain -- "${INTEGRITY_DOC}" 2>/dev/null)"
        if [[ "${st}" == '??'* || "${st}" == 'A'* ]]; then
            test_pass "${INTEGRITY_DOC} is new to git (status [${st%% *}]), not yet committed"
        else
            test_fail "${INTEGRITY_DOC} is tracked or new to git" "git status is [${st:-<no status>}]"
        fi
    fi
}

test_i2() {
    test_start "I2: the table header is exactly [${INTEGRITY_HEADER}]; the table has ${INTEGRITY_ROWS} data rows; each has a Rule cell and backticked paths in the Enforced or stated by and Pinned by cells; every path exists; every pinned path is a tests/unit suite or a tests/features feature"
    local probs
    if [[ ! -s "${VDE_ROOT_DIR}/${INTEGRITY_DOC}" ]]; then
        test_fail "${INTEGRITY_DOC} has the table" "document missing or empty"
        return
    fi
    if grep -qxF -- "${INTEGRITY_HEADER}" "${VDE_ROOT_DIR}/${INTEGRITY_DOC}"; then
        test_pass "${INTEGRITY_DOC} has the table header [${INTEGRITY_HEADER}]"
    else
        test_fail "${INTEGRITY_DOC} has the table header [${INTEGRITY_HEADER}]" "the header line is absent; the table header must read exactly [${INTEGRITY_HEADER}]"
        return
    fi
    probs="$(integrity_problems "$(integrity_table_of "${INTEGRITY_DOC}")")"
    probs="$(print -r -- "${probs}" | grep -F '[I2]')"
    if [[ -z "${probs}" ]]; then
        test_pass "the table has ${INTEGRITY_ROWS} rows and every row passes the I2 checks"
    else
        test_fail "the table has ${INTEGRITY_ROWS} rows and every row passes the I2 checks" "${probs//$'\n'/; }"
    fi
}

test_i3() {
    test_start "I3: every unit suite named in a Pinned by cell is a .test.zsh file in tests/unit that exists, and at least one is named"
    local probs units
    local -a uarr
    if [[ ! -s "${VDE_ROOT_DIR}/${INTEGRITY_DOC}" ]]; then
        test_fail "${INTEGRITY_DOC} names unit suites" "document missing or empty"
        return
    fi
    units="$(integrity_pinned_units "$(integrity_table_of "${INTEGRITY_DOC}")")"
    uarr=("${(@f)units}")
    uarr=("${(@)uarr:#}")
    if (( ${#uarr[@]} == 0 )); then
        test_fail "at least one unit suite is named in a Pinned by cell" "no tests/unit path found"
        return
    fi
    probs="$(integrity_problems "$(integrity_table_of "${INTEGRITY_DOC}")")"
    probs="$(print -r -- "${probs}" | grep -F '[I3]')"
    if [[ -z "${probs}" ]]; then
        test_pass "all ${#uarr[@]} unit suites named in Pinned by cells are real .test.zsh suites in tests/unit"
    else
        test_fail "every unit suite named in a Pinned by cell is a real .test.zsh suite" "${probs//$'\n'/; }"
    fi
}

test_i4() {
    test_start "I4: ${TESTING_DOC} and ${TESTING_RULE} link to ${INTEGRITY_DOC} by relative path"
    expect_has "${TESTING_DOC} links to ${INTEGRITY_DOC}" "${TESTING_DOC}" "${INTEGRITY_LINK_DEV}"
    expect_has "${TESTING_RULE} links to ${INTEGRITY_DOC}" "${TESTING_RULE}" "${INTEGRITY_LINK_RULE}"
}

test_i5() {
    test_start "I5: ${INTEGRITY_DOC} uses no mythos word (Signet, Chronicle, Strike, Armorer, Mandalorian, Creed), no capitalised Sovereign or Armor word, and no lower-case armor word (case-sensitive, whole words, outside backticks), and no @ agent handle"
    local f="${VDE_ROOT_DIR}/${INTEGRITY_DOC}" words handles hits ahits alines lines line
    if [[ ! -s "${f}" ]]; then
        test_fail "${INTEGRITY_DOC} is checked for mythos words" "document missing or empty"
        return
    fi
    words="$(mythos_hits < "${f}" | sort -u | tr '\n' ' ')"
    hits="$(sovereign_hits < "${f}")"
    ahits="$(armor_hits < "${f}")"
    if [[ -z "${words}" && -z "${hits}" && -z "${ahits}" ]]; then
        test_pass "${INTEGRITY_DOC} uses no mythos word"
    else
        if [[ -n "${hits}" ]]; then
            lines="${hits//:${SOVEREIGN_WORD}/}"
            words="${words}${SOVEREIGN_WORD} on line(s) ${lines//$'\n'/, }"
        fi
        if [[ -n "${ahits}" ]]; then
            alines="${(j:, :)${(@)${(@f)ahits}%%:*}}"
            words="${words}${words:+; }Armor/armor on line(s) ${alines}"
        fi
        test_fail "${INTEGRITY_DOC} uses no mythos word" "found [${words}]"
    fi
    # Negative controls: a COPY of a line with the Sovereign word in prose is flagged; a COPY of a line whose only
    # Sovereign-like text is inside a backticked path is not.
    line="the Sovereign test runner is named in prose"
    if [[ -n "$(print -r -- "${line}" | sovereign_hits)" ]]; then
        test_pass "negative control: a copy of [the Sovereign test runner] is flagged"
    else
        test_fail "negative control: a copy of [the Sovereign test runner] is flagged" "the checker let it through"
    fi
    line='Run `tests/run-sovereign-tests.zsh` for the unit suite.'
    if [[ -z "$(print -r -- "${line}" | sovereign_hits)" ]]; then
        test_pass "negative control: a copy with \`tests/run-sovereign-tests.zsh\` is not flagged"
    else
        test_fail "negative control: a copy with \`tests/run-sovereign-tests.zsh\` is not flagged" "the checker flagged a backticked path"
    fi
    # Armor controls: a lower-case armor in prose and a capitalised Armor in prose are flagged; a backticked path
    # holding armor is not.
    line='a cheaper stand-in would prove less about the armor'
    if [[ -n "$(print -r -- "${line}" | armor_hits)" ]]; then
        test_pass "negative control: a copy of [proves less about the armor] is flagged"
    else
        test_fail "negative control: a copy of [proves less about the armor] is flagged" "the checker let it through"
    fi
    line='the Armor project is the student environment'
    if [[ -n "$(print -r -- "${line}" | armor_hits)" ]]; then
        test_pass "negative control: a copy of [the Armor project] is flagged"
    else
        test_fail "negative control: a copy of [the Armor project] is flagged" "the checker let it through"
    fi
    line='Run `bin/armor-thing` to check the setup.'
    if [[ -z "$(print -r -- "${line}" | armor_hits)" ]]; then
        test_pass "negative control: a copy with \`bin/armor-thing\` is not flagged"
    else
        test_fail "negative control: a copy with \`bin/armor-thing\` is not flagged" "the checker flagged a backticked path"
    fi
    # Mythos controls: prose that uses a mythos word is flagged; the same word inside a backticked path is not.
    line='the Creed governs this work'
    if [[ -n "$(print -r -- "${line}" | mythos_hits)" ]]; then
        test_pass "negative control: a copy of [the Creed governs this work] is flagged"
    else
        test_fail "negative control: a copy of [the Creed governs this work] is flagged" "the checker let it through"
    fi
    line='see `docs/creed.md` for the rule'
    if [[ -z "$(print -r -- "${line}" | mythos_hits)" ]]; then
        test_pass "negative control: a copy with \`docs/creed.md\` is not flagged"
    else
        test_fail "negative control: a copy with \`docs/creed.md\` is not flagged" "the checker flagged a backticked path"
    fi
    # The header marker is the one @ text allowed; a handle on the marker line, or on any other line, is an agent handle.
    handles="$(handle_count < "${f}")"
    if (( handles == 0 )); then
        test_pass "${INTEGRITY_DOC} has no @ agent handle (other than the header marker)"
    else
        test_fail "${INTEGRITY_DOC} has no @ agent handle" "${handles} line(s) hold an @"
    fi
    line='<!-- @forge (Governance Sentinel) --> @someone'
    if [[ "$(print -r -- "${line}" | handle_count)" == 1 ]]; then
        test_pass "negative control: a copy of [<!-- @forge (Governance Sentinel) --> @someone] is flagged"
    else
        test_fail "negative control: a copy of [<!-- @forge (Governance Sentinel) --> @someone] is flagged" "the checker let it through"
    fi
    line='<!-- @forge (Governance Sentinel) -->'
    if [[ "$(print -r -- "${line}" | handle_count)" == 0 ]]; then
        test_pass "negative control: a copy of the bare header marker is not flagged"
    else
        test_fail "negative control: a copy of the bare header marker is not flagged" "the checker flagged the marker"
    fi
}

test_i6() {
    test_start "I6: ${TESTING_DOC} states the Proof of Life sentence, and the rule 4 row (the 4th data row) of ${INTEGRITY_DOC} mentions the Proof of Life"
    local -a rows
    local row4
    expect_has "${TESTING_DOC} states the Proof of Life sentence" "${TESTING_DOC}" "${PROOF_SENTENCE}"
    rows=("${(@f)"$(integrity_table_of "${INTEGRITY_DOC}")"}")
    row4="${rows[4]:-}"
    if [[ -z "${row4}" ]]; then
        test_fail "the rule 4 row of ${INTEGRITY_DOC} mentions the Proof of Life" "no 4th data row"
    elif [[ "${(L)row4}" == *'proof of life'* ]]; then
        test_pass "the rule 4 row of ${INTEGRITY_DOC} mentions the Proof of Life"
    else
        test_fail "the rule 4 row of ${INTEGRITY_DOC} mentions the Proof of Life" "row 4 is [${row4}]"
    fi
}

test_i7() {
    test_start "I7: negative controls: a COPY of the table with a path that does not exist, and a COPY with a row that has no Pinned by cell, are flagged by the checker"
    local real bad_path bad_cell probs
    real="$(integrity_table_of "${INTEGRITY_DOC}")"
    if [[ -z "${real}" ]]; then
        test_fail "a copy of the table can be made" "no table in ${INTEGRITY_DOC}"
        return
    fi
    bad_path="${real}"$'\n'"| Negative control | \`scripts/no-such-file-zz.zsh\` | \`tests/unit/integrity-stance-wiring.test.zsh\` |"
    probs="$(integrity_problems "${bad_path}")"
    if [[ "${probs}" == *'path does not exist: scripts/no-such-file-zz.zsh'* ]]; then
        test_pass "the checker flags a copy whose row names a path that does not exist"
    else
        test_fail "the checker flags a copy whose row names a path that does not exist" "no problem reported for the missing path"
    fi
    bad_cell="${real}"$'\n'"| Negative control | \`bin/vde-check-tetrad.zsh\` |"
    probs="$(integrity_problems "${bad_cell}")"
    if [[ "${probs}" == *'has no backticked path in the Pinned by cell'* ]]; then
        test_pass "the checker flags a copy whose row has no Pinned by cell"
    else
        test_fail "the checker flags a copy whose row has no Pinned by cell" "no problem reported for the missing cell"
    fi
    bad_cell="${real}"$'\n'"| Negative control | \`bin/vde-check-tetrad.zsh\` | \`tests/unit/integrity-stance-wiring.test.zsh\` | extra |"
    probs="$(integrity_problems "${bad_cell}")"
    if [[ "${probs}" == *'has 4 cells, not 3'* ]]; then
        test_pass "the checker flags a copy whose row has an extra cell"
    else
        test_fail "the checker flags a copy whose row has an extra cell" "no problem reported for the extra cell"
    fi
    # A data row that merely contains --- is validated, not skipped: its missing path must be reported.
    local dash_doc
    dash_doc="${INTEGRITY_HEADER}"$'\n''|---|---|---|'$'\n''| Dash --- rule | `scripts/no-such-file-zz.zsh` | `tests/unit/integrity-stance-wiring.test.zsh` |'
    probs="$(integrity_problems "$(print -r -- "${dash_doc}" | integrity_rows)")"
    if [[ "${probs}" == *'path does not exist: scripts/no-such-file-zz.zsh'* ]]; then
        test_pass "the checker flags a copy whose data row holds --- and names a path that does not exist"
    else
        test_fail "the checker flags a copy whose data row holds --- and names a path that does not exist" "the row was skipped"
    fi
}

test_i8() {
    test_start "I8: ${INTEGRITY_DOC} has the section [${OVERLAP_HEADING}] with the table header [${OVERLAP_HEADER}], at least ${OVERLAP_MIN_ROWS} data rows, one source-of-truth path and at least one also-stated-in path per row, every path existing, no source of truth repeated in its own also-stated-in cell, and the topics Security procedure, agent may do, Testing policy and integrity rules; negative controls on copies"
    local f="${VDE_ROOT_DIR}/${INTEGRITY_DOC}" block probs first
    local -a srows
    if [[ -s "${f}" ]] && grep -qxF -- "${OVERLAP_HEADING}" "${f}"; then
        test_pass "${INTEGRITY_DOC} has the section [${OVERLAP_HEADING}]"
        block="$(overlap_table_of "${INTEGRITY_DOC}")"
        first="${block%%$'\n'*}"
        if [[ -z "${block}" ]]; then
            test_fail "the section [${OVERLAP_HEADING}] has a table" "no table under the heading"
        elif [[ "${first}" == "${OVERLAP_HEADER}" ]]; then
            test_pass "the section table header is exactly [${OVERLAP_HEADER}]"
        else
            test_fail "the section table header is exactly [${OVERLAP_HEADER}]" "the first table line is [${first}]"
        fi
        if [[ -n "${block}" ]]; then
            probs="$(overlap_problems "${block}")"
            if [[ -z "${probs}" ]]; then
                test_pass "the section table has at least ${OVERLAP_MIN_ROWS} rows, every row passes the I8 checks, and the four topics are present"
            else
                test_fail "the section table has at least ${OVERLAP_MIN_ROWS} rows, every row passes the I8 checks, and the four topics are present" "${probs//$'\n'/; }"
            fi
        fi
    else
        test_fail "${INTEGRITY_DOC} has the section [${OVERLAP_HEADING}]" "the heading is absent; the document has no such section yet"
    fi
    # Negative controls on in-memory copies of a clean sample table (independent of the document).
    probs="$(overlap_problems "$(overlap_table_text "${OVERLAP_SAMPLE_ROWS[@]}")")"
    if [[ -z "${probs}" ]]; then
        test_pass "negative control: the clean sample table passes the I8 checks"
    else
        test_fail "negative control: the clean sample table passes the I8 checks" "${probs//$'\n'/; }"
    fi
    srows=("${OVERLAP_SAMPLE_ROWS[@]}")
    srows[3]='| Testing policy | `docs/development/testing.md` | `docs/no-such-zz.md` |'
    overlap_control 'a copy with a row whose path does not exist is flagged' 'path does not exist: docs/no-such-zz.md' "${srows[@]}"
    srows=("${OVERLAP_SAMPLE_ROWS[@]}")
    srows[3]='| Testing policy | `docs/development/testing.md` |  |'
    overlap_control 'a copy with an empty also-stated-in cell is flagged' 'has no also-stated-in path' "${srows[@]}"
    srows=("${OVERLAP_SAMPLE_ROWS[@]}")
    srows[3]='| Testing policy | `docs/development/testing.md` | `docs/development/testing.md`, `.gemini/RULES/testing.md` |'
    overlap_control 'a copy whose source of truth is also in its own also-stated-in cell is flagged' 'lists its source of truth [docs/development/testing.md] in its also-stated-in cell' "${srows[@]}"
    srows=("${OVERLAP_SAMPLE_ROWS[1]}" "${OVERLAP_SAMPLE_ROWS[2]}" "${OVERLAP_SAMPLE_ROWS[4]}" '| Other topic | `docs/development/testing.md` | `.gemini/RULES/testing.md` |')
    overlap_control 'a copy of the table without the Testing policy topic is flagged' 'has no row for the topic [Testing policy]' "${srows[@]}"
    # Whole-section controls: a second table anywhere in the section is flagged (and its own rows are validated).
    overlap_text_control 'a second table in the overlap section is flagged' 'the section has 2 tables, not 1' \
        "$(overlap_table_text "${OVERLAP_SAMPLE_ROWS[@]}")"$'\n\n'"$(overlap_table_text '| Second topic | `docs/no-such-zz.md` | `.gemini/RULES/testing.md` |')"
    overlap_text_control 'a path in a second table of the overlap section is flagged' 'path does not exist: docs/no-such-zz.md' \
        "$(overlap_table_text "${OVERLAP_SAMPLE_ROWS[@]}")"$'\n\n'"$(overlap_table_text '| Second topic | `docs/no-such-zz.md` | `.gemini/RULES/testing.md` |')"
    srows=("${OVERLAP_SAMPLE_ROWS[@]}")
    srows[3]='| Testing policy | `docs/development/testing.md` | `.gemini/RULES/testing.md` | extra |'
    overlap_control 'a copy with a row that has an extra cell is flagged' 'has 4 cells, not 3' "${srows[@]}"
    srows[3]='| Testing policy | `docs/development/testing.md` |'
    overlap_control 'a copy with a row that has a missing cell is flagged' 'has 2 cells, not 3' "${srows[@]}"
    srows[3]='| Dash --- topic | `docs/no-such-zz.md` | `.gemini/RULES/testing.md` |'
    overlap_control 'a copy whose data row holds --- and has a missing path is flagged' 'path does not exist: docs/no-such-zz.md' "${srows[@]}"
}

await_doc
test_i1
test_i2
test_i3
test_i4
test_i5
test_i6
test_i7
test_i8

echo ""
echo "Results: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
exit $(( TESTS_FAILED > 0 ? 1 : 0 ))
