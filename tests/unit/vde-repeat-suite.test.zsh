#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: bin/vde-repeat-suite.zsh (issue #967, found while chasing the intermittent failure in #962).
# The tool runs one unit suite again and again, each time in a fresh scratch HOME and TMPDIR, and says for every failed run
# what failed first, so a failure that shows once in twenty CI runs can be caught on purpose and read.
# These scenarios run the REAL tool on small fixture suites whose behaviour is known by construction.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g TOOL="${ROOT}/bin/vde-repeat-suite.zsh"
typeset -g WORK="" TOOL_OUT="" TOOL_ERR="" TOOL_RC=0

# The fixture suites: one that always passes, one that fails only on its second run, one that stops on an error
# without any FAIL line, and one that runs longer than the deadline we give it.
write_fixture_suites() {
    print -r -- $'#!/usr/bin/env zsh\nprint -r -- "    [PASS] it works"' > "${WORK}/always-passes.test.zsh"
    cat > "${WORK}/fails-on-its-second-run.test.zsh" <<'FIXTURE'
#!/usr/bin/env zsh
print -r -- x >> "${REPEAT_FIXTURE_COUNTER}"
if (( $(wc -l < "${REPEAT_FIXTURE_COUNTER}") == 2 )); then
    print -r -- "    [FAIL] the second run breaks"
    exit 1
fi
print -r -- "    [PASS] it works"
FIXTURE
    print -r -- $'#!/usr/bin/env zsh\nprint -r -- "starting"\nprint -r -- "error: the lock directory is missing"\nexit 3' > "${WORK}/stops-on-an-error.test.zsh"
    print -r -- $'#!/usr/bin/env zsh\nzmodload zsh/zselect\nzselect -t 500' > "${WORK}/runs-too-long.test.zsh"
}

# run_tool ARGS...: runs the real tool, keeping what it printed and how it ended.
run_tool() {
    TOOL_OUT="$(env TMPDIR="${WORK}/tmp" REPEAT_FIXTURE_COUNTER="${WORK}/counter" zsh "${TOOL}" "$@" 2>"${WORK}/stderr")"
    TOOL_RC=$?
    TOOL_ERR="$(<"${WORK}/stderr")"
}

output_says() {
    [[ "${TOOL_OUT}" == *"$1"* ]] || { print -r -- "the output was: ${TOOL_OUT}"; return 1; }
}

error_output_says() {
    [[ "${TOOL_ERR}" == *"$1"* ]] || { print -r -- "the error output was: ${TOOL_ERR}"; return 1; }
}

nothing_was_printed_to_stdout() {
    [[ -z "${TOOL_OUT}" ]] || { print -r -- "the output was: ${TOOL_OUT}"; return 1; }
}

the_tool_ended_with() {
    (( TOOL_RC == $1 )) || { print -r -- "the exit status was ${TOOL_RC}, not $1"; return 1; }
}

no_scratch_directory_was_left_behind() {
    local leftovers
    leftovers="$(ls -A "${WORK}/tmp")"
    [[ -z "${leftovers}" ]] || { print -r -- "left behind: ${leftovers}"; return 1; }
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-repeat-test-XXXXXX")" || exit 1
    trap 'rm -rf -- "${WORK}"' EXIT
    mkdir -p "${WORK}/tmp"
    write_fixture_suites

    feature "A suite that fails now and then is run again and again until its failure shows"

    scenario "A suite that always passes"
    run_tool --runs 3 "${WORK}/always-passes.test.zsh"
    it "every run is reported as passed" output_says "run 3 of 3: passed"
    it "the summary says that no run failed" output_says "3 runs, 0 failed"
    it "the tool ends with status 0" the_tool_ended_with 0

    scenario "A suite that fails on its second run only"
    : > "${WORK}/counter"
    run_tool --runs 3 "${WORK}/fails-on-its-second-run.test.zsh"
    it "the first run is reported as passed" output_says "run 1 of 3: passed"
    it "the second run is reported as failed with its exit status" output_says "run 2 of 3: FAILED (exit 1)"
    it "the failed run names the check that failed first" output_says "first failure: [FAIL] the second run breaks"
    it "the third run is reported as passed" output_says "run 3 of 3: passed"
    it "the summary says that one run failed" output_says "3 runs, 1 failed"
    it "the tool ends with status 1" the_tool_ended_with 1

    scenario "A suite that stops on an error and prints no FAIL line"
    run_tool --runs 1 "${WORK}/stops-on-an-error.test.zsh"
    it "the failed run is reported with its exit status" output_says "run 1 of 1: FAILED (exit 3)"
    it "the failed run shows the end of the output instead" output_says "the lock directory is missing"

    scenario "A suite that runs longer than the deadline"
    VDE_REPEAT_TIMEOUT=1 run_tool --runs 1 "${WORK}/runs-too-long.test.zsh"
    it "the run is stopped and reported as failed with exit status 124" output_says "run 1 of 1: FAILED (exit 124)"

    scenario "The tool is used the wrong way"
    run_tool
    it "no suite given: usage goes to the error output, nothing to stdout, status 2" the_tool_ended_with 2
    it "no suite given: the error output shows the usage" error_output_says "usage:"
    it "no suite given: nothing is printed to stdout" nothing_was_printed_to_stdout
    run_tool --runs 0 "${WORK}/always-passes.test.zsh"
    it "zero runs is refused with status 2" the_tool_ended_with 2
    run_tool --runs many "${WORK}/always-passes.test.zsh"
    it "a run count that is not a number is refused with status 2" the_tool_ended_with 2
    run_tool "${WORK}/there-is-no-such-suite.test.zsh"
    it "a suite that does not exist is refused with status 2" the_tool_ended_with 2
    it "a suite that does not exist is named in the error output" error_output_says "there-is-no-such-suite"

    scenario "The tool cleans up after itself"
    run_tool --runs 2 "${WORK}/always-passes.test.zsh"
    it "no scratch directory is left in the temporary directory" no_scratch_directory_was_left_behind

    spec_summary
}
main
exit $?
