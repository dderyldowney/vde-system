#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# Unit tests: the vde-base image builds that `vde init` starts, and the SSH key it hands to the spokes (#973, #974).
# The image is built when it does not exist (an initial install) and not otherwise: the key is not in the image, it is
# written into each spoke when the spoke starts, from VDE_AUTHORIZED_KEY in .env. So a new key must reach .env and the
# build context, and must never cost an image build. The build is announced before it starts, because the student learns
# what each step is doing from the output. These scenarios run the REAL `vde init` of a copy of this checkout with a
# stand-in `docker` that writes one line for every call it receives. Nothing is built.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g WORK="" OUTPUT_FILE="" INIT_STATUS="" KEY_BEFORE=""

# copy_this_checkout: the whole tree except .git, so init writes only into scratch (the mutation tool's copy has no .git).
copy_this_checkout() {
    mkdir -p "${WORK}/repo"
    ( cd "${ROOT}" && tar --exclude=./.git -cf - . ) | tar -xf - -C "${WORK}/repo"
}

# write_stand_in_docker: reports every call; says "no such image" until a build has run; builds nothing.
write_stand_in_docker() {
    mkdir -p "${WORK}/shim"
    cat > "${WORK}/shim/docker" <<'STAND_IN'
#!/usr/bin/env zsh
typeset _ZSH_PURE=${(%):-%x}
image_marker="${STAND_IN_DIR}/image-built"
print -r -- "      [docker called: $*]" >&2
case "$1 $2" in
    "image inspect") [[ -f "${image_marker}" ]] && exit 0 || exit 1 ;;
    "network inspect") exit 1 ;;
esac
[[ "$1" == "build" || "$1" == "compose" ]] && : > "${image_marker}"
exit 0
STAND_IN
    chmod +x "${WORK}/shim/docker"
}

# run_init_with OUTPUT_NAME COMMAND [options]: a clean environment, a scratch home, the stand-in docker first on the path.
# The scratch home and the stand-in's "image built" marker stay between runs, so a second run sees what the first left.
run_init_with() {
    local output_name="$1" command_path="$2"; shift 2
    mkdir -p "${WORK}/home" "${WORK}/projects"
    OUTPUT_FILE="${WORK}/${output_name}.txt"
    ( cd "${WORK}/repo" && env -i HOME="${WORK}/home" TMPDIR="${WORK}" STAND_IN_DIR="${WORK}" \
        PATH="${WORK}/shim:/usr/local/bin:/usr/bin:/bin" \
        zsh ${=command_path} --projects-dir "${WORK}/projects" "$@" > "${OUTPUT_FILE}" 2>&1 )
    INIT_STATUS=$?
}

# stop_the_agent_init_started: the real init starts an ssh-agent on a socket inside the scratch home; stop it, and only it.
stop_the_agent_init_started() {
    local agent_pid
    for agent_pid in $(pgrep -f -- "ssh-agent -s -a ${WORK}/home/.ssh/vde/agent.sock"); do
        kill "${agent_pid}"
    done
}

the_init_finishes() {
    (( INIT_STATUS == 0 )) || { print -r -- "vde init exited ${INIT_STATUS}"; return 1; }
}

# The base image is built by "docker build -t vde-base:latest ..." (bin/vde-rebuild); a build of any other image is not counted here.
number_of_builds_in() {
    grep -c "docker called: build .*-t vde-base:latest" "$1"
}

number_of_builds_of_other_images_in() {
    grep "docker called: build" "$1" | grep -v -c -e "-t vde-base:latest"
}

the_init_built_no_other_image() {
    local actual
    actual="$(number_of_builds_of_other_images_in "${OUTPUT_FILE}")"
    (( actual == 0 )) || { print -r -- "expected no build of another image, saw ${actual}"; return 1; }
}

the_init_started_this_many_builds() {
    local expected="$1" actual
    actual="$(number_of_builds_in "${OUTPUT_FILE}")"
    (( actual == expected )) || { print -r -- "expected ${expected} base image build(s), saw ${actual}"; return 1; }
}

