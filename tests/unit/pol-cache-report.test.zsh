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

# Unit Tests: bin/vde-pol-cache-report.zsh, the Proof of Life and build cache report (follows the push gate's cache reading).
#
# The pre-push gate records, per full-tier run, "pol-cache before: <size>" and "pol-cache after: <size>" next to the
# "Proof of Life" step time (lib/vde-gate-history). The report reads that history (read only) and says whether the slow
# Proof of Life runs started with a smaller build cache. Rules, each with a case:
#   R1  a missing history and an empty history are reported, not failed (exit 0)
#   R2  one run: the reading is listed and the verdict says there are too few readings
#   R3  sizes are read in decimal units (B, kB, MB, GB, TB); the median is in bytes
#   R4  a run whose reading is unknown counts as a Proof of Life run but not as a reading
#   R5  slow runs (more than 1.5 times the median time) that started below the median cache size: "smaller cache"
#   R6  slow runs that started with a large cache: "no link"
#   R7  no slow run: "no slow runs"
#   R8  only full-tier runs and passing Proof of Life steps count
#   R9  malformed lines, long lines and text that looks like a command are ignored and never run
#   R10 --last N limits the window to the newest N runs with a reading
#   R11 the output is the same with a comma-decimal locale in the environment
#   R12 the history file is not changed; an unknown option and a missing value are usage errors (exit 2)

typeset -g TOOL="" SCRATCH="" OUT="" RC=0 HIST=""

# L RUN TIER STEP SECONDS RESULT: one v1 gate-history line (timestamp from the run id's second part, fixed day)
L() { print -r -- "{\"v\":1,\"run\":\"$1\",\"ts\":\"2026-12-11T10:00:00Z\",\"tree\":\"$(printf '0%.0s' {1..40})\",\"dirty\":false,\"tier\":\"$2\",\"step\":\"$3\",\"seconds\":$4,\"result\":\"$5\"}"; }

# mk N BEFORE AFTER POLSECONDS [RESULT]: appends the lines of full-tier run number N
mk() {
    local id="20261211T1000${(l:2::0:)1}Z-1-00001"
    L "${id}" full "Sovereign Audit" 1.0 pass >> "${HIST}"
    L "${id}" full "pol-cache before: $2" 0.0 pass >> "${HIST}"
    L "${id}" full "pol-cache after: $3" 0.0 pass >> "${HIST}"
    L "${id}" full "Proof of Life" "$4" "${5:-pass}" >> "${HIST}"
}

run_tool() { OUT="$("${TOOL}" --file "${HIST}" "$@" 2>&1)"; RC=$?; }

expect() {
    local label="$1" want="$2" f miss=""; shift 2
    test_start "${label}"
    for f in "$@"; do [[ "${OUT}" == *"${f}"* ]] || miss+=" [${f}]"; done
    if (( RC == want )) && [[ -z "${miss}" ]]; then test_pass "${label}"
    else test_fail "${label}" "rc ${RC} (wanted ${want}); missing:${miss}; output: ${OUT//$'\n'/ | }"; fi
}

refuse() {  # refuse LABEL NEEDLE...: the output must hold none of the needles
    local label="$1" f hit=""; shift
    test_start "${label}"
    for f in "$@"; do [[ "${OUT}" == *"${f}"* ]] && hit+=" [${f}]"; done
    if [[ -z "${hit}" ]]; then test_pass "${label}"; else test_fail "${label}" "found:${hit}; output: ${OUT//$'\n'/ | }"; fi
}

