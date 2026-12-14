#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for bin/vde-lint-yaml.zsh (Refs #782, adoption step 3). The tool runs actionlint over the tracked
# workflow files and yamllint over every tracked YAML file, and fails on an error of either. This suite runs the REAL
# tools on fixture repositories (one violating fixture per kind) and on the real repository, and judges the tool's exit
# status and output ("Well documented, empirically tested"). A shim stands in for a tool only to prove the tool fails
# closed when one is missing.
#   exit 0 clean; 1 a tool reported an error; 2 usage error; 3 a required tool is missing.
# T13 and T14 pin the CI wiring (a blocking step, the tools installed in both jobs that need them, a pinned version).

typeset -r ROOT="${0:A:h:h:h}"
typeset -r TOOL="${ROOT}/bin/vde-lint-yaml.zsh"
typeset -r CI="${ROOT}/.github/workflows/vde-ci.yml"
typeset -r ACTION="${ROOT}/.github/actions/lint-tools/action.yml"
typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -n -P -- "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

source "${ROOT}/lib/vde-gate-commits" || exit 1

typeset SCRATCH
SCRATCH="$(mktemp -d "$(vde_test_env_dir)/lint-yaml.XXXXXX")" || exit 1
[[ -d "${SCRATCH}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${SCRATCH}"' EXIT

# git inside a fixture, with the caller's git environment scrubbed (the push gate runs this suite from a hook)
fxgit() { env "${_VDE_GATE_SCRUB[@]}" git "$@"; }

# a clean workflow and a workflow with one actionlint error (an expression naming a property that does not exist)
typeset -r WF_OK=$'name: ok\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi\n'
typeset -r WF_BAD=$'name: bad\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo ${{ github.evnt.name }}\n'

# mkrepo <name> <path> <content> [<path> <content> ...]: a git repository holding the given files, all staged
mkrepo() {
    typeset name="$1" rel; shift
    mkdir -p -- "${SCRATCH}/${name}"
    fxgit -C "${SCRATCH}/${name}" init -q || return 1
    while (( $# >= 2 )); do
        rel="$1"
        mkdir -p -- "${SCRATCH}/${name}/${rel:h}"
        print -rn -- "$2" > "${SCRATCH}/${name}/${rel}"
        shift 2
    done
    fxgit -C "${SCRATCH}/${name}" add -A
}

typeset OUT="" RC=0
run_tool() { OUT="$(zsh "${TOOL}" "$@" 2>&1)"; RC=$?; }

# expect <id> <wanted rc> <wanted output fragment or empty> <tool args...>
expect() {
    typeset id="$1" want_rc="$2" want_out="$3"; shift 3
    test_start "${id}"
    run_tool "$@"
    if (( RC != want_rc )); then test_fail "${id}" "exit ${RC}, wanted ${want_rc}; output: ${OUT}"
    elif [[ -n "${want_out}" && "${OUT}" != *"${want_out}"* ]]; then test_fail "${id}" "output lacks '${want_out}': ${OUT}"
    else test_pass "${id}"; fi
}

main() {
    # a fixture must exist before a test judges it
    test_start "T0: the tool exists"
    if [[ -f "${TOOL}" ]]; then test_pass "T0: the tool exists"; else test_fail "T0" "${TOOL} is missing"; fi

    # T1: the real repository is clean (the same judgement CI makes)
    expect "T1: the real repository passes (no actionlint error, no yamllint error)" 0 ""

    # T2: one violating fixture per kind
    mkrepo wf-bad .github/workflows/bad.yml "${WF_BAD}"
    expect "T2a: an actionlint error in a workflow fails and names the file, the line and the property" 1 "bad.yml:7" --root "${SCRATCH}/wf-bad"
    expect "T2b: ... and the finding is the property check" 1 'property "evnt"' --root "${SCRATCH}/wf-bad"
    mkrepo yl-bad config.yml $'a: 1   \nb: 2\n'
    expect "T2c: a yamllint error in a non-workflow file fails and names the rule" 1 "trailing-spaces" --root "${SCRATCH}/yl-bad"
    mkrepo yl-syntax config.yml $'a: [1, 2\n'
    expect "T2d: a YAML syntax error fails" 1 "syntax" --root "${SCRATCH}/yl-syntax"
    mkrepo yl-ext conf/x.yaml $'a: 1   \n'
    expect "T2e: a .yaml file is judged like a .yml file" 1 "trailing-spaces" --root "${SCRATCH}/yl-ext"
    mkrepo wf-yl .github/workflows/ok.yml $'name: ok\non: push\njobs:\n  a:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo hi   \n'
    expect "T2f: a yamllint error inside a workflow file fails too" 1 "trailing-spaces" --root "${SCRATCH}/wf-yl"

    # T3: what must pass
    mkrepo ok .github/workflows/ok.yml "${WF_OK}" plain.yml $'a: 1\n'
    expect "T3a: a clean workflow and a plain YAML file pass (actionlint is not run on the plain file)" 0 "" --root "${SCRATCH}/ok"
    mkrepo warn-only .github/workflows/w.yml "${WF_OK}"
    test_start "T3b: warnings alone do not fail and are not printed"
    run_tool --root "${SCRATCH}/warn-only"
    if (( RC == 0 )) && [[ "${OUT}" != *warning* ]]; then test_pass "T3b: warnings alone do not fail and are not printed"
    else test_fail "T3b" "exit ${RC}, output: ${OUT}"; fi
    mkrepo tmpl templates/t.yml $'a: {{ placeholder }}\nb: [\n' ok.yml $'a: 1\n'
    expect "T3c: a file under templates/ (placeholders, not YAML) is not judged" 0 "" --root "${SCRATCH}/tmpl"
    mkrepo ignored ok.yml $'a: 1\n' .gitignore $'loose.yml\n'
    print -rn -- $'a: 1   \n' > "${SCRATCH}/ignored/loose.yml"
    expect "T3d: a file git ignores is not judged" 0 "" --root "${SCRATCH}/ignored"
    mkrepo untracked ok.yml $'a: 1\n'
    print -rn -- $'a: 1   \n' > "${SCRATCH}/untracked/new.yml"
    expect "T3d2: a new file not yet staged is judged (a new workflow is linted before it is added)" 1 "trailing-spaces" --root "${SCRATCH}/untracked"
    # yamllint's own default allows 80 columns as an error; the repository's .yamllint.yml allows 120 as a warning. A fixture
    # root holds no config of its own, so only the tool passing the repository's config explicitly passes this line.
    mkrepo longline config.yml "key: ${(l:100::x:)}"$'\n'
    expect "T3f: the repository's yamllint config applies to any root (a 100-column line is a warning, not an error)" 0 "" --root "${SCRATCH}/longline"
    mkrepo deleted ok.yml $'a: 1\n' gone.yml $'a: 1\n'
    rm -f -- "${SCRATCH}/deleted/gone.yml"
    expect "T3e: a tracked file deleted from the work tree is skipped, not passed to the tools" 0 "" --root "${SCRATCH}/deleted"

    # T4: the tracked set is read from git whatever git environment the caller has (the push gate runs from a hook)
    # The decoy: an inherited GIT_DIR and GIT_WORK_TREE name another work tree. Unscrubbed, git answers for the decoy and the
    # tool refuses the fixture as "not the top of a git work tree" (exit 2); scrubbed, it judges the fixture (exit 1).
    test_start "T4: an inherited GIT_DIR and GIT_WORK_TREE do not redirect the tool to another work tree"
    mkdir -p -- "${SCRATCH}/decoy"
    OUT="$(env GIT_DIR="${SCRATCH}/ok/.git" GIT_WORK_TREE="${SCRATCH}/decoy" zsh "${TOOL}" --root "${SCRATCH}/yl-bad" 2>&1)"; RC=$?
    if (( RC == 1 )) && [[ "${OUT}" == *trailing-spaces* ]]; then test_pass "T4: an inherited GIT_DIR and GIT_WORK_TREE do not redirect the tool to another work tree"
    else test_fail "T4" "exit ${RC}, wanted 1 with trailing-spaces; output: ${OUT}"; fi

    # T5: fail closed when a tool is missing. PATH holds only git, plus a shim for the tool that is "installed".
    typeset -r GITBIN="$(command -v git)"
    typeset -r ZSHBIN="$(command -v zsh)"
    mkdir -p -- "${SCRATCH}/p-none" "${SCRATCH}/p-yl" "${SCRATCH}/p-al"
    ln -s -- "${GITBIN}" "${SCRATCH}/p-none/git"
    ln -s -- "${GITBIN}" "${SCRATCH}/p-yl/git"
    ln -s -- "${GITBIN}" "${SCRATCH}/p-al/git"
    print -r -- "#!${ZSHBIN}"$'\nexit 0' > "${SCRATCH}/p-yl/yamllint"
    print -r -- "#!${ZSHBIN}"$'\nexit 0' > "${SCRATCH}/p-al/actionlint"
    chmod +x "${SCRATCH}/p-yl/yamllint" "${SCRATCH}/p-al/actionlint"
    miss() {
        typeset id="$1" dir="$2" want_rc="$3" want_out="$4" unwanted="$5"
        test_start "${id}"
        OUT="$(env PATH="${SCRATCH}/${dir}" "${ZSHBIN}" "${TOOL}" --root "${SCRATCH}/ok" 2>&1)"; RC=$?
        if (( RC != want_rc )); then test_fail "${id}" "exit ${RC}, wanted ${want_rc}; output: ${OUT}"
        elif [[ "${OUT}" != *"${want_out}"* ]]; then test_fail "${id}" "output lacks '${want_out}': ${OUT}"
        elif [[ -n "${unwanted}" && "${OUT}" == *"${unwanted}"* ]]; then test_fail "${id}" "output wrongly names '${unwanted}': ${OUT}"
        else test_pass "${id}"; fi
    }
    miss "T5a: neither tool installed: exit 3 and both are named" p-none 3 "actionlint" ""
    miss "T5b: ... yamllint is named too" p-none 3 "yamllint" ""
    miss "T5c: only yamllint installed: exit 3 naming actionlint, not yamllint" p-yl 3 "actionlint" "yamllint"
    miss "T5d: only actionlint installed: exit 3 naming yamllint, not actionlint" p-al 3 "yamllint" "actionlint"

    # T6: usage errors
    expect "T6a: a root that is not a git work tree is a usage error" 2 "usage" --root "${SCRATCH}/no-such-dir"
    mkdir -p -- "${SCRATCH}/plain-dir"
    expect "T6b: a directory that is not a git work tree is a usage error" 2 "usage" --root "${SCRATCH}/plain-dir"
    mkrepo no-yaml README.md $'hello\n'
    mkrepo subrepo ok.yml $'a: 1\n' sub/bad.yml $'a: 1   \n'
    expect "T6f: a subdirectory that holds YAML is not the top of a git work tree (usage error, not a judgement of its files)" 2 "top of a git work tree" --root "${SCRATCH}/subrepo/sub"
    expect "T6c: a repository with no YAML file is a usage error, not a silent pass" 2 "usage" --root "${SCRATCH}/no-yaml"
    expect "T6d: an unknown option is a usage error" 2 "usage" --nope
    expect "T6e: --root without a value is a usage error" 2 "usage" --root

    # T13: the CI wiring, judged inside each job and each step. A search over the whole workflow passes when the right text sits in the
    # wrong place (review of this change: an advisory step or a stray use in another job went unseen).
    # job_block <file> <job>: the lines of one job of the workflow, from its key to the next job key.
    job_block() {
        typeset line inside=0
        while IFS= read -r line; do
            if (( inside )) && [[ "${line}" =~ '^  [A-Za-z0-9_-]+:[[:space:]]*$' ]]; then break; fi
            [[ "${line}" == "  $2:" ]] && inside=1
            (( inside )) && print -r -- "${line}"
        done < "$1"
    }
    # step_block <name>: reads a job block on stdin and prints the step whose "- name:" line is <name>, up to the next step.
    step_block() {
        typeset line inside=0
        while IFS= read -r line; do
            if (( inside )) && [[ "${line}" == '      - '* ]]; then break; fi
            [[ "${line}" == "      - name: $1" ]] && inside=1
            (( inside )) && print -r -- "${line}"
        done
    }
    # count_uses: reads text on stdin and prints how many lines use the shared tool-install action.
    count_uses() { grep -cE '^[[:space:]]+uses: \./\.github/actions/lint-tools([[:space:]]+#.*)?$' || true; }

    typeset -r LINT_JOB="$(job_block "${CI}" lint)"
    typeset -r LINT_STEP="$(print -r -- "${LINT_JOB}" | step_block 'Lint workflows and YAML')"
    test_start "T13a: the lint job has the step \"Lint workflows and YAML\" and it runs bin/vde-lint-yaml.zsh"
    if [[ -n "${LINT_STEP}" ]] && print -r -- "${LINT_STEP}" | grep -qE '^        run: bin/vde-lint-yaml\.zsh[[:space:]]*$'; then
        test_pass "T13a: the lint job has the step \"Lint workflows and YAML\" and it runs bin/vde-lint-yaml.zsh"
    else test_fail "T13a" "no step 'Lint workflows and YAML' with 'run: bin/vde-lint-yaml.zsh' in the lint job of ${CI:t}"; fi
    test_start "T13b: no yamllint or actionlint call in vde-ci.yml ends in || true"
    if grep -nE '(yamllint|actionlint).*\|\|[[:space:]]*true' "${CI}" >/dev/null; then test_fail "T13b" "$(grep -nE '(yamllint|actionlint).*\|\|[[:space:]]*true' "${CI}" | head -1)"
    else test_pass "T13b: no yamllint or actionlint call in vde-ci.yml ends in || true"; fi
    test_start "T13b2: nothing in the lint job swallows a failure (no continue-on-error on the job or any of its steps)"
    if print -r -- "${LINT_JOB}" | grep -q 'continue-on-error'; then test_fail "T13b2" "$(print -r -- "${LINT_JOB}" | grep -n 'continue-on-error' | head -1)"
    else test_pass "T13b2: nothing in the lint job swallows a failure (no continue-on-error on the job or any of its steps)"; fi
    typeset job n
    for job in lint sovereign-tests mutation-checks; do
        test_start "T13c: the ${job} job installs the tools through the shared action, exactly once"
        n="$(job_block "${CI}" "${job}" | count_uses)"
        if (( n == 1 )); then test_pass "T13c: the ${job} job installs the tools through the shared action, exactly once"
        else test_fail "T13c" "the ${job} job uses the shared action ${n} time(s), wanted 1"; fi
    done
    test_start "T13d: the mutation job installs the tools only for the lint-yaml catalogue (the condition is on that step)"
    if job_block "${CI}" mutation-checks | step_block 'Set up workflow and YAML lint tools (lint-yaml catalogue only)' | grep -qE "^        if: matrix\.catalogue == 'lint-yaml'[[:space:]]*\$"; then
        test_pass "T13d: the mutation job installs the tools only for the lint-yaml catalogue (the condition is on that step)"
    else test_fail "T13d" "the tool setup step of the mutation job has no \"if: matrix.catalogue == 'lint-yaml'\""; fi
    # T13e: controls for the helpers: the right text in the wrong job must not satisfy the check
    typeset -r FXWF="${SCRATCH}/jobs.yml"
    print -rn -- $'jobs:\n  a:\n    steps:\n      - name: X\n        run: echo\n  b:\n    steps:\n      - name: Y\n        uses: ./.github/actions/lint-tools\n      - name: Z\n        uses: ./.github/actions/lint-tools # again\n' > "${FXWF}"
    test_start "T13e: a job without the action counts 0 and a job with it twice counts 2 (a workflow-wide count of 2 would hide both)"
    if [[ "$(job_block "${FXWF}" a | count_uses)" == 0 && "$(job_block "${FXWF}" b | count_uses)" == 2 ]]; then
        test_pass "T13e: a job without the action counts 0 and a job with it twice counts 2 (a workflow-wide count of 2 would hide both)"
    else test_fail "T13e" "a: $(job_block "${FXWF}" a | count_uses), b: $(job_block "${FXWF}" b | count_uses)"; fi
    test_start "T13f: a step block stops at the next step"
    if [[ "$(job_block "${FXWF}" b | step_block Y | count_uses)" == 1 ]]; then test_pass "T13f: a step block stops at the next step"
    else test_fail "T13f" "step Y holds $(job_block "${FXWF}" b | step_block Y | count_uses) uses, wanted 1"; fi

    # T14: the shared action pins the tool versions: a floating version would change what the check judges
    test_start "T14a: actionlint is installed at a pinned version, never latest"
    if [[ -f "${ACTION}" ]] && grep -qE 'actionlint/cmd/actionlint@v[0-9]+\.[0-9]+\.[0-9]+' "${ACTION}" && ! grep -q '@latest' "${ACTION}"; then
        test_pass "T14a: actionlint is installed at a pinned version, never latest"
    else test_fail "T14a" "${ACTION:t} does not pin actionlint to a vX.Y.Z version (or uses @latest)"; fi
    test_start "T14b: yamllint is installed at a pinned version"
    if [[ -f "${ACTION}" ]] && grep -qE 'yamllint==[0-9]+\.[0-9]+\.[0-9]+' "${ACTION}"; then test_pass "T14b: yamllint is installed at a pinned version"
    else test_fail "T14b" "${ACTION:t} does not pin yamllint with =="; fi
    # CI run 49212542592 (the first of this check): `pip install` put yamllint in the user site under /home/runner/.local, and the
    # unit suite runs under its own scratch HOME, which hides that site (ModuleNotFoundError: No module named 'yamllint').
    test_start "T14c: yamllint is installed in a virtual environment whose bin directory goes on the PATH, not in the user site"
    if [[ -f "${ACTION}" ]] && grep -qE 'python3 -m venv ' "${ACTION}" && grep -qE '/bin/pip" install "yamllint==' "${ACTION}" \
        && grep -qE 'lint-venv/bin" >> "\$\{GITHUB_PATH\}"' "${ACTION}"; then
        test_pass "T14c: yamllint is installed in a virtual environment whose bin directory goes on the PATH, not in the user site"
    else test_fail "T14c" "${ACTION:t} does not create a venv, install yamllint with the venv's pip and add the venv bin to GITHUB_PATH"; fi

}

main "$@"
print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
