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
# per kind, the logical lines that run one of these as a command:
#     sleep      the sleep command with an argument (a number, a leading-decimal number, a variable or a quoted value)
#     network    curl, wget, nc, ncat, telnet, ssh, scp, ssh-keyscan
#     container  docker run, create, start, exec, build, pull; docker compose ... up, create, run, start
#     second     a duration (a name holding secs, seconds, elapsed, duration or took, or SECONDS) compared for equality with a
#                number (== = -eq != -ne, the number quoted or not, on either side), or bounded from above by a literal under one second (< <= -lt -le against 0, 0.5 or .5; 0.5 > x too): an exact
#                second or a sub-second edge. A whole-number upper bound (< 10) and any lower bound (>= 0.9) are margins.
# A command starts at the line start or after ; & | ( ) { a backtick or then, else, do, if, elif, while, until, !. It may
# follow assignments (FOO=1) and wrappers (command, builtin, exec, env, time, nohup, noglob, sudo, nice, with their options)
# and may be named by its path (/usr/bin/sleep, ./docker). A backslash-newline joins two physical lines into one command (the
# first physical line is reported). The text of quoted strings is not code: single quotes, double quotes and $'...' are
# followed with their escapes, while a $( ) or backtick substitution inside double quotes is code again. A comment line, a
# heredoc body (a script written into a fixture; every heredoc a command line declares, with quoted, punctuated or <<-
# delimiters) and a << inside quotes or inside an arithmetic (( )) are not scanned. One line can count for several kinds.
# The check is static: it reads the suite's own lines and does not see a command that a helper script runs for the suite.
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
typeset -ga HD_TERMS=() HD_DASH=()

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

