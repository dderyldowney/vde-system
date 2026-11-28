#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-report.zsh - Report on the local test-run history (Signet #779, step D)
#
# Reads the append-only history that tests/run-sovereign-tests.zsh appends to: one JSON line per suite per run
# (schema v1). A line that is not exactly the v1 shape is skipped and counted, never guessed. Field values are DATA:
# they are matched with one ERE and printed, never evaluated, expanded as code or passed to another program.
#
#   bin/vde-test-report.zsh [--file PATH] [--runs N] [--top N] [--format text|json]
#
#   exit 0  report printed (also when there is no history yet)
#   exit 2  usage error, or an explicit --file that is missing or unreadable
#===============================================================================

export LC_ALL=C LC_NUMERIC=C

# The repository root, from this script's own location (bin/ sits one level below it). Computed at top level,
# where the script's own file name is still available.
typeset -r VDE_REPORT_ROOT="${${(%):-%x}:A:h:h}"

_report_help() {
    print -r -- 'usage: vde-test-report.zsh [--file PATH] [--runs N] [--top N] [--format text|json]'
    print -r -- ''
    print -r -- 'Reports on the local test-run history that tests/run-sovereign-tests.zsh appends to.'
    print -r -- '  --file PATH   history file. Default: $VDE_TEST_HISTORY_FILE when it is set and not empty or off,'
    print -r -- '                otherwise vde-test-history.jsonl in this repository git common directory.'
    print -r -- '  --runs N      the newest N runs to report on (1..9999, default 20).'
    print -r -- '  --top N       rows in the slowest and flakiest tables (1..999, default 10).'
    print -r -- '  --format F    text (default) or json (one line).'
    print -r -- '  -h, --help    show this help.'
    print -r -- ''
    print -r -- 'Exit 0: report printed, or no history yet. Exit 2: usage error, or an unreadable --file.'
}

_report_usage_error() {
    print -r -- "vde-test-report: $1" >&2
    print -r -- 'usage: vde-test-report.zsh [--file PATH] [--runs N] [--top N] [--format text|json] (-h for help)' >&2
}

