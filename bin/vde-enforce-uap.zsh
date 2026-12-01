#!/usr/bin/env zsh
# @forge (Governance Sentinel)
#===============================================================================
# vde-enforce-uap.zsh - Universal Agent Protocol Enforcement (Hardened)
set -e
#
# Enforces the Strict Core Mandates from AGENTS.md:
# 1. Sovereign ZSH Purity (Shebang & Content)
# 2. Forbidden Patterns (No sleep, No bash-isms)
# 3. Structural Integrity (Mandatory Configs)
#===============================================================================
typeset _ZSH_PURE=${(%):-%x}

# Absolute on purpose (:A): a relative root such as "." would make every rule below depend on the caller's directory.
VDE_ROOT_DIR="${0:A:h:h}"

# 0. Technical Integrity Gate (Project 1 Dependency)
# The Forge cannot be lit without the Unyielding Tetrad.
if [[ -f "${VDE_ROOT_DIR}/bin/vde-check-tetrad.zsh" ]]; then
    "${VDE_ROOT_DIR}/bin/vde-check-tetrad.zsh" || exit 1
fi

# Parse flags
quiet=0
if [[ "${1}" == "--quiet" || "${1}" == "-q" ]]; then
    quiet=1
    shift
fi

# Counters for Verdict
errors=0
warnings=0

#===============================================================================
# GHOST ZONE CHECK (Zero-Tolerance)
#===============================================================================

