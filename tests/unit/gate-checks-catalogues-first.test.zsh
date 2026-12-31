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

# Unit tests: the push gate checks every mutation catalogue first (issue #995).
# A stale mutant (a line it matches was edited) used to be found inside the Sovereign suite, minutes into the gate. The check
# (bin/vde-mutate.zsh --check) reads files only and takes about a second, so the gate runs it before any other step. These
# scenarios run the real gate script and the real mutation tool on a small fixture tree: a widget file, a catalogue with one
# mutant, and stand-ins for the audit and the suite runner that note when they are started.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g FIX="" OUT=""
typeset -gi RC=0

build_the_fixture() {
    local lib_file
    mkdir -p "${FIX}/githooks" "${FIX}/lib" "${FIX}/bin" "${FIX}/.stubs" "${FIX}/callerhome" "${FIX}/tests/unit" \
        "${FIX}/tests/mutations" "${FIX}/tests/features/core-infrastructure"
    cp "${ROOT}/githooks/gate-tree.zsh" "${FIX}/githooks/"
    cp "${ROOT}/bin/vde-mutate.zsh" "${FIX}/bin/"
    for lib_file in vde-test-env vde-gate-commits vde-junit-timing vde-gate-history vde-security-dir; do
        cp "${ROOT}/lib/${lib_file}" "${FIX}/lib/"
    done
    print -r -- 'feature stub' > "${FIX}/tests/features/core-infrastructure/proof-of-life-the-contract.feature"
    print -r -- 'echo widget' > "${FIX}/lib/widget"
    print -r -- '#!/usr/bin/env zsh' > "${FIX}/tests/unit/widget.test.zsh"
    printf 'WIDGET-GREETING\tlib/widget\techo widget\techo gadget\ttests/unit/widget.test.zsh\n' > "${FIX}/tests/mutations/widget.mut"
    # The audit and the suite runner pass, and each writes its name to .order when it is started.
    print -r -- '#!/usr/bin/env zsh
print audit >> "${0:A:h:h}/.order"
exit 0' > "${FIX}/bin/vde-enforce-uap.zsh"
    print -r -- '#!/usr/bin/env zsh
print suite >> "${0:A:h:h}/.order"
print "all suites passed"; exit 0' > "${FIX}/tests/run-sovereign-tests.zsh"
    # python3 stands in for behave: the Proof of Life passes.
    print -r -- '#!/usr/bin/env zsh
exit 0' > "${FIX}/.stubs/python3"
    chmod +x "${FIX}/.stubs/python3"
    ( cd "${FIX}" && git init -q . ) || exit 1
}

run_the_gate() {
    rm -f "${FIX}/.order"
    OUT="$(cd "${FIX}" && PATH="${FIX}/.stubs:${PATH}" zsh githooks/gate-tree.zsh full < /dev/null 2>&1)"
    RC=$?
}

the_gate_failed() {
    (( RC != 0 )) && return 0
    print -r -- "the gate passed (exit 0)"
    return 1
}

the_gate_passed() {
    (( RC == 0 )) && return 0
    print -r -- "the gate failed (exit ${RC}): ${OUT[1,300]}"
    return 1
}

the_output_names() {
    [[ "${OUT}" == *"$1"* ]] && return 0
    print -r -- "the output does not name ${1}: ${OUT[1,300]}"
    return 1
}

the_output_does_not_name() {
    [[ "${OUT}" != *"$1"* ]] && return 0
    print -r -- "the output names ${1}"
    return 1
}

no_other_step_was_started() {
    [[ ! -e "${FIX}/.order" ]] && return 0
    print -r -- "these steps were started: ${(j: :)${(f)"$(<"${FIX}/.order")"}}"
    return 1
}

the_audit_and_the_suite_ran_in_that_order() {
    local order="${(j: :)${(f)"$(<"${FIX}/.order" 2>/dev/null)"}}"
    [[ "${order}" == "audit suite" ]] && return 0
    print -r -- "the steps ran as: ${order:-none}"
    return 1
}

the_catalogue_step_comes_before_the_audit() {
    local before_audit="${OUT%%Running Sovereign Audit*}"
    [[ "${OUT}" == *"Running Sovereign Audit"* && "${before_audit}" == *"Mutation catalogues"* ]] && return 0
    print -r -- "the catalogue step is not named before the audit: ${OUT[1,300]}"
    return 1
}

# The CI test job: its step that checks the catalogues is named before the step that runs the Sovereign Audit.
ci_checks_the_catalogues_before_the_audit() {
    local job="${"$(<"${ROOT}/.github/workflows/vde-ci.yml")"#*$'\n'  sovereign-tests:}"
    job="${job%%$'\n'  mutation-plan:*}"
    [[ "${job}" == *"bin/vde-mutate.zsh --check"* ]] || { print -r -- "the test job does not run bin/vde-mutate.zsh --check"; return 1; }
    [[ "${job%%bin/vde-mutate.zsh --check*}" != *"bin/vde-enforce-uap.zsh"* ]] && return 0
    print -r -- "the check comes after the Sovereign Audit step"
    return 1
}

