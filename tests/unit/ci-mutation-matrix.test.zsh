#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: the mutation job's matrix is generated from the files in tests/mutations/ (issue #983).
# Before, the workflow held one hand-written line naming every catalogue, so every branch that added a catalogue edited that
# line and conflicted with every other. Now a first job lists the files and the mutation job runs one leg per name.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g PLANNER="${ROOT}/.github/scripts/mutation-catalogues.py"
typeset -g WORKFLOW="${ROOT}/.github/workflows/vde-ci.yml"
typeset -g WORK=""

# write_catalogue_folder NAME...: a folder with one empty catalogue file per name, and a file that is not a catalogue.
write_catalogue_folder() {
    local name
    mkdir -p "${WORK}/folder"
    for name in "$@"; do : > "${WORK}/folder/${name}.mut"; done
    : > "${WORK}/folder/notes.txt"
}

# job_text JOB: the lines of one job of the workflow, from its name line to the line before the next job.
job_text() {
    awk -v job="  $1:" '$0 == job { on = 1; print; next } on && /^  [a-z][a-z0-9-]*:[[:space:]]*$/ { exit } on { print }' "${WORKFLOW}"
}

# says_exactly EXPECTED COMMAND...: the command prints exactly EXPECTED.
says_exactly() {
    local expected="$1" actual
    shift
    actual="$("$@")"
    [[ "${actual}" == "${expected}" ]] || { print -r -- "it printed: ${actual}"; return 1; }
}

# fails_saying FRAGMENT COMMAND...: the command exits with an error and its messages contain FRAGMENT.
fails_saying() {
    local fragment="$1" actual
    shift
    actual="$("$@" 2>&1)" && { print -r -- "it succeeded and printed: ${actual}"; return 1; }
    [[ "${actual}" == *"${fragment}"* ]] || { print -r -- "it printed: ${actual}"; return 1; }
}

# the_output_file_gets_the_line EXPECTED: with GITHUB_OUTPUT set, the planner appends the line to that file and prints nothing.
the_output_file_gets_the_line() {
    local expected="$1" printed
    : > "${WORK}/github-output"
    printed="$(GITHUB_OUTPUT="${WORK}/github-output" python3 -I "${PLANNER}" "${WORK}/folder")" || return 1
    [[ -z "${printed}" ]] || { print -r -- "it printed: ${printed}"; return 1; }
    [[ "$(<"${WORK}/github-output")" == "${expected}" ]] || { print -r -- "the file holds: $(<"${WORK}/github-output")"; return 1; }
}

# the_real_catalogues_are_all_listed: the planner, run on this repository, names every file in tests/mutations/.
the_real_catalogues_are_all_listed() {
    local -a files=( "${ROOT}"/tests/mutations/*.mut(N:t:r) ) listed
    local line
    line="$(cd "${ROOT}" && python3 -I "${PLANNER}")" || return 1
    listed=( ${(s:,:)${${${line#catalogues=\[}%\]}//\"/}} )
    (( ${#files} > 0 )) || { print -r -- "no catalogue files found"; return 1; }
    [[ "${(j:,:)${(o)files}}" == "${(j:,:)${(o)listed}}" ]] || { print -r -- "files: ${files}; listed: ${listed}"; return 1; }
}

the_workflow_has_no_hand_written_list() {
    ! grep -q -E '^[[:space:]]*catalogue: \[' "${WORKFLOW}" || { print -r -- "the workflow still names the catalogues by hand"; return 1; }
}

job_says() {
    local job="$1" fragment="$2"
    [[ "$(job_text "${job}")" == *"${fragment}"* ]] || { print -r -- "job ${job} lacks: ${fragment}"; return 1; }
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-ci-matrix-test-XXXXXX")" || exit 1
    trap 'rm -rf -- "${WORK}"' EXIT
    # GitHub Actions sets GITHUB_OUTPUT in every step; the planner then writes to that file and prints nothing. A suite that
    # reads what the planner prints must start without it, so it runs the same on a runner as on a developer's machine.
    unset GITHUB_OUTPUT

    feature "The mutation job runs one leg for every catalogue file, without anyone listing them by hand"

    scenario "The planner lists the catalogue files"
    write_catalogue_folder gamma alpha beta
    it "it names each catalogue file, sorted, as a JSON list" says_exactly 'catalogues=["alpha","beta","gamma"]' python3 -I "${PLANNER}" "${WORK}/folder"
    it "it writes the line to the workflow's output file when there is one" the_output_file_gets_the_line 'catalogues=["alpha","beta","gamma"]'
    it "a file that is not a catalogue is left out" says_exactly 'catalogues=["alpha","beta","gamma"]' python3 -I "${PLANNER}" "${WORK}/folder"
    it "run on this repository, it names every catalogue in tests/mutations" the_real_catalogues_are_all_listed

    scenario "The planner refuses to plan nothing"
    mkdir -p "${WORK}/empty"
    it "a folder with no catalogue fails and says so" fails_saying "no catalogue" python3 -I "${PLANNER}" "${WORK}/empty"
    it "a folder that does not exist fails and says so" fails_saying "no catalogue" python3 -I "${PLANNER}" "${WORK}/nowhere"

    scenario "The workflow runs a leg for each name the planner gives"
    it "the workflow no longer names the catalogues by hand" the_workflow_has_no_hand_written_list
    it "a job of its own runs the planner" job_says mutation-plan ".github/scripts/mutation-catalogues.py"
    it "that job hands the list on as an output" job_says mutation-plan "catalogues: \${{ steps.list.outputs.catalogues }}"
    it "the mutation job waits for the planner" job_says mutation-checks "needs: mutation-plan"
    it "the mutation job's matrix is the planner's list" job_says mutation-checks "catalogue: \${{ fromJSON(needs.mutation-plan.outputs.catalogues) }}"
    it "one failed leg does not stop the others" job_says mutation-checks "fail-fast: false"

    scenario "A planner that fails cannot leave the CI summary green"
    it "the summary waits for the planner" job_says summary "mutation-plan"
    it "the summary reads the planner's result" job_says summary "PLAN_RESULT: \${{ needs.mutation-plan.result }}"
    it "a planner that did not succeed fails the summary" job_says summary '"$PLAN_RESULT" != "success"'

    spec_summary
}
main
exit $?
