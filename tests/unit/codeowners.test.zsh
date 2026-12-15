#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
vde_test_env_clear_private_list
# The shared wiring-check helpers (wiring_expect_wording): #935.
source "${_VDE_SELF:A:h:h}/lib/wiring-check.zsh" || exit 1

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr OWNER='@dderyldowney'

# check_codeowners FILE: prints one problem per line, nothing when the file is sound. A rule is "<pattern> <owner>...". A pattern
# is judged the way git judges a pathspec after its leading slash is dropped: it must match at least one tracked file, so a typo
# or a renamed path cannot silently stop covering a file. Every owner must be the repository owner.
# The diagnostic texts check_codeowners prints. Each is defined ONCE here: the checker prints it and the test that pins it
# builds its needle from the same function, so rewording a message is one edit. Each violation keeps its own distinct text.
diag_needs_owner() { print -r -- "a rule needs a pattern and at least one owner"; }
diag_not_the_owner() { print -r -- "is not ${OWNER}"; }
diag_no_tracked_file() { print -r -- "matches no tracked file"; }
diag_duplicate_pattern() { print -r -- "duplicate pattern"; }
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
        if (( ${#w} < 2 )); then print -r -- "line ${lineno}: ${pat}: $(diag_needs_owner)"; continue; fi
        for o in "${(@)w[2,-1]}"; do
            [[ "${o}" == "${OWNER}" ]] || print -r -- "line ${lineno}: ${pat}: owner ${o} $(diag_not_the_owner)"
        done
        (( ${+seen[${pat}]} )) && print -r -- "line ${lineno}: ${pat}: $(diag_duplicate_pattern)"
        seen[${pat}]=1
        n="$(git -C "${REPO}" ls-files -- "${pat#/}" | wc -l)"
        (( n > 0 )) || print -r -- "line ${lineno}: ${pat}: $(diag_no_tracked_file)"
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

# uncovered FILE PATH...: prints each PATH that no rule of FILE covers
uncovered() {
    local file="$1" p; shift
    for p in "$@"; do covered "${file}" "${p}" || print -r -- "${p}"; done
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
    #   K5  every governed file is covered: the gate and the libraries it and the audit load, the checks, the lists, the policy documents,
    #       the CI workflows, the guarding tests and the file itself; a fixture shows the coverage check reporting a missing rule
    #   K6  the real file passes all of the above

    if [[ -z "${VDE_ROOT_DIR}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"; fi
    typeset -g REPO="${VDE_ROOT_DIR}" real="${VDE_ROOT_DIR}/.github/CODEOWNERS"
    local tmp; tmp="$(mktemp -d "$(vde_test_env_dir)/co.XXXXXX")" || { print -r -- "cannot make scratch"; return 1; }

    test_start "K1 .github/CODEOWNERS exists"
    [[ -f "${real}" ]] && test_pass "K1 the file exists" || test_fail "K1" "no .github/CODEOWNERS"

    print -r -- $'# a comment\n\n/bin/vde-test-size.zsh @dderyldowney\n/githooks/ @dderyldowney' > "${tmp}/good"
    expect_clean "K2 a sound fixture passes" "${tmp}/good"
    print -r -- '/bin/vde-test-size.zsh' > "${tmp}/noowner"
    expect_problem "K2 a rule without an owner is reported" "${tmp}/noowner" "$(diag_needs_owner)"
    print -r -- '/bin/vde-test-size.zsh @someone-else' > "${tmp}/wrong"
    expect_problem "K2 a different owner is reported" "${tmp}/wrong" "$(diag_not_the_owner)"
    print -r -- '/bin/vde-test-sizee.zsh @dderyldowney' > "${tmp}/typo"
    expect_problem "K3 a pattern that matches no tracked file is reported" "${tmp}/typo" "$(diag_no_tracked_file)"
    print -r -- $'/githooks/ @dderyldowney\n/githooks/ @dderyldowney' > "${tmp}/dup"
    expect_problem "K4 a duplicate pattern is reported" "${tmp}/dup" "$(diag_duplicate_pattern)"

    # K5 the files that must stay covered: every tracked file under the governed directories, plus the named files (the gate and
    # the libraries it and the audit load, the checks, the lists, the policy documents, the CI workflows, the tests that guard the
    # guards, and this file). A rule removed or narrowed for any of them fails here.
    local -a need=( lib/vde-gate-commits lib/vde-gate-history lib/vde-junit-timing lib/vde-security-dir lib/vde-shibboleth lib/vde-test-env
        bin/vde-enforce-uap.zsh bin/vde-test-budget.zsh bin/vde-test-size.zsh bin/vde-test-history.zsh tests/run-sovereign-tests.zsh
        tests/unit-budget-exceptions.txt tests/unit-size-exceptions.txt tests/flaky-quarantine.txt tests/ci-unit-exclusions.txt
        tests/serial-unit-suites.txt tests/test-policy.conf docs/governance/shibboleth-baseline.txt docs/development/testing.md
        AGENTS.md CLAUDE.md .gemini/instructions.md .github/PULL_REQUEST_TEMPLATE.md .github/CODEOWNERS
        tests/unit/codeowners.test.zsh tests/unit/test-size.test.zsh tests/unit/test-budget.test.zsh
        tests/unit/test-history-script.test.zsh tests/unit/ci-run-history.test.zsh )
    local d
    for d in githooks .github/workflows .gemini/RULES docs/governance tests/mutations; do
        need+=( ${(0)"$(cd "${REPO}" && git ls-files -z -- "${d}")"} )
    done
    local -a missing
    test_start "K5 every governed file (${#need} paths) is covered by a rule"
    if [[ -f "${real}" ]]; then
        missing=( "${(@f)$(uncovered "${real}" "${need[@]}")}" )
        [[ -z "${missing[*]}" ]] && test_pass "K5 all ${#need} governed paths are covered" || test_fail "K5 uncovered paths" "${missing[*]}"
    else
        test_fail "K5" "no .github/CODEOWNERS"
    fi
    test_start "K5 the coverage check can fail: a fixture that omits a rule reports the path"
    print -r -- '/githooks/ @dderyldowney' > "${tmp}/partial"
    [[ "$(uncovered "${tmp}/partial" githooks/gate-tree.zsh lib/vde-test-env)" == "lib/vde-test-env" ]] \
        && test_pass "K5 only the uncovered path is reported" || test_fail "K5 fixture" "got [$(uncovered "${tmp}/partial" githooks/gate-tree.zsh lib/vde-test-env)]"

    expect_clean "K6 the real .github/CODEOWNERS passes" "${real}"

    rm -rf -- "${tmp}"
    test_start "K7 each diagnostic builder says what the tool prints, in the wording typed here"
    wiring_expect_wording "K7" "diag_needs_owner" "a rule needs a pattern and at least one owner" "$(diag_needs_owner)"
    wiring_expect_wording "K7" "diag_not_the_owner" "is not @dderyldowney" "$(diag_not_the_owner)"
    wiring_expect_wording "K7" "diag_no_tracked_file" "matches no tracked file" "$(diag_no_tracked_file)"
    wiring_expect_wording "K7" "diag_duplicate_pattern" "duplicate pattern" "$(diag_duplicate_pattern)"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