# The pre-push hook names the failed step from the gate's exit status (lib/vde-gate-commits).
the_exit_status_names_the_catalogue_step() {
    local named="$(zsh -c 'source "$1/lib/vde-gate-commits" && vde_gate_step_name "$2"' _ "${ROOT}" "${RC}")"
    [[ "${named}" == "the mutation catalogues" ]] && return 0
    print -r -- "exit status ${RC} is reported as: ${named}"
    return 1
}

# The text of one CI job, from its header line up to the next job's header line.
ci_job_text() {
    local workflow="$(<"${ROOT}/.github/workflows/vde-ci.yml")"
    local job="${workflow#*$'\n'  $1:}"
    print -r -- "${job%%$'\n'  $2:*}"
}

ci_checks_the_catalogues_before_the_lint_tools_are_set_up() {
    local job="$(ci_job_text sovereign-tests mutation-plan)"
    [[ "${job%%bin/vde-mutate.zsh --check*}" != *"actions/lint-tools"* ]] && return 0
    print -r -- "the check comes after the step that sets up the lint tools"
    return 1
}

ci_plan_job_checks_the_catalogues_before_it_lists_them() {
    local job="$(ci_job_text mutation-plan mutation-checks)"
    [[ "${job}" == *"bin/vde-mutate.zsh --check"* ]] || { print -r -- "the plan job does not run the check"; return 1; }
    [[ "${job%%bin/vde-mutate.zsh --check*}" != *"bin/vde-mutation-catalogues.zsh"* ]] && return 0
    print -r -- "the plan job lists the catalogues before it checks them"
    return 1
}

# The documentation of the gate and of the tool says what the gate now does.
the_gate_header_names_the_catalogue_step() {
    local header="$(sed -n '1,25p' "${ROOT}/githooks/gate-tree.zsh")"
    if [[ "${header}" != *"every mutation catalogue still applies"* ]]; then
        print -r -- "the header of githooks/gate-tree.zsh does not name the catalogue step"
        return 1
    fi
    [[ "${header}" == *"8 mutation catalogues"* ]] && return 0
    print -r -- "the header of githooks/gate-tree.zsh does not name the catalogue step and its exit code 8"
    return 1
}

the_tool_does_not_say_it_is_missing_from_the_gate() {
    [[ "$(<"${ROOT}/bin/vde-mutate.zsh")" != *"not in the pre-push gate"* ]] && return 0
    print -r -- "bin/vde-mutate.zsh still says it is not in the pre-push gate"
    return 1
}

main() {
    FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-gate-first-XXXXXX")" || exit 1
    trap 'rm -rf -- "${FIX}"' EXIT
    build_the_fixture

    feature "The push gate checks every mutation catalogue before anything else"

    scenario "A catalogue that has gone stale stops the gate at once"
    print -r -- 'echo changed' > "${FIX}/lib/widget"
    run_the_gate
    it "the gate fails" the_gate_failed
    it "the output names the stale mutant" the_output_names WIDGET-GREETING
    it "no other step was started" no_other_step_was_started
    it "the exit status names the mutation catalogues, not the audit" the_exit_status_names_the_catalogue_step

    scenario "A catalogue that still applies lets the gate carry on"
    print -r -- 'echo widget' > "${FIX}/lib/widget"
    run_the_gate
    it "the gate passes" the_gate_passed
    it "the catalogue step is named before the Sovereign Audit" the_catalogue_step_comes_before_the_audit
    it "the audit and then the suite ran" the_audit_and_the_suite_ran_in_that_order

    scenario "A tree with no catalogues is not held up"
    rm -rf "${FIX}/tests/mutations"
    run_the_gate
    it "the gate passes" the_gate_passed
    it "the output does not name the catalogue step" the_output_does_not_name "Mutation catalogues"

    scenario "The CI test job does the same"
    it "the check comes before the Sovereign Audit step" ci_checks_the_catalogues_before_the_audit
    it "the check comes before the lint tools are set up" ci_checks_the_catalogues_before_the_lint_tools_are_set_up
    it "the plan job checks the catalogues before it lists them, so no catalogue job starts on a stale one" \
        ci_plan_job_checks_the_catalogues_before_it_lists_them

    scenario "The documentation says what the gate does"
    it "the header of the gate script names the catalogue step and its exit code" \
        the_gate_header_names_the_catalogue_step
    it "the mutation tool does not say it is missing from the gate" the_tool_does_not_say_it_is_missing_from_the_gate

    spec_summary
}
main
exit $?
