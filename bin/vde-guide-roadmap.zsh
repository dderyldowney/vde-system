#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-guide-roadmap.zsh: report which steps of the plan to generate the guides from the test suites are done (Refs #940,
# #937).
#
#   vde-guide-roadmap.zsh [--root DIR]
#
# Prints one line per step: "Step N done: <title>", "Step N in progress: <title> (<reason>)" when part of its work
# exists, or
# "Step N not built yet: <title> (<reason>)"; then "Steps done: X of 10; in progress: Y".
# Each step is judged from the live tree, never from a stored status. A step with no artifact yet is reported as not
# built yet
# and never as done. A file step counts only with proof that it works (a unit suite that uses it and, for a script or a
# library, a mutation catalogue that targets it), and a file built under another name is reported. A comment, an empty
# file or a heading alone does not count, and only this script's own checkout has a
# script of its run (step 10). The default root is that checkout. The files named for steps 4, 5, 7, 9 and 10 are the
# paths the step is expected to produce; when a step
# picks another path, change the constant below in the same pull request.
# Exit: 0 after a report, 2 for a bad argument or a root that is not a directory.
#===============================================================================

typeset -ga TITLES=(
    "the shared wiring-check helper library (#935)"
    "the standing order in the Testing Policy"
    "the state files refreshed (#938)"
    "the scenario vocabulary and terminal output (#937)"
    "the markdown formatter, the guard against trivial checks and the no-mythos guard (#937)"
    "the suites converted, one commit each (#937)"
    "the structure of today's guides extracted into a skeleton file"
    "a scenario for each empty skeleton section"
    "the guides generated from a run, with a check that fails when a committed guide differs"
    "the hand-written prose retired, with the unbacked-line report at 0"
)
typeset -gr VOCABULARY_FILE='tests/lib/suite-vocabulary.zsh'
typeset -gr FORMATTER_FILE='bin/vde-suite-markdown.zsh'
typeset -gr TRIVIAL_FILE='bin/vde-suite-trivial.zsh'
typeset -gr MYTHOS_FILE='bin/vde-suite-mythos.zsh'
typeset -gr SKELETON_FILE='docs/guides/skeleton.md'
typeset -gr GENERATOR_FILE='bin/vde-generate-guides.zsh'
typeset -gr UNBACKED_FILE='bin/vde-unbacked-lines.zsh'

# The checkout this script belongs to: the default tree to judge, and the only tree whose scripts it will run.
typeset -gr OWN_ROOT="${${(%):-%x}:A:h:h}"
# A line that is code, not blank and not a comment.
typeset -gr CODE_LINE='^[[:space:]]*[^#[:space:]]'
# The statements the Testing Policy subsection must carry, not only its heading.
typeset -ga POLICY_STATEMENTS=( 'backed by a test' 'written apart from the check code' 'shown to fail on a violating fixture' )

# need_file ROOT FILE: prints the reason and returns 1 unless ROOT/FILE exists and holds something besides blanks and
# comments.
need_file() {
    [[ -f "$1/$2" ]] || { print -r -- "no ${2}"; return 1; }
    grep -qE -- "${CODE_LINE}" "$1/$2" 2>/dev/null && return 0
    print -r -- "${2} is empty or cannot be read"
    return 1
}

# The names a step's file could plausibly be built under instead: a match that is not the expected path is reported.
typeset -gA LOOKALIKE=(
    "${VOCABULARY_FILE}" 'tests/lib/*vocab*'
    "${FORMATTER_FILE}"  'bin/*markdown*'
    "${SKELETON_FILE}"   'docs/guides/*skeleton*'
    "${GENERATOR_FILE}"  'bin/*generat*guide*|bin/*guide*generat*'
    "${UNBACKED_FILE}"   'bin/*unbacked*'
)

