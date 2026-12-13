#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: lib/vde-base-inputs (issue #918).
#
# The Proof of Life builds the python image FROM vde-base:latest and `vde init` builds the base only when no image exists, so the
# gate compares a label on the base image with a hash of the base's inputs and builds the base from the tree when they differ.
# The hash must change with every input and with nothing else, and its input list must be the Dockerfile's own COPY sources.
#
#   B1  the inputs are the Dockerfile and the sources of its COPY and ADD lines, sorted, and not the destinations, flags or --from sources.
#   B2  the hash is a sha256 and the same twice.
#   B3  it changes with a source file, with the Dockerfile, with a file inside a COPY'd directory and with a mode bit.
#   B4  it does not change with a file the Dockerfile does not copy.
#   B5  a COPY source that does not exist, or no Dockerfile, gives status 1 and no hash.
#   B6  the real tree: every input exists, the list holds the base Dockerfile and its four known sources, and the hash is a sha256.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN=$'\e[32m' RED=$'\e[31m' YELLOW=$'\e[33m' RESET=$'\e[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }
verdict()    { if (( $2 == 0 )); then test_pass "$1"; else test_fail "$1" "$3"; fi; }

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/base-inputs.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

source "${ROOT}/lib/vde-base-inputs" 2>/dev/null

mk_fixture() {  # mk_fixture NAME -> SCRATCH/NAME: a Dockerfile with COPY lines of every shape, and the files they copy
    local r="${SCRATCH}/$1"
    rm -rf -- "${r}"
    mkdir -p "${r}/configs/docker" "${r}/scripts" "${r}/configs/ssh" "${r}/tree/sub" || return 1
    cat > "${r}/configs/docker/vde-base.Dockerfile" <<'EOF'
FROM debian:bookworm-slim
# a comment: COPY not/a/line /nowhere
RUN true
COPY --chown=devuser:devuser configs/ssh/config.spoke /home/devuser/.ssh/config
COPY scripts/a.zsh /usr/local/bin/a.zsh
COPY scripts/b.zsh scripts/c.zsh /usr/local/bin/
COPY tree/ /opt/tree/
COPY --from=builder /build/out /usr/local/bin/out
EOF
    print -r -- ssh > "${r}/configs/ssh/config.spoke"
    print -r -- a > "${r}/scripts/a.zsh"; print -r -- b > "${r}/scripts/b.zsh"; print -r -- c > "${r}/scripts/c.zsh"
    print -r -- one > "${r}/tree/one"; print -r -- two > "${r}/tree/sub/two"
    print -r -- unrelated > "${r}/scripts/unrelated.zsh"
}

main() {
    local f1 f2 h0 h1 got want rc
    local -a paths

    # B1
    test_start "B1 the inputs are the Dockerfile and the sources of its COPY lines, sorted"
    mk_fixture fx
    paths=( ${(f)"$(vde_base_input_paths "${SCRATCH}/fx" 2>&1)"} )
    want="configs/docker/vde-base.Dockerfile|configs/ssh/config.spoke|scripts/a.zsh|scripts/b.zsh|scripts/c.zsh|tree/"
    (( ${#paths} == 6 )) && [[ "${(j:|:)paths}" == "${want}" ]]; verdict "B1 six inputs, one per line; no destination, flag, comment or --from source" $? "got ${#paths} lines [${(j:|:)paths}] want [${want}]"

    # B2
    test_start "B2 the hash is a sha256 and the same twice"
    h0="$(vde_base_inputs_hash "${SCRATCH}/fx" 2>&1)"; h1="$(vde_base_inputs_hash "${SCRATCH}/fx" 2>&1)"
    [[ "${h0}" =~ '^[0-9a-f]{64}$' && "${h0}" == "${h1}" ]]; verdict "B2 64 hex digits, repeatable" $? "got [${h0}] and [${h1}]"

    # B3
    test_start "B3 the hash changes with a source file, the Dockerfile, a file inside a COPY'd directory and a mode bit"
    local -a changed=()
    print -r -- more >> "${SCRATCH}/fx/scripts/a.zsh"; [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" != "${h0}" ]] || changed+=( source-file )
    mk_fixture fx; print -r -- '# more' >> "${SCRATCH}/fx/configs/docker/vde-base.Dockerfile"; [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" != "${h0}" ]] || changed+=( dockerfile )
    mk_fixture fx; print -r -- more >> "${SCRATCH}/fx/tree/sub/two"; [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" != "${h0}" ]] || changed+=( file-in-directory )
    mk_fixture fx; print -r -- new > "${SCRATCH}/fx/tree/sub/three"; [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" != "${h0}" ]] || changed+=( new-file-in-directory )
    mk_fixture fx; chmod +x "${SCRATCH}/fx/scripts/b.zsh"; [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" != "${h0}" ]] || changed+=( mode-bit )
    (( ${#changed} == 0 )); verdict "B3 each of the five edits gives another hash" $? "these edits left the hash unchanged: ${changed[*]}"

    # B4
    test_start "B4 the hash does not change with a file the Dockerfile does not copy"
    mk_fixture fx; print -r -- more >> "${SCRATCH}/fx/scripts/unrelated.zsh"; print -r -- x > "${SCRATCH}/fx/README.md"
    [[ "$(vde_base_inputs_hash "${SCRATCH}/fx")" == "${h0}" ]]; verdict "B4 unrelated edits leave the hash alone" $? "the hash changed"

    # B5
    test_start "B5 a missing COPY source, or no Dockerfile, gives status 1 and no hash"
    mk_fixture fx; rm -f "${SCRATCH}/fx/scripts/c.zsh"
    got="$(vde_base_inputs_hash "${SCRATCH}/fx" 2>/dev/null)"; rc=$?
    mkdir -p "${SCRATCH}/empty"; local got2 rc2
    got2="$(vde_base_inputs_hash "${SCRATCH}/empty" 2>/dev/null)"; rc2=$?
    (( rc == 1 && rc2 == 1 )) && [[ -z "${got}${got2}" ]]; verdict "B5 both give status 1 and print nothing" $? "missing source: rc ${rc} [${got}]; no Dockerfile: rc ${rc2} [${got2}]"

    # B6
    test_start "B6 the real tree: every input exists, the list holds the base Dockerfile and its known sources, the hash is a sha256"
    paths=( ${(f)"$(vde_base_input_paths "${ROOT}")"} )
    local missing='' p
    for p in "${paths[@]}"; do [[ -e "${ROOT}/${p}" ]] || missing+=" ${p}"; done
    h0="$(vde_base_inputs_hash "${ROOT}")"
    want="configs/docker/vde-base.Dockerfile configs/ssh/config.spoke scripts/vde-entrypoint.zsh scripts/vde-motd.zsh scripts/vde-usb-map.zsh"
    [[ -z "${missing}" && "${paths[*]}" == "${want}" && "${h0}" =~ '^[0-9a-f]{64}$' ]]; verdict "B6 five inputs, all present, a sha256" $? "list [${paths[*]}] missing [${missing}] hash [${h0}]; if the Dockerfile gained a COPY, update this list and the guide"

    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || exit 1
    exit 0
}

main "$@"
