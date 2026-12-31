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

# Unit tests: bin/vde-gate-clock.zsh (issue #985, moved from a developer's private folder into the repository).
# The clock watches a running push gate and shows the time elapsed, the time expected and the step in progress. It is a loop
# that never ends, so these scenarios load its functions (GC_SELFTEST=1 stops the clock before the loop) and call them on
# fixture data: a fixture history, a fixture repository and a stand-in docker that prints a cache size from a file.

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g TOOL="${ROOT}/bin/vde-gate-clock.zsh"
typeset -g WORK="" HISTORY="" LAST_GATE="" RUNNING_GATE="" UNUSABLE=""

# The fixture is loaded where this file is read, not inside main: typeset in a function would hide GC_IMAGE_INPUTS.
[[ -f "${TOOL}" ]] || { print -r -- "the clock is missing: ${TOOL}"; exit 1; }
GC_SELFTEST=1 source "${TOOL}" || { print -r -- "the clock could not be loaded"; exit 1; }

# A history with three warm runs (Step 2 about 10 s, Proof of Life 301 to 303 s), three cold runs (Step 2 about 290 s, Proof of
# Life 601 to 603 s), one run of another tier and one failed run: the last two must never count.
write_history_with_warm_and_cold_runs() {
    local i
    HISTORY="${WORK}/history.jsonl"
    for i in 1 2 3; do
        print -r -- "{\"tier\":\"full\",\"run\":\"w$i\",\"step\":\"pol: Lifecycle Step 2 - x\",\"seconds\":1$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${HISTORY}"
        print -r -- "{\"tier\":\"full\",\"run\":\"w$i\",\"step\":\"Proof of Life\",\"seconds\":30$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${HISTORY}"
        print -r -- "{\"tier\":\"full\",\"run\":\"c$i\",\"step\":\"pol: Lifecycle Step 2 - x\",\"seconds\":29$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${HISTORY}"
        print -r -- "{\"tier\":\"full\",\"run\":\"c$i\",\"step\":\"Proof of Life\",\"seconds\":60$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${HISTORY}"
    done
    print -r -- '{"tier":"fast","run":"f1","step":"Proof of Life","seconds":9999,"result":"pass","tree":"t"}' >> "${HISTORY}"
    print -r -- '{"tier":"full","run":"x1","step":"Proof of Life","seconds":1,"result":"fail","tree":"t"}' >> "${HISTORY}"
}

# A history in which some rows hold seconds that are not usable numbers (text, true, NaN, Infinity). Only the numbered rows may count:
# two Sovereign suite rows (181 and 182), three Proof of Life rows with Step 2 rows (warm, 301 to 303), and a base image build row.
write_history_with_unusable_seconds() {
    local i
    UNUSABLE="${WORK}/unusable.jsonl"
    for i in 1 2; do
        print -r -- "{\"tier\":\"full\",\"run\":\"s$i\",\"step\":\"Sovereign suite\",\"seconds\":18$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
    done
    for i in 1 2 3; do
        print -r -- "{\"tier\":\"full\",\"run\":\"w$i\",\"step\":\"pol: Lifecycle Step 2 - x\",\"seconds\":1$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
        print -r -- "{\"tier\":\"full\",\"run\":\"w$i\",\"step\":\"Proof of Life\",\"seconds\":30$i,\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
    done
    print -r -- '{"tier":"full","run":"20261213T110000Z-2-2","step":"vde-base build","seconds":250,"result":"pass","tree":"t"}' >> "${UNUSABLE}"
    local bad
    for bad in '"not a number"' 'true' 'NaN' 'Infinity' 'null'; do
        print -r -- "{\"tier\":\"full\",\"run\":\"b\",\"step\":\"Sovereign suite\",\"seconds\":${bad},\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
        print -r -- "{\"tier\":\"full\",\"run\":\"bw\",\"step\":\"Proof of Life\",\"seconds\":${bad},\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
        print -r -- "{\"tier\":\"full\",\"run\":\"bw\",\"step\":\"pol: Lifecycle Step 2 - x\",\"seconds\":${bad},\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
        print -r -- "{\"tier\":\"full\",\"run\":\"20261213T110000Z-2-2\",\"step\":\"vde-base build\",\"seconds\":${bad},\"result\":\"pass\",\"tree\":\"t\"}" >> "${UNUSABLE}"
    done
}

