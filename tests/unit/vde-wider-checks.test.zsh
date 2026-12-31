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

# Unit tests: bin/vde-wider-checks.zsh (issue #996). The tool runs the six checks that are run before a push, always all of
# them, and shows why a step failed where it failed. These scenarios run the real tool on a fixture tree whose six step
# scripts are stand-ins: each prints what a file beside it says and exits with the status that file gives.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g TOOL="${ROOT}/bin/vde-wider-checks.zsh"
typeset -g FIX="" SCRATCH="" OUT=""
typeset -gi RC=0
typeset -ga STEP_SCRIPTS=( vde-enforce-uap.zsh vde-indent-check.zsh vde-mutate.zsh vde-run-touched-suites.zsh vde-gospel-audit.zsh vde-test-size.zsh )

# A fixture tree: the six step scripts, and two catalogue files. A stand-in prints the lines in .out-<its name> (if any) and
# exits with the number in .rc-<its name> (0 when there is none), so a scenario sets those two files and runs the tool.
build_the_fixture() {
    local script
    mkdir -p "${FIX}/bin" "${FIX}/tests/mutations"
    print -r -- x > "${FIX}/tests/mutations/a.mut"
    print -r -- x > "${FIX}/tests/mutations/b.mut"
    for script in "${STEP_SCRIPTS[@]}"; do
        print -r -- '#!/usr/bin/env zsh
cat "${0:A:h:h}/.out-${0:t}" 2>/dev/null
exit "$(cat "${0:A:h:h}/.rc-${0:t}" 2>/dev/null || print 0)"' > "${FIX}/bin/${script}"
    done
}

make_a_step_fail() {      # make_a_step_fail <script> <exit code> [<output line>...]
    local script="$1" exit_code="$2"
    shift 2
    print -r -- "${exit_code}" > "${FIX}/.rc-${script}"
    (( $# )) && print -rl -- "$@" > "${FIX}/.out-${script}"
    return 0
}

make_every_step_pass() {
    rm -f -- "${FIX}"/.rc-*(N) "${FIX}"/.out-*(N)
    print -r -- "all clear" > "${FIX}/.out-vde-test-size.zsh"
}

run_the_tool() {          # run_the_tool [<tool argument>...]
    OUT="$(TMPDIR="${SCRATCH}" zsh "${TOOL}" --root "${FIX}" "$@" 2>&1)"
    RC=$?
}

the_tool_exited_with() {
    (( RC == $1 )) && return 0
    print -r -- "exit ${RC}, expected ${1}: ${OUT[1,300]}"
    return 1
}

the_output_has_the_line() {
    [[ "${OUT}" == *"$1"* ]] && return 0
    print -r -- "the output does not hold: ${1}"
    print -r -- "${OUT[1,400]}"
    return 1
}

the_output_lacks() {
    [[ "${OUT}" != *"$1"* ]] && return 0
    print -r -- "the output holds: ${1}"
    return 1
}

six_steps_passed() {
    local line
    local -i count=0
    for line in "${(@f)OUT}"; do [[ "${line}" == "PASS "* ]] && count+=1; done
    (( count == 6 )) && return 0
    print -r -- "${count} steps passed, expected 6: ${OUT[1,400]}"
    return 1
}

nothing_is_left_in_the_scratch_folder() {
    local -a left=( "${SCRATCH}"/*(DN) )
    (( ${#left} == 0 )) && return 0
    print -r -- "left behind: ${left:t}"
    return 1
}

main() {
    FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-fix-XXXXXX")" || exit 1
    SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-wider-tmp-XXXXXX")" || exit 1
    trap 'rm -rf -- "${FIX}" "${SCRATCH}"' EXIT
    [[ -f "${TOOL}" ]] || { print -r -- "the tool is missing: ${TOOL}"; exit 1; }
    build_the_fixture

    feature "The wider checks run as one command and show why a step failed"

    scenario "When every step passes"
    make_every_step_pass
    run_the_tool
    it "the tool exits 0" the_tool_exited_with 0
    it "all six steps are reported as passed" six_steps_passed
    it "a passing step shows the last line of its output" the_output_has_the_line "all clear"
    it "the last line says no step failed" the_output_has_the_line "0 failed"
    it "nothing is left in the scratch folder" nothing_is_left_in_the_scratch_folder

    scenario "When a step fails, its whole output is shown"
    make_every_step_pass
    make_a_step_fail vde-enforce-uap.zsh 1 "first line, nothing special" "[UAP-ERROR] Missing or invalid tag in lines 2-3 of x.mut." "last line, also nothing special"
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the failing step is named with its exit status" the_output_has_the_line "FAIL sovereign-audit (exit 1)"
    it "the error line is shown" the_output_has_the_line "Missing or invalid tag in lines 2-3 of x.mut."
    it "a line that no filter would pick is shown too" the_output_has_the_line "first line, nothing special"
    it "the last line of the output is shown" the_output_has_the_line "last line, also nothing special"
    it "the other five steps still ran" the_output_has_the_line "PASS test-size"
    it "the last line says one step failed" the_output_has_the_line "1 failed"
    it "nothing is left in the scratch folder" nothing_is_left_in_the_scratch_folder

    scenario "When a step fails and prints nothing"
    make_every_step_pass
    make_a_step_fail vde-indent-check.zsh 3
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the failing step is named with its exit status" the_output_has_the_line "FAIL indentation (exit 3)"
    it "the report says the step printed nothing" the_output_has_the_line "the step printed nothing"

    scenario "When a step's script is missing"
    make_every_step_pass
    rm -f "${FIX}/bin/vde-gospel-audit.zsh"
    run_the_tool
    it "the tool exits 1" the_tool_exited_with 1
    it "the step is reported as failed, never as passed" the_output_has_the_line "FAIL gospel-audit"
    it "the report says the script is missing" the_output_has_the_line "vde-gospel-audit.zsh is missing"
    build_the_fixture

    scenario "When a catalogue no longer applies"
    make_every_step_pass
    make_a_step_fail vde-mutate.zsh 1 "STALE EXAMPLE-MUTANT (b.mut:1): the text it matches is not in the file"
    run_the_tool
    it "the catalogues step fails and shows the stale mutant" the_output_has_the_line "STALE EXAMPLE-MUTANT"

    scenario "When only some steps are asked for"
    make_every_step_pass
    run_the_tool --only indentation,test-size
    it "the tool exits 0" the_tool_exited_with 0
    it "the steps asked for ran" the_output_has_the_line "PASS indentation"
    it "a step not asked for did not run" the_output_lacks "sovereign-audit"
    run_the_tool --only no-such-step
    it "a step name the tool does not know is a usage error (exit 2)" the_tool_exited_with 2

    spec_summary
}
main
exit $?
