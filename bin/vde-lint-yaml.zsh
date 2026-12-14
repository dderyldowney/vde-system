#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
#===============================================================================
# vde-lint-yaml.zsh - the workflow and YAML lint check (Refs #782, adoption step 3)
#
#   bin/vde-lint-yaml.zsh [--root DIR]
#
# Judges the files git carries in a repository (default: this one):
#   actionlint  every workflow file, .github/workflows/*.yml and *.yaml (actionlint reads GitHub Actions workflow syntax
#               and expressions; it rejects any other YAML file, so it is given workflow files only)
#   yamllint    every tracked .yml and .yaml file except those under templates/ (placeholder files that are not YAML
#               until they are generated; the generated files are judged), with the repository's .yamllint.yml
# Both tools always run, so one run shows every finding. yamllint warnings are neither shown nor counted: only its
# errors fail the check (the warning level is a style baseline, tuned in .yamllint.yml, not a defect).
# The files are read from git (git ls-files --cached --others --exclude-standard): every tracked file and every new file
# not yet staged (what a commit would carry, so a new workflow is judged before it is added), never an ignored file. The
# caller's git environment is scrubbed, so a hook's GIT_DIR cannot point the tool at another repository.
#
# Standard: actionlint (github.com/rhysd/actionlint) and yamllint (yamllint.readthedocs.io); CI installs both at pinned
# versions through .github/actions/lint-tools. The tool is a script of its own so a test runs the same check CI runs.
#
#   exit 0  pass: no error from either tool
#   exit 1  a tool reported an error (its output is printed), or a tool failed to run
#   exit 2  usage error: an unknown option, a missing value, a root that is not the top of a git work tree, or no YAML
#           file tracked in it (a silent pass on nothing is refused)
#   exit 3  a required tool (actionlint, yamllint or git) is not installed; the check fails closed
#===============================================================================

typeset -r REPO_ROOT="${0:A:h:h}"
typeset -r YAMLLINT_CONFIG="${REPO_ROOT}/.yamllint.yml"
source "${REPO_ROOT}/lib/vde-gate-commits" || exit 1

usage() {
    print -r -- "[LINT-YAML] usage: bin/vde-lint-yaml.zsh [--root DIR]${1:+ ($1)}" >&2
}

# Print the tracked files to judge, one per line: yaml.* for yamllint, wf.* for actionlint.
# Sets the arrays YAML_FILES and WORKFLOW_FILES (relative to the root).
collect_files() {
    local root="$1" rel
    local -a tracked=()
    tracked=( "${(@0)$(env "${_VDE_GATE_SCRUB[@]}" git -C "${root}" ls-files -z --cached --others --exclude-standard)}" )
    YAML_FILES=()
    WORKFLOW_FILES=()
    for rel in "${tracked[@]}"; do
        [[ "${rel}" == *.(yml|yaml) ]] || continue
        [[ "${rel}" == templates/* ]] && continue
        [[ -f "${root}/${rel}" ]] || continue
        YAML_FILES+=( "${rel}" )
        if [[ "${rel}" == .github/workflows/*.(yml|yaml) && "${rel}" != .github/workflows/*/* ]]; then
            WORKFLOW_FILES+=( "${rel}" )
        fi
    done
}

main() {
    local root="${REPO_ROOT}" tool top
    while (( $# )); do
        case "$1" in
            --root)
                (( $# >= 2 )) || { usage "--root needs a directory"; return 2; }
                root="$2"; shift 2 ;;
            *)
                usage "unknown argument: $1"; return 2 ;;
        esac
    done

    # Fail closed: a tool that is not installed is an error, never a pass.
    local -a missing=()
    for tool in actionlint yamllint git; do
        (( $+commands[${tool}] )) || missing+=( "${tool}" )
    done
    if (( ${#missing} )); then
        for tool in "${missing[@]}"; do
            print -r -- "[LINT-YAML] required tool missing: ${tool}" >&2
        done
        print -r -- "[LINT-YAML] install the missing tool; CI installs them with .github/actions/lint-tools" >&2
        return 3
    fi

    [[ -d "${root}" ]] || { usage "no such directory: ${root}"; return 2; }
    top="$(env "${_VDE_GATE_SCRUB[@]}" git -C "${root}" rev-parse --show-toplevel 2>/dev/null)"
    [[ -n "${top}" && "${top:A}" == "${root:A}" ]] || { usage "not the top of a git work tree: ${root}"; return 2; }

    typeset -ga YAML_FILES WORKFLOW_FILES
    collect_files "${root}"
    (( ${#YAML_FILES} )) || { usage "no YAML file is tracked in ${root}"; return 2; }

    local -i failed=0 rc
    if (( ${#WORKFLOW_FILES} )); then
        ( cd -- "${root}" && actionlint -no-color -- "${WORKFLOW_FILES[@]}" )
        rc=$?
        if (( rc != 0 )); then
            print -r -- "[LINT-YAML] FAIL: actionlint exited ${rc}" >&2
            failed=1
        fi
    fi
    ( cd -- "${root}" && yamllint -c "${YAMLLINT_CONFIG}" --no-warnings -f standard -- "${YAML_FILES[@]}" )
    rc=$?
    if (( rc != 0 )); then
        print -r -- "[LINT-YAML] FAIL: yamllint exited ${rc}" >&2
        failed=1
    fi

    (( failed == 0 )) || return 1
    print -r -- "[LINT-YAML] PASS: ${#WORKFLOW_FILES} workflow file(s) and ${#YAML_FILES} YAML file(s) judged"
    return 0
}

main "$@"
