#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# Unit suite for tests/lib/suite-vocabulary.zsh, the words a suite uses to read as living documentation (#937).
#===============================================================================
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
typeset -gr ROOT="${_VDE_SELF:A:h:h:h}"
typeset -gr LIBRARY="${ROOT}/tests/lib/suite-vocabulary.zsh"

# run BODY: BODY in a fresh zsh that sourced the library; sets OUT and RC.
run() {
    OUT="$(zsh -f -c "source ${(q)LIBRARY} || exit 9; $1" 2>&1)"
    RC=$?
}

# The words under test also report this suite's results, so a broken `it` could hide itself. Prove it first, in plain zsh.
run 'it "p" true; it "x" false; spec_summary'
if (( RC != 1 )) || [[ "$OUT" != *'[FAIL] x'* || "$OUT" != *'Passed: 1  Failed: 1'* ]]; then
    print -r -- "the vocabulary cannot report a failing check: status ${RC}: ${OUT}"
    exit 1
fi
source "${ROOT}/tests/lib/suite-vocabulary.zsh" || exit 1

# says BODY STATUS TEXT...: BODY ends with STATUS and prints every TEXT.
says() {
    local body="$1" want="$2" text
    shift 2
    run "$body"
    (( RC == want )) || { print -r -- "status ${RC}, wanted ${want}: ${OUT}"; return 1; }
    for text in "$@"; do
        [[ "$OUT" == *"$text"* ]] || { print -r -- "missing '${text}' in: ${OUT}"; return 1; }
    done
}

plain_when_piped() {
    run 'it a true; it b false; true'
    [[ "$OUT" != *$'\e'* ]] || { print -r -- "colour in piped output: ${(V)OUT}"; return 1; }
}

main() {
    local nl=$'\n'
    feature "A suite reads as a description of the project"

    scenario "The run is laid out like the Proof of Life"
    it "A feature, its scenario and its sentences are indented in that order" \
        says 'feature F; scenario S; it T true' 0 "Feature: F${nl}  Scenario: S${nl}    [PASS] T"
    it "A sentence with marks in it is printed exactly as written" \
        says "it 'a & b %s \\ c' true" 0 '[PASS] a & b %s \ c'

    scenario "A sentence passes only when its check passes"
    it "A failing check shows its status and what it printed, below the sentence" \
        says 'bad() { print why; return 3 }; it T bad; spec_summary' 1 "    [FAIL] T${nl}      exit 3: why"
    it "A sentence given no check fails" \
        says 'it T; spec_summary' 1 "[FAIL] T" "no check was given"
    it "A check that finds nothing passes" \
        says 'it_finds_nothing T true; spec_summary' 0 "[PASS] T"
    it "A check that prints a finding fails, even with status 0" \
        says 'it_finds_nothing T print PROBLEM; spec_summary' 1 "[FAIL] T" "PROBLEM"
    it "A check that prints only blank lines is not finding nothing" \
        says 'it_finds_nothing T print; spec_summary' 1 "[FAIL] T"
    it "A check that finds nothing but ends badly fails" \
        says 'it_finds_nothing T false; spec_summary' 1 "[FAIL] T"

    it "Piped output carries no colour codes" plain_when_piped
    it "Colour, when asked for, marks only the verdict" \
        says 'VDE_SPEC_COLOR=1; source '"${(q)LIBRARY}"'; test_pass p; test_fail f' 0 \
        $'    \e[0;32m[PASS]\e[0m p' $'    \e[0;31m[FAIL]\e[0m f'

    scenario "The run ends with its counts"
    it "Passes and failures are counted" \
        says 'it a true; it b false; spec_summary' 1 "Passed: 1  Failed: 1"
    it "A run that checked nothing is a failure" \
        says 'feature F; spec_summary' 1 "Passed: 0  Failed: 0"
    it "The shared wiring checks report through the same words" \
        says 'test_start x; test_pass y; test_fail z why; spec_summary' 1 "    [PASS] y" "    [FAIL] z" "Passed: 1  Failed: 1"

    spec_summary
}

main "$@"
