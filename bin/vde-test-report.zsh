#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-report.zsh - Report on the local test-run history (Signet #779, step D)
#
# Reads the append-only history that tests/run-sovereign-tests.zsh appends to: one JSON line per suite per run
# (schema v1). A line that is not exactly the v1 shape is skipped and counted, never guessed. The v1 shape is strict:
# the run id is YYYYMMDDTHHMMSSZ-PID-NONCE, ts is UTC ISO 8601, tree is 40 lowercase hex or "unknown", seconds is a
# JSON number with one decimal and no leading zero, containers is a count, "n/a" or "256+", result is pass, fail or
# flaky, and flaky is true exactly when result is flaky. Field values are DATA: they are matched with one ERE and
# printed, never evaluated, expanded as code or passed to another program.
#
#   bin/vde-test-report.zsh [--file PATH] [--runs N] [--top N] [--format text|json]
#
# The default history is the one of this checkout: the report root must be the top level of its own git repository
# (a copy of this script inside another checkout has no history of its own, so it needs --file PATH).
#
# --format json prints one line with: file, runs, recorded_runs, skipped_lines, slowest, flakiest, trend (one object
# per window run, oldest first) and trend_summary, after trend: first_half_mean and second_half_mean (the mean seconds
# of each half of the window, n.n), change_percent (signed n.n, or null when the first-half mean is 0) and verdict
# (slower, faster, steady or not-enough-runs). A change of exactly 5.0 percent is steady. With fewer than 4 runs the
# means and change_percent are null and verdict is not-enough-runs. The text trend line uses the same numbers.
#
# The delivery-health section (Signet #784, step 3) reports the DORA measures that the run history can show, over the
# window: pipeline duration (mean and longest run, the sum of the suite seconds of a run), change failure rate (the
# runs with at least one failed suite, over all runs of the window; a quarantined failure is a failed suite in the
# history, and a run on a dirty tree counts like any other) and recovery time (from the first failing run of a streak to
# the next run without a failure, in seconds; a streak still open at the newest run is reported as currently failing,
# not as a recovery; only a streak that starts inside the window is measured, so a window that begins in the middle of
# a streak does not count the earlier failures). Deployment frequency and lead time for changes need deployment data,
# which test runs do not hold,
# so they are not reported. In json they are the object dora: pipeline_seconds_mean, pipeline_seconds_max,
# runs_with_failure, change_failure_percent (n.n), recoveries, mean_recovery_seconds (n.n, or null with no recovery)
# and currently_failing (true or false); dora is null when there is no history.
#
#   exit 0  report printed (also when there is no history yet)
#   exit 2  usage error, or an explicit --file that is missing or unreadable
#===============================================================================

