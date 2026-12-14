#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-run-touched-suites.zsh: list, and with --run run, every unit suite that names a file the change touches (Refs #830).
#
#   vde-run-touched-suites.zsh [--base REF] [--run]
#
# A change is judged by the suites that name the files it touches, not only by the suites it edits: a rule file, an entry
# point or a workflow is pinned by suites that live elsewhere. Running them before the commit costs about a minute; the push
# gate finds the same failure after 10 to 15 minutes.
#
#   --base REF  the changed files are those that differ from REF (default: the merge base of HEAD and origin/develop, else
#               develop, else HEAD), taken from the work tree and the index, plus untracked files that git does not ignore.
#               A renamed file counts under both its old and its new path.
#   --run       run each listed suite (zsh <suite>, no stdin) and print PASS or FAIL per suite, the first three FAIL lines
#               of a failing one and a summary line.
#
# A file is matched to a suite when the suite's text holds the file's path as a fixed string (never a pattern), or holds the
# file's directory, a slash and a glob that matches the file name (a suite that loops over .github/workflows/*.yml names every
# workflow; found 2026-12-14). The directory must start a path component (otherlib/z* is not lib/z*). The glob is read from
# letters, digits, . _ - * ? only, so a class [a-z], a brace list, a recursive **/, a glob built from a variable and a quote
# between the directory and the wildcard ("dir/"*.x) are not seen (no suite uses such a spelling today), and a glob followed by
# a slash is a directory level and does not count. The tool errs toward listing: it matches the name with the shell's pattern
# rules, not its filename-glob rules, so a suite whose glob has a qualifier, a class after the wildcard, or skips hidden files
# may be listed for a file it does not reach (an extra suite costs seconds, a missed one cost an 18-minute gate). A file at
# the root of the repository has no directory to match, so only its name does. A changed unit suite is listed itself.
# Without --run the tool only prints the suite paths, one per line.
#
# What each suite gets (with --run): one per-run scratch root /tmp/vde-XXXXXX (.gemini/RULES/scratch.md) that holds a
# private TMPDIR and a HOME for every suite, from lib/vde-test-env, the library the test runner uses. A suite that exits 0
# but leaves a file or a process in its TMPDIR is FAIL, with the leftover named (determinism rule 7). The caller's Git
# selection and configuration variables (the list in lib/vde-gate-commits) are cleared for the tool's own git and for every
# suite, and VDE_ROOT_DIR is the checkout the tool runs in. The root is removed on every exit, including TERM, INT and HUP.
#
# Environment: VDE_TOUCHED_TIMEOUT (seconds a suite may run, default 900) and VDE_TOUCHED_KILL_AFTER (seconds after that
# before a suite that ignored the termination signal is killed, default 30).
#
#   exit 0  nothing to run, or every suite passed (or, without --run, the list was printed)
#   exit 1  a suite failed, timed out or left something behind
#   exit 2  usage error, not inside a git work tree, or a discovery or scratch step failed
#===============================================================================

typeset -g _VRTS_DIR="${0:A:h:h}"
typeset -g _VRTS_ROOT=''

# The same Git variables the push gate clears (_VDE_GATE_VARS in lib/vde-gate-commits).
typeset -ga _VRTS_GIT_VARS=(
    GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX
    GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE
    GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
)

_vrts_usage() {
    print -u2 -r -- "usage: vde-run-touched-suites.zsh [--base REF] [--run]"
    exit "${1:-2}"
}

# _vrts_cleanup: removes the per-run root (idempotent; only a /tmp/vde-XXXXXX directory this tool made).
_vrts_cleanup() {
    (( ${+functions[vde_test_env_leave]} )) && vde_test_env_leave
    if [[ -n "${_VRTS_ROOT}" && "${_VRTS_ROOT}" == /tmp/vde-[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9] && -d "${_VRTS_ROOT}" && ! -L "${_VRTS_ROOT}" ]]; then
        rm -rf -- "${_VRTS_ROOT}"
    fi
    _VRTS_ROOT=''
}

