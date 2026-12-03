#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
typeset _zsh_compliance_flag=${(z):-"zsh native parameter expansion"}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for the scratch policy (Signet #760, rewritten for Issue #844).
#
# Scratch work lives OUTSIDE the repository, in one per-run root made with
# mktemp -d /tmp/vde-XXXXXX. A run removes its own root when it is done, and a
# sub-agent removes what it created and reports anything it left. The rule file
# .gemini/RULES/scratch.md states it. The entry .gitignore keeps the retired
# <project root>/.scratch/ directory out of git until #843 moves the existing
# scratch; this suite pins that entry too.

typeset REPO="${0:A:h:h:h}"
typeset RULE=".gemini/RULES/scratch.md"

typeset TESTS_PASSED=0
typeset TESTS_FAILED=0
typeset -i TEST_NO=0

if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi

test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$((TESTS_PASSED + 1)); return 0; }
test_fail()  { print -P "${RED}[FAIL]${RESET} $1: $2"; TESTS_FAILED=$((TESTS_FAILED + 1)); return 0; }

# check <description> <condition> [detail]
check() {
    typeset desc="$1" cond="$2" detail="${3:-}"
    TEST_NO+=1
    test_start "${TEST_NO}: ${desc}"
    if eval "${cond}"; then
        test_pass "${desc}"
    else
        test_fail "${desc}" "${detail}"
    fi
}

# Phrases the new rule must state. Each is pinned as its own case.
typeset -r P_HEADING='# Scratch Work Lives Outside The Project'
typeset -r P_MKTEMP='mktemp -d /tmp/vde-XXXXXX'
typeset -r P_CLEAN='Clean as you go'
typeset -r P_NOT_PROJECT='never inside the project'
typeset -r P_VAR_TMP='/var/tmp'
typeset -r P_SUBAGENT='a sub-agent removes what it created and reports anything it left'
typeset -r P_NO_INSTALL='never run, by hand or as a probe, a script that installs, deletes or changes anything outside scratch'
typeset -r P_REAPER='the age-based reaper is a backstop'
typeset -r P_OWN_ROOT='a run removes its own root when it is done'
typeset -r P_PERMANENT='is a separate, permanent location and is not scratch'
typeset -r P_PRIVATE='Anything private to a security item goes in the private security directory'
typeset -r P_SECDIR='set VDE_SECURITY_DIR to the permanent private security directory when HOME is a scratch HOME'
typeset -r P_EXCEPT='other than the project'"'"'s own startup ritual, push gate and test runner'

# Retired sentences the rule must no longer state (the old .scratch/ rule).
typeset -r R_TMP='Scratch work never goes in `/tmp`'
typeset -r R_LAYOUT='Scratch work lives under `<project root>/.scratch/`'
typeset -r R_RUN_HOME='.scratch/<run>/h'
typeset -r R_RUN_PROJ='.scratch/<run>/p'

# contains <text> <fixed string>: in-memory fixed-string match.
contains() { [[ "$1" == *"$2"* ]] }

# file_has <relpath> <string>: the repository file exists and contains the fixed string.
file_has() {
    [[ -f "${REPO}/$1" ]] && grep -qF -- "$2" "${REPO}/$1"
}

# rule_has <string>: the rule file exists and its text contains the string (phrase checker).
rule_has() {
    [[ -f "${REPO}/${RULE}" ]] && contains "$(<"${REPO}/${RULE}")" "$1"
}

# rule_lacks <string>: the rule file exists and its text does NOT contain the string (absence checker).
rule_lacks() {
    [[ -f "${REPO}/${RULE}" ]] && ! contains "$(<"${REPO}/${RULE}")" "$1"
}