# Every build must have a notice on an earlier line, after the previous build: the notice says it can take several minutes.
every_build_is_announced_before_it_starts() {
    local line
    local -i line_number=0 notice_seen=0
    local -a unannounced_builds=()
    while IFS= read -r line; do
        line_number+=1
        [[ "${line}" == *"take several minutes"* ]] && notice_seen=1
        if [[ "${line}" == *"docker called: build"* ]]; then
            (( notice_seen )) || unannounced_builds+=("line ${line_number}")
            notice_seen=0
        fi
    done < "${OUTPUT_FILE}"
    (( ${#unannounced_builds} == 0 )) || { print -r -- "builds started with no notice before them: ${unannounced_builds[*]}"; return 1; }
}

# The key: the private key stays under the student's home; the public key goes to .env and to the build context.
typeset -g SCRATCH_KEY_FILE="" ENV_FILE="" BUILD_CONTEXT_KEY_FILE=""

remember_the_key() {
    SCRATCH_KEY_FILE="${WORK}/home/.ssh/vde/vde_student.pub"
    ENV_FILE="${WORK}/repo/.env"
    BUILD_CONTEXT_KEY_FILE="${WORK}/repo/public-ssh-keys/vde_student.pub"
    KEY_BEFORE="$(<"${SCRATCH_KEY_FILE}" 2>/dev/null)"
}

the_key_exists() {
    [[ -s "${SCRATCH_KEY_FILE}" ]] || { print -r -- "no public key at ${SCRATCH_KEY_FILE}"; return 1; }
}

the_key_is_unchanged() {
    [[ "$(<"${SCRATCH_KEY_FILE}")" == "${KEY_BEFORE}" ]] || { print -r -- "the key changed"; return 1; }
}

the_key_was_replaced() {
    [[ -n "${KEY_BEFORE}" && "$(<"${SCRATCH_KEY_FILE}")" != "${KEY_BEFORE}" ]] || { print -r -- "the key was not replaced"; return 1; }
}

the_key_is_in_the_env_file() {
    grep -qF -- "VDE_AUTHORIZED_KEY=\"$(<"${SCRATCH_KEY_FILE}")\"" "${ENV_FILE}" || { print -r -- "the key is not in .env: $(grep VDE_AUTHORIZED_KEY "${ENV_FILE}" 2>&1)"; return 1; }
}

the_key_is_in_the_build_context() {
    [[ "$(<"${BUILD_CONTEXT_KEY_FILE}")" == "$(<"${SCRATCH_KEY_FILE}")" ]] || { print -r -- "public-ssh-keys/ does not hold the key"; return 1; }
}

the_old_key_is_gone_from_the_env_file_and_the_build_context() {
    [[ -n "${KEY_BEFORE}" ]] || { print -r -- "no old key was remembered"; return 1; }
    ! grep -qF -- "${KEY_BEFORE}" "${ENV_FILE}" "${BUILD_CONTEXT_KEY_FILE}" || { print -r -- "the old key is still in .env or public-ssh-keys/"; return 1; }
}

main() {
    WORK="$(mktemp -d "${TMPDIR:-/tmp}/vde-init-builds-XXXXXX")" || exit 1
    trap 'stop_the_agent_init_started; rm -rf -- "${WORK}"' EXIT
    copy_this_checkout
    write_stand_in_docker

    feature "vde init builds the vde-base image only when it does not exist, and hands the SSH key to the spokes"

    scenario "A first init on a machine with no SSH key and no image"
    run_init_with first-init "bin/vde init"
    remember_the_key
    it "the init finishes" the_init_finishes
    it "the image is built once" the_init_started_this_many_builds 1
    it "no other image is built" the_init_built_no_other_image
    it "the build is announced before it starts" every_build_is_announced_before_it_starts
    it "a key is created" the_key_exists
    it "the key reaches .env, for the spokes to read when they start" the_key_is_in_the_env_file
    it "the key reaches the build context" the_key_is_in_the_build_context

    scenario "A second init with the same key, once the image exists"
    run_init_with second-init "bin/vde init"
    it "the init finishes" the_init_finishes
    it "no image is built" the_init_started_this_many_builds 0
    it "no other image is built" the_init_built_no_other_image
    it "the key is kept" the_key_is_unchanged

    scenario "An init with the same key after the image was removed"
    rm -f "${WORK}/image-built"
    run_init_with removed-image-init "bin/vde init"
    it "the init finishes" the_init_finishes
    it "the image is built once" the_init_started_this_many_builds 1
    it "no other image is built" the_init_built_no_other_image
    it "the build is announced before it starts" every_build_is_announced_before_it_starts

    scenario "An init that has to create a new key, once the image exists"
    remember_the_key
    rm -rf "${WORK}/home"
    run_init_with new-key-init "bin/vde init"
    it "the init finishes" the_init_finishes
    it "no image is built: the key is not in the image" the_init_started_this_many_builds 0
    it "no other image is built" the_init_built_no_other_image
    it "the key was replaced" the_key_was_replaced
    it "the new key reaches .env" the_key_is_in_the_env_file
    it "the new key reaches the build context" the_key_is_in_the_build_context
    it "the old key leaves .env and the build context" the_old_key_is_gone_from_the_env_file_and_the_build_context

    # Called as bin/vde-init: `bin/vde init --force` drops the flag before it reaches vde-init (found along the way).
    scenario "An init with --force, which replaces the key"
    remember_the_key
    run_init_with forced-init "bin/vde-init" --force
    it "the init finishes" the_init_finishes
    it "no image is built: the key is not in the image" the_init_started_this_many_builds 0
    it "no other image is built" the_init_built_no_other_image
    it "the key was replaced" the_key_was_replaced
    it "the new key reaches .env" the_key_is_in_the_env_file
    it "the new key reaches the build context" the_key_is_in_the_build_context
    it "the old key leaves .env and the build context" the_old_key_is_gone_from_the_env_file_and_the_build_context

    spec_summary
}
main
exit $?
