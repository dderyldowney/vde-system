#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the JUnit XML results file of the Sovereign runner (Signet #784, step 1).
#
# VDE_TEST_JUNIT_FILE=<path> makes the runner write one JUnit XML file per run: a testsuite named vde-sovereign with
# one testcase per suite the run reported (the audit, each unit suite, the integration suite). A failing suite carries a
# <failure>, a suite that failed then passed on the rerun carries a <flakyFailure> and still counts as passed, an
# excluded suite (tests/ci-unit-exclusions.txt) is a <skipped> with its reason. Times are dot decimals in any locale. The
# file is written when the audit fails (the early exit) and at the normal end, a repeat flaker is a failure row, a
# quarantined failure is a skipped row, and markup characters in a message are escaped. A path that cannot take a file
# (missing directory, or a directory) exits 2 before anything runs. A file left by an earlier run is removed at the
# start, so a run that stops before it can write leaves none. Without the variable no file is written.
#
# This file runs a copy of the real runner in a stub fixture (stub audit, stub integration suite, stub docker on PATH,
# no containers, no network). The XML is read by the real python3 XML parser, not by pattern matching.

# GIT_* scrub (Signet #656): the variables that select a repository would make the fixture write into the enclosing one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_TEST_JOBS VDE_TEST_TIMING_FILE VDE_TEST_JUNIT_FILE VDE_DOCKER_EVENTS_TIMEOUT VDE_POL_STAMP_TTL

typeset ROOT="${0:A:h:h:h}"
typeset RUNNER_SRC="${ROOT}/tests/run-sovereign-tests.zsh"
typeset LIBENV_SRC="${ROOT}/lib/vde-test-env"
typeset -g OUT='' RC=0 FACTS='' JWHY=''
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

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/runner-junit.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

# ---------------------------------------------------------------------------
# Harness
# ---------------------------------------------------------------------------

# The facts of a JUnit file, read with the real XML parser: one line per fact.
#   root <tag> | suite <name> <tests> <failures> <errors> <skipped> <time> | case <name> <kind> <time> <message>
# kind is pass, failure, flaky or skipped. A file that does not parse prints "unparseable".
cat > "${SCRATCH}/junit_facts.py" <<'PY'
import sys
import xml.etree.ElementTree as ET
try:
    root = ET.parse(sys.argv[1]).getroot()
except Exception:
    print("unparseable")
    sys.exit(0)
print("root", root.tag)
for s in root.iter("testsuite"):
    print("suite", s.get("name"), s.get("tests"), s.get("failures"), s.get("errors"), s.get("skipped"), s.get("time"))
    for c in s.findall("testcase"):
        kind, msg = "pass", ""
        for tag, k in (("failure", "failure"), ("flakyFailure", "flaky"), ("skipped", "skipped")):
            e = c.find(tag)
            if e is not None:
                kind, msg = k, e.get("message") or ""
        print("case", c.get("name"), kind, c.get("time"), msg.replace(" ", "_"))
        print("class", c.get("name"), c.get("classname"))
PY

new_fixture() {  # new_fixture NAME -> SCRATCH/NAME: the REAL runner and lib, a stub audit, a stub integration suite, a stub docker; no unit suites yet
    local f="${SCRATCH}/$1"
    mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" \
        "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" "${f}/state" "${f}/tmproot" "${f}/out" || return 1
    cp "${RUNNER_SRC}" "${f}/tests/run-sovereign-tests.zsh" || return 1
    cp "${LIBENV_SRC}" "${f}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
    print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker" || return 1
    print -l -- '# Serial unit suites (fixture): header only' > "${f}/tests/serial-unit-suites.txt" || return 1
    chmod +x "${f}/bin/vde-enforce-uap.zsh" "${f}/tests/integration/vm-lifecycle-integration.test.zsh" \
        "${f}/stubs/docker" || return 1
}

