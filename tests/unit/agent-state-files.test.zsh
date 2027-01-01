#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The shared wiring-check helpers (diag_fragment_missing, missing_frags, wiring_expect_flag, wiring_expect_changed, wiring_expect_wording): #935.
source "${_VDE_SELF:A:h:h}/lib/wiring-check.zsh" || exit 1

# Loads the markers of file F (empty, whitespace-only and # comment lines skipped) into PRIVATE_MARKERS; fails when F is unreadable or empty.
load_private_markers() {
    local f="$1" line
    PRIVATE_MARKERS=()
    [[ -f "$f" && -r "$f" ]] || return 1
    for line in "${(@f)$(<"$f")}"; do
        [[ "$line" =~ '^[[:space:]]*(#|$)' ]] && continue
        PRIVATE_MARKERS+=("$line")
    done
    (( ${#PRIVATE_MARKERS} > 0 ))
}

# The diagnostic texts the checkers below print. Each is defined ONCE here: a checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text,
# so a pin still proves that the right check fired. The wording itself is unchanged (tests/unit/gate-private-markers.test.zsh
# reads "private marker present" from the gate output and pins it independently).
# FIRST must be worked before ACTUAL_FIRST, but ACTUAL_FIRST comes first.
diag_order_reversed() { print -r -- "${2} is first, ${1} must be worked first"; }
# The snapshot-line count message tail: "found N".
diag_snapshot_found() { print -r -- "found ${1}"; }
diag_shape_present() { print -r -- "private shape present: ${1}"; }
diag_number_missing() { print -r -- "${1} is missing"; }
diag_file_problem() { print -r -- "${1}: ${2}"; }
diag_snapshot_dates_differ() { print -r -- "the state files carry different snapshot dates"; }
diag_intro_lacks_date() { print -r -- "the handoff introduction does not name the snapshot date ${1}"; }
# KIND is "private marker" (DETAIL is the 1-based list position, never the word) or any other kind (DETAIL is the marker).
diag_marker_present() {
    if [[ "$1" == "private marker" ]]; then print -r -- "${1} present (list entry ${2})"; else print -r -- "${1} present: ${2}"; fi
}


# Prints one PROBLEM line per marker of the list that TEXT holds (case-insensitive). A private marker is never echoed: its
# line names only its 1-based position in the list (the word itself stays out of test and gate output).
# The kind of the markers being checked, read by marker_diag (the library calls the builder with the marker and its position).
typeset -g PM_KIND=""
marker_diag() {
    if [[ "$PM_KIND" == "private marker" ]]; then diag_marker_present "$PM_KIND" "$2"; else diag_marker_present "$PM_KIND" "$1"; fi
}
present_markers() {
    local text="$1"
    PM_KIND="$2"
    shift 2
    wiring_present_markers marker_diag "$text" "$@"
}

# Prints one PROBLEM line per private shape (PRIVATE_PATTERNS) that TEXT holds.
present_patterns() {
    local text="$1" name
    for name in "${(@k)PRIVATE_PATTERNS}"; do
        [[ "$text" =~ ${PRIVATE_PATTERNS[$name]} ]] && print -r -- "PROBLEM: $(diag_shape_present "$name")"
    done
}

# Reads a file into REPLY; a missing or unreadable file is a FAIL naming it.
read_doc() {
    local rel="$1" case_id="$2"
    if [[ ! -f "${ROOT}/${rel}" || ! -r "${ROOT}/${rel}" ]]; then
        test_fail "$case_id" "cannot read ${rel}"
        return 1
    fi
    REPLY="$(<"${ROOT}/${rel}")"
}

# C1-C3: required fragments per file.
check_frags() {
    local case_id="$1" rel="$2" out
    shift 2
    test_start "${case_id}: ${rel}"
    read_doc "$rel" "$case_id" || return 0
    out="$(missing_frags "$REPLY" "$@")"
    if [[ -z "$out" ]]; then
        test_pass "${case_id}: ${rel} holds the required state"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

# C9: none of the removed-plan markers appears anywhere in a file's text, history included (issue #990).
check_files_lack() {
    local case_id="$1" rel="$2" out
    shift 2
    test_start "${case_id}: ${rel} has no removed-plan marker"
    read_doc "$rel" "$case_id" || return 0
    out="$(present_markers "$REPLY" "stale marker" "$@")"
    if [[ -z "$out" ]]; then
        test_pass "${case_id}: ${rel} has no removed-plan marker"
    else
        test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
    fi
}

# C7: every state file carries one `State snapshot: YYYY-MM-DD` line and all four carry the same date, so a refresh that
# touched only some of the files is caught. (No offline test can know what is true today; the rule that the files are read
# and refreshed every session, and the reviewer, cover that.)
# Prints the snapshot date of TEXT, or a PROBLEM line when there is not exactly one well-formed line.
# intro_problems TEXT: one PROBLEM line when the first lines of the handoff (its introduction) do not name the snapshot date.
intro_problems() {
    local text="$1" date intro
    date="$(snapshot_of "$text")"
    intro="$(print -r -- "$text" | head -5)"
    [[ -n "$date" && "$intro" == *"$date"* ]] || print -r -- "PROBLEM: $(diag_intro_lacks_date "$date")"
}
snapshot_of() {
    local text="$1" line
    local -a found=()
    for line in "${(@f)text}"; do
        [[ "$line" =~ '^State snapshot: ([0-9]{4}-[0-9]{2}-[0-9]{2})$' ]] && found+=("${match[1]}")
    done
    if (( ${#found} == 1 )); then
        print -r -- "${found[1]}"
    else
        print -r -- "PROBLEM: expected exactly one 'State snapshot: YYYY-MM-DD' line, $(diag_snapshot_found ${#found})"
    fi
}

# Given lines of "file<TAB>snapshot", prints a PROBLEM when any is malformed or the dates differ.
snapshot_problems() {
    local entry value
    local -a dates=()
    for entry in "$@"; do
        value="${entry#*$'\t'}"
        if [[ "$value" == PROBLEM:* ]]; then
            print -r -- "PROBLEM: $(diag_file_problem "${entry%%$'\t'*}" "${value#PROBLEM: }")"
        else
            dates+=("$value")
        fi
    done
    local -a uniq=("${(@u)dates}")
    (( ${#uniq} <= 1 )) || print -r -- "PROBLEM: $(diag_snapshot_dates_differ): ${(j:, :)uniq}"
}

# C8: the three files that name the next work (handoff, session handover and the remediation plan) agree that #830 is
# worked before #833.
# Prints the 0-based character offset of the first occurrence of NEEDLE in TEXT, or nothing when TEXT does not hold it.
first_offset() {
    local text="$1" needle="$2" before
    [[ "$text" == *"$needle"* ]] || return 0
    before="${text%%"${needle}"*}"
    print -r -- "${#before}"
}

# Prints one PROBLEM line per defect of the order pin for TEXT (file NAME): a missing number, or NUM_B before NUM_A.
# NUM_A (default #830) must be worked before NUM_B (default #833). EVERY line that holds both numbers must have them in that
# order (an in-order explanatory line cannot mask a reversed queue line), AND when both appear in the numbered queue
# ("1. ...", "2. ...") their order there is always checked too, even if an earlier prose line held both in order.
order_problems() {
    local name="$1" text="$2" num_a="${3:-#830}" num_b="${4:-#833}" a b line
    local -a lines=("${(@f)text}")
    local -i held=0
    for line in "${lines[@]}"; do
        [[ "$line" == *"$num_a"* && "$line" == *"$num_b"* ]] || continue
        held=1
        a="$(first_offset "$line" "$num_a")"
        b="$(first_offset "$line" "$num_b")"
        if (( a > b )); then
            print -r -- "PROBLEM: ${name}: $(diag_order_reversed "$num_a" "$num_b")"
            return 0
        fi
    done
    local queue="" scope="$text"
    for line in "${lines[@]}"; do
        [[ "$line" =~ '^[[:space:]]*[0-9]+\.[[:space:]]' ]] && queue+="${line}"$'\n'
    done
    if [[ "$queue" == *"$num_a"* && "$queue" == *"$num_b"* ]]; then
        scope="$queue"
    elif (( held )); then
        return 0
    fi
    a="$(first_offset "$scope" "$num_a")"
    b="$(first_offset "$scope" "$num_b")"
    [[ -n "$a" ]] || print -r -- "PROBLEM: ${name}: $(diag_number_missing "$num_a")"
    [[ -n "$b" ]] || print -r -- "PROBLEM: ${name}: $(diag_number_missing "$num_b")"
    if [[ -n "$a" && -n "$b" ]] && (( a > b )); then
        print -r -- "PROBLEM: ${name}: $(diag_order_reversed "$num_a" "$num_b")"
    fi
}

# C11 (issue #866): a closed issue is never queued work, whatever the wording. Prints one PROBLEM line per numbered queue
# line ("1. ...", "2. ...") of TEXT (file NAME) that names a closed issue number.
closed_in_queue() {
    local name="$1" text="$2" line num
    shift 2
    while IFS= read -r line; do
        [[ "$line" =~ '^[[:space:]]*[0-9]+\.[[:space:]]' ]] || continue
        for num in "$@"; do
            [[ "$line" == *"${num}"* ]] && print -r -- "PROBLEM: ${name}: a numbered queue line names closed ${num}: ${line[1,80]}"
        done
    done <<< "$text"
    return 0
}

# Active state text above the optional HISTORY divider (used by C5 stale-marker checks; C4 private-marker checks still scan
# the entire file so a private word in HISTORY is never ignored).
active_text_of() {
    local line
    local -a kept=()
    for line in "${(@f)1}"; do
        [[ "$line" == *'Everything below this line is HISTORY'* ]] && break
        kept+=("$line")
    done
    print -r -- "${(F)kept}"
}

# C4, C5: markers that must be absent from every state file (full text for private markers/shapes, active text for stale markers).
check_absent() {
    local case_id="$1" kind="$2" rel out target_text
    shift 2
    for rel in "${STATE_FILES[@]}"; do
        test_start "${case_id}: ${rel}"
        read_doc "$rel" "$case_id" || continue
        target_text="$REPLY"
        [[ "$kind" == "stale marker" ]] && target_text="$(active_text_of "$REPLY")"
        out="$(present_markers "$target_text" "$kind" "$@")"
        [[ "$kind" == "private marker" ]] && out+="$(present_patterns "$REPLY")"
        if [[ -z "$out" ]]; then
            test_pass "${case_id}: ${rel} has no ${kind}"
        else
            test_fail "$case_id" "${rel}: ${out//$'\n'/ | }"
        fi
    done
}

# C6: negative controls on in-memory texts.
expect_flag() { wiring_expect_flag "C6" "$@"; }

# Pins a diagnostic builder's output to a wording typed here, apart from the builder: the other pins take their needle from the
# builder, so a builder that was emptied or reworded would still match them.
expect_wording() { wiring_expect_wording "C6" "$@"; }

# Succeeds only when the substitution really changed the text; a vacuous control is a FAIL.
expect_changed() { wiring_expect_changed "C6" "$@"; }

main() {
    source "${_VDE_SELF:A:h:h:h}/lib/vde-security-dir" || exit 1

    # Wiring test for the AGENT STATE FILES (issue #829). Any agent (not only Claude) must be able to continue the work from
    # the last completed action, so the state files carry the current state, the standing decisions and the traps. They are
    # public text, so they must also stay free of private details.
    #
    # Cases (each reads files; a missing file is a FAIL naming it):
    #   C1  .gemini/STATE/handoff.md holds every fragment in HANDOFF_FRAGS (standing decisions and current state).
    #   C2  .gemini/STATE/MEMORY.md and .gemini/STATE/session_handover.md hold the fragments in RECORD_FRAGS (the recent
    #       Strikes are recorded).
    #   C3  plans/session_handover_remediation.md holds the fragments in PLAN_FRAGS (the pair is refreshed together).
    #   C4  none of the four files holds a private marker from PRIVATE_MARKERS (personal details, private ledger files) or a
    #       private shape from PRIVATE_PATTERNS (email address, home path, file in the private directory, credential).
    #   C5  none of the four files still holds a STALE_MARKERS line (the 2026-11-22 snapshot wording).
    #   C6  negative controls on in-memory texts: each defect has its own diagnostic, each substitution is checked to have
    #       changed the text (no vacuous pass), and fully correct samples are not flagged.
    #
    # Read-only: it reads the listed files and never writes.

    if [[ -z "${VDE_ROOT_DIR}" ]]; then
        export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"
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

    typeset -a HANDOFF_FRAGS=(
        'standard team practice'
        'tests are committed with the implementation they judge'
        'full literal RED and GREEN'
        'one problem per pull request'
        'never stack'
        'no force-push'
        '--match-head-commit'
        'approval is bound to'
        'Mandate E'
        '#823'
        'Keeping this file in sync'
        'sanitize'
        'merge commits only'
        'before regenerating'
        'hands its path to the suites'
        'VDE_REQUIRE_PRIVATE_MARKERS=1'
        'classroom'
        '#834'
        '#832'
        '#833'
        '#830'
        '#835'
        '#836'
        '#838'
        '#837'
        '#841'
        '#842'
        '#843'
        '#844'
        '#845'
        '#846'
        '#854'
        '#857'
        '#859'
        '#860'
        '#862'
        '#864'
        '#865'
        '#866'
        'refreshed 2026-12-09 (Signet #887'
        '#869'
        'vde-test-history.jsonl'
        'bin/vde-test-report.zsh'
        'PROOF OF LIFE TIMING'
        '#774'
        '#779'
        'Use them every session'
        'Refresh them at a milestone'
        'last pull request of the batch'
        'each push runs the full certification gate'
        'stale state until the next milestone refresh'
        'Repo state files are refreshed at a milestone'
        'Working practice in detail'
        'bin/vde rebuild --no-cache'
        'gh release create <tag> --target main'
        'Starting the next session'
        'Read .gemini/STATE/handoff.md and start #823'
        'zsh coverage is not measured and nothing is planned for it'
        'the coverage job was retired in #875'
        '#904'
        '#905'
        'bin/vde-pol-cache-report.zsh'
        'test-health baseline'
        'active use'
        'layer-removal proof'
        'the baseline study is complete'
        'PAUSED until the baseline'
        '#908'
        '#909'
        '#910'
        '#911'
        '#913'
        '#915'
        '#917'
        '#920'
        'one worktree per Strike'
        'bin/vde-run-touched-suites.zsh'
        'never touches'
        'active-use loop'
        '#927'
        '#929'
        '#930'
        'approve merging #'
        'verify-before-done.md'
        'tool-errors.md'
        'Windows (through WSL2), Linux and macOS'
        'holds the current truth only'
    )
    typeset -a RECORD_FRAGS=('#820' '#828' '#829' '#835' '#836' '#838' '#837' '#841' '#845' '#846' '#854' '#859' '#860' '#862' '#865' '#866' '#869' '#870' '#877' '#878' '#882' '#883' '#884' '#886' '#902' '#904' '#905' 'test-health baseline' 'layer-removal proof' '#908' '#909' '#910' '#911' '#913' '#915' '#917' '#920' 'the baseline study is complete' '#997' '#1007' '#1013' '#1016' '5 reviews and 7 findings on #1016')
    typeset -a HANDOVER_FRAGS=('Everything below this line is HISTORY' '#834' '#832' 'retired in #875' 'Earlier order of work (2026-12-14, behind the owner' 'NEXT ACTION (2027-01-01)' '5 reviews and 7 findings on #1016')
    typeset -a PLAN_FRAGS=('#828' '#823' '#834' '#832' '#833' '#830' '#835' '#836' '#838' '#837' '#841' '#845' '#846' '#854' '#859' '#843' '#864' '#865' '#882' '#883' '#884' '#886' 'retired in #875' '#904' '#905' 'test-health baseline' 'layer-removal proof' '#909' '#910' '#913' '#917' '#920' 'the baseline study is complete' '#997' '#1007' '#1013' '#1016' '5 reviews and 7 findings on #1016')
    # Private WORDS (personal details, names of private files) are never written in this public file: listing them here would
    # publish them. They are read from a list in the private security directory when it exists, one per line. The path comes
    # from vde_private_markers_path in lib/vde-security-dir (VDE_PRIVATE_MARKERS_FILE when set); the push gate passes
    # VDE_PRIVATE_MARKERS_FILE to the suites because they run under a scratch HOME (issue #834). Without the
    # list (CI, a fresh clone) only the shapes below are checked, and the run says so.
    typeset PRIVATE_MARKER_FILE="$(vde_private_markers_path)"
    typeset -a PRIVATE_MARKERS=()
    typeset -i MARKERS_RC=0
    typeset MARKERS_REASON=""
    MARKERS_REASON="$(vde_private_markers_resolve 2>&1 >/dev/null)" || MARKERS_RC=$?
    # 0: usable list (load it); 10: no list here, not required (SKIP below); anything else: unusable or required and missing (C4 FAIL).
    typeset -i MARKERS_FAILED=0
    case "$MARKERS_RC" in
        0) load_private_markers "$PRIVATE_MARKER_FILE" || PRIVATE_MARKERS=() ;;
        10) PRIVATE_MARKERS=() ;;
        *) PRIVATE_MARKERS=(); MARKERS_FAILED=1 ;;
    esac
    # Shapes that are private whatever the words around them (ERE, matched with =~): an email address, a home directory path,
    # a file inside the private security directory (the directory itself may be named), and credential shapes.
    typeset -A PRIVATE_PATTERNS=(
        email '[[:alnum:]._%+-]+@[[:alnum:].-]+\.[[:alpha:]]{2,}'
        home-path '/(home|Users)/[[:alnum:]_.-]+'
        private-file '\.vde-security/[[:alnum:]_.-]+'
        credential 'gh[pousr]_[[:alnum:]]{20,}|AKIA[0-9A-Z]{16}|BEGIN [A-Z ]*PRIVATE KEY'
        advisory-id 'GHSA-[[:alnum:]]{4}-[[:alnum:]]{4}-[[:alnum:]]{4}'
    )
    typeset -a STALE_MARKERS=(
        'Written 2026-11-21 and refreshed 2026-11-22'
        '# VDE Session Handover: 2026-11-22'
        '## CURRENT PROGRAMME:'
        '72/72 steps passing'
        'needs no gate of its own'
        'NEXT STRIKES QUEUE'
        'until the gate itself enforces the words'
        'runs every suite under a scratch HOME'
        'PR 2 (tag position by format'
        '#834**, the push gate enforces the private-word check: built and in review'
        'NEXT ACTION: #834'
        # Issue #847: facts that the merges of #841, #845 and #846 made false (the old scratch rule contradicts the merged one).
        'State snapshot: 2026-12-02'
        'scratch under `<root>/.scratch/` (untracked, never `/tmp`)'
        'the table is printed, not yet saved (#837)'
        '# VDE Session Handover: 2026-12-02'
        '## RECENT STRIKES (2026-11-29 to 2026-12-02)'
        '2. **#837**, the push gate records every step'
        '- #837 (open):'
        '#837 the push gate records every step'
        '- Gate step times (#837): the push gate records'
        # Generic on purpose: a state file describes the tree AFTER its pull request merges, so any "this refresh" self-reference is false once it does.
        'this refresh'
        # Issue #862: the 2026-12-04 snapshot wording that kept #859 held outside the queue and omitted #854 ahead of #830.
        'State snapshot: 2026-12-04'
        # Issue #887: the 2026-12-06 snapshot wording that knew nothing of #882, #883, #884 and #886.
        'State snapshot: 2026-12-06'
        # Issue #887 (review of PR #888): #865 fixed the ninth leak and closed #843; the old wording called it open.
        'is the open follow-up)'
        '# VDE Session Handover: 2026-12-06'
        '# VDE Session Handover: 2026-12-04'
        'then #830, #833, #836; #859 is open and held'
        'One pull request is open: #859, held for a later session'
        '#859 (Mandate E wording, Signet #857) is open and held.'
        'Mandate E wording (#859, issue #857): open and held for a later session'
        # Issue #866: #843 is closed (its last part, the vde-build-cache suite, merged in #865): no file may still queue it first.
        'the #843 detector follow-up comes first'
        'the detector follow-up of #843 first'
        'plus one open follow-up: fix the real permission change'
        'is the open follow-up. It is first in the order of work'
        'right after the #843 detector follow-up'
        'Detector follow-up (#843): `tests/unit'
        'the #843 detector follow-up in tests/unit/vde-build-cache.test.zsh, or aligning #859'
        '1. #843 (four pull requests merged; the detector'
        # Issue #870: #859 and #869 are merged, so no file may still queue the Mandate E alignment or the workflow event-type typos.
        '#859 first (Signet #857'
        '#859 comes first (Mandate E wording'
        'the two workflow trigger-event typos caught by'
        'aligning #859 (Mandate E), or the two workflow'
        'Mandate E wording (issue #857): first in the order of work'
        '**#859** (Signet **#857**), Mandate E wording: align the remaining'
        # Review of the pull request for issue #870: the open-pull-request sentence of the "Also done since" paragraph, and the
        # merged items that sat in the plan's Open Items.
        'One pull request is open: #859 (Signet #857, Mandate E wording), awaiting alignment'
        'Mandate E wording (#859, issue #857): merged'
        'Workflow event-type typos (#869, issue #868): merged'
        # Issue #876: the coverage job was retired in #875 (kcov does not support zsh); no state file says coverage is planned or leaves
        # the retired job undescribed.
        'What is still planned (coverage format, SARIF output'
        'the coverage ratchet)'
        'PR #743). This state refresh'
        'is DONE in PR #743; next is'
        # Refresh of 2026-12-14: the baseline study is complete, so no file may still name it as the next session or hold the 2026-12-12 snapshot.
        'State snapshot: 2026-12-12'
        '# VDE Session Handover: 2026-12-12'
        'NEXT ACTION: the test-health baseline, in its own session'
        'Next session (the User, 2026-12-11): the test-health baseline'
        'then start the test-health baseline (section 5)'
        # Review of the refresh pull request (Sourcery): the gate still rebuilds vde-python:latest on the local Docker, so no file may
        # say it never touches any local deployment; the baseline paragraph of the active workset is a finished study, not an
        # upcoming one; the optional starters wait for adoption step 3; a pointer to "the next bullet" breaks when the order changes.
        'never touches `vde-base:latest` or any local deployment'
        'Test-health baseline (the User, 2026-12-11), after the open pull requests'
        'or #836.` (the baseline study is complete)'
        'start #823, the standards map.` (the baseline study is complete)'
        'both are done, see the next bullet'
        # Refresh after #922 to #924 (2026-12-14): adoption step 3 (actionlint and yamllint in CI) is merged in #922, so no file may call it
        # next or open, and the optional starters no longer wait for it.
        'then actionlint and yamllint in CI (next)'
        '3 actionlint and yamllint in CI (next, its own Strike)'
        'adoption step 3 (actionlint and yamllint in CI) and'
        'Open: adoption step 3 (actionlint'
        '(only after adoption step 3 has merged)'
        # Refresh of 2026-12-15 (after #925 to #930): the 2026-12-14 snapshot, and the two items that #927 and #929 fixed.
        'State snapshot: 2026-12-14'
        '# VDE Session Handover: 2026-12-14'
        'Parked, not issues: the harness'
        'Parked, not issues: the mutation harness'
        'refuses to run inside the push gate'
        # Refresh of 2027-01-01 (issue #1014): the 2026-12-16 snapshot, the 1.5.7 heartbeat step count (the last Proof of Life ran 74
        # steps), and #777, which is closed (the enforcement check merged in #944).
        'State snapshot: 2026-12-16'
        '# VDE Session Handover: 2026-12-16'
        'Heartbeat Certified: 2026-11-21 (6/6 scenarios, 73/73 steps)'
        '**Heartbeat**: 6/6 scenarios, 73/73 steps'
        '**#777** step 3 (the last pull request on it says `Closes`)'
        'then #802 PRs 3 and 4, #777 step 3'
        'Indentation (#777): step 3, the enforcement check'
        # Review of the refresh (pull request for issue #1014): one NEXT ACTION only, and no entry that says #777 is still open.
        'NEXT ACTION: the baseline study is complete'
        'stays open for step 3'
        'first slice of the active-use loop (issue #784, section 5).` (optional)'
    )
    # Issue #990: the owner dropped the plan to rewrite VDE in Rust (2026-12-30). Unlike the stale markers above, these are
    # looked for in the WHOLE text of every state file and entry point, history included: a removed plan must not survive anywhere.
    typeset -a REWRITE_MARKERS=(
        'VDE2'
        'rewritten as Rust'
        'rewritten in Rust'
        'ported wholesale'
        'Rust libraries and binaries'
        # #906 recorded the removed plan and nothing else; #903 is the pull request that refreshed the state files.
        '#906 refreshed'
    )





    typeset -a STATE_FILES=(
        .gemini/STATE/handoff.md
        .gemini/STATE/MEMORY.md
        .gemini/STATE/session_handover.md
        plans/session_handover_remediation.md
    )

    check_frags C1 .gemini/STATE/handoff.md "${HANDOFF_FRAGS[@]}"
    check_frags C2 .gemini/STATE/MEMORY.md "${RECORD_FRAGS[@]}"
    check_frags C2 .gemini/STATE/session_handover.md "${RECORD_FRAGS[@]}" "${HANDOVER_FRAGS[@]}"
    check_frags C3 plans/session_handover_remediation.md "${PLAN_FRAGS[@]}"
    local rel
    for rel in "${STATE_FILES[@]}" .gemini/instructions.md AGENTS.md; do
        check_files_lack C9 "${rel}" "${REWRITE_MARKERS[@]}"
    done

    test_start "C7: the four state files carry the same snapshot date"
    typeset -a SNAP_ENTRIES=()
    typeset snap_rel
    for snap_rel in "${STATE_FILES[@]}"; do
        read_doc "$snap_rel" C7 || continue
        SNAP_ENTRIES+=("${snap_rel}"$'\t'"$(snapshot_of "$REPLY")")
    done
    typeset snap_out
    snap_out="$(snapshot_problems "${SNAP_ENTRIES[@]}")"
    if [[ -z "$snap_out" ]]; then
        test_pass "C7: all four state files carry the same snapshot date"
    else
        test_fail "C7" "${snap_out//$'\n'/ | }"
    fi

    test_start "C7b: the handoff introduction names the snapshot date it was last refreshed on"
    if read_doc .gemini/STATE/handoff.md C7b; then
        typeset _intro_out
        _intro_out="$(intro_problems "$REPLY")"
        [[ -z "$_intro_out" ]] && test_pass "C7b: the handoff introduction names the snapshot date" || test_fail "C7b" "${_intro_out//$'\n'/ | }"
        expect_flag "a handoff whose introduction stops at an earlier date is flagged" "$(diag_intro_lacks_date 2026-12-16)" \
            "$(intro_problems $'Written 2026-11-21 and refreshed 2026-12-15 at the end.\n\n\n\n\nState snapshot: 2026-12-16\n')"
        [[ "$(diag_intro_lacks_date X)" == "the handoff introduction does not name the snapshot date X" ]] \
            && test_pass "C7b: wording of diag_intro_lacks_date" || test_fail "C7b: diag_intro_lacks_date" "reworded"
    fi

    for order_rel in .gemini/STATE/handoff.md .gemini/STATE/session_handover.md plans/session_handover_remediation.md; do
        test_start "C8: ${order_rel} works #830 before #833"
        read_doc "$order_rel" C8 || continue
        order_out="$(order_problems "$order_rel" "$REPLY")"
        if [[ -z "$order_out" ]]; then
            test_pass "C8: ${order_rel} works #830 before #833"
        else
            test_fail "C8" "${order_out//$'\n'/ | }"
        fi
    done

    # C9 (retired in issue #866): it pinned #843, the sandbox and clean-up safety work, before #830. #843 is closed (its last
    # part merged in #865), so the order below starts at #859 and the stale-marker list keeps the old #843-first wording out.


    test_start "C11: the closed-work check bites on a queue that puts #843 first in other words"
    typeset _c11_bad _c11_ok
    _c11_bad="$(closed_in_queue fixture $'## 5. Order\n1. **#843**, safety first, the last leak\n2. **#859**, Mandate E\n' '#843')"
    _c11_ok="$(closed_in_queue fixture $'## 5. Order\n1. **#859**, Mandate E\n2. **#854**, reviewers\nSee #843 (closed).\n' '#843')"
    if [[ -n "${_c11_bad}" && -z "${_c11_ok}" ]]; then
        test_pass "C11: the fixture with #843 queued is rejected, the one that only names it as closed is not"
    else
        test_fail "C11" "bad='${_c11_bad}' ok='${_c11_ok}'"
    fi

    for order_rel in "${STATE_FILES[@]}"; do
        test_start "C11: ${order_rel} queues no closed work (#843, #857, #859, #868, #869)"
        read_doc "$order_rel" C11 || continue
        order_out="$(closed_in_queue "$order_rel" "$REPLY" '#843' '#857' '#859' '#868' '#869')"
        if [[ -z "$order_out" ]]; then
            test_pass "C11: ${order_rel} queues no closed work"
        else
            test_fail "C11" "${order_out//$'\n'/ | }"
        fi
    done

    # C10: issues #862, #866 and #870 keep all four state files in the agreed order:
    # #854 (reviewers) -> #830 -> #833 -> #836 (#859 and #869 are merged and left the queue in issue #870).
    typeset -a ORDER_PAIRS=(
        '#854:#830'
        '#830:#833'
        '#833:#836'
    )
    typeset pair pair_a pair_b state_text
    for order_rel in "${STATE_FILES[@]}"; do
        if ! read_doc "$order_rel" C10; then
            continue
        fi
        state_text="$REPLY"
        for pair in "${ORDER_PAIRS[@]}"; do
            pair_a="${pair%%:*}"
            pair_b="${pair##*:}"
            test_start "C10: ${order_rel} works ${pair_a} before ${pair_b}"
            order_out="$(order_problems "$order_rel" "$state_text" "$pair_a" "$pair_b")"
            if [[ -z "$order_out" ]]; then
                test_pass "C10: ${order_rel} works ${pair_a} before ${pair_b}"
            else
                test_fail "C10" "${order_out//$'\n'/ | }"
            fi
        done
    done


    if (( MARKERS_FAILED )); then
        typeset markers_text="${MARKERS_REASON//$'\n'/ }"
        test_fail "C4" "private word list unusable: ${markers_text#\[SECURITY-DIR\] private word list unusable: }"
    elif (( ${#PRIVATE_MARKERS} == 0 )); then
        print -r -- "[SKIP] C4 private words: no private word list on this machine; only the shapes are checked"
    fi
    check_absent C4 "private marker" "${PRIVATE_MARKERS[@]}"
    check_absent C5 "stale marker" "${STALE_MARKERS[@]}"


    test_start "C6: negative controls"
    typeset GOOD="${(j: :)HANDOFF_FRAGS}"
    typeset mutated frag

    for frag in "${HANDOFF_FRAGS[@]}"; do
        mutated="${GOOD//$frag/XXXX}"
        expect_changed "no-'${frag}' sample" "$GOOD" "$mutated" && \
            expect_flag "text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${HANDOFF_FRAGS[@]}")"
    done

    typeset -a CTRL_SET
    for CTRL_SET in RECORD_FRAGS PLAN_FRAGS HANDOVER_FRAGS; do
        typeset CGOOD="${(j: :)${(P)CTRL_SET}}"
        for frag in "${(@P)CTRL_SET}"; do
            mutated="${CGOOD//$frag/XXXX}"
            expect_changed "${CTRL_SET}: no-'${frag}' sample" "$CGOOD" "$mutated" && \
                expect_flag "${CTRL_SET}: text without '${frag}' is flagged" "$(diag_fragment_missing "$frag")" "$(missing_frags "$mutated" "${(@P)CTRL_SET}")"
        done
    done

    # The private-word mechanism is shown with SYNTHETIC markers in a throwaway list; the real list is never echoed.
    typeset -a REAL_MARKERS=("${PRIVATE_MARKERS[@]}")
    typeset FAKE_LIST
    typeset -g FAKE_DIR
    FAKE_DIR="$(mktemp -d "$(vde_test_env_dir)/agent-state-files.XXXXXX")" || exit 1
    trap 'command rm -rf -- "${FAKE_DIR}"' EXIT
    FAKE_LIST="${FAKE_DIR}/markers.txt"
    print -r -- $'# a comment\n\nzz-fake-private-word\nAnother Fake Marker' > "$FAKE_LIST"
    if load_private_markers "$FAKE_LIST" && (( ${#PRIVATE_MARKERS} == 2 )); then
        test_pass "C6: the marker list is loaded, comments and blank lines skipped"
    else
        test_fail "C6: marker list loading" "got ${#PRIVATE_MARKERS} markers: ${(j:|:)PRIVATE_MARKERS}"
    fi
    # A whitespace-only line or an indented comment is not a marker: a blank-looking marker would match every text with spaces.
    typeset WS_LIST="${FAKE_DIR}/markers-whitespace.txt"
    print -r -- $'zz-fake-private-word\n   \n   # indented comment\nAnother Fake Marker' > "$WS_LIST"
    if load_private_markers "$WS_LIST" && (( ${#PRIVATE_MARKERS} == 2 )); then
        test_pass "C6: the marker list loader ignores whitespace-only lines and indented comments"
    else
        test_fail "C6: the marker list loader ignores whitespace-only lines and indented comments" "got ${#PRIVATE_MARKERS} markers: ${(j:|:)PRIVATE_MARKERS}"
    fi
    typeset -i entry_idx=0
    for frag in "${PRIVATE_MARKERS[@]}"; do
        (( ++entry_idx ))
        mutated="${GOOD} contact ${frag} here"
        expect_changed "private-marker '${frag}' sample" "$GOOD" "$mutated" && \
            expect_flag "text holding listed marker ${entry_idx} is flagged by position" "$(diag_marker_present 'private marker' ${entry_idx})" "$(present_markers "$mutated" "private marker" "${PRIVATE_MARKERS[@]}")"
    done
    mutated="${GOOD} ZZ-FAKE-PRIVATE-WORD"
    expect_changed "upper-case private-marker sample" "$GOOD" "$mutated" && \
        expect_flag "a private marker is found whatever its case (entry 1)" "$(diag_marker_present 'private marker' 1)" "$(present_markers "$mutated" "private marker" "${PRIVATE_MARKERS[@]}")"
    # A hit on a private marker must not echo the word: the synthetic word is entry 1, and its text must be absent from the output.
    typeset hit_out
    hit_out="$(present_markers "${GOOD} zz-fake-private-word" "private marker" "${PRIVATE_MARKERS[@]}")"
    if [[ -n "$hit_out" && "${(L)hit_out}" != *"zz-fake-private-word"* ]]; then
        test_pass "C6: a private-marker hit does not echo the private word"
    else
        test_fail "C6: private word not echoed" "a hit printed: ${hit_out:-<nothing>}"
    fi
    if load_private_markers "${FAKE_LIST}.missing"; then
        test_fail "C6: missing marker list" "a missing list was accepted"
    else
        test_pass "C6: a missing marker list is reported, not accepted"
    fi
    command rm -f "$FAKE_LIST"
    command rm -rf -- "${FAKE_DIR}"
    PRIVATE_MARKERS=("${REAL_MARKERS[@]}")

    for frag in "${STALE_MARKERS[@]}"; do
        mutated="${GOOD} ${frag}"
        expect_changed "stale-marker '${frag}' sample" "$GOOD" "$mutated" && \
            expect_flag "text holding '${frag}' is flagged" "$(diag_marker_present 'stale marker' "$frag")" "$(present_markers "$mutated" "stale marker" "${STALE_MARKERS[@]}")"
    done

    typeset -A SHAPE_SAMPLES=(
        email 'write to someone@example.org now'
        home-path 'see /home/someone/project for it'
        private-file 'read ~/.vde-security/secret-notes.md first'
        credential "token gh""p_${(l:36::a:)}"" here"
        advisory-id "see GH""SA-abcd-efgh-ijkl now"
    )
    for frag in "${(@k)SHAPE_SAMPLES}"; do
        mutated="${GOOD} ${SHAPE_SAMPLES[$frag]}"
        expect_changed "private-shape '${frag}' sample" "$GOOD" "$mutated" && \
            expect_flag "text holding a ${frag} is flagged" "$(diag_shape_present "$frag")" "$(present_patterns "$mutated")"
    done
    mutated="${GOOD} the private directory ~/.vde-security/ (or VDE_SECURITY_DIR) holds it"
    expect_changed "private-directory-name sample" "$GOOD" "$mutated" && \
        [[ -z "$(present_patterns "$mutated")" ]] && test_pass "C6: naming the private directory itself is allowed" || \
        test_fail "C6: naming the private directory" "flagged: $(present_patterns "$mutated")"

    # C7 controls: a missing, malformed, duplicated or differing snapshot line is flagged; equal dates are not.
    typeset snap_ok="State snapshot: 2026-01-02"
    expect_flag "a snapshot line is read" "2026-01-02" "$(snapshot_of "text"$'\n'"${snap_ok}")"
    expect_flag "no snapshot line is flagged" "$(diag_snapshot_found 0)" "$(snapshot_of "no marker here")"
    expect_flag "two snapshot lines are flagged" "$(diag_snapshot_found 2)" "$(snapshot_of "${snap_ok}"$'\n'"${snap_ok}")"
    expect_flag "a malformed date is flagged" "$(diag_snapshot_found 0)" "$(snapshot_of "State snapshot: 2026-1-2")"
    expect_flag "differing dates are flagged" "$(diag_snapshot_dates_differ)" "$(snapshot_problems $'a\t2026-01-02' $'b\t2026-01-03')"
    expect_flag "a bad file is named" "$(diag_file_problem b 'expected exactly one x')" "$(snapshot_problems $'a\t2026-01-02' $'b\tPROBLEM: expected exactly one x')"
    [[ -z "$(snapshot_problems $'a\t2026-01-02' $'b\t2026-01-02')" ]] && test_pass "C6: equal snapshot dates are not flagged" || test_fail "C6: equal snapshot dates" "flagged"

    # C8 controls: the order pin flags #833 before #830 and a missing number, and passes the right order.
    typeset order_good="intro #830 first, then #833 last"
    typeset order_swapped="intro #833 first, then #830 last"
    typeset order_missing_833="${order_good//'#833'/XXXX}"
    typeset order_missing_830="${order_good//'#830'/XXXX}"
    expect_changed "swapped order sample" "$order_good" "$order_swapped" && \
        expect_flag "a text with #833 before #830 is flagged" "$(diag_order_reversed '#830' '#833')" "$(order_problems "sample" "$order_swapped")"
    expect_changed "missing #833 sample" "$order_good" "$order_missing_833" && \
        expect_flag "a text missing #833 is flagged" "PROBLEM: sample: $(diag_number_missing '#833')" "$(order_problems "sample" "$order_missing_833")"
    expect_changed "missing #830 sample" "$order_good" "$order_missing_830" && \
        expect_flag "a text missing #830 is flagged" "PROBLEM: sample: $(diag_number_missing '#830')" "$(order_problems "sample" "$order_missing_830")"
    typeset order_good_837="intro #830 first, then #837 last"
    typeset order_swapped_837="intro #837 first, then #830 last"
    typeset order_missing_837="${order_good_837//'#837'/XXXX}"
    expect_changed "swapped #837 order sample" "$order_good_837" "$order_swapped_837" && \
        expect_flag "a text with #837 before #830 is flagged" "$(diag_order_reversed '#830' '#837')" "$(order_problems "sample" "$order_swapped_837" '#830' '#837')"
    expect_changed "missing #837 sample" "$order_good_837" "$order_missing_837" && \
        expect_flag "a text missing #837 is flagged" "PROBLEM: sample: $(diag_number_missing '#837')" "$(order_problems "sample" "$order_missing_837" '#830' '#837')"
    [[ -z "$(order_problems "sample" "$order_good_837" '#830' '#837')" ]] && test_pass "C6: the right #837 order (#830 before #837) is not flagged" || test_fail "C6: right #837 order" "flagged: $(order_problems "sample" "$order_good_837" '#830' '#837')"
    [[ -z "$(order_problems "sample" "$order_good")" ]] && test_pass "C6: the right order (#830 before #833) is not flagged" || test_fail "C6: right order" "flagged: $(order_problems "sample" "$order_good")"
    # Every line that holds both numbers counts: an in-order explanatory line must not mask a reversed queue line below it.
    typeset ord_explain_good="explainer: #830 before #833 is the order"
    typeset ord_queue_good="1. #830 x, #833 y"
    typeset ord_queue_rev="1. #833 x, #830 y"
    typeset ord_mixed="${ord_explain_good}"$'\n'"${ord_queue_rev}"
    expect_changed "in-order explainer then reversed queue sample" "${ord_explain_good}"$'\n'"${ord_queue_good}" "$ord_mixed" && \
        expect_flag "an in-order explainer line does not mask a reversed queue line below it" "$(diag_order_reversed '#830' '#833')" "$(order_problems "sample" "$ord_mixed")"
    typeset ord_two_good="${ord_explain_good}"$'\n'"${ord_queue_good}"
    expect_changed "two in-order lines sample" "$ord_mixed" "$ord_two_good" && \
        { [[ -z "$(order_problems "sample" "$ord_two_good")" ]] && test_pass "C6: two in-order lines holding both numbers are not flagged" || test_fail "C6: two in-order lines" "flagged: $(order_problems "sample" "$ord_two_good")"; }
    typeset ord_explain_rev="explainer: #833 before #830 is wrong"
    expect_changed "reversed explainer alone sample" "$ord_explain_good" "$ord_explain_rev" && \
        expect_flag "a reversed explainer line alone is flagged" "$(diag_order_reversed '#830' '#833')" "$(order_problems "sample" "$ord_explain_rev")"

    # C9 controls: a queue line (the line that holds both numbers) decides the order, even when an earlier line names #830 alone.
    typeset queue_head="NEXT ACTION: #830"
    typeset queue_swapped_837="${queue_head}"$'\n'"1. #837 x, #830 y, #833 z"
    typeset queue_good_837="${queue_head}"$'\n'"1. #830 x, #837 y, #833 z"
    typeset queue_swapped_833="${queue_head}"$'\n'"1. #833 x, #830 y, #837 z"
    expect_changed "queue line with #837 before #830 sample" "$queue_good_837" "$queue_swapped_837" && \
        expect_flag "a queue line with #837 before #830 is flagged for the pair (#830,#837)" "$(diag_order_reversed '#830' '#837')" "$(order_problems "sample" "$queue_swapped_837" '#830' '#837')"
    [[ -z "$(order_problems "sample" "$queue_good_837" '#830' '#837')" ]] && test_pass "C6: a queue line with #830 before #837 is not flagged" || test_fail "C6: queue line right order" "flagged: $(order_problems "sample" "$queue_good_837" '#830' '#837')"
    typeset queue_good_843="1. #843 x, #830 y, #833 z"
    typeset queue_swapped_843="1. #830 x, #843 y, #833 z"
    expect_changed "queue line with #830 before #843 sample" "$queue_good_843" "$queue_swapped_843" && \
        expect_flag "a queue line with #830 before #843 is flagged for the pair (#843,#830)" "$(diag_order_reversed '#843' '#830')" "$(order_problems "sample" "$queue_swapped_843" '#843' '#830')"
    [[ -z "$(order_problems "sample" "$queue_good_843" '#843' '#830')" ]] && test_pass "C6: a queue line with #843 before #830 is not flagged" || test_fail "C6: queue line #843 right order" "flagged: $(order_problems "sample" "$queue_good_843" '#843' '#830')"
    # The numbered queue decides when its items sit on separate lines: an earlier explanatory mention of #843 must not mask a
    # reversed queue (the handoff names #843 in an earlier section than its numbered list).
    typeset nq_intro="2026-12-03: planned, not built: #843."
    typeset nq_good="${nq_intro}"$'\n'"1. **#843**, safety first"$'\n'"2. **#830**, the policing command"
    typeset nq_swapped="${nq_intro}"$'\n'"1. **#830**, the policing command"$'\n'"2. **#843**, safety first"
    expect_changed "reversed numbered queue behind an earlier mention sample" "$nq_good" "$nq_swapped" && \
        expect_flag "a reversed numbered queue is flagged even when an earlier line names #843 first" "$(diag_order_reversed '#843' '#830')" "$(order_problems "sample" "$nq_swapped" '#843' '#830')"
    [[ -z "$(order_problems "sample" "$nq_good" '#843' '#830')" ]] && test_pass "C6: a numbered queue with #843 before #830 is not flagged" || test_fail "C6: numbered queue right order" "flagged: $(order_problems "sample" "$nq_good" '#843' '#830')"
    expect_changed "queue line with #833 before #830 sample" "$queue_good_837" "$queue_swapped_833" && \
        expect_flag "a queue line with #833 before #830 is flagged for the pair (#830,#833)" "$(diag_order_reversed '#830' '#833')" "$(order_problems "sample" "$queue_swapped_833" '#830' '#833')"

    # C10 controls: the chain #843 -> #859 -> trigger-event typos -> #854 -> #830 -> #833 -> #836 catches each reversed adjacent pair,
    # and an in-order prose line holding both items must not mask a multi-line reversed numbered queue below it.
    typeset prose_then_rev_nq=$'Overview: #843 comes before #859.\n1. **#859**, mandate\n2. **#843**, detector'
    typeset prose_then_good_nq=$'Overview: #843 comes before #859.\n1. **#843**, detector\n2. **#859**, mandate'
    expect_changed "in-order prose then multi-line reversed numbered queue sample" "$prose_then_good_nq" "$prose_then_rev_nq" && \
        expect_flag "an in-order prose line holding both items does not mask a multi-line reversed numbered queue" "$(diag_order_reversed '#843' '#859')" "$(order_problems "sample" "$prose_then_rev_nq" '#843' '#859')"
    typeset chain_good=$'1. #843 detector\n2. #859 mandate\n3. trigger-event typos\n4. #854 reviewers\n5. #830 policing\n6. #833 stale\n7. #836 contract'
    typeset chain_swap_1=$'1. #859 mandate\n2. #843 detector\n3. trigger-event typos\n4. #854 reviewers\n5. #830 policing\n6. #833 stale\n7. #836 contract'
    typeset chain_swap_w1=$'1. #843 detector\n2. trigger-event typos\n3. #859 mandate\n4. #854 reviewers\n5. #830 policing\n6. #833 stale\n7. #836 contract'
    typeset chain_swap_w2=$'1. #843 detector\n2. #859 mandate\n3. #854 reviewers\n4. trigger-event typos\n5. #830 policing\n6. #833 stale\n7. #836 contract'
    typeset chain_swap_3=$'1. #843 detector\n2. #859 mandate\n3. trigger-event typos\n4. #830 policing\n5. #854 reviewers\n6. #833 stale\n7. #836 contract'
    typeset chain_swap_4=$'1. #843 detector\n2. #859 mandate\n3. trigger-event typos\n4. #854 reviewers\n5. #833 stale\n6. #830 policing\n7. #836 contract'
    typeset chain_swap_5=$'1. #843 detector\n2. #859 mandate\n3. trigger-event typos\n4. #854 reviewers\n5. #830 policing\n6. #836 contract\n7. #833 stale'
    expect_changed "chain swap (#843,#859) sample" "$chain_good" "$chain_swap_1" && \
        expect_flag "a numbered queue with #859 before #843 is flagged" "$(diag_order_reversed '#843' '#859')" "$(order_problems "sample" "$chain_swap_1" '#843' '#859')"
    expect_changed "chain swap (#859,trigger-event typos) sample" "$chain_good" "$chain_swap_w1" && \
        expect_flag "a numbered queue with trigger-event typos before #859 is flagged" "$(diag_order_reversed '#859' 'trigger-event typos')" "$(order_problems "sample" "$chain_swap_w1" '#859' 'trigger-event typos')"
    expect_changed "chain swap (trigger-event typos,#854) sample" "$chain_good" "$chain_swap_w2" && \
        expect_flag "a numbered queue with #854 before trigger-event typos is flagged" "$(diag_order_reversed 'trigger-event typos' '#854')" "$(order_problems "sample" "$chain_swap_w2" 'trigger-event typos' '#854')"
    expect_changed "chain swap (#854,#830) sample" "$chain_good" "$chain_swap_3" && \
        expect_flag "a numbered queue with #830 before #854 is flagged" "$(diag_order_reversed '#854' '#830')" "$(order_problems "sample" "$chain_swap_3" '#854' '#830')"
    expect_changed "chain swap (#830,#833) sample" "$chain_good" "$chain_swap_4" && \
        expect_flag "a numbered queue with #833 before #830 is flagged" "$(diag_order_reversed '#830' '#833')" "$(order_problems "sample" "$chain_swap_4" '#830' '#833')"
    expect_changed "chain swap (#833,#836) sample" "$chain_good" "$chain_swap_5" && \
        expect_flag "a numbered queue with #836 before #833 is flagged" "$(diag_order_reversed '#833' '#836')" "$(order_problems "sample" "$chain_swap_5" '#833' '#836')"
    [[ -z "$(order_problems "sample" "$chain_good" '#843' '#859')$(order_problems "sample" "$chain_good" '#859' 'trigger-event typos')$(order_problems "sample" "$chain_good" 'trigger-event typos' '#854')$(order_problems "sample" "$chain_good" '#854' '#830')$(order_problems "sample" "$chain_good" '#830' '#833')$(order_problems "sample" "$chain_good" '#833' '#836')" ]] && \
        test_pass "C6: a numbered queue with #843 -> #859 -> trigger-event typos -> #854 -> #830 -> #833 -> #836 is not flagged" || \
        test_fail "C6: chain right order" "flagged on valid chain"
    # C5 specificity and history-exclusion controls: an unrelated item in the active section, or a historical note below the
    # HISTORY divider (plain or Markdown-prefixed), must not trigger C5, while a stale marker ABOVE the HISTORY divider still does,
    # and active_text_of trims the real HISTORY tail of .gemini/STATE/session_handover.md while retaining its active header.
    typeset unrelated_held='Other item (#999): open and held for a later session.'
    [[ -z "$(present_markers "$unrelated_held" "stale marker" "${STALE_MARKERS[@]}")" ]] && \
        test_pass "C6: generic held phrasing for another item is not flagged by C5" || \
        test_fail "C6: generic held phrasing for another item" "flagged: $(present_markers "$unrelated_held" "stale marker" "${STALE_MARKERS[@]}")"
    typeset hist_clean=$'Active section\nEverything below this line is HISTORY (2026-11 and earlier)\nState snapshot: 2026-12-04'
    typeset hist_prefixed=$'Active section\n> **Everything below this line is HISTORY**\nState snapshot: 2026-12-04'
    typeset hist_stale_above=$'Active section\nState snapshot: 2026-12-04\nEverything below this line is HISTORY\nOld text'
    [[ -z "$(present_markers "$(active_text_of "$hist_clean")" "stale marker" "${STALE_MARKERS[@]}")" ]] && \
        test_pass "C6: historical text below the HISTORY divider is not flagged by C5" || \
        test_fail "C6: history divider exclusion" "flagged"
    [[ -z "$(present_markers "$(active_text_of "$hist_prefixed")" "stale marker" "${STALE_MARKERS[@]}")" ]] && \
        test_pass "C6: historical text below a Markdown-prefixed HISTORY divider is not flagged by C5" || \
        test_fail "C6: Markdown-prefixed history divider exclusion" "flagged"
    expect_changed "stale marker above HISTORY divider sample" "$hist_clean" "$hist_stale_above" && \
        expect_flag "a stale marker ABOVE the HISTORY divider is still flagged after active_text_of" "$(diag_marker_present 'stale marker' 'State snapshot: 2026-12-04')" "$(present_markers "$(active_text_of "$hist_stale_above")" "stale marker" "${STALE_MARKERS[@]}")"
    if read_doc .gemini/STATE/session_handover.md C6-handover-hist; then
        typeset handover_active="$(active_text_of "$REPLY")"
        if [[ "$handover_active" == *'# VDE Session Handover:'* && "$handover_active" != *'Everything below this line is HISTORY'* && "$handover_active" != *'PR #527'* ]]; then
            test_pass "C6: active_text_of retains .gemini/STATE/session_handover.md active text and strips its HISTORY section"
        else
            test_fail "C6: active_text_of on .gemini/STATE/session_handover.md" "did not retain active header or strip HISTORY section"
        fi
    fi

    typeset ok_all
    ok_all="$(missing_frags "$GOOD" "${HANDOFF_FRAGS[@]}")$(present_markers "$GOOD" "private marker" "${PRIVATE_MARKERS[@]}")"
    ok_all+="$(present_markers "$GOOD" "stale marker" "${STALE_MARKERS[@]}")$(present_patterns "$GOOD")"
    if [[ -z "$ok_all" ]]; then
        test_pass "C6: a fully correct sample is not flagged"
    else
        test_fail "C6: fully correct sample" "flagged: ${ok_all//$'\n'/ | }"
    fi

    # A required path that is a directory must be a FAIL, never a silent skip.
    typeset dir_out
    typeset -i dir_rc
    dir_out="$(read_doc tests C6-dir 2>&1)"
    dir_rc=$?
    if [[ "$dir_out" == *'cannot read tests'* ]] && (( dir_rc != 0 )); then
        test_pass "C6: a directory in place of a state file is reported unreadable"
    else
        test_fail "C6: directory in place of a state file" "rc=${dir_rc}, output: ${dir_out:-<nothing>}"
    fi

    # The wording of every diagnostic builder, typed here and not taken from the builders.
    expect_wording "diag_order_reversed" "B is first, A must be worked first" "$(diag_order_reversed A B)"
    expect_wording "diag_snapshot_found" "found 3" "$(diag_snapshot_found 3)"
    expect_wording "diag_fragment_missing" "fragment missing: frag-x" "$(diag_fragment_missing frag-x)"
    expect_wording "diag_shape_present" "private shape present: shape-x" "$(diag_shape_present shape-x)"
    expect_wording "diag_number_missing" "7 is missing" "$(diag_number_missing 7)"
    expect_wording "diag_file_problem" "file-x: cannot read" "$(diag_file_problem file-x 'cannot read')"
    expect_wording "diag_snapshot_dates_differ" "the state files carry different snapshot dates" "$(diag_snapshot_dates_differ)"
    expect_wording "diag_marker_present (private marker)" "private marker present (list entry 2)" "$(diag_marker_present 'private marker' 2)"
    expect_wording "diag_marker_present (other kind)" "kind-x present: detail-x" "$(diag_marker_present kind-x detail-x)"

    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
