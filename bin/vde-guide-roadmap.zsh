#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-guide-roadmap.zsh: report which steps of the plan to generate the guides from the test suites are done (Refs #940, #937).
#
#   vde-guide-roadmap.zsh [--root DIR]
#
# Prints one line per step, "Step N done: <title>" or "Step N not built yet: <title> (<reason>)", then "Steps done: X of 10".
# Each step is judged from the live tree, never from a stored status. A step with no artifact yet is reported as not built yet
# and never as done. The files named for steps 4, 5, 7, 9 and 10 are the paths the step is expected to produce; when a step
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
typeset -gr SKELETON_FILE='docs/guides/skeleton.md'
typeset -gr GENERATOR_FILE='bin/vde-generate-guides.zsh'
typeset -gr UNBACKED_FILE='bin/vde-unbacked-lines.zsh'
typeset -gr EMPTY_MARKER='<!-- no scenario yet -->'

# need_file ROOT FILE: prints the reason and returns 1 when ROOT/FILE does not exist.
need_file() {
    [[ -f "$1/$2" ]] && return 0
    print -r -- "no ${2}"
    return 1
}

# step_reason ROOT N: prints nothing when step N is done, else the reason it is not built yet.
step_reason() {
    local root="$1" n="$2" f
    local -a suites hits
    case "$n" in
        1)
            [[ -f "${root}/tests/lib/wiring-check.zsh" ]] || { print -r -- "no tests/lib/wiring-check.zsh"; return; }
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            hits=( ${(f)"$( (( ${#suites} )) && grep -lF 'wiring-check.zsh' -- "${suites[@]}" 2>/dev/null)"} )
            (( ${#hits} >= 8 )) || print -r -- "${#hits} suites use it, 8 needed"
            ;;
        2)
            [[ -f "${root}/docs/development/testing.md" ]] && grep -qF '### Suites read as living documentation (binding)' "${root}/docs/development/testing.md" \
                || print -r -- "no such subsection in docs/development/testing.md"
            ;;
        3)
            for f in MEMORY handoff session_handover; do
                [[ -f "${root}/.gemini/STATE/${f}.md" ]] && grep -qF '#939' "${root}/.gemini/STATE/${f}.md" && grep -qF '#941' "${root}/.gemini/STATE/${f}.md" \
                    || { print -r -- ".gemini/STATE/${f}.md does not name #939 and #941"; return; }
            done
            ;;
        4) need_file "$root" "${VOCABULARY_FILE}" ;;
        5) need_file "$root" "${FORMATTER_FILE}" ;;
        6)
            suites=( ${root}/tests/unit/*.test.zsh(N) )
            (( ${#suites} )) || { print -r -- "no unit suites"; return; }
            hits=( ${(f)"$(grep -lF 'print -r -- "Feature:' -- "${suites[@]}" 2>/dev/null)"} )
            (( ${#hits} == ${#suites} )) || print -r -- "${#hits} of ${#suites} suites converted"
            ;;
        7) need_file "$root" "${SKELETON_FILE}" ;;
        8)
            need_file "$root" "${SKELETON_FILE}" >/dev/null || { print -r -- "step 7 is not done"; return; }
            grep -qF -- "${EMPTY_MARKER}" "${root}/${SKELETON_FILE}" && print -r -- "a skeleton section has no scenario yet"
            ;;
        9) need_file "$root" "${GENERATOR_FILE}" ;;
        10)
            need_file "$root" "${UNBACKED_FILE}" >/dev/null || { print -r -- "no ${UNBACKED_FILE}"; return; }
            [[ "$(zsh "${root}/${UNBACKED_FILE}" 2>/dev/null)" == *'unbacked lines: 0'* ]] || print -r -- "the unbacked-line report is not at 0"
            ;;
    esac
}

main() {
    local root="${PWD}" reason n
    local -i done_count=0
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
        else
            print -r -- "Step ${n} not built yet: ${TITLES[n]} (${reason})"
        fi
    done
    print -r -- "Steps done: ${done_count} of 10"
    return 0
}

main "$@"
exit $?