# Rule 3 Enforcement: plans/ Subdirectory Lock (REPORT-ONLY, Signet #643)
# The audit fails (zero tolerance) and names every offending directory, but it
# NEVER deletes anything: an untracked file under an offender has no way back.
# Hidden directories (plans/.<name>/) count: the (D) glob qualifier matches them.
# The rule reads plans/ under the absolute VDE_ROOT_DIR, so it audits the repository the
# enforcer lives in whatever the caller's working directory is.
typeset plans_dir="${VDE_ROOT_DIR}/plans"
if [[ -d "${plans_dir}" ]]; then
    typeset -a ghost_zones=()
    for item in "${plans_dir}"/*(DN/); do
        local sub_name="${item:t}"
        if [[ "${sub_name}" != "scripts" && "${sub_name}" != "archive" ]]; then
            ghost_zones+=("${sub_name}")
        fi
    done
    if (( ${#ghost_zones} > 0 )); then
        for sub_name in "${ghost_zones[@]}"; do
            echo "\033[1;31m[CRITICAL FAILURE]\033[0m Ghost Zone 'plans/${sub_name}/' detected."
            echo "Protocol Violation: Rule 3 (Ghost Zone Prohibition)."
            echo "Nothing was deleted. Move 'plans/${sub_name}/' under plans/archive/ or remove it deliberately, then re-run the audit."
        done
        exit 1
    fi
fi

# Mandatory config files (Mandate 0 & 14 integration; the security policy, rule and process: Signet #736)
MANDATORY_FILES=("AGENTS.md" "GEMINI.md" ".gemini/STATE/MEMORY.md" "SECURITY.md" ".gemini/RULES/security.md" ".gemini/RULES/security-preamble.md" "docs/governance/security-process.md" "docs/security/advisories.md")

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 1. Check for mandatory config files [Mandate 0]
[[ $quiet -eq 0 ]] && echo -e "${GREEN}[UAP-START]${NC} Verifying mandatory configurations..."
for file in "${MANDATORY_FILES[@]}"; do
    # -f and -s: a regular file AND non-empty (an emptied policy file, or a directory put in its place, is as bad as a missing one).
    if [[ ! -f "${VDE_ROOT_DIR}/${file}" || ! -s "${VDE_ROOT_DIR}/${file}" ]]; then
        echo -e "${RED}[UAP-ERROR]${NC} Mandatory file missing or empty: ${file}"
        errors=$((errors + 1))
    fi
done

# 1b. The private security directory (Signet #737): the Forge creates it, never assumes it.
# FORGE ONLY: nothing on the student (@armor) install or upgrade path calls this. The path
# is not printed, so a public CI log never shows where it is.
if [[ ! -f "${VDE_ROOT_DIR}/lib/vde-security-dir" ]]; then
    echo -e "${RED}[UAP-ERROR]${NC} lib/vde-security-dir missing; cannot create the private security directory."
    errors=$((errors + 1))
else
    source "${VDE_ROOT_DIR}/lib/vde-security-dir"
    if ! typeset -f vde_security_dir_ensure >/dev/null; then
        echo -e "${RED}[UAP-ERROR]${NC} lib/vde-security-dir did not define vde_security_dir_ensure; the private security directory cannot be created."
        errors=$((errors + 1))
    elif ! vde_security_dir_ensure "${VDE_ROOT_DIR}" >/dev/null; then
        echo -e "${RED}[UAP-ERROR]${NC} The private security directory is unavailable (see the [SECURITY-DIR] line above); security work needs it."
        errors=$((errors + 1))
    fi
fi

# 2. The Audit Function (Deep Content Inspection)

# audit_is_text FILE: returns 0 for a text file that is not a backup, 1 otherwise (binary, missing, unreadable, or *.bak).
# A file is text when it contains no NUL byte: grep -I treats a file with a NUL byte as binary, and the empty
# pattern matches every line of a text file. This does not depend on libmagic's wording or on the file command.
audit_is_text() {
    local file=$1
    if [[ "$file" == *.bak ]]; then
        return 1
    fi
    if ! LC_ALL=C grep -qI -e '' -- "$file" 2>/dev/null; then
        return 1
    fi
    return 0
}

# audit_has_tag FILE: returns 0 when lines 2-3 carry a valid architectural tag, 1 otherwise.
# Shared by audit_tag_file and the manifest staleness test of section 3c, so the tag pattern lives in one place.
audit_has_tag() {
    local file=$1
    # Support # (Shell/Python/INI), <!-- --> (XML/Markdown), " (JSON), // (JS/C), -- (SQL)
    # ZSH-native pattern matching for tag extraction
    local tag_found=$(sed -n '2,3p' "$file" | grep -E "^[[:space:]]*(#|<!--|//|\"|--|;)[[:space:]]*@(armor|forge|shared-law).*")
    [[ -n "${tag_found}" ]]
}

# audit_tag_file FILE: Mandate 24 ownership-tag check (Line 2 or 3); called by audit_file_content and the tag coverage sweep.
# Idempotent per file: a file reached by the recursive walk and again by section 3c is reported once.
typeset -A audit_tag_seen=()
audit_tag_file() {
    local file=$1
    if [[ -n "${audit_tag_seen[$file]-}" ]]; then
        return
    fi
    audit_tag_seen[$file]=1
    # Architectural tags can NEVER be on the first line.
    if head -n 1 "$file" | grep -qE "@armor|@forge|@shared-law"; then
        echo -e "${RED}[UAP-ERROR]${NC} Architectural tag found on line 1 of ${file#${VDE_ROOT_DIR}/}. Move to line 2 or 3."
        errors=$((errors + 1))
    fi

    if ! audit_has_tag "$file"; then
        echo -e "${RED}[UAP-ERROR]${NC} Missing or invalid architectural tag in lines 2-3 of ${file#${VDE_ROOT_DIR}/}."
        echo "Expected Pattern: @armor|@forge|@shared-law (Functional Effect)"
        errors=$((errors + 1))
    fi
}

audit_file_content() {
    local file=$1
    local first_line

    if ! audit_is_text "$file"; then
        return
    fi

    audit_tag_file "$file"

    # Only audit ZSH logic for scripts (skip data and documentation)
    if [[ "$file" == *.zsh || ( "$file" != *.* && $(file "$file" 2>/dev/null) == *"shell script"* ) ]]; then
        # Mandate 1: Sovereign Shebang Check (ZSH ONLY)
        read -r first_line < "$file"
        if [[ "${first_line}" != "#!/usr/bin/env zsh" && "${first_line}" != "#!/bin/zsh" ]]; then
            echo -e "${RED}[UAP-ERROR]${NC} Non-canonical ZSH shebang in ${file#${VDE_ROOT_DIR}/}. Expected #!/usr/bin/env zsh"
            errors=$((errors + 1))
        fi

        # Forbidden Pattern: Sleep Calls [CRITICAL FORBIDDEN PATTERNS]
        if grep -qE "\bsleep [0-9]+" "$file"; then
            echo -e "${RED}[UAP-ERROR]${NC} Forbidden 'sleep' found in ${file#${VDE_ROOT_DIR}/}. Use polling."
            errors=$((errors + 1))
        fi

        # Bash-ism: Single Brackets [CRITICAL FORBIDDEN PATTERNS]
        if grep -q " \[ " "$file" && ! grep -q " \[\[ " "$file"; then
             echo -e "${YELLOW}[UAP-WARN]${NC} Potential Bash-style '[' in ${file#${VDE_ROOT_DIR}/}. Use ZSH '[[ ]]'"
             warnings=$((warnings + 1))
        fi

        # Mandate 1: 0-indexed Arrays (Shibboleth) - ZSH ONLY
        if grep -q "\[0\]" "$file"; then
            echo -e "${RED}[UAP-ERROR]${NC} 0-indexed array found in ${file#${VDE_ROOT_DIR}/}. ZSH is 1-indexed."
            errors=$((errors + 1))
        fi

        # Mandate 1: "Fake ZSH" Detection (Checks for lack of expansion flags)
        if [[ $(wc -l < "$file") -gt 30 ]] && ! grep -q "\${(" "$file"; then
            echo -e "${YELLOW}[UAP-WARN]${NC} ${file#${VDE_ROOT_DIR}/} lacks ZSH parameter flags. Verify ZSH-native logic."
            warnings=$((warnings + 1))
        fi
    elif [[ "$file" == *.py ]]; then
        # Python Shebang Check
        read -r first_line < "$file"
        if [[ "${first_line}" != "#!/usr/bin/env python3" ]]; then
            echo -e "${RED}[UAP-ERROR]${NC} Non-canonical Python shebang in ${file#${VDE_ROOT_DIR}/}. Expected #!/usr/bin/env python3"
            errors=$((errors + 1))
        fi
        
        # Forbidden Pattern: Sleep Calls in Python (still applies to governance logic)
        if grep -qE "time\.sleep\(" "$file"; then
            echo -e "${RED}[UAP-ERROR]${NC} Forbidden 'sleep' found in Python script ${file#${VDE_ROOT_DIR}/}. Use polling."
            errors=$((errors + 1))
        fi
    fi
}

# 3. Directory Traversal Logic
check_dir() {
    local dir=$1
    if [[ ! -d "$dir" ]]; then return; fi
    
    # Skip archive directory
    if [[ "${dir}" == *"bin/archive" ]]; then
        return
    fi

    [[ $quiet -eq 0 ]] && echo -e "${GREEN}[UAP-CHECK]${NC} Auditing directory: ${dir#${VDE_ROOT_DIR}/}"
    # Use recursive glob (**) to audit all files in subdirectories
    for file in "${dir}"/**/*(N.); do
        # Skip files in archive subdirectories
        if [[ "$file" == *"bin/archive/"* ]]; then
            continue
        fi

        # Audit all files in these directories
        if [[ -f "$file" ]]; then
            audit_file_content "$file"
        fi
    done
}

