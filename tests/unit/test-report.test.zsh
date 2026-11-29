#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the test report over the run history (Signet #779, step D): bin/vde-test-report.zsh
#
#   [--file PATH] [--runs N] [--top N] [--format text|json]
#
# Every fixture line is a real-shaped v1 line: run id YYYYMMDDTHHMMSSZ-PID-NNNNN generated from an index (mkid), a real ts
# that is the same instant, and a tree of 40 hex zeros. Expected numbers are computed by hand in each case.
#
# Cases (hand-made history files under SCRATCH, expected numbers computed by hand below):
#   S1  slowest suites: mean-descending rows, each with its mean, max and runs
#   S2  flakiest suites: flaky and fail counts, a clean suite absent; 'none' when nothing flaked
#   S3  run time trend: rows oldest first with seconds sums and flaky/fail counts; slower, faster, steady;
#       fewer than 4 runs prints 'trend: not enough runs (need 4)'
#   S4  window: --runs keeps the newest N run ids by id order, whatever the file order
#   S5  malformed lines (garbage, a v:2 line, a truncated line, an extra field) are skipped and counted
#   S5b suite names: only the JSON escapes are readable; \q, \x41, \u12 (short), \uZZZZ and a trailing lone backslash
#       are each skipped and counted; the valid escapes \" \\ \/ \b \f \n \r \t A are each accepted as a record
#   S6  an empty file and a missing default file print 'No test history yet' (exit 0); a missing --file exits 2
#   S7  usage errors exit 2 with usage on stderr and nothing on stdout; -h exits 0
#   S8  --top limits the table rows
#   S9  json: one line, the exact shape (a strict regex over every entry: suite, numbers, run ids, trend_summary),
#       counts equal the text report's, escaped suite names kept; NaN, 1,5 and an empty number each fail the shape
#   S10 LC_ALL=en_DK.utf8 gives the same text output as LC_ALL=C (skips loudly without the locale)
#   S11 the header counts the runs recorded on a dirty tree
#   S12 the default file: VDE_TEST_HISTORY_FILE is honoured; 'off' is not a path; no crash
#   S13 a suite name with $(...) and backticks is data: no command runs, the name prints literally
#   S14 a 20 000-line history finishes within 120 s. This is a HANG DETECTOR, not a speed bound: it only catches a
#       report that stops responding. The clock is the monotonic vde_test_now (lib/vde-test-env), not EPOCHREALTIME.
#   V1  each of eight invalid lines (bad run id, bad ts, short tree, seconds 08.0, seconds 1, a containers word,
#       result pass with flaky true, result flaky with flaky false) is skipped and counted, one file per line,
#       two valid runs beside it
#   V2  the exact 5 percent boundary: 20.0 then 21.0 is steady (+5.0 percent); 20.0 then 21.1 is slower
#   V3  the json trend_summary fields and values equal the text trend line's numbers: slower, faster, steady,
#       and not-enough-runs with null means and change
#   V4  the default file in a repository nested under another repository is refused (exit 2, the message, and no
#       enclosing history printed); a copy at the top level of its own repository still reads its history (control)
#   D1-D8 delivery health (DORA measures, Signet #784): pipeline duration, change failure rate, recovery time, an open
#       streak, a run with two failed suites, --runs window, a decimal-comma locale, and the section order
#   D9-D11 a run id whose date is impossible (minute 99; the shape is valid): it is a run, but it neither starts nor
#       ends a recovery; no negative number ever prints; currently failing is the newest run by id having a fail result
#   D12    a run id whose date does not exist but that the date parser moves to a real one (November 31 becomes
#          December 1): the run has no usable clock, so it is ignored for recovery time (90000.0 s, not a wrong value).
#   D13    a failure streak at the Unix epoch is still measured (an epoch of 0 is a real time, not 'no streak').
#   D14    a window that starts in the middle of a streak measures only the streak part inside it (--runs 2 gives 3600.0,
#          --runs 1 gives no recovery, the full window gives 7200.0).
#   D15    a non-empty history whose every line is unreadable: 0 of 0 runs, 'nothing to measure', dora null.
#   D16    dora is a TOP-LEVEL null in the no-history and the all-unreadable JSON (parsed, not matched as text).

typeset ROOT="${0:A:h:h:h}"
typeset REPORT="${ROOT}/bin/vde-test-report.zsh"
typeset -r TREE="$(printf '%040d' 0)"
typeset -g OUT='' ERR='' RC=0 REP_CWD='' SEC='' SEC_FOUND='' ROW='' REASON='' WHY='' UWHY='' RID='' RTS=''
typeset -ga REP_EXTRA=() ORD=() INTS=()
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
# not ((x++)): that returns 1 when x was 0 and would trip the `&& pass || fail` pattern
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

# finish_case PASS-MESSAGE FAIL-NAME: the case passes when WHY is empty
finish_case() {
    if [[ -z "${WHY}" ]]; then
        test_pass "$1"
    else
        test_fail "$2" "${WHY# }"
    fi
    WHY=''
}

if [[ ! -x "${REPORT}" ]]; then
    test_start "the report script exists and is executable (bin/vde-test-report.zsh)"
    test_fail "bin/vde-test-report.zsh" "missing or not executable; no case ran"
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    exit 1
fi

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/test-report.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT
mkdir -p "${SCRATCH}/home" || exit 1

# ---------------------------------------------------------------------------
# Harness
# ---------------------------------------------------------------------------

mkid() {  # mkid N: sets RID (a real-shaped run id) and RTS (the same instant as a ts) for index N (1..86399): N seconds after 00:00:00Z on 2026-11-28, so ids order by index
    local -i n="$1"
    printf -v RID '20261128T%02d%02d%02dZ-%d-%05d' $(( n / 3600 )) $(( n % 3600 / 60 )) $(( n % 60 )) $(( 4000 + n )) 1
    printf -v RTS '2026-11-28T%02d:%02d:%02dZ' $(( n / 3600 )) $(( n % 3600 / 60 )) $(( n % 60 ))
}

# The run ids and ts used by the cases: R1..R5 at indices 1..5 (so R1 is the oldest)
mkid 1; typeset R1="${RID}" TS1="${RTS}"
mkid 2; typeset R2="${RID}" TS2="${RTS}"
mkid 3; typeset R3="${RID}" TS3="${RTS}"
mkid 4; typeset R4="${RID}" TS4="${RTS}"
mkid 5; typeset R5="${RID}" TS5="${RTS}"

mkfull() {  # mkfull RUN TS TREE DIRTY SUITE SECONDS CONTAINERS RESULT FLAKY: one history line with every field as given (the suite text is written verbatim)
    print -r -- "{\"v\":1,\"run\":\"$1\",\"ts\":\"$2\",\"tree\":\"$3\",\"dirty\":$4,\"suite\":\"$5\",\"seconds\":$6,\"containers\":\"$7\",\"result\":\"$8\",\"flaky\":$9}"
}

mkl() {  # mkl RUN TS SUITE SECONDS RESULT [DIRTY]: one valid history line; flaky is true exactly when RESULT is flaky
    local fl=false
    [[ "$5" == flaky ]] && fl=true
    mkfull "$1" "$2" "${TREE}" "${6:-false}" "$3" "$4" 'n/a' "$5" "${fl}"
}

wfile() {  # wfile PATH LINE...: write the lines to PATH, one per line
    print -r -l -- "${@:2}" > "$1"
}

run_rep() {  # run_rep ARGS...: run the report in REP_CWD (default SCRATCH) with a clean environment -> OUT, ERR, RC
    ( cd -- "${REP_CWD:-${SCRATCH}}" && env -i HOME="${SCRATCH}/home" PATH="${PATH}" LC_ALL=C \
        "${REP_EXTRA[@]}" zsh "${REPORT}" "$@" ) > "${SCRATCH}/cap.out" 2> "${SCRATCH}/cap.err"
    RC=$?
    OUT="$(<"${SCRATCH}/cap.out")"
    ERR="$(<"${SCRATCH}/cap.err")"
}

section_of() {  # section_of START END -> SEC: the OUT lines after the line holding START, up to the line holding END (END empty: to the end); SEC_FOUND when START is present
    local line
    local -i on=0
    SEC=''
    SEC_FOUND=''
    for line in "${(@f)OUT}"; do
        if (( on == 0 )); then
            if [[ "${line}" == *"$1"* ]]; then
                on=1
                SEC_FOUND=1
            fi
            continue
        fi
        if [[ -n "$2" && "${line}" == *"$2"* ]]; then break; fi
        SEC+="${line}"$'\n'
    done
}

order_in() {  # order_in TEXT NAME... -> ORD: the NAMEs in the order of their first line in TEXT (absent NAMEs are left out)
    local line n
    ORD=()
    for line in "${(@f)1}"; do
        for n in "${@:2}"; do
            [[ "${line}" == *"${n}"* ]] || continue
            (( ${ORD[(Ie)${n}]} == 0 )) && ORD+=( "${n}" )
        done
    done
}

row_of() {  # row_of TEXT NAME -> ROW: the first line of TEXT that holds NAME; status 1 when there is none
    local line
    ROW=''
    for line in "${(@f)1}"; do
        if [[ "${line}" == *"$2"* ]]; then
            ROW="${line}"
            return 0
        fi
    done
    return 1
}

ints_of() {  # ints_of TEXT -> INTS: the whole-number tokens of TEXT, numerically sorted (tokens with letters and decimals are skipped)
    local tok t
    INTS=()
    for tok in ${=1}; do
        [[ "${tok}" == *[[:alpha:]]* ]] && continue
        t="${tok//[^0-9.]/}"
        [[ -n "${t}" && "${t}" != *[^0-9]* ]] && INTS+=( "${t}" )
    done
    INTS=( ${(n)INTS} )
}

row_reason() {  # row_reason TEXT NAME "DECIMALS" "INTS" -> REASON: empty when NAME's row holds every DECIMAL and exactly the sorted whole numbers INTS
    local d
    REASON=''
    if ! row_of "$1" "$2"; then
        REASON=" ${2}: no row"
        return 0
    fi
    for d in ${=3}; do
        [[ "${ROW}" == *"${d}"* ]] || REASON+=" ${2}: row lacks ${d}"
    done
    ints_of "${ROW}"
    [[ "${INTS[*]}" == "${4}" ]] || REASON+=" ${2}: whole numbers [${INTS[*]}](want [${4}])"
}

has_token() {  # has_token TEXT VALUE: status 0 when a whitespace token of TEXT equals VALUE once + % ( ) , = : are stripped
    local tok t
    for tok in ${=1}; do
        t="${tok//[+%(),=:]/}"
        [[ "${t}" == "$2" ]] && return 0
    done
    return 1
}

usage_case() {  # usage_case ARGS...: a usage error: exit 2, nothing on stdout, usage on stderr -> UWHY
    run_rep "$@"
    UWHY=''
    [[ "${RC}" == 2 ]] || UWHY+=" rc=${RC}(want 2)"
    [[ -z "${OUT}" ]] || UWHY+=" stdout is not empty"
    [[ "${(L)ERR}" == *usage* ]] || UWHY+=" no usage on stderr"
}

