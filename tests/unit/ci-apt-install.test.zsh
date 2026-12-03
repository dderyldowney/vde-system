#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# Tests for issue #842: CI apt installs run through one script, .github/scripts/ci-apt-install.py, called from a
# `shell: python3 {0}` step. The script retries apt-get update and install with a timeout per step, kills a stalled
# step with its process group, and rejects a bad package name before anything runs.
#
# Cases:
#   A1  success on the first try: update and install -y (four -o options, then the packages), clean, lists cleanup, in order.
#   A2  install fails twice, then succeeds: exit 0, three attempts, update re-run each attempt.
#   A3  every attempt fails: exit 1, VDE_CI_APT_ATTEMPTS (default 3) attempts, a loud stderr, nothing after the install.
#   A4  a hang: the whole process group killed at its timeout (TIMEOUT line), the next attempt succeeds, no fake apt-get
#       (leader or its child) left running, the whole run under 10 s, and a hard 40 s ceiling on the run.
#   A5  usage: no packages, or a name outside ^[a-z0-9][a-z0-9+.:-]*$, exits 2 and nothing runs.
#   A6  a failing cleanup prints a warning and does not fail the job.
#   A7  packages go to apt-get as separate argv elements, in order (g++, libc6:amd64).
#   A8a-e workflow lint (read as text): R1 no raw package-tool token outside the script call; R2 no bash/sh/dash/ksh
#       shell; R3 the Install dependencies / Install zsh contract (python3 shell, timeout, exactly one exit line that
#       returns the script status); R4 every other Install step starts its run body with `setopt errexit pipefail`;
#       R5 every Install step's timeout-minutes covers the script budget and fits inside its job's timeout-minutes.
#   A9  docs: bash-exceptions.md has no workflow table row and no paragraph allowing bash in a workflow step.
#   A10 total budget: VDE_CI_APT_TOTAL_BUDGET=3 stops a hanging retry loop with exit 1 within about 6 s, and says so.
#   A11 a bad total budget (0, -1, nan, inf, 1e9, 99999) exits 2 before anything runs.
#   A12 VDE_CI_APT_RETRY_DELAY 1e300 and 1e9 exit 2 (usage, not an OverflowError); 300 (the maximum) is accepted.
#   A13 VDE_CI_APT_ATTEMPTS with a non-ASCII digit (Arabic-Indic three) exits 2.
#   A14 apt-get update carries the same -o options as install (Acquire::Retries, both Timeouts, DPkg::Lock::Timeout).
#   A15 a PATH without sudo exits 1 loudly and says sudo was not found (not "update failed (exit 127)").
#   N0-N17 negative controls: the lint rules flag each violating in-memory workflow text (each mutation must change the
#       text), and the good text is not flagged.
#
# A1-A7 and A10-A15 run the script with PATH shims in a scratch directory: a fake sudo that logs its argv and execs it,
# and a fake apt-get and find that never run the real tools. Timeouts are tiny so the file stays fast. No sleep: the hung
# fakes wait with zselect.

source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

typeset ROOT="${0:A:h:h:h}"
cd "${ROOT}" || exit 1

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
test_start() { print -r -- "[TEST] $1"; }
test_pass()  { print -r -- "[PASS] $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -r -- "[FAIL] $1: $2"; (( ++TESTS_FAILED )); }
# report LABEL DETAIL: passes when DETAIL is empty, otherwise fails with DETAIL.
report() { if [[ -n "$2" ]]; then test_fail "$1" "$2"; else test_pass "$1"; fi; }

# The documented total budget default (seconds) and the tail the script needs beyond it (cleanup and slack). Pinned here
# until the script documents its default constant; a step's timeout-minutes * 60 must reach their sum.
typeset -i APT_BUDGET_DEFAULT=420
typeset -i APT_TAIL_SECONDS=90
typeset -i APT_MIN_STEP_SECONDS=$(( APT_TAIL_SECONDS + APT_BUDGET_DEFAULT ))

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" || exit 1
[[ -n "${SCRATCH}" ]] || exit 1
typeset SHIM="${SCRATCH}/shim"
typeset SCRIPT="${ROOT}/.github/scripts/ci-apt-install.py"
typeset TAB=$'\t'
mkdir -p "${SHIM}"

# ---------------------------------------------------------------------------------------------- the PATH shims
cat > "${SHIM}/sudo" <<'EOF'
#!/usr/bin/env zsh
# Fake sudo: log the argv as one tab-separated line, then run it (the shim directory is first on PATH).
IFS=$'\t'
print -r -- "$*" >> "${FAKE_APT_LOG}"
exec "$@"
EOF
cat > "${SHIM}/apt-get" <<'EOF'
#!/usr/bin/env zsh
# Fake apt-get: never the real one. install behaves per FAKE_INSTALL_MODE (ok | failN | always | hang-once | hang-always).
typeset n=0
if [[ "$1" == install ]]; then
    [[ -f "${FAKE_COUNTER}" ]] && n="$(<"${FAKE_COUNTER}")"
    (( n++ ))
    print -r -- "${n}" > "${FAKE_COUNTER}"
fi
case "$1" in
    update|clean) exit 0 ;;
    install)
        case "${FAKE_INSTALL_MODE}" in
            failN) (( n <= FAKE_INSTALL_FAILS )) && exit 100; exit 0 ;;
            always) exit 100 ;;
            hang-always) zmodload zsh/zselect && zselect -t 6000; exit 0 ;;
            hang-once)
                if (( n == 1 )); then
                    # The leader records its own pid, then runs a long-waiting child (60 s) in the same process group
                    # and waits for it. Only a kill of the whole group stops the child; a leader-only kill leaves it.
                    print -r -- "$$" >> "${FAKE_PIDS}"
                    zsh -fc 'print -r -- "$$" >> "$FAKE_PIDS"; zmodload zsh/zselect && zselect -t 6000' >/dev/null 2>&1
                fi
                exit 0 ;;
        esac ;;
