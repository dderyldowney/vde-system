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
# line) and judges every unit suite (a name that exists under <root>/tests/unit) against UNIT_SUITE_BUDGET_SECONDS of
# <root>/tests/test-policy.conf (or --budget). A suite over the budget fails the run unless <root>/tests/unit-budget-exceptions.txt
# lists it, one entry per line:
#     <suite file name> <cap seconds> <owner> <#issue> <expiry YYYY-MM-DD> <reason>
# A listed suite may exceed the budget but never its own cap. The list cannot rot silently: a malformed entry, a
# suite that does not exist, a duplicate, an expired entry (UTC) and a cap that is not above the budget are errors.
# Caps only go down: with --base FILE (the list on the base branch) an entry whose cap is higher than its cap in the
# base is an error; an entry new to the list is not.
#
# Exit 0: every unit suite is within the budget or justified. Exit 1: at least one error, each printed as
# "BUDGET-ERROR: ..." on stdout. Exit 2: a usage error. Nothing is written.
#===============================================================================
setopt NO_UNSET PIPE_FAIL
zmodload zsh/datetime

typeset ROOT="${0:A:h:h}" TIMING="${VDE_TEST_TIMING_FILE:-}" EXCEPTIONS="" BUDGET="" BASE="" TODAY=""
while (( $# )); do
    case "$1" in
        --timing) TIMING="${2:-}"; shift 2 ;;
        --exceptions) EXCEPTIONS="${2:-}"; shift 2 ;;
        --budget) BUDGET="${2:-}"; shift 2 ;;
        --root) ROOT="${2:-}"; shift 2 ;;
        --base) BASE="${2:-}"; shift 2 ;;
        --today) TODAY="${2:-}"; shift 2 ;;
        *) print -u2 -r -- "usage: vde-test-budget.zsh [--timing FILE] [--exceptions FILE] [--budget N] [--root DIR] [--base FILE] [--today DATE]"; exit 2 ;;
    esac
done
[[ -n "${EXCEPTIONS}" ]] || EXCEPTIONS="${ROOT}/tests/unit-budget-exceptions.txt"
[[ -n "${TIMING}" && -r "${TIMING}" ]] || { print -u2 -r -- "vde-test-budget: no readable timing file (--timing or VDE_TEST_TIMING_FILE)"; exit 2; }
[[ -n "${TODAY}" ]] || TODAY="$(TZ=UTC strftime '%Y-%m-%d' ${EPOCHSECONDS})"

if [[ -z "${BUDGET}" ]]; then
    typeset line
    for line in "${(@f)$(<"${ROOT}/tests/test-policy.conf")}"; do
        [[ "${line}" =~ '^UNIT_SUITE_BUDGET_SECONDS=([0-9]+)$' ]] && { BUDGET="${match[1]}"; break; }
    done
fi
[[ "${BUDGET}" == <-> ]] || { print -u2 -r -- "vde-test-budget: no whole-number budget (tests/test-policy.conf or --budget)"; exit 2; }

typeset -a ERRORS=()
typeset -A CAP=()
typeset -i within=0 justified=0

# is_real_date D: D is a YYYY-MM-DD date that exists (the round trip through the calendar returns the same text)
is_real_date() {
    local d="$1" epoch
    [[ "${d}" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ]] || return 1
    epoch="$(TZ=UTC strftime -r '%Y-%m-%d' "${d}" 2>/dev/null)" || return 1
    [[ "$(TZ=UTC strftime '%Y-%m-%d' "${epoch}")" == "${d}" ]]
}