# _report_number <value> <min> <max>: REPLY is the value as a whole decimal number when it is one within the range.
_report_number() {
    local v="$1" re='^[0-9]{1,6}$'
    REPLY=''
    [[ "${v}" =~ $re ]] || return 1
    REPLY=$(( 10#${v} ))
    (( REPLY >= $2 && REPLY <= $3 )) || return 1
}

# _json_string <string>: REPLY is the string as it is written inside a JSON string (backslash, quote and control
# characters escaped).
_json_string() {
    local s="$1"
    local -i cc
    s="${s//\\/\\\\}"
    s="${s//\"/\\\"}"
    if [[ "${s}" == *[[:cntrl:]]* ]]; then
        for (( cc = 1; cc < 32; cc++ )); do
            [[ "${s}" == *"${(#)cc}"* ]] && s="${s//${(#)cc}/$(printf '\\u%04x' "${cc}")}"
        done
        s="${s//${(#)127}/\\u007f}"
    fi
    REPLY="${s}"
}

main() {
    emulate -L zsh

    local file='' format=text re x word pct_txt tmin='' tmax='' sep='' out='' fjson=''
    local m1 m2 num1 num2 line
    local -i have_file=0 runs=20 top=10 w s p r k t h best nwin nrec nskip S total dirty_runs
    local -i nr fl fa cc
    local -i nr_ids lo hi mid
    local -F sumv mx mf1 mf2 first_sum second_sum pct
    local -a lines ids window rrun rts rdirty rsuite rsecs rres rwin rsidx names
    local -a psum pmax pcnt pflaky pfail wsecs wflaky wfail wdirty
    local -a s_mean s_max s_runs s_flaky s_fail used slow flak

    #--- arguments -------------------------------------------------------------------------------------------------
    while (( $# > 0 )); do
        case "$1" in
            -h|--help)
                _report_help
                return 0
                ;;
            --file)
                (( $# >= 2 )) || { _report_usage_error '--file needs a path'; return 2; }
                file="$2"
                have_file=1
                shift 2
                ;;
            --runs)
                (( $# >= 2 )) || { _report_usage_error '--runs needs a number'; return 2; }
                _report_number "$2" 1 9999 || { _report_usage_error '--runs must be a whole number from 1 to 9999'; return 2; }
                runs=${REPLY}
                shift 2
                ;;
            --top)
                (( $# >= 2 )) || { _report_usage_error '--top needs a number'; return 2; }
                _report_number "$2" 1 999 || { _report_usage_error '--top must be a whole number from 1 to 999'; return 2; }
                top=${REPLY}
                shift 2
                ;;
            --format)
                (( $# >= 2 )) || { _report_usage_error '--format needs text or json'; return 2; }
                case "$2" in
                    text|json) format="$2" ;;
                    *) _report_usage_error '--format must be text or json'; return 2 ;;
                esac
                shift 2
                ;;
            *)
                _report_usage_error "unknown argument: $1"
                return 2
                ;;
        esac
    done

    #--- which history file ------------------------------------------------------------------------------------------
    if (( ! have_file )); then
        if [[ -n "${VDE_TEST_HISTORY_FILE:-}" && "${VDE_TEST_HISTORY_FILE}" != off ]]; then
            file="${VDE_TEST_HISTORY_FILE}"
        else
            local common=''
            common="$(cd -- "${VDE_REPORT_ROOT}" && git rev-parse --git-common-dir 2>/dev/null)" || common=''
            if [[ -z "${common}" ]]; then
                print -u2 -r -- 'vde-test-report: no git repository to find the default history in; pass --file PATH'
                return 2
            fi
            [[ "${common}" == /* ]] || common="${VDE_REPORT_ROOT}/${common}"
            file="${common:A}/vde-test-history.jsonl"
        fi
    fi

    #--- missing, unreadable or empty -----------------------------------------------------------------------------
    if [[ ! -e "${file}" ]]; then
        if (( have_file )); then
            print -u2 -r -- "vde-test-report: no such history file: ${file}"
            return 2
        fi
        _no_history "${file}" "${format}"
        return 0
    fi
    if [[ ! -f "${file}" || ! -r "${file}" ]]; then
        print -u2 -r -- "vde-test-report: cannot read history file: ${file}"
        return 2
    fi
    if [[ ! -s "${file}" ]]; then
        _no_history "${file}" "${format}"
        return 0
    fi

    #--- read the whole file once and parse the v1 shape --------------------------------------------------------
    # Groups: 1 run, 2 ts, 3 tree, 4 dirty, 5 suite (escaped), 6 one piece of the suite, 7 the escape inside it,
    # 8 seconds, 9 containers, 10 result, 11 flaky. Only the JSON escapes are accepted (\" \\ \/ \b \f \n \r \t
    # \uXXXX) and control characters never raw, so every printed field is one clean line and the JSON output is valid.
    re='^\{"v":1,"run":"([^"\\[:cntrl:]]+)","ts":"([^"\\[:cntrl:]]*)","tree":"([^"\\[:cntrl:]]*)","dirty":(true|false),"suite":"(([^"\\[:cntrl:]]|\\(["\\/bfnrt]|u[0-9a-fA-F]{4}))*)","seconds":([0-9]+\.[0-9]),"containers":"([^"\\[:cntrl:]]*)","result":"(pass|fail|flaky)","flaky":(true|false)\}$'
    lines=( "${(@f)$(<${file})}" )
    nskip=0
    for line in "${lines[@]}"; do
        if [[ "${line}" =~ $re ]]; then
            rrun+=( "${match[1]}" )
            rts+=( "${match[2]}" )
            rdirty+=( "${match[4]}" )
            rsuite+=( "${match[5]}" )
            rsecs+=( "${match[8]}" )
            rres+=( "${match[10]}" )
        else
            (( nskip += 1 ))
        fi
    done
    nrec=${#rrun}

    #--- the window: the newest N distinct run ids (run ids start with the UTC start time, so they sort in time) ---
    ids=( ${(uO)rrun} )
    window=( "${(@)ids[1,runs]}" )
    nwin=${#window}
    nr_ids=${#ids}

    # Window index of every record (1 = newest run, 0 = outside the window). The window is sorted newest first, so a
    # binary search finds it; a linear search would make a long history with a large window quadratic.
    for (( r = 1; r <= nrec; r++ )); do
        x="${rrun[r]}"
        lo=1; hi=${nwin}; rwin[r]=0
        while (( lo <= hi )); do
            mid=$(( (lo + hi) / 2 ))
            if [[ "${window[mid]}" == "${x}" ]]; then
                rwin[r]=${mid}
                break
            elif [[ "${window[mid]}" > "${x}" ]]; then
                lo=$(( mid + 1 ))
            else
                hi=$(( mid - 1 ))
            fi
        done
    done

    # Suite index of every window record, through an array (suite names may hold any escaped character).
    for (( r = 1; r <= nrec; r++ )); do
        if (( rwin[r] == 0 )); then
            rsidx[r]=0
            continue
        fi
        x="${rsuite[r]}"
        s=${names[(Ie)${x}]}
        if (( s == 0 )); then
            names+=( "${x}" )
            s=${#names}
        fi
        rsidx[r]=${s}
    done
    S=${#names}

    # Per (window run, suite) cells, index (w - 1) * S + s; and per window run totals.
    total=$(( nwin * S ))
    for (( p = 1; p <= total; p++ )); do
        psum[p]=0; pmax[p]=0; pcnt[p]=0; pflaky[p]=0; pfail[p]=0
    done
    for (( w = 1; w <= nwin; w++ )); do
        wsecs[w]=0; wflaky[w]=0; wfail[w]=0; wdirty[w]=0
    done
    for (( r = 1; r <= nrec; r++ )); do
        w=${rwin[r]}
        (( w > 0 )) || continue
        p=$(( (w - 1) * S + rsidx[r] ))
        psum[p]=$(( psum[p] + rsecs[r] ))
        if (( psum[p] > pmax[p] )); then pmax[p]=${psum[p]}; fi
        (( pcnt[p] += 1 ))
        if [[ "${rres[r]}" == flaky ]]; then
            pflaky[p]=1
            (( wflaky[w] += 1 ))
        fi
        if [[ "${rres[r]}" == fail ]]; then
            pfail[p]=1
            (( wfail[w] += 1 ))
        fi
        wsecs[w]=$(( wsecs[w] + rsecs[r] ))
        if [[ "${rdirty[r]}" == true ]]; then wdirty[w]=1; fi
        if [[ -z "${tmin}" || "${rts[r]}" < "${tmin}" ]]; then tmin="${rts[r]}"; fi
        if [[ -z "${tmax}" || "${rts[r]}" > "${tmax}" ]]; then tmax="${rts[r]}"; fi
    done
    dirty_runs=0
    for (( w = 1; w <= nwin; w++ )); do
        (( dirty_runs += wdirty[w] ))
    done

    # Per suite: runs it appears in, mean and max of its per-run seconds, and its flaky and fail runs.
    for (( s = 1; s <= S; s++ )); do
        nr=0; sumv=0; mx=0; fl=0; fa=0
        for (( w = 1; w <= nwin; w++ )); do
            p=$(( (w - 1) * S + s ))
            (( pcnt[p] > 0 )) || continue
            (( nr += 1 ))
            sumv=$(( sumv + psum[p] ))
            if (( psum[p] > mx )); then mx=${psum[p]}; fi
            (( fl += pflaky[p] ))
            (( fa += pfail[p] ))
        done
        s_runs[s]=${nr}
        s_mean[s]=$(( sumv / nr ))
        s_max[s]=${mx}
        s_flaky[s]=${fl}
        s_fail[s]=${fa}
    done

    # Slowest: mean descending, then name ascending. Selection by index, so no name is ever used as a key.
    used=()
    for (( s = 1; s <= S; s++ )); do used[s]=0; done
    slow=()
    for (( k = 1; k <= top && k <= S; k++ )); do
        best=0
        for (( s = 1; s <= S; s++ )); do
            (( used[s] )) && continue
            if (( best == 0 )); then best=${s}; continue; fi
            if (( s_mean[s] > s_mean[best] )); then best=${s}; continue; fi
            if (( s_mean[s] == s_mean[best] )) && [[ "${names[s]}" < "${names[best]}" ]]; then best=${s}; fi
        done
        used[best]=1
        slow+=( "${best}" )
    done

    # Flakiest: flaky runs descending, then fail runs descending, then name ascending; only suites with either.
    for (( s = 1; s <= S; s++ )); do used[s]=0; done
    flak=()
    for (( k = 1; k <= top; k++ )); do
        best=0
        for (( s = 1; s <= S; s++ )); do
            (( used[s] )) && continue
            (( s_flaky[s] == 0 && s_fail[s] == 0 )) && continue
            if (( best == 0 )); then best=${s}; continue; fi
            if (( s_flaky[s] > s_flaky[best] )); then best=${s}; continue; fi
            if (( s_flaky[s] < s_flaky[best] )); then continue; fi
            if (( s_fail[s] > s_fail[best] )); then best=${s}; continue; fi
            if (( s_fail[s] == s_fail[best] )) && [[ "${names[s]}" < "${names[best]}" ]]; then best=${s}; fi
        done
        (( best == 0 )) && break
        used[best]=1
        flak+=( "${best}" )
    done

    #--- output -------------------------------------------------------------------------------------------------
    if [[ "${format}" == json ]]; then
        _json_string "${file}"
        fjson="${REPLY}"
        out="{\"file\":\"${fjson}\",\"runs\":${nwin},\"recorded_runs\":${nr_ids},\"skipped_lines\":${nskip},\"slowest\":["
        sep=''
        for s in "${slow[@]}"; do
            printf -v num1 '%.1f' "${s_mean[s]}"
            printf -v num2 '%.1f' "${s_max[s]}"
            out+="${sep}{\"suite\":\"${names[s]}\",\"mean\":${num1},\"max\":${num2},\"runs\":${s_runs[s]}}"
            sep=','
        done
        out+='],"flakiest":['
        sep=''
        for s in "${flak[@]}"; do
            out+="${sep}{\"suite\":\"${names[s]}\",\"flaky\":${s_flaky[s]},\"fail\":${s_fail[s]},\"runs\":${s_runs[s]}}"
            sep=','
        done
        out+='],"trend":['
        sep=''
        for (( t = 1; t <= nwin; t++ )); do
            w=$(( nwin + 1 - t ))
            printf -v num1 '%.1f' "${wsecs[w]}"
            out+="${sep}{\"run\":\"${window[w]}\",\"seconds\":${num1},\"flaky\":${wflaky[w]},\"fail\":${wfail[w]}}"
            sep=','
        done
        out+=']}'
        print -r -- "${out}"
        return 0
    fi

    print -r -- 'VDE test run history'
    print -r -- "file: ${file}"
    print -r -- "runs in window: ${nwin} of ${nr_ids} recorded"
    if (( nwin > 0 )); then print -r -- "window dates: ${tmin} to ${tmax}"; fi
    print -r -- "window runs on a dirty tree: ${dirty_runs}"
    print -r -- "lines skipped as unreadable: ${nskip}"

    print -r -- ''
    print -r -- "(1) SLOWEST SUITES (top ${top}: mean seconds over the runs in which the suite appears)"
    if (( ${#slow} == 0 )); then
        print -r -- 'none'
    else
        printf '%8s %8s %5s  %s\n' mean max runs suite
        for s in "${slow[@]}"; do
            printf '%8.1f %8.1f %5d  %s\n' "${s_mean[s]}" "${s_max[s]}" "${s_runs[s]}" "${names[s]}"
        done
    fi

    print -r -- ''
    print -r -- "(2) FLAKIEST SUITES (top ${top}: runs in the window with a flaky or a failed result)"
    if (( ${#flak} == 0 )); then
        print -r -- 'none'
    else
        printf '%5s %5s %5s  %s\n' flaky fail runs suite
        for s in "${flak[@]}"; do
            printf '%5d %5d %5d  %s\n' "${s_flaky[s]}" "${s_fail[s]}" "${s_runs[s]}" "${names[s]}"
        done
    fi

    print -r -- ''
    print -r -- '(3) RUN TIME TREND (oldest first: the sum of the suite seconds of each run)'
    printf '%-30s %9s %6s %6s\n' run seconds flaky fail
    for (( t = 1; t <= nwin; t++ )); do
        w=$(( nwin + 1 - t ))
        printf '%-30s %9.1f %6d %6d\n' "${window[w]}" "${wsecs[w]}" "${wflaky[w]}" "${wfail[w]}"
    done
    if (( nwin < 4 )); then
        print -r -- 'trend: not enough runs (need 4)'
    else
        h=$(( nwin / 2 ))
        first_sum=0; second_sum=0
        for (( t = 1; t <= nwin; t++ )); do
            w=$(( nwin + 1 - t ))
            if (( t <= h )); then
                first_sum=$(( first_sum + wsecs[w] ))
            else
                second_sum=$(( second_sum + wsecs[w] ))
            fi
        done
        mf1=$(( first_sum / h ))
        mf2=$(( second_sum / (nwin - h) ))
        printf -v m1 '%.1f' "${mf1}"
        printf -v m2 '%.1f' "${mf2}"
        if (( mf1 > 0 )); then
            pct=$(( (mf2 - mf1) * 100.0 / mf1 ))
            printf -v pct_txt '%+.1f%%' "${pct}"
            if (( pct > 5.0 )); then
                word=slower
            elif (( pct < -5.0 )); then
                word=faster
            else
                word=steady
            fi
        else
            pct_txt='n/a'
            if (( mf2 > 0 )); then word=slower; else word=steady; fi
        fi
        print -r -- "trend: first half mean ${m1} s over ${h} runs, second half mean ${m2} s over $(( nwin - h )) runs, change ${pct_txt} ${word}"
    fi
    return 0
}

# _no_history <file> <format>: the report for a history that is missing or empty.
_no_history() {
    local fjson=''
    if [[ "$2" == json ]]; then
        _json_string "$1"
        fjson="${REPLY}"
        print -r -- "{\"file\":\"${fjson}\",\"runs\":0,\"recorded_runs\":0,\"skipped_lines\":0,\"slowest\":[],\"flakiest\":[],\"trend\":[]}"
    else
        print -r -- "No test history yet: $1"
    fi
}

main "$@"
exit $?
