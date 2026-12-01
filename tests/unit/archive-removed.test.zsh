#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #812: the retired-code archive is gone and nothing carries a rule for it.
#
# Nothing ran the archive; every mention was a rule that skipped it or prose that named it. With the
# directory removed those rules go too, so the sweeps (shibboleth, ownership tag, shebang) judge every
# tracked file with no exemption for a path that no longer exists.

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
verdict() {
    typeset label=$1 detail=$2
    shift 2
    if "$@"; then test_pass "${label}"; else test_fail "${label}" "${detail}"; fi
}

source "${VDE_ROOT_DIR}/lib/vde-gate-commits" || exit 1
# The path is built from two halves so this file does not name it (the second test greps for the name).
typeset -r OLD="bin/""archive"

# --- A1 the directory is gone --------------------------------------------------------------------
test_start "A1 no tracked file and no directory remain at the old path"
typeset TRACKED LS_RC
TRACKED="$(env "${_VDE_GATE_SCRUB[@]}" git -C "${VDE_ROOT_DIR}" ls-files -- "${OLD}")"; LS_RC=$?
typeset -i TRACKED_COUNT=0
[[ -n "${TRACKED}" ]] && TRACKED_COUNT=${#${(f)TRACKED}}
ls_ok() { [[ "${LS_RC}" -eq 0 ]]; }
none_tracked() { [[ "${LS_RC}" -eq 0 && "${TRACKED_COUNT}" -eq 0 ]]; }
no_dir() { [[ ! -e "${VDE_ROOT_DIR}/${OLD}" ]]; }
verdict "A1 the git query worked" "git ls-files exited ${LS_RC}" ls_ok
verdict "A1 nothing tracked there" "${TRACKED_COUNT} tracked files remain (git exit ${LS_RC})" none_tracked
verdict "A1 the directory is gone" "the directory still exists" no_dir

# --- A2 no tracked file names the path ----------------------------------------------------------
test_start "A2 no tracked file mentions the old path"
typeset MENTIONS GREP_RC
MENTIONS="$(env "${_VDE_GATE_SCRUB[@]}" git -C "${VDE_ROOT_DIR}" grep -lF -- "${OLD}" -- . ':!tests/unit/archive-removed.test.zsh')"; GREP_RC=$?
grep_ok() { [[ "${GREP_RC}" -le 1 ]]; }
no_mentions() { [[ "${GREP_RC}" -eq 1 && -z "${MENTIONS}" ]]; }
verdict "A2 the git query worked" "git grep exited ${GREP_RC}" grep_ok
verdict "A2 no mention" "still named in: ${MENTIONS//$'\n'/ } (git exit ${GREP_RC})" no_mentions

# --- A3 the shibboleth library has no exclusion for it, the others stay --------------------------
test_start "A3 the shibboleth exclusions are plans/ and conductor/ only"
source "${VDE_ROOT_DIR}/lib/vde-shibboleth" || exit 1
old_not_excluded() { ! vde_shib_excluded "${OLD}/x/a.zsh"; }
plans_excluded() { vde_shib_excluded "plans/x.zsh"; }
conductor_excluded() { vde_shib_excluded "conductor/x.zsh"; }
verdict "A3 the old path is no longer excluded" "vde_shib_excluded still skips it" old_not_excluded
verdict "A3 plans/ stays excluded" "plans/ is no longer excluded" plans_excluded
verdict "A3 conductor/ stays excluded" "conductor/ is no longer excluded" conductor_excluded

# --- A4 the audit judges a file there like any other ---------------------------------------------
test_start "A4 an untagged file at the old path is reported by the audit"
mkdir -p -- "${VDE_ROOT_DIR}/.scratch" || exit 1
typeset -r WORK="$(mktemp -d "${VDE_ROOT_DIR}/.scratch/archive-gone.XXXXXX")" || exit 1
[[ -d "${WORK}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${WORK}"' EXIT
typeset -r FX="${WORK}/fx"
mkdir -p -- "${FX}/bin" "${FX}/lib" "${FX}/docs/governance" "${FX}/${OLD}" || exit 1
cp -- "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" "${FX}/bin/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-shibboleth" "${VDE_ROOT_DIR}/lib/vde-gate-commits" "${FX}/lib/" || exit 1
print -rn -- $'# Ownership manifest\n# @forge (Ownership Manifest)\n' > "${FX}/docs/governance/ownership-manifest.txt"
print -r -- $'# title\nbody' > "${FX}/${OLD}/untagged.md"
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" init -q || exit 1
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
typeset OUT
OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
said_once() { [[ "$(print -r -- "${OUT}" | grep -cF -- "Missing or invalid architectural tag in lines 2-3 of ${OLD}/untagged.md.")" == 1 ]]; }
verdict "A4 reported exactly once" "$(print -r -- "${OUT}" | grep -F untagged | head -3)" said_once

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
