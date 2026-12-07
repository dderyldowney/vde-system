#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-test-summary.zsh - Markdown summary of one test run (Signet #784, step 2)
#
# Reads the JUnit XML file that tests/run-sovereign-tests.zsh writes (VDE_TEST_JUNIT_FILE) and prints GitHub-flavoured
# Markdown for the CI job summary:
#
#   bin/vde-test-summary.zsh [--junit PATH] [--top N] [--budget SECONDS] >> "$GITHUB_STEP_SUMMARY"
#
# --junit PATH     the results file. Default: $VDE_TEST_JUNIT_FILE.
# --top N          how many slowest suites to list (default 5).
# --budget SECONDS the time budget of ONE unit suite. Default: UNIT_SUITE_BUDGET_SECONDS of tests/test-policy.conf.
#
# The budget is per suite (docs/development/testing.md): every testcase of the unit phase (classname
# vde-sovereign.unit) is compared with it, and the suites over it are listed. The wall time of the parallel unit pool
# is shown as information only. The numbers come only from the results file, so the summary shows what the runner
# reported. The file is read as DATA: the runner's own line layout is matched with fixed patterns, entities are decoded,
# and every value is escaped for Markdown before it is printed (a suite name or a quarantine reason can never become
# markup). Output uses a dot decimal in any locale.
#
#   exit 0  summary printed (also for a failed run: the summary is a report, the run's own exit code is the verdict)
#   exit 2  usage error, or the file is missing, unreadable, truncated, not a results file of this runner, or holds no test
#           cases (a run that ran nothing is not a pass)
#===============================================================================

export LC_ALL=C LC_NUMERIC=C

typeset -r VDE_SUMMARY_ROOT="${${(%):-%x}:A:h:h}"

_summary_usage() {
    print -u2 -r -- 'usage: vde-test-summary.zsh [--junit PATH] [--top N] [--budget SECONDS]'
}

# _summary_text <raw>: REPLY is the XML-decoded text, escaped for Markdown. &amp; is decoded last.
_summary_text() {
    local s="$1" sq="'" dq='"'
    s="${s//&lt;/<}"; s="${s//&gt;/>}"; s="${s//&quot;/${dq}}"; s="${s//&apos;/${sq}}"
    s="${s//&#9;/ }"; s="${s//&#10;/ }"; s="${s//&#13;/ }"
    s="${s//&amp;/&}"
    s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"
    s="${s//\\/\\\\}"; s="${s//|/\\|}"; s="${s//\`/\\\`}"; s="${s//\*/\\*}"; s="${s//_/\\_}"; s="${s//\~/\\~}"
    s="${s//\[/\\[}"; s="${s//\]/\\]}"
    REPLY="${s}"
}

