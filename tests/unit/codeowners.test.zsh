#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -g OWNER='@dderyldowney'

# check_codeowners FILE: prints one problem per line, nothing when the file is sound. A rule is "<pattern> <owner>...". A pattern
# is judged the way git judges a pathspec after its leading slash is dropped: it must match at least one tracked file, so a typo
# or a renamed path cannot silently stop covering a file. Every owner must be the repository owner.
check_codeowners() {
    local file="$1" raw pat o n
    local -i lineno=0
    local -a w
    local -A seen=()
    [[ -f "${file}" ]] || { print -r -- "no such file: ${file}"; return 0; }
    while IFS= read -r raw || [[ -n "${raw}" ]]; do
        lineno+=1
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        pat="${w[1]}"
        if (( ${#w} < 2 )); then print -r -- "line ${lineno}: ${pat}: a rule needs a pattern and at least one owner"; continue; fi
        for o in "${(@)w[2,-1]}"; do
            [[ "${o}" == "${OWNER}" ]] || print -r -- "line ${lineno}: ${pat}: owner ${o} is not ${OWNER}"
        done
        (( ${+seen[${pat}]} )) && print -r -- "line ${lineno}: ${pat}: duplicate pattern"
        seen[${pat}]=1
        n="$(git -C "${REPO}" ls-files -- "${pat#/}" | wc -l)"
        (( n > 0 )) || print -r -- "line ${lineno}: ${pat}: matches no tracked file"
    done < "${file}"
}

# covered PATH: the file's rules cover PATH (a pattern equal to it, or a directory pattern holding it)
covered() {
    local file="$1" want="$2" raw pat
    local -a w
    while IFS= read -r raw || [[ -n "${raw}" ]]; do
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} ); pat="${w[1]#/}"
        [[ "${want}" == "${pat}" || ( "${pat}" == */ && "${want}" == "${pat}"* ) ]] && return 0
    done < "${file}"
    return 1
}

expect_clean() {  # LABEL FILE
    local out; out="$(check_codeowners "$2")"
    test_start "$1"
    [[ -z "${out}" ]] && test_pass "$1" || test_fail "$1" "${out//$'\n'/ | }"
}
expect_problem() {  # LABEL FILE FRAGMENT
    local out; out="$(check_codeowners "$2")"
    test_start "$1"
    [[ "${out}" == *"$3"* ]] && test_pass "$1" || test_fail "$1" "wanted [$3]; got [${out//$'\n'/ | }]"
}

main() {
    # Unit Tests: .github/CODEOWNERS names the repository owner for the files that decide what the project accepts.
    #
    # GitHub reads this file from .github/, the repository root or docs/. Here it only REQUESTS the owner's review and shows
    # who owns what: no branch protection or ruleset rule requires a code owner's approval, and the owner's merge approval is
    # a project process outside GitHub. The tests keep the file sound, so it cannot go stale without a failing test:
    #   K1  the file exists at .github/CODEOWNERS
    #   K2  every rule has a pattern and only the repository owner as owner (fixtures: a missing owner and a wrong owner fail)
    #   K3  every pattern matches at least one tracked file (a fixture with a typo fails)
    #   K4  no pattern is listed twice (a fixture fails)
    #   K5  the critical files are covered: the gate, both exception lists, the other lists, the policy documents, the CI workflows
    #       and the file itself
    #   K6  the real file passes all of the above

    if [[ -z "${VDE_ROOT_DIR}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"; fi
    typeset -g REPO="${VDE_ROOT_DIR}" real="${VDE_ROOT_DIR}/.github/CODEOWNERS"
    local tmp; tmp="$(mktemp -d "$(vde_test_env_dir)/co.XXXXXX")" || { print -r -- "cannot make scratch"; return 1; }

    test_start "K1 .github/CODEOWNERS exists"
    [[ -f "${real}" ]] && test_pass "K1 the file exists" || test_fail "K1" "no .github/CODEOWNERS"

    print -r -- $'# a comment\n\n/bin/vde-test-size.zsh @dderyldowney\n/githooks/ @dderyldowney' > "${tmp}/good"
    expect_clean "K2 a sound fixture passes" "${tmp}/good"
    print -r -- '/bin/vde-test-size.zsh' > "${tmp}/noowner"
    expect_problem "K2 a rule without an owner is reported" "${tmp}/noowner" "needs a pattern and at least one owner"
    print -r -- '/bin/vde-test-size.zsh @someone-else' > "${tmp}/wrong"
    expect_problem "K2 a different owner is reported" "${tmp}/wrong" "is not @dderyldowney"
    print -r -- '/bin/vde-test-sizee.zsh @dderyldowney' > "${tmp}/typo"
    expect_problem "K3 a pattern that matches no tracked file is reported" "${tmp}/typo" "matches no tracked file"
    print -r -- $'/githooks/ @dderyldowney\n/githooks/ @dderyldowney' > "${tmp}/dup"
    expect_problem "K4 a duplicate pattern is reported" "${tmp}/dup" "duplicate pattern"

    local f
    for f in githooks/gate-tree.zsh lib/vde-gate-commits bin/vde-enforce-uap.zsh bin/vde-test-budget.zsh bin/vde-test-size.zsh \
             tests/unit-budget-exceptions.txt tests/unit-size-exceptions.txt tests/flaky-quarantine.txt tests/ci-unit-exclusions.txt \
             docs/governance/shibboleth-baseline.txt tests/test-policy.conf docs/development/testing.md AGENTS.md CLAUDE.md \
             .gemini/instructions.md .gemini/RULES/testing.md .github/workflows/vde-ci.yml .github/CODEOWNERS; do
        test_start "K5 ${f} is covered"
        if [[ -f "${real}" ]] && covered "${real}" "${f}"; then test_pass "K5 ${f} is covered"; else test_fail "K5 ${f}" "no rule covers it"; fi
    done

    expect_clean "K6 the real .github/CODEOWNERS passes" "${real}"

    rm -rf -- "${tmp}"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
