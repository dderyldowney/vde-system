#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-wider-checks.zsh: the checks run before a push, as one command (issue #996).
#
# Usage: vde-wider-checks.zsh [--root DIR] [--only STEP[,STEP...]]
#   --root DIR   the repository to check (default: the repository the current directory is in, else the one this script is in).
#   --only STEPS the steps to run, a comma-separated list of names (default: all six).
#
# The steps, always run in this order and always all of them (a failing step does not stop the next one):
#   sovereign-audit   bin/vde-enforce-uap.zsh
#   indentation       bin/vde-indent-check.zsh
#   catalogues        bin/vde-mutate.zsh --check on every catalogue in tests/mutations
#   touched-suites    bin/vde-run-touched-suites.zsh --run
#   gospel-audit      bin/vde-gospel-audit.zsh
#   test-size         bin/vde-test-size.zsh
#
# Each step's output is kept in a log file in a scratch folder that is removed when the tool ends, however it ends. A passing
# step prints PASS and the last line of its output. A failing step prints FAIL with its exit status and then its whole output,
# nothing left out (only terminal colour codes are dropped); a step that printed nothing says so. A step whose script is
# missing fails: it is never counted as passed. The last line says how many steps failed.
#
# Exit codes: 0 no step failed, 1 a step failed, 2 usage error.

typeset -g _VDE_SELF="${0:A}"
typeset -g ROOT="" LOGS=""
typeset -gi FAILED=0
typeset -ga STEP_NAMES=( sovereign-audit indentation catalogues touched-suites gospel-audit test-size )
typeset -gA STEP_SCRIPT=(
    sovereign-audit vde-enforce-uap.zsh
    indentation     vde-indent-check.zsh
    catalogues      vde-mutate.zsh
    touched-suites  vde-run-touched-suites.zsh
    gospel-audit    vde-gospel-audit.zsh
    test-size       vde-test-size.zsh
)
# The folder is removed here, at the top level of the script: zsh runs a trap set inside a function when that function returns.
trap '[[ -n "${LOGS}" ]] && rm -rf -- "${LOGS}"' EXIT

usage() {
    print -u2 -r -- "usage: vde-wider-checks.zsh [--root DIR] [--only STEP[,STEP...]]"
    print -u2 -r -- "steps: ${(j:, :)STEP_NAMES}"
}

# The repository the current directory is in, else the one this script belongs to.
default_root() {
    git rev-parse --show-toplevel 2>/dev/null || print -r -- "${_VDE_SELF:h:h}"
}

# Without terminal colour codes: the only change made to a step's output.
without_colour() {
    sed 's/\x1b\[[0-9;]*m//g' "$1"
}

# Runs one step's script, from the repository root, with its output in the log. Prints nothing; returns the script's status.
# The caller's Git variables are removed so a check looks at ROOT and never at the repository the caller is in, and the
# Sovereign Audit refreshes its base branch the way the push gate runs it.
run_the_script() {
    local name="$1" script="${ROOT}/bin/${STEP_SCRIPT[$1]}"
    local -a catalogues=( "${ROOT}"/tests/mutations/*.mut(N) )
    local -a environment=( env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_COMMON_DIR )
    [[ "${name}" == sovereign-audit ]] && environment+=( VDE_SHIB_REFRESH_BASE=1 )
    case "${name}" in
        catalogues)     ( cd "${ROOT}" && "${environment[@]}" zsh "${script}" --check "${catalogues[@]}" ) ;;
        touched-suites) ( cd "${ROOT}" && "${environment[@]}" zsh "${script}" --run ) ;;
        *)              ( cd "${ROOT}" && "${environment[@]}" zsh "${script}" ) ;;
    esac
}

report_a_pass() {
    local name="$1" last_line
    last_line="$(without_colour "${LOGS}/${name}.log" | grep -v '^[[:space:]]*$' | tail -n 1)"
    if [[ -n "${last_line}" ]]; then print -r -- "PASS ${name}: ${last_line}"; else print -r -- "PASS ${name}"; fi
}

report_a_failure() {
    local name="$1" step_status="$2" log="${LOGS}/${1}.log"
    print -r -- "FAIL ${name} (exit ${step_status})"
    if [[ -s "${log}" ]]; then
        without_colour "${log}" | sed 's/^/    /'
    else
        print -r -- "    the step printed nothing"
    fi
}

run_a_step() {
    local name="$1" script="${STEP_SCRIPT[$1]}" step_status
    if [[ ! -f "${ROOT}/bin/${script}" ]]; then
        FAILED+=1
        print -r -- "FAIL ${name} (not run)"
        print -r -- "    bin/${script} is missing"
        return 0
    fi
    # Tested in an if, so a failing step never ends the tool when it is run with errors fatal (zsh -e).
    if run_the_script "${name}" > "${LOGS}/${name}.log" 2>&1; then step_status=0; else step_status=$?; fi
    if (( step_status == 0 )); then
        report_a_pass "${name}"
    else
        FAILED+=1
        report_a_failure "${name}" "${step_status}"
    fi
}

main() {
    local -a steps=( "${STEP_NAMES[@]}" ) asked=()
    local name
    while (( $# )); do
        case "$1" in
            --root) (( $# >= 2 )) || { usage; return 2; }; ROOT="$2"; shift 2 ;;
            --only) (( $# >= 2 )) || { usage; return 2; }; asked=( "${(@s:,:)2}" ); shift 2 ;;
            *)      usage; return 2 ;;
        esac
    done
    if (( ${#asked} )); then
        for name in "${asked[@]}"; do
            (( ${STEP_NAMES[(Ie)${name}]} )) || { print -u2 -r -- "unknown step: ${name}"; usage; return 2; }
        done
        steps=( "${asked[@]}" )
    fi
    [[ -n "${ROOT}" ]] || ROOT="$(default_root)"
    [[ -d "${ROOT}" ]] || { print -u2 -r -- "not a directory: ${ROOT}"; return 2; }
    ROOT="${ROOT:A}"
    LOGS="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-XXXXXX")" || return 2

    print -r -- "checking ${ROOT}"
    for name in "${steps[@]}"; do run_a_step "${name}"; done
    print -r -- "wider checks: ${FAILED} failed of ${#steps} steps"
    (( FAILED == 0 ))
}
main "$@"
exit $?