esac
exit 0
EOF
cat > "${SHIM}/find" <<'EOF'
#!/usr/bin/env zsh
# Fake find: never the real one. Exits with FAKE_FIND_RC (the cleanup call itself is logged by the sudo shim).
exit "${FAKE_FIND_RC:-0}"
EOF
chmod 755 "${SHIM}/sudo" "${SHIM}/apt-get" "${SHIM}/find"

# ---------------------------------------------------------------------------------------------- run and read helpers
typeset RUN_RC RUN_OUT RUN_ERR RUN_LOG RUN_PIDS RUN_SECS
# Per-case overrides, set by the caller and cleared after the run: RUN_ENV (NAME=VALUE words, applied last),
# RUN_PATH (replaces the default PATH), RUN_PY (the python3 that runs the script).
typeset -a RUN_ENV=()
typeset RUN_PATH="" RUN_PY=""
# run_apt DIR MODE FAILS FIND_RC [PACKAGES...]: one run of the script under the shims. Sets RUN_RC, RUN_OUT, RUN_ERR,
# RUN_LOG, RUN_PIDS and RUN_SECS. The environment is cleared and HOME is the case directory.
run_apt() {
    local dir="$1" mode="$2" fails="$3" findrc="$4" t0 t1 py runpath
    shift 4
    py="${RUN_PY:-python3}"
    runpath="${RUN_PATH:-${SHIM}:/usr/local/bin:/usr/bin:/bin}"
    mkdir -p "${dir}"
    rm -f "${dir}/counter.txt" "${dir}/pids.txt" "${dir}/apt.log"
    : > "${dir}/apt.log"
    RUN_OUT="${dir}/out.txt"; RUN_ERR="${dir}/err.txt"; RUN_LOG="${dir}/apt.log"; RUN_PIDS="${dir}/pids.txt"
    t0="$(vde_test_now)"
    timeout 40 env -i HOME="${dir}" PATH="${runpath}" \
        FAKE_APT_LOG="${RUN_LOG}" FAKE_COUNTER="${dir}/counter.txt" FAKE_PIDS="${RUN_PIDS}" \
        FAKE_INSTALL_MODE="${mode}" FAKE_INSTALL_FAILS="${fails}" FAKE_FIND_RC="${findrc}" \
        VDE_CI_APT_UPDATE_TIMEOUT=2 VDE_CI_APT_INSTALL_TIMEOUT=2 VDE_CI_APT_RETRY_DELAY=0 \
        "${RUN_ENV[@]}" \
        "${py}" .github/scripts/ci-apt-install.py "$@" > "${RUN_OUT}" 2> "${RUN_ERR}"
    RUN_RC=$?
    t1="$(vde_test_now)"
    RUN_SECS=$(( t1 - t0 ))
}

# count_in FILE PATTERN: how many lines of FILE match PATTERN (a glob, as in [[ == ]]). Zero if FILE is missing.
count_in() {
    local l n=0
    local -a ll
    [[ -f "$1" ]] || { print -r -- 0; return 0; }
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do [[ "$l" == ${~2} ]] && (( ++n )); done
    print -r -- "$n"
}

# first_match FILE PATTERN: prints the first line of FILE that matches PATTERN.
first_match() {
    local l
    local -a ll
    [[ -f "$1" ]] || return 1
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do [[ "$l" == ${~2} ]] && { print -r -- "$l"; return 0; }; done
    return 1
}

# call_kinds FILE: the kinds of the logged apt-get and find calls, in order, comma-separated.
call_kinds() {
    local l k
    local -a ll out
    [[ -f "$1" ]] || { print -r -- ""; return 0; }
    ll=("${(@f)$(<"$1")}")
    for l in "${ll[@]}"; do
        [[ -z "$l" ]] && continue
        k=other
        [[ "$l" == "apt-get${TAB}update"* ]] && k=update
        [[ "$l" == "apt-get${TAB}install"* ]] && k=install
        [[ "$l" == "apt-get${TAB}clean"* ]] && k=clean
        [[ "$l" == "find${TAB}"* ]] && k=find
        out+=("$k")
    done
    print -r -- "${(j:,:)out}"
}