# _mask LINE: sets REPLY to LINE with the text of every quoted string replaced by underscores, so a command word that sits
# inside quotes cannot match. The quote characters stay. It follows the shell's own quoting: a backslash escapes the next
# character outside single quotes, $'...' is a string with escapes, and a $( ) or backtick command substitution inside double
# quotes is code again (its quoting is tracked in turn).
_mask() {
    local line="$1" out="" ch nx top
    local -a st=()
    local -i i=1 n=${#line}
    while (( i <= n )); do
        ch="${line[i]}"; nx="${line[i+1]}"; top="${st[-1]:-}"
        case "${top}" in
            S)  if [[ "${ch}" == "'" ]]; then st[-1]=(); out+="'"; else out+="_"; fi ;;
            A)  if [[ "${ch}" == '\' ]]; then out+="__"; i+=1
                elif [[ "${ch}" == "'" ]]; then st[-1]=(); out+="'"
                else out+="_"; fi ;;
            D)  if [[ "${ch}" == '\' ]]; then out+="__"; i+=1
                elif [[ "${ch}" == '"' ]]; then st[-1]=(); out+='"'
                elif [[ "${ch}" == '$' && "${nx}" == '(' ]]; then st+=(P); out+='$('; i+=1
                elif [[ "${ch}" == '`' ]]; then st+=(B); out+='`'
                else out+="_"; fi ;;
            *)  if [[ "${ch}" == '\' ]]; then out+='\_'; i+=1
                elif [[ "${ch}" == "'" ]]; then
                    if [[ "${line[i-1]}" == '$' ]]; then st+=(A); else st+=(S); fi
                    out+="'"
                elif [[ "${ch}" == '"' ]]; then st+=(D); out+='"'
                elif [[ "${ch}" == '`' ]]; then
                    if [[ "${top}" == B ]]; then st[-1]=(); else st+=(B); fi
                    out+='`'
                elif [[ "${ch}" == '(' && -n "${top}" ]]; then st+=(N); out+='('
                elif [[ "${ch}" == ')' && ( "${top}" == P || "${top}" == N ) ]]; then st[-1]=(); out+=')'
                else out+="${ch}"; fi ;;
        esac
        i+=1
    done
    REPLY="${out}"
}

# _heredocs ORIG MASKED: sets HD_TERMS and HD_DASH to the terminator (and whether it is <<-) of every heredoc the command
# line declares, in order. A << inside quotes (masked away) or inside an arithmetic (( )) is not a heredoc.
_heredocs() {
    local orig="$1" masked="$2" rest word q pre
    local -i pos=1 idx dash end
    HD_TERMS=(); HD_DASH=()
    while [[ "${masked[pos,-1]}" =~ '(^|[^<])<<(-?)[[:space:]]*' ]]; do
        end=$(( pos + MEND ))
        dash=0; [[ "${match[2]}" == - ]] && dash=1
        pre="${masked[1,pos+MBEGIN-2]}"
        pos=${end}
        # inside an arithmetic expression: more (( than )) before the operator
        local o="${pre//[^(]/}" c="${pre//[^)]/}"
        [[ "${pre}" == *'(('* && ${#o} -gt ${#c} ]] && continue
        idx=${end}
        q="${orig[idx]}"; word=""
        if [[ "${q}" == "'" || "${q}" == '"' ]]; then
            rest="${orig[idx+1,-1]}"; word="${rest%%${q}*}"; pos=$(( idx + ${#word} + 2 ))
        else
            [[ "${q}" == '\' ]] && idx+=1
            while [[ -n "${orig[idx]}" && "${orig[idx]}" != [[:space:]\;\&\|\<\>\(\)] ]]; do word+="${orig[idx]}"; idx+=1; done
            pos=${idx}
        fi
        [[ -n "${word}" ]] || continue
        HD_TERMS+=("${word}"); HD_DASH+=("${dash}")
    done
}

# _second_hit RAW MASKED: the line compares a duration (a name holding secs, seconds, elapsed, duration or took, or SECONDS)
# with an exact number (== -eq != -ne), or bounds it from above by a literal under one second (< <= -lt -le against 0.5 or .5: "finished in under
# half a second" flakes on a loaded machine, a sub-second edge). Allowed: a whole-number upper bound (< 10, a margin) and any lower
# bound (>= 0.9 after a one second wait: a loaded machine only makes the wait longer). MASKED is the line with quoted text blanked, so the operator is found only in code; the name
# is read from RAW at the same position (a name inside "${...}" is blanked in MASKED but is code).
_second_hit() {
    local raw="${(L)1}" rest="$2" left right seg op num
    local -i off=0 pos mb me
    local dur='(secs|seconds|elapsed|duration|took)'
    local zero='^(0+(\.[0-9]+)?|\.[0-9]+)$'
    local numre='([0-9]+(\.[0-9]+)?|\.[0-9]+)'
    # a trailing comment is not code (the text from a # after whitespace is dropped from both strings)
    if (( ${#rest} == ${#raw} )) && [[ "${rest}" =~ '(^|[[:space:]])#' ]]; then
        raw="${raw[1,MBEGIN-1]}"; rest="${rest[1,MBEGIN-1]}"
    fi
    # the number on the right: the duration is on the left of the operator, in the same clause (cut at ; & |)
    while [[ "${rest}" =~ '(==|-eq|!=|-ne|<=|>=|-le|-ge|-lt|-gt|[<>]|[[:space:]]=[[:space:]])[[:space:]]*'"${numre}" ]]; do
        mb=${MBEGIN}; me=${MEND}; op="${match[1]//[[:space:]]/}"; num="${match[2]}"; pos=$(( off + mb ))
        left="${raw[1,pos-1]}"; seg="${left##*[;&|]}"
        if [[ "${seg}" =~ ${dur} ]]; then
            [[ "${op}" == (==|-eq|!=|-ne|=) ]] && return 0
            [[ "${num}" =~ ${zero} && "${op}" == (\<|\<=|-lt|-le) ]] && return 0
        fi
        off=$(( off + me )); rest="${rest[me+1,-1]}"
    done
    # the number on the left: the duration is on the right of the operator ("0.5 > elapsed" is "elapsed < 0.5")
    rest="${2[1,${#raw}]}"; off=0
    while [[ "${rest}" =~ ${numre}'[[:space:]]*(==|-eq|!=|-ne|>=|-ge|-gt|>)[[:space:]]*' ]]; do
        mb=${MBEGIN}; me=${MEND}; num="${match[1]}"; op="${match[3]}"; pos=$(( off + me ))
        right="${raw[pos+1,-1]}"; right="${right%%[;&|)\]]*}"
        if [[ "${right}" =~ ${dur} ]]; then
            [[ "${op}" == (==|-eq|!=|-ne) ]] && return 0
            [[ "${num}" =~ ${zero} && "${op}" == (\>|\>=|-gt|-ge) ]] && return 0
        fi
        off=$(( off + me )); rest="${rest[me+1,-1]}"
    done
    return 1
}

# _unquote_numbers LINE: sets REPLY to LINE with a quoted whole number ("3", '2.5', ".5") written without its quotes, so that
# [[ "${secs}" == "3" ]] is judged like [[ "${secs}" == 3 ]]. Other quoted text is left alone for _mask.
_unquote_numbers() {
    setopt LOCAL_OPTIONS EXTENDED_GLOB
    REPLY="${1//(#b)([\"\'])(([0-9]##(.[0-9]##)#)|(.[0-9]##))([\"\'])/${match[2]}}"
}

# _scan: counts the logical lines of each unit suite per kind into HITS[suite:kind] and the first line numbers into FIRST.
# A backslash-newline joins two physical lines into one command (the first physical line is reported). The text of quoted
# strings is masked, a heredoc body (a script written into a fixture) is not scanned, and a line may count for several kinds.
_scan() {
    local f name raw cur masked kind b asg wr pathp sa sq
    local -i n startn
    local -a lines
    # a command starts at the line start or after ; & | ( ) { a backtick or a shell keyword (a case arm ends in ")"), may be
    # preceded by assignments and wrappers (command, exec, env, time, nohup, sudo, nice, with their options) and may be
    # named by its path
    b='(^|[;&|(){`]|(^|[[:space:]])(then|else|do|if|elif|while|until|!))[[:space:]]*'
    asg='([A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|()]*[[:space:]]+)*'
    wr='((command|builtin|exec|env|time|nohup|noglob|sudo|nice)[[:space:]]+(-[^[:space:]]+[[:space:]]+)*'"${asg}"')*'
    pathp='([^[:space:];&|()]*/)?'
    sa=$'[0-9.$"\'{]'
    for f in "${ROOT}"/tests/unit/*.test.zsh(N); do
        name="${f:t}"; lines=( "${(@f)$(<"${f}")}" ); n=0
        HD_TERMS=(); HD_DASH=()
        local -i total=${#lines}
        while (( n < total )); do
            n+=1; raw="${lines[n]}"
            if (( ${#HD_TERMS} )); then
                cur="${raw}"
                (( HD_DASH[1] )) && while [[ "${cur}" == $'\t'* ]]; do cur="${cur#$'\t'}"; done
                if [[ "${cur}" == "${HD_TERMS[1]}" ]]; then HD_TERMS=("${(@)HD_TERMS[2,-1]}"); HD_DASH=("${(@)HD_DASH[2,-1]}"); fi
                continue
            fi
            [[ "${raw}" =~ '^[[:space:]]*#' ]] && continue
            startn=${n}; cur="${raw}"
            while [[ "${cur}" =~ '(^|[^\\])(\\\\)*\\$' ]] && (( n < total )); do
                n+=1; cur="${cur%\\} ${lines[n]}"
            done
            [[ "${cur}" == *(sleep|curl|wget|nc|ncat|telnet|ssh|scp|docker|'<<')* || "${(L)cur}" == *(secs|seconds|elapsed|duration|took)* ]] || continue
            _mask "${cur}"; masked="${REPLY}"
            _heredocs "${cur}" "${masked}"
            for kind in sleep network container second; do
                case "${kind}" in
                    sleep)     [[ "${masked}" =~ "${b}${asg}${wr}${pathp}sleep[[:space:]]+${sa}" ]] || continue ;;
                    network)   [[ "${masked}" =~ "${b}${asg}${wr}${pathp}(curl|wget|nc|ncat|telnet|ssh|scp|ssh-keyscan)[[:space:]]" ]] || continue ;;
                    second)    _unquote_numbers "${cur}"; sq="${REPLY}"; _mask "${sq}"; _second_hit "${sq}" "${REPLY}" || continue ;;
                    container) [[ "${masked}" =~ "${b}${asg}${wr}${pathp}docker[[:space:]]+(run|create|start|exec|build|pull)([[:space:]]|\$)" \
                                  || "${masked}" =~ "${b}${asg}${wr}${pathp}docker[[:space:]]+compose[[:space:]]+(.*[[:space:]])?(up|create|run|start)([[:space:]]|\$)" ]] || continue ;;
                esac
                HITS[${name}:${kind}]="$(( ${HITS[${name}:${kind}]:-0} + 1 ))"
                FIRST[${name}:${kind}]+="${FIRST[${name}:${kind}]:+, }line ${startn}"
            done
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
        if [[ "${kind}" != (container|network|sleep|second) ]]; then ERRORS+=("${name}: the kind must be container, network, sleep or second (got '${kind}')"); continue; fi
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
            if [[ "${kind}" == second ]]; then
                ERRORS+=("${name}: ${found} second line(s) in a unit suite (${FIRST[${key}]}); an exact-second assertion or a sub-second upper bound flakes under load: assert with a margin (a whole-number upper bound or a lower bound) or list it in tests/unit-size-exceptions.txt")
            else
                ERRORS+=("${name}: ${found} ${kind} line(s) in a unit suite (${FIRST[${key}]}); a small test uses no container, network or sleep: fix the suite or list it in tests/unit-size-exceptions.txt")
            fi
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