main() {
    local junit="${VDE_TEST_JUNIT_FILE:-}" top=5 budget=''
    while (( $# )); do
        case "$1" in
            --junit)  (( $# >= 2 )) || { _summary_usage; return 2; }; junit="$2"; shift 2 ;;
            --top)    (( $# >= 2 )) || { _summary_usage; return 2; }; top="$2"; shift 2 ;;
            --budget) (( $# >= 2 )) || { _summary_usage; return 2; }; budget="$2"; shift 2 ;;
            -h|--help) print -r -- 'usage: vde-test-summary.zsh [--junit PATH] [--top N] [--budget SECONDS]'; return 0 ;;
            *) _summary_usage; return 2 ;;
        esac
    done
    [[ "${top}" == <-> && "${top}" != 0 ]] || { print -u2 -r -- "ERROR: --top must be a whole number of at least 1"; return 2; }
    [[ -n "${junit}" ]] || { print -u2 -r -- "ERROR: no results file (give --junit PATH or set VDE_TEST_JUNIT_FILE)"; return 2; }
    [[ -f "${junit}" && -r "${junit}" ]] || { print -u2 -r -- "ERROR: cannot read the results file: ${junit}"; return 2; }

    # The budget default is the policy number, read from the conf as data (never sourced).
    if [[ -z "${budget}" ]]; then
        local conf_line
        while IFS= read -r conf_line || [[ -n "${conf_line}" ]]; do
            if [[ "${conf_line}" =~ '^UNIT_SUITE_BUDGET_SECONDS=([0-9]+)$' ]]; then budget="${match[1]}"; break; fi
        done < "${VDE_SUMMARY_ROOT}/tests/test-policy.conf" 2>/dev/null
    fi
    [[ -z "${budget}" || "${budget}" == <-> ]] || { print -u2 -r -- "ERROR: --budget must be a whole number of seconds"; return 2; }

    local line wall='' cur_name='' cur_secs='' cur_class='' open=0
    local -i seen_root=0 seen_end=0
    local -a names=() secs=() kinds=() msgs=() classes=()
    while IFS= read -r line || [[ -n "${line}" ]]; do
        if [[ "${line}" == '<testsuites name="vde-sovereign" '* ]]; then seen_root=1; continue; fi
        if [[ "${line}" == '</testsuites>' ]]; then seen_end=1; continue; fi
        if [[ "${line}" =~ '^[[:space:]]*<property name="unit_phase_wall_seconds" value="([0-9]+\.[0-9])"/>$' ]]; then
            wall="${match[1]}"; continue
        fi
        if [[ "${line}" =~ '^[[:space:]]*<testcase classname="([^"]*)" name="([^"]*)" time="([0-9]+\.[0-9])"( />|>)$' ]]; then
            cur_class="${match[1]}"; cur_name="${match[2]}"; cur_secs="${match[3]}"
            if [[ "${match[4]}" == ' />' ]]; then
                classes+=( "${cur_class}" ); names+=( "${cur_name}" ); secs+=( "${cur_secs}" ); kinds+=( pass ); msgs+=( '' ); open=0
            else
                open=1
            fi
            continue
        fi
        if (( open )) && [[ "${line}" =~ '^[[:space:]]*<(failure|flakyFailure|skipped) message="([^"]*)"/>$' ]]; then
            case "${match[1]}" in failure) kinds+=( failure ) ;; flakyFailure) kinds+=( flaky ) ;; *) kinds+=( skipped ) ;; esac
            classes+=( "${cur_class}" ); names+=( "${cur_name}" ); secs+=( "${cur_secs}" ); msgs+=( "${match[2]}" ); open=0
        fi
    done < "${junit}"
    (( seen_root )) || { print -u2 -r -- "ERROR: not a results file of the VDE test runner: ${junit}"; return 2; }
    (( seen_end )) || { print -u2 -r -- "ERROR: the results file is truncated (no closing testsuites tag): ${junit}"; return 2; }
    # A run that ran nothing is not a pass (Testing Policy: a check that reports a measurement must fail when its output is
    # empty, issue #874): a results file with no test cases would otherwise print "PASS" with every count at zero.
    (( ${#names} > 0 )) || { print -u2 -r -- "ERROR: the results file holds no test cases, so the run measured nothing and is not a pass: ${junit}"; return 2; }

    local -i n=${#names} i npass=0 nfail=0 nflaky=0 nskip=0 tenths_total=0
    for (( i = 1; i <= n; i++ )); do
        case "${kinds[i]}" in
            pass) (( npass++ )) ;; failure) (( nfail++ )) ;; flaky) (( nflaky++ )) ;; skipped) (( nskip++ )) ;;
        esac
        (( tenths_total += 10#${secs[i]/./} ))
    done
    # A flaky suite passed on its rerun: it counts as passed and is also listed under flaky.
    local verdict=PASS
    (( nfail )) && verdict=FAIL
    local total_text
    total_text="$(printf '%d.%d' $(( tenths_total / 10 )) $(( tenths_total % 10 )))"

    print -r -- "## VDE test run: ${verdict}"
    print
    print -r -- "| Suites | Passed | Flaky | Failed | Skipped | Sum of suite time |"
    print -r -- "| ---: | ---: | ---: | ---: | ---: | ---: |"
    print -r -- "| ${n} | $(( npass + nflaky )) | ${nflaky} | ${nfail} | ${nskip} | ${total_text} s |"

    local k label nm
    local -a hits
    for k in failure flaky skipped; do
        hits=()
        for (( i = 1; i <= n; i++ )); do [[ "${kinds[i]}" == "${k}" ]] && hits+=( ${i} ); done
        (( ${#hits} )) || continue
        case "${k}" in failure) label='Failed suites' ;; flaky) label='Flaky suites (failed, then passed on the rerun)' ;; *) label='Skipped suites' ;; esac
        print; print -r -- "### ${label}"; print
        for i in ${hits}; do
            _summary_text "${names[i]}"; nm="${REPLY}"
            _summary_text "${msgs[i]}"
            print -r -- "- ${nm}: ${REPLY}"
        done
    done

    # Slowest suites: a zero-padded tenths key sorts as text; the index rides after the colon.
    local -a keys=() order=()
    for (( i = 1; i <= n; i++ )); do
        [[ "${kinds[i]}" == skipped ]] && continue
        keys+=( "${(l:12::0:)${secs[i]/./}}:${i}" )
    done
    order=( ${(O)keys} )
    if (( ${#order} )); then
        print; print -r -- "### Slowest suites"; print
        print -r -- "| Suite | Seconds |"
        print -r -- "| --- | ---: |"
        for k in "${(@)order[1,top]}"; do
            i="${k#*:}"
            _summary_text "${names[i]}"
            print -r -- "| ${REPLY} | ${secs[i]} |"
        done
    fi

    # The budget is per unit suite: list every unit suite over it.
    print; print -r -- "### Time budget"; print
    if [[ -z "${budget}" ]]; then
        print -r -- "Per-suite budget: not known (no policy file and no --budget)."
    else
        local -a over=()
        local -i budget_tenths=$(( budget * 10 ))
        for (( i = 1; i <= n; i++ )); do
            [[ "${classes[i]}" == vde-sovereign.unit && "${kinds[i]}" != skipped ]] || continue
            (( 10#${secs[i]/./} > budget_tenths )) && over+=( ${i} )
        done
        if (( ${#over} == 0 )); then
            print -r -- "Per-suite budget of ${budget} s for unit suites: **within**."
        else
            print -r -- "Per-suite budget of ${budget} s for unit suites: **over** in ${#over} suite(s):"
            print
            for i in ${over}; do
                _summary_text "${names[i]}"
                print -r -- "- ${REPLY}: ${secs[i]} s"
            done
        fi
    fi
    if [[ -n "${wall}" ]]; then
        print; print -r -- "Parallel unit pool wall time: ${wall} s (information only; the budget is per suite)."
    fi
    return 0
}

main "$@"
exit $?
