#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #809: every script under githooks/ is recorded executable (100755).
#
# The mode is judged from the git INDEX (git ls-files -s), not the working copy, because the
# working copy mode can be changed by a tool without anything being committed. A hook added
# later without the executable bit fails this test by name.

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

# The gate's own list of repository-selecting git variables (lib/vde-gate-commits sources
# nothing and only defines variables): the index query must read THAT repository's index even
# when the caller (a hook, a worktree) exported GIT_DIR, GIT_INDEX_FILE and friends.
source "${VDE_ROOT_DIR}/lib/vde-gate-commits" || exit 1

# index_modes REPO: fills the global associative array INDEX_MODES (name -> mode) from the
# index of REPO under githooks/. NUL-separated (-z) so a name is never C-quoted or split,
# whatever bytes it holds (newline, tab, quote, non-ASCII).
typeset -A INDEX_MODES
index_modes() {
    typeset repo=$1 rec
    INDEX_MODES=()
    typeset -a recs=( "${(@0)$(env "${_VDE_GATE_SCRUB[@]}" git -C "${repo}" ls-files -s -z -- githooks)}" )
    for rec in "${recs[@]}"; do
        [[ -n "${rec}" ]] || continue
        INDEX_MODES[${rec#*$'\t'}]=${rec%% *}
    done
}

# shown_name NAME: a tracked name is untrusted text. Quote control bytes and double every %
# so print -P prints the name literally.
shown_name() { print -r -- "${${(qqqq)1}//\%/%%}"; }

test_start "M1 every tracked file under githooks/ is mode 100755"
index_modes "${VDE_ROOT_DIR}"
if (( ${#INDEX_MODES} == 0 )); then
    test_fail "M1 githooks present" "git ls-files listed nothing under githooks/"
fi
typeset hook_file
for hook_file in "${(@ko)INDEX_MODES}"; do
    if [[ "${INDEX_MODES[$hook_file]}" == "100755" ]]; then
        test_pass "M1 $(shown_name "${hook_file}") is executable"
    else
        test_fail "M1 $(shown_name "${hook_file}")" "recorded as ${INDEX_MODES[$hook_file]}, expected 100755"
    fi
done

# --- the reader on hostile names, in a fixture repository the test builds ------------------
typeset SCRATCH_BASE="$(vde_test_env_dir)"
[[ -n "${SCRATCH_BASE}" ]] || { print -r -- "no private scratch directory"; exit 1; }
typeset -r FX="$(mktemp -d "${SCRATCH_BASE}/githooks-modes.XXXXXX")" || exit 1
[[ -d "${FX}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${FX}"' EXIT
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" init -q || exit 1
mkdir -p -- "${FX}/githooks" || exit 1
typeset -a good_names=( plain.zsh $'caf\303\251.zsh' $'new\nline.zsh' $'tab\there.zsh' 'q"uote.zsh' '50%off.zsh' )
typeset bad_name='not-executable.zsh' fx_name
for fx_name in "${good_names[@]}" "${bad_name}"; do
    : > "${FX}/githooks/${fx_name}" || exit 1
done
for fx_name in "${good_names[@]}"; do
    chmod 755 -- "${FX}/githooks/${fx_name}" || exit 1
done
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1

test_start "M2 the reader returns every hostile name intact with its own mode"
index_modes "${FX}"
if (( ${#INDEX_MODES} == ${#good_names} + 1 )); then
    test_pass "M2 entry count is $(( ${#good_names} + 1 ))"
else
    test_fail "M2 entry count" "got ${#INDEX_MODES}, expected $(( ${#good_names} + 1 ))"
fi
for fx_name in "${good_names[@]}"; do
    if [[ "${INDEX_MODES[githooks/${fx_name}]-}" == "100755" ]]; then
        test_pass "M2 $(shown_name "githooks/${fx_name}") read exactly, 100755"
    else
        test_fail "M2 $(shown_name "githooks/${fx_name}")" "mode '${INDEX_MODES[githooks/${fx_name}]-}' (name not read intact?)"
    fi
done
if [[ "${INDEX_MODES[githooks/${bad_name}]-}" == "100644" ]]; then
    test_pass "M2 the non-executable file is seen as 100644 (the check can fail)"
else
    test_fail "M2 non-executable detected" "mode '${INDEX_MODES[githooks/${bad_name}]-}', expected 100644"
fi

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
