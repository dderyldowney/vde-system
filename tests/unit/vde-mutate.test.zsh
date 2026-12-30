#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-mutate.zsh (issue #879, first target list #781). The harness applies small named defects
# (mutants) to a scratch COPY of a tree, runs the suite named for each mutant, and fails when a mutant survives (the
# suite still passes, so the guard it names does not guard). These cases run the REAL harness on a small fixture tree
# whose behaviour is known by construction, and `--check` on the REAL catalogue in tests/mutations/.
#   exit 0 every mutant killed; 1 a mutant survived or is stale; 2 usage error; 3 malformed catalogue; 4 a suite fails
#   unmutated (no verdict is possible).

typeset -r ROOT="${0:A:h:h:h}"
typeset -r TOOL="${ROOT}/bin/vde-mutate.zsh"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

# --- the fixture: a tree whose answers are known ------------------------------------------------------------------
typeset FIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-fix-XXXXXX")"
trap 'rm -rf -- "${FIX}"' EXIT
mkdir -p "${FIX}/tests"
print -r -- 'print -r -- $(( $1 + $2 ))' > "${FIX}/calc.zsh"
# a suite that can fail: it checks the answer
print -r -- '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "[FAIL] sum is wrong"; exit 1; }' > "${FIX}/tests/strong.test.zsh"
# a suite that passes only under an isolated HOME: the harness must not hand it the caller's real home
print -r -- '[[ -n "${VDE_FIX_CALLER_HOME-}" && "${HOME}" != "${VDE_FIX_CALLER_HOME}" && -d "${HOME}" && "${TMPDIR:-}" != "${VDE_FIX_CALLER_TMP}" ]] || { print -r -- "[FAIL] not isolated"; exit 1; }; [[ "$(zsh calc.zsh 2 3)" == 5 ]] || exit 1' > "${FIX}/tests/isolated.test.zsh"
# a suite that cannot fail: it runs the code and checks nothing
print -r -- 'zsh calc.zsh 2 3 >/dev/null; exit 0' > "${FIX}/tests/weak.test.zsh"
# a suite that already fails unmutated
print -r -- 'exit 1' > "${FIX}/tests/broken.test.zsh"
print -r -- 'print "[FAIL] the lock was never taken"; exit 1' > "${FIX}/tests/failing-check.test.zsh"
print -r -- 'print "setup line"; print "the processes never all stood at the lock: 1 tickets"; exit 1' > "${FIX}/tests/crashing.test.zsh"
# a suite that passes unmutated and, once mutated, ignores TERM and spins (only a forced kill ends it)
print -r -- '[[ "$(zsh calc.zsh 2 3)" == 5 ]] && exit 0; trap "" TERM; while :; do :; done' > "${FIX}/tests/stubborn.test.zsh"
# a suite that passes only while calc.zsh still ends with its newline byte (the copy must be restored byte for byte)
print -r -- '[[ "$(tail -c1 calc.zsh | od -An -tx1)" == " 0a" ]] || { print -r -- "[FAIL] calc.zsh lost its final newline"; exit 1; }' > "${FIX}/tests/eof.test.zsh"
# a suite that, like the real unit suites, takes the tree it tests from VDE_ROOT_DIR when that is set (CI sets it for the whole job)
print -r -- 'typeset R="${VDE_ROOT_DIR:-${PWD}}"; [[ "$(zsh "${R}/calc.zsh" 2 3)" == 5 ]] || { print -r -- "[FAIL] sum is wrong (tree ${R})"; exit 1; }' > "${FIX}/tests/rooted.test.zsh"
# a suite that passes unmutated and, once the code is mutated, makes the file read-only (so the harness cannot restore it)
print -r -- '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || chmod 444 calc.zsh; exit 0' > "${FIX}/tests/lock.test.zsh"
# a suite that leaves a marker in its HOME and fails when it finds one: it passes only when each run has a fresh HOME
cat > "${FIX}/tests/stateful.test.zsh" <<'STF'
[[ -e "${HOME}/marker" ]] && { print -r -- "[FAIL] state left behind by an earlier run"; exit 1; }
: > "${HOME}/marker"
exit 0
STF
# a suite that takes about 1.5 seconds each time it runs (unmutated and mutated alike) and checks the answer
cat > "${FIX}/tests/sleepy.test.zsh" <<'SLP'
zmodload zsh/zselect; zselect -t 150
[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "[FAIL] sum is wrong"; exit 1; }
SLP
# a suite whose FAIL line carries control characters and a backslash (a JSON string cannot hold them raw)
cat > "${FIX}/tests/ctl.test.zsh" <<'CTL'
[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- $'[FAIL] bad\x01ctl\x1fchars\r and a \\ backslash'; exit 1; }
CTL
typeset TAB=$'\t'
mkcat() {  # mkcat <name> <line>...: write a catalogue file in the fixture
    typeset name="$1"; shift
    print -rl -- "$@" > "${FIX}/${name}"
}
# run the tool; sets OUT (stdout and stderr) and RC
typeset OUT="" RC=0
# EXTRA_ENV (NAME=value words) is applied last, so a case can override the defaults; the outer 90 second bound keeps a hung
# harness from hanging this suite (it would show as exit 124, a failure).
typeset -a EXTRA_ENV=()
run() { OUT="$(env VDE_MUTATE_TIMEOUT=5 VDE_FIX_CALLER_HOME="${HOME}" VDE_FIX_CALLER_TMP="${TMPDIR:-}" "${EXTRA_ENV[@]}" timeout -k 5 90 zsh "${TOOL}" "$@" 2>&1)"; RC=$?; }
# expect <id> <rc> <fragment>... -- <tool args...>
expect() {
    typeset id="$1" want="$2" frag; shift 2
    typeset -a frags=()
    while [[ "$1" != "--" ]]; do frags+=("$1"); shift; done
    shift
    test_start "${id}"
    run "$@"
    if (( RC != want )); then test_fail "${id}" "exit ${RC}, wanted ${want}; output: ${OUT}"; return; fi
    for frag in "${frags[@]}"; do
        [[ "${OUT}" == *"${frag}"* ]] || { test_fail "${id}" "output lacks '${frag}': ${OUT}"; return; }
    done
    test_pass "${id}"
}
jsonl_ok() {  # every line of the file parses as JSON (python3 stands in for a parser; the Scavenger's Ban forbids jq)
    python3 -I -c 'import json, sys
for line in open(sys.argv[1]):
    json.loads(line)' "$1" 2>&1
}
main() {
    # fixture suites whose failure output the first-failure cases (T7d to T7g) judge. They are written before the checksum below, which T16
    # compares at the end: the fixture must not change after it is taken. Each prints a PASSING line that mentions FAIL before its real failure.
    print -rl -- '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "result: FAIL (no marker at the line start)"; exit 1; }' > "${FIX}/tests/midline.test.zsh"
    print -rl -- 'print -r -- "[PASS] R5 two changed files: b FAIL with its first FAIL line"' \
        '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "[FAIL] the real failure"; exit 1; }' > "${FIX}/tests/passfirst.test.zsh"
    print -rl -- $'print -r -- $\'\\e[32m[PASS]\\e[0m an earlier line that mentions FAIL\'' \
        $'[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- $\'\\e[31m[FAIL]\\e[0m the coloured failure\'; exit 1; }' > "${FIX}/tests/colourpass.test.zsh"
    print -rl -- 'print -r -- "[PASS] an earlier line that mentions FAIL"' \
        '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "FAIL: the unbracketed failure"; exit 1; }' > "${FIX}/tests/bare.test.zsh"
    # review of the first version (Sourcery): blanks BEFORE a colour code, the colon form of a colour code (38:5:n), and a passing line whose
    # first word only starts with FAIL (FAILSAFE) must not hide the real failure
    print -rl -- 'print -r -- "[PASS] an earlier line that mentions FAIL"' \
        $'[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- $\'   \\e[31m[FAIL]\\e[0m the indented coloured failure\'; exit 1; }' > "${FIX}/tests/indented.test.zsh"
    print -rl -- 'print -r -- "[PASS] an earlier line that mentions FAIL"' \
        $'[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- $\'\\e[38:5:196m[FAIL]\\e[0m the colon-code failure\'; exit 1; }' > "${FIX}/tests/colon.test.zsh"
    print -rl -- 'print -r -- "FAILSAFE mode is on, and this line passes"' \
        '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "FAIL: the real failure after FAILSAFE"; exit 1; }' > "${FIX}/tests/failsafe.test.zsh"
    typeset BEFORE="$(cd "${FIX}" && cat calc.zsh tests/*.zsh | cksum)"

    # --- usage and catalogue errors -----------------------------------------------------------------------------------
    expect "T1 no argument is a usage error" 2 "usage" --
    expect "T2 an unknown option is a usage error" 2 "usage" -- --nope x
    expect "T3 a missing catalogue file is a usage error" 2 "usage" -- --root "${FIX}" "${FIX}/absent.mut"
    mkcat bad-fields.mut "M1${TAB}calc.zsh${TAB}+"
    expect "T4 a line with the wrong number of fields is a malformed catalogue (names the line)" 3 "bad-fields.mut" "line 1" -- --root "${FIX}" "${FIX}/bad-fields.mut"
    mkcat bad-suite.mut "M1${TAB}calc.zsh${TAB}+${TAB}-${TAB}../outside.test.zsh"
    expect "T5 a suite path that leaves the tree is a malformed catalogue" 3 "line 1" -- --root "${FIX}" "${FIX}/bad-suite.mut"
    mkcat dup-id.mut "M1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh" "M1${TAB}calc.zsh${TAB}+${TAB}*${TAB}tests/strong.test.zsh"
    expect "T6 a repeated mutant id is a malformed catalogue" 3 "M1" "line 2" -- --root "${FIX}" "${FIX}/dup-id.mut"

    # --- verdicts -----------------------------------------------------------------------------------------------------
    mkcat killed.mut "# a comment and a blank line are ignored" "" "M1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh"
    expect "T7 a mutant the suite notices is KILLED: exit 0 and the count says so" 0 "KILLED M1" "1 killed of 1 tried" -- --root "${FIX}" "${FIX}/killed.mut"
    # kill evidence: the first line the suite printed with FAIL in it names WHY it died, so a kill by an artifact shows
    expect "T7b a kill names the first failing line of the suite" 0 "KILLED M1" "first failure: [FAIL] sum is wrong" -- --root "${FIX}" "${FIX}/killed.mut"
    # The first failure is the first line that STARTS with a failure marker, not the first line that contains the word: a passing line
    # whose text mentions FAIL (found on the touched-suites catalogue, where every kill quoted "[PASS] R5 ... b FAIL with its first FAIL
    # line") must not be named as the reason a mutant died. A line with the word only in the middle is the fallback.
    mkcat pf.mut "P1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/passfirst.test.zsh"
    expect "T7d a passing line that mentions FAIL is not the first failure; the [FAIL] line is" 0 "KILLED P1" "first failure: [FAIL] the real failure" -- --root "${FIX}" "${FIX}/pf.mut"
    mkcat cp.mut "P2${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/colourpass.test.zsh"
    expect "T7e the same with colour codes: they are removed and the [FAIL] line is named" 0 "KILLED P2" "first failure: [FAIL] the coloured failure" -- --root "${FIX}" "${FIX}/cp.mut"
    mkcat bare.mut "P3${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/bare.test.zsh"
    expect "T7f a line that starts with FAIL (no brackets) counts as a failure marker" 0 "KILLED P3" "first failure: FAIL: the unbracketed failure" -- --root "${FIX}" "${FIX}/bare.mut"
    mkcat mid.mut "P4${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/midline.test.zsh"
    expect "T7g a suite whose only mention of FAIL is mid-line still names that line (the fallback)" 0 "KILLED P4" "first failure: result: FAIL (no marker at the line start)" -- --root "${FIX}" "${FIX}/mid.mut"
    mkcat ind.mut "P5${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/indented.test.zsh"
    expect "T7h blanks before a colour code do not hide the [FAIL] line, and the line is printed without them" 0 "KILLED P5" "first failure: [FAIL] the indented coloured failure" -- --root "${FIX}" "${FIX}/ind.mut"
    mkcat col.mut "P6${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/colon.test.zsh"
    expect "T7i the colon form of a colour code (38:5:n) is recognised and removed" 0 "KILLED P6" "first failure: [FAIL] the colon-code failure" -- --root "${FIX}" "${FIX}/col.mut"
    mkcat fs.mut "P7${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/failsafe.test.zsh"
    expect "T7j a passing line whose first word only starts with FAIL (FAILSAFE) is not a failure marker" 0 "KILLED P7" "first failure: FAIL: the real failure after FAILSAFE" -- --root "${FIX}" "${FIX}/fs.mut"
    mkcat nofail.mut "M8${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/isolated.test.zsh"
    expect "T7c the suites run under a scratch HOME and TMPDIR, never the caller's (a suite that needs that passes unmutated)" 0 "KILLED M8" -- --root "${FIX}" "${FIX}/nofail.mut"
    mkcat survivor.mut "M2${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/weak.test.zsh"
    expect "T8 a mutant the suite does not notice SURVIVES: exit 1 and it is named" 1 "SURVIVED M2" "1 survived" "0 killed of 1 tried" -- --root "${FIX}" "${FIX}/survivor.mut"
    mkcat stale.mut "M3${TAB}calc.zsh${TAB}no such text${TAB}x${TAB}tests/strong.test.zsh"
    expect "T9 a mutant whose text is not in the file is STALE (an error, never a kill)" 1 "STALE M3" "not found" "1 stale" -- --root "${FIX}" "${FIX}/stale.mut"
    mkcat ambiguous.mut "M4${TAB}calc.zsh${TAB}-${TAB}+${TAB}tests/strong.test.zsh"
    expect "T10 a mutant whose text occurs more than once is STALE (ambiguous)" 1 "STALE M4" "3 times" -- --root "${FIX}" "${FIX}/ambiguous.mut"
    mkcat mixed.mut "M1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh" "M2${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/weak.test.zsh"
    expect "T11 one survivor among kills still fails and counts both" 1 "KILLED M1" "SURVIVED M2" "1 killed of 2 tried" -- --root "${FIX}" "${FIX}/mixed.mut"
    mkcat hang.mut "M5${TAB}calc.zsh${TAB}print -r -- \$(( \$1 + \$2 ))${TAB}while true; do :; done${TAB}tests/strong.test.zsh"
    expect "T12 a mutant that makes the suite hang is KILLED by the deadline and says so" 0 "KILLED M5" "timed out" -- --root "${FIX}" "${FIX}/hang.mut"
    # the reported seconds are MEASURED: a run held to a 5 second deadline reports at least 5 (a tool that printed 0.0 would not)
    expect "T12b the seconds are measured: the 5 second deadline shows as 5.x seconds on the verdict" 0 "hang.mut:1, 5." -- --root "${FIX}" "${FIX}/hang.mut"
    # the summary measures the WHOLE run: setup and the baseline run of every suite count, not only the mutant runs. The sleepy suite
    # takes about 1.5 s unmutated and 1.5 s mutated, so a whole run is at least 3 s; a timer started after the baseline reads 1.5 s.
    mkcat sleepy.mut "SL1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/sleepy.test.zsh"
    test_start "T12e the summary seconds include the baseline run (at least 2.9 for two 1.5 second suite runs)"
    run --root "${FIX}" "${FIX}/sleepy.mut"
    typeset SUMSECS="${${OUT##*in }%s}"
    if (( RC == 0 )) && [[ "${SUMSECS}" == <->.<-> ]] && (( SUMSECS >= 2.9 )); then test_pass "T12e"
    else test_fail "T12e" "exit ${RC}; summary seconds '${SUMSECS}'; output: ${OUT}"; fi
    # the deadline: a zero or junk VDE_MUTATE_TIMEOUT must not reach GNU timeout as 0 (0 means NO deadline), and the deadline must
    # end with a forced kill, so a suite that ignores TERM cannot hang the run (Sourcery, PR #882)
    typeset TOLOG="${FIX}/timeout.log"
    mkdir -p "${FIX}/shim"
    print -r -- '#!/usr/bin/env zsh' > "${FIX}/shim/timeout"
    print -r -- 'print -r -- "$*" >> "${VDE_FIX_TIMEOUT_LOG}"; exec "${VDE_FIX_REAL_TIMEOUT}" "$@"' >> "${FIX}/shim/timeout"
    chmod +x "${FIX}/shim/timeout"
    for tval in 0 abc; do
        test_start "T12c VDE_MUTATE_TIMEOUT=${tval} reaches timeout as a positive deadline with a kill-after"
        : > "${TOLOG}"
        EXTRA_ENV=(VDE_MUTATE_TIMEOUT="${tval}" VDE_FIX_TIMEOUT_LOG="${TOLOG}" VDE_FIX_REAL_TIMEOUT="$(command -v timeout)" PATH="${FIX}/shim:${PATH}")
        run --root "${FIX}" "${FIX}/killed.mut"
        EXTRA_ENV=()
        typeset TOCALLS="$(grep ' zsh tests/strong.test.zsh' "${TOLOG}")"
        if (( RC == 0 )) && [[ -n "${TOCALLS}" && -z "$(print -r -- "${TOCALLS}" | grep -Ev '^-k [1-9][0-9]* [1-9][0-9]* zsh ')" ]]; then test_pass "T12c ${tval}"
        else test_fail "T12c ${tval}" "exit ${RC}; the timeout calls were: ${TOCALLS:-<none>}"; fi
    done
    # (tests/stubborn.test.zsh ignores TERM once mutated: only the forced kill ends it)
    mkcat stubborn.mut "S1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/stubborn.test.zsh"
    EXTRA_ENV=(VDE_MUTATE_TIMEOUT=2 VDE_MUTATE_KILL_AFTER=2)
    expect "T12d a mutant whose suite ignores TERM is still KILLED (forced kill after the kill-after)" 0 "KILLED S1" "timed out" -- --root "${FIX}" "${FIX}/stubborn.mut"
    EXTRA_ENV=()
    mkcat broken.mut "M6${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/broken.test.zsh"
    expect "T13 a suite that fails unmutated gives no verdict (exit 4), never a false kill" 4 "tests/broken.test.zsh" "unmutated" -- --root "${FIX}" "${FIX}/broken.mut"
    # a baseline that fails names the failing check, so a failure that is seen once on a CI runner can be read from its log
    mkcat failing-check.mut "M6a${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/failing-check.test.zsh"
    expect "T13b a suite that fails unmutated names its first failing check" 4 "first failure: [FAIL] the lock was never taken" -- --root "${FIX}" "${FIX}/failing-check.mut"
    mkcat crashing.mut "M6b${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/crashing.test.zsh"
    expect "T13c a suite that fails unmutated without a FAIL line shows the end of its output" 4 "the processes never all stood at the lock: 1 tickets" -- --root "${FIX}" "${FIX}/crashing.mut"
    expect "T14 --check reports a stale mutant without running any suite" 1 "STALE M3" -- --check --root "${FIX}" "${FIX}/stale.mut"
    expect "T15 --check on a sound catalogue exits 0 without running a suite" 0 "M1" -- --check --root "${FIX}" "${FIX}/killed.mut"
    # the scratch copy is restored after every mutant: an EQUIVALENT mutant (it changes the text, not the answer) after a killed
    # one must SURVIVE; if the first mutant stayed in the copy, the second would be judged on the broken code and "die"
    mkcat restore.mut "M1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh" "M7${TAB}calc.zsh${TAB}\$1 + \$2${TAB}\$1 + \$2 + 0${TAB}tests/strong.test.zsh"
    expect "T15b the copy is restored between mutants (an equivalent mutant after a kill SURVIVES)" 1 "KILLED M1" "SURVIVED M7" "1 killed of 2 tried" -- --root "${FIX}" "${FIX}/restore.mut"
    # the copy of a git work tree carries the root's origin remote (a suite may derive the repository from it)
    typeset GFIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-git-XXXXXX")"
    mkdir -p "${GFIX}/tests"
    print -r -- 'print -r -- $(( $1 + $2 ))' > "${GFIX}/calc.zsh"
    print -r -- '[[ "$(git remote get-url origin 2>/dev/null)" == https://github.com/example/fixture.git ]] || exit 1; [[ "$(zsh calc.zsh 2 3)" == 5 ]] || exit 1' > "${GFIX}/tests/origin.test.zsh"
    git -C "${GFIX}" init -q && git -C "${GFIX}" remote add origin https://github.com/example/fixture.git
    print -rl -- "G1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/origin.test.zsh" > "${GFIX}/g.mut"
    expect "T15e a git root's origin remote is present in the scratch copy (the suite passes unmutated, the mutant is killed)" 0 "KILLED G1" -- --root "${GFIX}" "${GFIX}/g.mut"
    rm -rf -- "${GFIX}"
    # timing: every verdict says how long the suite took on it, and the summary says the whole run
    expect "T15c every verdict and the summary carry a duration in seconds" 0 "KILLED M1 (killed.mut:3, " "s):" "mutants: 1 killed of 1 tried" "in " -- --root "${FIX}" "${FIX}/killed.mut"
    test_start "T15d --record appends one JSON line per mutant and one summary line (id, verdict, seconds, suite, time, tree)"
    typeset REC="${FIX}/rec.jsonl"
    run --record "${REC}" --root "${FIX}" "${FIX}/mixed.mut"
    typeset RECTXT="$(<"${REC}" 2>/dev/null)"
    if (( RC == 1 )) && (( $(print -r -- "${RECTXT}" | wc -l) == 3 )) && JSONERR="$(jsonl_ok "${REC}")" \
        && [[ "${RECTXT}" == *'"id":"M1","verdict":"KILLED"'* && "${RECTXT}" == *'"id":"M2","verdict":"SURVIVED"'* \
           && "${RECTXT}" == *'"seconds":'* && "${RECTXT}" == *'"suite":"tests/strong.test.zsh"'* && "${RECTXT}" == *'"utc":"20'* \
           && "${RECTXT}" == *'"killed_by":"[FAIL] sum is wrong"'* \
           && "${RECTXT}" == *'"type":"summary","killed":1,"tried":2,"survived":1,"stale":0'* ]]; then test_pass "T15d"
    else test_fail "T15d" "exit ${RC}; json: ${JSONERR:-ok}; record: ${RECTXT:-<none>}"; fi
    rm -f -- "${REC}"
    # the record stays valid JSON whatever the suite printed: control characters in the first FAIL line are replaced
    mkcat ctl.mut "C1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/ctl.test.zsh"
    test_start "T15f a failure line holding control characters and a backslash still gives valid JSON records"
    run --record "${REC}" --root "${FIX}" "${FIX}/ctl.mut"
    RECTXT="$(<"${REC}" 2>/dev/null)"
    if (( RC == 0 )) && JSONERR="$(jsonl_ok "${REC}")" && [[ "${RECTXT}" == *'"killed_by":"[FAIL] bad'*'chars'* ]]; then test_pass "T15f"
    else test_fail "T15f" "exit ${RC}; json: ${JSONERR:-ok}; record: ${RECTXT:-<none>}"; fi
    rm -f -- "${REC}"
    # a comma-decimal locale must not change the durations: a comma inside the record is invalid JSON. Where de_DE.UTF-8 is not
    # installed a scratch copy is built with localedef (no root needed); with neither the case says UNVERIFIED and does not pass.
    typeset LOCDIR="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-loc-XXXXXX")" LOCENV=()
    if locale -a 2>/dev/null | grep -qi '^de_DE\.utf-\{0,1\}8$'; then LOCENV=(LC_ALL=de_DE.UTF-8)
    elif [[ -r /usr/share/i18n/locales/de_DE ]] && localedef -i de_DE -c -f UTF-8 "${LOCDIR}/de_DE.UTF-8" >/dev/null 2>&1; then LOCENV=(LOCPATH="${LOCDIR}" LC_ALL=de_DE.UTF-8)
    fi
    if (( ${#LOCENV} )); then
        test_start "T15g under a comma-decimal locale the durations keep a dot and the records stay valid JSON"
        EXTRA_ENV=("${LOCENV[@]}")
        run --record "${REC}" --root "${FIX}" "${FIX}/killed.mut"
        EXTRA_ENV=()
        RECTXT="$(<"${REC}" 2>/dev/null)"
        if (( RC == 0 )) && [[ "${OUT}" != *[0-9],[0-9]s* ]] && JSONERR="$(jsonl_ok "${REC}")"; then test_pass "T15g"
        else test_fail "T15g" "exit ${RC}; json: ${JSONERR:-ok}; output: ${OUT}"; fi
        rm -f -- "${REC}"
    else
        print -r -- "[SKIP] T15g comma-decimal locale: UNVERIFIED on this machine (no de_DE.UTF-8 installed and no locale source to build one)"
    fi
    rm -rf -- "${LOCDIR}"
    # the record file must be writable, and a write that fails mid-run is an error (exit 5), never a silent gap in the data
    expect "T15h a record file that cannot be created is a usage error before anything runs" 2 "record" -- --record "${FIX}/no-such-dir/rec.jsonl" --root "${FIX}" "${FIX}/killed.mut"
    if [[ -w /dev/full ]]; then
        expect "T15i a record write that fails mid-run exits 5 and says so" 5 "record" "could not be written" -- --record /dev/full --root "${FIX}" "${FIX}/killed.mut"
    else
        print -r -- "[SKIP] T15i record write failure: UNVERIFIED on this machine (/dev/full is not writable)"
    fi
    # the run record names the tree that was actually tested: HEAD alone does not say so when the work tree is dirty
    typeset SFIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-snap-XXXXXX")"
    mkdir -p "${SFIX}/tests"
    print -r -- 'print -r -- $(( $1 + $2 ))' > "${SFIX}/calc.zsh"
    print -r -- '[[ "$(zsh calc.zsh 2 3)" == 5 ]] || { print -r -- "[FAIL] sum"; exit 1; }' > "${SFIX}/tests/strong.test.zsh"
    git -C "${SFIX}" init -q && git -C "${SFIX}" add -A \
        && git -C "${SFIX}" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m fixture
    print -rl -- "N1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh" > "${FIX}/snap.mut"
    test_start "T15j the record carries a snapshot digest of the tested tree: the root's tree when clean, another when the work tree is dirty"
    typeset SNAP_CLEAN SNAP_DIRTY HEAD_TREE="$(git -C "${SFIX}" rev-parse 'HEAD^{tree}')"
    run --record "${REC}" --root "${SFIX}" "${FIX}/snap.mut"
    SNAP_CLEAN="${${$(tail -n 1 "${REC}")#*\"snapshot\":\"}%%\"*}"
    rm -f -- "${REC}"
    print -r -- '# dirty' >> "${SFIX}/calc.zsh"
    run --record "${REC}" --root "${SFIX}" "${FIX}/snap.mut"
    SNAP_DIRTY="${${$(tail -n 1 "${REC}")#*\"snapshot\":\"}%%\"*}"
    rm -f -- "${REC}"
    if [[ "${SNAP_CLEAN}" == "${HEAD_TREE}" && -n "${SNAP_DIRTY}" && "${SNAP_DIRTY}" != "${SNAP_CLEAN}" ]]; then test_pass "T15j"
    else test_fail "T15j" "clean snapshot '${SNAP_CLEAN}' (the root's tree is ${HEAD_TREE}); dirty snapshot '${SNAP_DIRTY}'"; fi
    rm -rf -- "${SFIX}"

    # --- the tree and the scratch area (Sourcery, PR #882) ---------------------------------------------------------------------
    # an empty catalogue proves nothing, so it must not let a CI step pass
    mkcat empty.mut "# only a comment" ""
    expect "T24 a catalogue with no mutant is malformed (exit 3, names the file)" 3 "empty.mut" "no mutant" -- --root "${FIX}" "${FIX}/empty.mut"
    # the scratch copy must never be created inside the tree it copies (it would copy itself, and write into the judged tree)
    mkdir -p "${FIX}/inner"
    EXTRA_ENV=(TMPDIR="${FIX}/inner")
    expect "T25 a TMPDIR inside the selected root is refused (exit 2) before anything is created" 2 "scratch" -- --root "${FIX}" "${FIX}/killed.mut"
    EXTRA_ENV=()
    test_start "T25b the refusal created nothing inside the root"
    typeset -a INNER=("${FIX}/inner"/*(N) "${FIX}/inner"/.[^.]*(N))
    if (( ${#INNER} == 0 )); then test_pass "T25b"; else test_fail "T25b" "left in the root: ${(j: :)INNER:t}"; fi
    rmdir "${FIX}/inner"
    # a catalogue path that reaches outside the tree through a symlink is STALE: a write to the copy would follow the link
    typeset LFIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-lnk-XXXXXX")"
    mkdir -p "${LFIX}/root/tests" "${LFIX}/outside"
    cp "${FIX}/calc.zsh" "${LFIX}/root/calc.zsh"; cp "${FIX}/calc.zsh" "${LFIX}/outside/target.zsh"
    cp "${FIX}/tests/strong.test.zsh" "${LFIX}/root/tests/strong.test.zsh"
    ln -s "${LFIX}/outside" "${LFIX}/root/lnk"
    print -rl -- "L1${TAB}lnk/target.zsh${TAB}+${TAB}-${TAB}tests/strong.test.zsh" > "${LFIX}/l.mut"
    typeset LSUM="$(cksum < "${LFIX}/outside/target.zsh")"
    expect "T26 a mutant file that resolves outside the tree through a symlink is STALE" 1 "STALE L1" "outside" -- --root "${LFIX}/root" "${LFIX}/l.mut"
    test_start "T26b the file behind the symlink is unchanged"
    if [[ "$(cksum < "${LFIX}/outside/target.zsh")" == "${LSUM}" ]]; then test_pass "T26b"; else test_fail "T26b" "the file outside the tree changed"; fi
    rm -rf -- "${LFIX}"
    # a target file that changes between the stale check and the copy is judged on what the COPY holds: the mutant no longer applies
    typeset RFIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-race-XXXXXX")"
    mkdir -p "${RFIX}/tests" "${FIX}/tarshim"
    cp "${FIX}/calc.zsh" "${RFIX}/calc.zsh"; cp "${FIX}/tests/weak.test.zsh" "${RFIX}/tests/weak.test.zsh"
    print -r -- '#!/usr/bin/env zsh' > "${FIX}/tarshim/tar"
    print -r -- '[[ "$*" == *-cf* ]] && print -r -- '"'"'print -r -- $(( $1 * $2 ))'"'"' > "${VDE_FIX_RACE_FILE}"' >> "${FIX}/tarshim/tar"
    print -r -- 'exec "${VDE_FIX_REAL_TAR}" "$@"' >> "${FIX}/tarshim/tar"
    chmod +x "${FIX}/tarshim/tar"
    mkcat race.mut "R1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/weak.test.zsh"
    EXTRA_ENV=(VDE_FIX_RACE_FILE="${RFIX}/calc.zsh" VDE_FIX_REAL_TAR="$(command -v tar)" PATH="${FIX}/tarshim:${PATH}")
    expect "T27 a file changed between the stale check and the copy is STALE, never a SURVIVED verdict on another mutant" 1 "STALE R1" "0 survived" -- --root "${RFIX}" "${FIX}/race.mut"
    EXTRA_ENV=()
    rm -rf -- "${RFIX}"
    # a write into the copy that fails gives no verdict (a read-only file stands in for a full disk)
    if (( EUID != 0 )); then
        typeset WFIX="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-ro-XXXXXX")"
        mkdir -p "${WFIX}/tests"
        cp "${FIX}/calc.zsh" "${WFIX}/calc.zsh"; cp "${FIX}/tests/strong.test.zsh" "${WFIX}/tests/strong.test.zsh"
        chmod 444 "${WFIX}/calc.zsh"
        expect "T28 a mutation that cannot be written gives no verdict (exit 4), never SURVIVED or KILLED" 4 "could not write the mutant M1" -- --root "${WFIX}" "${FIX}/killed.mut"
        chmod 644 "${WFIX}/calc.zsh"; rm -rf -- "${WFIX}"
        # the restore after a run is checked on its own: this suite locks the file only once it is mutated, so the mutant is
        # written fine and the restore is the write that fails
        mkcat lock.mut "K1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/lock.test.zsh"
        expect "T28b a restore that cannot be written gives no verdict (exit 4) and names the restore" 4 "could not restore calc.zsh" -- --root "${FIX}" "${FIX}/lock.mut"
    else
        print -r -- "[SKIP] T28 unwritable mutation: UNVERIFIED when run as root (a read-only file is still writable)"
    fi
    # each suite run gets a fresh HOME and TMPDIR: state left by one run must not decide the next verdict
    mkcat state.mut "ST1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/stateful.test.zsh"
    expect "T29 state a suite left in HOME does not reach the next run (the stateful suite passes unmutated and SURVIVES)" 1 "SURVIVED ST1" -- --root "${FIX}" "${FIX}/state.mut"

    # the copy is restored byte for byte, the final newline included, and a mutant is applied to the file as it was
    mkcat eof.mut "E1${TAB}calc.zsh${TAB}\$1 + \$2${TAB}\$1 + \$2 + 0${TAB}tests/eof.test.zsh"
    expect "T30 the mutated and restored copy keeps its final newline (an equivalent mutant SURVIVES the eof suite)" 1 "SURVIVED E1" -- --root "${FIX}" "${FIX}/eof.mut"

    # a read or execution error of the counting tool is an error, never "the text is not there": a failing grep once made every mutant STALE
    mkdir -p "${FIX}/grepshim" && print -rl -- '#!/usr/bin/env zsh' 'print -u2 "grep: simulated read error"' 'exit 2' > "${FIX}/grepshim/grep" && chmod +x "${FIX}/grepshim/grep"
    EXTRA_ENV=(PATH="${FIX}/grepshim:${PATH}")
    expect "T32 a grep that fails while counting gives no verdict (exit 4, names the file), never a STALE mutant" 4 "no verdict" "calc.zsh" -- --check --root "${FIX}" "${FIX}/killed.mut"
    EXTRA_ENV=()
    test_start "T32b the failing-grep output does not call the mutant stale"
    [[ "${OUT}" != *STALE* ]] && test_pass "T32b" || test_fail "T32b" "output: ${OUT}"

    # CI exports VDE_ROOT_DIR (the real checkout) for the whole job, and the real unit suites test the tree it names: unless the harness
    # points it at the scratch copy, every mutant is invisible to them and SURVIVES (all 37 gate mutants did, in the first CI run).
    mkcat rooted.mut "R1${TAB}calc.zsh${TAB}+${TAB}-${TAB}tests/rooted.test.zsh"
    EXTRA_ENV=(VDE_ROOT_DIR="${FIX}")
    expect "T31 a VDE_ROOT_DIR exported for the real tree does not hide a mutant from a suite that honours it (KILLED, by the copy's code)" 0 "KILLED R1" -- --root "${FIX}" "${FIX}/rooted.mut"
    EXTRA_ENV=()

    # --- the harness never touches the tree it judges, and leaves nothing --------------------------------------------
    test_start "T16 the judged tree is byte-identical after every run above"
    typeset AFTER="$(cd "${FIX}" && cat calc.zsh tests/*.zsh | cksum)"
    if [[ "${AFTER}" == "${BEFORE}" ]]; then test_pass "T16"; else test_fail "T16" "the fixture changed: ${BEFORE} -> ${AFTER}"; fi
    test_start "T17 the harness leaves nothing in its TMPDIR (a kill run and an error run)"
    typeset LEAK="$(mktemp -d "${TMPDIR:-/tmp}/vde-mut-leak-XXXXXX")"
    TMPDIR="${LEAK}" VDE_MUTATE_TIMEOUT=5 zsh "${TOOL}" --root "${FIX}" "${FIX}/killed.mut" >/dev/null 2>&1
    TMPDIR="${LEAK}" VDE_MUTATE_TIMEOUT=5 zsh "${TOOL}" --root "${FIX}" "${FIX}/broken.mut" >/dev/null 2>&1
    typeset -a LEFT=("${LEAK}"/*(N) "${LEAK}"/.[^.]*(N))
    if (( ${#LEFT} == 0 )); then test_pass "T17"; else test_fail "T17" "left behind: ${(j: :)LEFT:t}"; fi
    rm -rf -- "${LEAK}"

    # --- the real catalogue and the CI wiring (offline) ---------------------------------------------------------------
    # vde-mutate.mut (the harness's mutants of ITSELF) is left out on purpose: inside a mutated copy its own entry is stale by
    # construction, so judging it here would make every harness mutant "die" of that artifact instead of a real test. The CI
    # step judges it on the real tree, where a stale entry is an error.
    test_start "T18 every real catalogue in tests/mutations/ applies cleanly to the real tree (no stale mutant)"
    typeset -a ALL_CATS=("${ROOT}"/tests/mutations/*.mut(N))
    # T18 leaves the self-catalogue out (a harness mutant makes it look stale inside its own copy); T19c below needs every file
    typeset -a CATS=("${(@)ALL_CATS:#*/vde-mutate.mut}")
    if (( ${#CATS} == 0 )); then test_fail "T18" "no catalogue found in tests/mutations/"
    else
        run --check "${CATS[@]}"
        if (( RC == 0 )); then test_pass "T18"; else test_fail "T18" "exit ${RC}: ${OUT}"; fi
    fi
    test_start "T19 the CI job runs the harness on the catalogues with the live token and the require-live switch"
    typeset -r CI_WORKFLOW="${ROOT}/.github/workflows/vde-ci.yml"
    typeset -a CI_LINES=("${(@f)$(<"${CI_WORKFLOW}")}")
    typeset -i HIT=0 STEP_START=0 STEP_END=${#CI_LINES} I
    for (( I = 1; I <= ${#CI_LINES}; I++ )); do
        [[ "${CI_LINES[I]}" =~ '^[[:space:]]*run:[[:space:]]+zsh bin/vde-mutate\.zsh "tests/mutations/\$\{\{ matrix\.catalogue \}\}\.mut"[[:space:]]*$' ]] && { HIT=I; break; }
    done
    if (( HIT )); then
        for (( I = HIT; I >= 1; I-- )); do [[ "${CI_LINES[I]}" =~ '^[[:space:]]*- name:' ]] && { STEP_START=I; break; }; done
        for (( I = HIT + 1; I <= ${#CI_LINES}; I++ )); do [[ "${CI_LINES[I]}" =~ '^[[:space:]]*- name:' ]] && { STEP_END=$(( I - 1 )); break; }; done
    fi
    typeset STEP="${(F)CI_LINES[STEP_START,STEP_END]}"
    if (( HIT )) && [[ "${STEP}" == *'GH_TOKEN: ${{ github.token }}'* && "${STEP}" == *"VDE_REQUIRE_LIVE_GH: '1'"* ]]; then test_pass "T19"
    else test_fail "T19" "no workflow step has the run line 'zsh bin/vde-mutate.zsh "tests/mutations/\${{ matrix.catalogue }}.mut"' with GH_TOKEN and VDE_REQUIRE_LIVE_GH; step text: ${STEP:-<none>}"; fi

    # The mutation run is long (each harness mutant runs a whole unit suite: 34 mutants took more than 11 minutes in CI and
    # pushed the Sovereign Tests job past its 20 minute limit), so it has a job of its own with room, and the summary job both
    # waits for it and treats a cancelled job as a failure (a cancelled job used to leave the summary green).
    test_start "T19b the mutation step has its own job (30 minute limit), and the CI Summary needs it and fails on a cancelled job"
    typeset JOB_ID="" JOB_TEXT="" SUM_TEXT=""
    typeset -i JS=0 JE=${#CI_LINES} SS=0 SE=${#CI_LINES}
    if (( HIT )); then
        for (( I = HIT; I >= 1; I-- )); do [[ "${CI_LINES[I]}" =~ '^  ([a-z][a-z0-9-]*):[[:space:]]*$' ]] && { JOB_ID="${match[1]}"; JS=I; break; }; done
        for (( I = HIT + 1; I <= ${#CI_LINES}; I++ )); do [[ "${CI_LINES[I]}" =~ '^  [a-z][a-z0-9-]*:[[:space:]]*$' ]] && { JE=$(( I - 1 )); break; }; done
        (( JS )) && JOB_TEXT="${(F)CI_LINES[JS,JE]}"
    fi
    for (( I = 1; I <= ${#CI_LINES}; I++ )); do
        if [[ "${CI_LINES[I]}" == '  summary:' ]]; then SS=I; fi
    done
    (( SS )) && SUM_TEXT="${(F)CI_LINES[SS,SE]}"
    typeset SUM_NEEDS="$(print -r -- "${SUM_TEXT}" | grep -E '^    needs:')"
    if [[ -n "${JOB_ID}" && "${JOB_ID}" != sovereign-tests && "${JOB_TEXT}" == *$'\n    timeout-minutes: 30\n'* \
          && "${SUM_NEEDS}" == *"${JOB_ID}"* && "${SUM_TEXT}" == *'"$MUTATION_RESULT" == "cancelled"'* ]]; then test_pass "T19b"
    else test_fail "T19b" "job '${JOB_ID:-<none>}' (must not be sovereign-tests), 30 minute limit present: $([[ "${JOB_TEXT}" == *$'\n    timeout-minutes: 30\n'* ]] && print yes || print no); summary needs: '${SUM_NEEDS}'; summary fails on a cancelled mutation job: $([[ "${SUM_TEXT}" == *'"$MUTATION_RESULT" == "cancelled"'* ]] && print yes || print no)"; fi

    # The catalogues run as a matrix, one job each (the gate catalogues alone take about 20 minutes serially). A catalogue file
    # the matrix does not name would never run, so the matrix must name every file in tests/mutations/.
    test_start "T19c the mutation job's matrix names every catalogue in tests/mutations, and lets the others finish when one fails"
    typeset MATRIX_LINE="$(print -r -- "${JOB_TEXT}" | grep -E '^        catalogue: \[')" CAT_FILE CAT_NAME MISSING=""
    typeset -a MATRIX_NAMES=( ${(s:, :)${${MATRIX_LINE#*\[}%\]*}} )
    for CAT_FILE in "${ALL_CATS[@]}"; do
        CAT_NAME="${${CAT_FILE:t}%.mut}"
        (( ${MATRIX_NAMES[(Ie)${CAT_NAME}]} )) || MISSING+=" ${CAT_NAME}"
    done
    if [[ -n "${MATRIX_LINE}" && -z "${MISSING}" && "${JOB_TEXT}" == *$'\n      fail-fast: false\n'* ]]; then test_pass "T19c"
    else test_fail "T19c" "matrix line: '${MATRIX_LINE:-<none>}'; catalogues the matrix does not name:${MISSING:- none}; fail-fast false: $([[ "${JOB_TEXT}" == *$'\n      fail-fast: false\n'* ]] && print yes || print no)"; fi

    # Documentation (offline, always runs): the rule, the catalogue format and how to read a result must exist where an agent
    # looks: the Testing Policy (single source of truth), the rules file every agent reads, and the scripts reference.
    test_start "T22 the mutation rule is documented: the policy subsection, the rules bullet and the scripts row"
    typeset DOCBAD22=""
    typeset POLICY="${ROOT}/docs/development/testing.md"
    for frag in '### Mutation checks (binding)' 'tests/mutations/' 'bin/vde-mutate.zsh' 'SURVIVED' 'STALE' '--record' 'first failure' \
                'equivalent mutant' 'kill that names the wrong test'; do
        [[ "$(<"${POLICY}")" == *"${frag}"* ]] || DOCBAD22+="testing.md lacks '${frag}'; "
    done
    [[ -n "$(grep -E '^- \*\*A guard is proven by a mutation, and the harness runs it\.\*\*' "${ROOT}/.gemini/RULES/testing.md")" ]] \
        || DOCBAD22+="RULES/testing.md lacks the bullet 'A guard is proven by a mutation, and the harness runs it.'; "
    [[ -n "$(grep -E '^\| `vde-mutate\.zsh` \|' "${ROOT}/docs/reference/scripts.md")" ]] || DOCBAD22+="scripts.md has no vde-mutate.zsh row; "
    [[ -z "$(grep -E 'Mutation checks for the gate and the tooling \| Not yet in the tooling' "${POLICY}")" ]] || DOCBAD22+="testing.md still says mutation checks are not yet in the tooling; "
    if [[ -z "${DOCBAD22}" ]]; then test_pass "T22"; else test_fail "T22" "${DOCBAD22}"; fi

}

main "$@"
print -r -- ""
print -r -- "vde-mutate: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