# proof_reason ROOT FILE [catalogue]: prints the reason unless something shows that FILE works. A unit suite must use it
# on a
# code line (the gate runs every suite), and, with "catalogue", a mutation catalogue must target it (so the suite is
# shown to
# notice when the file is wrong). The roadmap's own suite names these files and is never proof.
proof_reason() {
    local root="$1" file="$2"
    local -a suites muts
    suites=( ${root}/tests/unit/*.test.zsh(N) )
    suites=( ${suites:#*/guide-roadmap.test.zsh} )
    (( ${#suites} )) && grep -hE -- "${CODE_LINE}" "${suites[@]}" 2>/dev/null | grep -qF -- "$file" \
        || { print -r -- "${file} is not used by any unit suite, so nothing shows it works"; return; }
    [[ "${3:-}" == catalogue ]] || return 0
    muts=( ${root}/tests/mutations/*.mut(N) )
    (( ${#muts} )) && grep -hv '^#' "${muts[@]}" 2>/dev/null | cut -f2 | grep -qxF -- "$file" \
        || print -r -- "no mutation catalogue targets ${file}"
}

# artifact_reason ROOT FILE [catalogue]: prints the reason unless FILE exists under the expected name and is shown to
# work.
artifact_reason() {
    local root="$1" file="$2" pattern
    local -a found
    if [[ ! -f "${root}/${file}" ]]; then
        for pattern in ${(s:|:)LOOKALIKE[$file]}; do
            found+=( ${root}/${~pattern}(N.) )
        done
        (( ${#found} )) && { print -r -- "no ${file}, but a file under another name: ${found[1]#${root}/}"; return; }
    fi
    need_file "$root" "$file" || return 0
    proof_reason "$root" "$file" "${3:-}"
}

# empty_sections FILE: the number of "## " sections of the skeleton that carry no "Scenario:" line (1 when it has no
# section
# or cannot be read).
empty_sections() {
    local line
    local -i open=0 filled=0 empty=0
    [[ -r "$1" ]] || { print -r -- 1; return; }
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" == '## '* ]]; then
            (( open && ! filled )) && (( ++empty ))
            open=1; filled=0
        elif [[ "$line" == 'Scenario:'* ]]; then
            filled=1
        fi
    done < "$1"
    (( open && ! filled )) && (( ++empty ))
    (( open )) || empty=1
    print -r -- "$empty"
}

# step_reason ROOT N: prints nothing when step N is done, else the reason it is not built yet.
# A reason that starts with PARTIAL says that part of the step's work exists: the step is in progress, not done.
typeset -gr PARTIAL='partial: '

# file_reason ROOT FILE: artifact_reason for a file that must be proven, marked partial when the file is already there.
file_reason() {
    local reason
    reason="$(artifact_reason "$1" "$2" catalogue)"
    [[ -n "$reason" ]] || return 0
    need_file "$1" "$2" >/dev/null && reason="${PARTIAL}${reason}"
    print -r -- "$reason"
}

# summary_is_last FILE: true when nothing but the end of main and its call follows the last spec_summary.
summary_is_last() {
    local line
    local -i after=1    # until a spec_summary is seen
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ '^[[:space:]]*spec_summary([[:space:]]|$)' ]]; then
            after=0
        elif [[ "$line" =~ '^[[:space:]]*($|#|\}[[:space:]]*$|main "\$@"|exit (\$\?|\$rc)[[:space:]]*$)' ]]; then
            continue
        else
            after=1
        fi
    done < "$1"
    (( ! after ))
}

# converted_suites ROOT: the unit suites that are converted, one per line. A converted suite loads the vocabulary, has a
# feature, a scenario and a sentence, ends with spec_summary, and prints no verdict of its own.
converted_suites() {
    local -a hits
    local pattern f
    hits=( $1/tests/unit/*.test.zsh(N) )
    for pattern in '^[[:space:]]*(source|\.)[[:space:]][^#]*tests/lib/suite-vocabulary\.zsh' '^[[:space:]]*feature ["'\'']' \
        '^[[:space:]]*scenario ["'\'']' '^[[:space:]]*it(_finds_nothing)? ["'\'']'; do
        (( ${#hits} )) || return 0
        hits=( ${(f)"$(grep -lE -- "$pattern" "${hits[@]}" 2>/dev/null)"} )
    done
    (( ${#hits} )) || return 0
    hits=( ${(f)"$(grep -LE '^[[:space:]]*(test_(pass|fail)[[:space:]]*\(\)|(print|echo|printf)[^#]*\[(PASS|FAIL)\])' -- "${hits[@]}" 2>/dev/null)"} )
    for f in "${hits[@]}"; do
        summary_is_last "$f" && print -r -- "$f"
    done
    return 0
}

step_reason() {
    local root="$1" n="$2" f
    local -a suites hits
    case "$n" in
        1)
            [[ -f "${root}/tests/lib/wiring-check.zsh" ]] || { print -r -- "no tests/lib/wiring-check.zsh"; return; }
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            hits=( ${(f)"$( (( ${#suites} )) && grep -lE '^[[:space:]]*(source|\.)[[:space:]].*wiring-check\.zsh' -- "${suites[@]}" 2>/dev/null)"} )
            (( ${#hits} >= 8 )) && return
            f="${#hits} suites use it, 8 needed"
            { (( ${#hits} )) || need_file "$root" tests/lib/wiring-check.zsh >/dev/null; } && f="${PARTIAL}${f}"
            print -r -- "$f"
            ;;
        2)
            f="${root}/docs/development/testing.md"
            [[ -f "$f" ]] && grep -qF '### Suites read as living documentation (binding)' "$f" 2>/dev/null \
                || { print -r -- "no such subsection in docs/development/testing.md"; return; }
            local -i stated=0
            local lacking=""
            for n in "${POLICY_STATEMENTS[@]}"; do
                if grep -qF -- "$n" "$f" 2>/dev/null; then (( ++stated )); else lacking="${lacking:-the subsection lacks '${n}'}"; fi
            done
            [[ -z "$lacking" ]] || { (( stated )) && lacking="${PARTIAL}${lacking}"; print -r -- "$lacking"; }
            ;;
        3)
            local -i named=0
            local missed=""
            for f in MEMORY handoff session_handover; do
                if [[ -f "${root}/.gemini/STATE/${f}.md" ]] && grep -qF '#939' "${root}/.gemini/STATE/${f}.md" \
                    && grep -qF '#941' "${root}/.gemini/STATE/${f}.md"; then
                    (( ++named ))
                else
                    missed="${missed:-.gemini/STATE/${f}.md does not name #939 and #941}"
                fi
            done
            [[ -z "$missed" ]] || { (( named )) && missed="${PARTIAL}${missed}"; print -r -- "$missed"; }
            ;;
        4)
            f="$(file_reason "$root" "${VOCABULARY_FILE}")"
            [[ -z "$f" ]] || { print -r -- "$f"; return; }
            # The words are delivered only when every unit suite reads in them: until then the step is in progress.
            # That state blocks nothing: other steps are built beside it, and the words are changed whenever needed.
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            hits=( ${(f)"$(converted_suites "$root")"} )
            # The vocabulary's own suite is no adoption by itself.
            (( ${#hits} == ${#suites} && ${#${hits:#*/suite-vocabulary.test.zsh}} )) \
                || print -r -- "${PARTIAL}${#hits} of ${#suites} suites read this way"
            ;;
        5)
            local -i built=0
            local missed=""
            for f in "${FORMATTER_FILE}" "${TRIVIAL_FILE}" "${MYTHOS_FILE}"; do
                need_file "$root" "$f" >/dev/null && (( ++built ))
                missed="${missed:-$(artifact_reason "$root" "$f" catalogue)}"
            done
            [[ -z "$missed" ]] || { (( built )) && missed="${PARTIAL}${missed}"; print -r -- "$missed"; }
            ;;
        6)
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            (( ${#suites} )) || { print -r -- "no unit suites"; return; }
            hits=( ${(f)"$(converted_suites "$root")"} )
            (( ${#hits} == ${#suites} )) && return
            f="${#hits} of ${#suites} suites converted"
            (( ${#hits} )) && f="${PARTIAL}${f}"
            print -r -- "$f"
            ;;
        7)
            f="$(artifact_reason "$root" "${SKELETON_FILE}")"
            [[ -z "$f" ]] && return
            need_file "$root" "${SKELETON_FILE}" >/dev/null && f="${PARTIAL}${f}"
            print -r -- "$f"
            ;;
        8)
            [[ -z "$(artifact_reason "$root" "${SKELETON_FILE}")" ]] || { print -r -- "step 7 is not done"; return; }
            f="$(empty_sections "${root}/${SKELETON_FILE}")"
            [[ "$f" == 0 ]] && return
            f="a skeleton section has no scenario yet"
            # Started only when some section is filled: fewer empty sections than sections.
            (( $(empty_sections "${root}/${SKELETON_FILE}") < $(grep -c '^## ' "${root}/${SKELETON_FILE}") )) && f="${PARTIAL}${f}"
            print -r -- "$f"
            ;;
        9)
            f="$(file_reason "$root" "${GENERATOR_FILE}")"
            [[ -z "$f" ]] || { print -r -- "$f"; return; }
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            # A run of it, not its name inside a string: the line starts with the command, or with a sentence and then it.
            grep -qE -- '^[[:space:]]*(it(_finds_nothing)? "[^"]*"[[:space:]]+)?(zsh[[:space:]]+)?"?([^"'\'' ]*/)?'"${GENERATOR_FILE:t}"'"?[[:space:]]+--check' "${suites[@]}" 2>/dev/null \
                || print -r -- "${PARTIAL}no unit suite runs its check that a committed guide differs"
            ;;
        10)
            f="$(file_reason "$root" "${UNBACKED_FILE}")"
            [[ -z "$f" ]] || { print -r -- "$f"; return; }
            # Judging another tree must not run its code: the report is run only in this script's own checkout.
            [[ "${root:A}" == "${OWN_ROOT}" ]] || { print -r -- "${PARTIAL}the report is run only in the tool's own checkout"; return; }
            local report
            report="$(zsh "${root}/${UNBACKED_FILE}" 2>/dev/null)" || { print -r -- "${PARTIAL}the unbacked-line report failed"; return; }
            [[ "$report" == *'unbacked lines: 0'* ]] || print -r -- "${PARTIAL}the unbacked-line report is not at 0"
            ;;
    esac
}

main() {
    local root="${OWN_ROOT}" reason n
    local -i done_count=0 started=0
    while (( $# )); do
        case "$1" in
            --root) [[ -n "${2:-}" ]] || { print -u2 -r -- "vde-guide-roadmap: --root needs a directory"; return 2; }; root="$2"; shift 2 ;;
            *) print -u2 -r -- "vde-guide-roadmap: unknown argument: $1"; return 2 ;;
        esac
    done
    [[ -d "${root}" ]] || { print -u2 -r -- "vde-guide-roadmap: not a directory: ${root}"; return 2; }

    print -r -- "Roadmap: generate the guides from the test suites"
    for n in {1..10}; do
        reason="$(step_reason "${root}" "${n}")"
        if [[ -z "${reason}" ]]; then
            print -r -- "Step ${n} done: ${TITLES[n]}"
            (( ++done_count ))
        elif [[ "${reason}" == "${PARTIAL}"* ]]; then
            print -r -- "Step ${n} in progress: ${TITLES[n]} (${reason#"${PARTIAL}"})"
            (( ++started ))
        else
            print -r -- "Step ${n} not built yet: ${TITLES[n]} (${reason})"
        fi
    done
    print -r -- "Steps done: ${done_count} of 10; in progress: ${started}"
    return 0
}

main "$@"
exit $?