count_suite() {  # count_suite FILE FIRST LATER: a stub suite that exits FIRST on its first run and LATER after, counting runs in RP_STATE
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "typeset -i first_rc=$2 later_rc=$3"
        cat <<'STUB'
# runner-junit fixture: counts its runs in RP_STATE, exits first_rc on the first run and later_rc after it
typeset f="${RP_STATE}/run-count.${0:t}" n=0
[[ -f "${f}" ]] && n="$(<"${f}")"
n=$(( n + 1 ))
print -r -- "${n}" > "${f}"
(( n == 1 )) && exit ${first_rc}
exit ${later_rc}
STUB
    } > "$1" && chmod +x "$1"
}

run_par() {  # run_par FIXTURE [NAME=value ...] -> OUT (colour codes removed) and RC; clean environment, comma-decimal locale
    setopt localoptions extendedglob
    local fix="$1" raw
    shift
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" LC_ALL=en_DK.utf8 \
        TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" FIXTURE_CALLER_HOME="${fix}/callerhome" \
        "$@" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}

facts() {  # facts FILE -> FACTS: what the real XML parser sees in FILE (empty when the file is missing)
    FACTS=''
    [[ -f "$1" ]] || return 0
    FACTS="$(python3 -I "${SCRATCH}/junit_facts.py" "$1")"
}

has_fact() {  # has_fact PREFIX: status 0 when a line of FACTS starts with PREFIX (a trailing space is part of it)
    local line
    for line in "${(@f)FACTS}"; do
        [[ "${line}" == "$1"* ]] && return 0
    done
    return 1
}

mixed_findings() {  # mixed_findings FILE -> JWHY: the checks for the mixed run (one pass, one flaky, one failure, one skipped)
    JWHY=''
    facts "$1"
    [[ -f "$1" ]] || { JWHY="no file"; return 0; }
    [[ "${FACTS}" == unparseable ]] && { JWHY="not well-formed XML"; return 0; }
    has_fact "root testsuites" || JWHY+=" root-not-testsuites"
    has_fact "suite vde-sovereign " || JWHY+=" no-vde-sovereign-suite"
    has_fact "case ok-a.test.zsh pass " || JWHY+=" ok-a-not-pass"
    has_fact "case fl-flaky.test.zsh flaky " || JWHY+=" flaky-not-flakyFailure"
    has_fact "case bad.test.zsh failure " || JWHY+=" bad-not-failure"
    has_fact "case sovereign-audit pass " || JWHY+=" audit-not-pass"
    has_fact "case ex.test.zsh skipped " || JWHY+=" ex-not-skipped"
    [[ "${FACTS}" == *'case ex.test.zsh skipped '*'waiting_on_docker'* ]] || JWHY+=" ex-reason-missing"
    # 7 cases: audit, ok-a, fl-flaky, bad, the integration suite, BDD-Metadata, and ex (skipped). Flaky counts as passed.
    local suite_line
    for suite_line in "${(@f)FACTS}"; do
        [[ "${suite_line}" == "suite vde-sovereign "* ]] && break
    done
    local -a w=( ${(z)suite_line} )
    [[ "${w[3]:-}" == 7 ]] || JWHY+=" tests=${w[3]:-none}(want 7)"
    [[ "${w[4]:-}" == 1 ]] || JWHY+=" failures=${w[4]:-none}(want 1)"
    [[ "${w[5]:-}" == 0 ]] || JWHY+=" errors=${w[5]:-none}(want 0)"
    [[ "${w[6]:-}" == 1 ]] || JWHY+=" skipped=${w[6]:-none}(want 1)"
    # Every time is a dot decimal, whatever the locale (this run uses en_DK, which writes a comma).
    local line
    for line in "${(@f)FACTS}"; do
        case "${line}" in
            "case "*) w=( ${(z)line} ); [[ "${w[4]:-}" == <->.<-> ]] || JWHY+=" case-time:${w[2]}=${w[4]:-none}" ;;
        esac
    done
    [[ "${w[7]:-}" == <->.<-> || "${suite_line}" == *" "<->.<-> ]] || JWHY+=" suite-time-not-dot-decimal"
}

