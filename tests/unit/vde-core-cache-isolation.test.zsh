#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the vde-core suite never touches the caller's cache (Signet #843, part 3).
#
# lib/vde-core keeps a VDE_CORE_VM_TYPES_CACHE that the caller exported, so a suite that only moved
# VDE_CORE_CACHE_DIR would still write to, and delete, the caller's cache file. Found in review of PR #855: an empty
# directory afterwards proves nothing, because the suite writes the file and then invalidates it. The proof here is a
# MARKER file at the exported path: it must still be there, with its content, after the suite ran.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/core-iso.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

test_start "I1: with VDE_CORE_VM_TYPES_CACHE exported, the vde-core suite leaves the caller's cache file alone"
mkdir -p "${SCRATCH}/caller" "${SCRATCH}/run"
print -r -- "CALLER-OWNED-CACHE-CONTENT" > "${SCRATCH}/caller/vm-core.cache"
VDE_CORE_VM_TYPES_CACHE="${SCRATCH}/caller/vm-core.cache" TMPDIR="${SCRATCH}/run" zsh "${ROOT}/tests/unit/vde-core.test.zsh" >/dev/null 2>&1 </dev/null
if [[ -f "${SCRATCH}/caller/vm-core.cache" && "$(<"${SCRATCH}/caller/vm-core.cache")" == "CALLER-OWNED-CACHE-CONTENT" ]]; then
    test_pass "I1: the marker file is still there, unchanged"
else
    test_fail "I1 caller's cache" "the marker at the exported path is gone or changed: [$(ls -A "${SCRATCH}/caller")]"
fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
