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
#   --run       run each listed suite (zsh <suite>, no stdin) with a scratch HOME and TMPDIR of its own, removed afterwards,
#               and print PASS or FAIL per suite, the first three FAIL lines of a failing one and a summary line.
#
# A file is matched to a suite when the suite's text holds the file's path as a fixed string (never a pattern). A changed
# unit suite is listed itself. Without --run the tool only prints the suite paths, one per line.
#
#   exit 0  nothing to run, or every suite passed (or, without --run, the list was printed)
#   exit 1  a suite failed or timed out
#   exit 2  usage error, or not inside a git work tree
#===============================================================================

typeset -g _VRTS_SCRATCH=''

_vrts_usage() {
    print -u2 -r -- "usage: vde-run-touched-suites.zsh [--base REF] [--run]"
    exit "${1:-2}"
}

_vrts_cleanup() {
    [[ -n "${_VRTS_SCRATCH}" && "${_VRTS_SCRATCH}" == */vde-touched.* && -d "${_VRTS_SCRATCH}" ]] && rm -rf -- "${_VRTS_SCRATCH}"
    _VRTS_SCRATCH=''
}

main() {
    local base='' root
    local -i run=0 failed=0 total=0 rc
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

    root="$(git rev-parse --show-toplevel 2>/dev/null)" || { print -u2 -r -- "vde-run-touched-suites: not inside a git work tree"; exit 2; }
    cd "${root}" || exit 2

    if [[ -z "${base}" ]]; then
        base="$(git merge-base HEAD origin/develop 2>/dev/null)" \
            || base="$(git merge-base HEAD develop 2>/dev/null)" \
            || base=HEAD
    fi
    git rev-parse --verify -q "${base}^{commit}" >/dev/null || { print -u2 -r -- "vde-run-touched-suites: not a commit: ${base}"; exit 2; }

    local -aU changed suites
    local f s
    changed=( ${(0)"$(git diff --name-only -z "${base}" 2>/dev/null)"} ${(0)"$(git ls-files -z --others --exclude-standard 2>/dev/null)"} )
    changed=( ${changed:#} )
    if (( ! ${#changed} )); then
        print -r -- "no changed files"
        return 0
    fi

    for f in "${changed[@]}"; do
        [[ "${f}" == tests/unit/*.test.zsh && -f "${f}" ]] && suites+=( "${f}" )
        suites+=( ${(f)"$(grep -lF -- "${f}" tests/unit/*.test.zsh 2>/dev/null)"} )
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

    trap '_vrts_cleanup; exit 130' INT TERM
    local out
    local -a failtext
    for s in "${suites[@]}"; do
        total+=1
        _VRTS_SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-touched.XXXXXX")" || { print -u2 -r -- "cannot make a scratch directory"; exit 2; }
        mkdir -p "${_VRTS_SCRATCH}/home"
        out="$(env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE \
            HOME="${_VRTS_SCRATCH}/home" TMPDIR="${_VRTS_SCRATCH}" VDE_SECURITY_DIR="${VDE_SECURITY_DIR:-${HOME}/.vde-security}" \
            timeout 900 zsh "${s}" </dev/null 2>&1)"
        rc=$?
        _vrts_cleanup
        if (( rc == 0 )); then
            print -r -- "PASS ${s}"
        else
            failed+=1
            print -r -- "FAIL ${s} (exit ${rc})"
            failtext=( ${(M)${(f)out}:#*FAIL*} )
            (( ${#failtext} )) || failtext=( ${(f)out} )
            print -rl -- "    ${(@)^failtext[1,3]}"
        fi
    done
    trap - INT TERM
    print -r -- "suites run: ${total}, failed: ${failed}"
    (( failed == 0 ))
}

main "$@"