main() {
    if [[ -z "${VDE_ROOT_DIR}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"; fi
    TOOL="${VDE_ROOT_DIR}/bin/vde-pol-cache-report.zsh"
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/polcache.XXXXXX")" || { print -r -- "cannot make scratch"; return 1; }
    HIST="${SCRATCH}/history.jsonl"
    local i

    run_tool
    expect "R1 a missing history is reported, not failed" 0 "no gate history"
    : > "${HIST}"; run_tool
    expect "R1 an empty history is reported" 0 "readings: 0" "too few readings"

    rm -f -- "${HIST}"; mk 1 4.855GB 4.9GB 341.0; run_tool
    expect "R2 one run: the reading is listed, too few readings" 0 "readings: 1" "4.855GB" "341.0" "too few readings"

    rm -f -- "${HIST}"; mk 1 1kB 1kB 300.0; mk 2 2MB 2MB 310.0; mk 3 3GB 3GB 320.0; run_tool
    expect "R3 units are decimal: the median of 1 kB, 2 MB and 3 GB is 2000000 bytes" 0 "median cache before (bytes): 2000000"
    rm -f -- "${HIST}"; mk 1 0B 0B 300.0; mk 2 1TB 1TB 310.0; mk 3 5kB 5kB 320.0; run_tool
    expect "R3 B and TB are read: the median of 0 B, 1 TB and 5 kB is 5000 bytes" 0 "median cache before (bytes): 5000"

    rm -f -- "${HIST}"; mk 1 1B 1B 300.0; mk 2 1TB 1TB 310.0; mk 3 5TB 5TB 320.0; run_tool
    expect "R3 TB is read: the median of 1 B, 1 TB and 5 TB is 1000000000000 bytes" 0 "median cache before (bytes): 1000000000000"
    rm -f -- "${HIST}"; mk 1 1GB 1GB 300.0; mk 2 unknown unknown 310.0; mk 3 2GB 2GB 320.0; run_tool
    expect "R4 an unknown reading is a Proof of Life run but not a reading" 0 "readings: 2" "Proof of Life runs: 3"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5; do mk ${i} 9GB 9GB 340.0; done
    for i in 6 7 8; do mk ${i} 1GB 1GB 620.0; done
    run_tool
    expect "R5 slow runs that started below the median cache: smaller cache" 0 "readings: 8" "median Proof of Life seconds: 340.0" "slow runs: 3" "slow runs with a cache below the median size: 3" "verdict: slow runs start with a smaller cache"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5; do mk ${i} 1GB 1GB 340.0; done
    for i in 6 7 8; do mk ${i} 9GB 9GB 620.0; done
    run_tool
    expect "R6 slow runs that started with a large cache: no link" 0 "slow runs: 3" "slow runs with a cache below the median size: 0" "verdict: no link between cache size and Proof of Life time"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5 6; do mk ${i} ${i}GB ${i}GB 340.0; done
    run_tool
    expect "R7 no slow run: no slow runs" 0 "slow runs: 0" "verdict: no slow runs"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5 6; do mk ${i} 5GB 5GB 340.0; done
    L 20261211T100099Z-1-00001 fast "pol-cache before: 1GB" 0.0 pass >> "${HIST}"
    L 20261211T100099Z-1-00001 fast "Proof of Life" 900.0 pass >> "${HIST}"
    mk 7 5GB 5GB 900.0 fail
    run_tool
    expect "R8 a fast-tier line and a failed Proof of Life are not counted" 0 "readings: 6" "slow runs: 0"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5 6; do mk ${i} 5GB 5GB 340.0; done
    print -r -- 'not json at all' >> "${HIST}"
    print -r -- '{"v":1,"run":"x","step":"pol-cache before: $(touch '"${SCRATCH}"'/pwned)"}' >> "${HIST}"
    L 20261211T100088Z-1-00001 full 'pol-cache before: $(touch '"${SCRATCH}"'/pwned2)' 0.0 pass >> "${HIST}"
    L 20261211T100088Z-1-00001 full "Proof of Life" 340.0 pass >> "${HIST}"
    print -r -- "{\"v\":1,\"run\":\"$(printf 'a%.0s' {1..700})\"}" >> "${HIST}"
    run_tool
    test_start "R9 text that looks like a command is never run"
    if [[ ! -e "${SCRATCH}/pwned" && ! -e "${SCRATCH}/pwned2" ]]; then test_pass "R9 nothing was created"; else test_fail "R9" "a command in the history was run"; fi
    expect "R9 malformed, long and command-like lines do not count as readings" 0 "readings: 6"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5 6 7 8; do mk ${i} ${i}GB ${i}GB 340.0; done
    run_tool --last 3
    expect "R10 --last 3 limits the window to 3 readings" 0 "readings: 3"

    rm -f -- "${HIST}"
    for i in 1 2 3 4 5; do mk ${i} 9GB 9GB 340.0; done
    for i in 6 7 8; do mk ${i} 1GB 1GB 620.0; done
    run_tool; local plain="${OUT}"
    OUT="$(LC_ALL=de_DE.UTF-8 LC_NUMERIC=de_DE.UTF-8 "${TOOL}" --file "${HIST}" 2>&1)"; RC=$?
    test_start "R11 the output is the same with a comma-decimal locale"
    if [[ "${OUT}" == "${plain}" && -n "${plain}" ]]; then test_pass "R11 same output"; else test_fail "R11" "plain: ${plain//$'\n'/ | } || locale: ${OUT//$'\n'/ | }"; fi

    local before_sum after_sum
    before_sum="$(cksum < "${HIST}")"; run_tool; after_sum="$(cksum < "${HIST}")"
    test_start "R12 the history file is not changed"
    if [[ "${before_sum}" == "${after_sum}" ]]; then test_pass "R12 unchanged"; else test_fail "R12" "the file changed"; fi
    run_tool --nope
    expect "R12 an unknown option is a usage error" 2 "usage"
    run_tool --last
    expect "R12 an option without a value is a usage error" 2 "usage"
    run_tool --last 0
    expect "R12 a window that is not a whole number above zero is a usage error" 2 "usage"

    rm -rf -- "${SCRATCH}"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
