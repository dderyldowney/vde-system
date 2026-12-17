#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# The plan to generate the guides from the test suites has ten ordered steps (#940). bin/vde-guide-roadmap.zsh checks the live
# repository for each step and prints "done" or "not built yet". This suite runs the real tool on fixture trees: a bare tree must
# report every step as not built yet (a step that is not done is never reported done), and adding the one artifact a step needs
# must report exactly that step as done.

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -gr ROOT="${_VDE_SELF:A:h:h:h}"
typeset -gr TOOL="${ROOT}/bin/vde-guide-roadmap.zsh"
typeset -g SCRATCH=""

cleanup() { [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] && rm -rf -- "${SCRATCH}"; }

# fixture NAME: a fresh tree under the scratch root; prints its path.
fixture() { local d="${SCRATCH}/$1"; mkdir -p -- "$d/tests/unit" "$d/docs/development" "$d/.gemini/STATE" "$d/bin" "$d/tests/lib"; print -r -- "$d"; }

# line_of OUTPUT N: the report line of step N.
line_of() { print -r -- "$1" | grep -E "^Step $2 " | head -1; }

# prove DIR FILE: give FILE what the roadmap asks as proof that it works, a unit suite that uses it and a mutant of it.
prove() {
    mkdir -p -- "$1/tests/unit" "$1/tests/mutations"
    print -r -- "zsh $2" >> "$1/tests/unit/proof.test.zsh"
    printf 'ID\t%s\ta\tb\ttests/unit/proof.test.zsh\n' "$2" >> "$1/tests/mutations/proof.mut"
}

# expect_step NAME OUTPUT N WORD: the report line of step N starts "Step N WORD".
expect_step() {
    local label="$1" out="$2" n="$3" want="$4" got
    test_start "${label}"
    got="$(line_of "${out}" "${n}")"
    [[ "${got}" == "Step ${n} ${want}"* ]] && test_pass "${label}" || test_fail "${label}" "wanted 'Step ${n} ${want}', got [${got}]"
}