# Run Audits on core directories
check_dir "${VDE_ROOT_DIR}/bin"
check_dir "${VDE_ROOT_DIR}/lib"
check_dir "${VDE_ROOT_DIR}/.gemini"
check_dir "${VDE_ROOT_DIR}/env-files"
check_dir "${VDE_ROOT_DIR}/scripts"
check_dir "${VDE_ROOT_DIR}/data"
check_dir "${VDE_ROOT_DIR}/docs"
check_dir "${VDE_ROOT_DIR}/templates"
check_dir "${VDE_ROOT_DIR}/tests"
check_dir "${VDE_ROOT_DIR}/githooks"
check_dir "${VDE_ROOT_DIR}/.github"
check_dir "${VDE_ROOT_DIR}/.gemini_security"

# Prints one shibboleth error line; `print -r` keeps backslashes in file names raw.
shib_error() { printf '%b' "${RED}[UAP-ERROR]${NC} "; print -r -- "$*"; }

# 3b. Shibboleth sweep (Mandate C, Signet #626): every tracked zsh file must carry the literal line; shrink-only baseline.
if [[ ! -f "${VDE_ROOT_DIR}/lib/vde-shibboleth" ]]; then
    echo -e "${RED}[UAP-ERROR]${NC} lib/vde-shibboleth missing; cannot enforce the shibboleth (Mandate C)."
    errors=$((errors + 1))
