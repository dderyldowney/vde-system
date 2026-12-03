#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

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
#   G1  outside CI (neither GITHUB_ACTIONS=true nor VDE_CI_APT_ALLOW_LOCAL=1, a clean env) the script exits 2 before
#       running anything: the shim log is empty, stderr says it refuses to run outside CI and names both ways to allow it.
#   G2  GITHUB_ACTIONS=true runs normally (existing behaviour).
#   G3  VDE_CI_APT_ALLOW_LOCAL=1 runs normally (the harness sets it for every case above).
#   G4  the values are exact: GITHUB_ACTIONS must be exactly true, VDE_CI_APT_ALLOW_LOCAL exactly 1; false, TRUE, yes, 0,
#       empty (and true for the allow var) are refused (exit 2, nothing ran).
#   G5  the cleanup directory is /var/lib/apt/lists by default; VDE_CI_APT_LISTS_DIR overrides it only with the allow var;
#       in CI (GITHUB_ACTIONS=true, no allow var) the override is ignored.
#   G6  an unsafe override with the allow var is a usage error (exit 2, nothing ran): empty, relative, /, /home, /home/<u>,
#       /root, /etc, /usr, /var, /var/lib, a path under two components, a path with .., the HOME itself, and a path directly
#       under HOME that is not below a .scratch directory.
#   G7  negative controls for the G1/G4/G6 checker: it flags an accepted run, a run that ran something, and a bad message,
#       and it passes a clean refusal.
#   G8  VDE_CI_APT_LISTS_DIR is an ALLOWLIST (with the allow var): it must be absolute, free of '..', and have a path
#       component named exactly .scratch. Refused (exit 2, nothing ran): /usr/share/x, /opt/data, /srv/x, /mnt/disk/x,
#       /tmp/lists, /var/log/x, /media/u/disk, /home/someone/.scratchy/x, /home/someone/scratch/x, /.scratch. Accepted: a
#       scratch path below .scratch, with the find call targeting exactly that path. G8c: negative controls for the
#       accepted-run checker (it flags a refusal, a run with no find, and a find on the wrong path; it passes a clean run).
#
# A1-A7 and A10-A15 run the script with PATH shims in a scratch directory: a fake sudo that logs its argv and execs it,
# and a fake apt-get and find that never run the real tools. Timeouts are tiny so the file stays fast. No sleep: the hung
# fakes wait with zselect.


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
        VDE_CI_APT_ALLOW_LOCAL=1 \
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

# ---------------------------------------------------------------------------------------------- G1-G7: the local guard
# run_guard HOMEV DIR [PACKAGES...]: one run in a CLEAN environment (env -i) holding only the shim variables and the
# RUN_XENV words (NAME=VALUE). Nothing is inherited, so GITHUB_ACTIONS and VDE_CI_APT_ALLOW_LOCAL are set only when a
# case puts them in RUN_XENV. HOMEV is the HOME the script sees. Sets RUN_RC, RUN_OUT, RUN_ERR, RUN_LOG, RUN_PIDS.
typeset -a RUN_XENV=()
run_guard() {
    local homev="$1" dir="$2"
    shift 2
    mkdir -p "${dir}"
    rm -f "${dir}/counter.txt" "${dir}/pids.txt" "${dir}/apt.log"
    : > "${dir}/apt.log"
    RUN_OUT="${dir}/out.txt"; RUN_ERR="${dir}/err.txt"; RUN_LOG="${dir}/apt.log"; RUN_PIDS="${dir}/pids.txt"
    timeout 40 env -i HOME="${homev}" PATH="${SHIM}:/usr/local/bin:/usr/bin:/bin" \
        FAKE_APT_LOG="${RUN_LOG}" FAKE_COUNTER="${dir}/counter.txt" FAKE_PIDS="${RUN_PIDS}" \
        FAKE_INSTALL_MODE=ok FAKE_INSTALL_FAILS=0 FAKE_FIND_RC=0 \
        VDE_CI_APT_UPDATE_TIMEOUT=2 VDE_CI_APT_INSTALL_TIMEOUT=2 VDE_CI_APT_RETRY_DELAY=0 \
        "${RUN_XENV[@]}" \
        python3 .github/scripts/ci-apt-install.py "$@" > "${RUN_OUT}" 2> "${RUN_ERR}"
    RUN_RC=$?
}