# ---------------------------------------------------------------------------
# J1: serial run, a mixed bag of results
# ---------------------------------------------------------------------------
test_start "J1 serial (VDE_TEST_JOBS=1, en_DK locale): pass, flaky, failure and an excluded suite each appear with the right element and counts"
new_fixture j1 || exit 1
typeset J1="${SCRATCH}/j1"
count_suite "${J1}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${J1}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
count_suite "${J1}/tests/unit/bad.test.zsh" 5 5 || exit 1
count_suite "${J1}/tests/unit/ex.test.zsh" 0 0 || exit 1
print -l -- '# fixture exclusions' 'ex.test.zsh waiting_on_docker' > "${J1}/tests/ci-unit-exclusions.txt" || exit 1
run_par "${J1}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J1}/out/results.xml"
mixed_findings "${J1}/out/results.xml"
if [[ -z "${JWHY}" && "${RC}" == 1 ]]; then
    test_pass "J1 serial: well-formed JUnit, each result has its element, counts 7/1/0/1, dot-decimal times, RC 1"
else
    test_fail "J1 serial JUnit file" "rc=${RC}${JWHY}"
fi

# ---------------------------------------------------------------------------
# J2: the pool, the same result
# ---------------------------------------------------------------------------
test_start "J2 pool (VDE_TEST_JOBS=3): the same file content facts as J1"
new_fixture j2 || exit 1
typeset J2="${SCRATCH}/j2"
count_suite "${J2}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${J2}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
count_suite "${J2}/tests/unit/bad.test.zsh" 5 5 || exit 1
count_suite "${J2}/tests/unit/ex.test.zsh" 0 0 || exit 1
print -l -- '# fixture exclusions' 'ex.test.zsh waiting_on_docker' > "${J2}/tests/ci-unit-exclusions.txt" || exit 1
run_par "${J2}" VDE_TEST_JOBS=3 VDE_TEST_JUNIT_FILE="${J2}/out/results.xml"
mixed_findings "${J2}/out/results.xml"
if [[ -z "${JWHY}" && "${RC}" == 1 ]]; then
    test_pass "J2 pool: well-formed JUnit, each result has its element, counts 7/1/0/1, dot-decimal times, RC 1"
else
    test_fail "J2 pool JUnit file" "rc=${RC}${JWHY}"
fi

# ---------------------------------------------------------------------------
# J3: the audit fails, the run stops early, the file is still written
# ---------------------------------------------------------------------------
test_start "J3 a failing audit stops the run early and the file still holds sovereign-audit as a failure"
new_fixture j3 || exit 1
typeset J3="${SCRATCH}/j3"
print -l -- '#!/usr/bin/env zsh' 'exit 3' > "${J3}/bin/vde-enforce-uap.zsh" || exit 1
count_suite "${J3}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${J3}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J3}/out/results.xml"
facts "${J3}/out/results.xml"
if [[ "${RC}" == 3 ]] && has_fact "case sovereign-audit failure " && ! has_fact "case ok-a.test.zsh"; then
    test_pass "J3 audit failure: RC 3, sovereign-audit is a failure, no unit suite ran"
else
    test_fail "J3 audit failure still writes the file" "rc=${RC} facts=${FACTS//$'\n'/ ; }"
fi

# ---------------------------------------------------------------------------
# J4: a path that cannot take a file exits 2 before anything runs
# ---------------------------------------------------------------------------
test_start "J4 an unwritable VDE_TEST_JUNIT_FILE exits 2 with the error line and no suite runs"
new_fixture j4 || exit 1
typeset J4="${SCRATCH}/j4"
count_suite "${J4}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${J4}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J4}/no-such-dir/results.xml"
if [[ "${RC}" == 2 && "${OUT}" == *"ERROR: VDE_TEST_JUNIT_FILE is not writable: ${J4}/no-such-dir/results.xml"* && ! -f "${J4}/state/run-count.ok-a.test.zsh" ]]; then
    test_pass "J4 unwritable path: RC 2, error line, nothing ran"