else
    source "${VDE_ROOT_DIR}/lib/vde-shibboleth"
    if ! typeset -f vde_shib_sweep >/dev/null || ! typeset -f vde_shib_sweep_snapshot >/dev/null || ! typeset -f vde_shib_baseline_growth >/dev/null || ! typeset -f vde_shib_ensure_base_ref >/dev/null; then
        echo -e "${RED}[UAP-ERROR]${NC} lib/vde-shibboleth did not define its functions; the shibboleth cannot be enforced (Mandate C)."
        errors=$((errors + 1))
    else
    # `|| shib_rc=$?`: this script runs under `set -e`, and a bare assignment from a
    # failing command substitution would end the audit silently with no report.
    typeset -A shib_missing_set=()
    shib_rc=0
    shib_out="$(vde_shib_sweep "${VDE_ROOT_DIR}")" || shib_rc=$?
    if [[ $shib_rc -ne 0 ]]; then
        while IFS= read -r shib_line; do
            [[ -z "${shib_line}" ]] && continue
            case "${shib_line}" in
                MISSING\ *)
                    shib_rel="${shib_line#MISSING }"
                    shib_error "Shibboleth MISSING in ${shib_rel}: add '${VDE_SHIBBOLETH_LITERAL}' as its own line within the first 20 lines (Mandate C)."
                    shib_missing_set[${shib_rel}]=1
                    ;;
                UNREADABLE\ *)
                    shib_rel="${shib_line#UNREADABLE }"
                    shib_error "Shibboleth UNREADABLE ${shib_rel}: the file cannot be read, so the shibboleth cannot be verified (fix its permissions)."
                    ;;
                STALE\ *)
                    # Contract: `STALE <rel> :: <reason>`; split on the first ` :: ` (rel may contain spaces).
                    shib_rest="${shib_line#STALE }"
                    if [[ "${shib_rest}" == *" :: "* ]]; then
                        shib_rel="${shib_rest%% :: *}"
                        shib_reason="${shib_rest#* :: }"
                    else
                        shib_rel="${shib_rest}"
                        shib_reason="unspecified"
                    fi
                    shib_error "Shibboleth baseline entry ${shib_rel} is stale (${shib_reason}); remove it from docs/governance/shibboleth-baseline.txt."
                    ;;
                *)
                    shib_error "${shib_line}"
                    ;;
            esac
            errors=$((errors + 1))
        done <<< "${shib_out}"
    fi
    # Signet #645: the sweep above judges the WORKING copy, but the bytes a push carries are the
    # COMMITTED ones. A file the working-copy sweep already reported is not reported twice.
    shib_snap_rc=0
    shib_snap_out="$(vde_shib_sweep_snapshot "${VDE_ROOT_DIR}" head)" || shib_snap_rc=$?
    shib_snap_errors=0
    if [[ $shib_snap_rc -ne 0 ]]; then
        while IFS= read -r shib_line; do
            [[ -z "${shib_line}" ]] && continue
            case "${shib_line}" in
                COMMITTED\ *)
                    shib_rel="${shib_line#COMMITTED }"
                    [[ -n "${shib_missing_set[${shib_rel}]:-}" ]] && continue
                    shib_error "Shibboleth MISSING in the COMMITTED version of ${shib_rel}: HEAD has no shibboleth line in that file (a working-copy fix does not count until it is committed); add '${VDE_SHIBBOLETH_LITERAL}' as its own line within the first 20 lines and commit it (Mandate C)."
                    ;;
                *)
                    shib_error "${shib_line}"
                    ;;
            esac
            errors=$((errors + 1))
            shib_snap_errors=$((shib_snap_errors + 1))
        done <<< "${shib_snap_out}"
    fi
    # Fail closed: rc 2 (git could not answer) with no message must still fail the audit.
    if [[ $shib_snap_rc -ge 2 && $shib_snap_errors -eq 0 ]]; then
        shib_error "Shibboleth committed-content check failed (rc ${shib_snap_rc}) without a message; the bytes a push carries were not verified."
        errors=$((errors + 1))
        shib_snap_errors=$((shib_snap_errors + 1))
    fi
    if [[ $shib_rc -eq 0 && $shib_snap_errors -eq 0 ]]; then
        [[ $quiet -eq 0 ]] && echo -e "${GREEN}[UAP-CHECK]${NC} Shibboleth sweep clean"
    fi

    # Shrink-only growth check: baseline entries absent from the base ref are errors.
    shib_base="${VDE_SHIB_BASE_REF:-origin/${VDE_ANVIL_BRANCH:-develop}}"
    # Best-effort, at most one fetch (never truncates history); a failed fetch is judged below.
    vde_shib_ensure_base_ref "${VDE_ROOT_DIR}" "${shib_base}" || true
    shib_grow_rc=0
    shib_growth="$(vde_shib_baseline_growth "${VDE_ROOT_DIR}" "${shib_base}")" || shib_grow_rc=$?
    case $shib_grow_rc in
        0) ;;
        1)
            while IFS= read -r shib_grow_line; do
                [[ -z "${shib_grow_line}" ]] && continue
                if [[ "${shib_grow_line}" == "baseline file deleted"* ]]; then
                    # The library already says what happened and what to do; "GREW" would mislead.
                    shib_error "Shibboleth ${shib_grow_line}."
                else
                    shib_error "Shibboleth baseline GREW versus ${shib_base}: ${shib_grow_line}. The baseline is shrink-only: add the shibboleth to that file instead of listing it."
                fi
                errors=$((errors + 1))
            done <<< "${shib_growth}"
            ;;
        2)
            # rc 2: the library's own read/parse error text is the first line of its output.
            shib_grow_first="${shib_growth%%$'\n'*}"
            shib_error "Shibboleth baseline growth could not be checked: ${shib_grow_first}"
            errors=$((errors + 1))
            ;;
        *)
            # Fail closed: rc 3 (base ref unresolvable) or anything unexpected.
            shib_error "Shibboleth baseline growth could not be checked: base ref '${shib_base}' is unavailable (fetch it, or set VDE_SHIB_BASE_REF)."
            errors=$((errors + 1))
            ;;
    esac
    # The growth above reads the WORKING-TREE baseline. An exemption a commit added and an uncommitted edit
    # then removed would hide from it, yet the push carries the commit: judge the COMMITTED baseline too, and
    # report an entry once (Signet #646). Only when the base resolved (rc 0 or 1 above).
    if [[ $shib_grow_rc -le 1 ]]; then
        shib_head_rc=0
        shib_head_growth="$(vde_shib_baseline_growth "${VDE_ROOT_DIR}" "${shib_base}" "" head)" || shib_head_rc=$?
        shib_seen_lines=("${(@f)shib_growth}")
        case $shib_head_rc in
            0) ;;
            1)
                while IFS= read -r shib_grow_line; do
                    [[ -z "${shib_grow_line}" ]] && continue
                    # already reported by the working-copy view
                    (( ${shib_seen_lines[(Ie)${shib_grow_line}]} )) && continue
                    if [[ "${shib_grow_line}" == "baseline file deleted"* ]]; then
                        shib_error "Shibboleth ${shib_grow_line}."
                    else
                        shib_error "Shibboleth baseline GREW in the COMMITTED baseline versus ${shib_base}: ${shib_grow_line}. The baseline is shrink-only: add the shibboleth to that file instead of listing it."
                    fi
                    errors=$((errors + 1))
                done <<< "${shib_head_growth}"
                ;;
            *)
                shib_error "Shibboleth committed baseline growth could not be checked (rc ${shib_head_rc}): ${shib_head_growth%%$'\n'*}"
                errors=$((errors + 1))
                ;;
        esac
    fi
    fi
