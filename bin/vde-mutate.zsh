#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-mutate.zsh - Mutation checks: prove a suite notices a defect (issue #879, first target list #781)
#
#   vde-mutate.zsh [--check] [--record FILE] [--root DIR] CATALOGUE...
#
# A catalogue is a text file of mutants, one per line, five TAB-separated fields:
#   ID  FILE  FIND  REPLACE  SUITE
# FILE and SUITE are paths relative to the root; FIND must occur EXACTLY once in FILE; the mutant replaces that one
# occurrence with REPLACE (literal text, no regular expression; single line, so no tab or newline inside a field). Blank
# lines and lines starting with # are ignored. SUITE is a zsh test suite that must pass on the unmutated tree.
#
# For each mutant the tool works on a scratch COPY of the root (the root itself is never edited), runs SUITE on the
# mutated copy under a deadline (VDE_MUTATE_TIMEOUT seconds, default 300; a suite that hangs is killed and counts as
# a kill; the deadline is a positive whole number, and VDE_MUTATE_KILL_AFTER seconds, default 10, after it a suite that
# ignores TERM is killed outright), and judges it:
#   KILLED    the suite failed: it notices this defect
#   SURVIVED  the suite still passed: the guard it names does not guard (a defect in the test, to fix)
#   STALE     FIND is absent or occurs more than once, or FILE resolves outside the tree through a symlink, or the file
#             changed between the check and the copy: the catalogue no longer matches the code (an error, never a kill)
# A catalogue with no mutant is malformed (exit 3). TMPDIR must not be inside the root (exit 2). A mutant that cannot be
# written into the copy gives no verdict (exit 4). Every suite run gets a fresh HOME and TMPDIR.
# --check only validates the catalogues and judges STALE; it runs no suite (offline and fast, for the unit gate).
# Every verdict line carries the seconds the suite took on that mutant, and the summary the seconds of the whole run.
# --record FILE appends one JSON line per mutant (id, verdict, seconds, suite, file, utc, tree = the git HEAD of the root,
# snapshot = the git tree of the copy that was actually tested, so a dirty root is told apart from its HEAD) and one summary
# line, so the mutation score and its timing can be kept per run and tracked over time. The file must be writable before
# anything runs (else exit 2); a write that fails during the run is reported once and the run exits 5.
# A suite that already FAILS unmutated gives no verdict (exit 4), so a broken suite is never counted as killing anything.
# The root is copied by `git ls-files` (tracked and untracked-not-ignored files) when it is a git work tree, else whole.
#
#   exit 0  every mutant killed (or, with --check, every mutant applies)
#   exit 1  a mutant survived or is stale
#   exit 2  usage error
#   exit 3  malformed catalogue (the message names the file and line)
#   exit 5  the --record file could not be written during the run (the verdicts above it still stand)
#   exit 4  a suite fails on the unmutated tree
# Where it runs: the pre-push gate and the CI jobs run "--check" first, so a stale row stops them within a second
# (#995). Running the mutants themselves is not part of the gate; only the CI mutation jobs do that, one per catalogue.
#===============================================================================

zmodload zsh/datetime
typeset -r SELF_ROOT="${0:A:h:h}"
# vde_test_fmt1 prints a number with a dot in any locale (a comma would make a record invalid JSON)
source "${SELF_ROOT}/lib/vde-test-env"
typeset SCRATCH="" RECORD_FILE=""
typeset -i RECORD_BAD=0
# append one JSON line to the --record file (if one was given); a failed append is remembered and reported once, and the run
# then exits 5, so a gap in the tracked data is never silent
record_line() {
    [[ -n "${RECORD_FILE}" ]] || return 0
    print -r -- "$1" >> "${RECORD_FILE}" 2>/dev/null && return 0
    if (( ! RECORD_BAD )); then
        RECORD_BAD=1
        print -r -- "the record file ${RECORD_FILE} could not be written; the data of this run is incomplete" >&2
    fi
    return 0
}
cleanup() { [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] && rm -rf -- "${SCRATCH}"; }
trap cleanup EXIT
trap 'cleanup; exit 130' INT TERM

usage() {
    print -r -- "usage: vde-mutate.zsh [--check] [--record FILE] [--root DIR] CATALOGUE..." >&2
}

