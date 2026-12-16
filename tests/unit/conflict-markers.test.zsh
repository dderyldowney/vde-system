#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# Unit suite for bin/vde-conflict-markers.zsh: a file with a leftover merge-conflict marker is reported, and this
# repository holds none.
#===============================================================================
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr ROOT="${_VDE_SELF:A:h:h:h}"
typeset -gr TOOL="${ROOT}/bin/vde-conflict-markers.zsh"
SCRATCH="$(mktemp -d /tmp/vde-XXXXXX)"

cleanup() {
    [[ "${SCRATCH}" == /tmp/vde-* ]] && rm -rf -- "${SCRATCH}"
}

# tree NAME LINE: a one-file git tree whose file holds LINE.
tree() {
    local d="${SCRATCH}/$1"
    mkdir -p -- "$d"; git -C "$d" init -q
    print -r -- "$2" > "$d/a.md"; git -C "$d" add -A
    print -r -- "$d"
}

expect() {  # expect LABEL DIR RC TEXT
    local out rc label="$1"
    test_start "${label}"
    out="$(zsh "${TOOL}" --root "$2" 2>&1)"; rc=$?
    if (( rc == $3 )) && [[ "${out}" == *"$4"* ]]; then
        test_pass "${label}"
    else
        test_fail "${label}" "status ${rc}: ${out//$'\n'/ | }"
    fi
}

main() {
    trap cleanup EXIT INT TERM
    print -r -- "Feature: no merge-conflict marker is left in the project"
    local d mark
    for mark in "${(l:7::<:):-} HEAD" "${(l:7::>:):-} 1a2b3c4" "${(l:7::|:):-} base"; do
        d="$(tree "m${#:-$mark}-${RANDOM}" "$mark")"
        expect "Scenario: a line starting with ${mark%% *} is reported" "$d" 1 "a.md:1"
    done
    d="$(tree setext $'Title\n=======')"
    expect "Scenario: a Markdown underline is not a marker" "$d" 0 "0 line(s)"
    d="$(tree new ok)"; print -r -- "${(l:7::<:):-} HEAD" > "$d/new.md"
    expect "Scenario: a file not yet added to git is searched too" "$d" 1 "new.md:1"
    expect "Scenario: a root that is not a directory is refused" "${SCRATCH}/absent" 2 "not a directory"
    expect "Scenario: this repository holds no conflict marker" "${ROOT}" 0 "0 line(s)"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 ))
}

main "$@"
