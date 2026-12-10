#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-size.zsh - the test size and determinism checker (Signet #778, TS-10 step 2b)
#
#   bin/vde-test-size.zsh [--root DIR] [--exceptions FILE] [--base FILE] [--today YYYY-MM-DD]
#
# A unit suite (<root>/tests/unit/*.test.zsh) is a small-tier test: it starts no container, uses no network and uses no
# sleep (docs/development/testing.md, "Test sizes" and "Determinism rules"). The tool reads every unit suite and counts,
# per kind, the lines that run one of these in command position (the start of a line, or after ; & | ( ` $( or one of
# then else do if elif while until !):
#     sleep      the sleep command with an argument
#     network    curl, wget, nc, ncat, telnet, ssh, scp, ssh-keyscan
#     container  docker run, create, start, exec, build, pull; docker compose ... up, create, run, start
# A comment line and a quoted string are not command position, so a stub written into a fixture is not counted.
# A suite is allowed lines of a kind only when <root>/tests/unit-size-exceptions.txt lists it, one entry per line:
#     <suite file name> <kind> <max lines> <owner> <#issue> <expiry YYYY-MM-DD> <reason>
# The list cannot rot silently: a malformed entry, a suite that does not exist, a duplicate (suite and kind), an expired
# entry (UTC), a maximum above the lines found (stale: lower it) and an entry with no lines (stale: delete it) are errors.
# The maximum only goes down: with --base FILE (the list on the base branch) an entry whose maximum is higher than in the
# base is an error and an unreadable base is an error; an entry new to the list is not.
#
# Exit 0: every unit suite is small or justified. Exit 1: at least one error, each printed as "SIZE-ERROR: ..." on
# stdout. Exit 2: a usage error. Nothing is written.
#===============================================================================
setopt NO_UNSET PIPE_FAIL
zmodload zsh/datetime

typeset -g ROOT="${0:A:h:h}" EXCEPTIONS="" BASE="" TODAY=""
typeset -ga ERRORS=()
typeset -gA MAX=() BASEMAX=() HITS=() FIRST=()

_usage() {
    print -u2 -r -- "usage: vde-test-size.zsh [--root DIR] [--exceptions FILE] [--base FILE] [--today YYYY-MM-DD]"
}

