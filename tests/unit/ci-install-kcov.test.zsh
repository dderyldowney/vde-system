#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Tests for .github/scripts/ci-install-kcov.zsh (Signet #872). kcov has no apt package on Ubuntu 24.04, so CI builds it from
# source; the Sovereign Tests job and the coverage job both need it and call this one script. The build tools are PATH
# shims that log their calls: these cases prove the ORDER (git clone, cmake ., make, sudo make install, kcov --version), that
# a failing step stops the rest, and that the script removes only its own scratch directory. They cannot prove that the
# build works: the real proof is the CI run of the script (and the real kcov suites that follow it).

typeset REPO="${0:A:h:h:h}"
typeset SCRIPT="${REPO}/.github/scripts/ci-install-kcov.zsh"

typeset TESTS_PASSED=0 TESTS_FAILED=0
typeset -i TEST_NO=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }
check() {
    typeset desc="$1" cond="$2" detail="${3:-}"
    TEST_NO+=1
    test_start "${TEST_NO}: ${desc}"
    if eval "${cond}"; then test_pass "${desc}"; else test_fail "${desc}" "${detail}"; fi
}

typeset SCRATCH
SCRATCH=$(mktemp -d "${TMPDIR:-/tmp}/ci-install-kcov.XXXXXX") || { echo "mktemp failed"; exit 1; }
SCRATCH="${SCRATCH:A}"
trap 'rm -rf -- "${SCRATCH}"' EXIT

# Shims: each logs "<name> <args>" to $SHIM_LOG and exits with $SHIM_FAIL_<name> (default 0). git also makes the directory
# it was asked to clone into (its last argument). sudo does NOT run its command: it only logs it.
typeset SHIMS="${SCRATCH}/shims"
mkdir -p "${SHIMS}"
typeset tool
for tool in git cmake make sudo kcov; do
    cat > "${SHIMS}/${tool}" <<EOF
#!/usr/bin/env zsh
print -r -- "${tool}\${*:+ \$*}" >> "\${SHIM_LOG}"
if [[ "${tool}" == git ]]; then
    mkdir -p -- "\${@[-1]}"
fi
typeset f="SHIM_FAIL_${tool}"
exit \${(P)f:-0}
EOF
    chmod +x "${SHIMS}/${tool}"
done

# run_script [VAR=value ...] -> COV_RC, SHIM_LOG at $SCRATCH/shim.log, scratch base at $SCRATCH/tmp
run_script() {
    rm -f -- "${SCRATCH}/shim.log"
    rm -rf -- "${SCRATCH}/tmp"
    mkdir -p "${SCRATCH}/tmp"
    OUT=$(env -u RUNNER_TEMP -u VDE_CI_KCOV_ALLOW_LOCAL GITHUB_ACTIONS=true TMPDIR="${SCRATCH}/tmp" SHIM_LOG="${SCRATCH}/shim.log" PATH="${SHIMS}:${PATH}" "$@" zsh "${SCRIPT}" 2>&1 </dev/null)
    RC=$?
}
typeset RC OUT

#-------------------------------------------------------------------------------
# I1: success: the five calls, in order, and nothing left behind
run_script
typeset CALLS
CALLS="$(sed -E 's|(git clone .*) /.*/kcov$|\1 <dir>|' "${SCRATCH}/shim.log" 2>/dev/null | tr '\n' ';')"
check "success: exit 0" "[[ \${RC} == 0 ]]" "rc=${RC} out=${OUT}"
check "success: git clone, cmake ., make, sudo make install, kcov --version in this order" "[[ \"\${CALLS}\" == 'git clone --quiet https://github.com/SimonKagstrom/kcov.git <dir>;cmake .;make;sudo make install;kcov --version;' ]]" "calls: ${CALLS}"
check "success: the scratch directory is removed" "[[ -z \"\$(ls -A '${SCRATCH}/tmp')\" ]]" "left: $(ls -A "${SCRATCH}/tmp" | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# I2: a failing clone stops everything
run_script SHIM_FAIL_git=1
check "failing git clone: exit non-zero and the log holds only the clone call (no cmake, make, sudo or kcov)" "[[ \${RC} != 0 && \$(grep -c . '${SCRATCH}/shim.log') == 1 && \"\$(cat '${SCRATCH}/shim.log')\" == 'git clone '* ]]" "rc=${RC} log=$(cat "${SCRATCH}/shim.log" | tr '\n' ';')"
check "failing git clone: the scratch directory is removed" "[[ -z \"\$(ls -A '${SCRATCH}/tmp')\" ]]" "left: $(ls -A "${SCRATCH}/tmp" | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# I3: a failing make never installs
run_script SHIM_FAIL_make=1
check "failing make: exit non-zero, no sudo make install, no kcov --version" "[[ \${RC} != 0 && \"\$(cat '${SCRATCH}/shim.log')\" != *sudo* && \"\$(cat '${SCRATCH}/shim.log')\" != *'kcov --version'* ]]" "rc=${RC} log=$(cat "${SCRATCH}/shim.log" | tr '\n' ';')"
check "failing make: the scratch directory is removed" "[[ -z \"\$(ls -A '${SCRATCH}/tmp')\" ]]" "left: $(ls -A "${SCRATCH}/tmp" | tr '\n' ' ')"