fi

# 4. Continuous Security & Privacy Audit
if [[ -f "${VDE_ROOT_DIR}/bin/vde-security-audit.zsh" ]]; then
    zsh "${VDE_ROOT_DIR}/bin/vde-security-audit.zsh" || errors=$((errors + 1))
fi

# 3c. Ownership-tag coverage (Mandate 24, Signet #802): every TRACKED file in every directory is judged (the git
# index is the only file list; ignored or generated untracked files are never judged). Retired code under
# bin/archive/ is the one exemption. Ownership comes from two sources:
#   (1) docs/governance/ownership-manifest.txt (lines "<owner> <path>", owner @armor, @forge or @shared-law). A
#       missing manifest is an error (judging continues with an empty one). Each entry must name a tracked file,
#       carry a valid owner, and must not duplicate a tag the file already carries (stale). A valid entry owns its path.
#   (2) The tag in lines 2-3 of the file. A symbolic link is owned through its target and is skipped. An empty or text
#       file is judged by audit_tag_file. Any other regular file (image, archive, binary) cannot carry a tag, so it
#       must be owned by a manifest entry; otherwise it is an error.
tag_cov_before=$errors
# The repository selection is made explicit: the gate's git variables (GIT_DIR, GIT_INDEX_FILE and the rest)
# are unset so the listing below reads VDE_ROOT_DIR's own repository, never one inherited from the caller.
tag_cov_listing=0
if [[ -f "${VDE_ROOT_DIR}/lib/vde-gate-commits" ]]; then
    source "${VDE_ROOT_DIR}/lib/vde-gate-commits"
    for tag_cov_var in "${_VDE_GATE_VARS[@]}"; do
        unset "${tag_cov_var}"
    done
    unset tag_cov_var
    tag_cov_listing=1
