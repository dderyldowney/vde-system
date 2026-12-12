#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-pol-cache-report.zsh - the Proof of Life and build cache report
#
#   bin/vde-pol-cache-report.zsh [--file FILE] [--last N]
#
# The pre-push gate records, per full-tier run, the size of Docker's build cache just before and just after the Proof of
# Life ("pol-cache before: <size>", "pol-cache after: <size>", lib/vde-gate-history) next to the "Proof of Life" step
# time. This report reads that history, read only, and answers one question: do the slow Proof of Life runs start with a
# smaller build cache (a cold cache) than the others?
#
#   FILE   the gate history (default: VDE_GATE_HISTORY_FILE, else <git common dir>/vde-gate-history.jsonl)
#   N      the window: the newest N Proof of Life runs, by run id, that is by start time (default 60)
#
# What counts: a full-tier run with a reading before the Proof of Life (a size in B, kB, MB, GB or TB, decimal units, as Docker
# prints it) and a passing "Proof of Life" step. A run whose reading is "unknown" is a Proof of Life run but not a reading.
# A slow run took more than 1.5 times the median Proof of Life time of the window. The verdict (at least 6 readings):
#   no slow runs                      no run was slow
#   slow runs start with a smaller cache   at least three quarters of the slow runs started below the median cache size
#   no link between cache size and Proof of Life time   otherwise
# The history is data: it is read as text, only lines of the exact v1 shape are used, and nothing in it is evaluated.
#
# Exit 0 (also with no history), 2 a usage error. Nothing is written.
#===============================================================================
setopt NO_UNSET PIPE_FAIL
export LC_ALL=C LC_NUMERIC=C
zmodload zsh/mathfunc

typeset -gi LAST=60 MINREAD=6 MAXLINE=600 MAXBYTES=4194304
typeset -g FILE=""
typeset -ga RUNS=()
typeset -gA R_BEFORE R_AFTER R_POL R_OK

_usage() { print -u2 -r -- 'usage: vde-pol-cache-report.zsh [--file FILE] [--last N]'; }

# _bytes SIZE: REPLY is the size in bytes, or empty when SIZE is not a size Docker prints (decimal units)
_bytes() {
    local -F n
    REPLY=""
    [[ "$1" =~ '^([0-9]+(\.[0-9]+)?)(B|kB|KB|MB|GB|TB)$' ]] || return 0
    n="${match[1]}"
    case "${match[3]}" in
        B) ;;
        kB|KB) n=$(( n * 1000 )) ;;
        MB) n=$(( n * 1000000 )) ;;
        GB) n=$(( n * 1000000000 )) ;;
        TB) n=$(( n * 1000000000000 )) ;;
    esac
    REPLY="${$(( rint(n) ))%.*}"
}

