#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #809: every script under githooks/ is recorded executable (100755).
#
# The mode is judged from the git INDEX (git ls-files -s), not the working copy, because the
# working copy mode can be changed by a tool without anything being committed. A hook added
# later without the executable bit fails this test by name.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -P -- "${RED}[FAIL]${RESET} $1: $2"; (( ++TESTS_FAILED )); }

cd -- "${VDE_ROOT_DIR}" || exit 1

test_start "M1 every tracked file under githooks/ is mode 100755"
typeset -a entries=( ${(f)"$(git ls-files -s -- githooks)"} )
if (( ${#entries} == 0 )); then
    test_fail "M1 githooks present" "git ls-files listed nothing under githooks/"
fi
typeset entry mode hook_file
for entry in "${entries[@]}"; do
    mode=${entry%% *}
    hook_file=${entry##*$'\t'}
    if [[ "${mode}" == "100755" ]]; then
        test_pass "M1 ${hook_file} is executable"
    else
        test_fail "M1 ${hook_file}" "recorded as ${mode}, expected 100755"
    fi
done

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
