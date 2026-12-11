#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-history.zsh - everything the CI does to the test run history file (Signet #779, TS-10 step 4)
#
#   bin/vde-test-history.zsh [--cap BYTES] [--maxline CHARS] [--keep LINES] [--limit BYTES] SUBCOMMAND ...
#
#   bound FILE             bound FILE in place: read at most its last CAP bytes (the first line of a cut file is dropped), keep
#                          only lines that look like a v1 history line (start {"v":1,"run":" and end }, at most MAXLINE
#                          characters), keep the last KEEP lines, and make sure the result is at most CAP bytes. FILE is replaced
#                          atomically (a temporary file in its directory, then mv) and only when it changes; if anything fails
#                          FILE is left exactly as it was and the status is 1. A missing or empty FILE is nothing to do (0).
#   merge OUT IN...        merge history files into OUT: each input is read as bound reads a file, inputs that are missing or
#                          empty are skipped, exact duplicate lines are dropped, the runs are put in chronological order of their
#                          run id (a run id starts with the UTC start time; the suites of one run stay in input order), and the
#                          result is bounded as above. OUT may also be an input. When no input is readable OUT is not written.
#   since FILE COUNT OUT   write the lines of FILE after its first COUNT lines to OUT (this run's own lines, when COUNT is the
#                          line count before the run); a missing FILE writes nothing.
#   check FILE             print "test run history: N bytes (limit LIMIT)"; above the limit also print an ::error:: line and
#                          exit 1. A missing FILE is 0 bytes.
#
# Defaults: CAP 4194304 (4 MiB), MAXLINE 600 (a v1 line is about 250), KEEP 7000 (about 60 runs), LIMIT 5242880 (5 MiB). The
# data is untrusted (a cache can be poisoned): it is read as text and never evaluated, and nothing it says is acted on.
#
# Exit 0 done. Exit 1 a write failed or the size is over the limit. Exit 2 a usage error (nothing is read or written).
#===============================================================================
setopt NO_UNSET PIPE_FAIL
export LC_ALL=C LC_NUMERIC=C

typeset -gi CAP=4194304 MAXLINE=600 KEEP=7000 LIMIT=5242880
typeset -ga VALID=()

_usage() {
    print -u2 -r -- 'usage: vde-test-history.zsh [--cap N] [--maxline N] [--keep N] [--limit N] bound FILE | merge OUT IN... | since FILE COUNT OUT | check FILE'
}

