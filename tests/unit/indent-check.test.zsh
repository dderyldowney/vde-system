#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# The project indents shell by 4 spaces (#777). bin/vde-indent-check.zsh judges every indented line of every tracked
# shell script, and there is no list of exceptions. This suite runs the real tool on small git trees.

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr ROOT="${_VDE_SELF:A:h:h:h}"
typeset -gr TOOL="${ROOT}/bin/vde-indent-check.zsh"
typeset -g SCRATCH=""
cleanup() { [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] && rm -rf -- "${SCRATCH}"; }

# tree NAME CONTENT [FILE]: a scratch git tree with one tracked script; prints its path.
tree() {
    local d="${SCRATCH}/$1" f="${3:-a.zsh}"
    mkdir -p -- "$d"; git -C "$d" init -q
    print -r -- "$2" > "$d/$f"
    git -C "$d" add -A
    print -r -- "$d"
}

# expect NAME DIR STATUS NEEDLE: the tool on DIR exits STATUS and its output holds NEEDLE.
expect() {
    local label="$1" out; local -i rc
    test_start "${label}"
    out="$(zsh "${TOOL}" --root "$2" 2>&1)"; rc=$?
    (( rc == $3 )) && [[ "${out}" == *"$4"* ]] \
        && test_pass "${label}" \
        || test_fail "${label}" "status ${rc}: ${out//$'\n'/ | }"
}

main() {
    SCRATCH="$(mktemp -d /tmp/vde-XXXXXX)" || exit 1
    trap cleanup EXIT
    local d
    print -r -- "Feature: Shell scripts in this project are indented by 4 spaces"
    if [[ ! -f "${TOOL}" ]]; then
        test_fail "tool" "${TOOL} is missing"
        print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
        return 1
    fi

    d="$(tree good $'f() {\n    if x; then\n        y\n    fi\n}')"
    expect "Scenario: a script indented by 4 spaces is accepted" "$d" 0 "0 stray"
    d="$(tree two $'f() {\n    x\n  y\n}')"
    expect "Scenario: a later line indented by 2 spaces is reported" "$d" 1 "a.zsh: 1 stray"
    d="$(tree tab $'f() {\n\tx\n}')"
    expect "Scenario: a tab indent is reported" "$d" 1 "a.zsh: 1 stray"
    d="$(tree tabs $'f() {\n\t\t\t\tx\n}')"
    expect "Scenario: four tabs are reported even though their count divides by 4" "$d" 1 "a.zsh: 1 stray"
    d="$(tree bang $'#!/usr/bin/env zsh\n  x' tool)"
    expect "Scenario: a script known only by its shebang is judged" "$d" 1 "tool: 1 stray"
    d="$(tree txt $'  x' notes.md)"
    expect "Scenario: a file that is not a shell script is ignored" "$d" 0 "0 stray"
    d="$(tree here $'cat <<EOF\n  yaml:\n    a\nEOF\n    z')"
    expect "Scenario: the body of a here-document is not judged" "$d" 0 "0 stray"
    d="$(tree after $'cat <<-\'END\'\n  a\nEND\n  z')"
    expect "Scenario: judging resumes after a here-document ends" "$d" 1 "a.zsh: 1 stray"
    d="$(tree shift $'(( a = 1 << b ))\n  z')"
    expect "Scenario: a left shift is not mistaken for a here-document" "$d" 1 "a.zsh: 1 stray"
    d="$(tree herestr $'read x <<<y\n  z')"
    expect "Scenario: a here-string is not mistaken for a here-document" "$d" 1 "a.zsh: 1 stray"
    d="$(tree cont $'a &&\n  b\nc \\\n   d')"
    expect "Scenario: an aligned continuation line is allowed" "$d" 0 "0 stray"
    d="$(tree comment $'  # note')"
    expect "Scenario: a comment line is not judged" "$d" 0 "0 stray"

    expect "Scenario: a root that is not a directory is refused" "${d}/absent" 2 "not a directory"
    d="$(tree quoted $'print "a <<EOF b"\n  x')"
    expect "Scenario: a here-document mark inside a string opens nothing" "$d" 1 "1 stray"
    d="$(tree punct $'cat <<END-TAG\n  x\nEND-TAG\n  y')"
    expect "Scenario: a delimiter with punctuation is matched whole" "$d" 1 "1 stray"
    d="$(tree spaced $'cat <<"E F"\n  x\nE F\n  y')"
    expect "Scenario: a quoted delimiter with a space is matched whole" "$d" 1 "1 stray"
    d="$(tree double $'cat <<A <<B\n  x\nA\n  y\nB\n:')"
    expect "Scenario: two here-documents on one line are both skipped" "$d" 0 "0 stray"
    d="$(tree early $'cat <<E\n  E\n  y\nE\n:')"
    expect "Scenario: an indented copy of the delimiter does not end the body" "$d" 0 "0 stray"
    d="$(tree tabbed $'cat <<E\n\tE\n  y\nE\n:')"
    expect "Scenario: a tab-indented copy ends the body only after <<-" "$d" 0 "0 stray"
    d="$(tree oldarith $'x=$[1<<n]\n  z')"
    expect "Scenario: a shift inside the old arithmetic form opens nothing" "$d" 1 "1 stray"
    d="$(tree pipeamp $'a |&\n  b')"
    expect "Scenario: a line ending in a pipe of both outputs is continued" "$d" 0 "0 stray"
    d="$(tree remark $': # a &&\n  x')"
    expect "Scenario: an operator at the end of a comment continues nothing" "$d" 1 "1 stray"
    d="$(tree text $'print "a &&"\n  x\nprint a \\\\\\\\\n  y')"
    expect "Scenario: a quoted operator or an even backslash run continues nothing" "$d" 1 "2 stray"
    d="$(tree trail $'true && # why\n  x')"
    expect "Scenario: an operator before a trailing comment still continues" "$d" 0 "0 stray"
    d="$(tree newline $'  x' $'a\nb.zsh')"
    expect "Scenario: a file whose name holds a newline is judged" "$d" 1 "1 stray"
    d="$(tree envs $'#!/usr/bin/env -Szsh\n  x' tool)"
    expect "Scenario: an env -S shebang marks a shell script" "$d" 1 "1 stray"

    d="$(tree nogit $'  x')"; rm -rf -- "$d/.git"
    expect "Scenario: a copy of a tree without its git directory is still judged" "$d" 1 "a.zsh: 1 stray"

    d="$(tree emptyindex $'  x')"; rm -rf -- "$d/.git"; git -C "$d" init -q; mkdir -p -- "$d/.git/hooks"
    print -r -- $'#!/bin/sh\n  x' > "$d/.git/hooks/pre-commit.sample"
    expect "Scenario: a copy of a tree with an empty git index is still judged, without git's own files" \
        "$d" 1 "1 stray line(s) in 1 file(s)"

    expect "Scenario: this repository holds no stray indent" "${ROOT}" 0 "indent: 0 stray line(s)"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
