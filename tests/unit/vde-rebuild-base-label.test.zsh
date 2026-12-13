#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: bin/vde-rebuild labels the base image it builds with the hash of the base's inputs (issue #918).
#
# The push gate compares the label vde.base-inputs of vde-base:latest with lib/vde-base-inputs' hash of the tree under test and builds
# the base from the tree when they differ, so the label must be on every base image bin/vde-rebuild builds, with the hash the library
# gives for that tree. docker is a stub that records its arguments; nothing is built.
#
#   L1  `bin/vde-rebuild --vm base` runs docker build with --label vde.base-inputs=<the tree's hash>.
#   L2  the label is one --label option placed before the build context, and the build still tags vde-base:latest.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN=$'\e[32m' RED=$'\e[31m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
verdict()    { if (( $2 == 0 )); then test_pass "$1"; else test_fail "$1" "$3"; fi; }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/rebuild-label.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

main() {
    local want build rc
    mkdir -p "${SCRATCH}/bin" "${SCRATCH}/home"
    print -r -- '#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
print -r -- "$*" >> "'"${SCRATCH}"'/docker.log"
exit 0' > "${SCRATCH}/bin/docker"
    chmod +x "${SCRATCH}/bin/docker"
    source "${ROOT}/lib/vde-base-inputs" 2>/dev/null
    want="$(vde_base_inputs_hash "${ROOT}" 2>/dev/null)"
    (cd "${ROOT}" && env -i PATH="${SCRATCH}/bin:/usr/bin:/bin" HOME="${SCRATCH}/home" VDE_ROOT_DIR="${ROOT}" VDE_NO_LOCK=1 VDE_PROJECTS_DIR="${SCRATCH}/projects" zsh bin/vde-rebuild --vm base >"${SCRATCH}/out.txt" 2>&1)
    rc=$?
    build="$(grep -m1 '^build ' "${SCRATCH}/docker.log" 2>/dev/null)"

    test_start "L1 vde-rebuild --vm base builds with --label vde.base-inputs=<the tree's hash>"
    [[ "${want}" =~ '^[0-9a-f]{64}$' && "${build}" == *"--label vde.base-inputs=${want}"* ]]; verdict "L1 the build carries the tree's hash" $? "rc ${rc}; build call [${build}]; hash [${want}]"

    test_start "L2 one label option, before the build context, and the build still tags vde-base:latest"
    local labels="${build//[^-]--label /}"
    [[ "${build}" == "build "*"-t vde-base:latest"* && "${build}" == *"--label "*" ."* && $(print -r -- "${build}" | grep -o -- '--label' | wc -l) -eq 1 ]]; verdict "L2 one --label, the tag kept" $? "build call [${build}]"

    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || exit 1
    exit 0
}

main "$@"