# _pos_int VALUE: a whole number above zero
_pos_int() { [[ "$1" == <-> ]] && (( 10#$1 > 0 )); }

# _read_valid FILE: appends the plausible lines of FILE (its last CAP bytes) to VALID
_read_valid() {
    local file="$1" line
    local -i size
    [[ -f "${file}" && -r "${file}" && -s "${file}" ]] || return 0
    size=$(wc -c < "${file}") || return 1
    if (( size > CAP )); then
        while IFS= read -r line || [[ -n "${line}" ]]; do
            _keep_line "${line}" && VALID+=( "${line}" )
        done < <(tail -c "${CAP}" "${file}" | tail -n +2)
    else
        while IFS= read -r line || [[ -n "${line}" ]]; do
            _keep_line "${line}" && VALID+=( "${line}" )
        done < "${file}"
    fi
    return 0
}

# _keep_line LINE: a plausible v1 history line
_keep_line() { (( ${#1} <= MAXLINE )) && [[ "$1" == '{"v":1,"run":"'*'}' ]]; }

# _bound_valid: keep the last KEEP lines of VALID, then the newest lines whose bytes fit in CAP
_bound_valid() {
    local -i total=0 i
    (( ${#VALID} > KEEP )) && VALID=( "${(@)VALID[-KEEP,-1]}" )
    for (( i = ${#VALID}; i >= 1; i-- )); do
        total+=$(( ${#VALID[i]} + 1 ))
        (( total > CAP )) && break
    done
    (( i >= 1 )) && VALID=( "${(@)VALID[i+1,-1]}" )
    return 0
}

# _write_valid OUT: write VALID to OUT through a temporary file in OUT's directory; leave OUT alone when nothing changes
_write_valid() {
    local out="$1" tmp
    tmp="$(mktemp "${out:h}/.${out:t}.XXXXXX" 2>/dev/null)" || return 1
    if (( ${#VALID} )); then print -r -- "${(F)VALID}" > "${tmp}" || { rm -f -- "${tmp}"; return 1; }
    else : > "${tmp}" || { rm -f -- "${tmp}"; return 1; }
    fi
    if [[ -f "${out}" ]] && cmp -s -- "${tmp}" "${out}"; then rm -f -- "${tmp}"; return 0; fi
    mv -f -- "${tmp}" "${out}" || { rm -f -- "${tmp}"; return 1; }
    return 0
}

_cmd_bound() {
    local file="$1"
    [[ -f "${file}" && -s "${file}" ]] || return 0
    VALID=()
    _read_valid "${file}" || return 1
    _bound_valid
    _write_valid "${file}"
}

_cmd_merge() {
    local out="$1" in line id key
    shift
    local -a keys=() sorted=()
    local -A seen=()
    local -i seq=0 readable=0
    VALID=()
    for in in "$@"; do
        [[ -f "${in}" && -r "${in}" && -s "${in}" ]] || continue
        readable+=1
        _read_valid "${in}" || return 1
    done
    (( readable )) || return 0
    for line in "${VALID[@]}"; do
        (( ${+seen[${line}]} )) && continue
        seen[${line}]=1
        id=""
        [[ "${line}" =~ '"run":"([^"]*)"' ]] && id="${match[1]}"
        seq+=1
        keys+=( "${id}"$'\t'"${(l:10::0:)seq}"$'\t'"${line}" )
    done
    sorted=( "${(@o)keys}" )
    VALID=( "${(@)${(@)sorted}#*$'\t'*$'\t'}" )
    _bound_valid
    _write_valid "${out}"
}

_cmd_since() {
    local file="$1" count="$2" out="$3" tmp
    [[ "${count}" == <-> ]] || { _usage; return 2; }
    [[ -f "${file}" ]] || return 0
    tmp="$(mktemp "${out:h}/.${out:t}.XXXXXX" 2>/dev/null)" || return 1
    tail -n +"$(( 10#${count} + 1 ))" -- "${file}" > "${tmp}" || { rm -f -- "${tmp}"; return 1; }
    mv -f -- "${tmp}" "${out}" || { rm -f -- "${tmp}"; return 1; }
}

_cmd_check() {
    local file="$1"
    local -i size=0
    [[ -f "${file}" ]] && size=$(wc -c < "${file}")
    print -r -- "test run history: ${size} bytes (limit ${LIMIT})"
    if (( size > LIMIT )); then
        print -r -- "::error::the test run history is ${size} bytes, above the limit of ${LIMIT}"
        return 1
    fi
    return 0
}

main() {
    while (( $# )); do
        case "$1" in
            --cap|--maxline|--keep|--limit)
                (( $# >= 2 )) && _pos_int "$2" || { _usage; return 2; }
                case "$1" in
                    --cap) CAP=$(( 10#$2 )) ;;
                    --maxline) MAXLINE=$(( 10#$2 )) ;;
                    --keep) KEEP=$(( 10#$2 )) ;;
                    --limit) LIMIT=$(( 10#$2 )) ;;
                esac
                shift 2 ;;
            --*) _usage; return 2 ;;
            *) break ;;
        esac
    done
    (( $# )) || { _usage; return 2; }
    local sub="$1"; shift
    case "${sub}" in
        bound) (( $# == 1 )) || { _usage; return 2; }; _cmd_bound "$@" ;;
        merge) (( $# >= 2 )) || { _usage; return 2; }; _cmd_merge "$@" ;;
        since) (( $# == 3 )) || { _usage; return 2; }; _cmd_since "$@" ;;
        check) (( $# == 1 )) || { _usage; return 2; }; _cmd_check "$@" ;;
        *) _usage; return 2 ;;
    esac
}

main "$@"
exit $?