# pid_running PID: true when /proc/PID exists and is not a zombie (a reaped-or-not zombie has already exited).
pid_running() {
    local st
    [[ -r "/proc/$1/stat" ]] || return 1
    st="$(<"/proc/$1/stat")" || return 1
    [[ "${st}" == *") Z "* ]] && return 1
    return 0
}

# alive_pids FILE: how many of the pids listed in FILE are still running.
alive_pids() {
    local p n=0
    local -a ps
    [[ -f "$1" ]] || { print -r -- 0; return 0; }
    ps=("${(@f)$(<"$1")}")
    for p in "${ps[@]}"; do [[ -n "$p" ]] && pid_running "$p" && (( ++n )); done
    print -r -- "$n"
}

# kill_recorded FILE: best-effort SIGKILL of every pid in FILE that is still running (test cleanup only).
kill_recorded() {
    local p
    local -a ps
    [[ -f "$1" ]] || return 0
    ps=("${(@f)$(<"$1")}")
    for p in "${ps[@]}"; do [[ -n "$p" ]] && pid_running "$p" && kill -9 "$p" 2>/dev/null; done
    return 0
}

# ---------------------------------------------------------------------------------------------- A1-A7: the script under shims
test_start "A1 success on the first try: update and install -y with the four -o options and the packages, clean, lists cleanup, in order; exit 0"
typeset -a why=()
run_apt "${SCRATCH}/A1" ok 0 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,clean,find" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
typeset a1_inst="$(first_match "${RUN_LOG}" "apt-get${TAB}install${TAB}-y${TAB}*")"
typeset a1_upd="$(first_match "${RUN_LOG}" "apt-get${TAB}update*")"
typeset o
for o in "Acquire::Retries=3" "Acquire::http::Timeout=30" "Acquire::https::Timeout=30" "DPkg::Lock::Timeout=60"; do
    [[ "$a1_inst" == *"-o${TAB}${o}"* ]] || why+=("install lacks -o ${o}")
    [[ "$a1_upd" == *"-o${TAB}${o}"* ]] || why+=("update lacks -o ${o}")
done
[[ "$a1_inst" == *"${TAB}zsh${TAB}jq" ]] || why+=("install does not end with the packages [${a1_inst}]")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: update ok*") == 1 )) || why+=("no single update ok line")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: install ok*") == 1 )) || why+=("no single install ok line")
report "A1 success on the first try (calls, options on update and install, packages, order, ok lines)" "${(j:; :)why}"

test_start "A2 install fails twice then succeeds: exit 0, three attempts, update re-run each attempt"
why=()
run_apt "${SCRATCH}/A2" failN 2 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,update,install,update,install,clean,find" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
(( $(count_in "${RUN_OUT}" "*FAILED \(exit 100\)*") == 2 )) || why+=("expected two FAILED (exit 100) lines")
(( $(count_in "${RUN_OUT}" "*attempt 3/3: install ok*") == 1 )) || why+=("no attempt 3/3 install ok line")
report "A2 install fails twice, then succeeds" "${(j:; :)why}"

test_start "A3 every attempt fails: exit 1, VDE_CI_APT_ATTEMPTS (default 3) attempts, stderr names the step and exit status, nothing after"
why=()
run_apt "${SCRATCH}/A3" always 0 0 zsh jq
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,update,install,update,install" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
typeset a3_err="$(<"${RUN_ERR}")"
[[ "${a3_err}" == *install* && "${a3_err}" == *100* ]] || why+=("stderr does not name install and exit 100")
report "A3 every attempt fails" "${(j:; :)why}"

test_start "A4 a hang: whole group killed at its timeout (TIMEOUT), the next attempt succeeds, no fake apt-get left, under 10 s"
why=()
run_apt "${SCRATCH}/A4" hang-once 0 0 zsh jq
(( RUN_RC != 124 )) || why+=("hard ceiling hit: the script hung past 40 s (exit 124)")
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
(( RUN_SECS < 10 )) || why+=("the whole run took ${RUN_SECS} s, not under 10 s")
(( $(count_in "${RUN_OUT}" "*attempt 1/3: install TIMEOUT*") == 1 )) || why+=("no attempt 1/3 install TIMEOUT line")
(( $(count_in "${RUN_OUT}" "*attempt 2/3: install ok*") == 1 )) || why+=("no attempt 2/3 install ok line")
(( $(count_in "${RUN_PIDS}" "[0-9]*") >= 2 )) || why+=("leader and child pids not both recorded: the case is vacuous")
(( $(alive_pids "${RUN_PIDS}") == 0 )) || why+=("a fake apt-get (leader or its child) is still running after the run")
report "A4 a hang is killed at its timeout (whole group) and retried, under 10 s" "${(j:; :)why}"
kill_recorded "${RUN_PIDS}"

