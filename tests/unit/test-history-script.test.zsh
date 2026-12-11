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
report() { if [[ -n "$2" ]]; then test_fail "$1" "$2"; else test_pass "$1"; fi; }

# Unit tests for bin/vde-test-history.zsh (Signet #779, TS-10 step 4): the CI keeps the test run history between runs in a cache and
# an artifact, and this tool is everything done to that file. It bounds the carried file by bytes and lines and keeps out lines of an
# implausible shape, merges history files in chronological order without duplicates (so overlapping runs and a pull request that
# misses newer base runs lose nothing), extracts one run's lines, and checks the size. The data is untrusted (a cache can be poisoned):
# it is read as text, never evaluated. Every case runs real files with small limits.
#
#   B1  bound leaves a file inside every limit byte for byte.     B2  bound keeps the last N lines.
#   B3  bound keeps the newest bytes within the cap and drops the cut first line.
#   B4  bound drops lines over the length limit and lines that are not a v1 history line.
#   B5  a bound that cannot write leaves the file untouched and exits 1.   B6  a missing or empty file is fine and nothing is created.
#   M1  merge puts the runs of two files in chronological order of run id, a run's own suites in their input order.
#   M2  merge drops exact duplicate lines.   M3  merge skips an input that is missing and writes nothing when none is readable.
#   M4  merge works in place (the output is also an input).   M5  merge keeps the newest N lines.
#   M6  merge of a poisoned input (huge lines, junk) stays inside the limits and keeps the good lines.
#   M7  the byte cap applies to a merged result of inputs that fit separately.   B7  the file is replaced through a temporary file
#       (a new inode when it changes, the same inode when nothing changes), never rewritten in place.
#   S1  since writes the lines after the first COUNT lines; 0 is all, more than the file is none; a bad COUNT is a usage error.
#   C1  check passes at the limit and below, fails above with an ::error:: line and exit 1; a missing file is 0 bytes.
#   U1  usage errors (no subcommand, unknown subcommand, missing arguments, a limit that is not a positive integer) exit 2.

typeset -g TOOL="" SC="" OUT="" RC=0

