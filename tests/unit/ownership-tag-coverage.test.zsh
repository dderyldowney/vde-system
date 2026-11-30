#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for Signet #802 (PR 1): every tracked file in configs/, conductor/, plans/ and the
# repository root carries an ownership tag on line 2 or 3, and the audit sees those places.
#
# T1 judges the real tree. T2 runs the real audit against a fixture repository with planted
# untagged files, to show the audit reports them and reports nothing it should not (an ignored
# untracked file, the one named exemption, retired code under bin/archive/). T3 pins the
# generator of configs/ssh/config so a regeneration cannot drop the tag again.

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
shown_name() { print -r -- "${${(qqqq)1}//\%/%%}"; }

source "${VDE_ROOT_DIR}/lib/vde-gate-commits" || exit 1
# The one file that cannot carry a tag until the manifest of PR 2 (its schema rejects unknown keys).
typeset -r EXEMPT=kilo.json
typeset -r TAG_RE='^[[:space:]]*(#|<!--|//|"|--|;)[[:space:]]*@(armor|forge|shared-law)'

# --- T1 the real tree --------------------------------------------------------------------
test_start "T1 every tracked file in configs/ conductor/ plans/ and the root has a tag on line 2 or 3"
typeset -a tracked=( "${(@0)$(env "${_VDE_GATE_SCRUB[@]}" git -C "${VDE_ROOT_DIR}" ls-files -z -- configs conductor plans ':(glob)*')}" )
typeset rel checked=0
for rel in "${tracked[@]}"; do
    [[ -n "${rel}" && "${rel}" != "${EXEMPT}" ]] || continue
    [[ "${rel}" == *.bak ]] && continue
    [[ -f "${VDE_ROOT_DIR}/${rel}" ]] || continue
    file -- "${VDE_ROOT_DIR}/${rel}" | grep -qE "text|JSON|XML|source" || continue
    (( ++checked ))
    if sed -n '2,3p' "${VDE_ROOT_DIR}/${rel}" | grep -qE "${TAG_RE}"; then
        test_pass "T1 $(shown_name "${rel}") is tagged"
    else
        test_fail "T1 $(shown_name "${rel}")" "no @armor/@forge/@shared-law tag on line 2 or 3"
    fi
done
(( checked > 0 )) || test_fail "T1 files found" "git listed no text files in scope"

# --- T2 the real audit on a fixture --------------------------------------------------------
mkdir -p -- "${VDE_ROOT_DIR}/.scratch" || exit 1
typeset -r FX="$(mktemp -d "${VDE_ROOT_DIR}/.scratch/ownership-cov.XXXXXX")" || exit 1
[[ -d "${FX}" ]] || { print -r -- "cannot create scratch"; exit 1; }
trap 'rm -rf -- "${FX}"' EXIT
mkdir -p -- "${FX}/bin/archive" "${FX}/lib" "${FX}/conductor" "${FX}/configs/sub" "${FX}/plans/scripts" || exit 1
cp -- "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" "${FX}/bin/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-shibboleth" "${FX}/lib/" || exit 1
typeset -r TAGGED=$'# title\n# @forge (fixture)\nbody\n'
typeset -r UNTAGGED=$'# title\nbody\n'
print -r -- "${UNTAGGED}" > "${FX}/conductor/untagged.md"
print -r -- "${TAGGED}"   > "${FX}/conductor/tagged.md"
print -r -- "${UNTAGGED}" > "${FX}/configs/sub/untagged.conf"
print -r -- "${UNTAGGED}" > "${FX}/plans/untagged.md"
print -r -- "${UNTAGGED}" > "${FX}/ROOT-untagged.md"
print -r -- "${TAGGED}"   > "${FX}/ROOT-tagged.md"
print -r -- "${UNTAGGED}" > "${FX}/${EXEMPT}"
print -r -- "${UNTAGGED}" > "${FX}/bin/archive/retired.md"
print -r -- "${UNTAGGED}" > "${FX}/plans/scripts/ignored.log"
print -r -- 'plans/scripts/ignored.log' > "${FX}/.gitignore"
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" init -q || exit 1
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
typeset AUDIT_OUT
AUDIT_OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true

typeset -a must_flag=( conductor/untagged.md configs/sub/untagged.conf plans/untagged.md ROOT-untagged.md )
typeset -a must_not=( conductor/tagged.md ROOT-tagged.md "${EXEMPT}" bin/archive/retired.md plans/scripts/ignored.log )
typeset msg
test_start "T2 the audit reports each planted untagged file exactly once"
for rel in "${must_flag[@]}"; do
    msg="Missing or invalid architectural tag in lines 2-3 of ${rel}."
    if [[ "$(print -r -- "${AUDIT_OUT}" | grep -cF -- "${msg}")" == 1 ]]; then
        test_pass "T2 flagged: ${rel}"
    else
        test_fail "T2 flagged: ${rel}" "expected exactly one report; audit said: $(print -r -- "${AUDIT_OUT}" | grep -F -- "${rel}" | head -3)"
    fi
done
test_start "T2 the audit stays silent about tagged, exempt, retired and ignored files"
for rel in "${must_not[@]}"; do
    if print -r -- "${AUDIT_OUT}" | grep -qF -- "tag in lines 2-3 of ${rel}"; then
        test_fail "T2 silent: ${rel}" "audit reported it"
    else
        test_pass "T2 silent: ${rel}"
    fi
done

# --- T3 the generator of configs/ssh/config ------------------------------------------------
test_start "T3 the SSH config generator writes the tag on line 2 of its header"
typeset hdr2="$(awk '/local header="/{f=1;n=0} f{n++; if(n==2){print; exit}}' "${VDE_ROOT_DIR}/bin/generate-all-configs")"
if print -r -- "${hdr2}" | grep -qE "${TAG_RE}"; then
    test_pass "T3 generator header line 2 is the tag"
else
    test_fail "T3 generator header" "line 2 of the header is: ${hdr2}"
fi

print -P -- "\n${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
(( TESTS_FAILED == 0 ))
