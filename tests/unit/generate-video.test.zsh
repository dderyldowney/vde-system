#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
typeset _zsh_compliance_flag=${(z):-"zsh native parameter expansion"}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit tests for bin/generate_video, run against a stub vhs (the real vhs is never called).
# The stub copies the tape it receives on stdin to $VHS_CAPTURE and exits with ${VHS_STUB_RC:-0}.

typeset ROOT="${0:A:h:h:h}"
typeset SCRATCH; SCRATCH="$(vde_test_env_dir)" || exit 1
typeset STUBBIN="${SCRATCH}/stubbin"
typeset ZSHBIN="${commands[zsh]}"
typeset -i PASS=0 FAIL=0

check() {
    typeset desc="$1" cond="$2"
    if eval "${cond}"; then
        print -r -- "[PASS] ${desc}"; PASS+=1
    else
        print -r -- "[FAIL] ${desc}"; FAIL+=1
    fi
}

mkdir -p -- "${STUBBIN}"
print -r -- '#!/usr/bin/env zsh' > "${STUBBIN}/vhs"
print -r -- 'ls -A "${TMPDIR}" > "${VHS_TMP_LISTING}"' >> "${STUBBIN}/vhs"
print -r -- 'cat > "${VHS_CAPTURE}"' >> "${STUBBIN}/vhs"
print -r -- 'exit "${VHS_STUB_RC:-0}"' >> "${STUBBIN}/vhs"
chmod +x "${STUBBIN}/vhs"

# tape_sets_shell_first FILE: succeeds only when the tape has a line exactly 'Set Shell "zsh"'
# and it comes before the first Type line (or there is no Type line).
tape_sets_shell_first() {
    typeset f="$1" shell_ln type_ln
    shell_ln="$(grep -n -x -m1 -F 'Set Shell "zsh"' "${f}" 2>/dev/null)" || return 1
    shell_ln="${shell_ln%%:*}"
    type_ln="$(grep -n -m1 '^Type' "${f}" 2>/dev/null)"
    [[ -z "${type_ln}" ]] && return 0
    type_ln="${type_ln%%:*}"
    (( shell_ln < type_ln ))
}

# tape_has_line FILE LINE: succeeds only when FILE has a line exactly equal to LINE.
tape_has_line() { grep -qxF -- "$2" "$1"; }

# run_case NAME [ENV=VAL ...] -- ARGS...   (stdin comes from RUN_STDIN, default empty)
typeset RUN_OUT RUN_CAPTURE RUN_STDIN=""
typeset -i RUN_RC
run_case() {
    typeset name="$1"; shift
    typeset -a envs
    while [[ "$1" != "--" ]]; do envs+=("$1"); shift; done
    shift
    RUN_CAPTURE="${SCRATCH}/${name}.tape"
    rm -f -- "${RUN_CAPTURE}"
    rm -rf -- "${SCRATCH}/tmp"; mkdir -p -- "${SCRATCH}/tmp"
    RUN_OUT="$(cd "${SCRATCH}" && print -r -- "${RUN_STDIN}" | env -i HOME="${SCRATCH}" \
        PATH="${STUBBIN}:/usr/bin:/bin" VHS_CAPTURE="${RUN_CAPTURE}" TMPDIR="${SCRATCH}/tmp" VHS_TMP_LISTING="${SCRATCH}/${name}.tmplist" "${envs[@]}" \
        "${ZSHBIN}" "${ROOT}/bin/generate_video" "$@" 2>&1)"
    RUN_RC=$?
}

# dir_empty DIR: succeeds only when DIR exists and has no entries.
dir_empty() { [[ -d "$1" && -z "$(ls -A "$1")" ]]; }
mkdir -p -- "${SCRATCH}/nonempty"; print -r -- x > "${SCRATCH}/nonempty/f"
check "control: dir_empty fails on a directory with a file" '! dir_empty "${SCRATCH}/nonempty"'

# Negative control: a tape without the shell setting must make the helper fail.
print -r -- 'Output "x.gif"' > "${SCRATCH}/bad.tape"
print -r -- "Type 'ls'" >> "${SCRATCH}/bad.tape"
check "control: tape_sets_shell_first rejects a tape without Set Shell" \
    '! tape_sets_shell_first "${SCRATCH}/bad.tape"'
print -r -- 'Set Shell "zsh"' > "${SCRATCH}/late.tape"
print -r -- "Type 'ls'" >> "${SCRATCH}/late.tape"
print -r -- 'Output "x.gif"' > "${SCRATCH}/late2.tape"
print -r -- "Type 'ls'" >> "${SCRATCH}/late2.tape"
print -r -- 'Set Shell "zsh"' >> "${SCRATCH}/late2.tape"
check "control: tape_sets_shell_first rejects Set Shell after the first Type" \
    '! tape_sets_shell_first "${SCRATCH}/late2.tape"'
check "control: tape_sets_shell_first accepts Set Shell before Type" \
    'tape_sets_shell_first "${SCRATCH}/late.tape"'

# Controls: tape_has_line is exact-line, not substring.
print -r -- "Type 'ls'BROKEN" > "${SCRATCH}/broken.tape"
check "control: tape_has_line rejects Type 'ls'BROKEN" '! tape_has_line "${SCRATCH}/broken.tape" "Type '\''ls'\''"'
print -r -- "Type 'ls'" > "${SCRATCH}/exact.tape"
check "control: tape_has_line accepts an exact line" 'tape_has_line "${SCRATCH}/exact.tape" "Type '\''ls'\''"'

