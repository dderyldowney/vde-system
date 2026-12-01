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
# untracked file, the exemption named in the ownership manifest, retired code under bin/archive/). T3 pins the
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
typeset -r TAG_RE='^[[:space:]]*(#|<!--|//|"|--|;)[[:space:]]*@(armor|forge|shared-law)'

# --- T1 the real tree --------------------------------------------------------------------
test_start "T1 every tracked text file has a tag on line 2 or 3, or an entry in the ownership manifest"
# Files the manifest owns instead of a tag: one "<owner> <path>" line each, "#" comments and blank lines ignored.
typeset manifest="${VDE_ROOT_DIR}/docs/governance/ownership-manifest.txt" manifest_line
typeset -a manifest_paths=()
if [[ -r "${manifest}" ]]; then
    while IFS= read -r manifest_line || [[ -n "${manifest_line}" ]]; do
        [[ -z "${manifest_line}" || "${manifest_line}" == \#* ]] && continue
        manifest_paths+=( "${manifest_line#* }" )
    done < "${manifest}"
else
    test_fail "T1 ownership manifest" "cannot read ${manifest}"
fi
typeset -a tracked=( "${(@0)$(env "${_VDE_GATE_SCRUB[@]}" git -C "${VDE_ROOT_DIR}" ls-files -z)}" )
typeset rel checked=0 manifest_idx
for rel in "${tracked[@]}"; do
    [[ -n "${rel}" ]] || continue
    [[ "${rel}" == bin/archive/* ]] && continue
    [[ "${rel}" == *.bak ]] && continue
    [[ -L "${VDE_ROOT_DIR}/${rel}" ]] && continue
    manifest_idx=${manifest_paths[(Ie)${rel}]}
    (( manifest_idx == 0 )) || continue
    [[ -f "${VDE_ROOT_DIR}/${rel}" && -s "${VDE_ROOT_DIR}/${rel}" ]] || continue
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
mkdir -p -- "${FX}/bin/archive" "${FX}/lib" "${FX}/conductor" "${FX}/configs/sub" "${FX}/plans/scripts" "${FX}/docs/governance" || exit 1
cp -- "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" "${FX}/bin/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-shibboleth" "${FX}/lib/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-gate-commits" "${FX}/lib/" || exit 1
typeset -r TAGGED=$'# title\n# @forge (fixture)\nbody\n'
typeset -r UNTAGGED=$'# title\nbody\n'
print -r -- "${UNTAGGED}" > "${FX}/conductor/untagged.md"
print -r -- "${TAGGED}"   > "${FX}/conductor/tagged.md"
print -r -- "${UNTAGGED}" > "${FX}/configs/sub/untagged.conf"
print -r -- "${UNTAGGED}" > "${FX}/plans/untagged.md"
print -r -- "${UNTAGGED}" > "${FX}/ROOT-untagged.md"
print -r -- "${TAGGED}"   > "${FX}/ROOT-tagged.md"
print -r -- "${UNTAGGED}" > "${FX}/kilo.json"
print -r -- "${UNTAGGED}" > "${FX}/bin/archive/retired.md"
print -r -- "${UNTAGGED}" > "${FX}/plans/scripts/ignored.log"
# The fixture's own .gitignore is a tracked root file too, so it carries a tag.
print -r -- $'# fixture ignore list\n# @forge (fixture)\nplans/scripts/ignored.log' > "${FX}/.gitignore"
: > "${FX}/plans/empty.md"
# The ownership manifest names the one exemption (kilo.json) and is itself a tracked root-level owner file.
print -r -- $'# Ownership manifest\n# @forge (Ownership Manifest)\n@forge kilo.json\n@forge configs/text-source.bin' > "${FX}/docs/governance/ownership-manifest.txt"
print -rn -- $'\x00\x01\x00\x02\x00\x03\x00\x04\x00\x05\x00\x06\x00\x07\x00\x08' > "${FX}/configs/text-source.bin"
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" init -q || exit 1
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
typeset AUDIT_OUT AUDIT_RC=0
AUDIT_OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || AUDIT_RC=$?

test_start "T2 the audit fails on a tree with untagged files"
if (( AUDIT_RC != 0 )); then
    test_pass "T2 the audit fails on a tree with untagged files (rc=${AUDIT_RC})"
else
    test_fail "T2 the audit fails on a tree with untagged files" "audit exited 0 on a tree with planted violations"
fi

typeset -a must_flag=( conductor/untagged.md configs/sub/untagged.conf plans/untagged.md plans/empty.md ROOT-untagged.md )
typeset -a must_not=( conductor/tagged.md ROOT-tagged.md kilo.json bin/archive/retired.md docs/governance/ownership-manifest.txt plans/scripts/ignored.log configs/text-source.bin )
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

# --- T2b control: the same planted paths, now tagged, must be reported clean ----------------
typeset rel_all
for rel_all in conductor/untagged.md configs/sub/untagged.conf plans/untagged.md plans/empty.md ROOT-untagged.md; do
    print -r -- "${TAGGED}" > "${FX}/${rel_all}"
done
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
typeset CONTROL_OUT
CONTROL_OUT="$(cd "${FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
test_start "T2b control: a fully tagged fixture is reported clean"
typeset control_ok=1 control_why=""
if ! print -r -- "${CONTROL_OUT}" | grep -qF -- "Ownership-tag coverage clean"; then
    control_ok=0; control_why="no 'Ownership-tag coverage clean' line"
fi
for rel in conductor/untagged.md configs/sub/untagged.conf plans/untagged.md plans/empty.md ROOT-untagged.md; do
    if print -r -- "${CONTROL_OUT}" | grep -qF -- "Missing or invalid architectural tag in lines 2-3 of ${rel}"; then
        control_ok=0; control_why="${control_why}; still flagged: ${rel}"
    fi
done
if (( control_ok )); then
    test_pass "T2b control: a fully tagged fixture is reported clean"
else
    test_fail "T2b control: a fully tagged fixture is reported clean" "${control_why}"
fi

# --- T2c an inherited GIT_DIR must not hide the fixture's files ----------------------------
test_start "T2c an inherited GIT_DIR does not hide the fixture's files"
typeset REALGIT
REALGIT="$(env "${_VDE_GATE_SCRUB[@]}" git -C "${VDE_ROOT_DIR}" rev-parse --absolute-git-dir)" || exit 1
print -r -- "${UNTAGGED}" > "${FX}/conductor/untagged.md"
env "${_VDE_GATE_SCRUB[@]}" git -C "${FX}" add -A || exit 1
typeset T2C_OUT
T2C_OUT="$(cd "${FX}" && env GIT_DIR="${REALGIT}" zsh "${FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
typeset -i t2c_hits
t2c_hits=$(print -r -- "${T2C_OUT}" | grep -cF -- "Missing or invalid architectural tag in lines 2-3 of conductor/untagged.md.")
if (( t2c_hits == 1 )); then
    test_pass "T2c an inherited GIT_DIR does not hide the fixture's files"
else
    test_fail "T2c an inherited GIT_DIR does not hide the fixture's files" "expected exactly one report for conductor/untagged.md, got ${t2c_hits}"
fi

# --- T2d an empty tracked listing fails closed ---------------------------------------------
typeset EMPTY_FX="${FX}/empty-repo"
mkdir -p -- "${EMPTY_FX}/bin" "${EMPTY_FX}/lib" || exit 1
cp -- "${VDE_ROOT_DIR}/bin/vde-enforce-uap.zsh" "${EMPTY_FX}/bin/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-shibboleth" "${EMPTY_FX}/lib/" || exit 1
cp -- "${VDE_ROOT_DIR}/lib/vde-gate-commits" "${EMPTY_FX}/lib/" || exit 1
# Written but deliberately NOT added: the tracked listing must stay empty for this check.
mkdir -p -- "${EMPTY_FX}/docs/governance" || exit 1
print -r -- $'# Ownership manifest\n# @forge (Ownership Manifest)' > "${EMPTY_FX}/docs/governance/ownership-manifest.txt"
env "${_VDE_GATE_SCRUB[@]}" git -C "${EMPTY_FX}" init -q || exit 1
typeset EMPTY_OUT
EMPTY_OUT="$(cd "${EMPTY_FX}" && env "${_VDE_GATE_SCRUB[@]}" zsh "${EMPTY_FX}/bin/vde-enforce-uap.zsh" 2>&1)" || true
test_start "T2d an empty tracked listing fails closed"
if print -r -- "${EMPTY_OUT}" | grep -qF -- "listed no tracked files"; then
    test_pass "T2d an empty tracked listing fails closed"
else
    test_fail "T2d an empty tracked listing fails closed" "audit said: $(print -r -- "${EMPTY_OUT}" | head -3)"
fi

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
