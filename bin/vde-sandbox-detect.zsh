#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-sandbox-detect.zsh: the isolation-leak DETECTOR (Signet #843, part 3).
# Runs test suites through bin/vde-sandbox, where the system and the repository are read-only, the real home is
# hidden and only a private work directory is writable. A suite that writes outside its own scratch area gets
# "Read-only file system" there; this tool names that suite as a LEAK. Each leak is then fixed in its own change.
#
# Usage: vde-sandbox-detect.zsh [--timeout SECONDS] [suite.test.zsh ...]
#   no suite   every tests/unit/*.test.zsh of this repository.
#   --timeout  whole seconds allowed to one suite (default 600; needs `timeout` on PATH, else no limit).
#
# Verdict per suite (one line each, then one summary line, on stdout). stderr and stdout of a suite are read apart:
# any matching line on stderr counts; on stdout the title lines described below are skipped.
#   OK    <suite>                          ran in the sandbox and passed, no write error seen
#   LEAK  <suite>  <first error line>      its output holds "Read-only file system" (any letter case: zsh writes
#                                          it in lower case, mktemp and chmod with a capital): it tried to write outside
#                                          its scratch area (also when the suite swallowed the error and passed)
#   FAIL  <suite>  rc=N ...                failed for another reason (e.g. it needs docker or the network, which the
#                                          sandbox removes): NOT judged, a person looks at it
# No suite is exempted by name. A line the suite's own harness prints as a test title ([TEST] or [PASS], with or
# without colour codes) is a title, not an error, so it is not read as evidence: a suite may quote the message in a
# title. Every other line counts, including a [FAIL] line that carries the error.
#
# Exit codes: 0 every suite was judged and none leaks, 1 at least one leak, 4 no leak found but at least one suite
# failed for another reason and so was NOT judged (a leak outranks it), 2 usage error (nothing was run), 3 bwrap
# missing (from the sandbox, which never falls back to running unsandboxed).
#
# What it does NOT see (stated, not hidden): a failed write whose message the suite suppresses (2>/dev/null) and
# whose exit status is 0; a write into /tmp or /run, which the sandbox gives as writable scratch; and a write that
# fails with "Permission denied" because the path is not the caller's (not a file of the developer's to harm). Scratch (one mktemp -d /tmp/vde-XXXXXX holding the logs)
# is removed on every exit path.

typeset -g ROOT="${0:A:h:h}"
typeset -g SANDBOX="${ROOT}/bin/vde-sandbox"
typeset -g LOGDIR=""
typeset -gi TIMEOUT_S=600
# a test-title line: optional colour codes, then [TEST] or [PASS]
typeset -g TITLE_RE=$'^(\e\\[[0-9;]*m)*\\[(TEST|PASS)\\]'

usage() { print -r -- "Usage: vde-sandbox-detect.zsh [--timeout SECONDS] [suite.test.zsh ...]" >&2; }
die_usage() { print -r -- "vde-sandbox-detect: $1" >&2; usage; exit 2; }
cleanup() { [[ -n "${LOGDIR}" && "${LOGDIR}" == /tmp/vde-?* && -d "${LOGDIR}" && ! -L "${LOGDIR}" ]] && rm -rf -- "${LOGDIR}"; }

main() {
    local -a suites=() bound=() roargs=()
    local s name log first rc
    local -i n_leak=0 n_fail=0 n_ok=0 n_all=0

    if [[ "$1" == --timeout ]]; then
        [[ "$2" == <1-> ]] || die_usage "--timeout needs whole seconds, got: ${2:-nothing}"
        TIMEOUT_S="$2"; shift 2
    fi
    [[ "$1" == -- ]] && shift
    [[ "$1" != -* ]] || die_usage "unknown option: $1"

    if (( $# )); then
        suites=( "$@" )
    else
        suites=( "${ROOT}"/tests/unit/*.test.zsh(N) )
        (( ${#suites} )) || die_usage "no suites found under ${ROOT}/tests/unit"
    fi
    # every suite is checked, and made absolute from the caller's directory, before anything runs
    local -a checked=()
    for s in "${suites[@]}"; do
        [[ -f "${s}" ]] || die_usage "not a file: ${s}"
        checked+=( "${s:A}" )
    done
    suites=( "${checked[@]}" )
    [[ -x "${SANDBOX}" ]] || die_usage "the sandbox is missing: ${SANDBOX}"
    if (( ${+commands[timeout]} )); then bound=( "${commands[timeout]}" "${TIMEOUT_S}" ); fi

    LOGDIR="$(mktemp -d /tmp/vde-XXXXXX)" || { print -r -- "vde-sandbox-detect: cannot make a scratch directory" >&2; exit 1; }
    trap cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 129' HUP
    trap 'exit 143' TERM

    cd "${ROOT}" || exit 1
    for s in "${suites[@]}"; do
        name="${s:t:r}"
        n_all+=1
        roargs=()
        # a suite outside the repository (a fixture) is bound read-only so the sandbox can run it
        [[ "${s}" == "${ROOT}"/* ]] || roargs=( --ro "${s:h}" )
        log="${LOGDIR}/${n_all}.log"
        "${bound[@]}" "${SANDBOX}" "${roargs[@]}" -- zsh "${s}" >"${log}" 2>"${log}.err" </dev/null
        rc=$?
        if (( rc == 3 )) && grep -q 'bwrap (bubblewrap) is not on PATH' "${log}.err"; then
            cat "${log}.err" >&2
            exit 3
        fi
        # stderr is where tools and the shell report a failed write, so every matching line there counts; on stdout
        # (where a suite prints its titles) a [TEST] or [PASS] title line is not read as evidence
        first="$(grep -i -m1 'read-only file system' "${log}.err" 2>/dev/null)"
        [[ -n "${first}" ]] || first="$(grep -i 'read-only file system' "${log}" 2>/dev/null | grep -E -v "${TITLE_RE}" | head -n 1)"
        if [[ -n "${first}" ]]; then
            n_leak+=1
            print -r -- "LEAK  ${name}  ${first[1,220]}"
        elif (( rc != 0 )); then
            n_fail+=1
            print -r -- "FAIL  ${name}  rc=${rc} (failed for another reason; not judged)"
        else
            n_ok+=1
            print -r -- "OK    ${name}"
        fi
    done
    print -r -- "sandbox-detect: ${n_all} suites, ${n_leak} leaks, ${n_fail} failed for another reason, ${n_ok} clean"
    # a leak (1) outranks an unjudged suite (4); both are failures: a suite that was not judged is not a pass
    (( n_leak )) && exit 1
    (( n_fail )) && exit 4
    exit 0
}

main "$@"
