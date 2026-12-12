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
# The gate-step section (Signet #837, section (5) GATE STEPS) reads the gate history: one JSON line per gate step, written
# by the gate to vde-gate-history.jsonl next to the suite history (VDE_GATE_HISTORY_FILE names another file; "off" means
# none; an empty value counts as unset). Per step it gives the mean and the longest seconds over the runs in which the
# step appears, and the number of those runs, slowest mean first, top N. A step is counted once per run, with the sum of
# its seconds in that run, the same way sections (1) and (2) count suites. Its window is the newest N distinct run ids of
# the gate history itself, taken in FILE order (first appearance; append order is start order, so same-second runs keep
# their order), not the suite history's window: the two histories are read independently, so no gate number can change a
# suite number. A gate line's tree is 40 or 64 lowercase hex (SHA-1 or SHA-256) or "unknown"; a line with an empty step is
# skipped and counted. Fast and full rows are kept apart: when both tiers are in the window each row is named
# "<step> (fast)" or "<step> (full)" (text and json), otherwise the step name is used as written. In json the same rows are
# the key gate_steps (top N, slowest mean first). Each step also has a
# trend: the section (3) rule over the step's own series (the seconds of each run in which it appears, oldest first; minimum
# 4 runs, otherwise "trend <step>: not enough runs (need 4)"). Text prints one trend line per step under the table; json
# gives each gate_steps element a trend object (first_half_mean, second_half_mean, change_percent, verdict, with the same
# null convention as trend_summary). The key is present
# only when a gate history is readable and non-empty, so the json of a report without one is byte-identical to before
# (the strict shape of the existing json tests). A malformed gate line is skipped and counted: text section 5 prints
# "gate lines skipped as unreadable: N", and json gives gate_lines_skipped:N only when N > 0. A gate history that is absent
# or empty is shown as "(none recorded)"; one that exists but cannot be read (for example a directory) is shown as
# "gate history unreadable: <path>", and json gives gate_history_unreadable:true only then. With no suite history the
# report is the "No test history yet" line; a readable gate history is then printed after it in section (5) (text) and
# as gate_steps (json), and with no gate history at all the output is exactly as before.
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
    print -r -- '  gate steps    section (5) reads vde-gate-history.jsonl next to the history file (VDE_GATE_HISTORY_FILE: a path, or off).'
    print -r -- '                each step there also gets a trend line (the section 3 rule over the runs in which it appears).'
    print -r -- '                fast and full rows are labelled "<step> (fast)" and "<step> (full)" when both tiers are in the window.'
    print -r -- '                a gate history that exists but cannot be read is reported as unreadable; a gate history is'
    print -r -- '                still shown when there is no suite history yet.'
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