# _median NUMBER...: REPLY is the median, written as a plain number
_median() {
    local -a s=( ${(on)@} )
    local -F m
    local -i k=${#s}
    (( k )) || { REPLY=0; return 0; }
    if (( k % 2 )); then m=${s[$(( (k + 1) / 2 ))]}; else m=$(( (${s[$(( k / 2 ))]} + ${s[$(( k / 2 + 1 ))]}) / 2.0 )); fi
    REPLY="${m}"
}

# _read FILE: fills RUNS and the R_* tables from the v1 lines of the last MAXBYTES bytes of FILE
_read() {
    local line run tier step secs result
    local re='^\{"v":1,"run":"([0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{5})","ts":"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z","tree":"([0-9a-f]{40}|[0-9a-f]{64}|unknown)","dirty":(true|false),"tier":"([a-z]+)","step":"([^"]*)","seconds":([0-9]+(\.[0-9]+)?),"result":"([a-z]+)"\}$'
    while IFS= read -r line || [[ -n "${line}" ]]; do
        (( ${#line} <= MAXLINE )) || continue
        [[ "${line}" =~ ${re} ]] || continue
        run="${match[1]}"; tier="${match[4]}"; step="${match[5]}"; secs="${match[6]}"; result="${match[8]}"
        [[ "${tier}" == full ]] || continue
        if [[ "${step}" == 'pol-cache before: '* ]]; then
            (( ${+R_OK[${run}]} )) || { RUNS+=( "${run}" ); R_OK[${run}]=1; }
            R_BEFORE[${run}]="${step#pol-cache before: }"
        elif [[ "${step}" == 'pol-cache after: '* ]]; then
            _bytes "${step#pol-cache after: }"
            if [[ -n "${REPLY}" ]]; then R_AFTER[${run}]="${step#pol-cache after: }"; else R_AFTER[${run}]=unknown; fi
        elif [[ "${step}" == 'Proof of Life' && "${result}" == pass ]]; then
            (( ${+R_OK[${run}]} )) || { RUNS+=( "${run}" ); R_OK[${run}]=1; }
            R_POL[${run}]="${secs}"
        fi
    done < <(tail -c "${MAXBYTES}" -- "${FILE}" 2>/dev/null)
}

main() {
    while (( $# )); do
        case "$1" in
            --file) (( $# >= 2 )) || { _usage; return 2; }; FILE="$2"; shift 2 ;;
            --last) (( $# >= 2 )) && [[ "$2" == <-> ]] && (( 10#$2 > 0 )) || { _usage; return 2; }; LAST=$(( 10#$2 )); shift 2 ;;
            *) _usage; return 2 ;;
        esac
    done
    if [[ -z "${FILE}" ]]; then
        if [[ -n "${VDE_GATE_HISTORY_FILE:-}" ]]; then FILE="${VDE_GATE_HISTORY_FILE}"
        else
            local common
            common="$(git rev-parse --git-common-dir 2>/dev/null)" && [[ -n "${common}" ]] && FILE="${common:A}/vde-gate-history.jsonl"
        fi
    fi
    if [[ "${FILE}" == off ]]; then
        print -r -- "no gate history (history is off)"
        return 0
    fi
    if [[ -z "${FILE}" || ! -f "${FILE}" || ! -r "${FILE}" ]]; then
        print -r -- "no gate history (no readable file)"
        return 0
    fi
    _read
    local run b a
    local -a rows=() pols=() befores=() polset=()
    local -i polruns=0 nread=0
    # run ids start with the UTC start time: ordering by id puts the runs in time order, whatever order the lines were appended in
    RUNS=( ${(o)RUNS} )
    for run in "${RUNS[@]}"; do (( ${+R_POL[${run}]} )) && polset+=( "${run}" ); done
    (( ${#polset} > LAST )) && polset=( "${(@)polset[-LAST,-1]}" )
    polruns=${#polset}
    for run in "${polset[@]}"; do
        (( ${+R_BEFORE[${run}]} )) || continue
        _bytes "${R_BEFORE[${run}]}"; [[ -n "${REPLY}" ]] || continue
        rows+=( "${run}" )
    done
    nread=${#rows}
    for run in "${rows[@]}"; do
        pols+=( "${R_POL[${run}]}" )
        _bytes "${R_BEFORE[${run}]}"; befores+=( "${REPLY}" )
    done
    print -r -- "Proof of Life and the build cache"
    print -r -- "readings: ${nread}"
    print -r -- "Proof of Life runs: ${polruns}"
    if (( nread )); then
        print -r -- ""
        print -r -- "run                        before       after   Proof of Life s"
        for run in "${rows[@]}"; do
            b="${R_BEFORE[${run}]}"; a="${R_AFTER[${run}]:-unknown}"
            print -r -- "${(r:26:)run} ${(l:11:)b} ${(l:11:)a} ${(l:17:)R_POL[${run}]}"
        done
        print -r -- ""
    fi
    local -F med_pol med_before
    _median "${pols[@]}"; med_pol="${REPLY}"
    _median "${befores[@]}"; med_before="${REPLY}"
    printf 'median Proof of Life seconds: %.1f\n' "${med_pol}"
    printf 'median cache before (bytes): %.1f\n' "${med_before}"
    local -i slow=0 slowsmall=0 i
    for (( i = 1; i <= nread; i++ )); do
        if (( ${pols[i]} > 1.5 * med_pol )); then
            slow+=1
            (( ${befores[i]} < ${med_before} )) && slowsmall+=1
        fi
    done
    print -r -- "slow runs: ${slow}"
    print -r -- "slow runs with a cache below the median size: ${slowsmall}"
    if (( nread < MINREAD )); then
        print -r -- "verdict: too few readings (need at least ${MINREAD})"
    elif (( slow == 0 )); then
        print -r -- "verdict: no slow runs"
    elif (( slowsmall * 4 >= slow * 3 )); then
        print -r -- "verdict: slow runs start with a smaller cache"
    else
        print -r -- "verdict: no link between cache size and Proof of Life time"
    fi
    return 0
}

main "$@"
exit $?