# The strict shape of the json report (one line). Every entry's fields are matched; a number is -?digits.digits (or an
# integer for counts), a suite name is a JSON string with only the JSON escapes, a run id is the v1 run id shape.
typeset STR_RE='"([^"\\]|\\.)*"'
typeset NUM_RE='-?(0|[1-9][0-9]*)\.[0-9]+'
typeset INT_RE='(0|[1-9][0-9]*)'
typeset RUNID_RE='"[0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{5}"'
typeset NUMN_RE="(${NUM_RE}|null)"
typeset SLOW_E='\{"suite":'"${STR_RE}"',"mean":'"${NUM_RE}"',"max":'"${NUM_RE}"',"runs":'"${INT_RE}"'\}'
typeset FLAKY_E='\{"suite":'"${STR_RE}"',"flaky":'"${INT_RE}"',"fail":'"${INT_RE}"',"runs":'"${INT_RE}"'\}'
typeset TREND_E='\{"run":'"${RUNID_RE}"',"seconds":'"${NUM_RE}"',"flaky":'"${INT_RE}"',"fail":'"${INT_RE}"'\}'
# the dora object (delivery health): one-decimal numbers (printf %.1f), integer counts, null or true/false as stated
typeset DORA_NUM='(0|[1-9][0-9]*)\.[0-9]'
typeset DORA_NUMN="(${DORA_NUM}|null)"
typeset DORA_E='\{"pipeline_seconds_mean":'"${DORA_NUM}"',"pipeline_seconds_max":'"${DORA_NUM}"',"runs_with_failure":'"${INT_RE}"',"change_failure_percent":'"${DORA_NUM}"',"recoveries":'"${INT_RE}"',"mean_recovery_seconds":'"${DORA_NUMN}"',"currently_failing":(true|false)\}'
typeset JSON_RE=''

arr_re() {  # arr_re ENTRY -> the regex for a JSON array of zero or more ENTRY objects
    print -r -- '\[(('"$1"')(,('"$1"'))*)?\]'
}

build_json_re() {  # build_json_re -> JSON_RE: the whole report line
    JSON_RE='^\{"file":'"${STR_RE}"',"runs":'"${INT_RE}"',"recorded_runs":'"${INT_RE}"',"skipped_lines":'"${INT_RE}"''
    JSON_RE+=',"slowest":'"$(arr_re "${SLOW_E}")"',"flakiest":'"$(arr_re "${FLAKY_E}")"',"trend":'"$(arr_re "${TREND_E}")"''
    JSON_RE+=',"trend_summary":\{"first_half_mean":'"${NUMN_RE}"',"second_half_mean":'"${NUMN_RE}"''
    JSON_RE+=',"change_percent":'"${NUMN_RE}"',"verdict":"(slower|faster|steady|not-enough-runs)"\}'
    JSON_RE+=',"dora":'"${DORA_E}"'\}$'
}
build_json_re

json_dora_top_null() {  # json_dora_top_null TEXT: status 0 when TEXT parses as one JSON object whose top-level dora is null
    print -r -- "$1" | python3 -I -c 'import sys,json; d=json.loads(sys.stdin.read()); sys.exit(0 if ("dora" in d and d["dora"] is None) else 1)'
}

typeset LOC_PROBE=''
LOC_PROBE="$(LC_ALL=en_DK.utf8 zsh -c 'printf "%.1f" 1.5' 2>/dev/null)"

# ---------------------------------------------------------------------------
# S1: slowest suites: mean-descending rows; mean, max and runs
#   slow-a: 1.0, 3.0 -> mean 2.0 max 3.0 runs 2
#   slow-b: 5.0, 6.0 -> mean 5.5 max 6.0 runs 2
#   fast-c: 0.5, 0.5 -> mean 0.5 max 0.5 runs 2
# ---------------------------------------------------------------------------

test_start "S1 slowest suites: rows in mean order (slow-b, slow-a, fast-c); each row holds its mean, max and runs"
typeset F1="${SCRATCH}/s1.jsonl"
wfile "${F1}" \
    "$(mkl "${R1}" "${TS1}" slow-a.test.zsh 1.0 pass)" \
    "$(mkl "${R2}" "${TS2}" slow-a.test.zsh 3.0 pass)" \
    "$(mkl "${R1}" "${TS1}" slow-b.test.zsh 5.0 pass)" \
    "$(mkl "${R2}" "${TS2}" slow-b.test.zsh 6.0 pass)" \
    "$(mkl "${R1}" "${TS1}" fast-c.test.zsh 0.5 pass)" \
    "$(mkl "${R2}" "${TS2}" fast-c.test.zsh 0.5 pass)"
run_rep --file "${F1}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
section_of 'SLOWEST SUITES' 'FLAKIEST SUITES'
[[ -n "${SEC_FOUND}" ]] || WHY+=" no SLOWEST SUITES heading"
order_in "${SEC}" slow-a.test.zsh slow-b.test.zsh fast-c.test.zsh
[[ "${ORD[*]}" == 'slow-b.test.zsh slow-a.test.zsh fast-c.test.zsh' ]] || WHY+=" row order=[${ORD[*]}]"
row_reason "${SEC}" slow-b.test.zsh '5.5 6.0' '2'; WHY+="${REASON}"
row_reason "${SEC}" slow-a.test.zsh '2.0 3.0' '2'; WHY+="${REASON}"
row_reason "${SEC}" fast-c.test.zsh '0.5' '2'; WHY+="${REASON}"
finish_case "S1 slowest: slow-b (mean 5.5, max 6.0, runs 2), slow-a (2.0, 3.0, 2), fast-c (0.5, 0.5, 2), in that order" \
    "S1 slowest suites"

# ---------------------------------------------------------------------------
# S2: flakiest suites: flaky and fail counts; a clean suite is absent; 'none' when nothing flaked
#   flk-x: flaky, flaky, pass    -> flaky 2 fail 0 runs 3
#   bad-y: fail, fail, pass      -> flaky 0 fail 2 runs 3
#   mix-z: flaky, fail, fail     -> flaky 1 fail 2 runs 3
#   clean-w: pass, pass, pass    -> absent
# ---------------------------------------------------------------------------

test_start "S2 flakiest suites: flaky and fail counts per suite; a clean suite is absent from the table"
typeset F2="${SCRATCH}/s2.jsonl"
wfile "${F2}" \
    "$(mkl "${R1}" "${TS1}" flk-x.test.zsh 1.0 flaky)" \
    "$(mkl "${R2}" "${TS2}" flk-x.test.zsh 1.0 flaky)" \
    "$(mkl "${R3}" "${TS3}" flk-x.test.zsh 1.0 pass)" \
    "$(mkl "${R1}" "${TS1}" bad-y.test.zsh 1.0 fail)" \
    "$(mkl "${R2}" "${TS2}" bad-y.test.zsh 1.0 fail)" \
    "$(mkl "${R3}" "${TS3}" bad-y.test.zsh 1.0 pass)" \
    "$(mkl "${R1}" "${TS1}" mix-z.test.zsh 1.0 flaky)" \
    "$(mkl "${R2}" "${TS2}" mix-z.test.zsh 1.0 fail)" \
    "$(mkl "${R3}" "${TS3}" mix-z.test.zsh 1.0 fail)" \
    "$(mkl "${R1}" "${TS1}" clean-w.test.zsh 1.0 pass)" \
    "$(mkl "${R2}" "${TS2}" clean-w.test.zsh 1.0 pass)" \
    "$(mkl "${R3}" "${TS3}" clean-w.test.zsh 1.0 pass)"
run_rep --file "${F2}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
section_of 'FLAKIEST SUITES' 'RUN TIME TREND'
[[ -n "${SEC_FOUND}" ]] || WHY+=" no FLAKIEST SUITES heading"
row_reason "${SEC}" flk-x.test.zsh '' '0 2 3'; WHY+="${REASON}"
row_reason "${SEC}" bad-y.test.zsh '' '0 2 3'; WHY+="${REASON}"
row_reason "${SEC}" mix-z.test.zsh '' '1 2 3'; WHY+="${REASON}"
[[ "${SEC}" != *clean-w* ]] || WHY+=" clean-w is in the FLAKIEST table"
finish_case "S2 flakiest: flk-x (flaky 2, fail 0), bad-y (0, 2), mix-z (1, 2) with runs 3; clean-w absent" \
    "S2 flakiest suites"

test_start "S2b flakiest suites: nothing flaked or failed -> 'none' in the FLAKIEST table"
typeset F2B="${SCRATCH}/s2b.jsonl"
wfile "${F2B}" \
    "$(mkl "${R1}" "${TS1}" clean-w.test.zsh 1.0 pass)" \
    "$(mkl "${R2}" "${TS2}" clean-w.test.zsh 1.0 pass)"
run_rep --file "${F2B}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
section_of 'FLAKIEST SUITES' 'RUN TIME TREND'
[[ "${SEC}" == *none* ]] || WHY+=" no 'none' in the FLAKIEST table"
[[ "${SEC}" != *clean-w* ]] || WHY+=" clean-w is in the FLAKIEST table"
finish_case "S2b flakiest: 'none' when no suite flaked or failed" "S2b flakiest none"

# ---------------------------------------------------------------------------
# S3: run time trend. One suite (tr-a) per run, so each run's total is its seconds.
#   slower: 2.0, 3.0 (flaky), 4.0 (fail), 6.0 (fail): halves 2.5 and 5.0 -> +100 percent
#   faster: 6.0, 4.0, 3.0, 2.0: halves 5.0 and 2.5 -> -50 percent
#   steady: 2.0, 2.1, 2.0, 2.1: halves 2.05 and 2.05 -> 0 percent
# ---------------------------------------------------------------------------

test_start "S3 trend: rows oldest first with seconds sums, flaky and fail counts; slower, faster, steady; fewer than 4 runs is refused"
typeset F3S="${SCRATCH}/s3-slower.jsonl"
wfile "${F3S}" \
    "$(mkl "${R1}" "${TS1}" tr-a.test.zsh 2.0 pass)" \
    "$(mkl "${R2}" "${TS2}" tr-a.test.zsh 3.0 flaky)" \
    "$(mkl "${R3}" "${TS3}" tr-a.test.zsh 4.0 fail)" \
    "$(mkl "${R4}" "${TS4}" tr-a.test.zsh 6.0 fail)"
run_rep --file "${F3S}"
[[ "${RC}" == 0 ]] || WHY+=" slower: rc=${RC}(want 0)"
section_of 'RUN TIME TREND' ''
typeset TREND_S="${SEC}"
[[ -n "${SEC_FOUND}" ]] || WHY+=" slower: no RUN TIME TREND heading"
order_in "${TREND_S}" "${R1}" "${R2}" "${R3}" "${R4}"
[[ "${ORD[*]}" == "${R1} ${R2} ${R3} ${R4}" ]] || WHY+=" slower: trend row order=[${ORD[*]}]"
row_reason "${TREND_S}" "${R1}" '2.0' '0 0'; WHY+="${REASON}"
row_reason "${TREND_S}" "${R2}" '3.0' '0 1'; WHY+="${REASON}"
row_reason "${TREND_S}" "${R3}" '4.0' '0 1'; WHY+="${REASON}"
row_reason "${TREND_S}" "${R4}" '6.0' '0 1'; WHY+="${REASON}"
[[ "${TREND_S}" == *slower* ]] || WHY+=" slower: no 'slower' verdict"
[[ "${TREND_S}" == *100* ]] || WHY+=" slower: no 100 percent change"
[[ "${TREND_S}" != *faster* && "${TREND_S}" != *steady* ]] || WHY+=" slower: a faster or steady verdict is also printed"