export LC_ALL=C LC_NUMERIC=C TZ=UTC
zmodload zsh/datetime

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
    print -r -- '  --format F    text (default) or json (one line; its trend_summary is described in the header).'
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

    local file='' format=text re x word pct_txt pct_json='' tmin='' tmax='' sep='' out='' fjson='' tsum=''
    local m1 m2 num1 num2 line flk='' flg=''
    local -i have_file=0 runs=20 top=10 w s p r k t h best nwin nrec nskip S total dirty_runs
    local -i nr fl fa cc ok=0 tr_ok=0
    local -i nr_ids lo hi mid
    local -F sumv mx mf1 mf2 first_sum second_sum pct pipe_sum=0 pipe_max=0 pipe_mean=0 rec_sum=0 rec_mean=0 cfr=0
    local -i runs_fail=0 n_rec=0 streak_start=0 ep=0 failing=0 in_streak=0
    local back=''
    local dsum='' cfr_txt='' rec_txt='' pipe_txt='' pmax_txt='' fail_txt=''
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
            local common='' toplevel=''
            toplevel="$(cd -- "${VDE_REPORT_ROOT}" && git rev-parse --show-toplevel 2>/dev/null)" || toplevel=''
            common="$(cd -- "${VDE_REPORT_ROOT}" && git rev-parse --git-common-dir 2>/dev/null)" || common=''
            if [[ -z "${common}" || -z "${toplevel}" ]]; then
                print -u2 -r -- 'vde-test-report: no git repository to find the default history in; pass --file PATH'
                return 2
            fi
            if [[ "${toplevel:A}" != "${VDE_REPORT_ROOT:A}" ]]; then
                print -u2 -r -- 'vde-test-report: no history of its own for this checkout; pass --file PATH'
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
    re='^\{"v":1,"run":"([0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{5})","ts":"([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)","tree":"([0-9a-f]{40}|unknown)","dirty":(true|false),"suite":"(([^"\\[:cntrl:]]|\\(["\\/bfnrt]|u[0-9a-fA-F]{4}))*)","seconds":(0\.[0-9]|[1-9][0-9]*\.[0-9]),"containers":"([0-9]+|n/a|256\+)","result":"(pass|fail|flaky)","flaky":(true|false)\}$'
    lines=( "${(@f)$(<${file})}" )
    nskip=0
    for line in "${lines[@]}"; do
        ok=0
        if [[ "${line}" =~ $re ]]; then
            # flaky is true exactly when result is flaky; a line that says otherwise is skipped, not believed
            flk="${match[10]}"
            flg="${match[11]}"
            if [[ "${flk}" == flaky ]]; then
                [[ "${flg}" == true ]] && ok=1
            else
                [[ "${flg}" == false ]] && ok=1
            fi
        fi
        if (( ok )); then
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
    # An empty list of ids must stay an empty window: quoting the empty slice would make a window of one empty run id.
    window=()
    if (( ${#ids} )); then window=( "${(@)ids[1,runs]}" ); fi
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

    #--- trend: the first and second half of the window, computed once for both output formats -----------------------
    tr_ok=0; m1=''; m2=''; pct_txt=''; word=''; pct_json=null
    if (( nwin >= 4 )); then
        tr_ok=1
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
            printf -v pct_json '%.1f' "${pct}"
            # a change of exactly 5.0 percent is steady; the tolerance absorbs floating-point error at the boundary
            if (( pct > 5.0 + 1e-9 )); then
                word=slower
            elif (( pct < -5.0 - 1e-9 )); then
                word=faster
            else
                word=steady
            fi
        else
            pct_txt='n/a'
            pct_json=null
            if (( mf2 > 0 )); then word=slower; else word=steady; fi
        fi
    fi
    if (( tr_ok )); then
        tsum="{\"first_half_mean\":${m1},\"second_half_mean\":${m2},\"change_percent\":${pct_json},\"verdict\":\"${word}\"}"
    else
        tsum='{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"}'
    fi

    #--- delivery health (DORA measures the history can show), oldest run first ------------------------------------------
    for (( t = 1; t <= nwin; t++ )); do
        w=$(( nwin + 1 - t ))
        pipe_sum=$(( pipe_sum + wsecs[w] ))
        if (( wsecs[w] > pipe_max )); then pipe_max=${wsecs[w]}; fi
        # The run id starts with the UTC start time (TZ is UTC for this script), so it is the run's clock. A run id
        # that matches the v1 shape but is not a real date (minute 99, say) has no clock: it still counts as a run and
        # as a failed run, but it can neither start nor end a recovery, so a bad date never reaches the arithmetic.
        # The parser also accepts an impossible date and moves it to a real one (November 31 becomes December 1), so the
        # epoch is written back as a run id and must give the same text, or the run has no usable clock.
        ok=0
        if strftime -r -s ep '%Y%m%dT%H%M%SZ' "${window[w]%%-*}" 2>/dev/null; then
            strftime -s back '%Y%m%dT%H%M%SZ' "${ep}" 2>/dev/null
            if [[ "${back}" == "${window[w]%%-*}" ]]; then ok=1; fi
        fi
        if (( wfail[w] > 0 )); then
            (( runs_fail += 1 ))
            if (( ok && ! in_streak )); then in_streak=1; streak_start=${ep}; fi
        elif (( ok && in_streak )); then
            rec_sum=$(( rec_sum + ep - streak_start ))
            (( n_rec += 1 ))
            in_streak=0
        fi
    done
    # Currently failing: the newest run (window index 1) has a failed suite.
    failing=0
    if (( nwin > 0 && wfail[1] > 0 )); then failing=1; fi
    if (( nwin > 0 )); then
        pipe_mean=$(( pipe_sum / nwin ))
        cfr=$(( runs_fail * 100.0 / nwin ))
    fi
    printf -v pipe_txt '%.1f' "${pipe_mean}"
    printf -v pmax_txt '%.1f' "${pipe_max}"
    printf -v cfr_txt '%.1f' "${cfr}"
    if (( n_rec > 0 )); then
        rec_mean=$(( rec_sum / n_rec ))
        printf -v rec_txt '%.1f' "${rec_mean}"
    else
        rec_txt=null
    fi
    if (( failing )); then fail_txt=true; else fail_txt=false; fi
    if (( nwin == 0 )); then
        dsum=null
    else
    dsum="{\"pipeline_seconds_mean\":${pipe_txt},\"pipeline_seconds_max\":${pmax_txt},\"runs_with_failure\":${runs_fail},\"change_failure_percent\":${cfr_txt},\"recoveries\":${n_rec},\"mean_recovery_seconds\":${rec_txt},\"currently_failing\":${fail_txt}}"
    fi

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
        out+="],\"trend_summary\":${tsum},\"dora\":${dsum}}"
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
    if (( tr_ok )); then
        print -r -- "trend: first half mean ${m1} s over ${h} runs, second half mean ${m2} s over $(( nwin - h )) runs, change ${pct_txt} ${word}"
    else
        print -r -- 'trend: not enough runs (need 4)'
    fi

    print -r -- ''
    print -r -- '(4) DELIVERY HEALTH (the DORA measures that test runs can show)'
    if (( nwin == 0 )); then
        print -r -- 'no readable run in the window: nothing to measure'
        return 0
    fi
    print -r -- "pipeline duration: mean ${pipe_txt} s, longest ${pmax_txt} s over ${nwin} runs"
    print -r -- "change failure rate: ${runs_fail} of ${nwin} runs had a failed suite (${cfr_txt}%)"
    if (( n_rec > 0 )); then
        print -r -- "recovery time: mean ${rec_txt} s over ${n_rec} recovered failure(s), from the first failing run to the next run without a failure"
    else
        print -r -- 'recovery time: no recovery in the window'
    fi
    if (( failing )); then print -r -- 'currently failing: yes (the newest run has a failed suite)'; else print -r -- 'currently failing: no'; fi
    print -r -- 'deployment frequency and lead time: not measured here (they need deployment data, not test runs)'
    return 0
}

# _no_history <file> <format>: the report for a history that is missing or empty.
_no_history() {
    local fjson=''
    if [[ "$2" == json ]]; then
        _json_string "$1"
        fjson="${REPLY}"
        print -r -- "{\"file\":\"${fjson}\",\"runs\":0,\"recorded_runs\":0,\"skipped_lines\":0,\"slowest\":[],\"flakiest\":[],\"trend\":[],\"trend_summary\":{\"first_half_mean\":null,\"second_half_mean\":null,\"change_percent\":null,\"verdict\":\"not-enough-runs\"},\"dora\":null}"
    else
        print -r -- "No test history yet: $1"
    fi
}

main "$@"
exit $?