# load_list FILE OUTVAR: validates the entries of FILE and stores "<cap>" per suite in the associative array named OUTVAR
# (errors are collected only when OUTVAR is CAP, the list under judgement; the base list is read leniently)
typeset -A BASECAP=()
load_list() {
    local file="$1" target="$2" judge="$3" raw name capn owner issue expiry reason
    local -a w
    [[ -r "${file}" ]] || return 0
    for raw in "${(@f)$(<"${file}")}"; do
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        name="${w[1]:-}"; capn="${w[2]:-}"; owner="${w[3]:-}"; issue="${w[4]:-}"; expiry="${w[5]:-}"; reason="${w[6]:-}"
        if (( ! judge )); then
            [[ "${capn}" == <-> ]] && BASECAP[${name}]="${capn}"
            continue
        fi
        if (( ${#w} < 6 )); then ERRORS+=("${name:-?}: an entry needs <suite> <cap seconds> <owner> <#issue> <expiry YYYY-MM-DD> <reason>"); continue; fi
        if [[ "${name}" == */* || "${name}" != *.test.zsh ]]; then ERRORS+=("${name}: the name must be a *.test.zsh file name without a path"); continue; fi
        if [[ ! -f "${ROOT}/tests/unit/${name}" ]]; then ERRORS+=("${name}: no such suite under tests/unit (stale entry: delete it)"); continue; fi
        if (( ${+CAP[${name}]} )); then ERRORS+=("${name}: duplicate entry"); continue; fi
        if [[ "${capn}" != <-> ]]; then ERRORS+=("${name}: the cap must be a whole number of seconds (got '${capn}')"); continue; fi
        if [[ "${issue}" != '#'<-> ]]; then ERRORS+=("${name}: the issue must be written #<number> (got '${issue}')"); continue; fi
        if ! is_real_date "${expiry}"; then ERRORS+=("${name}: the expiry date must be a real YYYY-MM-DD date (got '${expiry}')"); continue; fi
        if [[ "${expiry}" < "${TODAY}" ]]; then ERRORS+=("${name}: the entry expired on ${expiry} (today is ${TODAY} UTC): fix the suite or renew the entry"); continue; fi
        if (( capn <= BUDGET )); then ERRORS+=("${name}: the cap ${capn} is not above the budget ${BUDGET}: it justifies nothing, delete the entry"); continue; fi
        if (( ${+BASECAP[${name}]} )) && (( capn > BASECAP[${name}] )); then
            ERRORS+=("${name}: the cap was raised from ${BASECAP[${name}]} to ${capn}; caps only go down")
            continue
        fi
        CAP[${name}]="${capn}"
    done
}

[[ -n "${BASE}" ]] && load_list "${BASE}" BASECAP 0
load_list "${EXCEPTIONS}" CAP 1

typeset row secs name rest
typeset -F 1 seconds
for row in "${(@f)$(<"${TIMING}")}"; do
    [[ -n "${row}" ]] || continue
    secs="${row%% *}"; secs="${secs//,/.}"
    rest="${row#* }"; name="${rest#* }"
    [[ "${secs}" =~ '^[0-9]+(\.[0-9]+)?$' ]] || { ERRORS+=("${name}: the timing line has no readable seconds: ${row}"); continue; }
    [[ -f "${ROOT}/tests/unit/${name}" ]] || continue
    seconds="${secs}"
    if (( seconds <= BUDGET )); then
        (( ++within ))
    elif (( ${+CAP[${name}]} )); then
        if (( seconds > CAP[${name}] )); then
            ERRORS+=("${name}: ${secs} s is over its own cap ${CAP[${name}]} s (budget ${BUDGET} s)")
        else
            (( ++justified ))
        fi
    else
        ERRORS+=("${name}: ${secs} s is over the unit suite budget ${BUDGET} s and is not in tests/unit-budget-exceptions.txt")
    fi
done

if (( ${#ERRORS} )); then
    typeset e
    for e in "${ERRORS[@]}"; do print -r -- "BUDGET-ERROR: ${e}"; done
    exit 1
fi
print -r -- "budget: ${within} unit suite(s) within ${BUDGET} s, ${justified} justified by tests/unit-budget-exceptions.txt"
exit 0