# _report_trend_calc <array>: the section (3) rule over the values of the named array, oldest first. Sets the globals
# T_OK (1 when there are at least 4 values, else 0), T_H (the count of the first half), T_N2 (the count of the second
# half), T_M1 and T_M2 (the half means, n.n), T_PCT (the signed change, n.n%, or n/a when the first-half mean is 0),
# T_PJSON (the change for json, n.n, or null) and T_WORD (slower, faster, steady or not-enough-runs). The first half is
# the first n/2 values. A change of exactly 5.0 percent is steady.
_report_trend_calc() {
    emulate -L zsh
    local -a vals
    local -i n t
    local -F first_sum=0 second_sum=0 mf1 mf2 pct
    vals=( "${(@P)1}" )
    n=${#vals}
    T_OK=0; T_H=0; T_N2=0; T_M1=''; T_M2=''; T_PCT='n/a'; T_PJSON=null; T_WORD=not-enough-runs
    (( n >= 4 )) || return 0
    T_OK=1
    T_H=$(( n / 2 ))
    T_N2=$(( n - T_H ))
    for (( t = 1; t <= n; t++ )); do
        if (( t <= T_H )); then
            first_sum=$(( first_sum + vals[t] ))
        else
            second_sum=$(( second_sum + vals[t] ))
        fi
    done
    mf1=$(( first_sum / T_H ))
    mf2=$(( second_sum / T_N2 ))
    printf -v T_M1 '%.1f' "${mf1}"
    printf -v T_M2 '%.1f' "${mf2}"
    if (( mf1 > 0 )); then
        pct=$(( (mf2 - mf1) * 100.0 / mf1 ))
        printf -v T_PCT '%+.1f%%' "${pct}"
        printf -v T_PJSON '%.1f' "${pct}"
        # a change of exactly 5.0 percent is steady; the tolerance absorbs floating-point error at the boundary
        if (( pct > 5.0 + 1e-9 )); then
            T_WORD=slower
        elif (( pct < -5.0 - 1e-9 )); then
            T_WORD=faster
        else
            T_WORD=steady
        fi
    else
        T_PCT='n/a'
        T_PJSON=null
        if (( mf2 > 0 )); then T_WORD=slower; else T_WORD=steady; fi
    fi
}

# _report_trend_json: REPLY is the trend object of the last _report_trend_calc, as written in json (null values when
# there are not enough runs).
_report_trend_json() {
    if (( T_OK )); then
        REPLY="{\"first_half_mean\":${T_M1},\"second_half_mean\":${T_M2},\"change_percent\":${T_PJSON},\"verdict\":\"${T_WORD}\"}"
    else
        REPLY='{"first_half_mean":null,"second_half_mean":null,"change_percent":null,"verdict":"not-enough-runs"}'
    fi
}

# _report_gate_read <runs> <top>: reads G_FILE (the gate history) for section (5) and the json key gate_steps. Sets
# G_STEPS (the step names as written in the file, still JSON-escaped), G_SMEAN, G_SMAX and G_SRUNS (parallel arrays by
# step index), G_TTXT (the text trend line of each step, by step index), G_TJSON (its json trend object, by step index),
# G_ORDER (step indexes, slowest mean first, top N), G_NWIN (the runs in the window) and G_SKIP (malformed lines).
# A missing, empty or unreadable file leaves every array empty.
_report_gate_read() {
    emulate -L zsh
    local -i runs="$1" top="$2" n s w r k nw nr S best nid both=0
    local -F sumv mx
    local re='^\{"v":1,"run":"([0-9]{8}T[0-9]{6}Z-[0-9]+-[0-9]{5})","ts":"([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z)","tree":"([0-9a-f]{40}|[0-9a-f]{64}|unknown)","dirty":(true|false),"tier":"(full|fast)","step":"(([^"\\[:cntrl:]]|\\(["\\/bfnrt]|u[0-9a-fA-F]{4}))*)","seconds":(0\.[0-9]|[1-9][0-9]*\.[0-9]),"result":"(pass|fail)"\}$'
    local line x id key tr dn
    local -a lines fa names stiers used grun gtier gstep gsecs tvals
    local -A win seen intier sidx cell cellcnt

    typeset -ga G_STEPS=() G_SMEAN=() G_SMAX=() G_SRUNS=() G_ORDER=() G_TTXT=() G_TJSON=()
    typeset -gi G_SKIP=0 G_NWIN=0 G_PRESENT=0 G_UNREADABLE=0
    [[ -n "${G_FILE}" ]] || return 0
    if [[ ! -f "${G_FILE}" || ! -r "${G_FILE}" ]]; then
        # present but not a readable file (for example a directory) is reported as unreadable; absent is not
        [[ -e "${G_FILE}" ]] && G_UNREADABLE=1
        return 0
    fi
    [[ -s "${G_FILE}" ]] || return 0
    G_PRESENT=1

    #--- parse: groups 1 run, 5 tier, 6 step (escaped), 9 seconds; a line that is not exactly the v1 shape, or whose step is
    #--- empty (an empty step is never a key), is skipped and counted
    lines=( "${(@f)$(<"${G_FILE}")}" )
    for line in "${lines[@]}"; do
        if [[ "${line}" =~ $re ]] && [[ -n "${match[6]}" ]]; then
            # The gate's build cache readings ("pol-cache before: <size>") are readings, not timed steps: not rows, not trends.
            [[ "${match[6]}" == 'pol-cache '* ]] && continue
            grun+=( "${match[1]}" )
            gtier+=( "${match[5]}" )
            gstep+=( "${match[6]}" )
            gsecs+=( "${match[9]}" )
        else
            (( G_SKIP += 1 ))
        fi
    done

    #--- the window: the newest N distinct run ids in FILE order (the order runs were started and appended), not text order;
    #--- same-second runs therefore keep their file order
    for id in "${grun[@]}"; do
        if [[ -z "${seen[$id]:-}" ]]; then seen[$id]=1; fa+=( "${id}" ); fi
    done
    nid=${#fa}
    G_NWIN=$(( nid < runs ? nid : runs ))
    nw=${G_NWIN}
    for (( n = 1; n <= nw; n++ )); do win[${fa[nid + 1 - n]}]=${n}; done

    #--- per (tier, step, window run) cells: the sum of the seconds and the number of records; fast and full stay apart
    for (( r = 1; r <= ${#grun}; r++ )); do
        id="${grun[r]}"
        w=${win[$id]:-0}
        (( w > 0 )) || continue
        tr="${gtier[r]}"
        intier[$tr]=1
        x="${tr}|${gstep[r]}"
        s=${sidx[$x]:-0}
        if (( s == 0 )); then
            names+=( "${gstep[r]}" ); stiers+=( "${tr}" )
            s=${#names}
            sidx[$x]=${s}
        fi
        key="${s}:${w}"
        cell[$key]=$(( ${cell[$key]:-0} + gsecs[r] ))
        cellcnt[$key]=$(( ${cellcnt[$key]:-0} + 1 ))
    done
    # both tiers in the window: every row is labelled "<step> (fast)" or "<step> (full)"; one tier: names stay as written
    if [[ -n "${intier[fast]:-}" && -n "${intier[full]:-}" ]]; then both=1; fi

    #--- per step: the runs it appears in, its mean and longest per-run seconds
    S=${#names}
    for (( s = 1; s <= S; s++ )); do
        nr=0; sumv=0; mx=0; tvals=()
        dn="${names[s]}"
        if (( both )); then dn="${names[s]} (${stiers[s]})"; fi
        for (( w = 1; w <= nw; w++ )); do
            key="${s}:${w}"
            [[ -n "${cellcnt[$key]:-}" ]] || continue
            (( nr += 1 ))
            sumv=$(( sumv + cell[$key] ))
            if (( cell[$key] > mx )); then mx=${cell[$key]}; fi
        done
        G_STEPS+=( "${dn}" )
        G_SRUNS+=( ${nr} )
        G_SMEAN+=( $(( sumv / nr )) )
        G_SMAX+=( ${mx} )

        #--- trend: the section (3) rule over this step's own series, oldest first (the runs in which it appears)
        for (( w = nw; w >= 1; w-- )); do
            key="${s}:${w}"
            if [[ -n "${cellcnt[$key]:-}" ]]; then tvals+=( "${cell[$key]}" ); fi
        done
        _report_trend_calc tvals
        _report_trend_json
        G_TJSON+=( "${REPLY}" )
        if (( T_OK )); then
            G_TTXT+=( "trend ${dn}: first half mean ${T_M1} s over ${T_H} runs, second half mean ${T_M2} s over ${T_N2} runs, change ${T_PCT} ${T_WORD}" )
        else
            G_TTXT+=( "trend ${dn}: not enough runs (need 4)" )
        fi
    done

    #--- order: mean descending, then name ascending; selection by index, as the suite tables do
    used=()
    for (( s = 1; s <= S; s++ )); do used[s]=0; done
    for (( k = 1; k <= top && k <= S; k++ )); do
        best=0
        for (( s = 1; s <= S; s++ )); do
            (( used[s] )) && continue
            if (( best == 0 )); then best=${s}; continue; fi
            if (( G_SMEAN[s] > G_SMEAN[best] )); then best=${s}; continue; fi
            if (( G_SMEAN[s] == G_SMEAN[best] )) && [[ "${G_STEPS[s]}" < "${G_STEPS[best]}" ]]; then best=${s}; fi
        done
        used[best]=1
        G_ORDER+=( "${best}" )
    done
}

# _report_gate_text <top>: section (5) of the text report, after section (4).
_report_gate_text() {
    emulate -L zsh
    local -i s
    print -r -- ''
    print -r -- "(5) GATE STEPS (top $1: mean seconds per step over the runs in which it appears, ${G_NWIN} gate runs in the window)"
    print -r -- "gate lines skipped as unreadable: ${G_SKIP}"
    if (( ${#G_ORDER} == 0 )); then
        if (( G_UNREADABLE )); then
            print -r -- "gate history unreadable: ${G_FILE}"
        else
            print -r -- '(none recorded)'
        fi
        return 0
    fi
    printf '%8s %8s %5s  %s\n' mean max runs step
    for s in "${G_ORDER[@]}"; do
        printf '%8.1f %8.1f %5d  %s\n' "${G_SMEAN[s]}" "${G_SMAX[s]}" "${G_SRUNS[s]}" "${G_STEPS[s]}"
    done
    for s in "${G_ORDER[@]}"; do
        print -r -- "${G_TTXT[s]}"
    done
}

# _report_gate_json: REPLY is the body of the json key gate_steps (without the key), the rows in G_ORDER order.
_report_gate_json() {
    emulate -L zsh
    local -i s
    local num1 num2 out='' sep=''
    for s in "${G_ORDER[@]}"; do
        printf -v num1 '%.1f' "${G_SMEAN[s]}"
        printf -v num2 '%.1f' "${G_SMAX[s]}"
        out+="${sep}{\"step\":\"${G_STEPS[s]}\",\"mean\":${num1},\"max\":${num2},\"runs\":${G_SRUNS[s]},\"trend\":${G_TJSON[s]}}"
        sep=','
    done
    REPLY="${out}"
}

# _report_gate_keys: REPLY is the json text to append after dora (may be empty): gate_steps only when a gate history was
# read; gate_lines_skipped:N only when N > 0; gate_history_unreadable:true only when the gate history is unreadable.
# With none of them REPLY is empty, so the json of a report without a gate history is byte-identical to before.
_report_gate_keys() {
    emulate -L zsh
    REPLY=''
    if (( G_PRESENT )); then
        _report_gate_json
        REPLY=",\"gate_steps\":[${REPLY}]"
    fi
    if (( G_SKIP > 0 )); then REPLY+=",\"gate_lines_skipped\":${G_SKIP}"; fi
    if (( G_UNREADABLE )); then REPLY+=',"gate_history_unreadable":true'; fi
}

main() {
    emulate -L zsh

    local file='' format=text re x word pct_txt tmin='' tmax='' sep='' out='' fjson='' tsum=''
    local m1 m2 num1 num2 line flk='' flg=''
    local -i have_file=0 runs=20 top=10 w s p r k t h best nwin nrec nskip S total dirty_runs
    local -i nr fl fa cc ok=0 tr_ok=0
    local -i nr_ids lo hi mid
    local -F sumv mx pipe_sum=0 pipe_max=0 pipe_mean=0 rec_sum=0 rec_mean=0 cfr=0
    local -i runs_fail=0 n_rec=0 streak_start=0 ep=0 failing=0 in_streak=0
    local back='' gjson=''
    local dsum='' cfr_txt='' rec_txt='' pipe_txt='' pmax_txt='' fail_txt=''
    local -a lines ids window rrun rts rdirty rsuite rsecs rres rwin rsidx names tv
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

    #--- the gate history (section 5): VDE_GATE_HISTORY_FILE when set and not empty ("off" = none), else next to the suite history
    typeset -g G_FILE=''
    if [[ -n "${VDE_GATE_HISTORY_FILE:-}" ]]; then
        G_FILE="${VDE_GATE_HISTORY_FILE}"
    else
        G_FILE="${file:h}/vde-gate-history.jsonl"
    fi
    if [[ "${G_FILE}" == off ]]; then G_FILE=''; fi

    #--- missing, unreadable or empty -----------------------------------------------------------------------------
    if [[ ! -e "${file}" ]]; then
        if (( have_file )); then
            print -u2 -r -- "vde-test-report: no such history file: ${file}"
            return 2
        fi
        _no_history "${file}" "${format}" "${runs}" "${top}"
        return 0
    fi
    if [[ ! -f "${file}" || ! -r "${file}" ]]; then
        print -u2 -r -- "vde-test-report: cannot read history file: ${file}"
        return 2
    fi
    if [[ ! -s "${file}" ]]; then
        _no_history "${file}" "${format}" "${runs}" "${top}"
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
    tv=()
    for (( t = 1; t <= nwin; t++ )); do
        w=$(( nwin + 1 - t ))
        tv+=( "${wsecs[w]}" )
    done
    _report_trend_calc tv
    tr_ok=${T_OK}; h=${T_H}; m1=${T_M1}; m2=${T_M2}; pct_txt=${T_PCT}; word=${T_WORD}
    _report_trend_json
    tsum="${REPLY}"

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
    _report_gate_read "${runs}" "${top}"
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
        # gate keys (gate_steps and the skip and unreadable markers) are added only when they hold: see _report_gate_keys
        _report_gate_keys
        gjson="${REPLY}"
        out+="],\"trend_summary\":${tsum},\"dora\":${dsum}${gjson}}"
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
        _report_gate_text "${top}"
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
    _report_gate_text "${top}"
    return 0
}

# _no_history <file> <format> <runs> <top>: the report for a history that is missing or empty. A gate history that is
# present (or unreadable) is still reported in section (5) and in the json gate keys, so a gate-only history is not hidden.
_no_history() {
    local fjson='' gjson=''
    _report_gate_read "$3" "$4"
    if [[ "$2" == json ]]; then
        _json_string "$1"
        fjson="${REPLY}"
        _report_gate_keys
        gjson="${REPLY}"
        print -r -- "{\"file\":\"${fjson}\",\"runs\":0,\"recorded_runs\":0,\"skipped_lines\":0,\"slowest\":[],\"flakiest\":[],\"trend\":[],\"trend_summary\":{\"first_half_mean\":null,\"second_half_mean\":null,\"change_percent\":null,\"verdict\":\"not-enough-runs\"},\"dora\":null${gjson}}"
    else
        print -r -- "No test history yet: $1"
        if (( G_PRESENT || G_UNREADABLE )); then _report_gate_text "$4"; fi
    fi
}

main "$@"
exit $?
