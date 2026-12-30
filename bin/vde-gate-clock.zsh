#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Rough clock for a running pre-push gate: elapsed / estimated, and time left in the current segment.
# Usage: zsh bin/vde-gate-clock.zsh [repo]    (run in a second terminal; Ctrl-C to stop)
# The repository watched is the one given, else the one the current directory is in, else the one this script belongs to.
# Estimates: when vde-gate-history.jsonl exists (issue #837) every segment is the MEDIAN of its last GC_WINDOW (default 10)
# full-tier runs (measured; median since 2026-12-03, so one odd run cannot skew it; widen with GC_WINDOW=100). Until then: suites = 160 s wall (measured 2026-12-02: 157.1 and 159.1 s; the suites run in
# parallel, so the SUM of suite seconds in vde-test-history.jsonl is NOT the wall time), audit 8 s, Proof of Life
# 935 s (measured 930.1 and 943.7 s), docs audit 30 s: all labelled baseline. Segments are inferred from elapsed
# time, so they are rough.
zmodload zsh/zselect zsh/datetime

# This script's own path, kept at the top: inside a function $0 is the function name.
typeset -g _VDE_GC_SELF="${0:A}"

# gc_gate_mean <gate history file> <step>: median seconds of the last GC_WINDOW (default 10) full-tier lines of the step; prints 0 if none.
gc_gate_mean() {
    [[ -r "$1" ]] || { print 0; return 0; }
    python3 -I - "$1" "$2" <<'PY'
import sys, json, os, math, statistics
def usable(x): return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
v = []
for l in open(sys.argv[1]):
    try: d = json.loads(l)
    except ValueError: continue
    if d.get("tier") == "full" and d.get("step") == sys.argv[2] and d.get("result") == "pass" and usable(d.get("seconds")):
        v.append(d["seconds"])
v = v[-int(os.environ.get('GC_WINDOW', '10') or 10):]
print("%f" % statistics.median(v) if v else 0)
PY
}
# The Proof of Life runs in two regimes (measured 2026-12-13, 120 runs): WARM when the python image's layers are cached
# (Lifecycle Step 2 takes about 11 s, the whole Proof of Life about 324 s) and COLD when they are not (Step 2 builds the
# image, about 290 s; the whole Proof of Life about 599 s). One median over both lands between them and describes neither.
# A run is COLD when its "pol: Lifecycle Step 2" row took more than GC_COLD_SECONDS (default 100) seconds.
# gc_pol_regime_median <history> <warm|cold>: median "Proof of Life" seconds of the last GC_WINDOW full-tier passing runs of
# that regime; prints 0 when there is none.
gc_pol_regime_median() {
    [[ -r "$1" ]] || { print 0; return 0; }
    python3 -I - "$1" "$2" <<'PY'
import sys, json, os, math, statistics, collections
def usable(x): return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
cold_over = float(os.environ.get("GC_COLD_SECONDS", "100") or 100)
runs = collections.OrderedDict()
for l in open(sys.argv[1]):
    try: d = json.loads(l)
    except ValueError: continue
    if d.get("tier") != "full" or d.get("result") != "pass": continue
    r = runs.setdefault(d["run"], {})
    if not usable(d.get("seconds")): continue
    if d.get("step") == "Proof of Life": r["pol"] = d["seconds"]
    elif str(d.get("step", "")).startswith("pol: Lifecycle Step 2"): r["s2"] = d["seconds"]
v = [r["pol"] for r in runs.values() if "pol" in r and "s2" in r and ((r["s2"] > cold_over) == (sys.argv[2] == "cold"))]
v = v[-int(os.environ.get("GC_WINDOW", "10") or 10):]
print("%f" % statistics.median(v) if v else 0)
PY
}
# What the python image copies, from configs/docker/vde-lang.Dockerfile (COPY lib/, the setup script) and the Dockerfile
# itself. A change in any of them rebuilds the python layers. The base image's inputs are not here: `vde init` builds
# vde-base only when it does not exist, and the Proof of Life rebuilds only the python target (traced in bin/vde-init and
# bin/vde-rebuild, 2026-12-13), so a change to them does not make a gate cold.
typeset -a GC_IMAGE_INPUTS=(lib scripts/setup/python-init.zsh configs/docker/vde-lang.Dockerfile)
# gc_last_gate_tree <history> [gate start epoch]: the tree of the newest full-tier run in the history that is NOT the gate now
# running (the gate writes a row as each of its steps ends, so the newest row can be its own; its run id starts with its UTC start
# time YYYYMMDDTHHMMSSZ, and a run that started within 600 s of the given start is skipped), or nothing.
gc_last_gate_tree() {
    [[ -r "$1" ]] || return 0
    python3 -I - "$1" "${2:-0}" <<'PY'
import sys, json, calendar, time
start = int(sys.argv[2]); t = ""
for l in open(sys.argv[1]):
    try: d = json.loads(l)
    except ValueError: continue
    if d.get("tier") != "full" or not d.get("tree"): continue
    if start:
        try:
            if abs(calendar.timegm(time.strptime(d["run"][:16], "%Y%m%dT%H%M%SZ")) - start) < 600: continue
        except (ValueError, KeyError): pass
    t = d["tree"]
print(t)
PY
}
# gc_expect_regime <repo> <history> <branch> [gate start epoch]: prints "<cold|warm|unknown> <why>". COLD when Docker's build cache is empty
# (the 21 gates with a cache reading all matched this rule, together with the next one) or when an image input of the pushed
# branch differs from the last gate's tree; WARM when the cache is there and nothing differs; UNKNOWN when it cannot tell.
gc_expect_regime() {
    local repo="$1" hist="$2" branch="$3" gstart="${4:-0}" size last pushed p
    local -a changed=()
    size="$(docker buildx du 2>/dev/null | sed -n 's/^Total:[[:space:]]*//p' | head -1)"
    [[ -n "${size}" ]] || { print -r -- "unknown the Docker build cache cannot be read"; return 0; }
    [[ "${size}" == 0B ]] && { print -r -- "cold the Docker build cache is empty"; return 0; }
    last="$(gc_last_gate_tree "${hist}" "${gstart}")"
    pushed="$(git -C "${repo}" rev-parse --verify --quiet "${branch}^{tree}" 2>/dev/null)"
    [[ -n "${last}" && -n "${pushed}" ]] || { print -r -- "unknown the pushed tree or the last gate's tree cannot be read (cache ${size})"; return 0; }
    for p in "${GC_IMAGE_INPUTS[@]}"; do
        [[ "$(git -C "${repo}" rev-parse --verify --quiet "${last}:${p}" 2>/dev/null)" == "$(git -C "${repo}" rev-parse --verify --quiet "${pushed}:${p}" 2>/dev/null)" ]] || changed+=( "${p}" )
    done
    if (( ${#changed} )); then
        local what="${changed[1]}"
        (( ${#changed} > 1 )) && what+=" and $(( ${#changed} - 1 )) more"
        print -r -- "cold ${what} changed since the last gate (cache ${size})"
    else
        print -r -- "warm the build cache holds ${size} and no image input changed"
    fi
}
# gc_running <segment>: what is running right now, from the process list (read only). In the suites segment the
# names of the unit suites being run (several run in parallel; at most 3 shown, then "+N"); in the Proof of Life
# the bin/vde command in flight; otherwise nothing.
gc_running() {
    local seg="$1" out
    case "${seg}" in
        suites)
            out="$(ps -ww -eo args | grep -o -E 'tests/unit/[A-Za-z0-9._-]+\.test\.zsh' | sed -E 's#tests/unit/##; s#\.test\.zsh$##' | sort -u)"
            [[ -n "${out}" ]] || return 0
            local -a names=( ${(f)out} )
            local shown="${(j:, :)names[1,3]}"
            (( ${#names} > 3 )) && shown+=" +$(( ${#names} - 3 ))"
            print -r -- "${shown}" ;;
        proof-of-life)
            out="$(ps -ww -eo args | grep -E '(^|[ /])bin/vde (create|start|stop|rebuild|remove|list|status|ssh|restart)' | grep -v -E 'grep|gate-clock' | tail -1 | sed -E 's#.*bin/vde ##' | cut -c1-50)"
            [[ -n "${out}" ]] && print -r -- "bin/vde ${out}" ;;
    esac
}
# gc_show <text>: rewrites the one status line in place. The text is cut to the terminal width minus one so it can
# never wrap (a wrapped line makes \r return to the start of the LAST row only, and every second adds a row).
gc_show() {
    local -i w=${COLUMNS:-0}
    (( w > 0 )) || w=$(tput cols 2>/dev/null || print 80)
    (( w > 20 )) || w=80
    printf '\r%s\033[K' "${1[1,w-1]}"
}
# gc_find_gate: prints "<elapsed seconds> <branch>" for the NEWEST full-tier gate that sits under a `git push` (found by
# following parent pids), or "0 -" when none. Test fixtures that run a gate script in a temp directory have no `git push`
# above them, so they are never mistaken for the real gate, and a new push resets the clock because it is the newest.
gc_find_gate() {
    ps -ww -eo pid=,ppid=,etimes=,args= 2>/dev/null | python3 -I -c '
import sys, re
rows = {}
for line in sys.stdin:
    m = re.match(r"\s*(\d+)\s+(\d+)\s+(\d+)\s+(.*)$", line)
    if m:
        pid, ppid, et, args = int(m[1]), int(m[2]), int(m[3]), m[4]
        rows[pid] = (ppid, et, args)
def push_above(pid):
    seen = 0
    while pid in rows and seen < 12:
        ppid, et, args = rows[pid]
        if re.match(r"git push\b", args):
            return args
        pid = ppid; seen += 1
    return None
newest_seconds = None
newest_branch = "-"
for pid, (ppid, et, args) in rows.items():
    if re.search(r"githooks/gate-tree\.zsh full\b", args) and "python3" not in args:
        push = push_above(pid)
        if push is not None and (newest_seconds is None or et < newest_seconds):
            parts = push.split()
            newest_seconds = et
            newest_branch = parts[-1] if len(parts) > 3 else "-"
print("%d %s" % (newest_seconds, newest_branch) if newest_seconds is not None else "0 -")
'
}
# gc_fmt <seconds>: m:ss
gc_fmt() { local -i s=${1%.*}; (( s < 0 )) && s=0; printf '%d:%02d' $(( s / 60 )) $(( s % 60 )); }
# gc_segment <elapsed> <audit> <suite> <base> <pol> <docs>: prints "<name> <seconds left in it> <total left>". <base> is the
# seconds of the "vde-base build" step, 0 when the gate builds no base image (issue #918: it does when the image on the machine
# was built from other inputs than the tree's).
gc_segment() {
    local -F e=$1 a=$2 s=$3 b=$4 p=$5 d=$6
    local -F total=$(( a + s + b + p + d ))
    local name left
    if   (( e < a ));              then name=audit;          left=$(( a - e ))
    elif (( e < a + s ));          then name=suites;         left=$(( a + s - e ))
    elif (( e < a + s + b ));      then name="vde-base-build"; left=$(( a + s + b - e ))
    elif (( e < a + s + b + p ));  then name="proof-of-life"; left=$(( a + s + b + p - e ))
    else                                name=docs-audit;     left=$(( total - e ))
    fi
    print -r -- "${name} ${left} $(( total - e ))"
}
# gc_base_in_this_run <history> <gate start epoch>: the seconds of the "vde-base build" row that belongs to the gate that started at
# that time (the run id starts with its UTC start time, YYYYMMDDTHHMMSSZ), or 0. The gate writes the row when the step ends, so a
# clock started after the build still learns of it.
gc_base_in_this_run() {
    [[ -r "$1" ]] || { print 0; return 0; }
    python3 -I - "$1" "$2" <<'PY2'
import sys, json, math, calendar, time
def usable(x): return isinstance(x, (int, float)) and not isinstance(x, bool) and math.isfinite(x)
start = int(sys.argv[2]); best = 0
for l in open(sys.argv[1]):
    try: d = json.loads(l)
    except ValueError: continue
    if d.get("tier") == "full" and d.get("step") == "vde-base build" and d.get("result") == "pass" and usable(d.get("seconds")):
        try: t = calendar.timegm(time.strptime(d["run"][:16], "%Y%m%dT%H%M%SZ"))
        except (ValueError, KeyError): continue
        if abs(t - start) < 600: best = d["seconds"]
print("%f" % best)
PY2
}
# gc_create_python_seconds: how long `bin/vde create python` (Proof of Life, Lifecycle Step 2) has been running, or 0. It takes about
# 11 s when the python image is cached and about 290 s when it is built, so a minute in it is the image being built: COLD.
gc_create_python_seconds() {
    local line
    line="$(ps -ww -eo etimes=,args= 2>/dev/null | grep -E 'bin/vde create python' | grep -v -E 'grep|gate-clock' | head -1)"
    [[ -n "${line}" ]] && print -r -- "${${=line}[1]}" || print 0
}
# gc_base_build_running: succeeds while the gate is building vde-base (bin/vde-rebuild --vm base is in the process list).
gc_base_build_running() {
    ps -ww -eo args 2>/dev/null | grep -E 'bin/vde-rebuild( --[a-z-]+)* --vm base' | grep -v -E 'grep|gate-clock' | grep -q .
}

# gc_number_or_zero <text>: prints the text when it is a plain number (digits, optionally with a decimal part), else 0. Numbers read from
# the history pass through it before they are assigned to a numeric variable, so only a number is ever evaluated.
gc_number_or_zero() {
    if [[ "$1" == <->(|.<->) ]]; then
        print -r -- "$1"
    else
        print 0
    fi
}

# gc_default_repo: the repository to watch when none is given: the one the current directory is in, else the one this script
# belongs to (so the clock also works when it is started from another directory).
gc_default_repo() {
    git rev-parse --show-toplevel 2>/dev/null || print -r -- "${_VDE_GC_SELF:A:h:h}"
}

# gc_main [repo]: shows the clock for the running push gate until Ctrl-C.
gc_main() {
    local REPO="${1:-$(gc_default_repo)}"
    local -F AUDIT=8 SUITE=160 POL=935 DOCS=30
    local SRC_NOTE='baseline'
    typeset GH="$(git -C "${REPO}" rev-parse --git-common-dir)/vde-gate-history.jsonl"
    [[ "${GH}" == /* ]] || GH="${REPO}/${GH}"
    typeset -F m
    for step in "Sovereign Audit:AUDIT" "Sovereign suite:SUITE" "Proof of Life:POL" "Gospel Audit:DOCS"; do
        m="$(gc_number_or_zero "$(gc_gate_mean "${GH}" "${step%%:*}")")"
        (( m > 0 )) && { typeset -F ${step##*:}=${m}; SRC_NOTE="measured: median of last ${GC_WINDOW:-10} runs"; }
    done
    # The Proof of Life in its two regimes (see gc_pol_regime_median). With both medians known the clock names the regime it
    # expects for each gate and says why; without them it keeps the single median above.
    typeset -F POL_WARM POL_COLD BASE=300 BASE_SEEN=0
    m="$(gc_number_or_zero "$(gc_gate_mean "${GH}" "vde-base build")")"; (( m > 0 )) && BASE=${m}
    POL_WARM="$(gc_number_or_zero "$(gc_pol_regime_median "${GH}" warm)")"; POL_COLD="$(gc_number_or_zero "$(gc_pol_regime_median "${GH}" cold)")"
    typeset -i HAVE_REGIMES=0
    (( POL_WARM > 0 && POL_COLD > 0 )) && HAVE_REGIMES=1
    if (( HAVE_REGIMES )); then
        print -r -- "estimate (${SRC_NOTE}): audit $(gc_fmt ${AUDIT}) + suites $(gc_fmt ${SUITE}) + docs $(gc_fmt ${DOCS}) + proof-of-life WARM $(gc_fmt ${POL_WARM}) or COLD $(gc_fmt ${POL_COLD}) = WARM $(gc_fmt $(( AUDIT + SUITE + DOCS + POL_WARM ))) | COLD $(gc_fmt $(( AUDIT + SUITE + DOCS + POL_COLD )))"
    else
        print -r -- "estimate (${SRC_NOTE}): audit $(gc_fmt ${AUDIT}) + suites $(gc_fmt ${SUITE}) + proof-of-life $(gc_fmt ${POL}) + docs $(gc_fmt ${DOCS}) = $(gc_fmt $(( AUDIT + SUITE + POL + DOCS )))"
    fi
    typeset -i gate_start=0 base_seen=0
    typeset regime="unknown" why=""
    while true; do
        typeset -a found=( ${=$(gc_find_gate)} )
        typeset -i secs=${found[1]:-0}
        typeset branch="${found[2]:--}"
        if (( secs > 0 )); then
            if (( HAVE_REGIMES )); then
                # A new gate: decide the regime once, while the Proof of Life has not started to change Docker's cache.
                if (( EPOCHSECONDS - secs - gate_start > 5 || gate_start - (EPOCHSECONDS - secs) > 5 )); then
                    gate_start=$(( EPOCHSECONDS - secs )); base_seen=0
                    if (( secs > AUDIT + SUITE )); then
                        regime=unknown; why="the clock started after the suites, so the cache state before the push is unknown"
                    else
                        typeset -a ex; ex=( ${=$(gc_expect_regime "${REPO}" "${GH}" "${branch}" ${gate_start})} )
                        regime="${ex[1]}"; why="${ex[2,-1]}"
                    fi
                fi
                # The python image is being built (Step 2 has run for a minute): this gate is cold, whatever was predicted or unknown.
                if [[ "${regime}" != cold ]]; then
                    typeset -i cps; cps="$(gc_create_python_seconds)"
                    (( cps > 60 )) && { regime=cold; why="the python image is being built (bin/vde create python has run ${cps}s)"; }
                fi
                # Honest correction: a warm gate that runs past the warm total built the image after all.
                if [[ "${regime}" != cold ]] && (( secs > AUDIT + SUITE + DOCS + POL_WARM + (base_seen ? bs : 0) + 15 )); then
                    regime=cold; why="the image build ran (the gate is past the warm estimate)"
                fi
                [[ "${regime}" == cold ]] && POL=${POL_COLD} || POL=${POL_WARM}
            fi
            # The gate builds vde-base from the tree when the image was built from other inputs: seen, the step is added, with its measured time.
            typeset -F bs=0 bdone
            (( base_seen )) || { gc_base_build_running && base_seen=1; }
            # A build that already finished is in the history (this gate's run): its own seconds, whenever the clock was started.
            bdone="$(gc_number_or_zero "$(gc_base_in_this_run "${GH}" ${gate_start})")"
            if (( bdone > 0 )); then bs=${bdone}; base_seen=1
            elif (( base_seen )); then bs=${BASE}; fi
            typeset -a seg=(${=$(gc_segment ${secs} ${AUDIT} ${SUITE} ${bs} ${POL} ${DOCS})})
            typeset -F tot=$(( AUDIT + SUITE + bs + POL + DOCS ))
            typeset tag="" rg=""
            (( HAVE_REGIMES )) && { tag="  [${(U)regime}: ${why}]"; rg=" ${(U)regime}"; }
            if (( secs > tot )); then
                gc_show "$(strftime %H:%M:%S ${EPOCHSECONDS})  push ${branch}  elapsed $(gc_fmt ${secs}) / ~$(gc_fmt ${tot})${rg}   OVER the estimate by $(gc_fmt $(( secs - tot ))) (still running)${tag}"
                zselect -t 100; continue
            fi
            typeset run="$(gc_running "${seg[1]}")"
            [[ -n "${run}" ]] && run="   running: ${run}"
            gc_show "$(strftime %H:%M:%S ${EPOCHSECONDS})  push ${branch}  elapsed $(gc_fmt ${secs}) / ~$(gc_fmt ${tot})${rg}   now: ${seg[1]}   left in it ~$(gc_fmt ${seg[2]})   total left ~$(gc_fmt ${seg[3]})${run}${tag}"
        else
            gc_show "$(strftime %H:%M:%S ${EPOCHSECONDS})  no full-tier gate running"
        fi
        zselect -t 100
    done
}

# GC_SELFTEST=1 loads the functions only (tests/unit/vde-gate-clock.test.zsh).
[[ "${GC_SELFTEST:-}" == 1 ]] || gc_main "$@"