# A repository holding the files a python image is built from, with three branches: one the same as the last gate's tree, one
# with a change in lib/, and one with a change only in the documentation.
write_repository_with_three_branches() {
    local image_input
    mkdir -p "${WORK}/repo/lib" "${WORK}/repo/scripts/setup" "${WORK}/repo/configs/docker"
    git init -q "${WORK}/repo"
    git -C "${WORK}/repo" config user.email t@t
    git -C "${WORK}/repo" config user.name t
    for image_input in "${GC_IMAGE_INPUTS[@]}"; do
        [[ "${image_input}" == lib ]] && image_input=lib/base
        print -r -- "${image_input}" > "${WORK}/repo/${image_input}"
    done
    git -C "${WORK}/repo" add -A
    git -C "${WORK}/repo" commit -qm base
    git -C "${WORK}/repo" branch -q same
    git -C "${WORK}/repo" checkout -q -b libchange
    print -r -- changed >> "${WORK}/repo/lib/x"
    git -C "${WORK}/repo" add -A
    git -C "${WORK}/repo" commit -qm lib
    git -C "${WORK}/repo" checkout -q same
    git -C "${WORK}/repo" checkout -q -b docsonly
    print -r -- more >> "${WORK}/repo/README"
    git -C "${WORK}/repo" add -A
    git -C "${WORK}/repo" commit -qm docs
    git -C "${WORK}/repo" checkout -q same
    local tree
    tree="$(git -C "${WORK}/repo" rev-parse 'HEAD^{tree}')"
    LAST_GATE="${WORK}/last-gate.jsonl"
    print -r -- "{\"tier\":\"full\",\"run\":\"last\",\"step\":\"Proof of Life\",\"seconds\":300,\"result\":\"pass\",\"tree\":\"${tree}\"}" > "${LAST_GATE}"
}

# A stand-in docker that answers "buildx du" with the cache size written in the file FAKE_DOCKER_SIZE, and fails when there is none.
write_stand_in_docker() {
    mkdir -p "${WORK}/bin"
    print -r -- '#!/bin/sh
if [ "$1" = buildx ] && [ "$2" = du ]; then [ -f "$FAKE_DOCKER_SIZE" ] && printf "Total:\t%s\n" "$(cat "$FAKE_DOCKER_SIZE")" && exit 0; exit 1; fi
exit 1' > "${WORK}/bin/docker"
    chmod +x "${WORK}/bin/docker"
    export PATH="${WORK}/bin:${PATH}" FAKE_DOCKER_SIZE="${WORK}/cache-size"
}

# A stand-in ps that prints the process list written in the file FAKE_PS_ROWS (pid, parent pid, seconds running, command line).
write_stand_in_ps() {
    print -r -- '#!/bin/sh
cat "$FAKE_PS_ROWS" 2>/dev/null
exit 0' > "${WORK}/bin/ps"
    chmod +x "${WORK}/bin/ps"
    export FAKE_PS_ROWS="${WORK}/process-list"
}

# with_processes ROW... -- COMMAND...: runs the command while the stand-in ps lists exactly these processes.
with_processes() {
    : > "${FAKE_PS_ROWS}"
    while [[ "$1" != -- ]]; do
        print -r -- "$1" >> "${FAKE_PS_ROWS}"
        shift
    done
    shift
    "$@"
}

# A history in which the gate now running has already written a row of its own (its run id starts with its UTC start time).
write_history_of_a_running_gate() {
    RUNNING_GATE="${WORK}/running.jsonl"
    print -r -- '{"tier":"full","run":"20261213T100000Z-1-1","step":"Proof of Life","seconds":300,"result":"pass","tree":"OLDTREE"}' > "${RUNNING_GATE}"
    print -r -- '{"tier":"full","run":"20261213T110000Z-2-2","step":"Sovereign suite","seconds":180,"result":"pass","tree":"RUNNINGTREE"}' >> "${RUNNING_GATE}"
}

# says_exactly EXPECTED COMMAND...: the command prints exactly EXPECTED.
says_exactly() {
    local expected="$1" actual
    shift
    actual="$("$@")"
    [[ "${actual}" == "${expected}" ]] || { print -r -- "it printed: ${actual}"; return 1; }
}