# hl RUN SUITE: one v1 history line (the shape the runner writes)
hl() {
    print -r -- "{\"v\":1,\"run\":\"$1\",\"ts\":\"2026-12-11T02:40:59Z\",\"tree\":\"232b1d06324f2ed71ee3a26c67dde3fd1f4d44a7\",\"dirty\":false,\"suite\":\"$2\",\"seconds\":1.0,\"containers\":\"0\",\"result\":\"pass\",\"flaky\":false}"
}
# run ARGS...: the tool; sets OUT (stdout and stderr) and RC
run() { OUT="$("${TOOL}" "$@" 2>&1)"; RC=$?; }
# lines FILE: the number of lines
lines() { [[ -f "$1" ]] && { local -a a; a=( "${(@f)$(<"$1")}" ); [[ -s "$1" ]] && print -r -- "${#a}" || print 0; } || print 0; }
fresh() { rm -rf -- "${SC}"/*(N); }

main() {
    if [[ -z "${VDE_ROOT_DIR:-}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:h:h:h}"; fi
    TOOL="${VDE_ROOT_DIR}/bin/vde-test-history.zsh"
    SC="$(mktemp -d "$(vde_test_env_dir)/hist.XXXXXX")" || { print -r -- "cannot make scratch"; return 1; }
    local f="${SC}/h.jsonl" g="${SC}/g.jsonl" o="${SC}/out.jsonl" i why

    test_start "B1 bound leaves a file inside every limit byte for byte"
    fresh; { hl 20261211T000001Z-1-a one.test.zsh; hl 20261211T000001Z-1-a two.test.zsh; } > "${f}"; cp "${f}" "${SC}/orig"
    run bound "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    cmp -s "${f}" "${SC}/orig" || why+="; the file changed"
    report "B1 a file inside the limits is not changed" "${why}"

    test_start "B2 bound keeps the last N lines"
    fresh; for i in {1..9}; do hl 20261211T00000${i}Z-1-a "s${i}.test.zsh"; done > "${f}"
    run --keep 4 bound "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    [[ "$(lines "${f}")" == 4 ]] || why+="; $(lines "${f}") lines, wanted 4"
    [[ "$(<"${f}")" == *s9.test.zsh* && "$(<"${f}")" == *s6.test.zsh* && "$(<"${f}")" != *s5.test.zsh* ]] || why+="; not the newest four"
    report "B2 the newest N lines are kept" "${why}"

    test_start "B3 bound by bytes: the newest bytes within the cap, the cut first line dropped"
    fresh; for i in {1..9}; do hl 20261211T00000${i}Z-1-a "s${i}.test.zsh"; done > "${f}"
    typeset -i one=$(( $(wc -c < "${f}") / 9 ))
    run --cap $(( one * 3 + one / 2 )) bound "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    (( $(wc -c < "${f}") <= one * 3 + one / 2 )) || why+="; $(wc -c < "${f}") bytes, over the cap"
    [[ "$(lines "${f}")" == 3 ]] || why+="; $(lines "${f}") lines, wanted 3 (the cut line must go)"
    [[ "$(tail -1 "${f}")" == *s9.test.zsh* ]] || why+="; the newest line is not last"
    local ln; for ln in "${(@f)$(<"${f}")}"; do [[ "${ln}" == '{"v":1,'*'}' ]] || why+="; a partial line survived"; done
    report "B3 the byte cap keeps whole, newest lines" "${why}"

    test_start "B4 bound drops over-long lines and lines that are not v1 history lines"
    fresh; { hl 20261211T000001Z-1-a keep1.test.zsh; print -r -- "{\"v\":1,\"run\":\"20261211T000002Z-1-a\",\"pad\":\"${(l:700::x:)}\"}"; print -r -- 'not json at all'; print -r -- '{"v":2,"run":"20261211T000003Z-1-a"}'; hl 20261211T000004Z-1-a keep2.test.zsh; } > "${f}"
    run bound "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    [[ "$(lines "${f}")" == 2 && "$(<"${f}")" == *keep1.test.zsh* && "$(<"${f}")" == *keep2.test.zsh* ]] || why+="; wanted exactly the two good lines, got $(lines "${f}")"
    report "B4 implausible lines are dropped" "${why}"

    test_start "B5 a bound that cannot write leaves the file untouched and exits 1"
    if (( EUID == 0 )); then test_pass "B5 skipped: running as root, a read-only directory does not stop root"
    else
        fresh; mkdir "${SC}/ro"; hl 20261211T000001Z-1-a a.test.zsh > "${SC}/ro/h.jsonl"; for i in {1..3}; do hl 20261211T000009Z-1-a "b${i}.test.zsh" >> "${SC}/ro/h.jsonl"; done
        cp "${SC}/ro/h.jsonl" "${SC}/orig"; chmod 555 "${SC}/ro"
        run --keep 2 bound "${SC}/ro/h.jsonl"; why=""
        chmod 755 "${SC}/ro"
        (( RC == 1 )) || why="exit ${RC}, wanted 1"
        cmp -s "${SC}/ro/h.jsonl" "${SC}/orig" || why+="; the file was changed"
        report "B5 a failed write damages nothing" "${why}"
    fi

    test_start "B6 a missing or empty file is fine and nothing is created"
    fresh; run bound "${SC}/none.jsonl"; why=""
    (( RC == 0 )) || why="missing: exit ${RC}"
    [[ ! -e "${SC}/none.jsonl" ]] || why+="; a file was created"
    : > "${f}"; run bound "${f}"; (( RC == 0 )) || why+="; empty: exit ${RC}"
    report "B6 nothing to bound is not an error" "${why}"

    test_start "M1 merge: chronological by run id across files, a run's suites in input order"
    fresh; { hl 20261211T000003Z-1-a r3a.test.zsh; hl 20261211T000003Z-1-a r3b.test.zsh; hl 20261211T000001Z-1-a r1.test.zsh; } > "${f}"
    { hl 20261211T000002Z-1-a r2a.test.zsh; hl 20261211T000002Z-1-a r2b.test.zsh; hl 20261211T000004Z-1-a r4.test.zsh; } > "${g}"
    run merge "${o}" "${f}" "${g}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    local order; order="$(print -r -- "${(j: :)${(@f)$(<"${o}")}}" | grep -oE '[a-z0-9]+\.test\.zsh' | tr '\n' ' ')"
    [[ "${order}" == "r1.test.zsh r2a.test.zsh r2b.test.zsh r3a.test.zsh r3b.test.zsh r4.test.zsh " ]] || why+="; order was: ${order}"
    report "M1 the merged file is chronological and keeps each run's suite order" "${why}"

    test_start "M2 merge drops exact duplicate lines"
    fresh; { hl 20261211T000001Z-1-a one.test.zsh; hl 20261211T000002Z-1-a two.test.zsh; } > "${f}"; { hl 20261211T000002Z-1-a two.test.zsh; hl 20261211T000003Z-1-a three.test.zsh; } > "${g}"
    run merge "${o}" "${f}" "${g}"; why=""
    [[ "$(lines "${o}")" == 3 ]] || why="$(lines "${o}") lines, wanted 3"
    report "M2 overlapping history is not counted twice" "${why}"

    test_start "M3 merge skips a missing input and writes nothing when none is readable"
    fresh; hl 20261211T000001Z-1-a one.test.zsh > "${f}"
    run merge "${o}" "${SC}/nope.jsonl" "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    [[ "$(lines "${o}")" == 1 ]] || why+="; $(lines "${o}") lines, wanted 1"
    rm -f "${o}"; run merge "${o}" "${SC}/nope.jsonl" "${SC}/nope2.jsonl"
    (( RC == 0 )) || why+="; none readable: exit ${RC}"
    [[ ! -e "${o}" ]] || why+="; an output was created from nothing"
    report "M3 missing inputs are normal" "${why}"

    test_start "M4 merge in place: the output is also an input"
    fresh; { hl 20261211T000002Z-1-a two.test.zsh; } > "${f}"; { hl 20261211T000001Z-1-a one.test.zsh; } > "${g}"
    run merge "${f}" "${f}" "${g}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    [[ "$(lines "${f}")" == 2 && "$(head -1 "${f}")" == *one.test.zsh* ]] || why+="; in-place merge wrong: $(lines "${f}") lines"
    report "M4 merging into one of the inputs works" "${why}"

    test_start "M5 merge keeps the newest N lines"
    fresh; for i in {1..6}; do hl 20261211T00000${i}Z-1-a "s${i}.test.zsh"; done > "${f}"
    run --keep 2 merge "${o}" "${f}"; why=""
    [[ "$(lines "${o}")" == 2 && "$(<"${o}")" == *s6.test.zsh* && "$(<"${o}")" == *s5.test.zsh* && "$(<"${o}")" != *s4.test.zsh* ]] || why="not the newest two: $(lines "${o}") lines"
    report "M5 the line bound applies to a merge" "${why}"

    test_start "M6 a poisoned input stays inside the limits and the good lines survive"
    fresh; { for i in {1..5}; do hl 20261211T00000${i}Z-1-a "ok${i}.test.zsh"; done; for i in {1..30}; do print -r -- "{\"v\":1,\"run\":\"20261211T000009Z-1-a\",\"pad\":\"${(l:5000::y:)}\"}"; done; hl 20261211T000010Z-1-a last.test.zsh; } > "${f}"
    run --cap 3000 merge "${o}" "${f}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    (( $(wc -c < "${o}") <= 3000 )) || why+="; $(wc -c < "${o}") bytes, over the cap"
    [[ "$(<"${o}")" != *yyyy* ]] || why+="; a poisoned line survived"
    [[ "$(<"${o}")" == *last.test.zsh* ]] || why+="; the newest good line was lost"
    report "M6 poison is dropped, the history is kept" "${why}"

    test_start "M7 merge: two inputs that are each inside the byte cap but not together are cut to the cap, newest kept"
    fresh; for i in {1..4}; do hl 20261211T00000${i}Z-1-a "a${i}.test.zsh"; done > "${f}"; for i in {5..8}; do hl 20261211T00000${i}Z-1-a "a${i}.test.zsh"; done > "${g}"
    one=$(( $(wc -c < "${f}") / 4 ))
    run --cap $(( one * 5 + one / 2 )) merge "${o}" "${f}" "${g}"; why=""
    (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    (( $(wc -c < "${o}") <= one * 5 + one / 2 )) || why+="; $(wc -c < "${o}") bytes, over the cap"
    [[ "$(lines "${o}")" == 5 && "$(tail -1 "${o}")" == *a8.test.zsh* && "$(<"${o}")" != *a3.test.zsh* ]] || why+="; wanted the newest five, got $(lines "${o}") lines"
    report "M7 the byte cap applies to the merged result" "${why}"

    test_start "B7 the file is replaced, not rewritten: a bound that changes the file gives it a new inode, one that changes nothing keeps it"
    fresh; for i in {1..6}; do hl 20261211T00000${i}Z-1-a "s${i}.test.zsh"; done > "${f}"; why=""
    typeset -i inode_before=$(stat -c %i "${f}")
    run --keep 100 bound "${f}"; (( $(stat -c %i "${f}") == inode_before )) || why+="a bound that changed nothing rewrote the file"
    run --keep 3 bound "${f}"; (( $(stat -c %i "${f}") != inode_before )) || why+="; a bound that changed the file rewrote it in place"
    [[ "$(lines "${f}")" == 3 ]] || why+="; $(lines "${f}") lines, wanted 3"
    report "B7 the write goes through a temporary file and a move" "${why}"

    test_start "S1 since: the lines after the first COUNT lines"
    fresh; for i in {1..5}; do hl 20261211T00000${i}Z-1-a "s${i}.test.zsh"; done > "${f}"; why=""
    run since "${f}" 3 "${o}"; (( RC == 0 )) || why="exit ${RC}: ${OUT}"
    [[ "$(lines "${o}")" == 2 && "$(<"${o}")" == *s4.test.zsh* && "$(<"${o}")" == *s5.test.zsh* ]] || why+="; count 3 gave $(lines "${o}") lines"
    run since "${f}" 0 "${o}"; [[ "$(lines "${o}")" == 5 ]] || why+="; count 0 gave $(lines "${o}") lines"
    run since "${f}" 9 "${o}"; [[ "$(lines "${o}")" == 0 ]] || why+="; count 9 gave $(lines "${o}") lines"
    run since "${f}" abc "${o}"; (( RC == 2 )) || why+="; a bad count exited ${RC}, wanted 2"
    run since "${f}" -1 "${o}"; (( RC == 2 )) || why+="; a negative count exited ${RC}, wanted 2"
    rm -f "${o}"; run since "${SC}/nope.jsonl" 3 "${o}"; { (( RC == 0 )) && [[ ! -e "${o}" ]]; } || why+="; a missing file: exit ${RC}, created=$([[ -e "${o}" ]] && print yes || print no)"
    report "S1 since gives only this run's lines" "${why}"

    test_start "C1 check: passes at the limit, fails above it with an error line, a missing file is 0 bytes"
    fresh; print -rn -- "${(l:100::a:)}" > "${f}"; why=""
    run --limit 100 check "${f}"; (( RC == 0 )) || why="at the limit: exit ${RC}: ${OUT}"
    [[ "${OUT}" == "test run history: 100 bytes (limit 100)" ]] || why+="; line was [${OUT}]"
    print -rn -- "${(l:101::a:)}" > "${f}"; run --limit 100 check "${f}"
    (( RC == 1 )) || why+="; above: exit ${RC}, wanted 1"
    [[ "${OUT}" == *"::error::the test run history is 101 bytes, above the limit of 100"* ]] || why+="; no error line: ${OUT}"
    run --limit 100 check "${SC}/nope.jsonl"; { (( RC == 0 )) && [[ "${OUT}" == *"0 bytes"* ]]; } || why+="; missing file: exit ${RC} [${OUT}]"
    report "C1 the size is verified, not assumed" "${why}"

    test_start "U1 usage errors exit 2"
    why=""
    local -a bad=( "" "frobnicate" "bound" "merge ${o}" "since ${f}" "check" "--cap 0 bound ${f}" "--cap x bound ${f}" "--keep -3 bound ${f}" "--limit 1.5 check ${f}" "--nope bound ${f}" )
    local b
    for b in "${bad[@]}"; do
        run ${=b}
        (( RC == 2 )) || why+="[${b}] exit ${RC}; "
    done
    report "U1 bad invocations are refused before anything is read" "${why}"

    rm -rf -- "${SC}"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