# find_path LOG: the directory argument of the logged find call (empty when there was none).
find_path() {
    local fl
    fl="$(first_match "$1" "find${TAB}*")" || { print -r -- ""; return 0; }
    fl="${fl#find${TAB}}"
    print -r -- "${fl%%${TAB}*}"
}

# refused_detail RC LOG ERR: prints why a run is not a clean refusal (empty when it is one): exit 2, nothing in the shim
# log, and (unless ERR is "-") stderr says it refuses to run outside CI and names both ways to allow it.
refused_detail() {
    local rc="$1" log="$2" err="$3" txt=""
    local -a why
    (( rc == 2 )) || why+=("exit ${rc}, want 2")
    [[ -s "${log}" ]] && why+=("the shim log is not empty (something ran)")
    if [[ "${err}" != "-" ]]; then
        [[ -f "${err}" ]] && txt="$(<"${err}")"
        txt="${(L)txt}"
        [[ "${txt}" == *"outside ci"* ]] || why+=("stderr does not say it refuses to run outside CI")
        [[ "${txt}" == *github_actions* ]] || why+=("stderr does not name GITHUB_ACTIONS")
        [[ "${txt}" == *vde_ci_apt_allow_local* ]] || why+=("stderr does not name VDE_CI_APT_ALLOW_LOCAL")
    fi
    print -r -- "${(j:; :)why}"
}

test_start "G7 negative controls: refused_detail flags an accepted run, a run that ran something, and a bad message; it passes a clean refusal"
why=()
typeset g7="${SCRATCH}/G7"
mkdir -p "${g7}"
: > "${g7}/empty.log"
print -r -- "update" > "${g7}/ran.log"
print -r -- "Refusing to run outside CI: set GITHUB_ACTIONS=true or VDE_CI_APT_ALLOW_LOCAL=1 to allow it." > "${g7}/good.err"
print -r -- "error: bad usage" > "${g7}/bad.err"
[[ -n "$(refused_detail 0 "${g7}/empty.log" "${g7}/good.err")" ]] || why+=("control: an accepted run (exit 0) was not flagged")
[[ -n "$(refused_detail 2 "${g7}/ran.log" "${g7}/good.err")" ]] || why+=("control: a run that ran something was not flagged")
[[ -n "$(refused_detail 2 "${g7}/empty.log" "${g7}/bad.err")" ]] || why+=("control: a message without the CI wording was not flagged")
[[ -z "$(refused_detail 2 "${g7}/empty.log" "${g7}/good.err")" ]] || why+=("control: a clean refusal was flagged (the checker is wrong)")
[[ -n "$(refused_detail 0 "${g7}/empty.log" "-")" ]] || why+=("control: an accepted run was not flagged when stderr is skipped")
report "G7 the refusal checker bites on violating fixtures and passes a clean refusal" "${(j:; :)why}"

test_start "G1 outside CI (no GITHUB_ACTIONS, no VDE_CI_APT_ALLOW_LOCAL, clean env) refuses: exit 2, nothing ran, stderr names both ways to allow it"
RUN_XENV=()
run_guard "${SCRATCH}/G1" "${SCRATCH}/G1" zsh jq
report "G1 outside CI refuses before running anything" "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")"

test_start "G2 GITHUB_ACTIONS=true runs normally: update, install, clean, lists cleanup; exit 0"
why=()
RUN_XENV=(GITHUB_ACTIONS=true)
run_guard "${SCRATCH}/G2" "${SCRATCH}/G2" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,clean,find" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
report "G2 GITHUB_ACTIONS=true runs normally" "${(j:; :)why}"

test_start "G3 VDE_CI_APT_ALLOW_LOCAL=1 runs normally: update, install, clean, lists cleanup; exit 0"
why=()
RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1)
run_guard "${SCRATCH}/G3" "${SCRATCH}/G3" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("exit ${RUN_RC}")
[[ "$(call_kinds "${RUN_LOG}")" == "update,install,clean,find" ]] || why+=("calls [$(call_kinds "${RUN_LOG}")]")
report "G3 VDE_CI_APT_ALLOW_LOCAL=1 runs normally" "${(j:; :)why}"