# says_starting_with PREFIX COMMAND...: what the command prints begins with PREFIX.
says_starting_with() {
    local prefix="$1" actual
    shift
    actual="$("$@")"
    [[ "${actual}" == "${prefix}"* ]] || { print -r -- "it printed: ${actual}"; return 1; }
}

# says_the_number NUMBER COMMAND...: the command prints a number equal to NUMBER.
says_the_number() {
    local expected="$1" actual
    shift
    actual="$("$@")"
    (( actual == expected )) || { print -r -- "it printed: ${actual}"; return 1; }
}

# says_a_whole_number COMMAND...: the command prints digits only.
says_a_whole_number() {
    local actual
    actual="$("$@")"
    [[ "${actual}" == <-> ]] || { print -r -- "it printed: ${actual}"; return 1; }
}

# has_a_third_word_between LOW HIGH COMMAND...: the third word of the output is a number above LOW and below HIGH.
has_a_third_word_between() {
    local low="$1" high="$2" actual
    local -a words
    shift 2
    actual="$("$@")"
    words=( ${=actual} )
    (( words[3] > low && words[3] < high )) || { print -r -- "it printed: ${actual}"; return 1; }
}

# with_cache_size SIZE COMMAND...: runs the command while the stand-in docker reports a build cache of that size.
with_cache_size() {
    local size="$1"
    shift
    print -r -- "${size}" > "${FAKE_DOCKER_SIZE}"
    "$@"
}

# with_a_docker_that_cannot_say COMMAND...: runs the command while the stand-in docker fails.
with_a_docker_that_cannot_say() {
    rm -f "${FAKE_DOCKER_SIZE}"
    "$@"
}

# the_clock_would_watch_the_repository_in WHERE REPOSITORY: from the directory WHERE the clock picks REPOSITORY as the one to watch.
the_clock_would_watch_the_repository_in() {
    local where="$1" expected="$2" chosen
    chosen="$(cd "${where}" && gc_default_repo)"
    [[ "${chosen:A}" == "${expected:A}" ]] || { print -r -- "it chose: ${chosen}"; return 1; }
}