typeset F3F="${SCRATCH}/s3-faster.jsonl"
wfile "${F3F}" \
    "$(mkl "${R1}" "${TS1}" tr-a.test.zsh 6.0 pass)" \
    "$(mkl "${R2}" "${TS2}" tr-a.test.zsh 4.0 pass)" \
    "$(mkl "${R3}" "${TS3}" tr-a.test.zsh 3.0 pass)" \
    "$(mkl "${R4}" "${TS4}" tr-a.test.zsh 2.0 pass)"
run_rep --file "${F3F}"
section_of 'RUN TIME TREND' ''
[[ "${SEC}" == *faster* ]] || WHY+=" faster: no 'faster' verdict"
[[ "${SEC}" != *slower* && "${SEC}" != *steady* ]] || WHY+=" faster: a slower or steady verdict is also printed"

typeset F3T="${SCRATCH}/s3-steady.jsonl"
wfile "${F3T}" \
    "$(mkl "${R1}" "${TS1}" tr-a.test.zsh 2.0 pass)" \
    "$(mkl "${R2}" "${TS2}" tr-a.test.zsh 2.1 pass)" \
    "$(mkl "${R3}" "${TS3}" tr-a.test.zsh 2.0 pass)" \
    "$(mkl "${R4}" "${TS4}" tr-a.test.zsh 2.1 pass)"
run_rep --file "${F3T}"
section_of 'RUN TIME TREND' ''
[[ "${SEC}" == *steady* ]] || WHY+=" steady: no 'steady' verdict"
[[ "${SEC}" != *slower* && "${SEC}" != *faster* ]] || WHY+=" steady: a slower or faster verdict is also printed"

typeset F3N="${SCRATCH}/s3-few.jsonl"
wfile "${F3N}" \
    "$(mkl "${R1}" "${TS1}" tr-a.test.zsh 2.0 pass)" \
    "$(mkl "${R2}" "${TS2}" tr-a.test.zsh 2.0 pass)" \
    "$(mkl "${R3}" "${TS3}" tr-a.test.zsh 2.0 pass)"
run_rep --file "${F3N}"
[[ "${RC}" == 0 ]] || WHY+=" few: rc=${RC}(want 0)"
[[ "${OUT}" == *'trend: not enough runs (need 4)'* ]] || WHY+=" few: no 'trend: not enough runs (need 4)'"
finish_case "S3 trend: slower (+100), faster (-50), steady (0) verdicts; rows oldest first with sums and counts; 3 runs refused" \
    "S3 run time trend"

# ---------------------------------------------------------------------------
# S4: window: --runs keeps the newest N run ids by id order, whatever the file order
#   the file is written as R5, R1, R3, R2, R4
#   win-old: R1, R2, R3 (9.0 each); win-mid: R3 (4.0); win-new: R4, R5 (1.0)
# ---------------------------------------------------------------------------

typeset F4="${SCRATCH}/s4.jsonl"
wfile "${F4}" \
    "$(mkl "${R5}" "${TS5}" win-new.test.zsh 1.0 pass)" \
    "$(mkl "${R1}" "${TS1}" win-old.test.zsh 9.0 pass)" \
    "$(mkl "${R3}" "${TS3}" win-old.test.zsh 9.0 pass)" \
    "$(mkl "${R3}" "${TS3}" win-mid.test.zsh 4.0 pass)" \
    "$(mkl "${R2}" "${TS2}" win-old.test.zsh 9.0 pass)" \
    "$(mkl "${R4}" "${TS4}" win-new.test.zsh 1.0 pass)"

test_start "S4 window: --runs 2 ignores the older runs (win-old, win-mid absent); the newest two by run id are kept"
run_rep --file "${F4}" --runs 2
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
[[ "${OUT}" == *win-new* ]] || WHY+=" win-new (the newest runs) is absent"
[[ "${OUT}" != *win-old* ]] || WHY+=" win-old (older than the window) is reported"
[[ "${OUT}" != *win-mid* ]] || WHY+=" win-mid (older than the window) is reported"
finish_case "S4 window: --runs 2 reports only the newest two runs" "S4 window of two runs"

test_start "S4b window: --runs 4 keeps R2..R5 in id order (R1 absent); --runs 5 keeps R1..R5 in id order"
run_rep --file "${F4}" --runs 4
section_of 'RUN TIME TREND' ''
order_in "${SEC}" "${R2}" "${R3}" "${R4}" "${R5}"
[[ "${ORD[*]}" == "${R2} ${R3} ${R4} ${R5}" ]] || WHY+=" --runs 4: trend order=[${ORD[*]}]"
[[ "${OUT}" != *"${R1}"* ]] || WHY+=" --runs 4: R1 is reported"
run_rep --file "${F4}" --runs 5
[[ "${OUT}" == *win-old* ]] || WHY+=" --runs 5: win-old is absent"
section_of 'RUN TIME TREND' ''
order_in "${SEC}" "${R1}" "${R2}" "${R3}" "${R4}" "${R5}"
[[ "${ORD[*]}" == "${R1} ${R2} ${R3} ${R4} ${R5}" ]] || WHY+=" --runs 5: trend order=[${ORD[*]}]"
finish_case "S4b window: the runs are ordered by run id even when the file is not" "S4b window order"

# ---------------------------------------------------------------------------
# S5: malformed lines are skipped and counted; the valid lines are still reported
#   ok-s: 2.0 (R1), 4.0 (R2) -> mean 3.0 max 4.0 runs 2
#   skipped: garbage, a v:2 line, a truncated line, a line with an extra field -> 4
# ---------------------------------------------------------------------------

test_start "S5 malformed lines (garbage, v:2, truncated, extra field) are skipped and counted; valid lines still reported; rc 0"
typeset F5="${SCRATCH}/s5.jsonl"
typeset V2_5="{\"v\":2,\"run\":\"${R3}\",\"ts\":\"${TS3}\",\"tree\":\"${TREE}\",\"dirty\":false,\"suite\":\"v2-s.test.zsh\",\"seconds\":9.0,\"containers\":\"n/a\",\"result\":\"pass\",\"flaky\":false}"
typeset X5="$(mkl "${R3}" "${TS3}" x-s.test.zsh 9.0 pass)"
X5="${X5%\}}"
X5+=',"extra":1}'
typeset T5="$(mkl "${R3}" "${TS3}" trunc-s.test.zsh 9.0 pass)"
T5="${T5[1,70]}"
wfile "${F5}" \
    "$(mkl "${R1}" "${TS1}" ok-s.test.zsh 2.0 pass)" \
    'this is not a history line' \
    "${V2_5}" \
    "${T5}" \
    "${X5}" \
    "$(mkl "${R2}" "${TS2}" ok-s.test.zsh 4.0 pass)"
run_rep --file "${F5}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
[[ "${OUT}" == *'lines skipped as unreadable: 4'* ]] || WHY+=" no 'lines skipped as unreadable: 4'"
[[ "${OUT}" != *v2-s* ]] || WHY+=" the v:2 line is reported"
[[ "${OUT}" != *x-s.test.zsh* ]] || WHY+=" the extra-field line is reported"
section_of 'SLOWEST SUITES' 'FLAKIEST SUITES'
row_reason "${SEC}" ok-s.test.zsh '3.0 4.0' '2'; WHY+="${REASON}"
finish_case "S5 malformed: 4 lines skipped and counted, ok-s still reported (mean 3.0, max 4.0, runs 2), rc 0" \
    "S5 malformed lines"

# ---------------------------------------------------------------------------
# S5b: a suite name may hold only the JSON escapes; any other backslash sequence makes the line unreadable
#   skipped (5): \q, \x41, \u12 (short), \uZZZZ, a trailing lone backslash (names start bad-, so they must not print)
#   accepted (9, each its own run, so 11 runs recorded with ok-b): \" \\ \/ \b \f \n \r \t A
#   ok-b.test.zsh: 2.0 (R1), 4.0 (R2) -> mean 3.0 max 4.0 runs 2
# ---------------------------------------------------------------------------