else
    test_fail "J4 unwritable path" "rc=${RC} ran=$([[ -f ${J4}/state/run-count.ok-a.test.zsh ]] && print yes || print no)"
fi

# ---------------------------------------------------------------------------
# J5: without the variable no file is written
# ---------------------------------------------------------------------------
test_start "J5 without VDE_TEST_JUNIT_FILE no XML file appears anywhere in the fixture"
new_fixture j5 || exit 1
typeset J5="${SCRATCH}/j5"
count_suite "${J5}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${J5}" VDE_TEST_JOBS=1
typeset -a stray=( ${J5}/**/*.xml(N) )
if [[ "${RC}" == 0 && ${#stray} -eq 0 ]]; then
    test_pass "J5 no variable: RC 0, no XML file written"
else
    test_fail "J5 no variable writes nothing" "rc=${RC} stray=${stray[*]}"
fi

# ---------------------------------------------------------------------------
# J6: the runner prints with print, never echo -e (STYLE_GUIDE), and a % in a suite name is printed as it is
# ---------------------------------------------------------------------------
test_start "J6 the runner has no echo -e, and a suite named with percent signs is reported literally"
new_fixture j6 || exit 1
typeset J6="${SCRATCH}/j6"
typeset J6NAME='pc%Fx%Bq.test.zsh'
count_suite "${J6}/tests/unit/${J6NAME}" 0 0 || exit 1
run_par "${J6}" VDE_TEST_JOBS=1
if ! grep -q 'echo -e' "${RUNNER_SRC}" && [[ "${OUT}" == *"✓ ${J6NAME} passed"* && "${RC}" == 0 ]]; then
    test_pass "J6 no echo -e in the runner; the % name is printed literally"
else
    test_fail "J6 print conversion" "rc=${RC} echo-e-lines=$(grep -c 'echo -e' "${RUNNER_SRC}")"
fi

# ---------------------------------------------------------------------------
# J7: a repeat flaker fails the run, so it is a failure in the file too
# ---------------------------------------------------------------------------
test_start "J7 a repeat flaker (FLAKY in 3 of the last 3 runs) exits 1 and its one testcase is a failure"
new_fixture j7 || exit 1
typeset J7="${SCRATCH}/j7"
count_suite "${J7}/tests/unit/fl-flaky.test.zsh" 7 0 || exit 1
typeset -i seed
for seed in 1 2; do
    print -r -- "{\"v\":1,\"run\":\"S-${seed}\",\"ts\":\"2026-11-01T10:00:00Z\",\"tree\":\"t\",\"dirty\":false,\"suite\":\"fl-flaky.test.zsh\",\"seconds\":1.0,\"containers\":\"n/a\",\"result\":\"flaky\",\"flaky\":true}" >> "${J7}/history.jsonl"
done
run_par "${J7}" VDE_TEST_JOBS=1 VDE_TEST_HISTORY_FILE="${J7}/history.jsonl" VDE_TEST_JUNIT_FILE="${J7}/out/results.xml"
facts "${J7}/out/results.xml"
if [[ "${RC}" == 1 ]] && [[ "${FACTS}" == *'case fl-flaky.test.zsh failure '*'repeat_flake:_FLAKY_in_3_of_the_last_3_runs'* ]] \
    && ! has_fact "case fl-flaky.test.zsh flaky " && [[ "${FACTS}" == *'suite vde-sovereign 4 1 0 0 '* ]]; then
    test_pass "J7 repeat flaker: RC 1, the suite keeps ONE case and it is the failure, counts 4/1"
else
    test_fail "J7 repeat flaker is a failure in the file" "rc=${RC} facts=${FACTS//$'\n'/ ; }"
fi

# ---------------------------------------------------------------------------
# J8: a quarantined failure is skipped with its reason; markup characters are escaped and round-trip
# ---------------------------------------------------------------------------
test_start "J8 a quarantined failure is a skipped row (RC 0) and a reason with < > & | and quotes survives as valid XML"
new_fixture j8 || exit 1
typeset J8="${SCRATCH}/j8"
count_suite "${J8}/tests/unit/q-bad.test.zsh" 5 5 || exit 1
print -r -- 'q-bad.test.zsh dderyl #5 2099-01-01 a<b|c&d"e'"'"'f>g' > "${J8}/tests/flaky-quarantine.txt" || exit 1
run_par "${J8}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J8}/out/results.xml"
facts "${J8}/out/results.xml"
if [[ "${RC}" == 0 && "${FACTS}" != unparseable ]] && [[ "${FACTS}" == *'case q-bad.test.zsh skipped '*'quarantined:_dderyl_#5_2099-01-01_a<b|c&d"e'"'"'f>g'* ]]; then
    test_pass "J8 quarantined: RC 0, skipped with the reason intact, XML well-formed"
else
    test_fail "J8 quarantined failure and escaping" "rc=${RC} facts=${FACTS//$'\n'/ ; }"
fi

# ---------------------------------------------------------------------------
# J9: a stale file is removed, and a run that stops before it can write leaves none
# ---------------------------------------------------------------------------
test_start "J9 a results file from an earlier run is gone after a run that stops early (bad quarantine entry, exit 1)"
new_fixture j9 || exit 1
typeset J9="${SCRATCH}/j9"
count_suite "${J9}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
print -r -- 'ok-a.test.zsh dderyl' > "${J9}/tests/flaky-quarantine.txt" || exit 1
print -r -- 'STALE-FROM-AN-EARLIER-RUN' > "${J9}/out/results.xml" || exit 1
run_par "${J9}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J9}/out/results.xml"
if [[ "${RC}" == 1 && ! -e "${J9}/out/results.xml" ]]; then
    test_pass "J9 early stop: RC 1, no stale file left behind"
else
    test_fail "J9 stale file after an early stop" "rc=${RC} exists=$([[ -e ${J9}/out/results.xml ]] && print yes || print no)"
fi

# ---------------------------------------------------------------------------
# J10: a directory as the target is refused up front
# ---------------------------------------------------------------------------
test_start "J10 VDE_TEST_JUNIT_FILE naming a directory exits 2 before any suite runs"
new_fixture j10 || exit 1
typeset J10="${SCRATCH}/j10"
count_suite "${J10}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${J10}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J10}/out"
if [[ "${RC}" == 2 && "${OUT}" == *"ERROR: VDE_TEST_JUNIT_FILE is not writable: ${J10}/out"* && ! -f "${J10}/state/run-count.ok-a.test.zsh" && -z "$(print -l ${J10}/out/*(N))" ]]; then
    test_pass "J10 directory target: RC 2, error line, nothing ran, nothing written inside it"
else
    test_fail "J10 directory target" "rc=${RC}"
fi

# ---------------------------------------------------------------------------
# J11: the timing file and the results file may not be the same file
# ---------------------------------------------------------------------------
test_start "J11 VDE_TEST_TIMING_FILE and VDE_TEST_JUNIT_FILE naming the same file exit 2 before any suite runs"
new_fixture j11 || exit 1
typeset J11="${SCRATCH}/j11"
count_suite "${J11}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
run_par "${J11}" VDE_TEST_JOBS=1 VDE_TEST_TIMING_FILE="${J11}/out/same" VDE_TEST_JUNIT_FILE="${J11}/out/same"
if [[ "${RC}" == 2 && "${OUT}" == *"name the same file"* && ! -f "${J11}/state/run-count.ok-a.test.zsh" ]]; then
    test_pass "J11 same path: RC 2, error line, nothing ran"
else
    test_fail "J11 same path for timing and results" "rc=${RC}"
fi

# ---------------------------------------------------------------------------
# J12: a relative path inside a directory whose name starts with a dash works
# ---------------------------------------------------------------------------
test_start "J12 a relative VDE_TEST_JUNIT_FILE in a directory named -reports is written"
new_fixture j12 || exit 1
typeset J12="${SCRATCH}/j12"
count_suite "${J12}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
mkdir -p "${J12}/-reports" || exit 1
run_par "${J12}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE=-reports/results.xml
facts "${J12}/-reports/results.xml"
if [[ "${RC}" == 0 ]] && has_fact "case ok-a.test.zsh pass "; then
    test_pass "J12 dash directory: RC 0, the file is written"
else
    test_fail "J12 relative path in a dash directory" "rc=${RC} facts=${FACTS//$'\n'/ ; }"
fi

# ---------------------------------------------------------------------------
# J13: a stale file is removed BEFORE the other startup checks, so a bad job count leaves none
# ---------------------------------------------------------------------------
test_start "J13 a stale results file is gone after a run that exits 2 on a bad VDE_TEST_JOBS"
new_fixture j13 || exit 1
typeset J13="${SCRATCH}/j13"
count_suite "${J13}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
print -r -- STALE > "${J13}/out/results.xml" || exit 1
run_par "${J13}" VDE_TEST_JOBS=banana VDE_TEST_JUNIT_FILE="${J13}/out/results.xml"
if [[ "${RC}" == 2 && "${OUT}" == *VDE_TEST_JOBS* && ! -e "${J13}/out/results.xml" ]]; then
    test_pass "J13 bad job count: RC ${RC}, no stale file"
else
    test_fail "J13 stale file after a bad job count" "rc=${RC} exists=$([[ -e ${J13}/out/results.xml ]] && print yes || print no)"
fi

# ---------------------------------------------------------------------------
# J14: every testcase carries its phase as classname, and two suites with one basename stay apart
# ---------------------------------------------------------------------------
test_start "J14 each testcase has classname vde-sovereign.<phase>; a unit and an integration suite with one basename both appear"
new_fixture j14 || exit 1
typeset J14="${SCRATCH}/j14"
count_suite "${J14}/tests/unit/ok-a.test.zsh" 0 0 || exit 1
count_suite "${J14}/tests/unit/ex.test.zsh" 0 0 || exit 1
count_suite "${J14}/tests/unit/vm-lifecycle-integration.test.zsh" 0 0 || exit 1
print -l -- '# fixture exclusions' 'ex.test.zsh waiting_on_docker' > "${J14}/tests/ci-unit-exclusions.txt" || exit 1
run_par "${J14}" VDE_TEST_JOBS=1 VDE_TEST_JUNIT_FILE="${J14}/out/results.xml"
facts "${J14}/out/results.xml"
typeset -a J14_WANT=(
    "class sovereign-audit vde-sovereign.audit"
    "class ok-a.test.zsh vde-sovereign.unit"
    "class ex.test.zsh vde-sovereign.unit"
    "class vm-lifecycle-integration.test.zsh vde-sovereign.integration"
    "class BDD-Metadata vde-sovereign.bdd"
    "class vm-lifecycle-integration.test.zsh vde-sovereign.unit"
)
typeset J14_WHY='' J14_W J14_LINE
typeset -i J14_HIT
for J14_W in "${J14_WANT[@]}"; do
    J14_HIT=0
    for J14_LINE in "${(@f)FACTS}"; do
        [[ "${J14_LINE}" == "${J14_W}" ]] && J14_HIT=1
    done
    (( J14_HIT )) || J14_WHY+=" missing:${J14_W// /_}"
done
if [[ -z "${J14_WHY}" && "${RC}" == 0 && "${FACTS}" != unparseable ]]; then
    test_pass "J14 classnames: audit, unit, excluded unit, integration, bdd and the same-basename pair all carry their phase"
else
    test_fail "J14 classname per phase" "rc=${RC}${J14_WHY}"
fi

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