main() {
    SCRATCH="$(mktemp -d /tmp/vde-XXXXXX)" || exit 1
    trap cleanup EXIT
    local out bare n

    print -r -- "Feature: The roadmap reports which steps of the guide-generation plan are done"
    [[ -x "${TOOL}" || -f "${TOOL}" ]] || { test_fail "tool" "${TOOL} is missing"; print -r -- ""; print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"; return 1; }

    bare="$(fixture bare)"
    out="$(zsh "${TOOL}" --root "${bare}" 2>&1)"
    for n in 1 2 3 4 5 6 7 8 9 10; do
        expect_step "Scenario: on a bare tree step ${n} is reported as not built yet" "${out}" "${n}" "not built yet"
    done
    test_start "Scenario: on a bare tree the report counts no step as done"
    [[ "${out}" == *'Steps done: 0 of 10'* ]] && test_pass "Scenario: on a bare tree the report counts no step as done" || test_fail "count" "got [${out//$'\n'/ | }]"

    local d
    # step 2: the standing order in the Testing Policy
    d="$(fixture s2)"; print -r -- $'### Suites read as living documentation (binding)\nbacked by a test\nwritten apart from the check code\nshown to fail on a violating fixture' > "$d/docs/development/testing.md"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: the standing order in the Testing Policy makes step 2 done" "${out}" 2 "done"
    expect_step "Scenario: the standing order alone leaves step 1 not built yet" "${out}" 1 "not built yet"

    # step 1: the library and at least eight suites that source it
    d="$(fixture s1)"; : > "$d/tests/lib/wiring-check.zsh"
    for n in 1 2 3 4 5 6 7; do print -r -- 'source tests/lib/wiring-check.zsh' > "$d/tests/unit/a$n.test.zsh"; done
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: the library with only seven suites using it leaves step 1 in progress" "${out}" 1 "in progress"
    print -r -- 'source tests/lib/wiring-check.zsh' > "$d/tests/unit/a8.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: the library used by eight suites makes step 1 done" "${out}" 1 "done"

    # step 3: the state files name the two merged pull requests
    d="$(fixture s3)"
    for n in MEMORY handoff session_handover; do print -r -- 'merged #939 and #941' > "$d/.gemini/STATE/$n.md"; done
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: state files that name #939 and #941 make step 3 done" "${out}" 3 "done"
    print -r -- 'merged #939 only' > "$d/.gemini/STATE/handoff.md"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: one state file that misses #941 leaves step 3 in progress" "${out}" 3 "in progress"

    # steps 4, 5, 7, 9: the file each step is expected to produce
    local -a pairs=( "4:tests/lib/suite-vocabulary.zsh" "5:bin/vde-suite-markdown.zsh" "7:docs/guides/skeleton.md" "9:bin/vde-generate-guides.zsh" )
    local pair f
    for pair in "${pairs[@]}"; do
        n="${pair%%:*}"; d="$(fixture "s${n}")"; mkdir -p -- "$d/${pair#*:}:h"; print -r -- 'content' > "$d/${pair#*:}"
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        expect_step "Scenario: the file ${pair#*:} with no suite that uses it leaves step ${n} in progress" "${out}" "${n}" "in progress"
        print -r -- "# zsh ${pair#*:}" > "$d/tests/unit/proof.test.zsh"
        print -r -- "zsh ${pair#*:}" > "$d/tests/unit/guide-roadmap.test.zsh"
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        expect_step "Scenario: a comment, or the roadmap's own suite, is no proof for step ${n}" "${out}" "${n}" "in progress"
        print -r -- "zsh ${pair#*:}" > "$d/tests/unit/proof.test.zsh"
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        [[ "${n}" == 7 ]] || expect_step "Scenario: a suite without a mutant of ${pair#*:} leaves step ${n} in progress" "${out}" "${n}" "in progress"
        if [[ "${n}" != 7 ]]; then
            test_start "Scenario: step ${n} says which mutant is missing"
            [[ "$(line_of "${out}" "${n}")" == *"no mutation catalogue targets ${pair#*:}"* ]] \
                && test_pass "Scenario: step ${n} says which mutant is missing" || test_fail "reason ${n}" "got [$(line_of "${out}" "${n}")]"
        fi
        prove "$d" "${pair#*:}"
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        # Steps 4, 5 and 9 name more than one thing: the proven file alone does not finish them.
        if [[ "${n}" == 7 ]]; then
            expect_step "Scenario: the file ${pair#*:} makes step ${n} done" "${out}" "${n}" "done"
        else
            expect_step "Scenario: the file ${pair#*:} alone leaves step ${n} in progress" "${out}" "${n}" "in progress"
        fi
        case "${n}" in
            4)
                local words=$'source "x/tests/lib/suite-vocabulary.zsh"\nfeature "a"\nscenario "b"\nit "c" true\nspec_summary'
                print -r -- "${words}" > "$d/tests/unit/other.test.zsh"
                out="$(zsh "${TOOL}" --root "$d" 2>&1)"
                expect_step "Scenario: one converted suite among unconverted ones leaves step 4 in progress" "${out}" 4 "in progress"
                for f in "$d"/tests/unit/*.test.zsh; do print -r -- "${words}" >> "$f"; done ;;
            5) for f in bin/vde-suite-trivial.zsh bin/vde-suite-mythos.zsh; do print -r -- 'content' > "$d/$f"; prove "$d" "$f"; done ;;
            9) print -r -- 'zsh bin/vde-generate-guides.zsh --check' >> "$d/tests/unit/proof.test.zsh" ;;
        esac
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        expect_step "Scenario: everything step ${n} names makes it done" "${out}" "${n}" "done"
    done

    # step 6: every unit suite loads the vocabulary and opens a feature with it
    d="$(fixture s6)"
    local converted=$'source "${ROOT}/tests/lib/suite-vocabulary.zsh"\nfeature "a"\nscenario "b"\nit "c" true\nspec_summary'
    print -r -- "${converted}" > "$d/tests/unit/x.test.zsh"; print -r -- 'echo none' > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: one converted suite of two leaves step 6 in progress" "${out}" 6 "in progress"
    print -r -- "${converted}" > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: every suite converted makes step 6 done" "${out}" 6 "done"
    print -r -- 'print -r -- "Feature: b"' > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a printed Feature label is not a converted suite" "${out}" 6 "in progress"
    print -r -- $'source "${ROOT}/tests/lib/suite-vocabulary.zsh"\nspec_summary' > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: loading the vocabulary without a feature is not a converted suite" "${out}" 6 "in progress"
    print -r -- $'feature "b"\nspec_summary' > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a feature without the vocabulary is not a converted suite" "${out}" 6 "in progress"

    print -r -- "${converted%$'\n'spec_summary}" > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a suite that never ends with the summary is not converted" "${out}" 6 "in progress"
    print -r -- "${converted}"$'\n''test_pass() { :; }' > "$d/tests/unit/y.test.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a suite that keeps its own pass line is not converted" "${out}" 6 "in progress"

    local head=$'source "x/tests/lib/suite-vocabulary.zsh"\nfeature "a"\nscenario "b"'
    local label body
    local src=$'source "x/tests/lib/suite-vocabulary.zsh"'
    for label body in "a suite that never loads the vocabulary is not converted" $'feature "a"\nscenario "b"\nit "c" true\nspec_summary' \
        "a suite with no feature is not converted" "${src}"$'\nscenario "b"\nit "c" true\nspec_summary' \
        "a suite with no scenario is not converted" "${src}"$'\nfeature "a"\nit "c" true\nspec_summary' \
        "a suite with no summary is not converted" "${head}"$'\nit "c" true'; do
        print -r -- "${body}" > "$d/tests/unit/y.test.zsh"; out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        expect_step "Scenario: ${label}" "${out}" 6 "in progress"
    done
    for label body in "a check after the summary is not converted" "${head}"$'\nit "c" true\nspec_summary\nit "d" false' \
        "a suite that prints its own verdict is not converted" "${head}"$'\nit "c" true\nprint -r -- "[PASS] d"\nspec_summary' \
        "a suite with no sentence is not converted" "${head}"$'\ntest_pass d\nspec_summary'; do
        print -r -- "${body}" > "$d/tests/unit/y.test.zsh"; out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        expect_step "Scenario: ${label}" "${out}" 6 "in progress"
    done
    print -r -- "${converted/#source/.}" > "$d/tests/unit/y.test.zsh"; out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a suite that dot-sources the vocabulary is converted" "${out}" 6 "done"
    local own; own="$(fixture s4own)"; mkdir -p -- "$own/tests/lib"; print -r -- 'content' > "$own/tests/lib/suite-vocabulary.zsh"
    prove "$own" tests/lib/suite-vocabulary.zsh; rm -f -- "$own/tests/unit/proof.test.zsh"
    # Its load line already names the library on a code line, so it is the library's proof as well.
    print -r -- "${converted}" > "$own/tests/unit/suite-vocabulary.test.zsh"
    out="$(zsh "${TOOL}" --root "$own" 2>&1)"
    expect_step "Scenario: the vocabulary's own suite alone does not finish step 4" "${out}" 4 "in progress"

    local g; g="$(fixture s9q)"; mkdir -p -- "$g/bin"; print -r -- 'content' > "$g/bin/vde-generate-guides.zsh"; prove "$g" bin/vde-generate-guides.zsh
    print -r -- 'print "zsh bin/vde-generate-guides.zsh --check"' >> "$g/tests/unit/proof.test.zsh"; out="$(zsh "${TOOL}" --root "$g" 2>&1)"
    expect_step "Scenario: the check command inside a string is not a run of it" "${out}" 9 "in progress"

    local k; k="$(fixture s8o)"; mkdir -p -- "$k/docs/guides"; print -r -- $'Scenario: stray\n## A' > "$k/docs/guides/skeleton.md"; prove "$k" docs/guides/skeleton.md
    out="$(zsh "${TOOL}" --root "$k" 2>&1)"
    expect_step "Scenario: a scenario outside every section fills nothing" "${out}" 8 "not built yet"

    # step 8: the skeleton has no section still marked without a scenario
    d="$(fixture s8)"; mkdir -p -- "$d/docs/guides"; print -r -- $'## Install\nScenario: install' > "$d/docs/guides/skeleton.md"; prove "$d" docs/guides/skeleton.md
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a skeleton with no empty section makes step 8 done" "${out}" 8 "done"
    print -r -- '## Use' >> "$d/docs/guides/skeleton.md"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a skeleton with an empty section leaves step 8 in progress" "${out}" 8 "in progress"

    local e
    e="$(fixture s5e)"; : > "$e/bin/vde-suite-markdown.zsh"; mkdir -p -- "$e/docs/development" "$e/docs/guides"
    print -r -- '### Suites read as living documentation (binding)' > "$e/docs/development/testing.md"
    print -r -- $'## A\n\n## B' > "$e/docs/guides/skeleton.md"; prove "$e" docs/guides/skeleton.md
    local seen; seen="$(zsh "${TOOL}" --root "$e" 2>&1)"
    expect_step "Scenario: an empty formatter file leaves step 5 not built yet" "${seen}" 5 "not built yet"
    expect_step "Scenario: a skeleton with no section filled leaves step 8 not built yet" "${seen}" 8 "not built yet"
    for n in 1 2 3 4 5 6 7; do print -r -- 'source tests/lib/wiring-check.zsh' > "$e/tests/unit/w$n.test.zsh"; done
    : > "$e/tests/lib/wiring-check.zsh"; seen="$(zsh "${TOOL}" --root "$e" 2>&1)"
    expect_step "Scenario: suites already using an empty library leave step 1 in progress" "${seen}" 1 "in progress"

    test_start "Scenario: the summary counts the steps in progress"
    [[ "${out}" == *'; in progress: '[1-9]* ]] && test_pass "Scenario: the summary counts the steps in progress" || test_fail "summary" "got [${out//$'\n'/ | }]"

    # step 10: the unbacked-line report is run only in the tool's own checkout (a copy of the tool in the fixture)
    d="$(fixture s10)"; cp -- "${TOOL}" "$d/bin/vde-guide-roadmap.zsh"
    print -r -- 'print -r -- "unbacked lines: 0"' > "$d/bin/vde-unbacked-lines.zsh"; prove "$d" bin/vde-unbacked-lines.zsh
    out="$(zsh "$d/bin/vde-guide-roadmap.zsh" 2>&1)"
    expect_step "Scenario: an unbacked-line report that says 0 makes step 10 done" "${out}" 10 "done"
    print -r -- 'print -r -- "unbacked lines: 3"' > "$d/bin/vde-unbacked-lines.zsh"
    out="$(zsh "$d/bin/vde-guide-roadmap.zsh" 2>&1)"
    expect_step "Scenario: an unbacked-line report that says 3 leaves step 10 in progress" "${out}" 10 "in progress"
    print -r -- 'print -r -- "unbacked lines: 0"; exit 1' > "$d/bin/vde-unbacked-lines.zsh"
    out="$(zsh "$d/bin/vde-guide-roadmap.zsh" 2>&1)"
    expect_step "Scenario: a report that says 0 but fails leaves step 10 in progress" "${out}" 10 "in progress"

    d="$(fixture other)"; print -r -- ": > '$d/ran'; print -r -- 'unbacked lines: 0'" > "$d/bin/vde-unbacked-lines.zsh"
    prove "$d" bin/vde-unbacked-lines.zsh
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: another tree's report is not trusted for step 10" "${out}" 10 "in progress"
    test_start "Scenario: looking at another tree runs none of its code"
    [[ ! -e "$d/ran" ]] && test_pass "Scenario: looking at another tree runs none of its code" || test_fail "executed" "the tree's script ran"

    d="$(fixture text)"; : > "$d/tests/lib/wiring-check.zsh"
    for n in 1 2 3 4 5 6 7 8; do print -r -- $'# source tests/lib/wiring-check.zsh\n# print -r -- "Feature: a"' > "$d/tests/unit/c$n.test.zsh"; done
    print -r -- '### Suites read as living documentation (binding)' > "$d/docs/development/testing.md"
    mkdir -p -- "$d/tests/lib" "$d/docs/guides"; : > "$d/tests/lib/suite-vocabulary.zsh"; print -r -- $'## Install\n\n## Use\nScenario: use' > "$d/docs/guides/skeleton.md"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: comments that mention the library leave step 1 not built yet" "${out}" 1 "not built yet"
    expect_step "Scenario: the heading without its statements leaves step 2 not built yet" "${out}" 2 "not built yet"
    expect_step "Scenario: an empty expected file leaves step 4 not built yet" "${out}" 4 "not built yet"
    expect_step "Scenario: commented Feature lines leave step 6 not built yet" "${out}" 6 "not built yet"
    expect_step "Scenario: a skeleton section without a scenario leaves step 8 not built yet" "${out}" 8 "not built yet"
    chmod 000 "$d/docs/guides/skeleton.md"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a skeleton that cannot be read leaves step 8 not built yet" "${out}" 8 "not built yet"
    chmod 600 "$d/docs/guides/skeleton.md"

    out="$(cd "${bare}" && zsh "${TOOL}" 2>&1)"
    expect_step "Scenario: without --root the tool reports its own checkout, not the caller's directory" "${out}" 1 "done"

    # proof alone is not enough: the file must be there and hold something
    d="$(fixture proofonly)"; prove "$d" bin/vde-generate-guides.zsh
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a suite and a mutant for a file that is missing leave step 9 not built yet" "${out}" 9 "not built yet"
    print -r -- '# only a comment' > "$d/bin/vde-generate-guides.zsh"
    out="$(zsh "${TOOL}" --root "$d" 2>&1)"
    expect_step "Scenario: a proven file that holds only a comment leaves step 9 not built yet" "${out}" 9 "not built yet"

    # a step built under another name is reported, never silently missed
    local alike
    for alike in "4:tests/lib/vocabulary.zsh" "5:bin/vde-markdown.zsh" "7:docs/guides/guide-skeleton.md" "9:bin/vde-guide-generate.zsh" "10:bin/vde-unbacked.zsh"; do
        n="${alike%%:*}"; d="$(fixture "alike${n}")"; mkdir -p -- "$d/${alike#*:}:h"; print -r -- 'content' > "$d/${alike#*:}"
        out="$(zsh "${TOOL}" --root "$d" 2>&1)"
        test_start "Scenario: ${alike#*:} is reported as a step ${n} file under another name"
        [[ "$(line_of "${out}" "${n}")" == *"under another name: ${alike#*:}"* ]] \
            && test_pass "Scenario: ${alike#*:} is reported as a step ${n} file under another name" \
            || test_fail "alike ${n}" "got [$(line_of "${out}" "${n}")]"
    done

    # the real repository
    out="$(zsh "${TOOL}" --root "${ROOT}" 2>&1)"
    expect_step "Scenario: in this repository the shared library step is done" "${out}" 1 "done"
    expect_step "Scenario: in this repository the standing order step is done" "${out}" 2 "done"

    test_start "Scenario: in this repository no step is built under a name the roadmap does not expect"
    [[ "${out}" != *'under another name'* ]] && test_pass "Scenario: in this repository no step is built under a name the roadmap does not expect" \
        || test_fail "name drift" "change the constant in the tool: ${out//$'\n'/ | }"

    test_start "Scenario: a root that is not a directory is refused"
    zsh "${TOOL}" --root "${SCRATCH}/nope" >/dev/null 2>&1 && test_fail "refuse" "exit 0 for a missing root" || test_pass "Scenario: a root that is not a directory is refused"

    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