#-------------------------------------------------------------------------------
# I4: a failing install does not claim success
run_script SHIM_FAIL_sudo=1
check "failing sudo make install: exit non-zero and kcov --version did not run" "[[ \${RC} != 0 && \"\$(cat '${SCRATCH}/shim.log')\" != *'kcov --version'* ]]" "rc=${RC} log=$(cat "${SCRATCH}/shim.log" | tr '\n' ';')"

# I5: a kcov that cannot report its version fails the script (the install is not trusted without it)
run_script SHIM_FAIL_kcov=1
check "kcov --version failing: exit non-zero" "[[ \${RC} != 0 ]]" "rc=${RC} out=${OUT}"

#-------------------------------------------------------------------------------
# I7: fail closed (Testing Policy: tools that change the system fail closed outside their intended environment). The script
# runs only in CI (GITHUB_ACTIONS exactly "true") or for a local run that opted in (VDE_CI_KCOV_ALLOW_LOCAL exactly "1");
# anywhere else it exits 2 and runs and removes nothing.
typeset V
for V in "GITHUB_ACTIONS=" "GITHUB_ACTIONS=false" "GITHUB_ACTIONS=True" "GITHUB_ACTIONS=1" "GITHUB_ACTIONS=true VDE_CI_KCOV_ALLOW_LOCAL=0"; do
    run_script ${=V}
    if [[ "${V}" == "GITHUB_ACTIONS=true VDE_CI_KCOV_ALLOW_LOCAL=0" ]]; then
        check "outside the allowed environments (${V}): GITHUB_ACTIONS=true alone is CI, so this one runs" "[[ \${RC} == 0 ]]" "rc=${RC}"
    else
        check "outside CI (${V:-unset}): exit 2, no tool was called and nothing was made" "[[ \${RC} == 2 && ! -s '${SCRATCH}/shim.log' && -z \"\$(ls -A '${SCRATCH}/tmp')\" ]]" "rc=${RC} log=$(cat "${SCRATCH}/shim.log" 2>/dev/null | tr '\n' ';') out=${OUT}"
    fi
done
run_script GITHUB_ACTIONS= VDE_CI_KCOV_ALLOW_LOCAL=1
check "a local run that opted in (VDE_CI_KCOV_ALLOW_LOCAL=1) runs the whole build" "[[ \${RC} == 0 && \$(grep -c . '${SCRATCH}/shim.log') == 5 ]]" "rc=${RC} log=$(cat "${SCRATCH}/shim.log" 2>/dev/null | tr '\n' ';')"

#-------------------------------------------------------------------------------
# I6 (static): the script deletes only its own scratch directory, once
typeset RM_LINES
RM_LINES="$(grep -n -E '(^|[^[:alnum:]_-])rm[[:space:]]' "${SCRIPT}" 2>/dev/null | grep -v -E '^[0-9]+:[[:space:]]*#')"
check "static: exactly one rm, of the scratch directory" "[[ \$(print -r -- \"\${RM_LINES}\" | grep -c .) == 1 && \"\${RM_LINES}\" == *'\"\${work}\"'* ]]" "rm lines: ${RM_LINES}"
check "static: the script never runs apt, find or rm -rf" "! grep -v -E '^[[:space:]]*#' '${SCRIPT}' | grep -q -E 'apt-get|apt |find |rm -rf'" "found a forbidden call"

#-------------------------------------------------------------------------------
echo ""
echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
