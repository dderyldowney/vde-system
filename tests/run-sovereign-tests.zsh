#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# VDE Sovereign Test Runner (1.3.0)
# This script runs all CI-safe tests (Unit Tests + Image Logic).
# It STRICTLY EXCLUDES any tests that require running containers (DinD).
#
# Unit suites are DISCOVERED, not listed (Signet #630): every tests/unit/*.test.zsh runs, except the
# suites named in tests/ci-unit-exclusions.txt ("<suite> <reason>" per line; # comments and blank
# lines allowed). An exclusion with no reason, or one naming a suite that does not exist, is an
# error. `--list` prints the plan ("run  <suite>" / "skip <suite> :: <reason>") and exits 0 before
# the audit and before running anything.
#
# Unit suites run in parallel (Signet #774, step 2): VDE_TEST_JOBS at a time, default min(4, online CPUs),
# at most 4 (the highest value measured). VDE_TEST_JOBS=1 is the old one-after-another run. A suite named in
# tests/serial-unit-suites.txt runs alone after the pool. Each parallel suite has its own HOME and its output
# is printed as one block when it finishes. The Proof of Life is not part of this runner and is never run in
# parallel.
typeset _ZSH_PURE=${(%):-%x}

# The script's own path, kept for main(): inside a function $0 is the function name.
typeset -g _VDE_RUNNER_SELF="${0:A}"

