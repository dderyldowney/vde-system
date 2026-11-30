#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the pinned security tools installer (Signet #805).
#
# Runs the REAL bin/vde-security-tools.zsh from the repository root in a clean environment: a scratch HOME and a private
# security directory OUTSIDE the repository, under the test scratch. The pins use file:// addresses to archives that this
# file builds with tar and sha256sum; those addresses are allowed only with VDE_SECURITY_TOOLS_TEST_FILE_URLS=1.
# No network and no containers. T16 and T17 only read the real pins file and the tracked files of the repository.

# GIT_* scrub (Signet #656): the variables that select a repository would make the fixture write into the enclosing one.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_PREFIX GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_NAMESPACE GIT_CONFIG_COUNT GIT_CONFIG_PARAMETERS GIT_TEMPLATE_DIR
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
unset VDE_SECURITY_DIR VDE_SECURITY_TOOLS_TEST_FILE_URLS

typeset REPO="${0:A:h:h:h}"
typeset SCRIPT="${REPO}/bin/vde-security-tools.zsh"
typeset REAL_PINS="${REPO}/.gemini_security/tools.pins"
typeset -g OUT='' RC=0 SD='' PINS='' FIX='' LOC=C T8BAD='' T8N=0 ZERO64='' ZERO63=''
typeset TESTS_PASSED=0 TESTS_FAILED=0 TESTS_SKIPPED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
# not ((x++)): that returns 1 when x was 0 and would trip the `&& pass || fail` pattern
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
test_skip()  { print -P "${YELLOW}[SKIP]${RESET} $1"; TESTS_SKIPPED=$(( TESTS_SKIPPED + 1 )); }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/security-tools.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

ZERO64="$(printf '0%.0s' {1..64})"
ZERO63="${ZERO64[1,63]}"

# ---------------------------------------------------------------------------
# Harness
# ---------------------------------------------------------------------------

fresh() {  # fresh NAME: a new fixture under SCRATCH with its own HOME, security directory and pins file
    FIX="${SCRATCH}/$1"
    mkdir -p -- "${FIX}/home" || return 1
    SD="${FIX}/sd"
    PINS="${FIX}/tools.pins"
    : >| "${PINS}" || return 1
    LOC=C
}

run_tool() {  # run_tool [--no-test-switch] ARGS...: the real script from the repository root, clean environment; sets OUT and RC
    local -a sw=( VDE_SECURITY_TOOLS_TEST_FILE_URLS=1 )
    if [[ "$1" == --no-test-switch ]]; then
        sw=()
        shift
    fi
    OUT="$( cd -- "${REPO}" && env -i HOME="${FIX}/home" PATH="${PATH}" VDE_SECURITY_DIR="${SD}" "${sw[@]}" LC_ALL="${LOC}" zsh "${SCRIPT}" --pins "${PINS}" "$@" 2>&1 )"
    RC=$?
}

has_line() {  # has_line REGEX: status 0 when some line of OUT matches the extended regular expression
    print -r -- "${OUT}" | grep -qE -- "$1"
}

mode_of() {  # mode_of PATH: the octal mode of PATH
    stat -c %a -- "$1"
}

mk_program() {  # mk_program FILE NAME VERSION: a zsh program that prints "NAME VERSION"
    print -l -- '#!/usr/bin/env zsh' "print -r -- \"$2 $3\"" > "$1" || return 1
}

mk_tgz() {  # mk_tgz NAME VERSION OUT [MEMBER]: a .tar.gz at OUT holding the program MEMBER (default NAME)
    local member="${4:-$1}" d="$3.build"
    mkdir -p -- "${d}" && mk_program "${d}/${member}" "$1" "$2" && tar -czf "$3" -C "${d}" "${member}"
}

sha_of() {  # sha_of FILE: REPLY is the lower case SHA-256 of FILE
    local out
    out="$(sha256sum -- "$1")" || return 1
    REPLY="${out%% *}"
}

pin() {  # pin NAME VERSION URL SHA MEMBER: appends one pin line to PINS
    print -r -- "$1 $2 $3 $4 $5" >> "${PINS}"
}

