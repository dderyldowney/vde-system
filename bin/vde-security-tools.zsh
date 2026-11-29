#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-security-tools.zsh - pinned installer for the security tools (Signet #805)
#
# The security scans (docs/governance/security-process.md) need scanners at known versions. This script installs each
# one from a pins file, into the private security directory, and refuses anything that does not match its pin.
#
#   bin/vde-security-tools.zsh [--pins FILE] install [NAME...]
#   bin/vde-security-tools.zsh [--pins FILE] verify  [NAME...]
#   bin/vde-security-tools.zsh [--pins FILE] list
#
# The pins file (default .gemini_security/tools.pins) has one tool per line:
#     NAME VERSION URL SHA256 MEMBER
# NAME is lower case letters, digits and dashes; VERSION letters, digits, dots, dashes and underscores; URL an https
# address; SHA256 the 64 lower case hex digits of the DOWNLOADED FILE; MEMBER the file to take out of a .tar.gz, or a
# single dash when the download is itself the program. Blank lines and lines starting with # are ignored. A tool may
# appear once. A pin that does not have exactly this shape stops the script (exit 2) before anything is downloaded.
#
# install   downloads each tool (all of them, or the named ones) into a temporary directory, compares the SHA-256 of the
#           download with the pin BEFORE anything is unpacked, extracts only the named member, and moves it to
#           <security dir>/tools/pinned/<name>/<version>/<name>, with the link <security dir>/tools/pinned/bin/<name>.
#           A mismatch, a download error or an unexpected archive prints one line, installs nothing for that tool, removes
#           the temporary directory and makes the exit status 1; the other tools are still tried. A tool that is already
#           installed and still matches its pin is left alone. Nothing outside tools/pinned is ever changed or removed.
# verify    checks the installed tools against the pins and against the record written at install time (a program that
#           was changed afterwards is reported). Exit 1 when anything is missing or differs.
# list      one line per pin: name, version, installed or missing.
#
# The directory is the one of lib/vde-security-dir (VDE_SECURITY_DIR, default ~/.vde-security): outside the repository,
# mode 0700. Tools and their results are never put inside the repository. A download may use only https (a test can
# allow file:// with VDE_SECURITY_TOOLS_TEST_FILE_URLS=1; it is not for normal use).
#
#   exit 0  done   exit 1  a download, pin or installed program did not check out   exit 2  usage error or a bad pins file
#===============================================================================

export LC_ALL=C LC_NUMERIC=C
# Everything this script creates is private to the user, whatever the caller's umask.
umask 077

typeset -r VDE_TOOLS_ROOT="${${(%):-%x}:A:h:h}"
typeset VDE_ROOT_DIR="${VDE_TOOLS_ROOT}"
source "${VDE_TOOLS_ROOT}/lib/vde-security-dir" || { print -u2 -r -- "vde-security-tools: cannot load lib/vde-security-dir"; exit 2; }

typeset -a P_NAME=() P_VER=() P_URL=() P_SHA=() P_MEMBER=()

_tools_usage() {
    print -u2 -r -- 'usage: vde-security-tools.zsh [--pins FILE] install|verify [NAME...] | list'
}