else
    print -P -- "${RED}[UAP-ERROR]${NC} lib/vde-gate-commits missing; the repository selection cannot be made explicit (Mandate 24)."
    errors=$((errors + 1))
fi
if [[ $tag_cov_listing -eq 1 ]]; then
    if ! typeset -f _vde_shib_tracked >/dev/null; then
        print -P -- "${RED}[UAP-ERROR]${NC} ownership-tag coverage cannot list tracked files (lib/vde-shibboleth did not load); the tags cannot be enforced (Mandate 24)."
        errors=$((errors + 1))
    elif ! _vde_shib_tracked "${VDE_ROOT_DIR}"; then
        print -P -- "${RED}[UAP-ERROR]${NC} ownership-tag coverage could not list tracked files; the tags cannot be enforced (Mandate 24)."
        errors=$((errors + 1))
    else
        tag_cov_names=0
        for rel in "${_vde_shib_tracked_list[@]}"; do
            if [[ -n "${rel}" ]]; then
                tag_cov_names=$((tag_cov_names + 1))
            fi
        done
        if [[ $tag_cov_names -eq 0 ]]; then
            print -P -- "${RED}[UAP-ERROR]${NC} ownership-tag coverage listed no tracked files; an empty listing is never a clean tree (Mandate 24)."
            errors=$((errors + 1))
        else
            # Set of tracked paths: a manifest entry must name one of them.
            typeset -A tag_cov_tracked
            tag_cov_tracked=()
            for rel in "${_vde_shib_tracked_list[@]}"; do
                [[ -n "${rel}" ]] || continue
                tag_cov_tracked[$rel]=1
            done
            # Source 1: the ownership manifest.
            typeset -A tag_cov_owned
            tag_cov_owned=()
            tag_cov_manifest="${VDE_ROOT_DIR}/docs/governance/ownership-manifest.txt"
            # Paths already listed by the manifest parser, for the duplicate-entry check.
            typeset -A tag_cov_listed
            tag_cov_listed=()
            if [[ ! -f "${tag_cov_manifest}" ]]; then
                printf '%b' "${RED}[UAP-ERROR]${NC} "
                print -r -- "Ownership manifest missing: docs/governance/ownership-manifest.txt (Mandate 24)."
                errors=$((errors + 1))
            elif [[ -z "${tag_cov_tracked[docs/governance/ownership-manifest.txt]-}" ]]; then
                printf '%b' "${RED}[UAP-ERROR]${NC} "
                print -r -- "Ownership manifest is not tracked: docs/governance/ownership-manifest.txt must be committed (Mandate 24)."
                errors=$((errors + 1))
            else
                while IFS= read -r tag_cov_line || [[ -n "${tag_cov_line}" ]]; do
                    # Leading whitespace is not part of the owner token.
                    while [[ "${tag_cov_line}" == [[:space:]]* ]]; do
                        tag_cov_line=${tag_cov_line#[[:space:]]}
                    done
                    # Blank lines and comment lines are skipped.
                    [[ -n "${tag_cov_line}" ]] || continue
                    [[ "${tag_cov_line}" != "#"* ]] || continue
                    # The owner is the first token; the path is everything after the first run of spaces.
                    tag_cov_owner=${tag_cov_line%%[[:space:]]*}
                    tag_cov_path=${tag_cov_line#"${tag_cov_owner}"}
                    while [[ "${tag_cov_path}" == [[:space:]]* ]]; do
                        tag_cov_path=${tag_cov_path#[[:space:]]}
                    done
                    case "${tag_cov_owner}" in
                        @armor|@forge|@shared-law)
                            ;;
                        *)
                            printf '%b' "${RED}[UAP-ERROR]${NC} "
                            print -r -- "Ownership manifest entry ${tag_cov_path} has an invalid owner '${tag_cov_owner}'."
                            errors=$((errors + 1))
                            continue
                            ;;
                    esac
                    if [[ -n "${tag_cov_path}" && -n "${tag_cov_listed[$tag_cov_path]-}" ]]; then
                        printf '%b' "${RED}[UAP-ERROR]${NC} "
                        print -r -- "Ownership manifest entry ${tag_cov_path} is listed more than once; keep one line."
                        errors=$((errors + 1))
                        continue
                    fi
                    if [[ -n "${tag_cov_path}" ]]; then
                        tag_cov_listed[$tag_cov_path]=1
                    fi
                    if [[ -z "${tag_cov_path}" || -z "${tag_cov_tracked[$tag_cov_path]-}" ]]; then
                        printf '%b' "${RED}[UAP-ERROR]${NC} "
                        print -r -- "Ownership manifest entry ${tag_cov_path} names no tracked file; remove it."
                        errors=$((errors + 1))
                    elif [[ -f "${VDE_ROOT_DIR}/${tag_cov_path}" && ! -L "${VDE_ROOT_DIR}/${tag_cov_path}" ]] && audit_is_text "${VDE_ROOT_DIR}/${tag_cov_path}" && audit_has_tag "${VDE_ROOT_DIR}/${tag_cov_path}"; then
                        printf '%b' "${RED}[UAP-ERROR]${NC} "
                        print -r -- "Ownership manifest entry ${tag_cov_path} is stale: the file carries a tag; remove the entry."
                        errors=$((errors + 1))
                    else
                        tag_cov_owned[$tag_cov_path]=1
                    fi
                done < "${tag_cov_manifest}"
            fi
            # Source 2: the tag inside the file, for every tracked path the manifest does not own.
            for rel in "${_vde_shib_tracked_list[@]}"; do
                [[ -n "${rel}" ]] || continue
                # bin/archive/ is retired code.
                if [[ "${rel}" == bin/archive/* ]]; then
                    continue
                fi
                # A manifest-owned path is judged through its manifest entry.
                if [[ -n "${tag_cov_owned[$rel]-}" ]]; then
                    continue
                fi
                # A symbolic link is owned through its target: the fully resolved target must lie inside the
                # repository and be a tracked file or an existing directory inside it; anything else is an error.
                if [[ -L "${VDE_ROOT_DIR}/${rel}" ]]; then
                    tag_cov_link="${VDE_ROOT_DIR}/${rel}"
                    tag_cov_resolved="${tag_cov_link:A}"
                    tag_cov_repo="${VDE_ROOT_DIR:A}"
                    tag_cov_target_rel=${tag_cov_resolved#"${tag_cov_repo}/"}
                    # A dangling link resolves to its own path, which is tracked but does not exist: it must not pass.
                    if [[ "${tag_cov_resolved}" == "${tag_cov_repo}/"* ]] && { { [[ -n "${tag_cov_tracked[$tag_cov_target_rel]-}" ]] && [[ -e "${tag_cov_resolved}" ]]; } || [[ -d "${tag_cov_resolved}" ]]; }; then
                        continue
                    fi
                    printf '%b' "${RED}[UAP-ERROR]${NC} "
                    print -r -- "Symbolic link ${rel} points to no tracked file (it resolves to ${tag_cov_resolved})."
                    errors=$((errors + 1))
                    continue
                fi
                if [[ ! -f "${VDE_ROOT_DIR}/${rel}" ]]; then
                    continue
                fi
                # An empty file has no type to classify, so it is judged directly: audit_tag_file reports its missing tag.
                if [[ ! -s "${VDE_ROOT_DIR}/${rel}" ]]; then
                    audit_tag_file "${VDE_ROOT_DIR}/${rel}"
                elif audit_is_text "${VDE_ROOT_DIR}/${rel}"; then
                    audit_tag_file "${VDE_ROOT_DIR}/${rel}"
                else
                    printf '%b' "${RED}[UAP-ERROR]${NC} "
                    print -r -- "No recorded owner for ${rel}: it cannot carry a tag; add it to docs/governance/ownership-manifest.txt (Mandate 24)."
                    errors=$((errors + 1))
                fi
            done
            if [[ $errors -eq $tag_cov_before ]] && [[ $quiet -eq 0 ]]; then
                print -P "${GREEN}[UAP-CHECK]${NC} Ownership-tag coverage clean"
            fi
        fi
    fi
fi

# 5. Final Verdict [REWRITTEN]
if [[ $errors -gt 0 ]] || [[ $warnings -gt 0 ]]; then
    echo -e "\n${RED}[UAP-FAILURE]${NC} $errors violations and $warnings warnings detected."
    echo -e "${YELLOW}[MANDATE 14 ACTIVE]${NC} Agent must halt current phase and generate a remediation plan."
    exit 1
else
    [[ $quiet -eq 0 ]] && echo -e "\n${GREEN}[UAP-SUCCESS]${NC} All core mandates satisfied. Agent is cleared for action."
    # Support wrapping commands for Mandatory Enforcer Supervision (Mandate 3)
    # Only execute if the script is NOT being sourced (detecting via ZSH_EVAL_CONTEXT)
    if [[ $# -gt 0 && "${ZSH_EVAL_CONTEXT}" != *"toplevel"* ]]; then
        # If the only argument is --quiet, don't try to exec it
        if [[ "$1" != "--quiet" ]]; then
            [[ $quiet -eq 0 ]] && echo -e "${GREEN}[UAP-EXEC]${NC} Executing supervised command: $@"
            exec "$@"
        fi
    fi
    exit 0
fi
