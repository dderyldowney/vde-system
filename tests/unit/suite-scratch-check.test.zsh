#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the per-suite scratch and process check (Signet #843, part 2).
#
# Every suite the runner starts gets its own TMPDIR. When the suite ends, the runner checks that directory (and the
# suite's HOME, for processes): a leftover FILE or a leftover PROCESS whose command line names it FAILS the suite,
# naming the suite and the leftover, and the runner then removes it (clean as you go). vde_test_env_leave stops
# the processes that name the scratch base it removes. The spine check removes its probe directory when git fails.
#
# L1-L6 drive the library functions directly. R1-R6 run a copy of the real runner in a stub fixture, in the serial
# path (VDE_TEST_JOBS=1) and in the pool. S1 covers the spine check.

unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_TEST_JOBS VDE_TEST_TIMING_FILE VDE_DOCKER_EVENTS_TIMEOUT VDE_POL_STAMP_TTL

typeset ROOT="${0:A:h:h:h}"
typeset RUNNER_SRC="${ROOT}/tests/run-sovereign-tests.zsh"
typeset LIBENV_SRC="${ROOT}/lib/vde-test-env"
typeset -g OUT='' RC=0
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/suite-scratch.XXXXXX")" || exit 1
typeset -a STARTED_PIDS=()
cleanup() {
    local p
    for p in "${STARTED_PIDS[@]}"; do kill -KILL "${p}" 2>/dev/null; done
    rm -rf -- "${SCRATCH}"
}
trap cleanup EXIT

# start_marker_process DIR: a process that lives about 20 seconds and has DIR in its command line; its pid goes to MPID.
typeset -g MPID=''
start_marker_process() {
    zsh -c 'zmodload zsh/zselect; zselect -t 2000' "$1/marker" >/dev/null 2>&1 </dev/null &!
    MPID=$!
    STARTED_PIDS+=( "${MPID}" )
}
alive() { kill -0 "$1" 2>/dev/null }

typeset -a FN_MISSING=()
for fn in vde_suite_scratch_make vde_suite_scratch_finish vde_suite_scratch_stop; do
    (( ${+functions[${fn}]} )) || FN_MISSING+=( "${fn}" )
done