_vde_history_init() {
    local top common
    HISTORY_FILE=''
    if [[ -n "${VDE_TEST_HISTORY_FILE:-}" ]]; then
        [[ "${VDE_TEST_HISTORY_FILE}" == off ]] && return 0
        HISTORY_FILE="${VDE_TEST_HISTORY_FILE}"
    else
        command -v git >/dev/null 2>&1 || return 0
        top="$(cd "${VDE_ROOT_DIR}" && git rev-parse --show-toplevel 2>/dev/null)" || return 0
        [[ "${top:A}" == "${VDE_ROOT_DIR:A}" ]] || return 0
        common="$(cd "${VDE_ROOT_DIR}" && git rev-parse --git-common-dir 2>/dev/null)" || return 0
        [[ "${common}" == /* ]] || common="${VDE_ROOT_DIR}/${common}"
        HISTORY_FILE="${common:A}/vde-test-history.jsonl"
    fi
    HISTORY_TREE="$(cd "${VDE_ROOT_DIR}" && git rev-parse 'HEAD^{tree}' 2>/dev/null)" || HISTORY_TREE=unknown
    # Dirty = any change the suites would see: tracked edits AND untracked, non-ignored files. A status that fails is
    # not "clean": the state is unknown, so it is recorded as dirty.
    local status_out
    if ! status_out="$(cd "${VDE_ROOT_DIR}" && git status --porcelain 2>/dev/null)" || [[ -n "${status_out}" ]]; then
        HISTORY_DIRTY=true
    fi
    # The run id: UTC start, pid and a nonce, so a reused pid in the same second cannot merge two runs.
    HISTORY_RUN_ID="$(TZ=UTC strftime '%Y%m%dT%H%M%SZ' ${EPOCHSECONDS})-$$-${(l:5::0:)RANDOM}"
}

# _vde_json_escape <string>: REPLY is the string as it is written inside a JSON string. JSON allows no raw control
# character, so each one (a tab or a newline in a file name) becomes \u00XX and a suite is always exactly one
# physical line. The history writer and the repeat-flake reader both use it, so a name always matches itself.
_vde_json_escape() {
    local name="${1//\\/\\\\}"
    name="${name//\"/\\\"}"
    if [[ "${name}" == *[[:cntrl:]]* ]]; then
        local -i cc
        for (( cc = 1; cc < 32; cc++ )); do
            [[ "${name}" == *"${(#)cc}"* ]] && name="${name//${(#)cc}/$(printf '\\u%04x' ${cc})}"
        done
        name="${name//${(#)127}/\\u007f}"
    fi
    REPLY="${name}"
}

# _vde_history_note <suite> <pass|fail|flaky>: appends the suite's line and clears the accumulators.
_vde_history_note() {
    local flaky=false line name
    _vde_json_escape "$1"
    name="${REPLY}"
    [[ "$2" == flaky ]] && flaky=true
    _vde_junit_add "$1" "$2" "${HIST_SECS}"
    if [[ -n "${HISTORY_FILE}" ]]; then
        line="{\"v\":1,\"run\":\"${HISTORY_RUN_ID}\",\"ts\":\"$(TZ=UTC strftime '%Y-%m-%dT%H:%M:%SZ' ${EPOCHSECONDS})\",\"tree\":\"${HISTORY_TREE}\",\"dirty\":${HISTORY_DIRTY},\"suite\":\"${name}\",\"seconds\":$(vde_test_fmt1 "${HIST_SECS}"),\"containers\":\"${HIST_CONTAINERS:-n/a}\",\"result\":\"$2\",\"flaky\":${flaky}}"
        if ! { mkdir -p -- "${HISTORY_FILE:h}" && print -r -- "${line}" >> "${HISTORY_FILE}"; } 2>/dev/null; then
            if (( ! HISTORY_WARNED )); then
                HISTORY_WARNED=1
                print -u2 -r -- "WARNING: cannot append to the run history ${HISTORY_FILE}; this run is not recorded"
            fi
        fi
    fi
    HIST_SECS=0
    HIST_CONTAINERS=''
}

# _vde_xml_escape <string>: REPLY is the string safe inside an XML attribute: the five markup characters become
# entities and tab, newline and return become character references (an attribute value would otherwise lose them), and every other control character XML 1.0 forbids becomes a question mark. DEL is legal and kept.
_vde_xml_escape() {
    local s="${1//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    s="${s//\"/&quot;}"
    s="${s//\'/&apos;}"
    s="${s//$'\t'/&#9;}"
    s="${s//$'\n'/&#10;}"
    s="${s//$'\r'/&#13;}"
    if [[ "${s}" == *[[:cntrl:]]* ]]; then
        local -i cc
        for (( cc = 1; cc < 32; cc++ )); do
            [[ "${s}" == *"${(#)cc}"* ]] && s="${s//${(#)cc}/?}"
        done
    fi
    REPLY="${s}"
}

# _vde_junit_add <suite> <pass|fail|flaky> <seconds> [<kind> <message>]: one row, kept in four parallel arrays so a
# suite name may hold any character (a "|" included). The optional kind and message override the mapping.
_vde_junit_add() {
    [[ -n "${VDE_TEST_JUNIT_FILE:-}" ]] || return 0
    local kind="$2" msg=''
    case "$2" in
        fail)  kind=failure; msg="failed"
                [[ -n "${JUNIT_QUARANTINE_MSG}" ]] && { kind=skipped; msg="quarantined: ${JUNIT_QUARANTINE_MSG}"; } ;;
        flaky) msg="failed, then passed on the rerun" ;;
    esac
    if [[ -n "${4:-}" ]]; then kind="$4"; msg="${5:-}"; fi
    JUNIT_KIND+=( "${kind}" ); JUNIT_SECS+=( "$(vde_test_fmt1 "$3")" ); JUNIT_NAME+=( "${1}" ); JUNIT_MSG+=( "${msg}" ); JUNIT_CLASS+=( "vde-sovereign.${JUNIT_PHASE}" )
}

# _vde_write_junit_file: writes the file when VDE_TEST_JUNIT_FILE is set; an excluded suite is added as skipped with
# its reason. A failed write prints an error and returns 1.
_vde_write_junit_file() {
    local jf="${VDE_TEST_JUNIT_FILE:-}" tmp kind secs name msg xname xmsg
    local -i i
    local -i tests=0 failures=0 skipped=0
    local -a kinds=( "${JUNIT_KIND[@]}" ) secss=( "${JUNIT_SECS[@]}" ) names=( "${JUNIT_NAME[@]}" ) msgs=( "${JUNIT_MSG[@]}" ) classes=( "${JUNIT_CLASS[@]}" )
    local cases='' ts
    [[ -n "${jf}" ]] || return 0
    for name in ${(ko)UNIT_EXCLUDED}; do
        kinds+=( skipped ); secss+=( 0.0 ); names+=( "${name}" ); msgs+=( "excluded: ${UNIT_EXCLUDED[${name}]}" ); classes+=( vde-sovereign.unit )
    done
    for (( i = 1; i <= ${#names}; i++ )); do
        kind="${kinds[i]}"; secs="${secss[i]}"; name="${names[i]}"; msg="${msgs[i]}"
        _vde_xml_escape "${name}"; xname="${REPLY}"
        _vde_xml_escape "${msg}"; xmsg="${REPLY}"
        (( tests++ ))
        cases+="    <testcase classname=\"${classes[i]}\" name=\"${xname}\" time=\"${secs}\""
        case "${kind}" in
            failure) (( failures++ )); cases+=$'>\n'"      <failure message=\"${xmsg}\"/>"$'\n    </testcase>\n' ;;
            flaky)   cases+=$'>\n'"      <flakyFailure message=\"${xmsg}\"/>"$'\n    </testcase>\n' ;;
            skipped) (( skipped++ )); cases+=$'>\n'"      <skipped message=\"${xmsg}\"/>"$'\n    </testcase>\n' ;;
            *)       cases+=$' />\n' ;;
        esac
    done
    ts="$(TZ=UTC strftime '%Y-%m-%dT%H:%M:%SZ' ${EPOCHSECONDS})"
    local content
    content="<?xml version=\"1.0\" encoding=\"UTF-8\"?>"$'\n'
    content+="<testsuites name=\"vde-sovereign\" tests=\"${tests}\" failures=\"${failures}\" errors=\"0\" skipped=\"${skipped}\" time=\"$(vde_test_fmt1 "${TIMING_TOTAL}")\">"$'\n'
    content+="  <testsuite name=\"vde-sovereign\" tests=\"${tests}\" failures=\"${failures}\" errors=\"0\" skipped=\"${skipped}\" time=\"$(vde_test_fmt1 "${TIMING_TOTAL}")\" timestamp=\"${ts}\">"$'\n'
    if [[ -n "${UNIT_PHASE_WALL}" ]]; then
        content+="    <properties>"$'\n'
        content+="      <property name=\"unit_phase_wall_seconds\" value=\"${UNIT_PHASE_WALL}\"/>"$'\n'
        content+="    </properties>"$'\n'
    fi
    content+="${cases}  </testsuite>"$'\n'"</testsuites>"$'\n'
    if ! tmp="$(mktemp "${jf:h}/.${jf:t}.XXXXXX" 2>/dev/null)"; then
        print -u2 -r -- "ERROR: cannot write VDE_TEST_JUNIT_FILE: ${jf}"
        return 1
    fi
    if ! { print -rn -- "${content}" >| "${tmp}" && mv -f -- "${tmp}" "${jf}"; }; then
        rm -f -- "${tmp}"
        print -u2 -r -- "ERROR: cannot write VDE_TEST_JUNIT_FILE: ${jf}"
        return 1
    fi
    return 0
}

# _vde_kill_workers: asks every running worker to stop and waits up to 3 seconds for them to go.
_vde_kill_workers() {
    local pid i any
    for pid in "${(@v)UNIT_PIDS}"; do kill -TERM "${pid}" 2>/dev/null; done
    for (( i = 0; i < 60; i++ )); do
        any=0
        for pid in "${(@v)UNIT_PIDS}"; do kill -0 "${pid}" 2>/dev/null && any=1; done
        (( any )) || break
        zselect -t 5
    done
    return 0
}

# _vde_say <colour prefix> <text>: the text in colour. The prefix goes through print -P (it holds the escape codes);
# the text goes through print -r, so a % or a backslash in a suite name or a message is printed as it is.
_vde_say() {
    print -n -P -- "$1"
    print -rn -- "$2"
    print -P -- "${RESET}"
}

# --- Backstop for killed runs (Signet #843, part 3) ---------------------------------------------------------
# A run removes its own scratch; this removes what an EARLIER run that was killed could not: stale test directories
# and test ssh-agents in /tmp, by the strict rules of bin/vde-reap-scratch.zsh (own names, owned by the caller, old,
# unused). One summary line is printed. A missing or failing reaper never fails the run; VDE_REAP_SCRATCH=0 turns it off.
_vde_reap_stale_scratch() {
    local reaper="${VDE_ROOT_DIR}/bin/vde-reap-scratch.zsh" out
    local -a lines
    [[ "${VDE_REAP_SCRATCH:-1}" == 0 || ! -x "${reaper}" ]] && return 0
    out="$(zsh "${reaper}" --apply 2>&1)" || { _vde_say "${YELLOW}" "reaper failed (ignored): ${out[1,200]}"; return 0; }
    lines=( "${(@f)out}" )
    _vde_say "${BLUE}" "${lines[-1]}"
    return 0
}

# _vde_read_suite_list <file> <relative name for messages> <noun>: reads one "<suite> <reason>" list into
# SUITE_LIST_RESULT. The same rules apply to every list, so the exclusions and the serial list cannot drift apart:
# a *.test.zsh name only (no path), a reason that is not a comment, an existing suite, no duplicate. A missing
# file is an empty list. The first error is printed to stderr and returns 1.
_vde_read_suite_list() {
    local file="$1" label="$2" noun="$3" line name reason
    local -a w
    SUITE_LIST_RESULT=()
    [[ -f "${file}" ]] || return 0
    [[ -r "${file}" ]] || { echo "ERROR: ${label}: cannot read the list" >&2; return 1 }
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=line} )
        name="${w[1]}"
        reason="${(j: :)w[2,-1]}"
        if [[ "${name}" != *.test.zsh ]]; then
            echo "ERROR: ${name}: not a unit suite (an ${noun} must name a *.test.zsh file)" >&2
            return 1
        fi
        if [[ "${name}" == */* ]]; then
            echo "ERROR: ${name}: an ${noun} names a suite by its file name only, not a path" >&2
            return 1
        fi
        if [[ -z "${reason}" || "${reason}" == \#* ]]; then
            echo "ERROR: ${name}: an ${noun} with no reason in ${label} (an inline # comment is not a reason)" >&2
            return 1
        fi
        if [[ ! -f "${VDE_ROOT_DIR}/tests/unit/${name}" ]]; then
            echo "ERROR: ${name}: stale ${noun}, no such suite in tests/unit/" >&2
            return 1
        fi
        if (( ${+SUITE_LIST_RESULT[${name}]} )); then
            echo "ERROR: ${name}: listed twice in ${label}" >&2
            return 1
        fi
        SUITE_LIST_RESULT[${name}]="${reason}"
    done < "${file}"
    return 0
}

discover_unit_tests() {
    local name f
    UNIT_TESTS=()
    UNIT_EXCLUDED=()
    UNIT_SERIAL=()
    _vde_read_suite_list "${EXCLUSIONS_FILE}" tests/ci-unit-exclusions.txt exclusion || return 1
    UNIT_EXCLUDED=( "${(@kv)SUITE_LIST_RESULT}" )
    _vde_read_suite_list "${SERIAL_FILE}" tests/serial-unit-suites.txt "serial entry" || return 1
    UNIT_SERIAL=( "${(@kv)SUITE_LIST_RESULT}" )
    for name in ${(k)UNIT_SERIAL}; do
        if (( ${+UNIT_EXCLUDED[${name}]} )); then
            echo "ERROR: ${name}: in tests/serial-unit-suites.txt and also excluded in tests/ci-unit-exclusions.txt (an excluded suite never runs, so it cannot be serial)" >&2
            return 1
        fi
    done
    for f in "${VDE_ROOT_DIR}"/tests/unit/*.test.zsh(N); do
        (( ${+UNIT_EXCLUDED[${f:t}]} )) || UNIT_TESTS+=( "${f}" )
    done
    return 0
}

# _vde_load_quarantine: reads tests/flaky-quarantine.txt into QUARANTINE with the same parser as the other suite lists
# (a *.test.zsh name only, an existing suite, no duplicate, a reason), then checks the fields. The first error is
# printed to stderr and returns 1.
_vde_load_quarantine() {
    local name today epoch
    local -a w
    QUARANTINE=()
    _vde_read_suite_list "${QUARANTINE_FILE}" tests/flaky-quarantine.txt "quarantine entry" || return 1
    today="$(TZ=UTC strftime '%Y-%m-%d' ${EPOCHSECONDS})"
    for name in ${(k)SUITE_LIST_RESULT}; do
        w=( ${=SUITE_LIST_RESULT[${name}]} )
        if (( ${#w} < 4 )); then
            echo "ERROR: ${name}: a quarantine entry needs <suite> <owner> <#issue> <expiry YYYY-MM-DD> <reason>" >&2
            return 1
        fi
        if [[ "${w[2]}" != '#'<-> ]]; then
            echo "ERROR: ${name}: the issue must be written #<number>, not '${w[2]}'" >&2
            return 1
        fi
        if [[ "${w[3]}" != [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9] ]]; then
            echo "ERROR: ${name}: the expiry must be a date YYYY-MM-DD, not '${w[3]}'" >&2
            return 1
        fi
        # A date that only looks like one (2026-02-31, 9999-99-99) would never expire: it must survive a round trip.
        if ! epoch="$(TZ=UTC strftime -r '%Y-%m-%d' "${w[3]}" 2>/dev/null)" || [[ "$(TZ=UTC strftime '%Y-%m-%d' "${epoch}")" != "${w[3]}" ]]; then
            echo "ERROR: ${name}: the expiry ${w[3]} is not a real calendar date" >&2
            return 1
        fi
        if [[ "${w[3]}" < "${today}" ]]; then
            echo "ERROR: ${name}: the quarantine expired on ${w[3]} (today is ${today} UTC); fix the suite or renew the entry with a new date" >&2
            return 1
        fi
        if (( ${+UNIT_EXCLUDED[${name}]} )); then
            echo "ERROR: ${name}: in tests/flaky-quarantine.txt and also excluded in tests/ci-unit-exclusions.txt (an excluded suite never runs, so it cannot be quarantined)" >&2
            return 1
        fi
        # The reason reaches the CI log: no backslash or control character, so it can never be read as an escape.
        if [[ "${SUITE_LIST_RESULT[${name}]}" == *\\* || "${SUITE_LIST_RESULT[${name}]}" == *[[:cntrl:]]* ]]; then
            echo "ERROR: ${name}: a quarantine entry must not contain a backslash or a control character" >&2
            return 1
        fi
        QUARANTINE[${name}]="${SUITE_LIST_RESULT[${name}]}"
    done
    return 0
}

# _vde_resolve_jobs: sets TEST_JOBS from VDE_TEST_JOBS, or from the online CPU count when it is unset. A value that
# is not a whole number of at least 1 exits 2 here, before the audit and before any suite runs. A value above the
# tested maximum is clamped to it, and the run says so.
_vde_resolve_jobs() {
    local raw ncpu
    if (( ${+VDE_TEST_JOBS} )); then
        raw="${VDE_TEST_JOBS}"
        if [[ "${raw}" != <1-> ]]; then
            print -u2 -r -- "ERROR: VDE_TEST_JOBS must be a whole number from 1 to ${VDE_MAX_TEST_JOBS}"
            exit 2
        fi
        # Leading zeros are dropped before the length is judged, and a value of more than two digits is above the
        # maximum without being converted: a number beyond the native integer range would wrap around and leave a
        # job count below 1, and a pool that can start no suite never drains.
        local digits="${raw}"
        while [[ "${digits}" == 0?* ]]; do digits="${digits#0}"; done
        if (( ${#digits} > 2 )); then
            TEST_JOBS=$(( VDE_MAX_TEST_JOBS + 1 ))
        else
            TEST_JOBS=$(( 10#${digits} ))
        fi
        if (( TEST_JOBS > VDE_MAX_TEST_JOBS )); then
            print -r -- "VDE_TEST_JOBS=${raw} exceeds the tested maximum ${VDE_MAX_TEST_JOBS}; using ${VDE_MAX_TEST_JOBS}"
            TEST_JOBS=${VDE_MAX_TEST_JOBS}
        fi
        return 0
    fi
    ncpu="$(getconf _NPROCESSORS_ONLN 2>/dev/null)"
    [[ "${ncpu}" == <1-> ]] || ncpu=1
    TEST_JOBS=$(( ncpu < VDE_MAX_TEST_JOBS ? ncpu : VDE_MAX_TEST_JOBS ))
}

# _vde_container_creates <t0> <t1>: sets VDE_CONTAINERS_RESULT to the container-create count for the epoch window,
# or to n/a. The events history is bounded: the real daemon returns at most 256 events for a window (measured:
# 300 creates in a window returned 256), so a count of 256 or more is shown as 256+.
_vde_container_creates() {
    local out secs="${VDE_DOCKER_EVENTS_TIMEOUT:-10}"
    local -a ids bound
    VDE_CONTAINERS_RESULT="n/a"
    if (( DOCKER_EVENTS_BROKEN )); then return 0; fi
    command -v docker >/dev/null 2>&1 || return 0
    # A hung docker daemon must not stall the run (and with it the push gate): the query is always bounded,
    # and without timeout or gtimeout on PATH it is not made at all.
    if command -v timeout >/dev/null 2>&1; then bound=( timeout )
    elif command -v gtimeout >/dev/null 2>&1; then bound=( gtimeout )
    else return 0
    fi
    [[ "${secs}" == <-> ]] && (( secs > 0 )) || secs=10
    out="$("${bound[@]}" "${secs}" docker events --filter type=container --filter event=create --since "$1" --until "$2" --format '{{.Actor.ID}}' </dev/null 2>/dev/null)" || { DOCKER_EVENTS_BROKEN=1; return 0; }
    # An explicit array: ${#${(f)out}} of ONE line would be that line's length, not 1.
    ids=( ${(f)out} )
    if (( ${#ids} >= 256 )); then VDE_CONTAINERS_RESULT="256+"; else VDE_CONTAINERS_RESULT="${#ids}"; fi
}

# _vde_record_timing <name> <elapsed-seconds> [<epoch-t0> <epoch-t1>]: stores one timing row
# ("<seconds>|<name>|<containers>"). The duration is the vde_test_now difference; the epoch window is for docker only.
# Without a window the containers cell is n/a: suites that run side by side cannot be told apart in the daemon-wide
# count, so a parallel suite is timed without one and the phase gets one count of its own (see run_unit_pool).
_vde_record_timing() {
    local secs
    secs="$(vde_test_fmt1 "$2")"
    if (( $# >= 4 )); then
        _vde_container_creates "$3" "$4"
    else
        VDE_CONTAINERS_RESULT="n/a"
    fi
    TIMING_ROWS+=( "${secs}|${1}|${VDE_CONTAINERS_RESULT}" )
    (( TIMING_TOTAL += $2 ))
    # The history keeps one line per suite: a rerun adds its seconds and its container creates to the suite's.
    (( HIST_SECS += $2 ))
    if [[ -z "${HIST_CONTAINERS}" || "${HIST_CONTAINERS}" == n/a ]]; then
        HIST_CONTAINERS="${VDE_CONTAINERS_RESULT}"
    elif [[ "${HIST_CONTAINERS}" == <-> && "${VDE_CONTAINERS_RESULT}" == <-> ]]; then
        HIST_CONTAINERS=$(( HIST_CONTAINERS + VDE_CONTAINERS_RESULT ))
        (( HIST_CONTAINERS >= 256 )) && HIST_CONTAINERS="256+"
    elif [[ "${VDE_CONTAINERS_RESULT}" == 256+ ]]; then
        HIST_CONTAINERS="256+"
    fi
}

# _vde_sort_timing_rows: TIMING_SORTED holds the rows slowest first.
_vde_sort_timing_rows() {
    TIMING_SORTED=()
    (( ${#TIMING_ROWS} )) || return 0
    TIMING_SORTED=( "${(@f)$(printf '%s\n' "${TIMING_ROWS[@]}" | LC_ALL=C sort -t'|' -k1,1 -rn)}" )
}

# _vde_write_timing_file: when VDE_TEST_TIMING_FILE is set, one "<seconds> <containers> <suite>" line per row, in
# table order. The rows go to a temp file in the same directory, moved onto the path in one step (F5), so two
# runs sharing the path leave exactly one complete run's rows. A failed write or move prints an error, returns 1.
_vde_write_timing_file() {
    local tf="${VDE_TEST_TIMING_FILE:-}" tmp row secs name containers content=''
    [[ -n "${tf}" ]] || return 0
    _vde_sort_timing_rows
    for row in "${TIMING_SORTED[@]}"; do
        [[ -n "${row}" ]] || continue
        secs="${row%%|*}"; name="${${row#*|}%%|*}"; containers="${row##*|}"
        content+="${secs} ${containers} ${name}"$'\n'
    done
    if ! tmp="$(mktemp "${tf:h}/.${tf:t}.XXXXXX" 2>/dev/null)"; then
        print -u2 -r -- "ERROR: cannot write VDE_TEST_TIMING_FILE: ${tf}"
        return 1
    fi
    if ! { print -rn -- "${content}" >| "${tmp}" && mv -f -- "${tmp}" "${tf}"; }; then
        rm -f -- "${tmp}"
        print -u2 -r -- "ERROR: cannot write VDE_TEST_TIMING_FILE: ${tf}"
        return 1
    fi
    return 0
}

# _vde_print_timing: the SUITE TIMING table, slowest first, then the optional machine-readable file.
_vde_print_timing() {
    local row secs name containers
    _vde_sort_timing_rows
    print; _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  SUITE TIMING"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    printf '%-60s %8s %s\n' "suite" "seconds" "containers"
    for row in "${TIMING_SORTED[@]}"; do
        [[ -n "${row}" ]] || continue
        secs="${row%%|*}"; name="${${row#*|}%%|*}"; containers="${row##*|}"
        printf '%-60s %7ss %s\n' "${name}" "${secs}" "${containers}"
    done
    print -r -- "Total suite time: $(vde_test_fmt1 "${TIMING_TOTAL}")s (${#TIMING_ROWS} suites)"
}

# _vde_note_result <suite name> <exit code> <duration text> [<first exit code>]: the result line and the counters,
# shared by the serial and the parallel path so a suite is reported the same way in both. The exit code is the
# one of the LAST run; a first exit code is given only when the suite was rerun. A pass on the rerun is FLAKY: it
# counts as passed, never prints as a plain pass, and is listed in the summary.
_vde_note_result() {
    if [[ ${2} -eq 0 && -n "${4:-}" ]]; then
        _vde_say "${YELLOW}" "⚠ ${1} FLAKY: failed (exit code: ${4}), then passed on the rerun (${3})"
        ((TOTAL_PASSED++))
        FLAKY_TESTS+=("${1} (first run: exit code ${4})")
        FLAKY_NAMES+=("${1}")
        _vde_history_note "${1}" flaky
    elif [[ ${2} -eq 0 ]]; then
        _vde_say "${GREEN}" "✓ ${1} passed (${3})"
        ((TOTAL_PASSED++))
        _vde_history_note "${1}" pass
    elif (( QUARANTINE_ACTIVE && ${+QUARANTINE[${1}]} )); then
        # Quarantined (#779): it ran and reports, and it does not fail the run.
        if [[ -n "${4:-}" ]]; then
            _vde_say "${YELLOW}" "⚠ ${1} QUARANTINED: failed (exit code: ${4}) and failed again on the rerun (exit code: ${2}); not failing the run (${3})"
        else
            _vde_say "${YELLOW}" "⚠ ${1} QUARANTINED: failed (exit code: ${2}); not failing the run (${3})"
        fi
        QUARANTINED_FAILS+=("${1} (${QUARANTINE[${1}]})")
        JUNIT_QUARANTINE_MSG="${QUARANTINE[${1}]}"
        _vde_history_note "${1}" fail
        JUNIT_QUARANTINE_MSG=''
    elif [[ -n "${4:-}" ]]; then
        _vde_say "${RED}" "✗ ${1} failed (exit code: ${4}) and failed again on the rerun (exit code: ${2}) (${3})"
        ((TOTAL_FAILED++))
        FAILED_TESTS+=("${1}")
        _vde_history_note "${1}" fail
    else
        _vde_say "${RED}" "✗ ${1} failed (exit code: ${2}) (${3})"
        ((TOTAL_FAILED++))
        FAILED_TESTS+=("${1}")
        _vde_history_note "${1}" fail
    fi
}

_vde_scratch_verdict() {
    local var="$1"
    shift
    _VDE_SCRATCH_LEAKED=0
    vde_suite_scratch_finish "$@"
    local -i lrc=$?
    (( lrc == 0 )) && return 0
    _VDE_SCRATCH_LEAKED=1
    (( ${(P)var} == 0 )) && : ${(P)var::=${VDE_SCRATCH_LEAK_RC}}
    return 0
}

# Function to run a test file
run_test_file() {
    local test_file="${1}"
    local test_name=$(basename "${test_file}")
    local -F t0 t1
    local dur e0 e1 first_rc=''

    print; _vde_say "${YELLOW}${BOLD}" "➤ Running: ${test_name} [$(strftime '%H:%M:%S' ${EPOCHSECONDS})]"

    # Execute the test and capture exit code
    # Signet #843: the suite gets its own TMPDIR and is failed, by name, for anything left in it afterwards.
    local stmp
    if ! stmp="$(vde_suite_scratch_make)"; then
        # Never run a suite without its private directory: fail it by name instead of leaving it out.
        _vde_say "${RED}" "✗ ${test_name} failed: its private TMPDIR could not be made, so it was not run"
        ((TOTAL_FAILED++))
        FAILED_TESTS+=("${test_name} [NO SCRATCH]")
        _vde_history_note "${test_name}" fail
        return 0
    fi
    t0=$(vde_test_now)
    e0="${EPOCHREALTIME}"
    TMPDIR="${stmp}" zsh "${test_file}"
    local rc=$?
    t1=$(vde_test_now)
    e1="${EPOCHREALTIME}"
    _vde_scratch_verdict rc "${stmp}"
    local -i leaked=${_VDE_SCRATCH_LEAKED}
    _vde_record_timing "${test_name}" $(( t1 - t0 )) "${e0}" "${e1}"
    SERIAL_SUITE_TIMES+=( "${test_name}"$'\t'"${e0%.*}"$'\t'"${e1%.*}" )
    if (( rc != 0 && FLAKE_RERUN && ! leaked )); then
        # Signet #779: rerun once. The first run keeps its own timing row; the rerun gets a row of its own.
        first_rc="${rc}"
        _vde_say "${YELLOW}" "↻ ${test_name} failed (exit code: ${first_rc}); rerunning once"
        # A fresh HOME, as in the pool: state the first run left behind must not turn a clean-state failure into a pass.
        local rehome
        rehome="$(mktemp -d "$(vde_test_env_dir)/rerunhome.XXXXXX")" || rehome="$(vde_test_env_dir)"
        stmp="$(vde_suite_scratch_make)" || stmp=''
        t0=$(vde_test_now)
        e0="${EPOCHREALTIME}"
        if [[ -n "${stmp}" ]]; then
            TMPDIR="${stmp}" HOME="${rehome}" zsh "${test_file}"
        else
            _vde_say "${RED}" "✗ ${test_name}: its private TMPDIR for the rerun could not be made, so it was not rerun"
            false
        fi
        rc=$?
        t1=$(vde_test_now)
        e1="${EPOCHREALTIME}"
        [[ -n "${stmp}" ]] && _vde_scratch_verdict rc "${stmp}" "${rehome}"
        _vde_record_timing "${test_name}[rerun]" $(( t1 - t0 )) "${e0}" "${e1}"
        SERIAL_SUITE_TIMES+=( "${test_name}[rerun]"$'\t'"${e0%.*}"$'\t'"${e1%.*}" )
    fi
    dur="$(vde_test_fmt1 $(( t1 - t0 )))s"
    _vde_note_result "${test_name}" "${rc}" "${dur}" "${first_rc}"
}

# _vde_launch_suite <suite path>: starts one suite in the background and returns at once. The suite runs in a fresh
# zsh with its own HOME, and its output goes to a log, so concurrent suites never write into the same place. The
# wrapper subshell drops the runner's exit hooks and traps first: inherited, they would remove the shared scratch
# base when the first worker ends. It reports "<exit code> <seconds> <start epoch> <first exit code> <rerun seconds>"
# in a meta file, written last and moved into place in one step, so the meta file's existence means the suite has
# finished. A failing suite is rerun once INSIDE the worker (Signet #779), so the rerun never stalls the pool: the
# exit code and seconds are those of the first run unless it was rerun, in which case the exit code is the
# rerun's, the first exit code field holds the first run's, and the rerun seconds field holds the rerun's time
# (the fields are "-" and 0 when there was no rerun). A worker that dies writes no meta file and is never rerun.
_vde_launch_suite() {
    local f="$1" name="${1:t}"
    local home="${UNIT_JOBS_DIR}/jobhome.${name}"
    local log="${UNIT_JOBS_DIR}/log.${name}" meta="${UNIT_JOBS_DIR}/meta.${name}"
    local rehome="${UNIT_JOBS_DIR}/jobhome.${name}.rerun" relog="${UNIT_JOBS_DIR}/log.${name}.rerun"
    local stmp
    mkdir -p "${home}" || return 1
    stmp="$(vde_suite_scratch_make)" || return 1
    (
        trap - EXIT INT TERM
        unfunction TRAPINT TRAPTERM 2>/dev/null
        zshexit_functions=()
        _VDE_TENV_ACTIVE=0
        local -F t0 t1 r0 r1=0
        local e0 rc child first_rc='-'
        t0=$(vde_test_now)
        e0="${EPOCHREALTIME}"
        TMPDIR="${stmp}" HOME="${home}" zsh "${f}" >"${log}" 2>&1 </dev/null &
        child=$!
        trap 'kill -TERM "${child}" 2>/dev/null; exit 143' TERM INT
        wait "${child}"
        rc=$?
        t1=$(vde_test_now)
        _vde_scratch_verdict rc "${stmp}" "${home}" >>"${log}" 2>&1
        # A suite that leaked is not rerun (a clean rerun must not hide the leak), and a rerun never starts without its
        # own private TMPDIR: the suite then stays failed.
        local rstmp=''
        if (( rc != 0 && FLAKE_RERUN && ! _VDE_SCRATCH_LEAKED )) && mkdir -p "${rehome}" && rstmp="$(vde_suite_scratch_make)"; then
            first_rc="${rc}"
            r0=$(vde_test_now)
            TMPDIR="${rstmp}" HOME="${rehome}" zsh "${f}" >"${relog}" 2>&1 </dev/null &
            child=$!
            wait "${child}"
            rc=$?
            r1=$(( $(vde_test_now) - r0 ))
            _vde_scratch_verdict rc "${rstmp}" "${rehome}" >>"${relog}" 2>&1
        fi
        print -r -- "${rc} $(( t1 - t0 )) ${e0%.*} ${first_rc} ${r1} ${EPOCHSECONDS}" >"${meta}.part" && mv -f -- "${meta}.part" "${meta}"
    ) &!
    UNIT_PIDS[${name}]=$!
}

# _vde_report_parallel_suite <suite path> <exit code> <seconds> <start epoch> [<first exit code> <rerun seconds>]:
# prints one finished suite as an unbroken block (header, its captured output, the rerun's output when there was
# one, result line) and records its timing row, and one more for the rerun.
_vde_report_parallel_suite() {
    local f="$1" rc="$2" secs="$3" start="$4" first_rc="${5:--}" resecs="${6:-0}" name="${1:t}"
    local show_secs="${secs}"
    [[ "${first_rc}" == - ]] && first_rc=''
    print; _vde_say "${YELLOW}${BOLD}" "➤ Running: ${name} [$(strftime '%H:%M:%S' ${start})]"
    [[ -f "${UNIT_JOBS_DIR}/log.${name}" ]] && command cat -- "${UNIT_JOBS_DIR}/log.${name}"
    _vde_record_timing "${name}" "${secs}"
    if [[ -n "${first_rc}" ]]; then
        _vde_say "${YELLOW}" "↻ ${name} failed (exit code: ${first_rc}); rerunning once"
        [[ -f "${UNIT_JOBS_DIR}/log.${name}.rerun" ]] && command cat -- "${UNIT_JOBS_DIR}/log.${name}.rerun"
        _vde_record_timing "${name}[rerun]" "${resecs}"
        show_secs="${resecs}"
    fi
    _vde_note_result "${name}" "${rc}" "$(vde_test_fmt1 "${show_secs}")s" "${first_rc}"
}

# run_unit_pool <suite path>...: runs the suites TEST_JOBS at a time and reports each as it finishes. A worker that
# ends without writing its meta file is reported as a failed suite (exit code 255) with whatever it logged.
run_unit_pool() {
    local -a queue=( "$@" ) running=()
    local f name meta rc secs start first_rc resecs
    local -F p0 p1 sum=0
    local e0
    local -i total=${#queue}
    mkdir -p "${UNIT_JOBS_DIR}" || { echo "ERROR: cannot create ${UNIT_JOBS_DIR}" >&2; exit 1; }
    p0=$(vde_test_now)
    e0="${EPOCHREALTIME}"
    while (( ${#queue} || ${#running} )); do
        while (( ${#running} < TEST_JOBS && ${#queue} )); do
            f="${queue[1]}"
            queue=( "${queue[@]:1}" )
            if _vde_launch_suite "${f}"; then
                running+=( "${f}" )
            else
                _vde_report_parallel_suite "${f}" 255 0 "${EPOCHSECONDS}"
            fi
        done
        zselect -t 5
        for f in "${running[@]}"; do
            name="${f:t}"
            meta="${UNIT_JOBS_DIR}/meta.${name}"
            if [[ ! -f "${meta}" ]] && kill -0 "${UNIT_PIDS[${name}]}" 2>/dev/null; then
                continue
            fi
            if [[ -f "${meta}" ]]; then
                read -r rc secs start first_rc resecs _ <"${meta}"
            else
                rc=255 secs=0 start="${EPOCHSECONDS}" first_rc='-' resecs=0
            fi
            unset "UNIT_PIDS[${name}]"
            running=( "${(@)running:#${f}}" )
            (( sum += secs + ${resecs:-0} ))
            _vde_report_parallel_suite "${f}" "${rc}" "${secs}" "${start}" "${first_rc:--}" "${resecs:-0}"
        done
    done
    p1=$(vde_test_now)
    UNIT_PHASE_WALL="$(vde_test_fmt1 $(( p1 - p0 )))"
    _vde_container_creates "${e0}" "${EPOCHREALTIME}"
    print; print -r -- "Unit phase: ${total} suites, ${TEST_JOBS} at a time, $(vde_test_fmt1 $(( p1 - p0 )))s wall ($(vde_test_fmt1 "${sum}")s of suite time), containers created during the phase: ${VDE_CONTAINERS_RESULT}"
}

# =============================================================================
# SUITE TIMING + FINAL SUMMARY
# =============================================================================
# _vde_repeat_flake_gate: every suite that was FLAKY in this run is counted over this run (from memory) plus the
# previous FLAKE_WINDOW_RUNS - 1 runs of the history file (newest first, this run's own lines skipped). At
# FLAKE_FAIL_THRESHOLD flakes it fails the run, unless the suite is quarantined. Only VDE_TEST_HISTORY_FILE=off
# skips the check; a history that is missing, unreadable or unavailable (no git, a fixture copy) leaves just this
# run to count, so the check never silently passes a flake.
_vde_repeat_flake_gate() {
    local line name key esc r
    local -a lines prev known=() flaked=()
    local -i take=$(( FLAKE_WINDOW_RUNS * 400 )) got c jx
    (( ${#FLAKY_NAMES} )) || return 0
    [[ "${VDE_TEST_HISTORY_FILE:-}" == off ]] && return 0
    # This run is counted from memory, never from the file, so a history that could not be written cannot hide it:
    # the file supplies only the PREVIOUS runs, the FLAKE_WINDOW_RUNS - 1 newest run ids before this one (run ids
    # start with the UTC start time, so they sort in time order however the suites of two runs interleave). The
    # tail grows until it holds enough distinct runs or the whole file has been read, so the number of suites per
    # run is not assumed.
    if [[ -n "${HISTORY_FILE}" && -r "${HISTORY_FILE}" ]]; then
        while true; do
            known=(); flaked=()
            lines=( "${(@f)$(tail -n ${take} -- "${HISTORY_FILE}" 2>/dev/null)}" )
            got=${#lines}
            for line in "${lines[@]}"; do
                [[ "${line}" =~ '"run":"([^"]*)".*"suite":"(([^"\\]|\\.)*)".*"result":"([a-z]+)"' ]] || continue
                [[ "${match[1]}" == "${HISTORY_RUN_ID}" ]] && continue
                known+=( "${match[1]}" )
                [[ "${match[4]}" == flaky ]] && flaked+=( "${match[1]}|${match[2]}" )
            done
            known=( ${(Ou)known} )
            (( ${#known} >= FLAKE_WINDOW_RUNS - 1 || got < take )) && break
            take=$(( take * 4 ))
        done
        prev=( ${known[1,FLAKE_WINDOW_RUNS - 1]} )
    fi
    for name in "${FLAKY_NAMES[@]}"; do
        _vde_json_escape "${name}"
        esc="${REPLY}"
        c=1
        for r in "${prev[@]}"; do
            key="${r}|${esc}"
            (( ${flaked[(Ie)${key}]} )) && c+=1
        done
        (( c >= FLAKE_FAIL_THRESHOLD )) || continue
        if (( ${+QUARANTINE[${name}]} )); then
            _vde_say "${YELLOW}" "⚠ ${name} is a repeat flaker (${c} of the last $(( ${#prev} + 1 )) runs) but is quarantined: ${QUARANTINE[${name}]}"
        else
            _vde_say "${RED}" "✗ ${name} is a repeat flaker: FLAKY in ${c} of the last $(( ${#prev} + 1 )) runs (threshold ${FLAKE_FAIL_THRESHOLD}). Fix it, or quarantine it in tests/flaky-quarantine.txt with an owner, an issue and an expiry date."
            ((TOTAL_FAILED++))
            FAILED_TESTS+=("${name} [REPEAT FLAKE: ${c} of the last $(( ${#prev} + 1 )) runs]")
            REPEAT_FLAKERS+=("${name}")
            # The suite keeps ONE testcase: its flaky row becomes the failure (a row of its own only if it has none).
            jx=${JUNIT_NAME[(Ie)${name}]}
            if (( jx )); then
                JUNIT_KIND[jx]=failure
                JUNIT_MSG[jx]="repeat flake: FLAKY in ${c} of the last $(( ${#prev} + 1 )) runs (threshold ${FLAKE_FAIL_THRESHOLD})"
            else
                _vde_junit_add "${name}" fail 0 failure "repeat flake: FLAKY in ${c} of the last $(( ${#prev} + 1 )) runs (threshold ${FLAKE_FAIL_THRESHOLD})"
            fi
        fi
    done
}

# _vde_budget_gate: a unit suite over UNIT_SUITE_BUDGET_SECONDS fails the run unless tests/unit-budget-exceptions.txt
# justifies it (Signet #779, TS-10 step 1). The judging is bin/vde-test-budget.zsh, which tests/unit/test-budget.test.zsh
# pins; a root without the tool (the stub roots of the runner suites) has no budget to enforce. The list on the base branch
# (VDE_BUDGET_BASE_REF, default origin/develop) is read with git show so a raised cap is an error (caps only go down); a base
# ref that does not resolve is said aloud ("ratchet not checked"), never skipped silently.
_vde_budget_gate() {
    local tool="${VDE_ROOT_DIR}/bin/vde-test-budget.zsh" tf="" bf="" out row ref="${VDE_BUDGET_BASE_REF:-origin/develop}" why=""
    local -a args
    [[ -f "${tool}" ]] || return 0
    (( ${#TIMING_ROWS} )) || return 0
    tf="$(mktemp "${TMPDIR:-/tmp}/vde-budget.XXXXXX")" || { _vde_budget_fail "cannot make a scratch file"; return 0; }
    for row in "${TIMING_ROWS[@]}"; do
        print -r -- "${row%%|*} ${row##*|} ${${row#*|}%%|*}" >> "${tf}" || { _vde_budget_fail "cannot write the timing rows"; rm -f -- "${tf}"; return 0; }
    done
    args=( --timing "${tf}" --root "${VDE_ROOT_DIR}" )
    if git -C "${VDE_ROOT_DIR}" rev-parse --verify -q "${ref}^{commit}" >/dev/null 2>&1; then
        bf="$(mktemp "${TMPDIR:-/tmp}/vde-budget-base.XXXXXX")" || { _vde_budget_fail "cannot make a scratch file"; rm -f -- "${tf}"; return 0; }
        if git -C "${VDE_ROOT_DIR}" show "${ref}:tests/unit-budget-exceptions.txt" > "${bf}" 2>/dev/null; then
            args+=( --base "${bf}" )
        else
            why="no list at ${ref} (every entry is new)"
        fi
    else
        why="the base ref ${ref} does not resolve"
    fi
    [[ -z "${why}" ]] || _vde_say "${YELLOW}" "⚠ budget: ratchet not checked: ${why}"
    if out="$(zsh "${tool}" "${args[@]}" 2>&1)"; then
        _vde_say "${GREEN}" "✓ ${out}"
    else
        print -r -- "${out}"
        _vde_budget_fail "${out}"
    fi
    rm -f -- "${tf}" ${bf:+"${bf}"}
}

# --- Run-level leftover check (Signet #978, layer 2) --------------------------------------------------------
# The per-suite check sees only a suite's own TMPDIR. This one compares what a test run could leave under /tmp (pid-named test
# home folders, lock queues, ssh-agents on a socket in such a folder; lib/vde-test-env) before the suites ran and after. A
# leftover fails the run and is named; it is also removed or stopped (clean as you go). A thing a running process still owns
# (another run) is not a leftover.
typeset -g LEFTOVER_SNAPSHOT_BEFORE=""
typeset -gi LEFTOVER_CHECK_BROKEN=0
# The windows of the suites run_test_file ran (the serial suites and the integration suite), one "<suite><TAB><first><TAB><last>".
typeset -ga SERIAL_SUITE_TIMES=()

# _vde_suite_times: one line per unit suite that ran, "<suite> <first second> <last second>", read from the suites' meta files.
_vde_suite_times() {
    setopt local_options null_glob
    local meta name rc secs start first_rc resecs ended
    for meta in "${UNIT_JOBS_DIR}"/meta.*; do
        [[ "${meta}" == *.part ]] && continue
        name="${${meta:t}#meta.}"
        read -r rc secs start first_rc resecs ended <"${meta}" || continue
        print -r -- "${name}"$'\t'"${start}"$'\t'"${ended:-$(( int(start + secs + ${resecs:-0}) ))}"
    done
    (( ${#SERIAL_SUITE_TIMES} )) && print -rl -- "${SERIAL_SUITE_TIMES[@]}"
    return 0
}

# _vde_describe_leftovers <leftover lines>: each line, then the unit suites that were running when it came to be. Several suites
# run at a time, so the answer is the suites that could have left it, not one certain name.
_vde_describe_leftovers() {
    local line birth suspects times="$(_vde_suite_times)"
    for line in "${(@f)1}"; do
        print -r -- "    ${line}"
        if birth="$(vde_leftover_birth "${line}")"; then
            suspects="$(vde_leftover_suspects "${birth}" "${times}")"
            print -r -- "        made while these suites ran: ${suspects:-none (another run, or a step that is not a unit suite)}"
        else
            print -r -- "        (the time it was made could not be read: see the message above)"
        fi
    done
}

_vde_leftover_gate() {
    local after leftovers described
    if (( LEFTOVER_CHECK_BROKEN )) || ! after="$(vde_leftover_snapshot)"; then
        # A check that could not run is not a pass: the run fails, as it does for the time budget.
        _vde_say "${RED}" "✗ [RUN-LEAK] the leftover check could not run: the processes could not be listed (see the message above)"
        ((TOTAL_FAILED++))
        FAILED_TESTS+=("run leak: the leftover check could not run")
        _vde_junit_add "run leak" fail 0 failure "the leftover check could not run"
        return 0
    fi
    leftovers="$(vde_leftovers "${LEFTOVER_SNAPSHOT_BEFORE}" "${after}")" && return 0
    _vde_say "${RED}" "✗ [RUN-LEAK] the run left behind, outside its scratch folders:"
    described="$(_vde_describe_leftovers "${leftovers}")"
    print -r -- "${described}"
    vde_leftovers_clear "${leftovers}"
    ((TOTAL_FAILED++))
    FAILED_TESTS+=("run leak: ${#${(@f)leftovers}} leftover(s) outside the suites' scratch folders")
    _vde_junit_add "run leak" fail 0 failure "${described[1,500]}"
}

# _vde_budget_fail MESSAGE: the run fails; the failure is also a JUnit case so the CI summary cannot say PASS
_vde_budget_fail() {
    _vde_say "${RED}" "✗ unit suite time budget: ${1[1,200]}"
    ((TOTAL_FAILED++))
    FAILED_TESTS+=("unit suite time budget")
    _vde_junit_add "unit suite time budget" fail 0 failure "${1[1,500]}"
}

main() {

    # Determine VDE root directory
    VDE_ROOT_DIR="$(cd "$(dirname "${_VDE_RUNNER_SELF}")/.." && pwd)"
    export VDE_ROOT_DIR

    # The suites run against their own scratch Projects base, never the caller's.
    source "${VDE_ROOT_DIR}/lib/vde-test-env" || { echo "ERROR: cannot load lib/vde-test-env" >&2; exit 1; }
    zmodload zsh/zselect

    # --- Parallel unit suites (Signet #774, step 2) -----------------------------------------------
    # The unit suites run VDE_TEST_JOBS at a time. 4 is the highest value that was measured (all suites, 145 s
    # against 456 s serial, no failures), so it is the cap, the way Rule K caps running Spokes at 3. It equals
    # TEST_PARALLEL_JOBS in tests/test-policy.conf; tests/unit/testing-policy-wiring.test.zsh pins that.
    typeset -ri VDE_MAX_TEST_JOBS=4
    typeset -i TEST_JOBS=1

    # --- Flake control (Signet #779, step A) ------------------------------------------------------
    # A suite that fails is rerun once. A pass on the rerun is reported FLAKY (never as a plain pass, listed in the
    # summary with its first exit code) and the run still passes, with a loud warning; a failure on the rerun is a real
    # failure. The default equals FLAKE_RERUN_ON_FAIL in tests/test-policy.conf (pinned by
    # tests/unit/testing-policy-wiring.test.zsh); VDE_FLAKE_RERUN=0 turns the rerun off for debugging, =1 turns it on.
    # The Proof of Life is not part of this runner and is never rerun, never quarantined, never reported FLAKY.
    typeset -ri VDE_FLAKE_RERUN_DEFAULT=1
    typeset -i FLAKE_RERUN=${VDE_FLAKE_RERUN_DEFAULT}
    if [[ -n "${VDE_FLAKE_RERUN:-}" ]]; then
        if [[ "${VDE_FLAKE_RERUN}" == (0|1) ]]; then
            FLAKE_RERUN=${VDE_FLAKE_RERUN}
        else
            print -u2 -r -- "ERROR: VDE_FLAKE_RERUN must be 0 or 1, not '${VDE_FLAKE_RERUN}'"
            exit 2
        fi
    fi
    # One line per suite that failed and then passed: "<suite> (first run: exit code N)".
    typeset -a FLAKY_TESTS=()
    # The suite names of FLAKY_TESTS, for the repeat-flake check below.
    typeset -a FLAKY_NAMES=()

    # --- Repeat flakes and the quarantine (Signet #779, step C) -----------------------------------
    # A suite that is FLAKY in this run and was FLAKY in FLAKE_FAIL_THRESHOLD or more of the last FLAKE_WINDOW_RUNS runs
    # (this run counted from memory, the others from the history file) fails the run, until it is fixed (a run in
    # which it does not flake is not judged) or quarantined. The defaults equal FLAKE_WINDOW_RUNS and
    # FLAKE_FAIL_THRESHOLD in tests/test-policy.conf (pinned by tests/unit/testing-policy-wiring.test.zsh);
    # VDE_FLAKE_WINDOW_RUNS and VDE_FLAKE_FAIL_THRESHOLD override them with a whole number from 1 to 9999, and the
    # threshold may not exceed the window (such a pair could never fail). Only VDE_TEST_HISTORY_FILE=off skips the
    # check; a missing or unavailable history (no git, a fixture copy) leaves just this run to count.
    # tests/flaky-quarantine.txt lists "<suite> <owner> <#issue> <expiry YYYY-MM-DD> <reason>" per line. A quarantined
    # suite still runs and reports; its failure is shown as QUARANTINED and does not fail the run. An entry with a
    # missing field, a malformed issue or date, an expiry date in the past (UTC), or a suite that does not exist is an
    # error before anything runs. Only unit suites can be named, so the Proof of Life can never be quarantined.
    typeset -ri VDE_FLAKE_WINDOW_RUNS_DEFAULT=20
    typeset -ri VDE_FLAKE_FAIL_THRESHOLD_DEFAULT=3
    typeset -i FLAKE_WINDOW_RUNS=${VDE_FLAKE_WINDOW_RUNS_DEFAULT}
    typeset -i FLAKE_FAIL_THRESHOLD=${VDE_FLAKE_FAIL_THRESHOLD_DEFAULT}
    typeset _flake_var
    for _flake_var in VDE_FLAKE_WINDOW_RUNS VDE_FLAKE_FAIL_THRESHOLD; do
        [[ -n "${(P)_flake_var:-}" ]] || continue
        if [[ "${(P)_flake_var}" == <-> ]] && (( 10#${(P)_flake_var} >= 1 && ${#${(P)_flake_var}} <= 4 )); then
            typeset -i "${_flake_var#VDE_}=10#${(P)_flake_var}"
        else
            print -u2 -r -- "ERROR: ${_flake_var} must be a whole number from 1 to 9999, not '${(P)_flake_var}'"
            exit 2
        fi
    done
    unset _flake_var
    if (( FLAKE_FAIL_THRESHOLD > FLAKE_WINDOW_RUNS )); then
        print -u2 -r -- "ERROR: the flake threshold (${FLAKE_FAIL_THRESHOLD}) must not exceed the flake window (${FLAKE_WINDOW_RUNS} runs): such a pair could never fail"
        exit 2
    fi
    typeset QUARANTINE_FILE="${VDE_ROOT_DIR}/tests/flaky-quarantine.txt"
    # suite -> "<owner> <#issue> <expiry> <reason...>"
    typeset -A QUARANTINE=()
    # 1 only while the unit suites run: a quarantine entry names a unit suite, never the integration suite.
    typeset -i QUARANTINE_ACTIVE=0
    # Quarantined suites that failed, and suites the repeat-flake check failed, for the summary.
    typeset -a QUARANTINED_FAILS=() REPEAT_FLAKERS=()

    # --- Run history (Signet #779, step B) --------------------------------------------------------
    # Every run appends one JSON line per suite, the moment the suite is reported, to an append-only local file in the
    # git common directory (never tracked, never pushed): schema version, run id, UTC time, tree, dirty flag, suite,
    # seconds (all runs of the suite, a dot decimal in any locale), containers created ("n/a" and "256+" are strings),
    # result (pass, fail or flaky) and the flaky flag. One line per write keeps a killed run's earlier lines intact.
    # VDE_TEST_HISTORY_FILE names another file, or "off" for none. By default the history is kept only when this runner
    # is the one of the repository it sits in, so a fixture copy of the runner never writes into the real history.
    zmodload zsh/datetime
    typeset HISTORY_FILE='' HISTORY_RUN_ID='' HISTORY_TREE='' HISTORY_DIRTY=false
    typeset -i HISTORY_WARNED=0
    typeset -F HIST_SECS=0
    typeset HIST_CONTAINERS=''



    _vde_history_init

    # --- JUnit XML results (Signet #784, step 1) --------------------------------------------------
    # VDE_TEST_JUNIT_FILE=<path> makes the run write one JUnit XML file: a testsuite named vde-sovereign with one testcase
    # per reported suite (the audit, each unit suite, the integration suite). A failure is a <failure>, a pass on the
    # rerun a <flakyFailure> (counted as passed), a quarantined failure or an excluded suite a <skipped> with its reason.
    # Times are dot decimals in any locale. The rows come from _vde_history_note, the one place every result passes
    # through, so the file and the run history can never disagree. The file is written in one step (temp file, then mv).
    typeset -a JUNIT_KIND=() JUNIT_SECS=() JUNIT_NAME=() JUNIT_MSG=() JUNIT_CLASS=()
    typeset JUNIT_QUARANTINE_MSG=''
    typeset JUNIT_PHASE=audit
    typeset UNIT_PHASE_WALL=''



    # Running workers: suite file name -> pid. A finished worker is removed, so a reused pid is never signalled.
    typeset -A UNIT_PIDS=()

    # Defined before the scratch base is entered: the library installs its own handlers only when none exist, and an
    # interrupted run must stop its workers before the base they use is removed.
    TRAPINT() { emulate -L zsh; _vde_kill_workers; vde_test_env_leave; exit 130 }
    TRAPTERM() { emulate -L zsh; _vde_kill_workers; vde_test_env_leave; exit 143 }

    vde_test_env_enter || { echo "ERROR: cannot create a scratch Projects base" >&2; exit 1; }

    # Colors for high-fidelity output
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    BOLD='\033[1m'
    RESET='\033[0m'


    _vde_reap_stale_scratch
    LEFTOVER_SNAPSHOT_BEFORE="$(vde_leftover_snapshot)" || LEFTOVER_CHECK_BROKEN=1

    # --- Unit suite discovery (Signet #630) -------------------------------------------------------
    typeset EXCLUSIONS_FILE="${VDE_ROOT_DIR}/tests/ci-unit-exclusions.txt"
    typeset SERIAL_FILE="${VDE_ROOT_DIR}/tests/serial-unit-suites.txt"
    typeset -a UNIT_TESTS=()
    typeset -A UNIT_EXCLUDED=()
    typeset -A UNIT_SERIAL=()
    typeset -A SUITE_LIST_RESULT=()




    if [[ "${1:-}" == --list ]]; then
        discover_unit_tests || exit 1
        _vde_load_quarantine || exit 1
        for f in "${UNIT_TESTS[@]}"; do print -r -- "run  ${f:t}"; done
        for name in ${(ko)UNIT_EXCLUDED}; do print -r -- "skip ${name} :: ${UNIT_EXCLUDED[$name]}"; done
        exit 0
    fi

    # VDE_TEST_JUNIT_FILE is checked before anything else runs (before the job count, the suite lists and every suite): it
    # is made absolute (so a directory whose name starts with "-" is never read as an option), it may not be a directory or
    # the same file as VDE_TEST_TIMING_FILE, its directory must take a file, and a file left by an earlier run is removed,
    # checked. Any failure exits 2 with nothing run, so a caller can never read a stale file as this run's result. Only a
    # run that reaches the audit-failure exit or the end writes a new one.
    if [[ -n "${VDE_TEST_JUNIT_FILE:-}" ]]; then
        typeset junit_orig="${VDE_TEST_JUNIT_FILE}" junit_probe=''
        VDE_TEST_JUNIT_FILE="${VDE_TEST_JUNIT_FILE:A}"
        if [[ -n "${VDE_TEST_TIMING_FILE:-}" && "${VDE_TEST_TIMING_FILE:A}" == "${VDE_TEST_JUNIT_FILE}" ]]; then
            print -u2 -r -- "ERROR: VDE_TEST_JUNIT_FILE and VDE_TEST_TIMING_FILE name the same file: ${junit_orig}"
            exit 2
        fi
        if [[ -d "${VDE_TEST_JUNIT_FILE}" ]] || ! junit_probe="$(mktemp "${VDE_TEST_JUNIT_FILE:h}/.vde-junit-probe.XXXXXX" 2>/dev/null)"; then
            print -u2 -r -- "ERROR: VDE_TEST_JUNIT_FILE is not writable: ${junit_orig}"
            exit 2
        fi
        rm -f -- "${junit_probe}"
        if [[ -e "${VDE_TEST_JUNIT_FILE}" || -L "${VDE_TEST_JUNIT_FILE}" ]] && ! rm -f -- "${VDE_TEST_JUNIT_FILE}" 2>/dev/null; then
            print -u2 -r -- "ERROR: VDE_TEST_JUNIT_FILE cannot be replaced: ${junit_orig}"
            exit 2
        fi
    fi
    _vde_resolve_jobs

    # --- Timing (Signet #774): every run is timed, always ----------------------------------------
    # Each suite is announced with a wall-clock time and reports its duration; a SUITE TIMING table
    # (slowest first) is printed before the summary. The "containers" column is the number of
    # containers CREATED while the suite ran, read from `docker events` for the suite's time window
    # (it is "n/a" when docker is missing or the query fails, and never changes the exit code).
    # VDE_TEST_TIMING_FILE, when set, also receives one "<seconds> <containers> <suite>" line per row.
    zmodload zsh/datetime
    # Durations come from vde_test_now (lib/vde-test-env): monotonic where /proc/uptime exists, a wall-clock fallback
    # otherwise. EPOCHREALTIME is kept only for the wall-clock time of day and for the docker events window, and is
    # never subtracted.
    typeset -a TIMING_ROWS=()
    typeset -a TIMING_SORTED=()
    typeset -F TIMING_TOTAL=0
    # Set once the events query has timed out or failed: no later query is made in this run (F2).
    typeset -i DOCKER_EVENTS_BROKEN=0
    # The containers column of the last _vde_container_creates call. A global, because a command substitution
    # would run the call in a subshell and lose DOCKER_EVENTS_BROKEN.
    typeset VDE_CONTAINERS_RESULT=''






    # VDE_TEST_TIMING_FILE must be writable before anything runs (F4): a path that cannot take a file exits 2.
    if [[ -n "${VDE_TEST_TIMING_FILE:-}" ]]; then
        typeset timing_probe=''
        if ! timing_probe="$(mktemp "${VDE_TEST_TIMING_FILE:h}/.vde-timing-probe.XXXXXX" 2>/dev/null)"; then
            print -u2 -r -- "ERROR: VDE_TEST_TIMING_FILE is not writable: ${VDE_TEST_TIMING_FILE}"
            exit 2
        fi
        rm -f -- "${timing_probe}"
    fi

    # Mandatory Sovereign Audit (Rule A)
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  VDE SOVEREIGN AUDIT (Rule A)"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    typeset -F AUDIT_T0=$(vde_test_now)
    typeset AUDIT_E0="${EPOCHREALTIME}"
    typeset -i audit_rc=0
    "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" || audit_rc=$?
    typeset -F AUDIT_T1=$(vde_test_now)
    _vde_record_timing "sovereign-audit" $(( AUDIT_T1 - AUDIT_T0 )) "${AUDIT_E0}" "${EPOCHREALTIME}"
    if (( audit_rc == 0 )); then _vde_history_note "sovereign-audit" pass; else _vde_history_note "sovereign-audit" fail; fi
    if (( audit_rc != 0 )); then
        _vde_print_timing
        _vde_write_timing_file
        _vde_write_junit_file
        exit "${audit_rc}"
    fi

    # Initialize test counters
    TOTAL_PASSED=0
    TOTAL_FAILED=0
    FAILED_TESTS=()


    # _vde_scratch_verdict <exit code variable> <suite TMPDIR> [<extra path>...]: the per-suite scratch and process check
    # (Signet #843). Prints the leftovers, if any, stops and removes them, and turns a passing exit code into 70 so a suite
    # that leaves something behind FAILS; a failing exit code stays as it is.
    typeset -gi VDE_SCRATCH_LEAK_RC=70
    # Set by _vde_scratch_verdict: 1 when the last check found a leftover. A suite that leaked is never rerun.
    typeset -gi _VDE_SCRATCH_LEAKED=0


    # --- The parallel pool (Signet #774, step 2) --------------------------------------------------
    typeset UNIT_JOBS_DIR=''




    # =============================================================================
    # PHASE 1: Unit Tests
    # =============================================================================
    print; _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  PHASE 1: Unit Tests"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    JUNIT_PHASE=unit
    QUARANTINE_ACTIVE=1

    # Ensure test-tmp directory exists
    mkdir -p "${VDE_ROOT_DIR}/.test-tmp"

    discover_unit_tests || exit 1
    _vde_load_quarantine || exit 1
    for name in ${(ko)UNIT_EXCLUDED}; do
        _vde_say "${YELLOW}" "⚠ Excluded from CI: ${name} :: ${UNIT_EXCLUDED[$name]}"
    done

    # With one job everything runs in discovery order, exactly as before. With more, the suites not listed in
    # tests/serial-unit-suites.txt run in the pool, and the listed ones run alone afterwards, in discovery order.
    typeset -a PARALLEL_TESTS=() SERIAL_TESTS=()
    if (( TEST_JOBS == 1 )); then
        SERIAL_TESTS=( "${UNIT_TESTS[@]}" )
    else
        for test in "${UNIT_TESTS[@]}"; do
            if (( ${+UNIT_SERIAL[${test:t}]} )); then
                SERIAL_TESTS+=( "${test}" )
            else
                PARALLEL_TESTS+=( "${test}" )
            fi
        done
    fi

    if (( ${#PARALLEL_TESTS} )); then
        UNIT_JOBS_DIR="$(vde_test_env_dir)/jobs"
        _vde_say "${YELLOW}" "Running ${#PARALLEL_TESTS} unit suites, ${TEST_JOBS} at a time; ${#SERIAL_TESTS} serial suites follow."
        run_unit_pool "${PARALLEL_TESTS[@]}"
    fi

    for test in "${SERIAL_TESTS[@]}"; do
        if [[ -f "${test}" ]]; then
            run_test_file "${test}"
        else
            _vde_say "${RED}" "⚠ Missing test file: ${test}"
            ((TOTAL_FAILED++))
            FAILED_TESTS+=("$(basename ${test}) [MISSING]")
            _vde_history_note "${test:t}[MISSING]" fail
        fi
    done

    # =============================================================================
    # PHASE 2: Integration Tests (Sovereign-Safe)
    # =============================================================================
    print; _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  PHASE 2: Integration Tests (Sovereign-Safe)"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    JUNIT_PHASE=integration
    QUARANTINE_ACTIVE=0

    # Only run integration tests that don't call docker run/start
    INTEGRATION_TESTS=(
        "${VDE_ROOT_DIR}/tests/integration/vm-lifecycle-integration.test.zsh"
    )

    # Set environment variable to signal we are in CI mode (skip container starts)
    export VDE_CI_MODE=1

    for test in "${INTEGRATION_TESTS[@]}"; do
        if [[ -f "${test}" ]]; then
            run_test_file "${test}"
        fi
    done

    # =============================================================================
    # PHASE 3: BDD Feature Verification (Metadata Only)
    # =============================================================================
    print; _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  PHASE 3: BDD Feature Verification (Metadata)"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    JUNIT_PHASE=bdd
    # Verify all feature files follow the standard
    typeset -F BDD_T0=$(vde_test_now)
    if command -v grep &>/dev/null; then
        MISSING_TAGS=$(grep -L "@" tests/features/core-infrastructure/*.feature)
        if [[ -n "${MISSING_TAGS}" ]]; then
            _vde_say "${RED}" "✗ The following features are missing tags:"
            print -r -- "${MISSING_TAGS}"
            ((TOTAL_FAILED++))
            FAILED_TESTS+=("BDD-Metadata")
            HIST_SECS=$(( $(vde_test_now) - BDD_T0 ))
            _vde_history_note "BDD-Metadata" fail
        else
            _vde_say "${GREEN}" "✓ All core features are properly tagged."
            ((TOTAL_PASSED++))
            HIST_SECS=$(( $(vde_test_now) - BDD_T0 ))
            _vde_history_note "BDD-Metadata" pass
        fi
    fi

    _vde_repeat_flake_gate

    _vde_leftover_gate

    _vde_budget_gate

    _vde_print_timing
    typeset -i timing_rc=0
    _vde_write_timing_file || timing_rc=1
    _vde_write_junit_file || timing_rc=1

    print; _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    _vde_say "${BLUE}${BOLD}" "  VDE TEST SUMMARY"
    _vde_say "${BLUE}${BOLD}" "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    if (( ${#QUARANTINED_FAILS} )); then
        _vde_say "${YELLOW}${BOLD}" "WARNING: ${#QUARANTINED_FAILS} QUARANTINED suite(s) failed and are not failing the run. Each entry expires; fix the suite."
        for flaky in "${QUARANTINED_FAILS[@]}"; do _vde_say "${YELLOW}" "  QUARANTINED: ${flaky}"; done
    fi
    if (( ${#FLAKY_TESTS} )); then
        _vde_say "${YELLOW}${BOLD}" "WARNING: ${#FLAKY_TESTS} FLAKY suite(s): each failed, then passed on the rerun. A flaky test is a defect: fix it (docs/development/testing.md, Flake policy)."
        for flaky in "${FLAKY_TESTS[@]}"; do _vde_say "${YELLOW}" "  FLAKY: ${flaky}"; done
    fi

    if [[ ${TOTAL_FAILED} -eq 0 && ${timing_rc} -eq 0 ]]; then
        _vde_say "${GREEN}${BOLD}" "PASS: ${TOTAL_PASSED} test suites completed successfully."
        print; _vde_say "${GREEN}" "The Sovereign Baseline is intact."
        exit 0
    else
        (( timing_rc )) && _vde_say "${RED}${BOLD}" "FAIL: a VDE_TEST_TIMING_FILE or VDE_TEST_JUNIT_FILE could not be written (see above)."
        _vde_say "${RED}${BOLD}" "FAIL: ${TOTAL_FAILED} test suites failed."
        _vde_say "${YELLOW}" "Passed: ${TOTAL_PASSED}"
        print; _vde_say "${RED}" "Failed Suites:"
        # ZSH-native shibboleth: Newline joining
        print -rl -- "${FAILED_TESTS[@]}"
        exit 1
    fi

}

main "$@"
