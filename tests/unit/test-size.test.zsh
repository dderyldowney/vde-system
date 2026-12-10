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

    OUT="$("${TOOL}" --root "${VDE_ROOT_DIR}" 2>&1)"; RC=$?
    expect "Z14 the real tree passes with the committed list" 0

    rm -rf -- "${SCRATCH}"
    print -r -- ""
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || return 1
    return 0
}

main "$@"
exit $?