# G1: no arguments
RUN_STDIN=""
run_case g1 -- 
check "G1: no arguments prints Usage:" '[[ "${RUN_OUT}" == *"Usage:"* ]]'
check "G1: no arguments exits 1" '(( RUN_RC == 1 ))'
check "G1: no arguments does not print 'shift count'" '[[ "${RUN_OUT}" != *"shift count"* ]]'
check "G1: no arguments never calls vhs" '[[ ! -e "${RUN_CAPTURE}" ]]'

# G2: tape commands as arguments
run_case g2 -- out.gif "Type 'ls'; Enter;"
check "G2: exits 0" '(( RUN_RC == 0 ))'
check "G2: prints Success!" '[[ "${RUN_OUT}" == *"Success!"* ]]'
check "G2: tape has the Output line" 'grep -qxF "Output \"out.gif\"" "${RUN_CAPTURE}"'
check "G2: tape sets the shell before the first Type" 'tape_sets_shell_first "${RUN_CAPTURE}"'
check "G2: tape has the exact line Type 'ls'" 'tape_has_line "${RUN_CAPTURE}" "Type '\''ls'\''"'
check "G2: TMPDIR is empty after a successful run" 'dir_empty "${SCRATCH}/tmp"'
check "G2: tape has the exact line Enter" 'tape_has_line "${RUN_CAPTURE}" "Enter"'

# G3: the font is always set; the default is DejaVu Sans Mono
check "G3: the default font is DejaVu Sans Mono" 'grep -qxF '\''Set FontFamily "DejaVu Sans Mono"'\'' "${RUN_CAPTURE}" && (( $(grep -c "^Set FontFamily" "${RUN_CAPTURE}") == 1 ))'
run_case g3 VDE_VIDEO_FONT="Liberation Mono" -- out.gif "Enter;"
check "G3: VDE_VIDEO_FONT overrides the font" 'grep -qxF '\''Set FontFamily "Liberation Mono"'\'' "${RUN_CAPTURE}" && ! grep -qxF '\''Set FontFamily "DejaVu Sans Mono"'\'' "${RUN_CAPTURE}"'

# G4: vhs failure propagates and no temp tape is left behind
run_case g4 VHS_STUB_RC=3 -- out.gif "Enter;"
check "G4: exit status of vhs (3) propagates" '(( RUN_RC == 3 ))'
check "G4: prints Failed to generate video" '[[ "${RUN_OUT}" == *"Failed to generate video"* ]]'
check "G4: while vhs ran, the tape was a vhs_ file in TMPDIR" '[[ -r "${SCRATCH}/g4.tmplist" ]] && grep -q "^vhs_" "${SCRATCH}/g4.tmplist"'
check "G4: TMPDIR is empty after exit" 'dir_empty "${SCRATCH}/tmp"'

# G5: commands from stdin
RUN_STDIN="Type 'x'"
run_case g5 -- out.gif
check "G5: stdin commands exit 0" '(( RUN_RC == 0 ))'
check "G5: tape has the stdin command as an exact line" 'tape_has_line "${RUN_CAPTURE}" "Type '\''x'\''"'

# G6: semicolons inside quotes stay in the command
run_case g6 -- out.gif "Type 'a; b'; Enter;"
check "G6: tape has the exact line Type 'a; b'" 'tape_has_line "${RUN_CAPTURE}" "Type '\''a; b'\''"'
check "G6: tape has an exact Enter line" 'tape_has_line "${RUN_CAPTURE}" "Enter"'
check "G6: tape has no split line Type 'a" 'tape_has_line "${RUN_CAPTURE}" "Type '\''a; b'\''" && ! tape_has_line "${RUN_CAPTURE}" "Type '\''a"'

# G7: values that would break the tape are refused and vhs is never called
run_case g7a -- 'bad"name.gif' "Enter;"
check "G7a: double quote in the output name exits 1" '(( RUN_RC == 1 ))'
check "G7a: names the rule" '[[ "${RUN_OUT}" == *"must not contain a double quote or a newline"* ]]'
check "G7a: vhs was not called" '[[ ! -e "${RUN_CAPTURE}" ]]'
run_case g7b VDE_VIDEO_FONT='Bad"Font' -- out.gif "Enter;"
check "G7b: double quote in the font exits 1" '(( RUN_RC == 1 ))'
check "G7b: names the rule" '[[ "${RUN_OUT}" == *"must not contain a double quote or a newline"* ]]'
check "G7b: vhs was not called" '[[ ! -e "${RUN_CAPTURE}" ]]'
run_case g7c -- $'new\nline.gif' "Enter;"
check "G7c: newline in the output name exits 1" '(( RUN_RC == 1 ))'
check "G7c: names the rule" '[[ "${RUN_OUT}" == *"must not contain a double quote or a newline"* ]]'
check "G7c: vhs was not called" '[[ ! -e "${RUN_CAPTURE}" ]]'
run_case g7d -- "my demo.gif" "Enter;"
check "G7d: control: a path with a space still exits 0" '(( RUN_RC == 0 ))'
check "G7d: control: vhs was called for it" '[[ -e "${RUN_CAPTURE}" ]]'

print -r -- "Passed: ${PASS}  Failed: ${FAIL}"
(( FAIL == 0 ))
