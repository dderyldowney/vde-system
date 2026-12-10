#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-budget.zsh - enforce the unit suite time budget (Signet #779, TS-10 step 1)
#
#   bin/vde-test-budget.zsh [--timing FILE] [--exceptions FILE] [--budget SECONDS] [--root DIR] [--base FILE] [--today YYYY-MM-DD]
#
# Reads the timing file of tests/run-sovereign-tests.zsh (VDE_TEST_TIMING_FILE: "<seconds> <containers> <suite>" per
# line; a rerun is another line named "<suite>[rerun]") and judges every unit suite (a name that exists under
# <root>/tests/unit) against the budget: --budget, else VDE_UNIT_SUITE_BUDGET_SECONDS, else 150. The default mirrors
# UNIT_SUITE_BUDGET_SECONDS of tests/test-policy.conf (the tooling does not read that file; tests/unit/testing-policy-wiring.test.zsh
# fails if they drift). The attempts of a suite (the run and its rerun) are summed. A suite over the budget fails the run
# unless <root>/tests/unit-budget-exceptions.txt lists it, one entry per line:
#     <suite file name> <cap seconds> <owner> <#issue> <expiry YYYY-MM-DD> <reason>
# A listed suite may exceed the budget but never its own cap. The list cannot rot silently: a malformed entry, a suite
# that does not exist, a duplicate, an expired entry (UTC), a cap that is not above the budget and a list that exists but
# cannot be read are errors. Caps only go down: with --base FILE (the list on the base branch) an entry whose cap is
# higher than its cap in the base is an error, and a --base that cannot be read is an error; an entry new to the list is not.
#
# Closing the list: a line "# closed-to-new-entries-after: YYYY-MM-DD" in the list ON THE BASE BRANCH closes it. With --base, once
# today (UTC) is after that date an entry that is not in the base list is an error, so a new slow suite is fixed, not listed.
# The line cannot be bypassed from the same pull request: the base's copy decides. In the head list it may not be removed, may not
# move later and may appear once; reopening a list is its own pull request that changes only that line.
#
# Exit 0: every unit suite is within the budget or justified. Exit 1: at least one error, each printed as
# "BUDGET-ERROR: ..." on stdout. Exit 2: a usage error. Nothing is written.
#===============================================================================
setopt NO_UNSET PIPE_FAIL
zmodload zsh/datetime

typeset -g ROOT="${0:A:h:h}" TIMING="${VDE_TEST_TIMING_FILE:-}" EXCEPTIONS="" BUDGET="" BASE="" TODAY=""
typeset -ga ERRORS=()
typeset -gA CAP=() BASECAP=() BASESEEN=() TOTAL=()
typeset -g BASE_CLOSED="" HEAD_CLOSED=""
typeset -ga ORDER=()

_usage() {
    print -u2 -r -- "usage: vde-test-budget.zsh [--timing FILE] [--exceptions FILE] [--budget N] [--root DIR] [--base FILE] [--today DATE]"
}

# _is_real_date D: D is a YYYY-MM-DD date that exists (the round trip through the calendar returns the same text)
_is_real_date() {
    local d="$1" epoch
    [[ "${d}" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ]] || return 1
    epoch="$(TZ=UTC strftime -r '%Y-%m-%d' "${d}" 2>/dev/null)" || return 1
    [[ "$(TZ=UTC strftime '%Y-%m-%d' "${epoch}")" == "${d}" ]]
}

# _closing_date LINE: sets REPLY to the date of a "# closed-to-new-entries-after: DATE" line, or to "" when LINE is not one;
# returns 2 for such a line whose date is not a real YYYY-MM-DD date
_closing_date() {
    REPLY=""
    [[ "$1" =~ '^[[:space:]]*#[[:space:]]*closed-to-new-entries-after:[[:space:]]*(.*[^[:space:]])?[[:space:]]*$' ]] || return 0
    _is_real_date "${match[1]:-}" || return 2
    REPLY="${match[1]}"
}

