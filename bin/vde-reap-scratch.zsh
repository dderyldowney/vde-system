#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#
# vde-reap-scratch.zsh: the age-based BACKSTOP for scratch that a killed run could not remove (Signet #843, part 3).
# A run removes its own scratch (.gemini/RULES/scratch.md); this tool only cleans up after runs that were killed.
#
# Usage: vde-reap-scratch.zsh [--apply] [--base DIR] [--min-age SECONDS]
#   (default)   a dry run: names what would be removed or stopped, changes nothing.
#   --apply     remove the directories and stop the processes it named.
#   --base DIR  the directory to clean (default /tmp): an absolute path to a real directory (not a symlink), not
#               the root, not the real home and not a parent of it. The real home is $HOME, unless VDE_REAL_HOME names
#               an absolute, existing directory (not a symlink): the push gate runs the test runner, and so this
#               reaper, under a scratch HOME inside /tmp, and passes the real home this way; without it the guard
#               took the scratch HOME for the real one, refused /tmp, and the backstop never ran in the gate.
#   --min-age   whole seconds (default 86400, one day): nothing younger is touched.
#
# A direct child of the base is removed only when ALL of these hold (the first that fails is printed as "keep"):
#   1. its name is one the project makes (see name_ok below); any other vde-* name is reported and left alone;
#   2. it is a real directory, never a symlink and never a file;
#   3. it belongs to the caller and holds no git work tree or repository (a .git entry within three levels: it may
#      hold work nobody saved, so it is reported and left for a person to look at);
#   4. it is older than the minimum age, and so is the newest thing inside it;
#   5. no process of the caller uses it: working directory, command line or open file.
# A test ssh-agent is stopped only when its socket path sits under such a name, it is older than the minimum age and
# (when the directory still exists) the directory passes checks 1 to 4. Its identity is read again (/proc/<pid>/comm)
# right before the signal. Nothing is ever removed or stopped by a pattern: every path and pid is named first.
#
# Exit codes: 0 done (also when there was nothing to do), 2 usage error or a refused base.
# Output: one line per decision on stdout, then one summary line.

zmodload zsh/datetime zsh/stat zsh/zselect
setopt extendedglob

typeset -g BASE="/tmp" APPLY=0
typeset -gi MIN_AGE=86400
typeset -gi N_REMOVED=0 N_STOPPED=0 N_KEPT=0 N_FAILED=0
typeset -gA SKIP=()          # pids that are about to be stopped: they do not hold a directory
typeset -ga AG_PID=() AG_AGE=() AG_SOCK=()
typeset -ga USE_PID=() USE_PATH=()   # (pid, path) of every working directory and open file
typeset -gA PROC_ARGS=()     # pid -> command line

die() { print -r -- "vde-reap-scratch: $1" >&2; print -r -- "Usage: vde-reap-scratch.zsh [--apply] [--base DIR] [--min-age SECONDS]" >&2; exit 2; }

