#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# Hermetic: the private list variables stay cleared as in every suite.
vde_test_env_clear_private_list

typeset -gi TESTS_PASSED=0 TESTS_FAILED=0
typeset -g GREEN='' RED='' YELLOW='' RESET=''
[[ -t 1 ]] && { GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[0;33m'; RESET='\033[0m'; }
test_start() { print -r -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -r -- "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -r -- "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset -g TOOL="" SCRATCH="" OUT="" RC=0

# suite NAME BODY: a fixture unit suite under the scratch root
suite() {
    mkdir -p "${SCRATCH}/tests/unit" || return 1
    print -r -- "$2" > "${SCRATCH}/tests/unit/$1"
}

# run_tool LIST_TEXT [extra args...]: runs the tool on the fixture root; today is fixed so no case depends on the clock
run_tool() {
    local list="$1"; shift
    print -rn -- "${list}" > "${SCRATCH}/tests/unit-size-exceptions.txt"
    OUT="$("${TOOL}" --root "${SCRATCH}" --today 2026-12-10 "$@" 2>&1)"; RC=$?
}

# expect LABEL WANT_RC [FRAGMENT...]: the last run exited WANT_RC and its output holds every fragment
expect() {
    local label="$1" want="$2" f miss=""; shift 2
    test_start "${label}"
    for f in "$@"; do [[ "${OUT}" == *"${f}"* ]] || miss+=" [${f}]"; done
    if (( RC == want )) && [[ -z "${miss}" ]]; then test_pass "${label}"
    else test_fail "${label}" "rc ${RC} (wanted ${want}); missing:${miss}; output: ${OUT//$'\n'/ | }"; fi
}

fresh() { rm -rf -- "${SCRATCH}/tests"; mkdir -p "${SCRATCH}/tests/unit"; }

main() {
    # Unit Tests: bin/vde-test-size.zsh, the test size and determinism checker (Signet #778, TS-10 step 2b).
    #
    # The Testing Policy says a small-tier unit suite (tests/unit/*.test.zsh) starts no container, uses no network and uses
    # no sleep. The tool reads each unit suite and reports a line that runs `sleep`, a network client (curl, wget, nc, ncat,
    # telnet, ssh, scp, ssh-keyscan) or a container command (docker run, create, start, exec, build, pull, or compose up,
    # create, run, start) in command position. A comment and a quoted string are not command position. A suite may be
    # listed in tests/unit-size-exceptions.txt, one entry per line:
    #     <suite file name> <kind> <max lines> <owner> <#issue> <expiry YYYY-MM-DD> <reason>
    # (kind: container, network or sleep). Rules, each with a case:
    #   Z1  a clean suite passes (control).
    #   Z2  sleep is reported with the suite, the kind and the line number.
    #   Z3  a network client is reported.
    #   Z4  a container command is reported, in each position: plain, after if, after && and in $( ).
    #   Z5  a compose up is a container; compose config and docker image inspect are not.
    #   Z6  a comment line, a quoted line and a zselect wait are not reported.
    #   Z6b a heredoc body (a stub script written into a fixture) is not reported; the line after its terminator is.
    #   Z6c a match inside single quotes is not reported; a command substitution inside double quotes is.
    #   Z7  a listed suite within its maximum passes; one more line than the maximum fails.
    #   Z8  an entry is checked: too few fields, a kind that is not container, network or sleep, a maximum that is not a whole
    #       number above zero, an issue not written #<digits>, a date that is not real, a name with a path.
    #   Z9  an entry for a suite that does not exist, a duplicate (suite and kind) and an expired entry are errors.
    #   Z10 an entry whose maximum is above the lines found is stale (lower it), and an entry with no lines is stale (delete it).
    #   Z11 ratchet: with --base FILE a maximum higher than the base fails; equal or lower passes; a new entry passes; an
    #       unreadable base is an error.
    #   Z12 a missing list and an empty list are the same: no exceptions.
    #   Z13 a value-taking option without a value is a usage error (exit 2); an unknown option is a usage error.
    #   Z28 an exact-second assertion or a sub-second edge (a duration compared for equality with a number, or bounded from above by a
    #       fractional one) is reported as the kind second; a margin, a lower bound, a count, other names, quoted text, a comment and a
    #       heredoc body are not.
    #   Z29 the kind second works in the exceptions list like the others.
    #   Z14 the real tree passes with the committed list.
    #
    # Everything runs in a scratch root; nothing outside it is touched.
    # (A fixture writes the sleep command with two spaces before its argument: the audit's literal grep for the word, one
    # space and a digit would flag the fixture text, and the tool reads any run of spaces.)

    if [[ -z "${VDE_ROOT_DIR}" ]]; then export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"; fi
    TOOL="${VDE_ROOT_DIR}/bin/vde-test-size.zsh"
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/size.XXXXXX")" || { print -r -- "cannot make scratch"; return 1; }

    local ok='#!/usr/bin/env zsh
zmodload zsh/zselect
zselect -t 5
print -r -- done'
    local entry='x.test.zsh sleep  1 deryl #778 2027-01-31 a fixture'

    fresh; suite clean.test.zsh "${ok}"; run_tool ""
    expect "Z1 a clean suite passes" 0

    fresh; suite s.test.zsh $'#!/usr/bin/env zsh\nprint -r -- a\nsleep  2\nprint -r -- b'; run_tool ""
    expect "Z2 sleep is reported with suite, kind and line" 1 "SIZE-ERROR" "s.test.zsh" "sleep" "line 3"

    fresh; suite n.test.zsh $'#!/usr/bin/env zsh\nout="$(curl -s https://example.invalid)"'; run_tool ""
    expect "Z3 curl is reported as network" 1 "n.test.zsh" "network" "line 2"
    local c
    for c in wget nc ncat telnet ssh scp ssh-keyscan; do
        fresh; suite n.test.zsh $'#!/usr/bin/env zsh\n'"${c} host 1"; run_tool ""
        expect "Z3 ${c} is reported as network" 1 "network" "line 2"
    done

    local -a posn=( 'docker run --rm alpine true' 'if docker run --rm alpine true; then :; fi' 'x=1 && docker create busybox' 'out="$(docker exec c ls)"' 'docker build -t x .' 'docker pull alpine' 'docker start c' )
    for c in "${posn[@]}"; do
        fresh; suite d.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z4 container: ${c}" 1 "d.test.zsh" "container" "line 2"
    done

    for c in 'docker compose -f a.yml up -d' 'docker compose up' 'docker compose -f a.yml create' 'docker compose run x'; do
        fresh; suite d.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z5 compose start: ${c}" 1 "container" "line 2"
    done
    for c in 'docker compose -f a.yml config' 'docker image inspect alpine' 'docker compose version' 'docker info' 'docker ps'; do
        fresh; suite d.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z5 not a container: ${c}" 0
    done

    fresh; suite c.test.zsh $'#!/usr/bin/env zsh\n# sleep  5 and curl x and docker run y\n    # docker create z\n'"print -r -- 'x; sleep  3'"$'\n'"stub=( '  docker create busybox' )"$'\nzselect -t 10'; run_tool ""
    expect "Z6 comments, quoted text and zselect are not reported" 0

    fresh; suite h.test.zsh $'#!/usr/bin/env zsh\ncat > stub <<\'STUB\'\ndocker create busybox\nsleep  3\nSTUB\nprint -r -- after'; run_tool ""
    expect "Z6b a heredoc body is not reported" 0
    fresh; suite h.test.zsh $'#!/usr/bin/env zsh\ncat > stub <<-EOT\n\tcurl x\n\tEOT\nsleep  1'; run_tool ""
    expect "Z6b the line after the terminator is reported" 1 "sleep" "line 5"
    local w_curl='cu''rl' sqline
    sqline="print -r -- '\$(${w_curl} y)'"
    fresh; suite h.test.zsh $'#!/usr/bin/env zsh\nx="$(docker exec c ls)"\n'"${sqline}"; run_tool ""
    expect "Z6c a substitution inside double quotes counts, one inside single quotes does not" 1 "container" "line 2"
    [[ "${OUT}" != *"network line"* ]] && test_pass "Z6c the single-quoted curl is not reported" || test_fail "Z6c" "network reported: ${OUT}"

    fresh; suite x.test.zsh $'#!/usr/bin/env zsh\nsleep  1\nprint -r -- a'; run_tool "${entry}"
    expect "Z7 a listed suite within its maximum passes" 0
    fresh; suite x.test.zsh $'#!/usr/bin/env zsh\nsleep  1\nsleep  2'; run_tool "${entry}"
    expect "Z7 one more line than the maximum fails" 1 "x.test.zsh" "sleep" "maximum 1"

    fresh; suite x.test.zsh $'#!/usr/bin/env zsh\nsleep  1'
    run_tool 'x.test.zsh sleep  1 deryl #778 2027-01-31'
    expect "Z8 too few fields" 1 "x.test.zsh" "an entry needs"
    run_tool 'x.test.zsh docker 1 deryl #778 2027-01-31 why'
    expect "Z8 an unknown kind" 1 "x.test.zsh" "kind"
    run_tool 'x.test.zsh sleep  0 deryl #778 2027-01-31 why'
    expect "Z8 a maximum of zero" 1 "x.test.zsh" "maximum"
    run_tool 'x.test.zsh sleep two deryl #778 2027-01-31 why'
    expect "Z8 a maximum that is not a number" 1 "x.test.zsh" "maximum"
    run_tool 'x.test.zsh sleep  1 deryl 778 2027-01-31 why'
    expect "Z8 an issue without #" 1 "x.test.zsh" "issue"
    run_tool 'x.test.zsh sleep  1 deryl #778 2027-02-30 why'
    expect "Z8 a date that is not real" 1 "x.test.zsh" "date"
    run_tool 'a/x.test.zsh sleep  1 deryl #778 2027-01-31 why'
    expect "Z8 a name with a path" 1 "a/x.test.zsh" "file name"

    run_tool 'gone.test.zsh sleep  1 deryl #778 2027-01-31 why'
    expect "Z9 a suite that does not exist" 1 "gone.test.zsh" "no such suite"
    run_tool $'x.test.zsh sleep  1 deryl #778 2027-01-31 why\nx.test.zsh sleep  1 deryl #778 2027-01-31 why'
    expect "Z9 a duplicate entry" 1 "x.test.zsh" "duplicate"
    run_tool 'x.test.zsh sleep  1 deryl #778 2026-12-09 why'
    expect "Z9 an expired entry" 1 "x.test.zsh" "expired"
    run_tool 'x.test.zsh sleep  1 deryl #778 2026-12-10 why'
    expect "Z9 an entry on its last day is accepted" 0

    run_tool 'x.test.zsh sleep  3 deryl #778 2027-01-31 why'
    expect "Z10 a maximum above the lines found is stale" 1 "x.test.zsh" "stale" "lower"
    fresh; suite x.test.zsh "${ok}"; run_tool "${entry}"
    expect "Z10 an entry with no lines is stale" 1 "x.test.zsh" "stale" "delete"

    fresh; suite x.test.zsh $'#!/usr/bin/env zsh\nsleep  1\nsleep  2'
    print -r -- 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' > "${SCRATCH}/base.txt"
    run_tool 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' --base "${SCRATCH}/base.txt"
    expect "Z11 an equal maximum passes" 0
    print -r -- 'x.test.zsh sleep  3 deryl #778 2027-01-31 why' > "${SCRATCH}/base.txt"
    run_tool 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' --base "${SCRATCH}/base.txt"
    expect "Z11 a lower maximum passes" 0
    print -r -- 'x.test.zsh sleep  1 deryl #778 2027-01-31 why' > "${SCRATCH}/base.txt"
    run_tool 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' --base "${SCRATCH}/base.txt"
    expect "Z11 a raised maximum fails" 1 "x.test.zsh" "raised from 1 to 2"
    print -r -- '# nothing' > "${SCRATCH}/base.txt"
    run_tool 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' --base "${SCRATCH}/base.txt"
    expect "Z11 an entry new to the list passes" 0
    run_tool 'x.test.zsh sleep  2 deryl #778 2027-01-31 why' --base "${SCRATCH}/missing.txt"
    expect "Z11 an unreadable base is an error" 1 "cannot read the base list"

    fresh; suite clean.test.zsh "${ok}"
    OUT="$("${TOOL}" --root "${SCRATCH}" --today 2026-12-10 2>&1)"; RC=$?
    expect "Z12 a missing list is no exceptions" 0
    run_tool ""
    expect "Z12 an empty list is no exceptions" 0

    OUT="$("${TOOL}" --root 2>&1)"; RC=$?
    expect "Z13 an option without a value is a usage error" 2 "usage"
    OUT="$("${TOOL}" --nope 2>&1)"; RC=$?
    expect "Z13 an unknown option is a usage error" 2 "usage"

    # --- review of #893: each case below is a defect a reviewer proved with a fixture ---------------------------------
    # Z15 a prohibited command after an assignment, a wrapper, a case arm or a brace group is reported
    for c in 'FOO=1 docker create busybox' 'A=1 B=2 docker run a' 'env X=1 docker run a' 'time docker run a' 'command docker run a' 'exec curl x' \
             'nohup sleep  5' 'case x in a) docker exec c ls ;; esac' '{ docker run a; }' 'x=$(docker run a)'; do
        fresh; suite p.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z15 prefixed command: ${c}" 1 "p.test.zsh" "line 2"
    done
    # Z16 a command continued over a backslash-newline is one command; the first physical line is reported
    fresh; suite c.test.zsh $'#!/usr/bin/env zsh\ndocker \\\n  run a'; run_tool ""
    expect "Z16 docker and its subcommand on two physical lines" 1 "container" "line 2"
    fresh; suite c.test.zsh $'#!/usr/bin/env zsh\ndocker compose \\\n  up -d'; run_tool ""
    expect "Z16 compose and up on two physical lines" 1 "container" "line 2"
    # Z17 two kinds on one line are both judged: an exception for one does not cover the other
    fresh; suite m.test.zsh $'#!/usr/bin/env zsh\ncurl x; docker run a'; run_tool 'm.test.zsh network 1 deryl #778 2027-01-31 why'
    expect "Z17 the container on a line whose network kind is listed is still reported" 1 "m.test.zsh" "container"
    run_tool ""
    expect "Z17 both kinds are reported without a list" 1 "network" "container"
    # Z18 quote context: an apostrophe inside double quotes, an escaped quote and a substitution after a separator
    fresh; suite q.test.zsh $'#!/usr/bin/env zsh\nprint -r -- "it\'s fine"; docker run a'; run_tool ""
    expect "Z18 an apostrophe inside double quotes does not hide a later command" 1 "container" "line 2"
    fresh; suite q.test.zsh $'#!/usr/bin/env zsh\nprint -r -- \\"; sleep  1'; run_tool ""
    expect "Z18 an escaped double quote does not open a string" 1 "sleep" "line 2"
    fresh; suite q.test.zsh $'#!/usr/bin/env zsh\nx="$(print hi; docker run a)"'; run_tool ""
    expect "Z18 a command after a separator inside a substitution in double quotes is reported" 1 "container" "line 2"
    fresh; suite q.test.zsh $'#!/usr/bin/env zsh\nprint -r -- "docker run a" \'sleep  1\' "x; curl y"'; run_tool ""
    expect "Z18 text in double and single quotes is not a command" 0
    # Z19 a heredoc operator inside quotes opens no heredoc
    fresh; suite h.test.zsh $'#!/usr/bin/env zsh\nprint -r -- \'a <<EOF\'\ndocker run a'; run_tool ""
    expect "Z19 quoted <<EOF opens no heredoc: the next line is scanned" 1 "container" "line 3"
    # Z20 a leading-decimal sleep
    fresh; suite f.test.zsh $'#!/usr/bin/env zsh\nsleep  .5'; run_tool ""
    expect "Z20 sleep .5 is reported" 1 "sleep" "line 2"
    fresh; suite f.test.zsh $'#!/usr/bin/env zsh\nsleep  0.5'; run_tool ""
    expect "Z20 a sleep of half a second written 0.5 is reported" 1 "sleep" "line 2"
    # Z21 an executable named by its path
    for c in '/usr/bin/sleep  1' '/usr/bin/curl -s x' '/usr/bin/docker run a' './docker run a'; do
        fresh; suite a.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z21 path-qualified command: ${c}" 1 "a.test.zsh" "line 2"
    done
    # Z22 a heredoc delimiter with punctuation ends at its own terminator
    fresh; suite d.test.zsh $'#!/usr/bin/env zsh\ncat <<\'END-OF.DATA\'\ndocker run x\nEND-OF.DATA\ndocker run y'; run_tool ""
    expect "Z22 only the line after the punctuated terminator is reported" 1 "1 container" "line 5"
    fresh; suite d.test.zsh $'#!/usr/bin/env zsh\ncat <<END-OF.DATA\ndocker run x\nEND-OF.DATA\ndocker run y'; run_tool ""
    expect "Z22 an unquoted punctuated delimiter ends at its own terminator" 1 "1 container" "line 5"
    # Z23 several heredocs on one command line: each body ends at its own terminator. The first body holds a line that equals
    # the second terminator (it is text there), and the command-looking line after it must not be reported.
    fresh; suite d.test.zsh $'#!/usr/bin/env zsh\ncat <<A <<B\nB\ncurl in the first body\nA\nbody of the second\nB\nsleep  1'; run_tool ""
    expect "Z23 each body ends at its own terminator; only the sleep after them is reported" 1 "sleep" "line 8"
    [[ "${OUT}" != *"network line"* && "${OUT}" != *"container line"* ]] && test_pass "Z23 nothing inside either body is reported" || test_fail "Z23" "a body line was reported: ${OUT}"
    # Z25 a $'...' string may hold an escaped quote; the command after it is still code
    fresh; suite k.test.zsh $'#!/usr/bin/env zsh\nprint -r -- $\'it\\\'s\'; docker run a'; run_tool ""
    expect "Z25 an escaped quote inside a dollar-quoted string does not end the string early" 1 "container" "line 2"
    # Z26 a shift inside an arithmetic expression is not a heredoc
    fresh; suite k.test.zsh $'#!/usr/bin/env zsh\n(( x = 1 << 3 ))\ndocker run a'; run_tool ""
    expect "Z26 << inside (( )) opens no heredoc: the next line is scanned" 1 "container" "line 3"
    # Z28 an exact-second assertion or a sub-second edge: a duration compared for equality with a number, or bounded from above by a
    # literal under one second ("finished in under 0.5 s" flakes on a loaded machine; 120.0 is a hang bound, a margin). A lower bound (the stub waited a second, so at least 0.9)
    # cannot flake under load and a whole-number upper bound is a margin. (Testing Policy: "Do not assert an exact second or a
    # sub-second timing edge. Assert with a margin.")
    local -a second_hits=( '(( elapsed == 5 ))' '[[ "${secs}" == 3 ]]' '[[ ${RUN_SECS} -eq 2 ]]' '(( took != 1 ))' '(( 5 == elapsed ))'
        '(( duration < 0.5 ))' '(( elapsed < .5 ))' '(( took -le 0.3 ))' '(( RUN_SECS <= 0.9 ))' '(( RUN_SECS == 2.5 ))' 'if (( SECONDS == 10 )); then' '[[ "${total_seconds}" -ne 4 ]]' '(( ELAPSED_MS == 250 ))'
        'x=$(( run_secs == 3 ))' '[[ -n "${a}" && "${secs}" == 7 ]]'
        '[[ "$secs" == "3" ]]' "[[ \"\$elapsed\" == '3' ]]" '[[ "$elapsed" = 5 ]]' '(( 0.5 > elapsed ))' '(( .5 >= took ))' '(( 0.5 -gt duration ))' '(( elapsed < 0 ))' '(( elapsed <= 0.0 ))'
        '(( elapsed < 10 )); (( took == 5 ))' '(( elapsed + aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa == 5 ))' )
    for c in "${second_hits[@]}"; do
        fresh; suite w.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z28 exact-second or sub-second assertion: ${c}" 1 "w.test.zsh" "second" "line 2"
    done
    fresh; suite w.test.zsh $'#!/usr/bin/env zsh\n(( elapsed == 5 ))'; run_tool ""
    expect "Z28 the message names the timing rule, not containers" 1 "assert with a margin"
    # not flagged: a margin, a count, other names, quoted fixture text, a comment, a message that only mentions seconds
    local -a second_ok=( '(( elapsed < 10 ))' '(( RUN_SECS <= 7 ))' '(( secs >= 2 ))' '(( retries == 3 ))' '[[ "${name}" == 3 ]]' '(( count != 1 ))'
        'print -r -- "took ${secs} seconds"' "print -r -- '(( elapsed == 5 ))'" '# (( elapsed == 5 ))' '[[ "${status}" == 0 ]]' '(( elapsed > limit ))'
        '(( bsecs >= 0.9 ))' '(( elapsed > 0.5 ))' '(( secs >= 1.5 ))' '(( elapsed < 10 ))' '(( took < 600 ))' '(( ELAPSED14 < 120.0 ))' '(( elapsed < 2.5 ))' '(( elapsed <= 1.0 ))'
        '(( elapsed < 10 && retries == 3 ))' '[[ "${elapsed}" -gt 0 || "${count}" -eq 5 ]]'
        'print -r -- ok  # elapsed == 5' 'print -r -- took; [[ "${a}" == 5 ]]' '(( elapsed > 9 )) && (( retries == 5 ))' '[[ ${elapsed} -gt 99 ]]; [[ ${n} -eq 3 ]]' '(( 5 > elapsed ))' '(( 1.5 > elapsed ))'
        'x=5' 'secs=5' )
    for c in "${second_ok[@]}"; do
        fresh; suite w.test.zsh $'#!/usr/bin/env zsh\n'"${c}"; run_tool ""
        expect "Z28 not an exact-second assertion: ${c}" 0
    done
    fresh; suite w.test.zsh $'#!/usr/bin/env zsh\ncat <<EOT\n(( elapsed == 5 ))\nEOT\n(( elapsed < 5 ))'; run_tool ""
    expect "Z28 a heredoc body is not scanned for the second kind" 0
    # Z29 the second kind in the exceptions list: within its maximum it passes, above it fails; it is a kind of its own
    fresh; suite w.test.zsh $'#!/usr/bin/env zsh\n(( elapsed == 5 ))\n(( took != 1 ))'
    run_tool 'w.test.zsh second 2 deryl #778 2027-01-31 a fixture'
    expect "Z29 a listed second-kind suite within its maximum passes" 0
    run_tool 'w.test.zsh second 1 deryl #778 2027-01-31 a fixture'
    expect "Z29 one more second-kind line than the maximum fails" 1 "w.test.zsh" "second" "maximum 1"
    run_tool 'w.test.zsh sleep  2 deryl #778 2027-01-31 a fixture'
    expect "Z29 a sleep entry does not cover second-kind lines" 1 "second"

    # Z24 a documented limit: a command a helper runs for the suite is not seen (the scan is static)
    fresh; suite g.test.zsh $'#!/usr/bin/env zsh\nzsh helper.zsh'; print -r -- 'docker run a' > "${SCRATCH}/tests/unit/helper.zsh"; run_tool ""
    expect "Z24 a command run by a helper is not seen (documented limit of the static scan)" 0

    # Z14 the real tree passes with the committed list, judged against the base branch's list when it resolves (VDE_SIZE_BASE_REF,
    # default origin/develop) so a raised maximum fails the normal run; with no base list every entry is new and is said aloud
    local ref="${VDE_SIZE_BASE_REF:-origin/develop}" base_note="" ; local -a base_args=()
    if git -C "${VDE_ROOT_DIR}" rev-parse --verify -q "${ref}^{commit}" >/dev/null 2>&1; then
        if git -C "${VDE_ROOT_DIR}" show "${ref}:tests/unit-size-exceptions.txt" > "${SCRATCH}/real-base.txt" 2>/dev/null; then
            base_args=( --base "${SCRATCH}/real-base.txt" )
        else base_note=" (ratchet not checked: no list at ${ref}, every entry is new)"; fi
    else base_note=" (ratchet not checked: ${ref} does not resolve)"; fi
    OUT="$("${TOOL}" --root "${VDE_ROOT_DIR}" "${base_args[@]}" 2>&1)"; RC=$?
    expect "Z14 the real tree passes with the committed list${base_note}" 0
    # Z14b the real-tree check does enforce the ratchet: against a base whose maximum is lower, the committed list fails
    print -r -- 'vde-agent-sock.test.zsh container 0 deryl #778 2027-01-31 base' > "${SCRATCH}/lower-base.txt"
    OUT="$("${TOOL}" --root "${VDE_ROOT_DIR}" --base "${SCRATCH}/lower-base.txt" 2>&1)"; RC=$?
    expect "Z14b a base with a lower maximum fails the real tree" 1 "vde-agent-sock.test.zsh" "raised from 0 to 1"

    rm -rf -- "${SCRATCH}"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