# _load_base FILE: the caps of the base list (entries it cannot judge are ignored); an unreadable or missing base is an error
_load_base() {
    local file="$1" raw
    local -a w
    if [[ ! -r "${file}" || ! -f "${file}" ]]; then ERRORS+=("${file:t}: cannot read the base list ${file}"); return 1; fi
    for raw in "${(@f)$(<"${file}")}"; do
        _closing_date "${raw}"; [[ -n "${REPLY}" ]] && BASE_CLOSED="${REPLY}"
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        BASESEEN[${w[1]}]=1
        [[ "${w[2]:-}" == <-> ]] && BASECAP[${w[1]}]="$(( 10#${w[2]} ))"
    done
}

# _load_list FILE: validates the entries of FILE and stores the cap of each valid entry in CAP; every problem is an error
_load_list() {
    local file="$1" raw name capn issue expiry body
    local -i rc
    local -a w
    [[ -e "${file}" ]] || return 0
    if [[ ! -r "${file}" || ! -f "${file}" ]]; then ERRORS+=("${file:t}: cannot read ${file}"); return 1; fi
    body="$(<"${file}")"
    for raw in "${(@f)body}"; do
        _closing_date "${raw}"; rc=$?
        if (( rc == 2 )); then ERRORS+=("${file:t}: the closing date must be a real YYYY-MM-DD date (${raw})"); continue; fi
        if [[ -n "${REPLY}" ]]; then
            if [[ -n "${HEAD_CLOSED}" ]]; then ERRORS+=("${file:t}: closed-to-new-entries-after appears twice"); else HEAD_CLOSED="${REPLY}"; fi
            continue
        fi
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        name="${w[1]:-}"; capn="${w[2]:-}"; issue="${w[4]:-}"; expiry="${w[5]:-}"
        if (( ${#w} < 6 )); then ERRORS+=("${name:-?}: an entry needs <suite> <cap seconds> <owner> <#issue> <expiry YYYY-MM-DD> <reason>"); continue; fi
        if [[ "${name}" == */* || "${name}" != *.test.zsh ]]; then ERRORS+=("${name}: the name must be a *.test.zsh file name without a path"); continue; fi
        if [[ ! -f "${ROOT}/tests/unit/${name}" ]]; then ERRORS+=("${name}: no such suite under tests/unit (stale entry: delete it)"); continue; fi
        if (( ${+CAP[${name}]} )); then ERRORS+=("${name}: duplicate entry"); continue; fi
        if [[ "${capn}" != <-> ]]; then ERRORS+=("${name}: the cap must be a whole number of seconds (got '${capn}')"); continue; fi
        capn="$(( 10#${capn} ))"
        if [[ "${issue}" != '#'<-> ]]; then ERRORS+=("${name}: the issue must be written #<number> (got '${issue}')"); continue; fi
        if ! _is_real_date "${expiry}"; then ERRORS+=("${name}: the expiry date must be a real YYYY-MM-DD date (got '${expiry}')"); continue; fi
        if [[ "${expiry}" < "${TODAY}" ]]; then ERRORS+=("${name}: the entry expired on ${expiry} (today is ${TODAY} UTC): fix the suite or renew the entry"); continue; fi
        if (( capn <= BUDGET )); then ERRORS+=("${name}: the cap ${capn} is not above the budget ${BUDGET}: it justifies nothing, delete the entry"); continue; fi
        if (( ${+BASECAP[${name}]} )) && (( capn > BASECAP[${name}] )); then
            ERRORS+=("${name}: the cap was raised from ${BASECAP[${name}]} to ${capn}; caps only go down")
            continue
        fi
        if [[ -n "${BASE_CLOSED}" && "${TODAY}" > "${BASE_CLOSED}" ]] && (( ! ${+BASESEEN[${name}]} )); then
            ERRORS+=("${name}: a new entry after the list closed on ${BASE_CLOSED} (closed-to-new-entries-after): fix the suite; reopening the list is its own pull request")
            continue
        fi
        CAP[${name}]="${capn}"
    done
}

# _judge_closing: the closing line of the base list may not be removed or moved later (checked only with --base)
_judge_closing() {
    [[ -n "${BASE_CLOSED}" ]] || return 0
    if [[ -z "${HEAD_CLOSED}" ]]; then
        ERRORS+=("${EXCEPTIONS:t}: the closed-to-new-entries-after line was removed (the base list closed on ${BASE_CLOSED}); reopening the list is its own pull request")
    elif [[ "${HEAD_CLOSED}" > "${BASE_CLOSED}" ]]; then
        ERRORS+=("${EXCEPTIONS:t}: closed-to-new-entries-after moved later, from ${BASE_CLOSED} to ${HEAD_CLOSED}; the date only moves earlier")
    fi
}

# _read_timing FILE: sums the seconds of every attempt (the run and its [rerun]) of each unit suite into TOTAL
_read_timing() {
    local file="$1" row secs rest name
    for row in "${(@f)$(<"${file}")}"; do
        [[ -n "${row}" ]] || continue
        secs="${row%% *}"; secs="${secs//,/.}"
        rest="${row#* }"; name="${rest#* }"; name="${name%\[rerun\]}"
        [[ "${secs}" =~ '^[0-9]+(\.[0-9]+)?$' ]] || { ERRORS+=("${name}: the timing line has no readable seconds: ${row}"); continue; }
        [[ -f "${ROOT}/tests/unit/${name}" ]] || continue
        (( ${+TOTAL[${name}]} )) || ORDER+=("${name}")
        TOTAL[${name}]="$(( ${TOTAL[${name}]:-0} + secs ))"
    done
}

# _judge: every unit suite against the budget and its cap; prints the verdict line when there is no error
_judge() {
    local name shown
    local -i within=0 justified=0
    for name in "${ORDER[@]}"; do
        shown="$(printf '%.1f' "${TOTAL[${name}]}")"
        if (( TOTAL[${name}] <= BUDGET )); then
            (( ++within ))
        elif (( ${+CAP[${name}]} )); then
            if (( TOTAL[${name}] > CAP[${name}] )); then
                ERRORS+=("${name}: ${shown} s is over its own cap ${CAP[${name}]} s (budget ${BUDGET} s)")
            else
                (( ++justified ))
            fi
        else
            ERRORS+=("${name}: ${shown} s is over the unit suite budget ${BUDGET} s and is not in tests/unit-budget-exceptions.txt")
        fi
    done
    if (( ${#ERRORS} )); then
        local e
        for e in "${ERRORS[@]}"; do print -r -- "BUDGET-ERROR: ${e}"; done
        return 1
    fi
    print -r -- "budget: ${within} unit suite(s) within ${BUDGET} s, ${justified} justified by tests/unit-budget-exceptions.txt"
}

main() {
    while (( $# )); do
        case "$1" in
            --timing|--exceptions|--budget|--root|--base|--today)
                (( $# >= 2 )) || { _usage; return 2; }
                case "$1" in
                    --timing) TIMING="$2" ;;
                    --exceptions) EXCEPTIONS="$2" ;;
                    --budget) BUDGET="$2" ;;
                    --root) ROOT="$2" ;;
                    --base) BASE="$2" ;;
                    --today) TODAY="$2" ;;
                esac
                shift 2 ;;
            *) _usage; return 2 ;;
        esac
    done
    [[ -n "${EXCEPTIONS}" ]] || EXCEPTIONS="${ROOT}/tests/unit-budget-exceptions.txt"
    [[ -n "${BUDGET}" ]] || BUDGET="${VDE_UNIT_SUITE_BUDGET_SECONDS:-150}"
    [[ "${BUDGET}" == <-> ]] || { print -u2 -r -- "vde-test-budget: the budget must be a whole number of seconds (got '${BUDGET}')"; return 2; }
    BUDGET="$(( 10#${BUDGET} ))"
    [[ -n "${TIMING}" && -r "${TIMING}" ]] || { print -u2 -r -- "vde-test-budget: no readable timing file (--timing or VDE_TEST_TIMING_FILE)"; return 2; }
    [[ -n "${TODAY}" ]] || TODAY="$(TZ=UTC strftime '%Y-%m-%d' ${EPOCHSECONDS})"

    [[ -z "${BASE}" ]] || _load_base "${BASE}"
    _load_list "${EXCEPTIONS}"
    _judge_closing
    _read_timing "${TIMING}"
    _judge
}

main "$@"
exit $?