# A signal (HUP when the terminal closes, INT, TERM) stops the running suite, removes the root and exits. The suite runs in the
# background and the tool waits for it, because zsh runs a trap only when `wait` is interrupted, not while a foreground command runs.
typeset -g _VRTS_PID=''
_vrts_on_signal() {  # _vrts_on_signal EXIT_CODE
    [[ -n "${_VRTS_PID}" ]] && kill -TERM "${_VRTS_PID}" 2>/dev/null
    _vrts_cleanup
    exit "$1"
}
TRAPHUP() { _vrts_on_signal 129; }
TRAPINT() { _vrts_on_signal 130; }
TRAPTERM() { _vrts_on_signal 143; }

_vrts_ere_escape() {  # _vrts_ere_escape TEXT: TEXT with every extended-regular-expression special character escaped
    local out='' c
    for c in "${(@s::)1}"; do
        case "${c}" in
            ['][\.^$*+?(){}|']) out+="\\${c}" ;;
            *) out+="${c}" ;;
        esac
    done
    print -rn -- "${out}"
}

_vrts_fail() {  # _vrts_fail MESSAGE: a tool error (exit 2)
    print -u2 -r -- "vde-run-touched-suites: $1"
    exit 2
}

main() {
    local base='' root tmo="${VDE_TOUCHED_TIMEOUT:-900}" killafter="${VDE_TOUCHED_KILL_AFTER:-30}"
    local -i run=0 failed=0 total=0 rc lrc grc
    while (( $# )); do
        case "$1" in
            --run) run=1 ;;
            --base) shift; (( $# )) || _vrts_usage; base="$1" ;;
            --base=*) base="${1#--base=}" ;;
            -h|--help) _vrts_usage 0 ;;
            *) _vrts_usage 2 ;;
        esac
        shift
    done
    [[ "${tmo}" == <1-> && "${killafter}" == <1-> ]] || _vrts_fail "VDE_TOUCHED_TIMEOUT and VDE_TOUCHED_KILL_AFTER must be whole seconds of 1 or more"

    unset "${_VRTS_GIT_VARS[@]}"
    root="$(git rev-parse --show-toplevel 2>/dev/null)" || _vrts_fail "not inside a git work tree"
    cd "${root}" || exit 2

    if [[ -z "${base}" ]]; then
        base="$(git merge-base HEAD origin/develop 2>/dev/null)" \
            || base="$(git merge-base HEAD develop 2>/dev/null)" \
            || base=HEAD
    fi
    git rev-parse --verify -q "${base}^{commit}" >/dev/null || _vrts_fail "not a commit: ${base}"

    local -aU changed suites
    local f s diffout lsout found dir hit hits gtail re
    diffout="$(git diff --name-only --no-renames -z "${base}")" || _vrts_fail "cannot list the files that differ from ${base}"
    lsout="$(git ls-files -z --others --exclude-standard)" || _vrts_fail "cannot list the untracked files"
    changed=( ${(0)diffout} ${(0)lsout} )
    changed=( ${changed:#} )
    if (( ! ${#changed} )); then
        print -r -- "no changed files"
        return 0
    fi

    local -a allsuites=( tests/unit/*.test.zsh(N) )
    for f in "${changed[@]}"; do
        [[ "${f}" == tests/unit/*.test.zsh && -f "${f}" ]] && suites+=( "${f}" )
        (( ${#allsuites} )) || continue
        found="$(grep -lF -- "${f}" "${allsuites[@]}" 2>/dev/null </dev/null)"
        grc=$?
        (( grc > 1 )) && _vrts_fail "cannot search the unit suites for ${f}"
        suites+=( ${(f)found} )
        # a suite that reaches the file through a glob: "<dir>/<glob>" in its text, the glob matching the file name
        dir="${f:h}"
        [[ "${dir}" == . ]] && continue
        # the directory must start a path component (not the tail of a longer word: otherlib/z* is not lib/z*); the suites that hold
        # such a text are found first, by name, and each is then read on its own, so no suite name is ever split at a colon
        re="(^|[^A-Za-z0-9_.-])$(_vrts_ere_escape "${dir}")/[A-Za-z0-9_.*?-]*[*?][A-Za-z0-9_.*?-]*/?"
        found="$(grep -lE -- "${re}" "${allsuites[@]}" 2>/dev/null </dev/null)"
        grc=$?
        (( grc > 1 )) && _vrts_fail "cannot search the unit suites for a glob over ${dir}"
        for s in ${(f)found}; do
            hits="$(grep -oE -- "${re}" "${s}" 2>/dev/null </dev/null)"
            grc=$?
            (( grc > 1 )) && _vrts_fail "cannot search ${s} for a glob over ${dir}"
            for hit in ${(f)hits}; do
                # a glob followed by a slash was read with that slash (the regex ends in /?), so it is a directory level and cannot match a name
                gtail="${hit#*"${dir}"/}"
                if [[ "${f:t}" == ${~gtail} ]]; then
                    suites+=( "${s}" )
                    break
                fi
            done
        done
    done
    suites=( ${(o)suites:#} )
    if (( ! ${#suites} )); then
        print -r -- "no unit suite names a changed file"
        return 0
    fi

    if (( ! run )); then
        print -rl -- "${suites[@]}"
        return 0
    fi

    source "${_VRTS_DIR}/lib/vde-test-env" || _vrts_fail "cannot load lib/vde-test-env"
    _VRTS_ROOT="$(mktemp -d /tmp/vde-XXXXXX)" || _vrts_fail "cannot make the scratch root under /tmp"
    zshexit_functions+=( _vrts_cleanup )
    TMPDIR="${_VRTS_ROOT}" vde_test_env_enter || _vrts_fail "cannot make the scratch base"

    local out outf leak stmp shome
    local -a failtext leaktext
    for s in "${suites[@]}"; do
        total+=1
        stmp="$(vde_suite_scratch_make)" || _vrts_fail "cannot make a scratch directory for ${s}"
        shome="$(mktemp -d "$(vde_test_env_dir)/jobhome.XXXXXX")" || _vrts_fail "cannot make a scratch HOME for ${s}"
        outf="$(vde_test_env_dir)/out.${total}"
        env HOME="${shome}" TMPDIR="${stmp}" VDE_ROOT_DIR="${root}" VDE_SECURITY_DIR="${VDE_SECURITY_DIR:-${HOME}/.vde-security}" \
            timeout -k "${killafter}" "${tmo}" zsh "${s}" </dev/null >"${outf}" 2>&1 &
        _VRTS_PID=$!
        wait "${_VRTS_PID}"
        rc=$?
        _VRTS_PID=''
        out="$(<"${outf}")"
        rm -f -- "${outf}"
        leak="$(vde_suite_scratch_finish "${stmp}" "${shome}")"
        lrc=$?
        rm -rf -- "${shome}"
        (( lrc == 2 )) && _vrts_fail "refused to check the scratch directory of ${s}"
        if (( rc == 0 && lrc == 0 )); then
            print -r -- "PASS ${s}"
        else
            failed+=1
            if (( rc != 0 )); then
                print -r -- "FAIL ${s} (exit ${rc})"
                failtext=( ${(M)${(f)out}:#*FAIL*} )
                (( ${#failtext} )) || failtext=( ${(f)out} )
                print -rl -- "    ${(@)^failtext[1,3]}"
            else
                print -r -- "FAIL ${s} (exit 0, but it left scratch behind)"
            fi
            if (( lrc != 0 )); then
                leaktext=( ${(f)leak} )
                print -rl -- "    ${(@)^leaktext[1,6]}"
            fi
        fi
    done
    print -r -- "suites run: ${total}, failed: ${failed}"
    _vrts_cleanup
    (( failed == 0 ))
}

main "$@"