# cp_log_clean <log text> <scratch prefix>: succeeds when every argument that starts with / lies
# under the scratch prefix or under the repository (a read-only source). A destination such as /.gitignore fails.
cp_log_clean() {
    typeset word
    for word in ${(z)1}; do
        [[ "${word}" == /* ]] || continue
        [[ "${word}" == "$2"/* || "${word}" == "${REPO}"/* ]] || return 1
    done
    return 0
}

# --- controls: the checkers on in-memory text; each substitution must change the text ---
typeset CTRL_NEW="${P_HEADING}"$'\n'"${P_MKTEMP}"$'\n'"${P_CLEAN}"
check "control: the phrase checker finds a phrase that is present" 'contains "$CTRL_NEW" "$P_MKTEMP"' "phrase checker missed a present phrase"
check "control: the phrase checker misses a phrase once it is removed" 'typeset CTRL_CUT="${CTRL_NEW//"$P_MKTEMP"/}"; [[ "$CTRL_CUT" != "$CTRL_NEW" ]] && ! contains "$CTRL_CUT" "$P_MKTEMP"' "phrase checker still finds a removed phrase, or the substitution changed nothing"

typeset CTRL_OLD="${R_TMP}"$'\n'"${P_CLEAN}"
check "control: the absence checker sees a retired sentence that is present" 'contains "$CTRL_OLD" "$R_TMP"' "absence checker missed a present retired sentence"
check "control: the absence checker clears once the retired sentence is removed" 'typeset CTRL_GONE="${CTRL_OLD//"$R_TMP"/}"; [[ "$CTRL_GONE" != "$CTRL_OLD" ]] && ! contains "$CTRL_GONE" "$R_TMP"' "absence checker still sees a removed sentence, or the substitution changed nothing"
check "control: the copy-log checker accepts a destination under the scratch prefix" 'cp_log_clean "${REPO}/.gitignore /control-scratch/iso/.gitignore" /control-scratch' "copy-log checker rejected a scratch destination"
check "control: the copy-log checker rejects a destination outside the scratch prefix" '! cp_log_clean "${REPO}/.gitignore /.gitignore" /control-scratch' "copy-log checker accepted /.gitignore"

# --- the rule file: new phrases ----------------------------------------------------------
check "the rule file exists" '[[ -f "${REPO}/${RULE}" ]]' "missing ${RULE}"
check "the rule carries the Forge header comment" 'file_has "${RULE}" "<!-- @forge (Governance Sentinel) -->"' "no @forge header"
check "the rule has the heading that places scratch outside the project" 'rule_has "$P_HEADING"' "heading missing: ${P_HEADING}"
check "the rule names the mktemp root" 'rule_has "$P_MKTEMP"' "mktemp root missing: ${P_MKTEMP}"
check "the rule says clean as you go" 'rule_has "$P_CLEAN"' "missing: ${P_CLEAN}"
check "the rule says scratch is never inside the project" 'rule_has "$P_NOT_PROJECT"' "missing: ${P_NOT_PROJECT}"
check "the rule names /var/tmp" 'rule_has "$P_VAR_TMP"' "missing: ${P_VAR_TMP}"
check "the rule makes a sub-agent remove what it created" 'rule_has "$P_SUBAGENT"' "missing: ${P_SUBAGENT}"
check "the rule forbids running an outside-changing script as a probe" 'rule_has "$P_NO_INSTALL"' "missing: ${P_NO_INSTALL}"
check "the rule says the age-based reaper is a backstop" 'rule_has "$P_REAPER"' "missing: ${P_REAPER}"
check "the rule says a run removes its own root when done" 'rule_has "$P_OWN_ROOT"' "missing: ${P_OWN_ROOT}"

# --- the rule file: kept facts (still true under the new rule) ---------------------------
check "the rule names no failing component" '[[ -f "${REPO}/${RULE}" ]] && ! grep -qiE "ssh agent|agent socket" "${REPO}/${RULE}"' "the rule names a component and its failure"
check "the rule states the unix socket path limit" 'file_has "${RULE}" "104"' "limit 104 not stated"
check "the rule protects the real HOME, ssh and projects" 'file_has "${RULE}" "~/.ssh" && file_has "${RULE}" "~/.zshrc"' "real-user paths not named"
check "the rule says it is never the user's data" 'file_has "${RULE}" "never"' "no never-clause"
check "the rule keeps the private security directory out of the project" 'file_has "${RULE}" "VDE_SECURITY_DIR"' "VDE_SECURITY_DIR exception not stated"
check "the rule says the private directory is permanent, not scratch" 'rule_has "$P_PERMANENT"' "missing: ${P_PERMANENT}"
check "the rule routes ledger and weakness evidence to the private directory" 'file_has "${RULE}" "evidence that names an unfixed weakness"' "evidence routing not stated"
check "the rule routes private security items to the private security directory" 'rule_has "$P_PRIVATE"' "missing: ${P_PRIVATE}"
check "the rule sets VDE_SECURITY_DIR to the permanent private security directory when HOME is a scratch HOME" 'rule_has "$P_SECDIR"' "missing: ${P_SECDIR}"
check "the rule states the exception for the project's own startup ritual, push gate and test runner" 'rule_has "$P_EXCEPT"' "missing: ${P_EXCEPT}"

# --- the rule file: retired sentences must be gone ---------------------------------------
check "the rule no longer says scratch never goes in /tmp" 'rule_lacks "$R_TMP"' "retired sentence still present: ${R_TMP}"
check "the rule no longer places scratch under the project .scratch/ directory" 'rule_lacks "$R_LAYOUT"' "retired sentence still present: ${R_LAYOUT}"
check "the rule no longer names the per-run .scratch/<run>/h HOME" 'rule_lacks "$R_RUN_HOME"' "retired location still present: ${R_RUN_HOME}"
check "the rule no longer names the per-run .scratch/<run>/p projects directory" 'rule_lacks "$R_RUN_PROJ"' "retired location still present: ${R_RUN_PROJ}"

# --- the ignore entry --------------------------------------------------------------------
# The /.scratch/ entry stays until #843 moves the existing scratch.
check ".gitignore has the exact /.scratch/ entry" 'grep -qxF "/.scratch/" "${REPO}/.gitignore"' "no /.scratch/ line"
# The next two checks run in an isolated temporary repository that carries only this repo's
# .gitignore, with global and system Git config and excludes switched off, so a user's own
# excludes can neither hide nor create a result. The isolated repository lives in its own
# mktemp root under /tmp, never inside the project.
# The fixture lives under this run's own scratch root (lib/vde-test-env), never a second top-level directory.
typeset SCRATCH_ROOT=""
SCRATCH_ROOT="$(vde_test_env_dir)" || { print -u2 -r -- "[TEST] refused: no scratch root"; exit 1; }
typeset ISO=""
ISO="$(mktemp -d "${SCRATCH_ROOT}/iso.XXXXXX" 2>/dev/null)" || ISO=""
if [[ -z "${ISO}" || ! -d "${ISO}" || -L "${ISO}" || "${ISO}" != "${SCRATCH_ROOT}"/* ]]; then
    print -u2 -r -- "[TEST] refused: the fixture directory could not be created under the scratch root"
    exit 1
fi
# The cleanup is registered right after the successful creation, and it also runs on INT and TERM.
trap 'rm -rf -- "${ISO}"' EXIT
trap 'rm -rf -- "${ISO}"; exit 130' INT
trap 'rm -rf -- "${ISO}"; exit 143' TERM
cp "${REPO}/.gitignore" "${ISO}/.gitignore" || exit 1
git -C "${ISO}" init -q
iso_ignored() { GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null git -C "${ISO}" -c core.excludesFile=/dev/null check-ignore -q "$1"; }
check "git ignores a file under .scratch/<run>/" 'iso_ignored .scratch/run1/h/.ssh/probe' "check-ignore says not ignored"
check "git does not ignore a look-alike outside it" '! iso_ignored lib/.scratch-notes' "over-broad ignore"

# --- a failing mktemp must stop the suite before anything is copied outside scratch ---------
# A PATH shim makes this suite's own mktemp fail (the library's root template passes through), and
# cp only logs its arguments. The suite runs as a child with the shim first on PATH; the child skips
# this section (VDE_SCRATCH_SHIM_NESTED), so the nesting stops at one level.
if [[ -z "${VDE_SCRATCH_SHIM_NESTED:-}" ]]; then
    typeset SHIM_ROOT="" SHIM_RC=0 SHIM_CP_LOG="" SHIM_CP_TEXT="" REAL_MKTEMP="${commands[mktemp]:-}"
    SHIM_ROOT="$(mktemp -d "${SCRATCH_ROOT}/shim.XXXXXX" 2>/dev/null)" || SHIM_ROOT=""
    if [[ -z "${SHIM_ROOT}" || ! -d "${SHIM_ROOT}" || "${SHIM_ROOT}" != "${SCRATCH_ROOT}"/* || -z "${REAL_MKTEMP}" ]]; then
        print -u2 -r -- "[TEST] refused: the shim directory could not be created under the scratch root"
        exit 1
    fi
    SHIM_CP_LOG="${SHIM_ROOT}/cp.log"
    mkdir -p -- "${SHIM_ROOT}/bin" "${SHIM_ROOT}/tmp" "${SHIM_ROOT}/home" "${SHIM_ROOT}/cwd"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- 'case "$*" in'
        print -r -- "    */vde-test-projects.XXXXXX) exec \"${REAL_MKTEMP}\" \"\$@\" ;;"
        print -r -- '    *) exit 1 ;;'
        print -r -- 'esac'
    } > "${SHIM_ROOT}/bin/mktemp"
    {
        print -r -- '#!/usr/bin/env zsh'
        print -r -- "print -r -- \"\$*\" >> \"${SHIM_CP_LOG}\""
        print -r -- 'exit 0'
    } > "${SHIM_ROOT}/bin/cp"
    chmod +x -- "${SHIM_ROOT}/bin/mktemp" "${SHIM_ROOT}/bin/cp"

    # The suite runs as a child with the shim first on PATH, its cwd and HOME and TMPDIR inside the shim root.
    (
        cd -- "${SHIM_ROOT}/cwd" || exit 1
        env PATH="${SHIM_ROOT}/bin:${PATH}" HOME="${SHIM_ROOT}/home" TMPDIR="${SHIM_ROOT}/tmp" \
            VDE_SCRATCH_SHIM_NESTED=1 zsh "${REPO}/tests/unit/scratch-in-project.test.zsh" > "${SHIM_ROOT}/child.log" 2>&1
    )
    SHIM_RC=$?
    if [[ -f "${SHIM_CP_LOG}" ]]; then
        SHIM_CP_TEXT="$(<"${SHIM_CP_LOG}")"
    fi

    # Controls: the shim really fails the suite's template and passes the library's template through.
    check "control: the mktemp shim refuses the suite's own root template" '! env PATH="${SHIM_ROOT}/bin:${PATH}" mktemp -d "${SHIM_ROOT}/vde-XXXXXX" >/dev/null 2>&1' "the mktemp shim created a directory for the suite's template"
    check "control: the mktemp shim passes the library's root template through" 'env PATH="${SHIM_ROOT}/bin:${PATH}" mktemp -d "${SHIM_ROOT}/tmp/vde-test-projects.XXXXXX" >/dev/null 2>&1' "the mktemp shim blocked the library's template"

    check "a failing mktemp makes the suite exit non-zero" '(( SHIM_RC != 0 ))' "the suite exited 0 with mktemp failing (rc ${SHIM_RC})"
    check "with mktemp failing the suite copies nothing outside the scratch prefix" 'cp_log_clean "${SHIM_CP_TEXT}" "${SHIM_ROOT}/tmp"' "a copy targeted a path outside scratch: ${SHIM_CP_TEXT}"
fi

# --- the entry points name the rule ---------------------------------------------------------
check "AGENTS.md names the scratch rule" 'file_has "AGENTS.md" ".gemini/RULES/scratch.md"' "AGENTS.md does not reference the rule"
check ".gemini/instructions.md names the scratch rule" 'file_has ".gemini/instructions.md" ".gemini/RULES/scratch.md"' "instructions.md does not reference the rule"

print -P "\nPassed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