# the_push_instructions_name_the_clock: the pre-push gate section of the GitHub lifecycle guide tells a developer how to watch a gate.
the_push_instructions_name_the_clock() {
    local guide="${ROOT}/docs/development/github-lifecycle.md" section
    section="${"$(<"${guide}")"#*## 6. The Pre-Push Gate}"
    [[ "${section%%$'\n## 7.'*}" == *"zsh bin/vde-gate-clock.zsh"* ]]
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-gate-clock-test-XXXXXX")" || exit 1
    trap 'rm -rf -- "${WORK}"' EXIT
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
    write_history_with_warm_and_cold_runs
    write_history_with_unusable_seconds
    write_repository_with_three_branches
    write_stand_in_docker
    write_stand_in_ps
    write_history_of_a_running_gate
    mkdir -p "${WORK}/not-a-repository"

    feature "The gate clock tells how long a running push gate will take, and why"

    scenario "The Proof of Life is timed by the kind of run it was"
    it "the warm time is the middle of the warm runs only" says_the_number 302 gc_pol_regime_median "${HISTORY}" warm
    it "the cold time is the middle of the cold runs only" says_the_number 602 gc_pol_regime_median "${HISTORY}" cold
    it "a history file that does not exist gives 0" says_the_number 0 gc_pol_regime_median "${WORK}/none.jsonl" warm

    scenario "The clock says whether the gate will be warm or cold, and gives the reason"
    it "the cache is there and no image input changed: warm, with the reason" with_cache_size 4.032GB says_exactly "warm the build cache holds 4.032GB and no image input changed" gc_expect_regime "${WORK}/repo" "${LAST_GATE}" same
    it "the cache is empty: cold" with_cache_size 0B says_exactly "cold the Docker build cache is empty" gc_expect_regime "${WORK}/repo" "${LAST_GATE}" same
    it "a file the image is built from changed: cold, and it names the file" with_cache_size 4.032GB says_starting_with "cold lib changed since the last gate" gc_expect_regime "${WORK}/repo" "${LAST_GATE}" libchange
    it "a change outside the image inputs: warm" with_cache_size 4.032GB says_starting_with "warm " gc_expect_regime "${WORK}/repo" "${LAST_GATE}" docsonly
    it "docker cannot read the cache: unknown" with_a_docker_that_cannot_say says_starting_with "unknown " gc_expect_regime "${WORK}/repo" "${LAST_GATE}" same
    it "a branch that cannot be read: unknown" with_cache_size 4.032GB says_starting_with "unknown " gc_expect_regime "${WORK}/repo" "${LAST_GATE}" nosuchbranch

    scenario "The clock names the step the gate is in"
    it "without a base image build, 100 seconds in is inside the suites" says_starting_with "suites 88." gc_segment 100 8 180 0 320 1
    it "with a 300 second base image build, 300 seconds in is inside it" says_starting_with "vde-base-build 188." gc_segment 300 8 180 300 320 1
    it "the time left counts the base image build" says_exactly "vde-base-build 188. 509." gc_segment 300 8 180 300 320 1
    it "after the base image build the Proof of Life starts" says_starting_with "proof-of-life " gc_segment 600 8 180 300 320 1

    scenario "The gate that is running is not mistaken for the last one"
    it "its own rows are skipped and the gate before it gives the tree" says_exactly OLDTREE gc_last_gate_tree "${RUNNING_GATE}" 1797159605
    it "without a start time the newest row is used" says_exactly RUNNINGTREE gc_last_gate_tree "${RUNNING_GATE}"

    scenario "A row with seconds that are not a usable number is left out, never used"
    it "the step average ignores such rows" says_the_number 181.5 gc_gate_mean "${UNUSABLE}" "Sovereign suite"
    it "the warm Proof of Life time ignores such rows" says_the_number 302 gc_pol_regime_median "${UNUSABLE}" warm
    it "the base image build time of this gate ignores such rows" says_the_number 250 gc_base_in_this_run "${UNUSABLE}" 1797159605
    it "a plain number is kept as it is" says_exactly 3.5 gc_number_or_zero 3.5
    it "a whole number is kept as it is" says_exactly 42 gc_number_or_zero 42
    it "text becomes 0" says_exactly 0 gc_number_or_zero "not a number"
    it "an array subscript becomes 0" says_exactly 0 gc_number_or_zero 'a[1]'
    it "NaN becomes 0" says_exactly 0 gc_number_or_zero NaN
    it "nothing at all becomes 0" says_exactly 0 gc_number_or_zero ""

    scenario "The clock finds the push gate that is running"
    it "no gate in the process list: none is found" with_processes " 10 1 500 zsh some-other-program" -- says_exactly "0 -" gc_find_gate
    it "a gate under a git push is found with its seconds and the branch pushed" with_processes " 10 1 500 git push origin fix/one" " 11 10 400 zsh /repo/githooks/gate-tree.zsh full" -- says_exactly "400 fix/one" gc_find_gate
    it "a gate that is not under a git push (a test fixture) is never taken for it" with_processes " 20 1 100 zsh /tmp/fixture/githooks/gate-tree.zsh full" -- says_exactly "0 -" gc_find_gate
    it "of two gates under a push, the newest one is found" with_processes " 10 1 500 git push origin fix/one" " 11 10 400 zsh /repo/githooks/gate-tree.zsh full" " 30 1 90 git push origin fix/two" " 31 30 80 zsh /repo/githooks/gate-tree.zsh full" -- says_exactly "80 fix/two" gc_find_gate

    scenario "The clock reads how long the python image has been building"
    it "a build that has run 500 seconds is reported as 500" with_processes " 500 /bin/zsh bin/vde create python" -- says_exactly 500 gc_create_python_seconds
    it "no build running: 0" with_processes " 20 zsh some-other-program" -- says_exactly 0 gc_create_python_seconds

    scenario "The clock watches the repository it is run from"
    it "run inside a repository, it watches that repository" the_clock_would_watch_the_repository_in "${WORK}/repo" "${WORK}/repo"
    it "run outside any repository, it watches the repository it belongs to" the_clock_would_watch_the_repository_in "${WORK}/not-a-repository" "${ROOT}"

    scenario "The push instructions tell a developer how to watch a gate"
    it "the pre-push gate section of the lifecycle guide names the clock command" the_push_instructions_name_the_clock

    spec_summary
}
main
exit $?