nothing_installed() {  # nothing_installed NAME: status 0 when no entry for NAME is under tools/pinned, no launcher link, no temporary directory and no lock is left
    # An empty tools/pinned/NAME is not an install: the installer creates that parent before it downloads.
    local -a left=( "${SD}"/tools/pinned/.tmp.*(N) )
    [[ -z "$(ls -A -- "${SD}/tools/pinned/$1" 2>/dev/null)" && ! -e "${SD}/tools/pinned/bin/$1" && ! -L "${SD}/tools/pinned/bin/$1" ]] \
        && [[ ! -e "${SD}/tools/pinned/.lock" ]] && (( ${#left} == 0 ))
}

runcase() {  # runcase NAME FUNCTION: a case that returns non-zero had a fixture or helper error, which is a failure
    "$2" || test_fail "$1" "the fixture or a helper failed before the check (status $?)"
}

armor_mentions() {  # armor_mentions FILE...: prints each FILE whose first 3 lines carry @armor and whose text names the security tools
    local f
    for f in "$@"; do
        [[ -f "${f}" ]] || continue
        head -n 3 -- "${f}" 2>/dev/null | grep -q -- '@armor' || continue
        grep -IqF -e 'vde-security-tools' -e 'tools.pins' -- "${f}" && print -r -- "${f}"
    done
    return 0
}

# ---------------------------------------------------------------------------
# T1 - T7: installs, the record, the link, reinstall, verify
# ---------------------------------------------------------------------------

t1() {
    test_start "T1 a good .tar.gz installs: rc 0, the installed line, a program that runs, the link, the record and the modes"
    fresh t1 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    local asha="${REPLY}" url="file://${FIX}/alpha.tar.gz"
    pin alpha 1.0.0 "${url}" "${asha}" alpha || return 1
    run_tool install
    local dest="${SD}/tools/pinned/alpha/1.0.0" link="${SD}/tools/pinned/bin/alpha" got='' ok=1
    [[ -x "${link}" ]] && got="$("${link}" 2>/dev/null)"
    [[ "${RC}" == 0 && "${OUT}" == "installed alpha 1.0.0" ]] || ok=0
    [[ "${got}" == "alpha 1.0.0" ]] || ok=0
    [[ "${link:A}" == "${SD:A}/tools/pinned/alpha/1.0.0/alpha" ]] || ok=0
    grep -qxF -- "archive_sha256 ${asha}" "${dest}/INSTALLED" || ok=0
    grep -qxE -- 'binary_sha256 [0-9a-f]{64}' "${dest}/INSTALLED" || ok=0
    grep -qxF -- "url ${url}" "${dest}/INSTALLED" || ok=0
    [[ "$(mode_of "${SD}")" == 700 && "$(mode_of "${SD}/tools")" == 700 && "$(mode_of "${SD}/tools/pinned")" == 700 && "$(mode_of "${dest}")" == 700 ]] || ok=0
    [[ "$(mode_of "${dest}/alpha")" == 755 ]] || ok=0
    if (( ok )); then
        test_pass "T1 good archive: rc 0, installed line, program runs, link resolves, record and modes check out"
    else
        test_fail "T1 good archive install" "rc=${RC} out=${OUT//$'\n'/ | } got=${got}"
    fi
}

t2() {
    test_start "T2 a wrong sha256 pin: rc 1, a REFUSED line naming the tool, nothing installed, no temporary directory left"
    fresh t2 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${ZERO64}" alpha || return 1
    run_tool install
    if [[ "${RC}" == 1 ]] && has_line '^REFUSED[[:space:]]+alpha' && nothing_installed alpha; then
        test_pass "T2 wrong sha256: rc 1, REFUSED alpha, nothing installed, no temporary directory"
    else
        test_fail "T2 wrong sha256" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t3() {
    test_start "T3 an archive changed after pinning (one byte appended): rc 1, REFUSED, nothing installed"
    fresh t3 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    print -n -- 'x' >> "${FIX}/alpha.tar.gz" || return 1
    run_tool install
    if [[ "${RC}" == 1 ]] && has_line '^REFUSED[[:space:]]+alpha' && nothing_installed alpha; then
        test_pass "T3 changed archive: rc 1, REFUSED alpha, nothing installed, no temporary directory"
    else
        test_fail "T3 changed archive" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t4() {
    test_start "T4 a single-binary pin (member -) installs and the program runs through its link"
    fresh t4 || return 1
    mk_program "${FIX}/bintool-src" bintool 2.0.0 || return 1
    sha_of "${FIX}/bintool-src" || return 1
    pin bintool 2.0.0 "file://${FIX}/bintool-src" "${REPLY}" - || return 1
    run_tool install
    local got=''
    [[ -x "${SD}/tools/pinned/bin/bintool" ]] && got="$("${SD}/tools/pinned/bin/bintool" 2>/dev/null)"
    if [[ "${RC}" == 0 && "${OUT}" == "installed bintool 2.0.0" && "${got}" == "bintool 2.0.0" ]]; then
        test_pass "T4 single binary: rc 0, installed line, the program prints its version"
    else
        test_fail "T4 single-binary pin" "rc=${RC} out=${OUT//$'\n'/ | } got=${got}"
    fi
}

t5() {
    test_start "T5 an archive with no such member: FAILED line, nothing installed, rc 1"
    fresh t5 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" nope || return 1
    run_tool install
    if [[ "${RC}" == 1 ]] && has_line '^FAILED[[:space:]]+alpha 1\.0\.0: the archive has no member named nope' && nothing_installed alpha; then
        test_pass "T5 missing member: FAILED line, nothing installed, rc 1"
    else
        test_fail "T5 missing member" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t6() {
    test_start "T6 running install twice: the second run says already installed, rc 0, and the program is untouched"
    fresh t6 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    local first_rc="${RC}" prog="${SD}/tools/pinned/alpha/1.0.0/alpha"
    local before="$(stat -c '%i %Y' -- "${prog}")"
    run_tool install
    local second_rc="${RC}" second_out="${OUT}"
    local after="$(stat -c '%i %Y' -- "${prog}")"
    if [[ "${first_rc}" == 0 && "${second_rc}" == 0 && "${second_out}" == *'already installed'* && "${before}" == "${after}" ]]; then
        test_pass "T6 second install: already installed, rc 0, same inode and mtime"
    else
        test_fail "T6 second install" "first=${first_rc} second=${second_rc} out=${second_out//$'\n'/ | } before=${before} after=${after}"
    fi
}

t7() {
    test_start "T7 verify: rc 0 on a clean install, rc 1 and 'changed after it was installed' once the program is edited"
    fresh t7 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    local prog="${SD}/tools/pinned/alpha/1.0.0/alpha"
    run_tool verify
    local clean_rc="${RC}" clean_out="${OUT}"
    print -n -- '# edited after install' >> "${prog}" || return 1
    run_tool verify
    if [[ "${clean_rc}" == 0 && "${clean_out}" == *'ok'* && "${RC}" == 1 ]] && has_line 'changed after it was installed'; then
        test_pass "T7 verify: clean install rc 0, edited program rc 1 with the reason"
    else
        test_fail "T7 verify" "clean=${clean_rc} edited=${RC} out=${OUT//$'\n'/ | }"
    fi
}

# ---------------------------------------------------------------------------
# T8 - T9: the pins file is validated before anything is downloaded or created
# ---------------------------------------------------------------------------

t8_one() {  # t8_one LABEL MODE LINE...: writes the LINE... pins (an empty file when none), runs install, expects rc 2 and no security directory
    local label="$1" mode="$2"
    shift 2
    T8N=$(( T8N + 1 ))
    fresh "t8-${T8N}" || return 1
    if (( $# )); then
        print -l -- "$@" >| "${PINS}" || return 1
    else
        : >| "${PINS}" || return 1
    fi
    if [[ "${mode}" == noswitch ]]; then
        run_tool --no-test-switch install
    else
        run_tool install
    fi
    if [[ "${RC}" == 2 && ! -e "${SD}" ]]; then
        return 0
    fi
    T8BAD+=" ${label}(rc=${RC})"
    return 0
}

t8() {
    test_start "T8 a bad pins file: rc 2 for each fault, nothing downloaded and no security directory created"
    mk_tgz alpha 1.0.0 "${SCRATCH}/t8-good.tar.gz" || return 1
    sha_of "${SCRATCH}/t8-good.tar.gz" || return 1
    local good_sha="${REPLY}" good="${SCRATCH}/t8-good.tar.gz"
    t8_one "wrong field count" switch "alpha 1.0.0 https://example.invalid/a.tgz ${ZERO64}" || return 1
    t8_one "bad name" switch "Alpha 1.0.0 https://example.invalid/a.tgz ${ZERO64} alpha" || return 1
    t8_one "63-digit sha256" switch "alpha 1.0.0 https://example.invalid/a.tgz ${ZERO63} alpha" || return 1
    t8_one "http address" switch "alpha 1.0.0 http://example.invalid/a.tgz ${ZERO64} alpha" || return 1
    t8_one "file address without the test switch" noswitch "alpha 1.0.0 file://${good} ${good_sha} alpha" || return 1
    t8_one "duplicate name" switch "alpha 1.0.0 https://example.invalid/a.tgz ${ZERO64} alpha" "alpha 1.0.0 https://example.invalid/b.tgz ${ZERO64} alpha" || return 1
    t8_one "member ../x" switch "alpha 1.0.0 https://example.invalid/a.tgz ${ZERO64} ../x" || return 1
    t8_one "empty file" switch || return 1
    fresh t8-missing || return 1
    PINS="${FIX}/absent.pins"
    run_tool install
    if [[ "${RC}" == 2 && ! -e "${SD}" ]]; then
        :
    else
        T8BAD+=" missing-file(rc=${RC})"
    fi
    if [[ -z "${T8BAD}" ]]; then
        test_pass "T8 bad pins: rc 2 for field count, name, sha256, http, file without switch, duplicate, member, empty and missing file; no security directory"
    else
        test_fail "T8 bad pins file" "rc 2 not returned, or a directory was created, for:${T8BAD}"
    fi
}

t9() {
    test_start "T9 install with a name that is not pinned: rc 2"
    fresh t9 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install nosuchtool
    if [[ "${RC}" == 2 ]] && has_line 'nosuchtool is not in the pins file'; then
        test_pass "T9 unpinned name: rc 2 and the reason"
    else
        test_fail "T9 unpinned name" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

# ---------------------------------------------------------------------------
# T10 - T11: list and verify create nothing; the directory may not be inside the repository
# ---------------------------------------------------------------------------

t10() {
    test_start "T10 list and verify with a non-existent security directory create nothing; list prints missing"
    fresh t10 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    SD="${FIX}/never-made"
    run_tool list
    local list_rc="${RC}" list_out="${OUT}"
    run_tool verify
    local verify_rc="${RC}"
    if [[ "${list_rc}" == 0 && "${list_out}" == "alpha 1.0.0 missing" && "${verify_rc}" == 1 && ! -e "${SD}" ]]; then
        test_pass "T10 list and verify on a missing directory: list prints missing, nothing created"
    else
        test_fail "T10 read-only commands" "list=${list_rc} out=${list_out} verify=${verify_rc} created=$([[ -e ${SD} ]] && print yes || print no)"
    fi
}

t11() {
    test_start "T11 a security directory inside the repository: install refuses with rc 2, [SECURITY-DIR] refused, nothing created"
    fresh t11 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    SD="${REPO}/.scratch/t11-security-dir-refused"
    run_tool install
    if [[ "${RC}" == 2 ]] && has_line '\[SECURITY-DIR\] refused' && [[ ! -e "${SD}" ]]; then
        test_pass "T11 directory inside the repository: rc 2, refused, nothing created"
    else
        test_fail "T11 directory inside the repository" "rc=${RC} out=${OUT//$'\n'/ | } created=$([[ -e ${SD} ]] && print yes || print no)"
    fi
}

# ---------------------------------------------------------------------------
# T12 - T15: one tool at a time, failures isolated, unrelated files untouched, output independent of the locale
# ---------------------------------------------------------------------------

t12() {
    test_start "T12 install with one name, from two pinned tools, installs only that tool"
    fresh t12 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    mk_tgz beta 1.0.0 "${FIX}/beta.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    sha_of "${FIX}/beta.tar.gz" || return 1
    pin beta 1.0.0 "file://${FIX}/beta.tar.gz" "${REPLY}" beta || return 1
    run_tool install alpha
    if [[ "${RC}" == 0 && "${OUT}" == "installed alpha 1.0.0" && -e "${SD}/tools/pinned/alpha" && ! -e "${SD}/tools/pinned/beta" ]]; then
        test_pass "T12 one name: only alpha installed, rc 0"
    else
        test_fail "T12 one name" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t13() {
    test_start "T13 one tool's address does not exist: that tool FAILED, the other installs, rc 1, the output ends with the count"
    fresh t13 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    pin gamma 1.0.0 "file://${FIX}/no-such.tar.gz" "${ZERO64}" gamma || return 1
    run_tool install
    local -a lines=( ${(f)OUT} )
    if [[ "${RC}" == 1 ]] && has_line '^installed alpha 1\.0\.0$' && has_line '^FAILED[[:space:]]+gamma' \
        && [[ "${lines[-1]}" == "1 tool(s) not installed" ]] && [[ -e "${SD}/tools/pinned/alpha" ]] && nothing_installed gamma; then
        test_pass "T13 one failing address: alpha installed, gamma FAILED, rc 1, last line counts 1 tool"
    else
        test_fail "T13 one failing address" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t14() {
    test_start "T14 an unrelated file at tools/bin/trivy is untouched by install (same content and mtime)"
    fresh t14 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${SD}/tools/bin" || return 1
    print -r -- 'UNRELATED' >| "${SD}/tools/bin/trivy" || return 1
    touch -d '2001-02-03 04:05:06 UTC' -- "${SD}/tools/bin/trivy" || return 1
    local before="$(stat -c '%Y %s' -- "${SD}/tools/bin/trivy")"
    run_tool install
    local after="$(stat -c '%Y %s' -- "${SD}/tools/bin/trivy")"
    if [[ "${RC}" == 0 && "$(<"${SD}/tools/bin/trivy")" == UNRELATED && "${before}" == "${after}" && -e "${SD}/tools/pinned/alpha/1.0.0/alpha" ]]; then
        test_pass "T14 unrelated tools/bin/trivy: same content and mtime after install"
    else
        test_fail "T14 unrelated file" "rc=${RC} before=${before} after=${after}"
    fi
}

t15_pins() {  # t15_pins: alpha pinned correctly, gamma pinned to a file with a different sha256 (REFUSED)
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    print -r -- 'fixed content for the refused case' >| "${FIX}/gamma.bin" || return 1
    pin gamma 1.0.0 "file://${FIX}/gamma.bin" "${ZERO64}" - || return 1
}

t15() {
    test_start "T15 the output is identical in LC_ALL=en_DK.utf8 and LC_ALL=C"
    if ! locale -a 2>/dev/null | grep -qiE '^en_DK\.utf-?8$'; then
        test_skip "T15 locale en_DK.utf8 is not installed here, so the comparison did not run (install en_DK.UTF-8 with the locales package to run it)"
        return 0
    fi
    local -a outs=() rcs=()
    local loc
    for loc in C en_DK.utf8; do
        fresh "t15-${loc//./_}" || return 1
        LOC="${loc}"
        t15_pins || return 1
        run_tool install
        outs+=( "${OUT}" )
        rcs+=( "${RC}" )
    done
    if [[ "${outs[1]}" == "${outs[2]}" && "${rcs[1]}" == 1 && "${rcs[2]}" == 1 && "${outs[1]}" == *REFUSED* ]]; then
        test_pass "T15 locale: the same output and rc 1 under C and en_DK.utf8"
    else
        test_fail "T15 locale independence" "C=${outs[1]//$'\n'/ | } en_DK=${outs[2]//$'\n'/ | } rc=${rcs[*]}"
    fi
}

# ---------------------------------------------------------------------------
# T16 - T17: the real pins file, and the forge-only rule for the security tools
# ---------------------------------------------------------------------------

t16() {
    test_start "T16 the real pins file parses: exactly its tools, all missing, https, 64-hex sha256, no duplicates, the required names pinned"
    fresh t16 || return 1
    PINS="${REAL_PINS}"
    local line
    local -a names=() wbad=() w
    for line in "${(@f)$(<"${REAL_PINS}")}"; do
        [[ "${line}" == \#* || -z "${line//[[:space:]]/}" ]] && continue
        w=( ${=line} )
        if (( ${#w} != 5 )); then
            wbad+=( "fields:${w[1]}" )
            continue
        fi
        names+=( "${w[1]}" )
        [[ "${w[3]}" == https://* ]] || wbad+=( "not-https:${w[1]}" )
        [[ "${w[4]}" =~ '^[0-9a-f]{64}$' ]] || wbad+=( "sha256:${w[1]}" )
    done
    (( ${#names} > 0 )) || wbad+=( "no-pins" )
    local -a uniq_names=( ${(u)names} )
    (( ${#names} == ${#uniq_names} )) || wbad+=( "duplicate-names" )
    local need
    for need in grype osv-scanner syft actionlint scorecard dockle trivy gitleaks hadolint; do
        (( ${names[(Ie)${need}]} )) || wbad+=( "not-pinned:${need}" )
    done
    SD="${FIX}/never-made"
    run_tool list
    local -a got=( ${(f)OUT} ) gnames=()
    local gl gw
    for gl in "${got[@]}"; do
        gw=( ${=gl} )
        gnames+=( "${gw[1]}" )
        [[ "${gw[-1]}" == missing && ${#gw} == 3 ]] || wbad+=( "list-line:${gl}" )
    done
    [[ "${(j: :)${(o)gnames}}" == "${(j: :)${(o)names}}" ]] || wbad+=( "listed-names-differ" )
    if [[ "${RC}" != 0 || -e "${SD}" ]]; then
        wbad+=( "list-rc-or-created:${RC}" )
    fi
    if (( ${#wbad} == 0 )); then
        test_pass "T16 real pins file: ${#names} tools, https, 64-hex sha256, no duplicates, required names present, list rc 0"
    else
        test_fail "T16 real pins file" "${wbad[*]}"
    fi
}

t17() {
    test_start "T17 forge-only: no tracked @armor file mentions the security tools; the check flags a planted @armor file and passes a @forge one"
    fresh t17 || return 1
    local tree="${FIX}/tree" f
    mkdir -p -- "${tree}" || return 1
    print -l -- '# @armor planted' 'second line' 'third line' 'the pins live in tools.pins' > "${tree}/planted.md" || return 1
    print -l -- '# @forge' 'second line' 'third line' 'vde-security-tools is forge-only' > "${tree}/forge.md" || return 1
    print -l -- '# @armor clean' 'second line' 'third line' 'nothing here' > "${tree}/clean.md" || return 1
    local self="$(armor_mentions "${tree}/planted.md" "${tree}/forge.md" "${tree}/clean.md")"
    local -a tracked=( ${(f)"$(git -C "${REPO}" ls-files)"} ) full=()
    for f in "${tracked[@]}"; do
        full+=( "${REPO}/${f}" )
    done
    local real="$(armor_mentions "${full[@]}")"
    if [[ "${self}" == "${tree}/planted.md" ]] && (( ${#tracked} > 0 )) && [[ -z "${real}" ]]; then
        test_pass "T17 forge-only: ${#tracked} tracked files scanned, no @armor file names the security tools; self-check flags the planted file"
    else
        test_fail "T17 forge-only" "self=${self:-none} tracked=${#tracked} leaks=${real//$'\n'/ }"
    fi
}

# ---------------------------------------------------------------------------
# T18 - T19: a version of . or .. is a bad pin, and a real directory at the launcher path makes the tool FAILED
# ---------------------------------------------------------------------------

typeset -g T18BAD=''

t18_one() {  # t18_one VERSION LABEL: a pin with VERSION; records in T18BAD unless rc is 2, the bad version message shows and no security directory exists
    local v="$1" label="$2"
    fresh "t18-${label}" || return 1
    print -r -- "alpha ${v} https://example.invalid/a.tgz ${ZERO64} alpha" >| "${PINS}" || return 1
    run_tool install
    if [[ "${RC}" == 2 ]] && has_line 'bad version for alpha' && [[ ! -e "${SD}" ]]; then
        return 0
    fi
    T18BAD+=" ${label}(rc=${RC})"
    return 0
}

t18() {
    test_start "T18 a pin whose version is . or .. : rc 2, a bad version message, nothing downloaded and no security directory created"
    T18BAD=''
    t18_one . dot || return 1
    t18_one .. dotdot || return 1
    if [[ -z "${T18BAD}" ]]; then
        test_pass "T18 bad version . and ..: rc 2, bad version message, no security directory"
    else
        test_fail "T18 bad version" "rc 2 or the message missing, or a directory created, for:${T18BAD}"
    fi
}

t19() {
    test_start "T19 a real directory at the launcher path tools/pinned/bin/alpha: FAILED ... is not a link, rc 1, the directory untouched, list says missing"
    fresh t19 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${SD}/tools/pinned/bin/alpha" || return 1
    print -r -- 'KEEP' >| "${SD}/tools/pinned/bin/alpha/keep.txt" || return 1
    run_tool install
    local install_rc="${RC}" install_out="${OUT}" failed_ok=0 untouched=0
    has_line '^FAILED[[:space:]]+alpha 1\.0\.0: .* is not a link$' && failed_ok=1
    [[ -d "${SD}/tools/pinned/bin/alpha" && "$(<"${SD}/tools/pinned/bin/alpha/keep.txt")" == KEEP && ! -e "${SD}/tools/pinned/alpha" ]] && untouched=1
    run_tool list
    local list_rc="${RC}" list_out="${OUT}"
    if [[ "${install_rc}" == 1 ]] && (( failed_ok )) && (( untouched )) && [[ "${list_rc}" == 0 && "${list_out}" == "alpha 1.0.0 missing" ]]; then
        test_pass "T19 real directory at the launcher path: rc 1, FAILED is not a link, directory untouched, list says missing"
    else
        test_fail "T19 real directory at the launcher path" "install=${install_rc} out=${install_out//$'\n'/ | } failed_ok=${failed_ok} untouched=${untouched} list=${list_rc} list_out=${list_out//$'\n'/ | }"
    fi
}

# ---------------------------------------------------------------------------
# T20 - T27: symlinks where directories belong, relative directory, repaired and failed reinstalls, permissions,
# a directory at the program path, bad members, and a lock held by another run
# ---------------------------------------------------------------------------

typeset -g T20BAD=''

t20_case() {  # t20_case LABEL REL: makes tools/REL (tools/pinned or tools/pinned/alpha) a symlink to an empty directory of the fixture and runs install; records in T20BAD unless refused with nothing written through the link
    local label="$1" rel="$2"
    fresh "t20-${label}" || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${FIX}/victim" "${SD}/tools" || return 1
    if [[ "${rel}" != pinned ]]; then
        mkdir -p -- "${SD}/tools/pinned" || return 1
    fi
    ln -s -- "${FIX}/victim" "${SD}/tools/${rel}" || return 1
    run_tool install
    local victim_empty=0
    [[ -z "$(ls -A -- "${FIX}/victim")" ]] && victim_empty=1
    if (( victim_empty )) && has_line 'symlink' && { [[ "${RC}" == 2 ]] || { [[ "${RC}" == 1 ]] && has_line '^FAILED'; }; }; then
        return 0
    fi
    T20BAD+=" ${label}(rc=${RC} victim_empty=${victim_empty})"
    return 0
}

t20() {
    test_start "T20 a symlink where a directory belongs (tools/pinned, or tools/pinned/alpha) pointing at a scratch directory: install refuses, nothing is written through the link"
    T20BAD=''
    t20_case pinned pinned || return 1
    t20_case alpha pinned/alpha || return 1
    if [[ -z "${T20BAD}" ]]; then
        test_pass "T20 symlinks in the tools path: install refused (rc 2 or FAILED rc 1, a symlink named), the scratch target stays empty"
    else
        test_fail "T20 symlink in the tools path" "not refused, or something written through the link, for:${T20BAD}"
    fi
}

t21() {
    test_start "T21 list and verify with VDE_SECURITY_DIR set to a relative path: rc 2 (the helper refuses), no output claiming installed"
    fresh t21 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${FIX}/rel-sd" || return 1
    local cmd
    local -a rcs=() outs=()
    for cmd in list verify; do
        # run from the fixture, so the relative path exists there and the helper is reached (run_tool cds to the repository)
        OUT="$( cd -- "${FIX}" && env -i HOME="${FIX}/home" PATH="${PATH}" VDE_SECURITY_DIR=rel-sd VDE_SECURITY_TOOLS_TEST_FILE_URLS=1 LC_ALL=C zsh "${SCRIPT}" --pins "${PINS}" "${cmd}" 2>&1 )"
        RC=$?
        rcs+=( "${RC}" )
        outs+=( "${OUT}" )
    done
    if [[ "${rcs[1]}" == 2 && "${rcs[2]}" == 2 ]] && [[ "${outs[1]}" == *'[SECURITY-DIR] refused'* && "${outs[2]}" == *'[SECURITY-DIR] refused'* ]] \
        && ! print -r -- "${outs[1]}"$'\n'"${outs[2]}" | grep -q 'installed'; then
        test_pass "T21 relative VDE_SECURITY_DIR: list and verify rc 2, SECURITY-DIR refused, no installed claim"
    else
        test_fail "T21 relative security directory" "list=${rcs[1]} verify=${rcs[2]} out=${outs[1]//$'\n'/ | } | ${outs[2]//$'\n'/ | }"
    fi
}

t22() {
    test_start "T22 launcher retargeted to /nonexistent: verify prints FAIL and rc 1, list says missing, a second install repairs it (rc 0, verify rc 0)"
    fresh t22 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    local link="${SD}/tools/pinned/bin/alpha"
    rm -f -- "${link}" || return 1
    ln -s -- /nonexistent "${link}" || return 1
    run_tool verify
    local verify_rc="${RC}" verify_fail=0
    has_line '^FAIL[[:space:]]+alpha 1\.0\.0: ' && verify_fail=1
    run_tool list
    local list_rc="${RC}" list_out="${OUT}"
    run_tool install
    local repair_rc="${RC}" repair_out="${OUT}"
    run_tool verify
    local final_rc="${RC}"
    local target="$(readlink -- "${link}")"
    if [[ "${verify_rc}" == 1 ]] && (( verify_fail )) && [[ "${list_rc}" == 0 && "${list_out}" == "alpha 1.0.0 missing" ]] \
        && [[ "${repair_rc}" == 0 && "${repair_out}" == "installed alpha 1.0.0" && "${final_rc}" == 0 && "${target}" == ../alpha/1.0.0/alpha ]]; then
        test_pass "T22 retargeted launcher: verify FAIL rc 1, list missing, reinstall repairs the link, verify rc 0"
    else
        test_fail "T22 retargeted launcher" "verify=${verify_rc} list=${list_rc} ${list_out} repair=${repair_rc} final=${final_rc} target=${target} out=${repair_out//$'\n'/ | }"
    fi
}

t23() {
    test_start "T23 a failed reinstall keeps the old install: corrupted program, download from a missing file (FAILED download, rc 1), old directory and link stay"
    fresh t23 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    local dest="${SD}/tools/pinned/alpha/1.0.0" link="${SD}/tools/pinned/bin/alpha"
    print -n -- 'x' >> "${dest}/alpha" || return 1
    : >| "${PINS}" || return 1
    pin alpha 1.0.0 "file://${FIX}/no-such.tar.gz" "${ZERO64}" alpha || return 1
    run_tool install
    local re_rc="${RC}" re_failed=0
    has_line '^FAILED[[:space:]]+alpha 1\.0\.0: the download failed$' && re_failed=1
    if [[ "${re_rc}" == 1 ]] && (( re_failed )) && [[ -d "${dest}" && -f "${dest}/INSTALLED" && -f "${dest}/alpha" && "$(readlink -- "${link}")" == ../alpha/1.0.0/alpha && -x "${link}" ]]; then
        test_pass "T23 failed reinstall: FAILED download rc 1, the old version directory, its record and the link are kept"
    else
        test_fail "T23 failed reinstall" "rc=${re_rc} out=${OUT//$'\n'/ | } link=$(readlink -- "${link}" 2>/dev/null)"
    fi
}

t24() {
    test_start "T24 a directory where the program belongs (tools/pinned/alpha/1.0.0/alpha): install swaps the old directory away, rc 0, verify rc 0, the program is a regular file"
    fresh t24 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    local prog="${SD}/tools/pinned/alpha/1.0.0/alpha"
    mkdir -p -- "${prog}" || return 1
    run_tool install
    local in_rc="${RC}" in_ok=0
    has_line '^installed alpha 1\.0\.0$' && in_ok=1
    run_tool verify
    local v_rc="${RC}"
    if [[ "${in_rc}" == 0 ]] && (( in_ok )) && [[ "${v_rc}" == 0 && -f "${prog}" && ! -L "${prog}" ]]; then
        test_pass "T24 directory at the program path: installed rc 0, verify rc 0, the program is a regular file"
    else
        test_fail "T24 directory at the program path" "install=${in_rc} verify=${v_rc} out=${OUT//$'\n'/ | } regular=$([[ -f ${prog} && ! -L ${prog} ]] && print yes || print no)"
    fi
}

t25() {
    test_start "T25 the installed program lost its execute bit: verify prints FAIL ... not executable, rc 1"
    fresh t25 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    chmod 0644 -- "${SD}/tools/pinned/alpha/1.0.0/alpha" || return 1
    run_tool verify
    if [[ "${RC}" == 1 ]] && has_line '^FAIL[[:space:]]+alpha 1\.0\.0: the installed program is not executable$'; then
        test_pass "T25 non-executable program: verify FAIL not executable, rc 1"
    else
        test_fail "T25 non-executable program" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

typeset -g T26BAD=''

t26_one() {  # t26_one MEMBER: a pin whose member is MEMBER; records in T26BAD unless rc is 2, the bad member message shows and no security directory exists
    local m="$1"
    fresh "t26-${m//./dot}" || return 1
    print -r -- "alpha 1.0.0 https://example.invalid/a.tgz ${ZERO64} ${m}" >| "${PINS}" || return 1
    run_tool install
    if [[ "${RC}" == 2 ]] && has_line 'bad member for alpha' && [[ ! -e "${SD}" ]]; then
        return 0
    fi
    T26BAD+=" ${m}(rc=${RC})"
    return 0
}

t26() {
    test_start "T26 a pin whose member is . or .. : rc 2, a bad member message, no security directory created"
    T26BAD=''
    t26_one . || return 1
    t26_one .. || return 1
    if [[ -z "${T26BAD}" ]]; then
        test_pass "T26 bad member . and ..: rc 2, bad member message, no security directory"
    else
        test_fail "T26 bad member" "rc 2 or the message missing, or a directory created, for:${T26BAD}"
    fi
}

t27() {
    test_start "T27 another install holds tools/pinned/.lock: install refuses with rc 1 'another install is running', nothing downloaded or installed, the lock is left in place"
    fresh t27 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${SD}/tools/pinned/.lock" || return 1
    run_tool install
    local lock_rc="${RC}" lock_msg=0 nothing=0 lock_kept=0
    has_line 'another install is running' && lock_msg=1
    local -a tmps=( "${SD}/tools/pinned"/.tmp.*(N) )
    [[ ! -e "${SD}/tools/pinned/alpha" && ${#tmps} == 0 ]] && nothing=1
    [[ -d "${SD}/tools/pinned/.lock" ]] && lock_kept=1
    if [[ "${lock_rc}" == 1 ]] && (( lock_msg )) && (( nothing )) && (( lock_kept )); then
        test_pass "T27 lock held by another run: rc 1, another install is running, nothing installed, lock kept"
    else
        test_fail "T27 lock held by another run" "rc=${lock_rc} out=${OUT//$'\n'/ | } msg=${lock_msg} nothing=${nothing} lock_kept=${lock_kept}"
    fi
}

t28() {
    test_start "T28 a reinstall whose link fails rolls the old install back: rc 1 FAILED link, the old version directory is back with its program unchanged, the record kept, no temporary directory or lock left"
    if (( EUID == 0 )); then
        test_skip "T28 running as root: chmod 0500 is not enforced for root, so the link cannot be made to fail here (run as a normal user to run it)"
        return 0
    fi
    fresh t28 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    local dest="${SD}/tools/pinned/alpha/1.0.0" bindir="${SD}/tools/pinned/bin" csha='' now=''
    # corrupt the installed program so that the pin no longer matches and a reinstall is needed
    print -n -r -- 'x' >> "${dest}/alpha" || return 1
    sha_of "${dest}/alpha" || return 1
    csha="${REPLY}"
    chmod 0500 -- "${bindir}" || return 1
    run_tool install
    local link_rc="${RC}" msg=0 back=0 clean=0
    has_line 'FAILED[[:space:]]+alpha 1\.0\.0: cannot link the program' && msg=1
    chmod 0700 -- "${bindir}"
    [[ -f "${dest}/alpha" ]] && sha_of "${dest}/alpha" && now="${REPLY}"
    [[ -f "${dest}/INSTALLED" && "${now}" == "${csha}" ]] && back=1
    local -a tmps=( "${SD}/tools/pinned"/.tmp.*(N) )
    [[ ${#tmps} == 0 && ! -e "${SD}/tools/pinned/.lock" ]] && clean=1
    if [[ "${link_rc}" == 1 ]] && (( msg && back && clean )); then
        test_pass "T28 failed reinstall link: rc 1, FAILED link line, old install rolled back unchanged, no temporary directory or lock"
    else
        test_fail "T28 rollback after a failed link" "rc=${link_rc} out=${OUT//$'\n'/ | } msg=${msg} back=${back} now=${now} want=${csha} clean=${clean}"
    fi
}

t29() {
    test_start "T29 a first install whose link fails leaves nothing: no version directory, no temporary directory, no lock"
    if (( EUID == 0 )); then
        test_skip "T29 running as root: chmod 0500 is not enforced for root, so the link cannot be made to fail here (run as a normal user to run it)"
        return 0
    fi
    fresh t29 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    mkdir -p -- "${SD}/tools/pinned/bin" || return 1
    chmod 0500 -- "${SD}/tools/pinned/bin" || return 1
    run_tool install
    local link_rc="${RC}" msg=0 gone=0 clean=0
    has_line 'FAILED[[:space:]]+alpha 1\.0\.0: cannot link the program' && msg=1
    chmod 0700 -- "${SD}/tools/pinned/bin"
    [[ ! -e "${SD}/tools/pinned/alpha/1.0.0" ]] && gone=1
    nothing_installed alpha && clean=1
    if [[ "${link_rc}" == 1 ]] && (( msg && gone && clean )); then
        test_pass "T29 failed first link: rc 1, FAILED link line, nothing installed, no temporary directory or lock"
    else
        test_fail "T29 failed first install" "rc=${link_rc} out=${OUT//$'\n'/ | } msg=${msg} gone=${gone} clean=${clean}"
    fi
}

t30() {
    test_start "T30 verify rejects a symlinked INSTALLED record: rc 1 and a FAIL line for alpha"
    fresh t30 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    local man="${SD}/tools/pinned/alpha/1.0.0/INSTALLED"
    cp -- "${man}" "${FIX}/INSTALLED.copy" || return 1
    rm -f -- "${man}" || return 1
    ln -s -- "${FIX}/INSTALLED.copy" "${man}" || return 1
    run_tool verify
    if [[ "${RC}" == 1 ]] && has_line '^FAIL[[:space:]]+alpha 1\.0\.0: not installed'; then
        test_pass "T30 symlinked INSTALLED record: rc 1 and FAIL line for alpha"
    else
        test_fail "T30 symlinked INSTALLED record" "rc=${RC} out=${OUT//$'\n'/ | }"
    fi
}

t31() {
    test_start "T31 a TERM during the link step rolls the old install back: rc 143, the old version directory and its record are unchanged, the launcher link still leads to the old version, no temporary directory or lock left"
    fresh t31 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    run_tool install
    [[ "${RC}" == 0 ]] || return 1
    local dest="${SD}/tools/pinned/alpha/1.0.0" link="${SD}/tools/pinned/bin/alpha" shimdir="${FIX}/shim"
    local csha='' now='' old_path="${PATH}" old_rec='' inst_before='' inst_now=''
    # corrupt the installed program so that the pin no longer matches and a reinstall is needed
    print -n -r -- 'x' >> "${dest}/alpha" || return 1
    sha_of "${dest}/alpha" || return 1
    csha="${REPLY}"
    [[ -f "${dest}/INSTALLED" ]] || return 1
    inst_before="$(<"${dest}/INSTALLED")" || return 1
    old_rec="$(grep -E -- '^binary_sha256 ' "${dest}/INSTALLED")" || return 1
    # a shim `ln` on the front of PATH: it sends TERM to the installer (its parent) while the link is being made
    mkdir -p -- "${shimdir}" || return 1
    print -l -- '#!/usr/bin/env zsh' 'typeset _ZSH_PURE=${(%):-%x}' 'kill -TERM $PPID' 'zmodload zsh/zselect' 'zselect -t 30' 'exit 1' >| "${shimdir}/ln" || return 1
    chmod 0700 -- "${shimdir}/ln" || return 1
    PATH="${shimdir}:${old_path}"
    run_tool install
    PATH="${old_path}"
    local term_rc="${RC}" back=0 inst_ok=0 link_ok=0 clean=0
    [[ -f "${dest}/alpha" ]] && sha_of "${dest}/alpha" && now="${REPLY}"
    [[ -d "${dest}" && -f "${dest}/INSTALLED" && "${now}" == "${csha}" ]] && back=1
    inst_now="$(<"${dest}/INSTALLED")" 2>/dev/null
    [[ "${inst_now}" == "${inst_before}" && "$(grep -E -- '^binary_sha256 ' "${dest}/INSTALLED" 2>/dev/null)" == "${old_rec}" ]] && inst_ok=1
    [[ -L "${link}" && "$(readlink -- "${link}")" == ../alpha/1.0.0/alpha && -x "${link}" ]] && link_ok=1
    local -a tmps=( "${SD}/tools/pinned"/.tmp.*(N) )
    [[ ${#tmps} == 0 && ! -e "${SD}/tools/pinned/.lock" ]] && clean=1
    if [[ "${term_rc}" == 143 ]] && (( back && inst_ok && link_ok && clean )); then
        test_pass "T31 TERM during the link step: rc 143, old install back unchanged, record unchanged, link still leads to 1.0.0, no temporary directory or lock"
    else
        test_fail "T31 TERM during the link step" "rc=${term_rc} out=${OUT//$'\n'/ | } back=${back} now=${now} want=${csha} inst_ok=${inst_ok} link_ok=${link_ok} clean=${clean}"
    fi
}

t32() {
    test_start "T32 a TERM while the lock is refused leaves the other run's lock in place: rc 143, the lock directory still exists, nothing installed, no temporary directory"
    fresh t32 || return 1
    mk_tgz alpha 1.0.0 "${FIX}/alpha.tar.gz" || return 1
    sha_of "${FIX}/alpha.tar.gz" || return 1
    pin alpha 1.0.0 "file://${FIX}/alpha.tar.gz" "${REPLY}" alpha || return 1
    # another run owns the lock: it is a directory that this run's mkdir cannot create
    mkdir -p -- "${SD}/tools/pinned/.lock" || return 1
    local shimdir="${FIX}/shim" old_path="${PATH}" real_mkdir=''
    real_mkdir="$(command -v mkdir)" || return 1
    # a shim `mkdir` on the front of PATH: for the lock path it sends TERM to the installer (its parent) and refuses;
    # every other call goes to the real mkdir, found above before PATH was changed
    mkdir -p -- "${shimdir}" || return 1
    print -l -- '#!/usr/bin/env zsh' 'typeset _ZSH_PURE=${(%):-%x}' 'for a in "$@"; do' '    if [[ "$a" == */pinned/.lock ]]; then' '        kill -TERM $PPID' '        zmodload zsh/zselect' '        zselect -t 30' '        exit 1' '    fi' 'done' "exec ${real_mkdir} \"\$@\"" >| "${shimdir}/mkdir" || return 1
    chmod 0700 -- "${shimdir}/mkdir" || return 1
    PATH="${shimdir}:${old_path}"
    run_tool install
    PATH="${old_path}"
    local term_rc="${RC}" lock_ok=0 none_ok=0 clean=0
    local -a tmps=( "${SD}/tools/pinned"/.tmp.*(N) )
    [[ -d "${SD}/tools/pinned/.lock" ]] && lock_ok=1
    [[ -z "$(ls -A -- "${SD}/tools/pinned/alpha" 2>/dev/null)" && ! -e "${SD}/tools/pinned/bin/alpha" && ! -L "${SD}/tools/pinned/bin/alpha" ]] && none_ok=1
    (( ${#tmps} == 0 )) && clean=1
    if [[ "${term_rc}" == 143 ]] && (( lock_ok && none_ok && clean )); then
        test_pass "T32 TERM while the lock is refused: rc 143, other run's lock still in place, nothing installed, no temporary directory"
    else
        test_fail "T32 TERM while the lock is refused" "rc=${term_rc} out=${OUT//$'\n'/ | } lock_ok=${lock_ok} none_ok=${none_ok} clean=${clean}"
    fi
}

# ---------------------------------------------------------------------------
# Run
# ---------------------------------------------------------------------------

runcase "T1" t1
runcase "T2" t2
runcase "T3" t3
runcase "T4" t4
runcase "T5" t5
runcase "T6" t6
runcase "T7" t7
runcase "T8" t8
runcase "T9" t9
runcase "T10" t10
runcase "T11" t11
runcase "T12" t12
runcase "T13" t13
runcase "T14" t14
runcase "T15" t15
runcase "T16" t16
runcase "T17" t17
runcase "T18" t18
runcase "T19" t19
runcase "T20" t20
runcase "T21" t21
runcase "T22" t22
runcase "T23" t23
runcase "T24" t24
runcase "T25" t25
runcase "T26" t26
runcase "T27" t27
runcase "T28" t28
runcase "T29" t29
runcase "T30" t30
runcase "T31" t31
runcase "T32" t32

print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}  Skipped: ${TESTS_SKIPPED}"
(( TESTS_FAILED == 0 )) || exit 1
exit 0