test_start "A5 usage: no packages, or a name outside the pattern, exits 2 before anything runs"
why=()
[[ -f "${SCRIPT}" ]] || why+=("script missing: ${SCRIPT}")
run_apt "${SCRATCH}/A5-none" ok 0 0
(( RUN_RC == 2 )) || why+=("no packages: exit ${RUN_RC}")
[[ ! -s "${RUN_LOG}" ]] || why+=("no packages: something ran")
typeset -i i5=0
typeset bad
for bad in "a b" 'x;y' '$(id)' "-oFoo" "UPPER"; do
    (( ++i5 ))
    run_apt "${SCRATCH}/A5-${i5}" ok 0 0 "${bad}"
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}")
    [[ ! -s "${RUN_LOG}" ]] || why+=("[${bad}] something ran")
done
report "A5 usage errors exit 2 and run nothing" "${(j:; :)why}"

test_start "A6 a failing cleanup prints a warning and does not fail the job"
why=()
run_apt "${SCRATCH}/A6" ok 0 1 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,clean,find" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
typeset a6_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
[[ "${(L)a6_all}" == *warning* ]] || why+=("no warning printed for the failing cleanup")
report "A6 a failing cleanup is a warning, not a failure" "${(j:; :)why}"

test_start "A7 packages go to apt-get as separate argv elements, in order (g++, libc6:amd64)"
why=()
run_apt "${SCRATCH}/A7" ok 0 0 'g++' 'libc6:amd64'
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
typeset a7_inst="$(first_match "${RUN_LOG}" "apt-get${TAB}install*")"
[[ "${a7_inst}" == *"${TAB}g++${TAB}libc6:amd64" ]] || why+=("install line [${a7_inst}] does not end with the two packages in order")
report "A7 packages are separate argv elements, in order" "${(j:; :)why}"