# ---------------------------------------------------------------------------
# L: the library
# ---------------------------------------------------------------------------
test_start "L1 vde_suite_scratch_make creates a private directory under the scratch base"
if (( ${#FN_MISSING} )); then
    test_fail "L1" "missing functions: ${FN_MISSING[*]}"
else
    typeset d1 mode
    d1="$(vde_suite_scratch_make)"
    mode="$(stat -c %a "${d1}" 2>/dev/null)"
    if [[ -d "${d1}" && "${d1:h}" == "$(vde_test_env_dir)" && "${mode}" == 700 ]]; then
        test_pass "L1 ${d1:t} created, mode ${mode}"
    else
        test_fail "L1" "dir='${d1}' mode='${mode}'"
    fi
    rm -rf -- "${d1}"
fi

test_start "L2 a clean directory passes and is removed"
if (( ${#FN_MISSING} )); then
    test_fail "L2" "missing functions"
else
    typeset d2 o2 r2=0
    d2="$(vde_suite_scratch_make)"
    o2="$(vde_suite_scratch_finish "${d2}")" || r2=$?
    if (( r2 == 0 )) && [[ -z "${o2}" && ! -e "${d2}" ]]; then
        test_pass "L2 clean: rc 0, no output, directory gone"
    else
        test_fail "L2" "rc=${r2} out='${o2}' exists=$([[ -e ${d2} ]] && print yes || print no)"
    fi
fi

test_start "L3 a leftover file fails, is named, and is removed"
if (( ${#FN_MISSING} )); then
    test_fail "L3" "missing functions"
else
    typeset d3 o3 r3=0
    d3="$(vde_suite_scratch_make)"
    print x > "${d3}/leftover-file.txt"
    mkdir "${d3}/leftover-dir"
    o3="$(vde_suite_scratch_finish "${d3}")" || r3=$?
    if (( r3 == 1 )) && [[ "${o3}" == *leftover-file.txt* && "${o3}" == *leftover-dir* && ! -e "${d3}" ]]; then
        test_pass "L3 rc 1, both leftovers named, directory removed"
    else
        test_fail "L3" "rc=${r3} out='${o3}'"
    fi
fi

test_start "L4 a leftover process naming the directory fails, is named, and is stopped"
if (( ${#FN_MISSING} )); then
    test_fail "L4" "missing functions"
else
    typeset d4 o4 r4=0
    d4="$(vde_suite_scratch_make)"
    start_marker_process "${d4}"
    o4="$(vde_suite_scratch_finish "${d4}")" || r4=$?
    if (( r4 == 1 )) && [[ "${o4}" == *"${MPID}"* ]] && ! alive "${MPID}" && [[ ! -e "${d4}" ]]; then
        test_pass "L4 rc 1, pid ${MPID} named and stopped, directory removed"
    else
        test_fail "L4" "rc=${r4} out='${o4}' alive=$(alive ${MPID} && print yes || print no)"
    fi
fi

test_start "L5 a process naming only an extra (process-only) path is found; the extra path is not removed"
if (( ${#FN_MISSING} )); then
    test_fail "L5" "missing functions"
else
    typeset d5 h5 o5 r5=0
    d5="$(vde_suite_scratch_make)"
    h5="${SCRATCH}/jobhome.l5"
    mkdir -p "${h5}"
    print x > "${h5}/state-file"
    start_marker_process "${h5}"
    o5="$(vde_suite_scratch_finish "${d5}" "${h5}")" || r5=$?
    if (( r5 == 1 )) && [[ "${o5}" == *"${MPID}"* ]] && ! alive "${MPID}" && [[ -f "${h5}/state-file" ]]; then
        test_pass "L5 process found through the extra path, home left alone"
    else
        test_fail "L5" "rc=${r5} out='${o5}' home-file=$([[ -f ${h5}/state-file ]] && print kept || print removed)"
    fi
fi

test_start "L6 finish refuses a directory that is not one of its own"
if (( ${#FN_MISSING} )); then
    test_fail "L6" "missing functions"
else
    typeset d6 o6 r6=0
    d6="${SCRATCH}/not-ours"
    mkdir -p "${d6}"
    print x > "${d6}/keep"
    o6="$(vde_suite_scratch_finish "${d6}" 2>&1)" || r6=$?
    if (( r6 == 2 )) && [[ -f "${d6}/keep" ]]; then
        test_pass "L6 refused (rc 2), nothing removed"
    else
        test_fail "L6" "rc=${r6} out='${o6}'"
    fi
fi

test_start "L7 vde_test_env_leave stops a process naming the scratch base it removes"
typeset l7 o7
l7="$(cd "${SCRATCH}" && env -i HOME="${SCRATCH}" PATH="${PATH}" TMPDIR="${SCRATCH}" zsh -c '
    source "$1/lib/vde-test-env" && vde_test_env_enter || exit 9
    base="$(vde_test_env_dir)"
    zsh -c "zmodload zsh/zselect; zselect -t 2000" "${base}/agent.sock" >/dev/null 2>&1 </dev/null &!
    print -r -- "${base} $!"
    vde_test_env_leave
' _ "${ROOT}" 2>&1)"
typeset l7base="${l7%% *}" l7pid="${l7##* }"
if [[ -n "${l7pid}" && "${l7pid}" == <-> ]]; then
    STARTED_PIDS+=( "${l7pid}" )
    if ! alive "${l7pid}" && [[ ! -e "${l7base}" ]]; then
        test_pass "L7 pid ${l7pid} stopped, base removed"
    else
        test_fail "L7" "pid ${l7pid} alive=$(alive ${l7pid} && print yes || print no) base=$([[ -e ${l7base} ]] && print kept || print gone)"
    fi
else
    test_fail "L7" "fixture did not start: ${l7}"
fi


test_start "L8 vde_test_env_leave still removes the base when the script called exit from a loop inside a nested function"
typeset l8 l8base l8rc=0
l8="$(cd "${SCRATCH}" && env -i HOME="${SCRATCH}" PATH="${PATH}" TMPDIR="${SCRATCH}" zsh -c '
    source "$1/lib/vde-test-env" && vde_test_env_enter || exit 9
    print -r -- "$(vde_test_env_dir)"
    load() { local l; while read -r l; do exit 1; done < "$1/lib/vde-test-env"; }
    main() { load "$1"; }
    main "$1"
' _ "${ROOT}" 2>&1)" || l8rc=$?
l8base="${l8%%$'\n'*}"
if (( l8rc == 1 )) && [[ "${l8base}" == */vde-test-projects.* && ! -e "${l8base}" ]]; then
    test_pass "L8 base removed after an exit inside a loop"
else
    test_fail "L8" "rc=${l8rc} base='${l8base}' exists=$([[ -e ${l8base} ]] && print yes || print no)"
fi

# ---------------------------------------------------------------------------
# R: the runner (a copy in a stub fixture, as in runner-flaky)
# ---------------------------------------------------------------------------
new_fixture() {
    local f="${SCRATCH}/$1"
    mkdir -p "${f}/tests/unit" "${f}/tests/integration" "${f}/tests/features/core-infrastructure" \
        "${f}/bin" "${f}/lib" "${f}/stubs" "${f}/callerhome" "${f}/state" "${f}/tmproot" || return 1
    cp "${RUNNER_SRC}" "${f}/tests/run-sovereign-tests.zsh" || return 1
    cp "${LIBENV_SRC}" "${f}/lib/vde-test-env" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/bin/vde-enforce-uap.zsh" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/tests/integration/vm-lifecycle-integration.test.zsh" || return 1
    print -l -- '@forge' 'Feature: stub' > "${f}/tests/features/core-infrastructure/proof-of-life-the-contract.feature" || return 1
    print -l -- '#!/usr/bin/env zsh' 'exit 0' > "${f}/stubs/docker" || return 1
    print -l -- '# Serial unit suites (fixture): header only' > "${f}/tests/serial-unit-suites.txt" || return 1
    chmod +x "${f}/bin/vde-enforce-uap.zsh" "${f}/tests/integration/vm-lifecycle-integration.test.zsh" "${f}/stubs/docker" || return 1
}
write_suite() { cat > "$1" && chmod +x "$1" }
run_par() {
    setopt localoptions extendedglob
    local fix="$1" raw
    shift
    raw="$(cd "${fix}" && timeout 120 env -i HOME="${fix}/callerhome" PATH="${fix}/stubs:${PATH}" \
        TMPDIR="${fix}/tmproot" RP_STATE="${fix}/state" "$@" zsh tests/run-sovereign-tests.zsh 2>&1; print -r -- "RC=$?")"
    RC="${raw##*RC=}"
    OUT="${raw%RC=*}"
    OUT="${OUT//$'\e'\[[0-9\;]#m/}"
}
has_line() {
    local line
    for line in "${(@f)OUT}"; do
        [[ "${line}" == *"$1"* ]] && return 0
    done
    return 1
}

typeset mode jobs fix
for mode in serial pool; do
    [[ "${mode}" == serial ]] && jobs=1 || jobs=2
    fix="r-${mode}"
    new_fixture "${fix}" || { test_fail "R fixture ${mode}" "cannot build"; continue; }

    write_suite "${SCRATCH}/${fix}/tests/unit/a-clean.test.zsh" <<'STUB'
#!/usr/bin/env zsh
print -r -- "TMPDIR-SEEN ${0:t} ${TMPDIR}" > "${RP_STATE}/tmpdir.${0:t}"
f="$(mktemp "${TMPDIR}/work.XXXXXX")" && rm -f -- "${f}"
exit 0
STUB
    write_suite "${SCRATCH}/${fix}/tests/unit/b-clean.test.zsh" <<'STUB'
#!/usr/bin/env zsh
print -r -- "TMPDIR-SEEN ${0:t} ${TMPDIR}" > "${RP_STATE}/tmpdir.${0:t}"
exit 0
STUB
    write_suite "${SCRATCH}/${fix}/tests/unit/c-leaks-file.test.zsh" <<'STUB'
#!/usr/bin/env zsh
print -r -- "TMPDIR-SEEN ${0:t} ${TMPDIR}" > "${RP_STATE}/tmpdir.${0:t}"
print x > "${TMPDIR}/forgotten-scratch.txt"
exit 0
STUB
    write_suite "${SCRATCH}/${fix}/tests/unit/d-leaks-process.test.zsh" <<'STUB'
#!/usr/bin/env zsh
zsh -c 'zmodload zsh/zselect; zselect -t 2000' "${TMPDIR}/agent.sock" >/dev/null 2>&1 </dev/null &!
print -r -- "${TMPDIR} $!" > "${RP_STATE}/leaked-process"
exit 0
STUB
    write_suite "${SCRATCH}/${fix}/tests/unit/e-fails-and-leaks.test.zsh" <<'STUB'
#!/usr/bin/env zsh
print x > "${TMPDIR}/also-forgotten.txt"
exit 3
STUB

    run_par "${SCRATCH}/${fix}" VDE_TEST_JOBS="${jobs}" VDE_FLAKE_RERUN=0

    test_start "R1 (${mode}) a suite that leaves a file fails and the report names the suite and the file"
    if (( RC != 0 )) && has_line "c-leaks-file.test.zsh" && has_line "forgotten-scratch.txt" && has_line "✗ c-leaks-file.test.zsh failed"; then
        test_pass "R1 (${mode})"
    else
        test_fail "R1 (${mode})" "rc=${RC}: $(print -r -- "${OUT}" | grep -n 'c-leaks-file\|forgotten' | head -5)"
    fi

    test_start "R2 (${mode}) a suite that leaves a process fails, the report names the pid, and the process is stopped"
    typeset lp lpid
    lp="$(<"${SCRATCH}/${fix}/state/leaked-process" 2>/dev/null)"
    lpid="${lp##* }"
    if [[ "${lpid}" == <-> ]]; then
        STARTED_PIDS+=( "${lpid}" )
        if has_line "✗ d-leaks-process.test.zsh failed" && has_line "${lpid}" && ! alive "${lpid}"; then
            test_pass "R2 (${mode}) pid ${lpid}"
        else
            test_fail "R2 (${mode})" "alive=$(alive ${lpid} && print yes || print no): $(print -r -- "${OUT}" | grep -n 'd-leaks-process' | head -5)"
        fi
    else
        test_fail "R2 (${mode})" "the stub did not record a pid: '${lp}'"
    fi

    test_start "R3 (${mode}) a suite that fails by itself and leaves a file is still reported, with the leftover"
    if has_line "✗ e-fails-and-leaks.test.zsh failed" && has_line "also-forgotten.txt"; then
        test_pass "R3 (${mode})"
    else
        test_fail "R3 (${mode})" "$(print -r -- "${OUT}" | grep -n 'e-fails' | head -5)"
    fi

    test_start "R4 (${mode}) clean suites still pass"
    if has_line "✓ a-clean.test.zsh passed" && has_line "✓ b-clean.test.zsh passed"; then
        test_pass "R4 (${mode})"
    else
        test_fail "R4 (${mode})" "$(print -r -- "${OUT}" | grep -n 'clean' | head -5)"
    fi

    test_start "R5 (${mode}) every suite saw its own TMPDIR under the run base, and each is gone afterwards"
    typeset ta tb
    ta="$(<"${SCRATCH}/${fix}/state/tmpdir.a-clean.test.zsh" 2>/dev/null)"; ta="${ta##* }"
    tb="$(<"${SCRATCH}/${fix}/state/tmpdir.b-clean.test.zsh" 2>/dev/null)"; tb="${tb##* }"
    if [[ -n "${ta}" && -n "${tb}" && "${ta}" != "${tb}" && "${ta}" == "${SCRATCH}/${fix}/tmproot/"* && ! -e "${ta}" && ! -e "${tb}" ]]; then
        test_pass "R5 (${mode}) distinct private TMPDIRs, removed"
    else
        test_fail "R5 (${mode})" "a='${ta}' b='${tb}'"
    fi

    test_start "R6 (${mode}) nothing of the run is left in the caller's TMPDIR"
    typeset -a left
    left=( "${SCRATCH}/${fix}/tmproot"/*(N) )
    if (( ${#left} == 0 )); then
        test_pass "R6 (${mode})"
    else
        test_fail "R6 (${mode})" "left: ${left[*]}"
    fi
done


# R7: a suite that leaks only on its first run is NOT rescued by a clean retry. R8: a scratch directory that cannot be
# made fails the suite (it is never run, or retried, without its private TMPDIR) and the run.
typeset realmktemp
realmktemp="$(command -v mktemp)"
for mode in serial pool; do
    [[ "${mode}" == serial ]] && jobs=1 || jobs=2
    fix="r7-${mode}"
    new_fixture "${fix}" || { test_fail "R7 fixture ${mode}" "cannot build"; continue; }
    write_suite "${SCRATCH}/${fix}/tests/unit/leak-once.test.zsh" <<'STUB'
#!/usr/bin/env zsh
f="${RP_STATE}/leak-once.count"; n=0
[[ -f "${f}" ]] && n="$(<"${f}")"
n=$(( n + 1 )); print -r -- "${n}" > "${f}"
(( n == 1 )) && print x > "${TMPDIR}/first-run-leftover.txt"
exit 0
STUB
    run_par "${SCRATCH}/${fix}" VDE_TEST_JOBS="${jobs}" VDE_FLAKE_RERUN=1
    test_start "R7 (${mode}) a leak on the first run fails the suite; the clean retry does not rescue it"
    typeset runs7
    runs7="$(<"${SCRATCH}/${fix}/state/leak-once.count" 2>/dev/null)"
    if (( RC != 0 )) && has_line "✗ leak-once.test.zsh failed" && ! has_line "FLAKY" && [[ "${runs7}" == 1 ]]; then
        test_pass "R7 (${mode}) failed, not flaky, ran ${runs7} time"
    else
        test_fail "R7 (${mode})" "rc=${RC} runs=${runs7}: $(print -r -- "${OUT}" | grep -n 'leak-once\|FLAKY' | head -5)"
    fi

    fix="r8-${mode}"
    new_fixture "${fix}" || { test_fail "R8 fixture ${mode}" "cannot build"; continue; }
    print -r -- "#!/usr/bin/env zsh
for a in \"\$@\"; do [[ \"\$a\" == */s.XXXXXX ]] && exit 1; done
exec ${(q)realmktemp} \"\$@\"" > "${SCRATCH}/${fix}/stubs/mktemp"
    chmod +x "${SCRATCH}/${fix}/stubs/mktemp"
    write_suite "${SCRATCH}/${fix}/tests/unit/needs-scratch.test.zsh" <<'STUB'
#!/usr/bin/env zsh
print ran > "${RP_STATE}/needs-scratch.ran"
exit 0
STUB
    run_par "${SCRATCH}/${fix}" VDE_TEST_JOBS="${jobs}" VDE_FLAKE_RERUN=1
    test_start "R8 (${mode}) a suite whose private directory cannot be made is reported failed, never run without it"
    if (( RC != 0 )) && has_line "needs-scratch.test.zsh" && has_line "✗" && [[ ! -e "${SCRATCH}/${fix}/state/needs-scratch.ran" ]]; then
        test_pass "R8 (${mode}) failed and not run"
    else
        test_fail "R8 (${mode})" "rc=${RC} ran=$([[ -e ${SCRATCH}/${fix}/state/needs-scratch.ran ]] && print yes || print no): $(print -r -- "${OUT}" | grep -n 'needs-scratch' | head -5)"
    fi
done

# ---------------------------------------------------------------------------
# S: the spine check removes its probe directory when git fails
# ---------------------------------------------------------------------------
test_start "S1 the spine check leaves nothing in TMPDIR when its git probe fails"
typeset sh="${SCRATCH}/spine" realgit
realgit="$(command -v git)"
mkdir -p "${sh}/shim" "${sh}/tmp"
print -r -- "#!/usr/bin/env zsh
[[ \"\$1\" == init ]] && exit 1
exec ${(q)realgit} \"\$@\"" > "${sh}/shim/git"
chmod +x "${sh}/shim/git"
typeset so sr=0
so="$(env PATH="${sh}/shim:${PATH}" TMPDIR="${sh}/tmp" zsh "${ROOT}/bin/vde-spine-check.zsh" --quiet 2>&1)" || sr=$?
typeset -a sleft
sleft=( "${sh}/tmp"/*(N) )
if (( sr != 0 )) && [[ "${so}" == *"Pillar II (Git) failed"* ]] && (( ${#sleft} == 0 )); then
    test_pass "S1 failed closed and left nothing"
else
    test_fail "S1" "rc=${sr} left=${sleft[*]}"
fi

print
print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