test_start "G4 GITHUB_ACTIONS must be exactly true and VDE_CI_APT_ALLOW_LOCAL exactly 1: false, TRUE, yes, 0, empty (and true for the allow var) are refused"
why=()
typeset -i i4=0
typeset gv d4
for gv in false TRUE yes 0 ""; do
    (( ++i4 ))
    d4="${SCRATCH}/G4-gh-${i4}"
    RUN_XENV=("GITHUB_ACTIONS=${gv}")
    run_guard "${SCRATCH}/G4-gh-${i4}" "${d4}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")" ]] && why+=("GITHUB_ACTIONS=[${gv}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")")
done
for gv in false TRUE yes 0 "" true; do
    (( ++i4 ))
    d4="${SCRATCH}/G4-allow-${i4}"
    RUN_XENV=("VDE_CI_APT_ALLOW_LOCAL=${gv}")
    run_guard "${SCRATCH}/G4-allow-${i4}" "${d4}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")" ]] && why+=("VDE_CI_APT_ALLOW_LOCAL=[${gv}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "${RUN_ERR}")")
done
report "G4 the guard values are exact (exit 2, nothing ran)" "${(j:; :)why}"

# has_scratch_component PATH: exit 0 when PATH has a component named exactly .scratch with at least one component below it.
has_scratch_component() {
    local -a parts
    parts=("${(@s:/:)1}")
    (( ${parts[(Ie).scratch]} > 0 && ${parts[(Ie).scratch]} < ${#parts} ))
}

test_start "G5 the cleanup dir is /var/lib/apt/lists by default; VDE_CI_APT_LISTS_DIR overrides it only with the allow var; in CI the override is ignored"
why=()
# The accepted override always carries its own .scratch component (the override is an allowlist), wherever TMPDIR points.
typeset g5_override="${SCRATCH}/.scratch/G5/lists"
mkdir -p "${g5_override}"
has_scratch_component "${g5_override}" || why+=("the accepted override ${g5_override} has no .scratch component below it")
RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1 "VDE_CI_APT_LISTS_DIR=${g5_override}")
run_guard "${SCRATCH}/G5" "${SCRATCH}/G5-allow" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("override with allow: exit ${RUN_RC}")
[[ "$(find_path "${RUN_LOG}")" == "${g5_override}" ]] || why+=("override with allow: find targets [$(find_path "${RUN_LOG}")], want ${g5_override}")
RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1)
run_guard "${SCRATCH}/G5" "${SCRATCH}/G5-default" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("default with allow: exit ${RUN_RC}")
[[ "$(find_path "${RUN_LOG}")" == "/var/lib/apt/lists" ]] || why+=("default with allow: find targets [$(find_path "${RUN_LOG}")]")
RUN_XENV=(GITHUB_ACTIONS=true "VDE_CI_APT_LISTS_DIR=${g5_override}")
run_guard "${SCRATCH}/G5" "${SCRATCH}/G5-ci" zsh jq
RUN_XENV=()
(( RUN_RC == 0 )) || why+=("CI with override: exit ${RUN_RC}")
[[ "$(find_path "${RUN_LOG}")" == "/var/lib/apt/lists" ]] || why+=("CI with override: the override was not ignored, find targets [$(find_path "${RUN_LOG}")]")
report "G5 the lists dir: default, allow-var override honoured, CI override ignored" "${(j:; :)why}"

test_start "G6 an unsafe VDE_CI_APT_LISTS_DIR (with the allow var) is a usage error: exit 2, nothing ran"
why=()
typeset -i i6=0
typeset g6_home="/srv/gtest/home"
typeset u
for u in "" "relative/lists" "/" "/home" "/home/someuser" "/root" "/etc" "/usr" "/var" "/var/lib" "/a/b" \
         "/srv/gtest/home" "/srv/gtest/home/user" "/srv/gtest/home/user/../../x/lists" "/srv/gtest/x/../etc/apt/lists"; do
    (( ++i6 ))
    RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1 "VDE_CI_APT_LISTS_DIR=${u}")
    run_guard "${g6_home}" "${SCRATCH}/G6-${i6}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "-")" ]] && why+=("[${u}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "-")")