test_start "S5b suite names with unreadable escapes are skipped and counted; the JSON escapes are accepted; valid lines still reported; rc 0"
typeset F5B="${SCRATCH}/s5b-escapes.jsonl"
typeset -a BAD5B=( 'bad-q\q.test.zsh' 'bad-x\x41.test.zsh' 'bad-u\u12.test.zsh' 'bad-uz\uZZZZ.test.zsh' 'bad-trail\' )
typeset -a VAL5B=( 'v-dq\".test.zsh' 'v-bs\\.test.zsh' 'v-sl\/.test.zsh' 'v-b\b.test.zsh' 'v-f\f.test.zsh' 'v-n\n.test.zsh' 'v-r\r.test.zsh' 'v-t\t.test.zsh' 'v-u\u0041.test.zsh' )
typeset -a L5B=( "$(mkl "${R1}" "${TS1}" ok-b.test.zsh 2.0 pass)" "$(mkl "${R2}" "${TS2}" ok-b.test.zsh 4.0 pass)" )
typeset -i i5b
for name in "${BAD5B[@]}"; do
    L5B+=( "$(mkl "${R3}" "${TS3}" "${name}" 9.0 pass)" )
done
for (( i5b = 1; i5b <= ${#VAL5B[@]}; i5b++ )); do
    mkid $(( 200 + i5b ))
    L5B+=( "$(mkl "${RID}" "${RTS}" "${VAL5B[i5b]}" 1.0 pass)" )
done
wfile "${F5B}" "${L5B[@]}"
run_rep --file "${F5B}"
typeset TXT5B="${OUT}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${TXT5B}" == *'lines skipped as unreadable: 5'* ]] || WHY+=" text: no 'lines skipped as unreadable: 5'"
[[ "${TXT5B}" == *'runs in window: 11 of 11 recorded'* ]] || WHY+=" text: the valid escape runs and ok-b are not 11 recorded runs"
for name in "${BAD5B[@]}"; do
    [[ "${TXT5B}" != *"${name}"* ]] || WHY+=" text: unreadable name ${name} is reported"
done
for (( i5b = 1; i5b <= ${#VAL5B[@]}; i5b++ )); do
    [[ "${TXT5B}" == *"${VAL5B[i5b]}"* ]] || WHY+=" text: valid name ${VAL5B[i5b]} is not reported"
done
section_of 'SLOWEST SUITES' 'FLAKIEST SUITES'
row_reason "${SEC}" ok-b.test.zsh '3.0 4.0' '2'; WHY+="${REASON}"
run_rep --file "${F5B}" --format json
typeset JS5B="${OUT}" JRC5B="${RC}"
[[ "${JRC5B}" == 0 ]] || WHY+=" json: rc=${JRC5B}(want 0)"
[[ "${JS5B}" == *'"skipped_lines":5,'* ]] || WHY+=" json: skipped_lines is not 5"
[[ "${JS5B}" == *'"recorded_runs":11,'* ]] || WHY+=" json: recorded_runs is not 11"
for name in "${BAD5B[@]}"; do
    [[ "${JS5B}" != *"${name}"* ]] || WHY+=" json: unreadable name ${name} is in the output"
done
for (( i5b = 1; i5b <= ${#VAL5B[@]}; i5b++ )); do
    [[ "${JS5B}" == *"${VAL5B[i5b]}"* ]] || WHY+=" json: valid name ${VAL5B[i5b]} is not kept unchanged"
done
finish_case "S5b unreadable escapes: 5 lines skipped and counted, 9 valid escape runs and ok-b reported, JSON clean, rc 0" \
    "S5b suite escapes"

# ---------------------------------------------------------------------------
# S6: an empty file and a missing default file print 'No test history yet' (exit 0); a missing --file exits 2
# ---------------------------------------------------------------------------

test_start "S6 an empty file and a missing default file print 'No test history yet' and exit 0; a missing --file exits 2"
typeset FE6="${SCRATCH}/s6-empty.jsonl"
: > "${FE6}"
run_rep --file "${FE6}"
[[ "${RC}" == 0 ]] || WHY+=" empty file: rc=${RC}(want 0)"
[[ "${OUT}" == *'No test history yet'* ]] || WHY+=" empty file: no 'No test history yet'"
REP_EXTRA=( VDE_TEST_HISTORY_FILE="${SCRATCH}/s6-missing-default.jsonl" )
run_rep
[[ "${RC}" == 0 ]] || WHY+=" missing default: rc=${RC}(want 0)"
[[ "${OUT}" == *'No test history yet'* ]] || WHY+=" missing default: no 'No test history yet'"
run_rep --format json
[[ "${RC}" == 0 ]] || WHY+=" missing default json: rc=${RC}(want 0)"
[[ "${OUT}" == *'"runs":0'* ]] || WHY+=" missing default json: no \"runs\":0"
json_dora_top_null "${OUT}" || WHY+=" missing default json: dora is not a top-level null"
REP_EXTRA=()
run_rep --file "${SCRATCH}/s6-no-such-file.jsonl"
[[ "${RC}" == 2 ]] || WHY+=" missing --file: rc=${RC}(want 2)"
[[ -n "${ERR}" ]] || WHY+=" missing --file: nothing on stderr"
finish_case "S6 empty file and missing default: 'No test history yet', rc 0; missing --file: rc 2" \
    "S6 no history"

# ---------------------------------------------------------------------------
# S7: usage errors exit 2 with usage on stderr and nothing on stdout; -h exits 0
# ---------------------------------------------------------------------------

test_start "S7 usage errors (--runs 0, --runs x, --top 1000, an unknown option, a missing value) exit 2 with usage on stderr and nothing on stdout; -h exits 0"
typeset WHY7=''
usage_case --file "${F1}" --runs 0;      WHY7+="${UWHY:+ --runs 0:${UWHY}}"
usage_case --file "${F1}" --runs x;      WHY7+="${UWHY:+ --runs x:${UWHY}}"
usage_case --file "${F1}" --top 1000;    WHY7+="${UWHY:+ --top 1000:${UWHY}}"
usage_case --file "${F1}" --bogus;       WHY7+="${UWHY:+ --bogus:${UWHY}}"
usage_case --file "${F1}" --runs;        WHY7+="${UWHY:+ --runs (no value):${UWHY}}"
run_rep -h
[[ "${RC}" == 0 ]] || WHY7+=" -h: rc=${RC}(want 0)"
[[ "${OUT}${ERR}" == *[Uu]sage* ]] || WHY7+=" -h: no usage text"
WHY="${WHY7}"
finish_case "S7 usage: five usage errors exit 2 with usage on stderr and empty stdout; -h exits 0" "S7 usage errors"

# ---------------------------------------------------------------------------
# S8: --top limits the slowest table: the two slowest only
# ---------------------------------------------------------------------------

test_start "S8 --top 2: the slowest table keeps only the two slowest suites (top-5, top-4)"
typeset F8="${SCRATCH}/s8.jsonl"
wfile "${F8}" \
    "$(mkl "${R1}" "${TS1}" top-1.test.zsh 1.0 pass)" \
    "$(mkl "${R1}" "${TS1}" top-2.test.zsh 2.0 pass)" \
    "$(mkl "${R1}" "${TS1}" top-3.test.zsh 3.0 pass)" \
    "$(mkl "${R1}" "${TS1}" top-4.test.zsh 4.0 pass)" \
    "$(mkl "${R1}" "${TS1}" top-5.test.zsh 5.0 pass)"
run_rep --file "${F8}" --top 2
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
section_of 'SLOWEST SUITES' 'FLAKIEST SUITES'
order_in "${SEC}" top-1.test.zsh top-2.test.zsh top-3.test.zsh top-4.test.zsh top-5.test.zsh
[[ "${ORD[*]}" == 'top-5.test.zsh top-4.test.zsh' ]] || WHY+=" --top 2 rows=[${ORD[*]}](want top-5, top-4)"
finish_case "S8 --top 2: two table rows, top-5 then top-4" "S8 top limits rows"

# ---------------------------------------------------------------------------
# S9: json: one line, the exact shape, counts equal the text report's, escaped suite names kept
#   q\"t.test.zsh (escaped quote in the name): R1 flaky 2.0, R2 pass 4.0, R3 fail 6.0 -> flaky 1 fail 1 runs 3
#   j-a.test.zsh: R1 fail 1.0, R2 pass 1.5, R3 flaky 1.0 -> flaky 1 fail 1 runs 3
#   the strict shape: every slowest, flakiest and trend entry, and trend_summary (not-enough-runs: 3 runs)
#   negative controls: the same line with NaN in a mean, 1,5 in a trend seconds, and an empty mean must NOT match
# ---------------------------------------------------------------------------

test_start "S9 json: one line of the exact strict shape; counts equal the text report's; the escaped name q\\\"t.test.zsh is kept in json and text"
typeset QN9='q\"t.test.zsh'
typeset F9="${SCRATCH}/s9.jsonl"
wfile "${F9}" \
    "$(mkl "${R1}" "${TS1}" "${QN9}" 2.0 flaky)" \
    "$(mkl "${R2}" "${TS2}" "${QN9}" 4.0 pass)" \
    "$(mkl "${R3}" "${TS3}" "${QN9}" 6.0 fail)" \
    "$(mkl "${R1}" "${TS1}" j-a.test.zsh 1.0 fail)" \
    "$(mkl "${R2}" "${TS2}" j-a.test.zsh 1.5 pass)" \
    "$(mkl "${R3}" "${TS3}" j-a.test.zsh 1.0 flaky)"
run_rep --file "${F9}"
typeset TXT9="${OUT}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
run_rep --file "${F9}" --format json
typeset JS9="${OUT}" JRC9="${RC}"
[[ "${JRC9}" == 0 ]] || WHY+=" json: rc=${JRC9}(want 0)"
typeset -a JL9=( "${(@f)JS9}" )
(( ${#JL9} == 1 )) || WHY+=" json: ${#JL9} lines(want 1)"
[[ "${JS9}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JS9}" == *'"runs":3,"recorded_runs":3,"skipped_lines":0,'* ]] || WHY+=" json: header counts are not 3/3/0"
[[ "${JS9}" != *[0-9],[0-9]* ]] || WHY+=" json: a number has a comma"
typeset OPN9="${JS9//\{/}" CLN9="${JS9//\}/}"
(( ${#JS9} - ${#OPN9} == ${#JS9} - ${#CLN9} )) || WHY+=" json: braces are unbalanced"
typeset OPB9="${JS9//[^\[]/}" CLB9="${JS9//[^\]]/}"
(( ${#OPB9} == ${#CLB9} )) || WHY+=" json: brackets are unbalanced"
typeset PAT_Q9='"suite":"q\\"t.test.zsh","flaky":([0-9]+),"fail":([0-9]+)'
if [[ "${JS9}" =~ ${PAT_Q9} ]]; then
    [[ "${match[1]}" == 1 && "${match[2]}" == 1 ]] || WHY+=" json: q counts flaky=${match[1]} fail=${match[2]}(want 1 and 1)"
else
    WHY+=" json: no flakiest object for the escaped name"
fi
typeset PAT_J9='"suite":"j-a.test.zsh","flaky":([0-9]+),"fail":([0-9]+)'
if [[ "${JS9}" =~ ${PAT_J9} ]]; then
    [[ "${match[1]}" == 1 && "${match[2]}" == 1 ]] || WHY+=" json: j-a counts flaky=${match[1]} fail=${match[2]}(want 1 and 1)"
else
    WHY+=" json: no flakiest object for j-a"
fi
[[ "${JS9}" == *"${QN9}"* ]] || WHY+=" json: the escaped name is not kept"
[[ "${TXT9}" == *"${QN9}"* ]] || WHY+=" text: the escaped name is not kept"
# negative controls: each substitution must happen (so the control is real) and the damaged line must not match
typeset BADN9_NAN="${JS9/'"mean":4.0,'/'"mean":NaN,'}"
typeset BADN9_COMMA="${JS9/'"seconds":3.0,'/'"seconds":1,5,'}"
typeset BADN9_EMPTY="${JS9/'"mean":4.0,'/'"mean":,'}"
for nm in NAN COMMA EMPTY; do
    typeset BADV="BADN9_${nm}"
    [[ "${(P)BADV}" != "${JS9}" ]] || WHY+=" control ${nm}: the substitution did not happen"
    [[ ! "${(P)BADV}" =~ ${JSON_RE} ]] || WHY+=" control ${nm}: the damaged line matches the strict shape"
done
OUT="${TXT9}"
section_of 'FLAKIEST SUITES' 'RUN TIME TREND'
row_reason "${SEC}" "${QN9}" '' '1 1 3'; WHY+="${REASON}"
row_reason "${SEC}" j-a.test.zsh '' '1 1 3'; WHY+="${REASON}"
[[ "${JS9}" == *"${R1}"*"${R2}"*"${R3}"* ]] || WHY+=" json: trend runs not oldest first"
finish_case "S9 json: one strict-shape line, counts equal the text (q\\\"t: flaky 1 fail 1 runs 3; j-a the same), escaped name kept; NaN, 1,5 and an empty number fail the shape" \
    "S9 json shape and counts"

# ---------------------------------------------------------------------------
# S10: LC_ALL=en_DK.utf8 gives the same text output as LC_ALL=C (skips loudly without the locale)
# ---------------------------------------------------------------------------

if [[ "${LOC_PROBE}" != '1,5' ]]; then
    print -r -- "[SKIP] S10: no decimal-comma locale (en_DK.utf8) on this host; install the locales package and run locale-gen. S10 did not run and is not counted."
else
    test_start "S10 LC_ALL=en_DK.utf8 gives the same text output as LC_ALL=C (dots in every number)"
    run_rep --file "${F1}"
    typeset TXT10_C="${OUT}" RC10_C="${RC}"
    REP_EXTRA=( LC_ALL=en_DK.utf8 )
    run_rep --file "${F1}"
    typeset TXT10_D="${OUT}" RC10_D="${RC}"
    REP_EXTRA=()
    [[ "${RC10_C}" == 0 ]] || WHY+=" LC_ALL=C: rc=${RC10_C}(want 0)"
    [[ "${RC10_D}" == 0 ]] || WHY+=" en_DK: rc=${RC10_D}(want 0)"
    [[ "${TXT10_C}" == "${TXT10_D}" ]] || WHY+=" the en_DK text differs from the C text"
    [[ "${TXT10_D}" != *[0-9],[0-9]* ]] || WHY+=" en_DK text has a decimal comma"
    finish_case "S10 en_DK.utf8 text equals the C text; numbers keep the dot" "S10 decimal-comma locale"
fi

# ---------------------------------------------------------------------------
# S11: the header counts the runs recorded on a dirty tree (2 of 4 runs here)
# ---------------------------------------------------------------------------

test_start "S11 the header counts the runs recorded on a dirty tree (2 of 4)"
typeset F11="${SCRATCH}/s11.jsonl"
wfile "${F11}" \
    "$(mkl "${R1}" "${TS1}" d-s.test.zsh 1.0 pass false)" \
    "$(mkl "${R2}" "${TS2}" d-s.test.zsh 1.0 pass true)" \
    "$(mkl "${R3}" "${TS3}" d-s.test.zsh 1.0 pass true)" \
    "$(mkl "${R4}" "${TS4}" d-s.test.zsh 1.0 pass false)"
run_rep --file "${F11}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
typeset HDR11='' ln11
for ln11 in "${(@f)OUT}"; do
    if [[ "${(L)ln11}" == *dirty* ]]; then
        HDR11="${ln11}"
        break
    fi
done
[[ -n "${HDR11}" ]] || WHY+=" no header line mentions dirty"
ints_of "${HDR11}"
[[ " ${INTS[*]} " == *' 2 '* ]] || WHY+=" the dirty header has whole numbers [${INTS[*]}](want 2 among them)"
finish_case "S11 header: 2 dirty runs of 4" "S11 dirty header count"

# ---------------------------------------------------------------------------
# S12: the default file. VDE_TEST_HISTORY_FILE is honoured; 'off' is not a path; no crash
# ---------------------------------------------------------------------------

test_start "S12 the default file: VDE_TEST_HISTORY_FILE is honoured; off writes no file named off and does not crash"
typeset REPO12="${SCRATCH}/s12repo" F12="${SCRATCH}/s12.jsonl"
mkdir -p "${REPO12}/.git" || exit 1
wfile "${F12}" "$(mkl "${R1}" "${TS1}" repo-s.test.zsh 1.0 pass)"
REP_CWD="${REPO12}"
REP_EXTRA=( VDE_TEST_HISTORY_FILE="${F12}" )
run_rep
[[ "${RC}" == 0 ]] || WHY+=" env path: rc=${RC}(want 0)"
[[ "${OUT}" == *repo-s.test.zsh* ]] || WHY+=" env path: the env file's suite is not reported"
[[ "${OUT}" == *"${F12}"* ]] || WHY+=" env path: the header does not name the file"
REP_EXTRA=( VDE_TEST_HISTORY_FILE=off )
run_rep
[[ "${RC}" == 0 ]] || WHY+=" off: rc=${RC}(want 0)"
[[ ! -e "${REPO12}/off" ]] || WHY+=" off: a file named off was created in the repository"
REP_EXTRA=()
run_rep
[[ "${RC}" == 0 ]] || WHY+=" no env: rc=${RC}(want 0)"
REP_CWD=''
REP_EXTRA=()
finish_case "S12 default file: env path honoured (suite and header); off creates no file; no env does not crash" \
    "S12 default file"

# ---------------------------------------------------------------------------
# S13: a suite name with $(...) and backticks is data: no command runs; the name prints literally
# ---------------------------------------------------------------------------

test_start "S13 a suite name with \$(touch) and backticks is data: no marker file is created; the name prints literally"
typeset N13='a$(touch h13-pwned)`touch h13-pwned`.test.zsh'
typeset D13="${SCRATCH}/s13cwd" F13="${SCRATCH}/s13.jsonl"
mkdir -p "${D13}" || exit 1
wfile "${F13}" "$(mkl "${R1}" "${TS1}" "${N13}" 1.0 pass)"
REP_CWD="${D13}"
run_rep --file "${F13}"
REP_CWD=''
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
[[ ! -e "${D13}/h13-pwned" ]] || WHY+=" the marker file exists: a command ran"
[[ "${OUT}" == *"${N13}"* ]] || WHY+=" the name does not print literally"
finish_case "S13 the name is data: no marker, the name printed literally" "S13 command substitution in a name"

# ---------------------------------------------------------------------------
# S14: a 20 000-line history finishes within 120 s. HANG DETECTOR ONLY: a generous bound that catches a report that
# stops responding; it is not a speed target. It uses the monotonic vde_test_now clock (not EPOCHREALTIME, which
# follows the wall clock and would be skewed by a clock step during the run).
# ---------------------------------------------------------------------------

test_start "S14 a 20 000-line history finishes within 120 s (hang detector on the monotonic clock)"
typeset F14="${SCRATCH}/s14.jsonl"
typeset -i i14
for (( i14 = 1; i14 <= 20000; i14++ )); do
    mkid "${i14}"
    print -r -- "{\"v\":1,\"run\":\"${RID}\",\"ts\":\"${RTS}\",\"tree\":\"${TREE}\",\"dirty\":false,\"suite\":\"big-$(( i14 % 5 )).test.zsh\",\"seconds\":1.0,\"containers\":\"n/a\",\"result\":\"pass\",\"flaky\":false}"
done > "${F14}"
typeset -F T14A T14B ELAPSED14
T14A="$(vde_test_now)"
run_rep --file "${F14}"
T14B="$(vde_test_now)"
ELAPSED14=$(( T14B - T14A ))
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
(( ELAPSED14 < 120.0 )) || WHY+=" took $(vde_test_fmt1 "${ELAPSED14}") s (hang bound 120 s)"
[[ "${OUT}" == *20000* ]] || WHY+=" the 20000 recorded runs are not counted"
if [[ -z "${WHY}" ]]; then
    test_pass "S14 20000 lines: rc 0 in $(vde_test_fmt1 "${ELAPSED14}") s (hang bound 120 s)"
else
    test_fail "S14 a 20000-line history is reported within 120 s" "${WHY# }"
    WHY=''
fi

# ---------------------------------------------------------------------------
# V1: each invalid line is skipped and counted on its own. One file per line, with two valid runs beside it.
#   1 bad run id (not-a-run-id)          2 bad ts (a space, not T)           3 short tree (39 hex digits)
#   4 seconds 08.0 (leading zero)        5 seconds 1 (no decimal)            6 containers "many" (a word)
#   7 result pass with flaky true        8 result flaky with flaky false
# Each file: 'lines skipped as unreadable: 1', 'runs in window: 2 of 2 recorded' (the bad line is not a run),
# the bad suite (v1-N) absent, and the valid suite ok-v1 kept with mean 3.0 max 4.0 runs 2.
# ---------------------------------------------------------------------------

test_start "V1 each of eight invalid lines is skipped and counted alone; the two valid runs beside it are kept"
typeset -a V1_LABEL=( 'bad run id' 'bad ts' 'short tree' 'seconds 08.0' 'seconds 1' 'containers with a word' \
    'result pass with flaky true' 'result flaky with flaky false' )
typeset -a V1_LINE=(
    "$(mkfull 'not-a-run-id' "${TS1}" "${TREE}" false v1-1.test.zsh 1.0 'n/a' pass false)"
    "$(mkfull "${R1}" '2026-11-28 00:00:01' "${TREE}" false v1-2.test.zsh 1.0 'n/a' pass false)"
    "$(mkfull "${R1}" "${TS1}" "${TREE[1,39]}" false v1-3.test.zsh 1.0 'n/a' pass false)"
    "$(mkfull "${R1}" "${TS1}" "${TREE}" false v1-4.test.zsh 08.0 'n/a' pass false)"
    "$(mkfull "${R1}" "${TS1}" "${TREE}" false v1-5.test.zsh 1 'n/a' pass false)"
    "$(mkfull "${R1}" "${TS1}" "${TREE}" false v1-6.test.zsh 1.0 'many' pass false)"
    "$(mkfull "${R1}" "${TS1}" "${TREE}" false v1-7.test.zsh 1.0 'n/a' pass true)"
    "$(mkfull "${R1}" "${TS1}" "${TREE}" false v1-8.test.zsh 1.0 'n/a' flaky false)"
)
typeset -a V1_OK=( "$(mkl "${R2}" "${TS2}" ok-v1.test.zsh 2.0 pass)" "$(mkl "${R3}" "${TS3}" ok-v1.test.zsh 4.0 pass)" )
typeset -i k1
for (( k1 = 1; k1 <= ${#V1_LINE[@]}; k1++ )); do
    typeset F_V1="${SCRATCH}/v1-${k1}.jsonl" W_V1=''
    wfile "${F_V1}" "${V1_LINE[k1]}" "${V1_OK[@]}"
    run_rep --file "${F_V1}"
    [[ "${RC}" == 0 ]] || W_V1+=" rc=${RC}(want 0)"
    [[ "${OUT}" == *'lines skipped as unreadable: 1'* ]] || W_V1+=" no 'lines skipped as unreadable: 1'"
    [[ "${OUT}" == *'runs in window: 2 of 2 recorded'* ]] || W_V1+=" the bad line is counted as a run"
    [[ "${OUT}" != *"v1-${k1}.test.zsh"* ]] || W_V1+=" the bad suite v1-${k1} is reported"
    section_of 'SLOWEST SUITES' 'FLAKIEST SUITES'
    row_reason "${SEC}" ok-v1.test.zsh '3.0 4.0' '2'; W_V1+="${REASON}"
    [[ -z "${W_V1}" ]] || WHY+=" [${V1_LABEL[k1]}:${W_V1}]"
done
finish_case "V1 eight invalid lines each skipped and counted alone; the valid runs beside them kept" "V1 invalid lines"

# ---------------------------------------------------------------------------
# V2: the exact 5 percent boundary. Suite v2-t, one run per id, two runs per half of four.
#   V2A: 20.0, 20.0, 21.0, 21.0 -> halves 20.0 and 21.0 -> +5.0 percent -> steady (exactly 5.0 is not slower)
#   V2B: 20.0, 20.0, 21.1, 21.1 -> halves 20.0 and 21.1 -> +5.5 percent -> slower
# ---------------------------------------------------------------------------

test_start "V2 the exact 5 percent boundary: 20.0 then 21.0 is steady (+5.0); 20.0 then 21.1 is slower"
typeset F_V2A="${SCRATCH}/v2a-steady.jsonl" F_V2B="${SCRATCH}/v2b-slower.jsonl"
wfile "${F_V2A}" \
    "$(mkl "${R1}" "${TS1}" v2-t.test.zsh 20.0 pass)" \
    "$(mkl "${R2}" "${TS2}" v2-t.test.zsh 20.0 pass)" \
    "$(mkl "${R3}" "${TS3}" v2-t.test.zsh 21.0 pass)" \
    "$(mkl "${R4}" "${TS4}" v2-t.test.zsh 21.0 pass)"
wfile "${F_V2B}" \
    "$(mkl "${R1}" "${TS1}" v2-t.test.zsh 20.0 pass)" \
    "$(mkl "${R2}" "${TS2}" v2-t.test.zsh 20.0 pass)" \
    "$(mkl "${R3}" "${TS3}" v2-t.test.zsh 21.1 pass)" \
    "$(mkl "${R4}" "${TS4}" v2-t.test.zsh 21.1 pass)"

run_rep --file "${F_V2A}"
[[ "${RC}" == 0 ]] || WHY+=" V2A text: rc=${RC}(want 0)"
section_of 'RUN TIME TREND' ''
[[ "${SEC}" == *steady* ]] || WHY+=" V2A: the text trend has no 'steady'"
[[ "${SEC}" != *slower* && "${SEC}" != *faster* ]] || WHY+=" V2A: the text trend says slower or faster"
run_rep --file "${F_V2A}" --format json
[[ "${OUT}" == *'"first_half_mean":20.0,"second_half_mean":21.0,'* ]] || WHY+=" V2A json: halves are not 20.0 and 21.0"
[[ "${OUT}" == *'"verdict":"steady"'* ]] || WHY+=" V2A json: verdict is not steady"

run_rep --file "${F_V2B}"
[[ "${RC}" == 0 ]] || WHY+=" V2B text: rc=${RC}(want 0)"
section_of 'RUN TIME TREND' ''
[[ "${SEC}" == *slower* ]] || WHY+=" V2B: the text trend has no 'slower'"
[[ "${SEC}" != *steady* && "${SEC}" != *faster* ]] || WHY+=" V2B: the text trend says steady or faster"
run_rep --file "${F_V2B}" --format json
[[ "${OUT}" == *'"verdict":"slower"'* ]] || WHY+=" V2B json: verdict is not slower"
finish_case "V2 +5.0 percent is steady (text and json); +5.5 percent is slower" "V2 exact 5 percent boundary"

# ---------------------------------------------------------------------------
# V3: the json trend_summary equals the text trend line. For each fixture: the json first_half_mean, second_half_mean
# and change_percent are found in the text verdict line as whole tokens (+ % ( ) , = : stripped), and the verdict word
# matches; the not-enough-runs case has json nulls and the text 'not enough runs'.
# ---------------------------------------------------------------------------

test_start "V3 json trend_summary equals the text trend line: slower, faster, steady, and not-enough-runs with null means"
typeset TS_RE='"trend_summary":\{"first_half_mean":([^,]*),"second_half_mean":([^,]*),"change_percent":([^,]*),"verdict":"([^"]*)"\}'
typeset -a V3_FILE=( "${F3S}" "${F3F}" "${F3T}" "${F3N}" "${F_V2A}" "${F_V2B}" )
typeset -a V3_WANT=( slower faster steady not-enough-runs steady slower )
typeset -i k3
typeset ln3=''
for (( k3 = 1; k3 <= ${#V3_FILE[@]}; k3++ )); do
    typeset W3=''
    run_rep --file "${V3_FILE[k3]}"
    typeset TXT3="${OUT}"
    run_rep --file "${V3_FILE[k3]}" --format json
    typeset JS3="${OUT}"
    if [[ ! "${JS3}" =~ ${TS_RE} ]]; then
        WHY+=" [V3 ${V3_WANT[k3]}: no trend_summary in json]"
        continue
    fi
    typeset JF3="${match[1]}" JSEC3="${match[2]}" JC3="${match[3]}" JV3="${match[4]}"
    OUT="${TXT3}"
    section_of 'RUN TIME TREND' ''
    typeset VL3=''
    for ln3 in "${(@f)SEC}"; do
        if [[ "${ln3}" == trend:* ]]; then
            VL3="${ln3}"
            break
        fi
    done
    [[ -n "${VL3}" ]] || W3+=" no 'trend:' line in the text"
    [[ "${JV3}" == "${V3_WANT[k3]}" ]] || W3+=" json verdict ${JV3}(want ${V3_WANT[k3]})"
    if [[ "${JV3}" == not-enough-runs ]]; then
        [[ "${JF3}" == null && "${JSEC3}" == null && "${JC3}" == null ]] || W3+=" json means are not null"
        [[ "${VL3}" == *'not enough runs'* ]] || W3+=" text does not say 'not enough runs'"
    else
        [[ "${VL3}" == *"${JV3}"* ]] || W3+=" text verdict word is not ${JV3}"
        has_token "${VL3}" "${JF3}" || W3+=" first half mean ${JF3} is not in the text line"
        has_token "${VL3}" "${JSEC3}" || W3+=" second half mean ${JSEC3} is not in the text line"
        has_token "${VL3}" "${JC3#+}" || W3+=" change ${JC3} is not in the text line"
    fi
    [[ -z "${W3}" ]] || WHY+=" [V3 ${V3_WANT[k3]}:${W3}]"
done
finish_case "V3 json trend_summary values equal the text trend line for slower, faster, steady and not-enough-runs" \
    "V3 json trend_summary equals text"

# ---------------------------------------------------------------------------
# V4: the default file in a repository nested under another repository.
#   outer/ is a git repository with its own history at outer/.git/vde-test-history.jsonl.
#   outer/sub/bin/vde-test-report.zsh is a copy of the report script, so its root is outer/sub: not the top level
#   of its git repository. With VDE_TEST_HISTORY_FILE unset it must refuse (exit 2, the message) and print nothing
#   from the enclosing history. Control: the same copy at outer/bin/ (the top level) reads outer's history.
# ---------------------------------------------------------------------------

test_start "V4 the default history in a nested repository is refused (exit 2, message, no enclosing history); the top-level control reads it"
typeset V4DIR="${SCRATCH}/v4"
typeset SAVED_REPORT="${REPORT}" SAVED_CWD="${REP_CWD}"
typeset W4=''
mkdir -p "${V4DIR}/outer/sub/bin" "${V4DIR}/outer/bin" || exit 1
git -C "${V4DIR}/outer" init -q >/dev/null 2>&1 || W4+=" git init failed"
wfile "${V4DIR}/outer/.git/vde-test-history.jsonl" "$(mkl "${R1}" "${TS1}" outer-hist.test.zsh 1.0 pass)"
cp -- "${SAVED_REPORT}" "${V4DIR}/outer/sub/bin/vde-test-report.zsh" || W4+=" copy to sub failed"
cp -- "${SAVED_REPORT}" "${V4DIR}/outer/bin/vde-test-report.zsh" || W4+=" copy to top failed"

REPORT="${V4DIR}/outer/sub/bin/vde-test-report.zsh"
REP_CWD="${V4DIR}/outer/sub"
REP_EXTRA=()
run_rep
[[ "${RC}" == 2 ]] || W4+=" nested: rc=${RC}(want 2)"
[[ "${ERR}" == *'no history of its own for this checkout; pass --file PATH'* ]] || W4+=" nested: the refusal message is not on stderr"
[[ "${OUT}" != *outer-hist* ]] || W4+=" nested: the enclosing repository's history is printed"
[[ -z "${OUT}" ]] || W4+=" nested: stdout is not empty"

REPORT="${V4DIR}/outer/bin/vde-test-report.zsh"
REP_CWD="${V4DIR}/outer"
run_rep
[[ "${RC}" == 0 ]] || W4+=" control top-level: rc=${RC}(want 0)"
[[ "${OUT}" == *outer-hist.test.zsh* ]] || W4+=" control top-level: the repository's own history is not reported"

REPORT="${SAVED_REPORT}"
REP_CWD="${SAVED_CWD}"
[[ -z "${W4}" ]] || WHY+=" [V4:${W4}]"
finish_case "V4 nested repository: refused with exit 2 and the message, no enclosing history; top-level control reads its own" \
    "V4 nested repository default file"

# ---------------------------------------------------------------------------
# D1-D8: delivery health (the DORA measures the history can show; Signet #784, step 3). A run fails when one of its
# lines is fail (flaky is not a failure); a recovery runs from the first failing run of a streak to the next run with
# no failure (seconds between the run ids' UTC start times); a streak open at the newest run is currently failing.
# Run ids (UTC, 2026-11-28): DA 10:00, DB 11:00, DC 12:00, DD 13:00, DE 14:00, DF 15:00.
# ---------------------------------------------------------------------------

mkid 36000; typeset DA_R="${RID}" DA_T="${RTS}"
mkid 39600; typeset DB_R="${RID}" DB_T="${RTS}"
mkid 43200; typeset DC_R="${RID}" DC_T="${RTS}"
mkid 46800; typeset DD_R="${RID}" DD_T="${RTS}"
mkid 50400; typeset DE_R="${RID}" DE_T="${RTS}"
mkid 54000; typeset DF_R="${RID}" DF_T="${RTS}"

test_start "D1 delivery health: 5 runs (10:00 pass, 12:00 fail, 13:00 fail, 14:00 pass, 15:00 flaky): 2 of 5 failed (40.0 percent), one recovery of 7200 s, not failing now"
typeset FD1="${SCRATCH}/d1.jsonl"
wfile "${FD1}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 10.0 pass)" \
    "$(mkl "${DC_R}" "${DC_T}" a.test.zsh 12.0 fail)" \
    "$(mkl "${DD_R}" "${DD_T}" a.test.zsh 11.0 fail)" \
    "$(mkl "${DE_R}" "${DE_T}" a.test.zsh 9.0 pass)" \
    "$(mkl "${DF_R}" "${DF_T}" a.test.zsh 8.0 flaky)"
run_rep --file "${FD1}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'change failure rate: 2 of 5 runs had a failed suite (40.0%)'* ]] || WHY+=" text: no '2 of 5 runs had a failed suite (40.0%)'"
[[ "${OUT}" == *'recovery time: mean 7200.0 s over 1 recovered failure(s)'* ]] || WHY+=" text: no 'mean 7200.0 s over 1 recovered failure(s)'"
[[ "${OUT}" == *'currently failing: no'* ]] || WHY+=" text: no 'currently failing: no'"
[[ "${OUT}" == *'pipeline duration: mean 10.0 s, longest 12.0 s over 5 runs'* ]] || WHY+=" text: no pipeline mean 10.0 and longest 12.0"
run_rep --file "${FD1}" --format json
typeset JD1="${OUT}" JRC1="${RC}"
[[ "${JRC1}" == 0 ]] || WHY+=" json: rc=${JRC1}(want 0)"
[[ "${JD1}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD1}" == *'"dora":{"pipeline_seconds_mean":10.0,"pipeline_seconds_max":12.0,"runs_with_failure":2,"change_failure_percent":40.0,"recoveries":1,"mean_recovery_seconds":7200.0,"currently_failing":false}}' ]] || WHY+=" json: the dora object is not the expected one"
finish_case "D1 delivery health: 2 of 5 failed (40.0 percent), recovery 7200.0 s, pipeline 10.0 and 12.0, not failing; json dora exact" \
    "D1 delivery health"

test_start "D2 delivery health: the newest run fails (an open streak): no recovery, mean recovery null, currently failing yes"
typeset FD2="${SCRATCH}/d2.jsonl"
wfile "${FD2}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 10.0 pass)" \
    "$(mkl "${DC_R}" "${DC_T}" a.test.zsh 12.0 fail)" \
    "$(mkl "${DD_R}" "${DD_T}" a.test.zsh 11.0 fail)"
run_rep --file "${FD2}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'currently failing: yes'* ]] || WHY+=" text: no 'currently failing: yes'"
[[ "${OUT}" == *'recovery time: no recovery in the window'* ]] || WHY+=" text: no 'recovery time: no recovery in the window'"
run_rep --file "${FD2}" --format json
typeset JD2="${OUT}" JRC2="${RC}"
[[ "${JRC2}" == 0 ]] || WHY+=" json: rc=${JRC2}(want 0)"
[[ "${JD2}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD2}" == *',"recoveries":0,"mean_recovery_seconds":null,"currently_failing":true}}' ]] || WHY+=" json: recoveries, mean or currently_failing is not 0, null, true"
finish_case "D2 open streak: no recovery, mean null, currently failing yes" "D2 open streak"

test_start "D3 delivery health: every run passes: 0 of 3 failed (0.0 percent), no recovery in the window, change_failure_percent 0.0"
typeset FD3="${SCRATCH}/d3.jsonl"
wfile "${FD3}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 10.0 pass)" \
    "$(mkl "${DC_R}" "${DC_T}" a.test.zsh 12.0 pass)" \
    "$(mkl "${DD_R}" "${DD_T}" a.test.zsh 11.0 pass)"
run_rep --file "${FD3}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'change failure rate: 0 of 3 runs had a failed suite (0.0%)'* ]] || WHY+=" text: no '0 of 3 runs had a failed suite (0.0%)'"
[[ "${OUT}" == *'recovery time: no recovery in the window'* ]] || WHY+=" text: no 'recovery time: no recovery in the window'"
run_rep --file "${FD3}" --format json
typeset JD3="${OUT}" JRC3="${RC}"
[[ "${JRC3}" == 0 ]] || WHY+=" json: rc=${JRC3}(want 0)"
[[ "${JD3}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD3}" == *',"change_failure_percent":0.0,'* ]] || WHY+=" json: change_failure_percent is not 0.0"
[[ "${JD3}" == *',"runs_with_failure":0,'* ]] || WHY+=" json: runs_with_failure is not 0"
[[ "${JD3}" == *',"recoveries":0,"mean_recovery_seconds":null,"currently_failing":false}}' ]] || WHY+=" json: no recovery, null mean, not failing"
finish_case "D3 all pass: 0 of 3 (0.0 percent), no recovery, change_failure_percent 0.0" "D3 all pass"

test_start "D4 delivery health: two recoveries (10:00 fail, 11:00 pass = 3600 s; 12:00 fail, 15:00 pass = 10800 s): 2 recoveries, mean 7200.0"
typeset FD4="${SCRATCH}/d4.jsonl"
wfile "${FD4}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 1.0 fail)" \
    "$(mkl "${DB_R}" "${DB_T}" a.test.zsh 1.0 pass)" \
    "$(mkl "${DC_R}" "${DC_T}" a.test.zsh 1.0 fail)" \
    "$(mkl "${DF_R}" "${DF_T}" a.test.zsh 1.0 pass)"
run_rep --file "${FD4}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 7200.0 s over 2 recovered failure(s)'* ]] || WHY+=" text: no 'mean 7200.0 s over 2 recovered failure(s)'"
run_rep --file "${FD4}" --format json
typeset JD4="${OUT}" JRC4="${RC}"
[[ "${JRC4}" == 0 ]] || WHY+=" json: rc=${JRC4}(want 0)"
[[ "${JD4}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD4}" == *',"recoveries":2,"mean_recovery_seconds":7200.0,"currently_failing":false}}' ]] || WHY+=" json: recoveries 2 and mean 7200.0 are not in the dora object"
finish_case "D4 two recoveries: 2, mean 7200.0" "D4 two recoveries"

test_start "D5 delivery health: a run in which two suites fail is ONE failed run (1 of 2 runs, 50.0 percent)"
typeset FD5="${SCRATCH}/d5.jsonl"
wfile "${FD5}" \
    "$(mkl "${DA_R}" "${DA_T}" x.test.zsh 1.0 fail)" \
    "$(mkl "${DA_R}" "${DA_T}" y.test.zsh 1.0 fail)" \
    "$(mkl "${DB_R}" "${DB_T}" x.test.zsh 1.0 pass)" \
    "$(mkl "${DB_R}" "${DB_T}" y.test.zsh 1.0 pass)"
run_rep --file "${FD5}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'change failure rate: 1 of 2 runs had a failed suite (50.0%)'* ]] || WHY+=" text: no '1 of 2 runs had a failed suite (50.0%)'"
run_rep --file "${FD5}" --format json
typeset JD5="${OUT}" JRC5="${RC}"
[[ "${JRC5}" == 0 ]] || WHY+=" json: rc=${JRC5}(want 0)"
[[ "${JD5}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD5}" == *',"runs_with_failure":1,'* ]] || WHY+=" json: runs_with_failure is not 1"
finish_case "D5 two failed suites in one run count once: 1 of 2 (50.0 percent)" "D5 failed suites per run"

test_start "D6 delivery health: --runs 2 measures the newest two runs only (14:00 pass, 15:00 flaky): 0 failed runs"
run_rep --file "${FD1}" --runs 2
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'runs in window: 2 of 5 recorded'* ]] || WHY+=" text: no 'runs in window: 2 of 5 recorded'"
[[ "${OUT}" == *'change failure rate: 0 of 2 runs had a failed suite (0.0%)'* ]] || WHY+=" text: no '0 of 2 runs had a failed suite (0.0%)'"
[[ "${OUT}" == *'pipeline duration: mean 8.5 s, longest 9.0 s over 2 runs'* ]] || WHY+=" text: no pipeline mean 8.5 and longest 9.0"
run_rep --file "${FD1}" --runs 2 --format json
typeset JD6="${OUT}" JRC6="${RC}"
[[ "${JRC6}" == 0 ]] || WHY+=" json: rc=${JRC6}(want 0)"
[[ "${JD6}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD6}" == *',"runs_with_failure":0,'* ]] || WHY+=" json: runs_with_failure is not 0"
[[ "${JD6}" == *',"recoveries":0,"mean_recovery_seconds":null,"currently_failing":false}}' ]] || WHY+=" json: no recovery, null mean, not failing"
finish_case "D6 window of two: 0 of 2 failed, pipeline 8.5 and 9.0" "D6 window of two runs"

if [[ "${LOC_PROBE}" != '1,5' ]]; then
    print -r -- "[SKIP] D7: no decimal-comma locale (en_DK.utf8) on this host; install the locales package and run locale-gen. D7 did not run and is not counted."
else
    test_start "D7 delivery health under LC_ALL=en_DK.utf8 (decimal comma locale): the numbers still print with dots"
    REP_EXTRA=( LC_ALL=en_DK.utf8 )
    run_rep --file "${FD1}"
    typeset TXT7="${OUT}" RC7="${RC}"
    run_rep --file "${FD1}" --format json
    typeset JS7="${OUT}" JRC7="${RC}"
    REP_EXTRA=()
    [[ "${RC7}" == 0 ]] || WHY+=" text: rc=${RC7}(want 0)"
    [[ "${JRC7}" == 0 ]] || WHY+=" json: rc=${JRC7}(want 0)"
    [[ "${TXT7}" == *'change failure rate: 2 of 5 runs had a failed suite (40.0%)'* ]] || WHY+=" text: no 40.0 with a dot"
    [[ "${TXT7}" == *'pipeline duration: mean 10.0 s, longest 12.0 s over 5 runs'* ]] || WHY+=" text: no pipeline 10.0 and 12.0 with dots"
    [[ "${TXT7}" != *[0-9],[0-9]* ]] || WHY+=" text: a decimal comma is printed"
    [[ "${JS7}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
    finish_case "D7 en_DK.utf8: delivery-health numbers keep the dot; json shape holds" "D7 decimal-comma locale"
fi

test_start "D8 report section order: (1) slowest, (2) flakiest, (3) run time trend, (4) delivery health; the deployment-frequency line is present"
run_rep --file "${FD1}"
[[ "${RC}" == 0 ]] || WHY+=" rc=${RC}(want 0)"
order_in "${OUT}" '(1) SLOWEST SUITES' '(2) FLAKIEST SUITES' '(3) RUN TIME TREND' '(4) DELIVERY HEALTH'
[[ "${ORD[*]}" == '(1) SLOWEST SUITES (2) FLAKIEST SUITES (3) RUN TIME TREND (4) DELIVERY HEALTH' ]] || WHY+=" section order=[${ORD[*]}]"
[[ "${OUT}" == *'deployment frequency and lead time: not measured here'* ]] || WHY+=" no deployment-frequency line"
finish_case "D8 sections (1) to (4) in order; deployment-frequency line present" "D8 section order"

# ---------------------------------------------------------------------------
# D9-D11: a run id whose date cannot exist (minute 99 in 105099Z: the v1 shape is valid, so the run is read). Such a
# run counts as a run (and as a failed run when it has a fail result), but it neither starts nor ends a recovery, so
# no negative recovery is ever printed. currently_failing is whether the newest run by id has a fail result.
# Negative-number control: no '-' followed by a digit may start a number in the text or the json (run ids hold
# hyphens only after a letter or a digit, which the control does not match).
# ---------------------------------------------------------------------------

typeset NEG_RE='(^|[^A-Za-z0-9-])-[0-9]'
typeset BAD_R="20261128T105099Z-4011-00001"

test_start "D9 an impossible run id (105099Z) passes between a fail (10:00) and a pass (11:00): recovery 3600.0, no negative number"
typeset FD9="${SCRATCH}/d9.jsonl"
wfile "${FD9}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 1.0 fail)" \
    "$(mkl "${BAD_R}" "2026-11-28T10:50:00Z" a.test.zsh 1.0 pass)" \
    "$(mkl "${DB_R}" "${DB_T}" a.test.zsh 1.0 pass)"
run_rep --file "${FD9}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 3600.0 s over 1 recovered failure(s)'* ]] || WHY+=" text: no 'mean 3600.0 s over 1 recovered failure(s)'"
[[ "${OUT}" == *'change failure rate: 1 of 3 runs had a failed suite (33.3%)'* ]] || WHY+=" text: no '1 of 3 runs had a failed suite (33.3%)'"
[[ "${OUT}" == *'currently failing: no'* ]] || WHY+=" text: no 'currently failing: no'"
[[ ! "${OUT}" =~ ${NEG_RE} ]] || WHY+=" text: a negative number is printed"
run_rep --file "${FD9}" --format json
typeset JD9="${OUT}" JRC9="${RC}"
[[ "${JRC9}" == 0 ]] || WHY+=" json: rc=${JRC9}(want 0)"
[[ "${JD9}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD9}" == *',"runs_with_failure":1,"change_failure_percent":33.3,"recoveries":1,"mean_recovery_seconds":3600.0,"currently_failing":false}}' ]] || WHY+=" json: the dora object is not runs 1, 33.3, recoveries 1, mean 3600.0, not failing"
[[ ! "${JD9}" =~ ${NEG_RE} ]] || WHY+=" json: a negative number is printed"
finish_case "D9 impossible run id: a run but no recovery edge; recovery 3600.0, 1 of 3 (33.3 percent), no negative number" "D9 impossible run id between runs"

test_start "D10 the newest run by id (105099Z, impossible date) fails and an older run passed: currently failing yes, recoveries 0, mean null"
typeset FD10="${SCRATCH}/d10.jsonl"
wfile "${FD10}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 1.0 pass)" \
    "$(mkl "${BAD_R}" "2026-11-28T10:50:00Z" a.test.zsh 1.0 fail)"
run_rep --file "${FD10}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'currently failing: yes'* ]] || WHY+=" text: no 'currently failing: yes'"
[[ "${OUT}" == *'recovery time: no recovery in the window'* ]] || WHY+=" text: no 'recovery time: no recovery in the window'"
[[ ! "${OUT}" =~ ${NEG_RE} ]] || WHY+=" text: a negative number is printed"
run_rep --file "${FD10}" --format json
typeset JD10="${OUT}" JRC10="${RC}"
[[ "${JRC10}" == 0 ]] || WHY+=" json: rc=${JRC10}(want 0)"
[[ "${JD10}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD10}" == *',"recoveries":0,"mean_recovery_seconds":null,"currently_failing":true}}' ]] || WHY+=" json: recoveries 0, mean null and currently_failing true are not in the dora object"
[[ ! "${JD10}" =~ ${NEG_RE} ]] || WHY+=" json: a negative number is printed"
finish_case "D10 newest run by id with an impossible date and a fail: currently failing yes, no recovery" "D10 impossible newest run fails"

test_start "D11 a failing run with an impossible date in the middle (pass 10:00, fail 105099Z, pass 11:00): 1 failed run, no recovery, not failing"
typeset FD11="${SCRATCH}/d11.jsonl"
wfile "${FD11}" \
    "$(mkl "${DA_R}" "${DA_T}" a.test.zsh 1.0 pass)" \
    "$(mkl "${BAD_R}" "2026-11-28T10:50:00Z" a.test.zsh 1.0 fail)" \
    "$(mkl "${DB_R}" "${DB_T}" a.test.zsh 1.0 pass)"
run_rep --file "${FD11}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'change failure rate: 1 of 3 runs had a failed suite (33.3%)'* ]] || WHY+=" text: no '1 of 3 runs had a failed suite (33.3%)'"
[[ "${OUT}" == *'recovery time: no recovery in the window'* ]] || WHY+=" text: no 'recovery time: no recovery in the window'"
[[ "${OUT}" == *'currently failing: no'* ]] || WHY+=" text: no 'currently failing: no'"
[[ ! "${OUT}" =~ ${NEG_RE} ]] || WHY+=" text: a negative number is printed"
run_rep --file "${FD11}" --format json
typeset JD11="${OUT}" JRC11="${RC}"
[[ "${JRC11}" == 0 ]] || WHY+=" json: rc=${JRC11}(want 0)"
[[ "${JD11}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD11}" == *',"runs_with_failure":1,"change_failure_percent":33.3,"recoveries":0,"mean_recovery_seconds":null,"currently_failing":false}}' ]] || WHY+=" json: the dora object is not runs 1, 33.3, recoveries 0, null, not failing"
[[ ! "${JD11}" =~ ${NEG_RE} ]] || WHY+=" json: a negative number is printed"
finish_case "D11 impossible failing run in the middle: 1 of 3 failed, no recovery, not failing" "D11 impossible run in the middle"

# ---------------------------------------------------------------------------
# D12-D16: edge cases of the delivery-health clock and window (see the header)
# ---------------------------------------------------------------------------

test_start "D12 an impossible calendar date (20261131, November 31) is moved by the parser: it has no clock, so recovery is 90000.0 s, not a negative number"
typeset FD12="${SCRATCH}/d12.jsonl"
wfile "${FD12}" \
    "$(mkl 20261130T100000Z-4001-00001 '2026-11-30T10:00:00Z' d12.test.zsh 1.0 fail)" \
    "$(mkl 20261131T100000Z-4002-00001 '2026-11-31T10:00:00Z' d12.test.zsh 1.0 pass)" \
    "$(mkl 20261201T110000Z-4003-00001 '2026-12-01T11:00:00Z' d12.test.zsh 1.0 pass)"
run_rep --file "${FD12}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 90000.0 s over 1 recovered failure(s)'* ]] || WHY+=" text: no 'mean 90000.0 s over 1 recovered failure(s)'"
[[ "${OUT}" == *'change failure rate: 1 of 3 runs had a failed suite (33.3%)'* ]] || WHY+=" text: no '1 of 3 runs had a failed suite (33.3%)'"
[[ ! "${OUT}" =~ ${NEG_RE} ]] || WHY+=" text: a negative number is printed"
run_rep --file "${FD12}" --format json
typeset JD12="${OUT}" JRC12="${RC}"
[[ "${JRC12}" == 0 ]] || WHY+=" json: rc=${JRC12}(want 0)"
[[ "${JD12}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD12}" == *',"runs_with_failure":1,"change_failure_percent":33.3,"recoveries":1,"mean_recovery_seconds":90000.0,"currently_failing":false}}' ]] || WHY+=" json: the dora object is not runs 1, 33.3, recoveries 1, mean 90000.0, not failing"
[[ ! "${JD12}" =~ ${NEG_RE} ]] || WHY+=" json: a negative number is printed"
finish_case "D12 November 31 has no clock: recovery 90000.0 s (Nov 30 10:00 to Dec 1 11:00), 1 of 3 failed, no negative number" "D12 impossible calendar date"

test_start "D13 a streak at the Unix epoch: fail 19700101T000000Z, pass 19700101T010000Z: recovery 3600.0 s, not failing"
typeset FD13="${SCRATCH}/d13.jsonl"
wfile "${FD13}" \
    "$(mkl 19700101T000000Z-4011-00001 '1970-01-01T00:00:00Z' e13.test.zsh 1.0 fail)" \
    "$(mkl 19700101T010000Z-4012-00001 '1970-01-01T01:00:00Z' e13.test.zsh 1.0 pass)"
run_rep --file "${FD13}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 3600.0 s over 1 recovered failure(s)'* ]] || WHY+=" text: no 'mean 3600.0 s over 1 recovered failure(s)'"
[[ "${OUT}" == *'currently failing: no'* ]] || WHY+=" text: no 'currently failing: no'"
run_rep --file "${FD13}" --format json
typeset JD13="${OUT}" JRC13="${RC}"
[[ "${JRC13}" == 0 ]] || WHY+=" json: rc=${JRC13}(want 0)"
[[ "${JD13}" =~ ${JSON_RE} ]] || WHY+=" json: does not match the strict shape"
[[ "${JD13}" == *',"runs_with_failure":1,"change_failure_percent":50.0,"recoveries":1,"mean_recovery_seconds":3600.0,"currently_failing":false}}' ]] || WHY+=" json: the dora object is not runs 1, 50.0, recoveries 1, mean 3600.0, not failing"
finish_case "D13 epoch streak: recovery 3600.0 s, not failing" "D13 streak at the epoch"

test_start "D14 a window that starts in the middle of a streak measures only a streak that starts inside it (--runs 2: 3600.0; --runs 1: none; full: 7200.0)"
typeset FD14="${SCRATCH}/d14.jsonl"
wfile "${FD14}" \
    "$(mkl "${DA_R}" "${DA_T}" w14.test.zsh 1.0 pass)" \
    "$(mkl "${DB_R}" "${DB_T}" w14.test.zsh 1.0 fail)" \
    "$(mkl "${DC_R}" "${DC_T}" w14.test.zsh 1.0 fail)" \
    "$(mkl "${DD_R}" "${DD_T}" w14.test.zsh 1.0 pass)"
run_rep --file "${FD14}" --runs 2
[[ "${RC}" == 0 ]] || WHY+=" --runs 2 text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 3600.0 s over 1 recovered failure(s)'* ]] || WHY+=" --runs 2: no 'mean 3600.0 s over 1 recovered failure(s)'"
[[ "${OUT}" == *'change failure rate: 1 of 2 runs had a failed suite (50.0%)'* ]] || WHY+=" --runs 2: no '1 of 2 runs had a failed suite (50.0%)'"
run_rep --file "${FD14}" --runs 2 --format json
[[ "${OUT}" == *',"runs_with_failure":1,"change_failure_percent":50.0,"recoveries":1,"mean_recovery_seconds":3600.0,"currently_failing":false}}' ]] || WHY+=" --runs 2 json: dora is not recoveries 1, mean 3600.0, runs_with_failure 1"
run_rep --file "${FD14}" --runs 1
[[ "${RC}" == 0 ]] || WHY+=" --runs 1 text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: no recovery in the window'* ]] || WHY+=" --runs 1: no 'recovery time: no recovery in the window'"
run_rep --file "${FD14}" --runs 1 --format json
[[ "${OUT}" == *',"runs_with_failure":0,"change_failure_percent":0.0,"recoveries":0,"mean_recovery_seconds":null,"currently_failing":false}}' ]] || WHY+=" --runs 1 json: dora is not 0 failed, 0 recoveries, null mean"
run_rep --file "${FD14}"
[[ "${RC}" == 0 ]] || WHY+=" full text: rc=${RC}(want 0)"
[[ "${OUT}" == *'recovery time: mean 7200.0 s over 1 recovered failure(s)'* ]] || WHY+=" full window: no 'mean 7200.0 s over 1 recovered failure(s)'"
run_rep --file "${FD14}" --format json
[[ "${OUT}" == *',"runs_with_failure":2,"change_failure_percent":50.0,"recoveries":1,"mean_recovery_seconds":7200.0,"currently_failing":false}}' ]] || WHY+=" full window json: dora is not recoveries 1, mean 7200.0, runs_with_failure 2"
finish_case "D14 window edge: --runs 2 gives 3600.0 (from 12:00), --runs 1 gives none, the full window gives 7200.0" "D14 window in the middle of a streak"

test_start "D15 a non-empty history whose every line is unreadable: 0 runs, 2 skipped, no change failure rate line, json dora is a top-level null"
typeset FD15="${SCRATCH}/d15.jsonl"
wfile "${FD15}" '{"v":2,"x":1}' 'garbage'
run_rep --file "${FD15}"
[[ "${RC}" == 0 ]] || WHY+=" text: rc=${RC}(want 0)"
[[ "${OUT}" == *'runs in window: 0 of 0 recorded'* ]] || WHY+=" text: no 'runs in window: 0 of 0 recorded'"
[[ "${OUT}" == *'lines skipped as unreadable: 2'* ]] || WHY+=" text: no 'lines skipped as unreadable: 2'"
[[ "${OUT}" == *'no readable run in the window: nothing to measure'* ]] || WHY+=" text: no 'no readable run in the window: nothing to measure'"
[[ "${OUT}" != *'change failure rate'* ]] || WHY+=" text: a change failure rate line is printed"
run_rep --file "${FD15}" --format json
typeset JD15="${OUT}" JRC15="${RC}"
[[ "${JRC15}" == 0 ]] || WHY+=" json: rc=${JRC15}(want 0)"
print -r -- "${JD15}" | python3 -I -c 'import sys,json; d=json.loads(sys.stdin.read()); ok=(d.get("runs")==0 and d.get("recorded_runs")==0 and d.get("skipped_lines")==2 and "dora" in d and d["dora"] is None); sys.exit(0 if ok else 1)' || WHY+=" json: runs 0, recorded_runs 0, skipped_lines 2 and top-level dora null are not all true"
json_dora_top_null "${JD15}" || WHY+=" json: dora is not a top-level null"
finish_case "D15 all lines unreadable: 0 of 0 recorded, 2 skipped, nothing to measure, no change failure rate; json dora top-level null" "D15 all lines unreadable"

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