# name_ok <name>: a name the project's own scripts make: the scratch-root shape vde-XXXXXX, the label shapes
# vde-<label>.XXXXXX and vde-<label>-XXXXXX that mktemp makes, and the two pid-named test shapes.
name_ok() {
    local n="$1"
    [[ "${n}" == vde-[A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9] ]] && return 0
    [[ "${n}" == vde-[a-z0-9-]##[-.][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9][A-Za-z0-9] ]] && return 0
    [[ "${n}" == vde-ssh-test-<-> ]] && return 0
    [[ "${n}" == vde-test-lock-excl-<->(.queue|) ]] && return 0
    return 1
}

# newest_mtime <dir>: the newest modification time (epoch seconds) of the directory or anything inside it.
newest_mtime() {
    local d="$1" newest top f
    local -a all
    zstat -L -A top +mtime -- "${d}" 2>/dev/null || { print -r -- 0; return; }
    newest="${top}"
    all=( "${d}"/**/*(DNom[1]) )
    if (( ${#all} )); then
        zstat -L -A f +mtime -- "${all[1]}" 2>/dev/null && (( f > newest )) && newest="${f}"
    fi
    print -r -- "${newest}"
}

# scan_procs: read the caller's processes once: command lines, working directories and open files.
scan_procs() {
    local pid etimes args p t i
    PROC_ARGS=(); USE_PID=(); USE_PATH=(); AG_PID=(); AG_AGE=(); AG_SOCK=()
    local -a words
    while read -r pid etimes args; do
        [[ "${pid}" == <-> && "${etimes}" == <-> ]] || continue
        (( pid == $$ )) && continue
        PROC_ARGS[${pid}]="${args}"
        # a test ssh-agent: the program is ssh-agent and its command line carries -a <socket>
        if [[ "${args}" == (|*/)ssh-agent(| *) ]]; then
            words=( "${(z)args}" )
            for (( i = 1; i < ${#words}; i++ )); do
                if [[ "${words[i]}" == -a ]]; then
                    AG_PID+=( "${pid}" ); AG_AGE+=( "${etimes}" ); AG_SOCK+=( "${(Q)words[i+1]}" )
                    break
                fi
            done
        fi
    done < <(ps -u "${UID}" -o pid=,etimes=,args= 2>/dev/null)
    for pid in "${(@k)PROC_ARGS}"; do
        [[ -O "/proc/${pid}" ]] || continue
        t="${${:-/proc/${pid}/cwd}:A}"
        [[ "${t}" == /* ]] && { USE_PID+=( "${pid}" ); USE_PATH+=( "${t}" ); }
        for p in /proc/${pid}/fd/*(N); do
            t="${p:A}"
            [[ "${t}" == /* && "${t}" != /proc/* ]] && { USE_PID+=( "${pid}" ); USE_PATH+=( "${t}" ); }
        done
    done
}

# in_use <path>: prints the pid of the first process that uses the path and returns 0; returns 1 when none does.
# A pid in SKIP is about to be stopped and does not count.
in_use() {
    local e="$1" i pid args
    for (( i = 1; i <= ${#USE_PID}; i++ )); do
        pid="${USE_PID[i]}"
        [[ -n "${SKIP[${pid}]}" ]] && continue
        if [[ "${USE_PATH[i]}" == "${e}" || "${USE_PATH[i]}" == "${e}/"* ]]; then print -r -- "${pid}"; return 0; fi
    done
    for pid args in "${(@kv)PROC_ARGS}"; do
        [[ -n "${SKIP[${pid}]}" ]] && continue
        if [[ "${args} " == *"${e}/"* || "${args} " == *"${e} "* ]]; then print -r -- "${pid}"; return 0; fi
    done
    return 1
}

# entry_verdict <path>: prints "ok" or the reason to keep it (without the in-use check) and returns 0 for ok.
entry_verdict() {
    local e="$1" n="${1:t}" m
    if ! name_ok "${n}"; then print -r -- "not a name the project makes"; return 1; fi
    if [[ -L "${e}" ]]; then print -r -- "symlink"; return 1; fi
    if [[ ! -d "${e}" ]]; then print -r -- "not a directory"; return 1; fi
    if [[ ! -O "${e}" ]]; then print -r -- "not owned by you"; return 1; fi
    local -a g=( "${e}"/.git(N) "${e}"/*/.git(N) "${e}"/*/*/.git(N) )
    if (( ${#g} )); then print -r -- "holds a git work tree (${g[1]#${e}/}): look at it yourself, it may hold unsaved work"; return 1; fi
    m="$(newest_mtime "${e}")"
    if (( EPOCHSECONDS - m < MIN_AGE )); then print -r -- "too young"; return 1; fi
    print -r -- "ok"
}

# stop_agent <pid>: TERM, wait up to two seconds, KILL for a survivor; identity read again right before.
stop_agent() {
    local pid="$1" comm age i
    comm="$(<"/proc/${pid}/comm" 2>/dev/null)"
    age="$(ps -o etimes= -p "${pid}" 2>/dev/null)"; age="${age//[[:space:]]/}"
    [[ "${comm}" == ssh-agent && "${age}" == <-> ]] && (( age >= MIN_AGE )) || return 1
    kill -TERM "${pid}" 2>/dev/null
    for (( i = 0; i < 40; i++ )); do kill -0 "${pid}" 2>/dev/null || return 0; zselect -t 5; done
    kill -KILL "${pid}" 2>/dev/null
    return 0
}

main() {
    local opt arg
    while (( $# )); do
        case "$1" in
            --apply) APPLY=1; shift ;;
            --base) (( $# >= 2 )) || die "--base needs a directory"; BASE="$2"; shift 2 ;;
            --min-age) (( $# >= 2 )) || die "--min-age needs a number of seconds"; [[ "$2" == <-> ]] || die "--min-age: not a whole number: $2"; MIN_AGE="$2"; shift 2 ;;
            *) die "unknown option: $1" ;;
        esac
    done
    [[ "${BASE}" == /* ]] || die "--base: not an absolute path: ${BASE}"
    [[ "${BASE}" != / ]] || die "--base: refused: the root"
    [[ -d "${BASE}" && ! -L "${BASE}" ]] || die "--base: not a real directory (a missing path or a symlink is refused): ${BASE}"
    BASE="${BASE:A}"
    # the real home: VDE_REAL_HOME when it is an absolute, existing directory and not a symlink, else HOME
    local real_home="${HOME}"
    [[ "${VDE_REAL_HOME-}" == /* && -d "${VDE_REAL_HOME}" && ! -L "${VDE_REAL_HOME}" ]] && real_home="${VDE_REAL_HOME}"
    [[ "${BASE}" != / && "${real_home:A}/" != "${BASE}/"* ]] || die "--base: refused: the real home or a parent of it"

    scan_procs

    local e n v pid i top sock verdict who
    local -a entries=( "${BASE}"/vde-*(N) )
    # Judge every entry BEFORE any agent is stopped: an agent that exits removes its socket, and that touches
    # the directory, which would make a directory that is days old look young.
    local -A VERD=()
    for e in "${entries[@]}"; do VERD[${e}]="$(entry_verdict "${e}")"; done

    # Test ssh-agents first: an agent holds its directory in use, so it goes before the directory is judged.
    for (( i = 1; i <= ${#AG_PID}; i++ )); do
        pid="${AG_PID[i]}"; sock="${AG_SOCK[i]}"
        [[ "${sock}" == "${BASE}/"*/* ]] || continue
        top="${BASE}/${${sock#${BASE}/}%%/*}"
        name_ok "${top:t}" || continue
        (( AG_AGE[i] >= MIN_AGE )) || continue
        if [[ -e "${top}" || -L "${top}" ]]; then
            v="$(entry_verdict "${top}")" || continue
            [[ "${v}" == ok ]] || continue
        fi
        SKIP[${pid}]=1
    done
    # An agent that holds a directory some OTHER process also uses is not stopped (the directory is kept below).
    for pid in "${(@k)SKIP}"; do
        i="${AG_PID[(i)${pid}]}"; sock="${AG_SOCK[i]}"; top="${BASE}/${${sock#${BASE}/}%%/*}"
        if [[ -e "${top}" ]] && who="$(in_use "${top}")"; then
            unset "SKIP[${pid}]"
            print -r -- "keep: pid ${pid} (ssh-agent under ${top:t}: the directory is in use by pid ${who})"
            continue
        fi
        if (( APPLY )); then
            if stop_agent "${pid}"; then print -r -- "stopped pid ${pid} (ssh-agent, socket under ${top:t})"; N_STOPPED+=1
            else print -r -- "failed: pid ${pid} (ssh-agent) was not stopped"; N_FAILED+=1; unset "SKIP[${pid}]"; fi
        else
            print -r -- "would stop pid ${pid} (ssh-agent, socket under ${top:t})"; N_STOPPED+=1
        fi
    done

    for e in "${entries[@]}"; do
        n="${e:t}"
        v="${VERD[${e}]}"
        if [[ "${v}" != ok ]]; then
            print -r -- "keep: ${n} (${v})"; N_KEPT+=1; continue
        fi
        if who="$(in_use "${e}")"; then
            print -r -- "keep: ${n} (in use by pid ${who})"; N_KEPT+=1; continue
        fi
        if (( APPLY )); then
            if command rm -rf -- "${e}" && [[ ! -e "${e}" ]]; then print -r -- "removed: ${n}"; N_REMOVED+=1
            else print -r -- "failed: ${n} could not be removed"; N_FAILED+=1; fi
        else
            print -r -- "would remove: ${n}"; N_REMOVED+=1
        fi
    done

    if (( APPLY )); then
        print -r -- "reaper: removed ${N_REMOVED} entries, stopped ${N_STOPPED} processes, kept ${N_KEPT}${${(M)N_FAILED:#[1-9]*}:+, failed ${N_FAILED}}"
    else
        print -r -- "reaper (dry run, nothing changed): would remove ${N_REMOVED} entries, would stop ${N_STOPPED} processes, kept ${N_KEPT}"
    fi
    return 0
}

main "$@"