# ---------------------------------------------------------------------------------------------- A8: workflow lint (text)
typeset -a lint_viol lint_steps
# lint_workflow LABEL TEXT: appends findings to lint_viol and each Install dependencies / Install zsh step to lint_steps.
#   R1  a raw package-tool token (apt-get, apt install/update/upgrade, apt-cache, dpkg -i, dpkg --install) on any line
#       that is not the script call.
#   R2  a shell: bash, sh, dash or ksh.
#   R3  Install dependencies / Install zsh: shell python3 {0}; exactly one line `sys.exit(subprocess.run([...
#       ci-apt-install.py...]).returncode)` and no other sys.exit; the list form with zsh as an element; no shell=True,
#       no os.system or os.popen, no string command.
#   R4  every other Install step: the first non-comment line of its run body is `setopt errexit pipefail`.
#   R5  every Install step: timeout-minutes present, * 60 >= the script budget (APT_MIN_STEP_SECONDS), and <= its job's
#       timeout-minutes (the job must have one).
lint_workflow() {
    local label="$1" k i e ind nm shellv hasto stepto r v tok job bline bk t lead runall tl ln exact nexit
    local curjob="" ignored
    local -a ll jobof
    local -A jobto
    ll=("${(@f)2}")
    local n=${#ll}
    # Pass 1: the job each line belongs to, and each job's own timeout-minutes (4-space key under the job header).
    for (( i = 1; i <= n; i++ )); do
        if [[ "${ll[i]}" =~ '^  ([A-Za-z_][A-Za-z0-9_-]*):[[:space:]]*$' ]]; then curjob="${match[1]}"; fi
        jobof[i]="${curjob}"
        if [[ -n "${curjob}" && "${ll[i]}" =~ '^    timeout-minutes:[[:space:]]*([0-9]+)[[:space:]]*$' ]]; then
            jobto[${curjob}]="${match[1]}"
        fi
    done
    # Pass 2: R1 and R2, line by line.
    for (( i = 1; i <= n; i++ )); do
        if [[ "${ll[i]}" != *ci-apt-install.py* ]]; then
            for tok in "apt-get" "apt install" "apt update" "apt upgrade" "apt-cache" "dpkg -i" "dpkg --install"; do
                if [[ "${ll[i]}" == *"${tok}"* ]]; then
                    lint_viol+=("R1 ${label}:${i} raw package-tool token \"${tok}\"")
                    break
                fi
            done
        fi
        if [[ "${ll[i]}" =~ '^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*(.*)$' ]]; then
            v="${match[2]}"
            if [[ "$v" =~ '(^|[^A-Za-z])(bash|sh|dash|ksh)([^A-Za-z]|$)' ]]; then
                lint_viol+=("R2 ${label}:${i} shell: ${v}")
            fi
        fi
    done
    # Pass 3: the steps. Only steps named Install* are judged.
    for (( i = 1; i <= n; i++ )); do
        [[ "${ll[i]}" =~ '^([[:space:]]*)-[[:space:]]+name:[[:space:]]*(.*)$' ]] || continue
        ind=${#match[1]}
        nm="${match[2]}"
        [[ "$nm" =~ '^(.*[^[:space:]])[[:space:]]*$' ]] && nm="${match[1]}"
        [[ "$nm" == Install* ]] || continue
        e=$(( i + 1 ))
        while (( e <= n )); do
            if [[ -n "${ll[e]//[[:space:]]/}" ]]; then
                lead="${ll[e]%%[! ]*}"
                (( ${#lead} <= ind )) && break
            fi
            (( e += 1 ))
        done
        shellv=""; hasto=0; stepto=0; r=0
        for (( k = i; k < e; k++ )); do
            if [[ "${ll[k]}" =~ '^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*(.*)$' ]]; then shellv="${match[2]}"; fi
            if [[ "${ll[k]}" =~ '^[[:space:]]*timeout-minutes:[[:space:]]*([0-9]+)' ]]; then
                hasto=1; stepto="${match[1]}"
            fi
            if (( ! r )) && [[ "${ll[k]}" =~ '^[[:space:]]*(-[[:space:]]+)?run:' ]]; then r=$k; fi
        done

        # R5: budget and timeouts.
        job="${jobof[i]}"
        if (( ! hasto )); then
            lint_viol+=("R5 ${label}:${i} \"${nm}\" needs timeout-minutes")
        else
            if [[ -z "${jobto[${job}]-}" ]]; then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" job \"${job}\" has no timeout-minutes")
            elif (( stepto > ${jobto[${job}]} )); then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" timeout-minutes ${stepto} exceeds its job's ${jobto[${job}]}")
            fi
            if (( stepto * 60 < APT_MIN_STEP_SECONDS )); then
                lint_viol+=("R5 ${label}:${i} \"${nm}\" timeout-minutes ${stepto} is below the budget minimum of $(( (APT_MIN_STEP_SECONDS + 59) / 60 )) minutes")
            fi
        fi

        # R4: a non-python3 Install step must open its run body with exactly `setopt errexit pipefail`.
        if [[ "${shellv}" != "python3 {0}" ]]; then
            bline=""
            if (( r )); then
                if [[ "${ll[r]}" =~ '^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*(.*)$' ]]; then
                    v="${match[2]}"
                    if [[ "$v" == "|" || -z "$v" ]]; then
                        for (( bk = r + 1; bk < e; bk++ )); do
                            t="${ll[bk]}"
                            [[ "$t" =~ '^[[:space:]]*$' || "$t" =~ '^[[:space:]]*#' ]] && continue
                            bline="$t"
                            break
                        done
                    else
                        bline="$v"
                    fi
                fi
            fi
            [[ "$bline" =~ '^[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]] && bline="${match[1]}"
            [[ "$bline" == "setopt errexit pipefail" ]] || \
                lint_viol+=("R4 ${label}:${i} \"${nm}\" first run line must be setopt errexit pipefail (got: ${bline:-none})")
        fi

        # R3: the two python3 bootstrap steps.
        [[ "$nm" == "Install dependencies" || "$nm" == "Install zsh" ]] || continue
        lint_steps+=("${label}:${i} ${nm}")
        [[ "$shellv" == "python3 {0}" ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" needs shell: python3 {0} (got: ${shellv:-none})")
        if (( ! r )); then
            lint_viol+=("R3 ${label}:${i} \"${nm}\" has no run: line")
            continue
        fi
        # The step is `shell: python3 {0}`, so its run: body is Python source, not a shell line.
        runall="${(j: :)ll[r,e-1]}"
        [[ "$runall" =~ 'subprocess\.run\(\[[^]]*ci-apt-install\.py[^]]*\]' ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" has no script call")
        [[ "$runall" =~ 'ci-apt-install\.py"[[:space:]]*,[[:space:]]*"zsh"' ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" does not pass zsh as a list element")
        [[ "$runall" == *shell=True* ]] && lint_viol+=("R3 ${label}:${i} \"${nm}\" uses shell=True")
        [[ "$runall" == *os.system* || "$runall" == *os.popen* ]] && lint_viol+=("R3 ${label}:${i} \"${nm}\" uses os.system or os.popen")
        if [[ "$runall" == *"subprocess.run("* ]]; then
            tl="${runall#*subprocess.run\(}"
            tl="${tl##[[:space:]]#}"
            [[ "$tl" == \[* ]] || lint_viol+=("R3 ${label}:${i} \"${nm}\" passes a string command to subprocess.run")
        fi
        # Exactly one exit line, the call's returncode, and no other sys.exit.
        exact=0; nexit=0
        for (( k = r; k < e; k++ )); do
            ln="${ll[k]}"
            [[ "$ln" =~ '^[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]] && ln="${match[1]}"
            [[ "$ln" == *"sys.exit("* ]] && (( ++nexit ))
            [[ "$ln" =~ '^sys\.exit\(subprocess\.run\(\[[^]]*ci-apt-install\.py[^]]*\]\)\.returncode\)$' ]] && (( ++exact ))
        done
        (( exact == 1 && nexit == 1 )) || lint_viol+=("R3 ${label}:${i} \"${nm}\" does not exit with the script status: need exactly one sys.exit(subprocess.run([... ci-apt-install.py ...]).returncode) and no other sys.exit")
    done
}

# lint_pick PREFIX: prints the lint_viol entries that start with PREFIX, one per line.
lint_pick() {
    local v
    for v in "${lint_viol[@]}"; do [[ "$v" == ${1}* ]] && print -r -- "$v"; done
}

lint_viol=(); lint_steps=()
typeset wf
for wf in "${ROOT}"/.github/workflows/*.yml(N); do
    lint_workflow "${wf:t}" "$(<"${wf}")"
done

typeset r1 r2 r3 r4 r5
r1="$(lint_pick R1)"; r2="$(lint_pick R2)"; r3="$(lint_pick R3)"; r4="$(lint_pick R4)"; r5="$(lint_pick R5)"

test_start "A8a no workflow run line uses a raw package-tool token (apt-get, apt install/update/upgrade, apt-cache, dpkg -i/--install)"
report "A8a no raw package-tool token outside the script call" "${r1//$'\n'/; }"

test_start "A8b no workflow step uses shell: bash, sh, dash or ksh"
report "A8b no workflow step uses shell: bash, sh, dash or ksh" "${r2//$'\n'/; }"

test_start "A8c every Install dependencies / Install zsh step: shell python3 {0}, timeout-minutes, one exact exit line for the script status, one list call with zsh"
typeset a8c="${r3//$'\n'/; }"
(( ${#lint_steps} >= 1 )) || a8c="${a8c}; no Install step found (vacuous)"
report "A8c every bootstrap Install step calls the script and exits with its status (${#lint_steps} steps found in the files)" "${a8c}"

test_start "A8d every other Install step (not python3) opens its run body with setopt errexit pipefail (R4)"
report "A8d every non-python3 Install step has setopt errexit pipefail first (R4)" "${r4//$'\n'/; }"

test_start "A8e every Install step: timeout-minutes covers the script budget and fits inside its job's timeout-minutes (R5)"
report "A8e every Install step fits the budget and its job (R5)" "${r5//$'\n'/; }"

# N: negative controls on in-memory workflow text. Each mutation must change the text, and the lint must flag it.
typeset -a WF_GOOD=(
    "jobs:"
    "  lint:"
    "    runs-on: ubuntu-latest"
    "    timeout-minutes: 20"
    "    steps:"
    "      - uses: actions/checkout@v4"
    "      - name: Install dependencies"
    "        shell: python3 {0}"
    "        timeout-minutes: 10"
    "        run: |"
    "          import subprocess, sys"
    '          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]).returncode)'
    "      - name: Run lint"
    "        shell: zsh {0}"
    "        run: make lint"
)

# neg_check LABEL TEXT WANT: TEXT must differ from the good text (expect_changed), the lint must report WANT in it.
neg_check() {
    local label="$1" text="$2" want="$3" v hit=0
    if [[ "${text}" == "${(F)WF_GOOD}" ]]; then
        test_fail "${label}" "vacuous control: the mutation did not change the text"
        return 0
    fi
    lint_viol=(); lint_steps=()
    lint_workflow "ctl" "${text}"
    for v in "${lint_viol[@]}"; do [[ "$v" == *"${want}"* ]] && hit=1; done
    if (( hit )); then test_pass "${label}"; else test_fail "${label}" "the lint did not report '${want}'"; fi
}

# neg_clean LABEL TEXT WANT_ABSENT: TEXT must differ from the good text, and the lint must NOT report WANT_ABSENT in it.
neg_clean() {
    local label="$1" text="$2" absent="$3" v hit=0
    if [[ "${text}" == "${(F)WF_GOOD}" ]]; then
        test_fail "${label}" "vacuous control: the text is unchanged"
        return 0
    fi
    lint_viol=(); lint_steps=()
    lint_workflow "ctl" "${text}"
    for v in "${lint_viol[@]}"; do [[ "$v" == *"${absent}"* ]] && hit=1; done
    if (( hit )); then test_fail "${label}" "the lint reported '${absent}' on a text that should pass"; else test_pass "${label}"; fi
}

test_start "N0 baseline: the good in-memory workflow is not flagged and has one Install step"
lint_viol=(); lint_steps=()
lint_workflow "ctl" "${(F)WF_GOOD}"
report "N0 baseline: the good in-memory workflow is not flagged" "${(j:; :)lint_viol}"
(( ${#lint_steps} == 1 )) || test_fail "N0 baseline step count" "expected 1 Install step, got ${#lint_steps}"

typeset -a wf_n
typeset -i kn
test_start "N1 a raw apt-get line in an Install step is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["sudo", "apt-get", "install", "-y", "zsh", "jq"]).returncode)'
neg_check "N1 a raw apt-get line is flagged (R1)" "${(F)wf_n}" "R1"

test_start "N2 a shell: bash Install step is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*shell: python3*]}
wf_n[kn]="        shell: bash"
neg_check "N2 shell: bash is flagged (R2)" "${(F)wf_n}" "R2"

test_start "N3 an Install step with no timeout-minutes is flagged"
wf_n=("${(@)WF_GOOD:#        timeout-minutes:*}")
neg_check "N3 a missing step timeout-minutes is flagged (R5)" "${(F)wf_n}" "needs timeout-minutes"

test_start "N4 an Install step that does not call the script is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["echo", "zsh", "jq"]).returncode)'
neg_check "N4 a missing script call is flagged (R3)" "${(F)wf_n}" "has no script call"

test_start "N5 an Install step with shell=True is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"], shell=True).returncode)'
neg_check "N5 shell=True is flagged (R3)" "${(F)wf_n}" "uses shell=True"

test_start "N6 an Install step that passes a string command to subprocess.run is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run("python3 .github/scripts/ci-apt-install.py zsh", check=True).returncode)'
neg_check "N6 a string command is flagged (R3)" "${(F)wf_n}" "passes a string command"

test_start "N7 an Install step whose script call omits the zsh element is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "jq"]).returncode)'
neg_check "N7 a missing zsh element is flagged (R3)" "${(F)wf_n}" "does not pass zsh as a list element"

test_start "N8 an Install step that does not exit with the script status is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"])'
neg_check "N8 a missing exit status is flagged (R3)" "${(F)wf_n}" "does not exit with the script status"

test_start "N9 sys.exit(0) after the script call (the status swallowed) is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]=$'          subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"])\n          sys.exit(0)'
neg_check "N9 sys.exit(0) after the call is flagged (R3)" "${(F)wf_n}" "does not exit with the script status"

test_start "N10 a missing .returncode on the exit line is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"]))'
neg_check "N10 a missing .returncode is flagged (R3)" "${(F)wf_n}" "does not exit with the script status"

test_start "N11 check=False on the script call is flagged"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*ci-apt-install.py*]}
wf_n[kn]='          sys.exit(subprocess.run(["python3", ".github/scripts/ci-apt-install.py", "zsh", "jq"], check=False).returncode)'
neg_check "N11 check=False is flagged (R3)" "${(F)wf_n}" "does not exit with the script status"

test_start "N12 each raw package-tool token in a run line is flagged (R1): apt install, apt update, apt upgrade, apt-cache, dpkg -i, dpkg --install"
typeset -a r1_cmds=("apt install -y jq" "apt update" "apt upgrade" "apt-cache policy jq" "dpkg -i x.deb" "dpkg --install x.deb")
typeset cmd
for cmd in "${r1_cmds[@]}"; do
    wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)*run: make lint]}
    wf_n[kn]="        run: sudo ${cmd}"
    neg_check "N12 raw '${cmd}' in a run line is flagged (R1)" "${(F)wf_n}" "R1"
done

test_start "N13 a non-python3 Install step without setopt errexit pipefail is flagged (R4)"
wf_n=("${WF_GOOD[@]}" "      - name: Install lint tools" "        shell: zsh {0}" "        timeout-minutes: 10" "        run: |" "          make tools")
neg_check "N13 an Install zsh step without setopt is flagged (R4)" "${(F)wf_n}" "R4"

test_start "N14 the same step with setopt errexit pipefail (after a comment and a blank line) is not flagged (R4)"
wf_n=("${WF_GOOD[@]}" "      - name: Install lint tools" "        shell: zsh {0}" "        timeout-minutes: 10" "        run: |" "          # tools" "" "          setopt errexit pipefail" "          make tools")
neg_clean "N14 setopt first (after comments) passes R4" "${(F)wf_n}" "R4"

test_start "N15 a step timeout-minutes too small for the budget is flagged (R5)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)        timeout-minutes:*]}
wf_n[kn]="        timeout-minutes: 8"
neg_check "N15 timeout-minutes 8 is flagged (R5)" "${(F)wf_n}" "is below the budget minimum"

test_start "N16 a step timeout-minutes larger than its job's is flagged (R5)"
wf_n=("${WF_GOOD[@]}"); kn=${wf_n[(i)    timeout-minutes:*]}
wf_n[kn]="    timeout-minutes: 5"
neg_check "N16 a step larger than its job is flagged (R5)" "${(F)wf_n}" "exceeds its job"

test_start "N17 a job with no timeout-minutes is flagged (R5)"
wf_n=("${(@)WF_GOOD:#    timeout-minutes:*}")
neg_check "N17 a job without timeout-minutes is flagged (R5)" "${(F)wf_n}" "has no timeout-minutes"

# ---------------------------------------------------------------------------------------------- A9: docs
typeset DOC="${ROOT}/docs/governance/bash-exceptions.md"
typeset -i rows=0 para=0
typeset l
typeset -a dl
while IFS= read -r l; do dl+=("$l"); done < "${DOC}"
for l in "${dl[@]}"; do
    [[ "$l" =~ '^\| `\.github/workflows/' ]] && (( ++rows ))
    [[ "$l" != '|'* && "$l" == *'.github/workflows/'* && "$l" == *'may use bash'* ]] && (( ++para ))
done

test_start "A9a bash-exceptions.md has no table row that names a workflow file"
a9a_detail=""; (( rows == 0 )) || a9a_detail="${rows} row(s) name a .github/workflows/ file"
report "A9a no workflow table row in bash-exceptions.md (${rows} found)" "${a9a_detail}"

test_start "A9b the CI-bootstrap paragraph no longer says a workflow step may use bash"
a9b_detail=""; (( para == 0 )) || a9b_detail="${para} paragraph line(s) still allow bash in a workflow step"
report "A9b no paragraph lets a workflow step use bash" "${a9b_detail}"

# ---------------------------------------------------------------------------------------------- A10-A15: the script's budget and validation
test_start "A10 total budget: VDE_CI_APT_TOTAL_BUDGET=3 stops a hanging retry loop with exit 1 within about 6 s, and says the budget was exhausted"
why=()
RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET=3 VDE_CI_APT_ATTEMPTS=5)
run_apt "${SCRATCH}/A10" hang-always 0 0 zsh jq
RUN_ENV=()
(( RUN_RC != 124 )) || why+=("hard ceiling hit: the script ran past 40 s (exit 124)")
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
(( RUN_SECS <= 7 )) || why+=("the run took ${RUN_SECS} s, want about 6 s")
typeset a10_all="$(<"${RUN_OUT}")$(<"${RUN_ERR}")"
a10_all="${(L)a10_all}"
[[ "$a10_all" == *budget* && "$a10_all" == *exhaust* ]] || why+=("no line says the budget was exhausted")
report "A10 the total budget stops the retries (exit 1, about 6 s, budget exhausted)" "${(j:; :)why}"

test_start "A11 a bad total budget (0, -1, nan, inf, 1e9, 99999) exits 2 before anything runs"
why=()
for bad in 0 -1 nan inf 1e9 99999; do
    RUN_ENV=(VDE_CI_APT_TOTAL_BUDGET="${bad}")
    run_apt "${SCRATCH}/A11-${bad}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}, want 2")
    [[ ! -s "${RUN_LOG}" ]] || why+=("[${bad}] something ran")
done
report "A11 a bad total budget is a usage error (exit 2, nothing run)" "${(j:; :)why}"

test_start "A12 VDE_CI_APT_RETRY_DELAY 1e300 and 1e9 exit 2 (usage, not a traceback); 300 (the maximum) is accepted"
why=()
for bad in 1e300 1e9; do
    RUN_ENV=(VDE_CI_APT_RETRY_DELAY="${bad}")
    run_apt "${SCRATCH}/A12-${bad}" ok 0 0 zsh jq
    RUN_ENV=()
    (( RUN_RC == 2 )) || why+=("[${bad}] exit ${RUN_RC}, want 2")
    [[ "$(<"${RUN_ERR}")" != *Traceback* ]] || why+=("[${bad}] a Python traceback was printed")
done
RUN_ENV=(VDE_CI_APT_RETRY_DELAY=300)
run_apt "${SCRATCH}/A12-300" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 0 )) || why+=("the maximum 300 was refused: exit ${RUN_RC}")
report "A12 an out-of-range retry delay is a usage error (300 accepted)" "${(j:; :)why}"

test_start "A13 VDE_CI_APT_ATTEMPTS with a non-ASCII digit (Arabic-Indic three) exits 2 before anything runs"
why=()
RUN_ENV=(VDE_CI_APT_ATTEMPTS='٣')
run_apt "${SCRATCH}/A13" ok 0 0 zsh jq
RUN_ENV=()
(( RUN_RC == 2 )) || why+=("exit ${RUN_RC}, want 2")
[[ ! -s "${RUN_LOG}" ]] || why+=("something ran")
report "A13 a non-ASCII digit in VDE_CI_APT_ATTEMPTS is a usage error" "${(j:; :)why}"

test_start "A14 apt-get update carries the -o options: Acquire::Retries=3, Acquire::http/https::Timeout=30, DPkg::Lock::Timeout=60"
why=()
run_apt "${SCRATCH}/A14" ok 0 0 zsh jq
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
typeset a14_upd="$(first_match "${RUN_LOG}" "apt-get${TAB}update*")"
[[ -n "$a14_upd" ]] || why+=("no apt-get update call logged")
for o in "Acquire::Retries=3" "Acquire::http::Timeout=30" "Acquire::https::Timeout=30" "DPkg::Lock::Timeout=60"; do
    [[ "$a14_upd" == *"-o${TAB}${o}"* ]] || why+=("update lacks -o ${o}")
done
report "A14 apt-get update carries the four -o options" "${(j:; :)why}"

test_start "A15 a PATH without sudo exits 1 loudly and says sudo was not found (not 'update failed (exit 127)')"
why=()
mkdir -p "${SCRATCH}/A15-nosudo"
RUN_PATH="${SCRATCH}/A15-nosudo"
RUN_PY="$(python3 -c 'import sys; print(sys.executable)')"
run_apt "${SCRATCH}/A15" ok 0 0 zsh jq
RUN_PATH=""; RUN_PY=""
(( RUN_RC == 1 )) || why+=("exit ${RUN_RC}, want 1")
typeset a15_err="$(<"${RUN_ERR}")"
a15_err="${(L)a15_err}"
[[ "$a15_err" == *sudo* && "$a15_err" == *"not found"* ]] || why+=("stderr does not say sudo was not found")
[[ "$a15_err" != *"exit 127"* ]] || why+=("stderr reports exit 127 instead of the missing sudo")
[[ ! -s "${RUN_LOG}" ]] || why+=("something ran")
report "A15 a missing sudo fails loudly and names sudo" "${(j:; :)why}"

echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
