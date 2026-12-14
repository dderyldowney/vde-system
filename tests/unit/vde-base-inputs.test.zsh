#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: lib/vde-base-inputs (issue #918).
#
# The push gate asks git whether a push changed the files the base image is built from, so the list of those files must be exactly
# the Dockerfile and the sources of its COPY and ADD instructions, read as Docker reads them, and a source that cannot be listed
# exactly must be refused (a source that cannot be listed must never be taken for an unchanged one).
#
#   B1  the inputs are the Dockerfile and the sources of its COPY and ADD lines, sorted, and not the destinations, flags,
#       comments or --from sources.
#   B2  a COPY continued over lines (with a comment inside it), in lowercase, and in JSON form give their sources.
#   B3  a source that cannot be listed (a URL, a pattern, a here-document) is refused: status 1, the reason on stderr.
#   B4  no Dockerfile gives status 1.
#   B5  the real tree: the list holds the base Dockerfile and its four known sources, and every one exists.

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
}

main() {
    local want err rc form bad=''
    local -a paths

    # B1
    test_start "B1 the inputs are the Dockerfile and the sources of its COPY lines, sorted, one per line"
    mk_fixture fx
    paths=( ${(f)"$(vde_base_input_paths "${SCRATCH}/fx" 2>&1)"} )
    want="configs/docker/vde-base.Dockerfile|configs/ssh/config.spoke|scripts/a.zsh|scripts/b.zsh|scripts/c.zsh|tree/"
    (( ${#paths} == 6 )) && [[ "${(j:|:)paths}" == "${want}" ]]; verdict "B1 six inputs; no destination, flag, comment or --from source" $? "got ${#paths} lines [${(j:|:)paths}] want [${want}]"

    # B2
    test_start "B2 a COPY continued over several lines, in lowercase, and in JSON form all give their sources"
    mk_fixture fx
    # each form names a file no other line names, so a form that is not read loses its file
    print -r -- d > "${SCRATCH}/fx/scripts/d.zsh"; print -r -- e > "${SCRATCH}/fx/scripts/e.zsh"; print -r -- f > "${SCRATCH}/fx/scripts/f.zsh"
    cat >> "${SCRATCH}/fx/configs/docker/vde-base.Dockerfile" <<'EOF'
COPY scripts/d.zsh \
     # a comment inside the continuation
     scripts/b.zsh \
     /opt/two/
copy scripts/e.zsh /opt/lower/
ADD ["scripts/f.zsh", "/opt/json/f"]
EOF
    paths=( ${(f)"$(vde_base_input_paths "${SCRATCH}/fx" 2>&1)"} )
    want="configs/docker/vde-base.Dockerfile|configs/ssh/config.spoke|scripts/a.zsh|scripts/b.zsh|scripts/c.zsh|scripts/d.zsh|scripts/e.zsh|scripts/f.zsh|tree/"
    [[ "${(j:|:)paths}" == "${want}" ]]; verdict "B2 nine inputs, none lost or invented, however the instruction is written" $? "got ${#paths} lines [${(j:|:)paths}]"

    # B3
    test_start "B3 a source that cannot be listed (a URL, a pattern, a here-document) is refused with its reason"
    for form in 'ADD https://example.com/x.tar /opt/x' 'COPY scripts/*.zsh /opt/' 'COPY <<EOT /opt/x'; do
        mk_fixture fx; print -r -- "${form}" >> "${SCRATCH}/fx/configs/docker/vde-base.Dockerfile"
        err="$(vde_base_input_paths "${SCRATCH}/fx" 2>&1 >/dev/null)"; rc=$?
        (( rc == 1 )) && [[ "${err}" == *"cannot be"* ]] || bad+=" [${form}: rc ${rc} stderr [${err}]]"
    done
    [[ -z "${bad}" ]]; verdict "B3 all three forms are refused" $? "not refused:${bad}"

    # B4
    test_start "B4 no Dockerfile gives status 1"
    mkdir -p "${SCRATCH}/empty"
    vde_base_input_paths "${SCRATCH}/empty" >/dev/null 2>&1; rc=$?
    (( rc == 1 )); verdict "B4 status 1" $? "rc ${rc}"

    # B5
    test_start "B5 the real tree: the base Dockerfile and its four known sources, all present"
    paths=( ${(f)"$(vde_base_input_paths "${ROOT}")"} )
    local missing='' p
    for p in "${paths[@]}"; do [[ -e "${ROOT}/${p}" ]] || missing+=" ${p}"; done
    want="configs/docker/vde-base.Dockerfile configs/ssh/config.spoke scripts/vde-entrypoint.zsh scripts/vde-motd.zsh scripts/vde-usb-map.zsh"
    [[ -z "${missing}" && "${paths[*]}" == "${want}" ]]; verdict "B5 five inputs, all present" $? "list [${paths[*]}] missing [${missing}]; if the Dockerfile gained a COPY, update this list and the guide"

    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || exit 1
    exit 0
}

main "$@"