# count occurrences of a literal text in a string
# count_in <file> <text>: how many times the one-line text occurs in the file (non-overlapping, byte for byte). A fixed-string
# grep, because matching the whole file as a zsh pattern cost 0.7 s per mutant (90 s to check the 124 mutants of the catalogues).
# Returns 2 (and prints nothing) when grep itself fails (a status above 1): an error is not "the text is not there".
count_in() {
    local out rc
    local -a hits
    out="$(LC_ALL=C grep -oF -e "$2" -- "$1" 2>/dev/null)"; rc=$?
    (( rc <= 1 )) || return 2
    # an explicit array: ${#${(f)out}} of ONE line would be that line's length, not 1
    hits=( ${(f)out} )
    print -r -- ${#hits}
}

# read a whole file into REPLY keeping trailing newlines exactly (never captured with $(...), which strips them: the copy is
# restored from this text, so a lost final newline would change the file under every later mutant)
slurp() {
    REPLY="$(<"$1"; print -rn x)"
    REPLY="${REPLY%x}"
}

main() {
    emulate -L zsh
    setopt localoptions

    local check=0 root="${SELF_ROOT}" arg
    local -a cats=()
    while (( $# )); do
        arg="$1"; shift
        case "${arg}" in
            --check) check=1 ;;
            --record)
                if (( ! $# )); then usage; return 2; fi
                RECORD_FILE="$1"; shift ;;
            --root)
                if (( ! $# )); then usage; return 2; fi
                root="$1"; shift ;;
            -*) usage; return 2 ;;
            *)  cats+=("${arg}") ;;
        esac
    done
    if (( ${#cats} == 0 )); then usage; return 2; fi
    if [[ ! -d "${root}" ]]; then usage; return 2; fi
    if [[ -n "${RECORD_FILE}" ]] && ! ( : >> "${RECORD_FILE}" ) 2>/dev/null; then
        print -r -- "usage: cannot write the record file ${RECORD_FILE}" >&2; return 2
    fi
    root="${root:A}"
    local cat
    for cat in "${cats[@]}"; do
        if [[ ! -r "${cat}" || -d "${cat}" ]]; then print -r -- "usage: cannot read catalogue ${cat}" >&2; return 2; fi
    done

    # ---- parse every catalogue first: a malformed one stops before anything runs
    local -a ids=() files=() finds=() repls=() suites=() srcs=()
    local line f_id f_file f_find f_repl f_suite lineno p seen_ids=" "
    local -a fields
    local -i cat_n
    for cat in "${cats[@]}"; do
        lineno=0 cat_n=0
        while IFS= read -r line || [[ -n "${line}" ]]; do
            lineno=$(( lineno + 1 ))
            [[ -z "${line}" || "${line}" == \#* ]] && continue
            fields=("${(@ps:\t:)line}")
            if (( ${#fields} != 5 )); then
                print -r -- "malformed catalogue ${cat:t}: line ${lineno}: want 5 tab-separated fields (ID FILE FIND REPLACE SUITE), found ${#fields}" >&2
                return 3
            fi
            f_id="${fields[1]}" f_file="${fields[2]}" f_find="${fields[3]}" f_repl="${fields[4]}" f_suite="${fields[5]}"
            if [[ ! "${f_id}" =~ '^[A-Za-z0-9._-]+$' ]]; then
                print -r -- "malformed catalogue ${cat:t}: line ${lineno}: the id '${f_id}' is not letters, digits, . _ -" >&2; return 3
            fi
            if [[ "${seen_ids}" == *" ${f_id} "* ]]; then
                print -r -- "malformed catalogue ${cat:t}: line ${lineno}: the id ${f_id} is repeated" >&2; return 3
            fi
            seen_ids+="${f_id} "
            for p in "${f_file}" "${f_suite}"; do
                if [[ ! "${p}" =~ '^[A-Za-z0-9._/-]+$' || "${p}" == /* || "${p}" == *..* ]]; then
                    print -r -- "malformed catalogue ${cat:t}: line ${lineno}: the path '${p}' must be relative, inside the tree, letters digits . _ - /" >&2
                    return 3
                fi
            done
            if [[ -z "${f_find}" ]]; then
                print -r -- "malformed catalogue ${cat:t}: line ${lineno}: FIND is empty" >&2; return 3
            fi
            if [[ "${f_find}" == "${f_repl}" ]]; then
                print -r -- "malformed catalogue ${cat:t}: line ${lineno}: FIND and REPLACE are the same, the mutant changes nothing" >&2; return 3
            fi
            ids+=("${f_id}"); files+=("${f_file}"); finds+=("${f_find}"); repls+=("${f_repl}"); suites+=("${f_suite}"); srcs+=("${cat:t}:${lineno}")
            cat_n+=1
        done < "${cat}"
        # a catalogue that holds no mutant proves nothing: an emptied file must not let a CI step pass
        if (( cat_n == 0 )); then
            print -r -- "malformed catalogue ${cat:t}: no mutant (only comments and blank lines)" >&2; return 3
        fi
    done

    # ---- STALE judgement needs only the files; --check stops after it
    local i n text resolved killed=0 survived=0 stale=0 tried=0
    local -a stale_ids=()
    local -A stale_why
    for (( i = 1; i <= ${#ids}; i++ )); do
        if [[ ! -r "${root}/${files[i]}" ]]; then
            stale_why[${ids[i]}]="file ${files[i]} not found"
            continue
        fi
        # a path that reaches outside the tree through a symlink would let a write into the copy follow the link
        resolved="${root}/${files[i]}"; resolved="${resolved:A}"
        if [[ "${resolved}" != "${root}/"* ]]; then
            stale_why[${ids[i]}]="file ${files[i]} resolves outside the tree through a symlink"
            continue
        fi
        n="$(count_in "${root}/${files[i]}" "${finds[i]}")" || { print -r -- "no verdict: could not count the text of ${ids[i]} in ${files[i]} (the counting tool failed)" >&2; return 4; }
        if (( n == 0 )); then stale_why[${ids[i]}]="text not found in ${files[i]}"
        elif (( n > 1 )); then stale_why[${ids[i]}]="text occurs ${n} times in ${files[i]}, must be exactly once"
        fi
    done
    if (( check )); then
        for (( i = 1; i <= ${#ids}; i++ )); do
            if [[ -n "${stale_why[${ids[i]}]-}" ]]; then
                print -r -- "STALE ${ids[i]} (${srcs[i]}): ${stale_why[${ids[i]}]}"; stale=$(( stale + 1 ))
            else
                print -r -- "ok ${ids[i]} (${srcs[i]}): applies once to ${files[i]}"
            fi
        done
        print -r -- "mutants checked: ${#ids}, ${stale} stale"
        (( stale == 0 )) && return 0
        return 1
    fi

    # ---- the scratch copy, and the unmutated baseline of every suite
    # the scratch copy must not live inside the tree it copies: it would copy itself and write into the judged tree
    local tmpbase="${TMPDIR:-/tmp}"
    tmpbase="${tmpbase:A}"
    if [[ "${tmpbase}/" == "${root}/"* ]]; then
        print -r -- "usage: the scratch area ${tmpbase} is inside the selected root ${root}; set TMPDIR outside it" >&2; return 2
    fi
    SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/vde-mutate-XXXXXX")" || { print -r -- "usage: no temporary directory" >&2; return 2; }
    # durations come from a monotonic clock (vde_test_now): $EPOCHREALTIME follows the wall clock, and the run is timed from
    # here so the copy and every baseline count
    local run_t0
    run_t0="$(vde_test_now)"
    local copy="${SCRATCH}/tree" snapshot=""
    mkdir -p "${copy}"
    if git -C "${root}" rev-parse --is-inside-work-tree >/dev/null 2>&1 && [[ "$(git -C "${root}" rev-parse --show-toplevel)" == "${root}" ]]; then
        git -C "${root}" ls-files -z --cached --others --exclude-standard | (cd "${root}" && tar --null -T - -cf -) | tar -xf - -C "${copy}"
        # the copy is its own empty git work tree that keeps the root's origin remote: a suite may derive the repository
        # from it (the live suite does). It has no history; a suite that needs commits is not judged here.
        local origin_url
        origin_url="$(git -C "${root}" remote get-url origin 2>/dev/null)"
        git -C "${copy}" init -q 2>/dev/null
        [[ -n "${origin_url}" ]] && git -C "${copy}" remote add origin "${origin_url}" 2>/dev/null
        # HEAD alone does not say what was tested when the root's work tree is dirty: the snapshot is the git tree of the copy
        # as it is BEFORE any suite runs, taken through a private index so the copy's own index stays untouched (files the
        # root's .gitignore hides are added too)
        snapshot="$(export GIT_INDEX_FILE="${SCRATCH}/snapshot.idx"; git -C "${copy}" add -A -f >/dev/null 2>&1 && git -C "${copy}" write-tree 2>/dev/null)"
    else
        (cd "${root}" && tar -cf - .) | tar -xf - -C "${copy}"
    fi

    # a deadline is a positive whole number of seconds: 0 would reach GNU timeout as "no deadline" and junk is replaced by the
    # default; the kill-after is the grace before a forced KILL, so a suite that ignores TERM cannot hang the run
    local timeout_s="${VDE_MUTATE_TIMEOUT:-300}" kill_s="${VDE_MUTATE_KILL_AFTER:-10}" rc suite seen_suites=" "
    [[ "${timeout_s}" =~ '^[1-9][0-9]*$' ]] || timeout_s=300
    [[ "${kill_s}" =~ '^[1-9][0-9]*$' ]] || kill_s=10
    # run a suite in the copy under a FRESH scratch HOME and TMPDIR for every run (as the Sovereign runner does, never the
    # caller's: state one run leaves must not decide the next verdict), under the deadline; its output goes to a file so a
    # kill can name the first failing line
    run_suite() {
        local rd rs
        rd="$(mktemp -d "${SCRATCH}/run-XXXXXX")" || return 125
        mkdir -p "${rd}/home" "${rd}/tmp"
        # VDE_ROOT_DIR names the copy: the unit suites test the tree it names, and CI exports it for the real checkout
        (cd "${copy}" && env HOME="${rd}/home" TMPDIR="${rd}/tmp" VDE_ROOT_DIR="${copy}" timeout -k "${kill_s}" "${timeout_s}" zsh "$1" >"${SCRATCH}/out.txt" 2>&1)
        rs=$?
        rm -rf -- "${rd}"
        return ${rs}
    }
    # the first failure of the last run's output, without colour codes, trimmed and safe inside a JSON string: the first line that STARTS
    # with a failure marker ([FAIL], or FAIL as a whole word, after any blanks and colour codes, the colon form 38:5:n included), else the
    # first line that mentions FAIL anywhere (a word that only starts with FAIL, such as FAILSAFE, is not a marker). The
    # word alone is not enough: a passing line such as "[PASS] R5 ... b FAIL with its first FAIL line" would be named as the reason a
    # mutant died (shown on the touched-suites catalogue), and a kill by the wrong test is not evidence.
    first_fail() {
        local l=""
        l="$(grep -m1 -a -E $'^[[:space:]]*(\e\\[[0-9;:]*m)*[[:space:]]*(\\[FAIL\\]|FAIL([^[:alnum:]_]|$))' "${SCRATCH}/out.txt" 2>/dev/null)"
        [[ -n "${l}" ]] || l="$(grep -m1 -a 'FAIL' "${SCRATCH}/out.txt" 2>/dev/null)"
        tidy "${l}" 160
    }
    # tidy TEXT MAX: TEXT without colour codes, trimmed, safe inside a JSON string, at most MAX characters
    tidy() {
        setopt localoptions extendedglob
        local l="$1"
        l="${l//$'\e'\[[0-9;:]#m/}"
        l="${l##[[:space:]]#}"
        l="${l//\\/}"; l="${l//\"/\'}"; l="${l//[[:cntrl:]]/ }"
        print -r -- "${l[1,$2]}"
    }
    # the end of the last run's output (its last two non-blank lines), for a suite that fails without a FAIL line, such as one
    # that stops on an error: the exit code alone does not say what went wrong
    last_output() {
        local t
        t="$(grep -a -v '^[[:space:]]*$' "${SCRATCH}/out.txt" 2>/dev/null | tail -n 2)"
        tidy "${t//$'\n'/ / }" 200
    }
    for (( i = 1; i <= ${#ids}; i++ )); do
        suite="${suites[i]}"
        [[ "${seen_suites}" == *" ${suite} "* ]] && continue
        seen_suites+="${suite} "
        if [[ ! -r "${copy}/${suite}" ]]; then
            print -r -- "no verdict: ${suite} (named by ${ids[i]}) does not exist in the tree" >&2; return 4
        fi
        run_suite "${suite}"; rc=$?
        if (( rc != 0 )); then
            by="$(first_fail)"; [[ -n "${by}" ]] || by="$(last_output)"; [[ -n "${by}" ]] || by="(no output)"
            print -r -- "no verdict: ${suite} fails on the unmutated tree (exit ${rc}); first failure: ${by}; fix or drop it before judging mutants" >&2
            return 4
        fi
    done

    # ---- judge each mutant on the copy, restoring the file after every one
    local orig mutated how by t0 secs utc tree
    utc="$(TZ=UTC strftime '%Y-%m-%dT%H:%M:%SZ' "${EPOCHSECONDS}")"
    tree="$(git -C "${root}" rev-parse HEAD 2>/dev/null)"; tree="${tree:-none}"
    for (( i = 1; i <= ${#ids}; i++ )); do
        if [[ -n "${stale_why[${ids[i]}]-}" ]]; then
            print -r -- "STALE ${ids[i]} (${srcs[i]}): ${stale_why[${ids[i]}]}"; stale=$(( stale + 1 ))
            record_line "{\"type\":\"mutant\",\"id\":\"${ids[i]}\",\"verdict\":\"STALE\",\"seconds\":0,\"suite\":\"${suites[i]}\",\"file\":\"${files[i]}\",\"utc\":\"${utc}\",\"tree\":\"${tree}\",\"snapshot\":\"${snapshot}\"}"
            continue
        fi
        slurp "${copy}/${files[i]}"; orig="${REPLY}"
        # the stale check read the root; a file that changed before the copy was taken is judged on what the COPY holds
        n="$(count_in "${copy}/${files[i]}" "${finds[i]}")" || { print -r -- "no verdict: could not count the text of ${ids[i]} in ${files[i]} (the counting tool failed)" >&2; return 4; }
        if (( n != 1 )); then
            print -r -- "STALE ${ids[i]} (${srcs[i]}): text is no longer in ${files[i]} exactly once (the file changed after the check)"; stale=$(( stale + 1 ))
            record_line "{\"type\":\"mutant\",\"id\":\"${ids[i]}\",\"verdict\":\"STALE\",\"seconds\":0,\"suite\":\"${suites[i]}\",\"file\":\"${files[i]}\",\"utc\":\"${utc}\",\"tree\":\"${tree}\",\"snapshot\":\"${snapshot}\"}"
            continue
        fi
        tried=$(( tried + 1 ))
        mutated="${orig/"${finds[i]}"/"${repls[i]}"}"
        t0="$(vde_test_now)"
        # a write that fails (a full disk, a read-only file) gives no verdict: the suite would judge an unchanged or cut file
        if ! { print -rn -- "${mutated}" > "${copy}/${files[i]}"; } 2>/dev/null; then
            print -r -- "no verdict: could not write the mutant ${ids[i]} into the copy of ${files[i]}" >&2; return 4
        fi
        run_suite "${suites[i]}"; rc=$?
        if ! { print -rn -- "${orig}" > "${copy}/${files[i]}"; } 2>/dev/null; then
            print -r -- "no verdict: could not restore ${files[i]} in the copy after ${ids[i]}" >&2; return 4
        fi
        secs="$(vde_test_fmt1 $(( $(vde_test_now) - t0 )))"
        if (( rc == 0 )); then
            print -r -- "SURVIVED ${ids[i]} (${srcs[i]}, ${secs}s): ${files[i]} changed, ${suites[i]} still passed"
            survived=$(( survived + 1 ))
            record_line "{\"type\":\"mutant\",\"id\":\"${ids[i]}\",\"verdict\":\"SURVIVED\",\"seconds\":${secs},\"suite\":\"${suites[i]}\",\"file\":\"${files[i]}\",\"utc\":\"${utc}\",\"tree\":\"${tree}\",\"snapshot\":\"${snapshot}\"}"
        else
            how="exit ${rc}"; (( rc == 124 || rc == 137 )) && how="timed out after ${timeout_s}s"
            by="$(first_fail)"; [[ -n "${by}" ]] || by="(no FAIL line in the output)"
            print -r -- "KILLED ${ids[i]} (${srcs[i]}, ${secs}s): ${suites[i]} failed (${how}); first failure: ${by}"
            killed=$(( killed + 1 ))
            record_line "{\"type\":\"mutant\",\"id\":\"${ids[i]}\",\"verdict\":\"KILLED\",\"seconds\":${secs},\"suite\":\"${suites[i]}\",\"file\":\"${files[i]}\",\"killed_by\":\"${by}\",\"utc\":\"${utc}\",\"tree\":\"${tree}\",\"snapshot\":\"${snapshot}\"}"
        fi
    done
    secs="$(vde_test_fmt1 $(( $(vde_test_now) - run_t0 )))"
    print -r -- "mutants: ${killed} killed of ${tried} tried, ${survived} survived, ${stale} stale in ${secs}s"
    record_line "{\"type\":\"summary\",\"killed\":${killed},\"tried\":${tried},\"survived\":${survived},\"stale\":${stale},\"seconds\":${secs},\"utc\":\"${utc}\",\"tree\":\"${tree}\",\"snapshot\":\"${snapshot}\"}"
    (( RECORD_BAD )) && return 5
    (( survived == 0 && stale == 0 )) && return 0
    return 1
}

main "$@"
