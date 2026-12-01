#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #802 (PR 2): every tracked file has a recorded owner. A text file carries
# its tag on line 2 or 3 (any directory, no directory list); a file that cannot carry a tag (an
# image, an archive, strict JSON) is owned through docs/governance/ownership-manifest.txt, whose
# lines are "<owner> <path>". The audit reads the manifest and rejects a stale, dangling or
# malformed entry, and a tag-less tracked file that no entry covers. Each case runs the real audit
# against a fixture repository built here.

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="${0:A:h:h:h}"
fi

typeset -i TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P -- "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P -- "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
test_fail()  { print -P -- "${RED}[FAIL]${RESET} $1: $2"; (( ++TESTS_FAILED )); }

source "${VDE_ROOT_DIR}/lib/vde-gate-commits" || exit 1

mkdir -p -- "${VDE_ROOT_DIR}/.scratch" || exit 1
typeset -r WORK="$(mktemp -d "${VDE_ROOT_DIR}/.scratch/ownership-man.XXXXXX")" || exit 1
[[ -d "${WORK}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${WORK}"' EXIT

typeset -r MANIFEST=docs/governance/ownership-manifest.txt
typeset -r TAGGED=$'# title\n# @forge (fixture)\nbody\n'
typeset -r BASE_MANIFEST=$'# Ownership manifest\n# @forge (Ownership Manifest)\n'
typeset FX OUT

# fx_new NAME: a fixture repository holding the real audit and its libraries, a baseline manifest
# and one tagged root file. Sets FX.
fx_new() {
    FX="${WORK}/$1"
    mkdir -p -- "${FX}/bin" "${FX}/lib" "${FX}/docs/governance" || exit 1
    cp -- "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" "${FX}/bin/" || exit 1
    cp -- "${VDE_ROOT_DIR}/lib/vde-shibboleth" "${VDE_ROOT_DIR}/lib/vde-gate-commits" "${FX}/lib/" || exit 1
    print -rn -- "${BASE_MANIFEST}" > "${FX}/${MANIFEST}"
    print -rn -- "${TAGGED}" > "${FX}/ROOT.md"
    env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" init -q || exit 1
}

# fx_run: stage everything and run the audit, output in OUT.
fx_run() {
    env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
    OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
}

# fx_run_path DIR: as fx_run, with DIR placed first on PATH (a shim directory).
fx_run_path() {
    env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
    OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" PATH="$1:${PATH}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
}

# fx_run_staged: run the audit only, without staging anything first, output in OUT.
fx_run_staged() {
    OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
}

# said TEXT: succeeds when OUT holds TEXT exactly once.
said() { [[ "$(print -r -- "${OUT}" | grep -cF -- "$1")" == 1 ]]; }
# silent TEXT: succeeds when OUT never holds TEXT.
silent() { ! print -r -- "${OUT}" | grep -qF -- "$1"; }
# verdict LABEL DETAIL COND...: passes when the command given as COND succeeds.
verdict() {
    typeset label=$1 detail=$2
    shift 2
    if "$@"; then test_pass "${label}"; else test_fail "${label}" "${detail}"; fi
}
# real_clean: succeeds when the real audit output reports Ownership-tag coverage clean.
real_clean() { print -r -- "${REAL}" | grep -qF "Ownership-tag coverage clean"; }
# charter_old_rule_gone: succeeds when the charter no longer demands the old Tagging Report.
charter_old_rule_gone() { ! grep -qF "MUST produce an explicit **Tagging Report**" "${CHARTER}"; }
# num_eq A B: succeeds when the integers A and B are equal.
num_eq() { [[ "$1" -eq "$2" ]]; }
# has_entry TEXT: succeeds when the manifest entries hold TEXT.
has_entry() { [[ "${entries[(I)$1]}" -gt 0 ]]; }
# path_absent PATH: succeeds when PATH does not exist.
path_absent() { [[ ! -e "$1" ]]; }

# --- C1 the audit covers every directory, not a list -----------------------------------------
test_start "C1 a tracked untagged file in a directory nobody listed is reported once"
fx_new c1
mkdir -p -- "${FX}/misc/deep"
print -r -- $'# title\nbody' > "${FX}/misc/deep/untagged.md"
print -rn -- "${TAGGED}" > "${FX}/misc/tagged.md"
fx_run
verdict "C1 flagged: misc/deep/untagged.md" "$(print -r -- "${OUT}" | grep -F untagged | head -3)" \
    said "Missing or invalid architectural tag in lines 2-3 of misc/deep/untagged.md."
verdict "C1 silent: misc/tagged.md" "audit reported it" \
    silent "tag in lines 2-3 of misc/tagged.md"

# --- C2 the manifest owns a file that cannot carry a tag ----------------------------------------
test_start "C2 a manifest line owns strict JSON; the same file unlisted is reported"
fx_new c2
print -r -- $'{\n  "a": 1\n}' > "${FX}/strict.json"
fx_run
verdict "C2 control: unlisted strict.json is flagged" "$(print -r -- "${OUT}" | grep -F strict | head -3)" \
    said "Missing or invalid architectural tag in lines 2-3 of strict.json."
print -r -- '@forge strict.json' >> "${FX}/${MANIFEST}"
fx_run
verdict "C2 listed strict.json is silent" "audit reported it" \
    silent "of strict.json"

# --- C3 stale, dangling and malformed entries ----------------------------------------------------
test_start "C3 a stale entry (the file now carries a tag) is reported"
fx_new c3
print -rn -- "${TAGGED}" > "${FX}/tagged.md"
print -r -- '@forge tagged.md' >> "${FX}/${MANIFEST}"
fx_run
verdict "C3 stale entry" "$(print -r -- "${OUT}" | grep -F tagged.md | head -3)" \
    said "Ownership manifest entry tagged.md is stale"

test_start "C3b an entry naming no tracked file is reported"
fx_new c3b
print -r -- '@forge nope.json' >> "${FX}/${MANIFEST}"
fx_run
verdict "C3b dangling entry" "$(print -r -- "${OUT}" | grep -F nope | head -3)" \
    said "Ownership manifest entry nope.json names no tracked file"

test_start "C3c an entry with an invalid owner is reported"
fx_new c3c
print -r -- $'{\n}' > "${FX}/strict.json"
print -r -- '@bogus strict.json' >> "${FX}/${MANIFEST}"
fx_run
verdict "C3c invalid owner" "$(print -r -- "${OUT}" | grep -F strict | head -3)" \
    said "Ownership manifest entry strict.json has an invalid owner '@bogus'"

# --- C4 a tag-less non-text file needs an entry ----------------------------------------------------
test_start "C4 a binary file without an entry is reported; with an entry it is silent"
fx_new c4
print -rn -- $'\x00\x01\x00\x02\x00\x03\x00\x04\x00\x05\x00\x06' > "${FX}/img.png"
fx_run
verdict "C4 binary without an entry" "$(print -r -- "${OUT}" | grep -F img.png | head -3)" \
    said "No recorded owner for img.png"
print -r -- '@shared-law img.png' >> "${FX}/${MANIFEST}"
fx_run
verdict "C4 binary with an entry is silent" "audit reported it" \
    silent "img.png"

# --- C5 a symlink takes its owner from its target ---------------------------------------------------
test_start "C5 a tracked symlink is not judged on its own"
fx_new c5
ln -s ROOT.md "${FX}/link.md"
fx_run
verdict "C5 symlink silent" "audit reported it" \
    silent "link.md"

# --- C6 the manifest itself must exist ----------------------------------------------------------------
test_start "C6 a missing manifest fails closed"
fx_new c6
rm -- "${FX}/${MANIFEST}"
fx_run
verdict "C6 manifest missing" "$(print -r -- "${OUT}" | grep -i manifest | head -3)" \
    said "Ownership manifest missing"

# --- C9 the audit does not trust the wording of file ---------------------------------------------
test_start "C9 with a file that calls everything data, text is still text and a binary is still reported"
fx_new c9
mkdir -p -- "${FX}/misc"
print -r -- $'# title\nbody' > "${FX}/misc/untagged.md"
print -rn -- "${TAGGED}" > "${FX}/misc/tagged.md"
print -rn -- $'\x00\x01\x00\x02\x00\x03\x00\x04\x00\x05\x00\x06' > "${FX}/img.bin"
mkdir -p -- "${WORK}/shim"
print -rl -- '#!/usr/bin/env zsh' '# shim: a classifier that calls everything data' \
    'typeset _ZSH_PURE=${(%):-%x}' 'print -r -- data' 'exit 0' > "${WORK}/shim/file"
chmod +x -- "${WORK}/shim/file"
fx_run_path "${WORK}/shim"
verdict "C9 untagged text still flagged once" "$(print -r -- "${OUT}" | grep -F untagged | head -3)" \
    said "Missing or invalid architectural tag in lines 2-3 of misc/untagged.md."
verdict "C9 tagged text silent: owner" "audit reported it" \
    silent "No recorded owner for misc/tagged.md"
verdict "C9 tagged text silent: tag" "audit reported it" \
    silent "tag in lines 2-3 of misc/tagged.md"
verdict "C9 binary reported once" "$(print -r -- "${OUT}" | grep -F img.bin | head -3)" \
    said "No recorded owner for img.bin"

test_start "C9b with a file that exits 1 and prints nothing, text is still text and a binary is still reported"
fx_new c9b
print -r -- $'# title\nbody' > "${FX}/untagged.md"
print -rn -- $'\x00\x01\x00\x02\x00\x03\x00\x04\x00\x05\x00\x06' > "${FX}/img.bin"
mkdir -p -- "${WORK}/shim2"
print -rl -- '#!/usr/bin/env zsh' '# shim: a classifier that fails silently' \
    'typeset _ZSH_PURE=${(%):-%x}' 'exit 1' > "${WORK}/shim2/file"
chmod +x -- "${WORK}/shim2/file"
fx_run_path "${WORK}/shim2"
verdict "C9b untagged text still flagged once" "$(print -r -- "${OUT}" | grep -F untagged | head -3)" \
    said "Missing or invalid architectural tag in lines 2-3 of untagged.md."
verdict "C9b binary reported once" "$(print -r -- "${OUT}" | grep -F img.bin | head -3)" \
    said "No recorded owner for img.bin"

# --- C10 a text file missing its tag is diagnosed once ----------------------------------------------
test_start "C10 an untagged text file in lib/ is diagnosed exactly once"
fx_new c10
print -r -- $'# title\nbody' > "${FX}/lib/untagged.md"
fx_run
verdict "C10 untagged lib/untagged.md reported once" "$(print -r -- "${OUT}" | grep -F untagged | head -3)" \
    said "Missing or invalid architectural tag in lines 2-3 of lib/untagged.md."

# --- C11 conflicting manifest entries -----------------------------------------------------------------
test_start "C11 a file listed twice in the manifest is reported once"
fx_new c11
print -r -- $'{\n}' > "${FX}/strict.json"
print -r -- '@forge strict.json' >> "${FX}/${MANIFEST}"
print -r -- '@armor strict.json' >> "${FX}/${MANIFEST}"
fx_run
verdict "C11 duplicate entry reported once" "$(print -r -- "${OUT}" | grep -F strict | head -3)" \
    said "Ownership manifest entry strict.json is listed more than once"

# --- C12 symbolic link targets ------------------------------------------------------------------------
test_start "C12 a link to a tracked file is silent; a dangling or outside link is reported once"
fx_new c12
ln -s ROOT.md "${FX}/ok.md"
ln -s nowhere.md "${FX}/dangling.md"
ln -s /etc/hostname "${FX}/outside.md"
fx_run
verdict "C12 link to tracked ROOT.md is silent" "audit reported it" \
    silent "ok.md"
verdict "C12 dangling link reported once" "$(print -r -- "${OUT}" | grep -F dangling | head -3)" \
    said "Symbolic link dangling.md points to no tracked file"
verdict "C12 outside link reported once" "$(print -r -- "${OUT}" | grep -F outside | head -3)" \
    said "Symbolic link outside.md points to no tracked file"

# --- C13 the manifest itself must be tracked ----------------------------------------------------------
test_start "C13 a present but untracked manifest is reported once"
fx_new c13
print -r -- $'{\n}' > "${FX}/strict.json"
print -r -- '@forge strict.json' >> "${FX}/${MANIFEST}"
fx_run
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" rm --cached -q -- "${MANIFEST}" || exit 1
fx_run_staged
verdict "C13 untracked manifest reported once" "$(print -r -- "${OUT}" | grep -F manifest | head -3)" \
    said "Ownership manifest is not tracked"

# --- C7 the real tree ------------------------------------------------------------------------------------
test_start "C7 the real manifest owns exactly the two tag-less files and the audit is clean"
typeset -a entries=( ${(f)"$(grep -vE '^[[:space:]]*(#|$)' "${VDE_ROOT_DIR}/${MANIFEST}" 2>/dev/null)"} )
verdict "C7 two entries" "entries: ${entries[*]}" num_eq "${#entries}" 2
verdict "C7 kilo.json owned by @forge" "entries: ${entries[*]}" has_entry "@forge kilo.json"
verdict "C7 logo owned by @shared-law" "entries: ${entries[*]}" has_entry "@shared-law docs/imgs/vde-system-logo.png"
verdict "C7 the duplicate PDF is gone" "still tracked" path_absent "${VDE_ROOT_DIR}/docs/shell_manuals/zsh/zsh_5_9_us.pdf"
verdict "C7 the unreferenced backup stub is gone" "still tracked" path_absent "${VDE_ROOT_DIR}/data/postgres-backup"
typeset REAL
REAL="$(cd "${VDE_ROOT_DIR}" && env "${_VDE_GATE_SCRUB[@]}" zsh bin/vde-enforce-uap.zsh 2>&1)" || true
verdict "C7 real audit: coverage clean" "$(print -r -- "${REAL}" | grep -E 'Ownership|UAP-ERROR' | head -3)" real_clean

# --- C8 the charter -----------------------------------------------------------------------------------------
test_start "C8 the charter names the manifest and no longer demands a Tagging Report"
typeset -r CHARTER="${VDE_ROOT_DIR}/docs/governance/sovereign-charter.md"
verdict "C8 charter names the manifest" "no mention of ownership-manifest.txt" grep -qF "ownership-manifest.txt" "${CHARTER}"
verdict "C8 stale Tagging Report rule is gone" "the old rule is still there" charter_old_rule_gone

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