# _is_real_date D: D is a YYYY-MM-DD date that exists (the round trip through the calendar returns the same text)
_is_real_date() {
    local d="$1" epoch
    [[ "${d}" =~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' ]] || return 1
    epoch="$(TZ=UTC strftime -r '%Y-%m-%d' "${d}" 2>/dev/null)" || return 1
    [[ "$(TZ=UTC strftime '%Y-%m-%d' "${epoch}")" == "${d}" ]]
}

# _load_base FILE: the maxima of the base list (entries it cannot judge are ignored); an unreadable base is an error
_load_base() {
    local file="$1" raw
    local -a w
    if [[ ! -r "${file}" || ! -f "${file}" ]]; then ERRORS+=("${file:t}: cannot read the base list ${file}"); return 1; fi
    for raw in "${(@f)$(<"${file}")}"; do
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        [[ "${w[3]:-}" == <-> ]] && BASEMAX[${w[1]}:${w[2]}]="$(( 10#${w[3]} ))"
    done
}

# _in_quotes LINE POS: the character at POS (1-based) sits inside a quoted string of LINE: an odd number of single quotes
# before it, or an odd number of double quotes before it unless it starts a command substitution ($( or a backtick),
# which the shell runs even inside double quotes
_in_quotes() {
    local pre="${1[1,$(( $2 - 1 ))]}" sq dq
    sq="${pre//[^\']/}"; dq="${pre//[^\"]/}"
    (( ${#sq} % 2 )) && return 0
    if (( ${#dq} % 2 )); then
        # a command substitution is run by the shell even inside double quotes: the match starts at its ( or backtick
        [[ "${1[$2]}" == '`' || "${pre}" == *'$' ]] && return 1
        return 0
    fi
    return 1
}

# _scan: counts the lines of each unit suite per kind into HITS[suite:kind] and the first line numbers into FIRST. A heredoc
# body (a script written into a fixture) is not scanned: it is text, not a command of the suite.
_scan() {
    local f name raw line kind p term="" dash=0 stripped
    local -i n
    # command position: the start of the line, or after ; & | ( ` or a shell keyword, with an optional "command"
    p='(^|[;&|(`]|(^|[[:space:]])(then|else|do|if|elif|while|until|!))[[:space:]]*(command[[:space:]]+)?'
    for f in "${ROOT}"/tests/unit/*.test.zsh(N); do
        name="${f:t}"; n=0; term=""
        for raw in "${(@f)$(<"${f}")}"; do
            n+=1
            if [[ -n "${term}" ]]; then
                stripped="${raw}"
                (( dash )) && while [[ "${stripped}" == $'\t'* ]]; do stripped="${stripped#$'\t'}"; done
                [[ "${stripped}" == "${term}" ]] && term=""
                continue
            fi
            [[ "${raw}" =~ '^[[:space:]]*#' ]] && continue
            if [[ "${raw}" =~ "(^|[^<])<<(-?)[[:space:]]*[\\\\'\"]*([A-Za-z_][A-Za-z0-9_]*)" ]]; then
                term="${match[3]}"; dash=0; [[ "${match[2]}" == - ]] && dash=1
            fi
            kind=""
            if [[ "${raw}" == *sleep* && "${raw}" =~ "${p}sleep[[:space:]]+[0-9\$\"'{]" ]] && ! _in_quotes "${raw}" "${MBEGIN}"; then kind=sleep
            elif [[ "${raw}" == *(curl|wget|nc|ncat|telnet|ssh|scp)* && "${raw}" =~ "${p}(curl|wget|nc|ncat|telnet|ssh|scp|ssh-keyscan)[[:space:]]" ]] && ! _in_quotes "${raw}" "${MBEGIN}"; then kind=network
            elif [[ "${raw}" == *docker* ]]; then
                if { [[ "${raw}" =~ "${p}docker[[:space:]]+(run|create|start|exec|build|pull)([[:space:]]|\$)" ]] \
                     || [[ "${raw}" =~ "${p}docker[[:space:]]+compose[[:space:]]+(.*[[:space:]])?(up|create|run|start)([[:space:]]|\$)" ]]; } \
                   && ! _in_quotes "${raw}" "${MBEGIN}"; then kind=container; fi
            fi
            [[ -n "${kind}" ]] || continue
            HITS[${name}:${kind}]="$(( ${HITS[${name}:${kind}]:-0} + 1 ))"
            FIRST[${name}:${kind}]+="${FIRST[${name}:${kind}]:+, }line ${n}"
        done
    done
}

# _load_list FILE: validates the entries of FILE and stores the maximum of each valid entry in MAX
_load_list() {
    local file="$1" raw name kind capn issue expiry body key
    local -a w
    [[ -e "${file}" ]] || return 0
    if [[ ! -r "${file}" || ! -f "${file}" ]]; then ERRORS+=("${file:t}: cannot read ${file}"); return 1; fi
    body="$(<"${file}")"
    for raw in "${(@f)body}"; do
        [[ "${raw}" =~ '^[[:space:]]*(#|$)' ]] && continue
        w=( ${=raw} )
        name="${w[1]:-}"; kind="${w[2]:-}"; capn="${w[3]:-}"; issue="${w[5]:-}"; expiry="${w[6]:-}"; key="${name}:${kind}"
        if (( ${#w} < 7 )); then ERRORS+=("${name:-?}: an entry needs <suite> <kind> <max lines> <owner> <#issue> <expiry YYYY-MM-DD> <reason>"); continue; fi
        if [[ "${name}" == */* || "${name}" != *.test.zsh ]]; then ERRORS+=("${name}: the name must be a *.test.zsh file name without a path"); continue; fi
        if [[ ! -f "${ROOT}/tests/unit/${name}" ]]; then ERRORS+=("${name}: no such suite under tests/unit (stale entry: delete it)"); continue; fi
        if [[ "${kind}" != (container|network|sleep) ]]; then ERRORS+=("${name}: the kind must be container, network or sleep (got '${kind}')"); continue; fi
        if (( ${+MAX[${key}]} )); then ERRORS+=("${name}: duplicate entry for ${kind}"); continue; fi
        if [[ "${capn}" != <-> ]] || (( 10#${capn} < 1 )); then ERRORS+=("${name}: the maximum must be a whole number of lines above zero (got '${capn}')"); continue; fi
        capn="$(( 10#${capn} ))"
        if [[ "${issue}" != '#'<-> ]]; then ERRORS+=("${name}: the issue must be written #<number> (got '${issue}')"); continue; fi
        if ! _is_real_date "${expiry}"; then ERRORS+=("${name}: the expiry date must be a real YYYY-MM-DD date (got '${expiry}')"); continue; fi
        if [[ "${expiry}" < "${TODAY}" ]]; then ERRORS+=("${name}: the entry expired on ${expiry} (today is ${TODAY} UTC): fix the suite or renew the entry"); continue; fi
        if (( ${+BASEMAX[${key}]} )) && (( capn > BASEMAX[${key}] )); then
            ERRORS+=("${name}: the ${kind} maximum was raised from ${BASEMAX[${key}]} to ${capn}; maxima only go down")
            continue
        fi
        MAX[${key}]="${capn}"
    done
}

# _judge: compares the lines found with the listed maxima
_judge() {
    local key name kind found
    for key in "${(@k)HITS}"; do
        name="${key%%:*}"; kind="${key#*:}"; found="${HITS[${key}]}"
        if (( ! ${+MAX[${key}]} )); then
            ERRORS+=("${name}: ${found} ${kind} line(s) in a unit suite (${FIRST[${key}]}); a small test uses no container, network or sleep: fix the suite or list it in tests/unit-size-exceptions.txt")
        elif (( found > MAX[${key}] )); then
            ERRORS+=("${name}: ${found} ${kind} line(s) (${FIRST[${key}]}) above its maximum ${MAX[${key}]}")
        fi
    done
    for key in "${(@k)MAX}"; do
        name="${key%%:*}"; kind="${key#*:}"; found="${HITS[${key}]:-0}"
        if (( found == 0 )); then
            ERRORS+=("${name}: stale ${kind} entry: no such line is left, delete it")
        elif (( MAX[${key}] > found )); then
            ERRORS+=("${name}: stale ${kind} entry: maximum ${MAX[${key}]} is above the ${found} line(s) found, lower it")
        fi
    done
}

main() {
    while (( $# )); do
        case "$1" in
            --root|--exceptions|--base|--today)
                (( $# >= 2 )) || { _usage; return 2; }
                case "$1" in
                    --root) ROOT="${2:A}" ;;
                    --exceptions) EXCEPTIONS="$2" ;;
                    --base) BASE="$2" ;;
                    --today) TODAY="$2" ;;
                esac
                shift 2 ;;
            *) _usage; return 2 ;;
        esac
    done
    [[ -n "${EXCEPTIONS}" ]] || EXCEPTIONS="${ROOT}/tests/unit-size-exceptions.txt"
    [[ -n "${TODAY}" ]] || TODAY="$(TZ=UTC strftime '%Y-%m-%d' "${EPOCHSECONDS}")"
    _is_real_date "${TODAY}" || { _usage; return 2; }
    [[ -d "${ROOT}/tests/unit" ]] || { _usage; return 2; }

    [[ -z "${BASE}" ]] || _load_base "${BASE}"
    _scan
    _load_list "${EXCEPTIONS}"
    _judge

    local e
    if (( ${#ERRORS} )); then
        for e in "${ERRORS[@]}"; do print -r -- "SIZE-ERROR: ${e}"; done
        return 1
    fi
    print -r -- "test size: every unit suite is small or justified (${#MAX} listed)"
    return 0
}

main "$@"
exit $?