done
report "G6 unsafe overrides are usage errors (exit 2, nothing ran)" "${(j:; :)why}"

# accepted_detail RC LOG WANT_FIND: prints why a run is not an accepted override run (empty when it is one): exit 0, and
# the logged find call targets exactly WANT_FIND.
accepted_detail() {
    local rc="$1" log="$2" want="$3" got
    local -a why
    (( rc == 0 )) || why+=("exit ${rc}, want 0")
    got="$(find_path "${log}")"
    if [[ -z "${got}" ]]; then
        why+=("no find call was logged")
    elif [[ "${got}" != "${want}" ]]; then
        why+=("find targets [${got}], want ${want}")
    fi
    print -r -- "${(j:; :)why}"
}

test_start "G8c negative controls: accepted_detail flags a refusal, a run with no find, and a find on the wrong path; it passes a clean run"
why=()
typeset g8c="${SCRATCH}/G8c"
typeset g8c_want="${SCRATCH}/G8/lists"
mkdir -p "${g8c}"
: > "${g8c}/empty.log"
print -r -- "find${TAB}/usr/share/x" > "${g8c}/wrong.log"
print -r -- "find${TAB}${g8c_want}" > "${g8c}/good.log"
[[ -n "$(accepted_detail 2 "${g8c}/good.log" "${g8c_want}")" ]] || why+=("control: a refused run (exit 2) was not flagged")
[[ -n "$(accepted_detail 0 "${g8c}/empty.log" "${g8c_want}")" ]] || why+=("control: a run with no find call was not flagged")
[[ -n "$(accepted_detail 0 "${g8c}/wrong.log" "${g8c_want}")" ]] || why+=("control: a find on the wrong path was not flagged")
[[ -z "$(accepted_detail 0 "${g8c}/good.log" "${g8c_want}")" ]] || why+=("control: a clean accepted run was flagged (the checker is wrong)")
report "G8c the accepted-run checker bites on violating fixtures and passes a clean run" "${(j:; :)why}"

test_start "G8 VDE_CI_APT_LISTS_DIR is an allowlist: the seven outside paths and the three home/.scratch look-alikes are usage errors (exit 2, nothing ran); a path below .scratch is accepted and targeted"
why=()
typeset -i i8=0
typeset g8_home="/home/someone"
typeset u8
for u8 in /usr/share/x /opt/data /srv/x /mnt/disk/x /tmp/lists /var/log/x /media/u/disk \
          /home/someone/.scratchy/x /home/someone/scratch/x /.scratch; do
    (( ++i8 ))
    RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1 "VDE_CI_APT_LISTS_DIR=${u8}")
    run_guard "${g8_home}" "${SCRATCH}/G8-${i8}" zsh jq
    RUN_XENV=()
    [[ -n "$(refused_detail "${RUN_RC}" "${RUN_LOG}" "-")" ]] && why+=("[${u8}] not refused: $(refused_detail "${RUN_RC}" "${RUN_LOG}" "-")")
done
typeset g8_ok="${SCRATCH}/.scratch/G8/lists"
mkdir -p "${g8_ok}"
has_scratch_component "${g8_ok}" || why+=("the accepted override ${g8_ok} has no .scratch component below it")
RUN_XENV=(VDE_CI_APT_ALLOW_LOCAL=1 "VDE_CI_APT_LISTS_DIR=${g8_ok}")
run_guard "${SCRATCH}/G8-home" "${SCRATCH}/G8-ok" zsh jq
RUN_XENV=()
[[ -n "$(accepted_detail "${RUN_RC}" "${RUN_LOG}" "${g8_ok}")" ]] && why+=("[${g8_ok}] not accepted: $(accepted_detail "${RUN_RC}" "${RUN_LOG}" "${g8_ok}")")
report "G8 the override is an allowlist (.scratch component required; outside paths refused; scratch path accepted)" "${(j:; :)why}"

echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