# _tools_read_pins FILE: fills the P_ arrays. Prints the first problem with its line number and returns 2.
_tools_read_pins() {
    local file="$1" line name ver url sha member extra lineno=0 allow_file="${VDE_SECURITY_TOOLS_TEST_FILE_URLS:-0}"
    [[ -f "${file}" && -r "${file}" ]] || { print -u2 -r -- "vde-security-tools: cannot read the pins file: ${file}"; return 2; }
    P_NAME=(); P_VER=(); P_URL=(); P_SHA=(); P_MEMBER=()
    while IFS= read -r line || [[ -n "${line}" ]]; do
        (( lineno += 1 ))
        [[ "${line}" =~ '^[[:space:]]*(#|$)' ]] && continue
        local -a w=( ${=line} )
        if (( ${#w} != 5 )); then
            print -u2 -r -- "vde-security-tools: ${file}:${lineno}: a pin has exactly 5 fields (name version url sha256 member)"
            return 2
        fi
        name="${w[1]}"; ver="${w[2]}"; url="${w[3]}"; sha="${w[4]}"; member="${w[5]}"
        [[ "${name}" =~ '^[a-z][a-z0-9-]*$' ]] || { print -u2 -r -- "vde-security-tools: ${file}:${lineno}: bad tool name"; return 2; }
        [[ "${ver}" =~ '^[A-Za-z0-9._-]+$' && "${ver}" != . && "${ver}" != .. ]] || { print -u2 -r -- "vde-security-tools: ${file}:${lineno}: bad version for ${name}"; return 2; }
        if [[ "${url}" != https://* ]] && ! { [[ "${allow_file}" == 1 ]] && [[ "${url}" == file:///* ]]; }; then
            print -u2 -r -- "vde-security-tools: ${file}:${lineno}: the address of ${name} must be https"
            return 2
        fi
        [[ "${url}" =~ '^[A-Za-z0-9:/._~%@+=,-]+$' ]] || { print -u2 -r -- "vde-security-tools: ${file}:${lineno}: bad characters in the address of ${name}"; return 2; }
        [[ "${sha}" =~ '^[0-9a-f]{64}$' ]] || { print -u2 -r -- "vde-security-tools: ${file}:${lineno}: the sha256 of ${name} must be 64 lower case hex digits"; return 2; }
        [[ "${member}" == - || "${member}" =~ '^[A-Za-z0-9._-]+$' ]] || { print -u2 -r -- "vde-security-tools: ${file}:${lineno}: bad member for ${name}"; return 2; }
        if (( ${P_NAME[(Ie)${name}]} )); then
            print -u2 -r -- "vde-security-tools: ${file}:${lineno}: ${name} is pinned twice"
            return 2
        fi
        P_NAME+=( "${name}" ); P_VER+=( "${ver}" ); P_URL+=( "${url}" ); P_SHA+=( "${sha}" ); P_MEMBER+=( "${member}" )
    done < "${file}"
    (( ${#P_NAME} )) || { print -u2 -r -- "vde-security-tools: no pins in ${file}"; return 2; }
    return 0
}

# _tools_sha256 FILE: REPLY is the SHA-256 of the file.
_tools_sha256() {
    local out
    out="$(sha256sum -- "$1" 2>/dev/null)" || return 1
    REPLY="${out%% *}"
    [[ "${REPLY}" =~ '^[0-9a-f]{64}$' ]]
}

# _tools_manifest_value FILE KEY: REPLY is the value of "KEY value" in the install record.
_tools_manifest_value() {
    local line
    REPLY=''
    [[ -f "$1" ]] || return 1
    while IFS= read -r line || [[ -n "${line}" ]]; do
        [[ "${line}" == "$2 "* ]] && { REPLY="${line#$2 }"; return 0; }
    done < "$1"
    return 1
}

# _tools_check_installed INDEX: status 0 when tool INDEX is installed and still matches its pin and its install record.
# REASON is set to what is wrong otherwise.
_tools_check_installed() {
    local i="$1" dest man bin
    REASON=''
    dest="${TOOLS_DIR}/pinned/${P_NAME[i]}/${P_VER[i]}"
    man="${dest}/INSTALLED"
    bin="${dest}/${P_NAME[i]}"
    [[ -f "${man}" && -f "${bin}" && ! -L "${bin}" ]] || { REASON='not installed'; return 1; }
    _tools_manifest_value "${man}" archive_sha256 || { REASON='no install record'; return 1; }
    [[ "${REPLY}" == "${P_SHA[i]}" ]] || { REASON='installed from a different archive than the pin'; return 1; }
    local recorded
    _tools_manifest_value "${man}" binary_sha256 || { REASON='no install record'; return 1; }
    recorded="${REPLY}"
    _tools_sha256 "${bin}" || { REASON='cannot hash the installed program'; return 1; }
    [[ "${REPLY}" == "${recorded}" ]] || { REASON='the installed program changed after it was installed'; return 1; }
    [[ -L "${TOOLS_DIR}/pinned/bin/${P_NAME[i]}" ]] || { REASON='the link in pinned/bin is missing'; return 1; }
    return 0
}

# _tools_install_one INDEX: installs one tool; prints one line; status 0 on success (or already installed).
_tools_install_one() {
    local i="$1" name="${P_NAME[i]}" ver="${P_VER[i]}" url="${P_URL[i]}" member="${P_MEMBER[i]}" proto='=https'
    local dest="${TOOLS_DIR}/pinned/${name}/${ver}" tmp archive extracted bsha
    if _tools_check_installed "${i}"; then
        print -r -- "ok       ${name} ${ver} (already installed)"
        return 0
    fi
    [[ "${url}" == file:///* ]] && proto='=file'
    tmp="$(mktemp -d "${TOOLS_DIR}/.tmp.XXXXXX")" || { print -r -- "FAILED   ${name} ${ver}: cannot make a temporary directory"; return 1; }
    archive="${tmp}/download"
    # https only, also across redirects (a release address redirects to a download host): --proto-redir stops a redirect
    # to any other scheme. A test may read file:// addresses; those have no redirects.
    local -a redir=( --proto-redir '=https' )
    [[ "${proto}" == '=file' ]] && redir=()
    if ! curl -fsSL --proto "${proto}" "${redir[@]}" --tlsv1.2 --max-time 900 --max-filesize 600000000 -o "${archive}" -- "${url}" 2>/dev/null; then
        print -r -- "FAILED   ${name} ${ver}: the download failed"
        rm -rf -- "${tmp}"
        return 1
    fi
    if ! _tools_sha256 "${archive}"; then
        print -r -- "FAILED   ${name} ${ver}: cannot hash the download"
        rm -rf -- "${tmp}"
        return 1
    fi
    if [[ "${REPLY}" != "${P_SHA[i]}" ]]; then
        print -r -- "REFUSED  ${name} ${ver}: the download does not match its pinned sha256 (got ${REPLY[1,16]}..., pinned ${P_SHA[i][1,16]}...); nothing installed"
        rm -rf -- "${tmp}"
        return 1
    fi
    if [[ "${member}" == - ]]; then
        extracted="${archive}"
    else
        mkdir -p -- "${tmp}/x" || { rm -rf -- "${tmp}"; return 1; }
        if ! tar -tzf "${archive}" 2>/dev/null | grep -qxF -- "${member}" && ! tar -tzf "${archive}" 2>/dev/null | grep -qxF -- "./${member}"; then
            print -r -- "FAILED   ${name} ${ver}: the archive has no member named ${member}"
            rm -rf -- "${tmp}"
            return 1
        fi
        if ! tar -xzf "${archive}" -C "${tmp}/x" -- "${member}" 2>/dev/null && ! tar -xzf "${archive}" -C "${tmp}/x" -- "./${member}" 2>/dev/null; then
            print -r -- "FAILED   ${name} ${ver}: cannot unpack ${member}"
            rm -rf -- "${tmp}"
            return 1
        fi
        extracted="${tmp}/x/${member}"
    fi
    if [[ ! -f "${extracted}" || -L "${extracted}" ]]; then
        print -r -- "FAILED   ${name} ${ver}: the unpacked ${member} is not a regular file"
        rm -rf -- "${tmp}"
        return 1
    fi
    _tools_sha256 "${extracted}" || { rm -rf -- "${tmp}"; return 1; }
    bsha="${REPLY}"
    mkdir -p -- "${dest}" "${TOOLS_DIR}/pinned/bin" || { rm -rf -- "${tmp}"; return 1; }
    chmod 0755 -- "${extracted}"
    mv -f -- "${extracted}" "${dest}/${name}" || { rm -rf -- "${tmp}"; return 1; }
    if ! print -r -- "archive_sha256 ${P_SHA[i]}"$'\n'"binary_sha256 ${bsha}"$'\n'"url ${url}" >| "${dest}/INSTALLED"; then
        print -r -- "FAILED   ${name} ${ver}: cannot write the install record"
        rm -rf -- "${dest}" "${tmp}"
        return 1
    fi
    if ! ln -sfn -- "../${name}/${ver}/${name}" "${TOOLS_DIR}/pinned/bin/${name}"; then
        print -r -- "FAILED   ${name} ${ver}: cannot link the program into pinned/bin"
        rm -rf -- "${dest}" "${tmp}"
        return 1
    fi
    rm -rf -- "${tmp}"
    print -r -- "installed ${name} ${ver}"
    return 0
}

main() {
    local pins="${VDE_TOOLS_ROOT}/.gemini_security/tools.pins" cmd='' name
    local -a want=() idx=()
    local -i i rc=0 bad=0

    while (( $# )); do
        case "$1" in
            --pins) (( $# >= 2 )) || { _tools_usage; return 2; }; pins="$2"; shift 2 ;;
            -h|--help) print -r -- 'usage: vde-security-tools.zsh [--pins FILE] install|verify [NAME...] | list'; return 0 ;;
            install|verify|list) cmd="$1"; shift; want=( "$@" ); break ;;
            *) _tools_usage; return 2 ;;
        esac
    done
    [[ -n "${cmd}" ]] || { _tools_usage; return 2; }

    _tools_read_pins "${pins}" || return 2
    for name in "${want[@]}"; do
        (( ${P_NAME[(Ie)${name}]} )) || { print -u2 -r -- "vde-security-tools: ${name} is not in the pins file"; return 2; }
    done
    for (( i = 1; i <= ${#P_NAME}; i++ )); do
        if (( ${#want} == 0 )) || (( ${want[(Ie)${P_NAME[i]}]} )); then idx+=( ${i} ); fi
    done

    # Only install creates anything: it makes the private directory (safely, see lib/vde-security-dir) and tools/.
    # verify and list only read, so they never create the directory; a missing one just means nothing is installed.
    local base
    if [[ "${cmd}" == install ]]; then
        base="$(vde_security_dir_ensure "${VDE_ROOT_DIR}")" || return 2
    else
        base="$(vde_security_dir_path)"
    fi
    TOOLS_DIR="${base}/tools"
    if [[ "${cmd}" == install ]]; then
        mkdir -p -- "${TOOLS_DIR}" && chmod 0700 -- "${TOOLS_DIR}" || return 2
    fi

    case "${cmd}" in
        install)
            for i in ${idx}; do
                _tools_install_one "${i}" || (( bad += 1 ))
            done
            (( bad )) && { print -r -- "${bad} tool(s) not installed"; return 1; }
            return 0
            ;;
        verify)
            for i in ${idx}; do
                if _tools_check_installed "${i}"; then
                    print -r -- "ok       ${P_NAME[i]} ${P_VER[i]}"
                else
                    print -r -- "FAIL     ${P_NAME[i]} ${P_VER[i]}: ${REASON}"
                    (( bad += 1 ))
                fi
            done
            (( bad )) && return 1
            return 0
            ;;
        list)
            for i in ${idx}; do
                if _tools_check_installed "${i}"; then
                    print -r -- "${P_NAME[i]} ${P_VER[i]} installed"
                else
                    print -r -- "${P_NAME[i]} ${P_VER[i]} missing"
                fi
            done
            return 0
            ;;
    esac
}

typeset TOOLS_DIR='' REASON=''
main "$@"
exit $?
