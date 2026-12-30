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
typeset -g PLANNER="${ROOT}/bin/vde-mutation-catalogues.zsh"
typeset -g WORKFLOW="${ROOT}/.github/workflows/vde-ci.yml"
typeset -g WORK=""

# write_catalogue_folder NAME...: a folder with one empty catalogue file per name, and a file that is not a catalogue.
write_catalogue_folder() {
    local name
    rm -rf "${WORK}/folder"
    mkdir -p "${WORK}/folder"
    for name in "$@"; do : > "${WORK}/folder/${name}.mut"; done
    : > "${WORK}/folder/notes.txt"
}

# job_text JOB: the lines of one job of the workflow, from its name line to the line before the next job.
job_text() {
    awk -v job="  $1:" '$0 == job { on = 1; print; next } on && /^  [a-z][a-z0-9-]*:[[:space:]]*$/ { exit } on { print }' "${WORKFLOW}"
}

# step_text JOB STEP: the lines of one step of a job, from its "- name:" line to the line before the next step.
step_text() {
    job_text "$1" | awk -v step="      - name: $2" '$0 == step { on = 1; print; next } on && /^      - name:/ { exit } on { print }'
}

# line_after JOB HEADING: the line right under HEADING (an exact line of the job), which is the value the heading holds.
line_after() {
    job_text "$1" | awk -v heading="$2" '$0 == heading { getline; print; exit }'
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

# plan_in_locale LOCALE FOLDER: runs the planner under that locale. The locale is set three ways (LC_ALL, LC_COLLATE, LANG), so a
# planner that clears LC_ALL is still sorted by this locale: a runner whose own setting is C.UTF-8 must not hide that mistake.
plan_in_locale() {
    LC_ALL="$1" LC_COLLATE="$1" LANG="$1" zsh "${PLANNER}" "$2"
}

# a_language_locale: prints en_US.utf8 when it is installed, else the first installed locale, that does not sort "Beta a-b alpha"
# (the byte order) the way C does.
a_language_locale() {
    local candidate
    for candidate in en_US.utf8 ${(f)"$(locale -a 2>/dev/null)"}; do
        [[ "${candidate}" == (C|C.*|POSIX) ]] && continue
        [[ "$(LC_ALL="${candidate}" zsh -c 'print -r -- ${(j: :)${(o)${(f)"$(print -l alpha Beta a-b)"}}}')" == "Beta a-b alpha" ]] && continue
        print -r -- "${candidate}"
        return 0
    done
    return 1
}

# the_output_file_gets_the_line EXPECTED: with GITHUB_OUTPUT set, the planner appends the line to that file and prints nothing.
the_output_file_gets_the_line() {
    local expected="$1" printed
    : > "${WORK}/github-output"
    printed="$(GITHUB_OUTPUT="${WORK}/github-output" zsh "${PLANNER}" "${WORK}/folder")" || return 1
    [[ -z "${printed}" ]] || { print -r -- "it printed: ${printed}"; return 1; }
    [[ "$(<"${WORK}/github-output")" == "${expected}" ]] || { print -r -- "the file holds: $(<"${WORK}/github-output")"; return 1; }
}

# the_real_catalogues_are_all_listed: the planner, run on this repository, names every file in tests/mutations/. The line is
# read as JSON (python3 -I), never cut at commas.
the_real_catalogues_are_all_listed() {
    local -a files=( "${ROOT}"/tests/mutations/*.mut(N:t:r) )
    local line
    line="$(cd "${ROOT}" && zsh "${PLANNER}")" || return 1
    (( ${#files} > 0 )) || { print -r -- "no catalogue files found"; return 1; }
    print -r -- "${line}" | python3 -I -c '
import json, sys
line = sys.stdin.read().strip()
assert line.startswith("catalogues="), line
listed = json.loads(line[len("catalogues="):])
files = sys.argv[1:]
if sorted(files) != listed:
    sys.exit("files: %r; listed: %r" % (sorted(files), listed))
' "${files[@]}"
}

# a_folder_of_this_many_catalogues N: a folder with N catalogue files, for the planner to refuse or accept.
a_folder_of_this_many_catalogues() {
    local -i count=$1 i
    rm -rf "${WORK}/many"
    mkdir -p "${WORK}/many"
    for (( i = 1; i <= count; i++ )); do : > "${WORK}/many/c${i}.mut"; done
}

the_workflow_has_no_hand_written_list() {
    ! grep -q -E '^[[:space:]]*catalogue: \[' "${WORKFLOW}" || { print -r -- "the workflow still names the catalogues by hand"; return 1; }
}

# the_job_has_this_line LINE JOB: one exact line of the job (its own settings, not a step's).
the_job_has_this_line() {
    job_text "$2" | grep -q -x -F "$1" || { print -r -- "job $2 lacks the line: $1"; return 1; }
}

# succeeds COMMAND...: the command exits with success.
succeeds() {
    local printed
    printed="$("$@" 2>&1)" || { print -r -- "it failed: ${printed}"; return 1; }
}

# the_step_runs COMMAND_LINE JOB STEP: the step's own run line is COMMAND_LINE.
the_step_runs() {
    local expected="$1"
    step_text "$2" "$3" | grep -q -x -F "        run: ${expected}" || { print -r -- "step $3 of job $2 does not run: ${expected}"; return 1; }
}

# the_step_has_this_line LINE JOB STEP: one exact line of the step.
the_step_has_this_line() {
    step_text "$2" "$3" | grep -q -x -F "$1" || { print -r -- "step $3 of job $2 lacks the line: $1"; return 1; }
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
    it "it names each catalogue file, sorted, as a JSON list" says_exactly 'catalogues=["alpha","beta","gamma"]' zsh "${PLANNER}" "${WORK}/folder"
    it "it writes the line to the workflow's output file when there is one" the_output_file_gets_the_line 'catalogues=["alpha","beta","gamma"]'
    it "a file that is not a catalogue is left out" says_exactly 'catalogues=["alpha","beta","gamma"]' zsh "${PLANNER}" "${WORK}/folder"
    it "run on this repository, it names every catalogue in tests/mutations" the_real_catalogues_are_all_listed
    write_catalogue_folder alpha Beta a-b
    it "the order is by byte under the C locale" says_exactly 'catalogues=["Beta","a-b","alpha"]' plan_in_locale C "${WORK}/folder"
    local language_locale
    language_locale="$(a_language_locale)"
    if [[ -n "${language_locale}" ]]; then
        it "the order is the same under a language locale (${language_locale})" says_exactly 'catalogues=["Beta","a-b","alpha"]' plan_in_locale "${language_locale}" "${WORK}/folder"
    else
        print -r -- "[SKIP] the order under a language locale: no installed locale sorts differently from C (UNVERIFIED here)"
    fi

    scenario "The planner refuses to plan what cannot run"
    mkdir -p "${WORK}/empty"
    it "a folder with no catalogue fails and says so" fails_saying "no catalogue" zsh "${PLANNER}" "${WORK}/empty"
    it "a folder that does not exist fails and says so" fails_saying "no catalogue" zsh "${PLANNER}" "${WORK}/nowhere"
    a_folder_of_this_many_catalogues 256
    it "256 catalogues are planned" succeeds zsh "${PLANNER}" "${WORK}/many"
    a_folder_of_this_many_catalogues 257
    it "257 catalogues are refused: a matrix may have 256 legs" fails_saying "more than the 256 legs" zsh "${PLANNER}" "${WORK}/many"
    write_catalogue_folder alpha 'bad"name'
    it "a name with a character outside letters, digits, dot, underscore and hyphen is refused" fails_saying "not allowed" zsh "${PLANNER}" "${WORK}/folder"
    write_catalogue_folder alpha 'caf\u00e9'
    it "a name with a non-ASCII letter is refused, under a language locale too" fails_saying "not allowed" plan_in_locale en_US.UTF-8 "${WORK}/folder"

    scenario "The workflow runs a leg for each name the planner gives"
    it "the workflow no longer names the catalogues by hand" the_workflow_has_no_hand_written_list
    it "the plan job's listing step runs the planner" the_step_runs "zsh bin/vde-mutation-catalogues.zsh" mutation-plan "List the catalogue files"
    it "that step has the id the job's output reads" the_step_has_this_line "        id: list" mutation-plan "List the catalogue files"
    it "the plan job's output is the listing step's output" says_exactly '      catalogues: ${{ steps.list.outputs.catalogues }}' line_after mutation-plan "    outputs:"
    it "the mutation job waits for the planner" the_job_has_this_line "    needs: mutation-plan" mutation-checks
    it "the mutation job's matrix is the planner's list" says_exactly '        catalogue: ${{ fromJSON(needs.mutation-plan.outputs.catalogues) }}' line_after mutation-checks "      matrix:"
    it "one failed leg does not stop the others" says_exactly '      fail-fast: false' line_after mutation-checks "    strategy:"

    scenario "A planner that fails cannot leave the CI summary green"
    it "the summary waits for the planner" the_job_has_this_line "    needs: [lint, sovereign-tests, mutation-plan, mutation-checks, image-build]" summary
    it "the summary reads the planner's result" the_step_has_this_line '          PLAN_RESULT: ${{ needs.mutation-plan.result }}' summary "Display CI Summary"
    it "a planner that did not succeed fails the summary" the_step_has_this_line '             [[ "$PLAN_RESULT" != "success" ]] || \' summary "Display CI Summary"

    spec_summary
}
main
exit $?
