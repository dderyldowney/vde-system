#!/usr/bin/env zsh
# @armor (Engine Core)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# Unit Tests: bash/sh in scripts/setup/*.zsh is allowlisted (Signet #594).
#
# Mandate C forbids foreign shells. The unavoidable vendor installers are listed
# in docs/governance/bash-exceptions.md. Any other bash/sh invocation fails, and
# so does any listed entry that no longer matches a line (stale). Static scan
# only; no Docker, no writes.

# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

if [[ -z "${VDE_ROOT_DIR}" ]]; then
    export VDE_ROOT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
fi
cd "${VDE_ROOT_DIR}" || exit 1

typeset TESTS_PASSED=0
typeset TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { echo -e "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { echo -e "${GREEN}[PASS]${RESET} $1"; ((TESTS_PASSED++)); return 0; }
test_fail()  { echo -e "${RED}[FAIL]${RESET} $1: $2"; ((TESTS_FAILED++)); return 0; }

typeset DOC="docs/governance/bash-exceptions.md"

# Allowlist rows: | `script` | `match` | reason |
typeset -a al_script al_match
typeset line
while IFS= read -r line; do
    if [[ "${line}" =~ '^\| `([^`]+)` \| `(.+)` \| ' ]]; then
        al_script+=("${match[1]}"); al_match+=("${match[2]}")
    fi
done < "${DOC}"

test_start "allowlist parses from ${DOC}"
if (( ${#al_script} > 0 )); then test_pass "found ${#al_script} entries (${(j:, :)al_script})"
else test_fail "allowlist" "no entries parsed"; fi

# Collect real invocations, one hit per bash/sh token (a line may hold several).
# A token is bash/sh at a command boundary: start, whitespace, ; | & ( / " ' \
# or a backslash; the hit text runs from the token to the end of the line.
typeset -a hits
typeset f n rest tok pending pn
typeset BOUND_RE='(^|[[:space:];|&(/"'"'"'`\\<>])((ba)?sh)([[:space:];|&)"'"'"'`\\<>]|$)'
for f in scripts/setup/*.zsh; do
    n=0
    pending=""; pn=0
    while IFS= read -r line; do
        (( n++ ))
        if [[ -z "${pending}" ]]; then
            [[ "${line}" =~ '^[[:space:]]*#' ]] && continue
            pn=${n}
        fi
        # Backslash-newline is removed by the shell: join continued lines so a
        # command split as b\<newline>ash is scanned as one logical line.
        if [[ "${line}" == *'\' ]]; then pending+="${line%\\}"; continue; fi
        line="${pending}${line}"; pending=""
        rest="${line}"
        # Fold shell-quoting obfuscation (b\ash, ba\sh) back to the word the shell runs.
        while [[ "${rest}" =~ '([A-Za-z])\\([A-Za-z])' ]]; do rest="${rest/${MATCH}/${match[1]}${match[2]}}"; done
        while [[ "${rest}" =~ ${BOUND_RE} ]]; do
            tok=$(( MBEGIN + ${#match[1]} ))
            hits+=("${f:t}:${pn}:${rest[tok,-1]}")
            rest="${rest[tok+${#match[2]},-1]}"
        done
    done < "${f}"
done

# Index of the first allowlist entry whose script and prefix match HIT (0 if none).
entry_for() {
    local h="$1" file="${1%%:*}" text="${1#*:*:}" k after
    for (( k = 1; k <= ${#al_script}; k++ )); do
        [[ "${al_script[k]}" == "${file}" && "${text}" == "${al_match[k]}"* ]] || continue
        # The fragment must end at a word boundary, so a longer path that merely
        # starts with it (".../dotnet-install.sh.evil") is not approved.
        after="${text:${#al_match[k]}}"
        [[ -z "${after}" || "${after}" =~ '^[[:space:];|&)"'"'"'`<>]' ]] && { echo ${k}; return; }
    done
    echo 0
}

test_start "every bash/sh invocation in scripts/setup is allowlisted"
typeset hit bad=0 i
typeset -a counts
for (( i = 1; i <= ${#al_script}; i++ )); do counts[i]=0; done
for hit in "${hits[@]}"; do
    i=$(entry_for "${hit}")
    if (( i )); then (( counts[i]++ )); else test_fail "non-allowlisted shell" "${hit}"; bad=1; fi
done
(( bad )) || test_pass "${#hits} invocation(s), all allowlisted"

test_start "no stale or ambiguous allowlist entries"
typeset stale=0
for (( i = 1; i <= ${#al_script}; i++ )); do
    [[ "${al_script[i]}" == .github/workflows/* ]] && continue
    (( counts[i] == 1 )) || { test_fail "stale or ambiguous entry (matches ${counts[i]} invocations)" "${al_script[i]} :: ${al_match[i]}"; stale=1; }
done
(( stale )) || test_pass "every entry matches exactly one live invocation"

test_start "every allowlisted call site references the governance doc"
typeset miss=0 ln lo k found
typeset -a src
for hit in "${hits[@]}"; do
    (( $(entry_for "${hit}") )) || continue
    f="scripts/setup/${hit%%:*}"; ln="${${hit#*:}%%:*}"
    src=("${(@f)$(<${f})}")
    found=0; lo=$(( ln > 12 ? ln - 12 : 1 ))
    for (( k = lo; k <= ln; k++ )); do
        [[ "${src[k]}" == *"docs/governance/bash-exceptions.md"* ]] && found=1
    done
    (( found )) || { test_fail "no governance reference within 12 lines above the call" "${hit%%:*}:${ln}"; miss=1; }
done
(( miss )) || test_pass "each call site references the governance doc"

# CI runner bootstrap (docs/governance/bash-exceptions.md, section "CI runner bootstrap").
# ci_bootstrap_scan FILE sets ci_viol (W1/W2 messages) and ci_steps (count of shell: bash lines).
ci_bootstrap_scan() {
    local wf="$1" i k s ss se r name prev block dz key has_shell nst ns=0 jobid=0 cur=0 zfile=0
    local job_re='^(  )?[A-Za-z_][A-Za-z0-9_-]*:[[:space:]]*$'
    local step_re='^[[:space:]]*-[[:space:]]+(name|uses|run):'
    local name_re='^[[:space:]]*(-[[:space:]]+)?name:[[:space:]]*(.*)$'
    local run_re='^[[:space:]]*(-[[:space:]]+)?run:'
    local shell_any_re='^[[:space:]]*(-[[:space:]]+)?shell:'
    local shell_re='^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*["'"'"']?([^"'"'"']*[[:space:]/])?(bash|sh|dash|ksh)(["'"'"'[:space:]{]|$)'
    local defaults_re='^[[:space:]]*defaults:[[:space:]]*$'
    local zsh_re='^[[:space:]]*(-[[:space:]]+)?shell:[[:space:]]*zsh([[:space:]]|$)'
    local -a lines stepof lnjob st_start st_end st_job
    local -A zjob
    ci_viol=()
    ci_steps=0
    lines=("${(@f)$(<${wf})}")
    nst=${#lines}

    # Pass 1: job boundaries (a top-level or two-space key) and step starts
    # ("- name:", "- uses:" or "- run:"). stepof[i] is the step owning line i (0 = none).
    for (( i = 1; i <= nst; i++ )); do
        if [[ "${lines[i]}" =~ ${job_re} ]]; then
            (( jobid += 1 )); cur=0
        elif [[ "${lines[i]}" =~ ${step_re} ]]; then
            (( ns += 1 )); cur=${ns}
            st_start[ns]=${i}; st_job[ns]=${jobid}
        fi
        stepof[i]=${cur}; lnjob[i]=${jobid}
    done
    for (( i = 1; i <= nst; i++ )); do
        if (( stepof[i] )); then st_end[stepof[i]]=${i}; fi
    done

    # A defaults: block followed within 3 lines by shell: zsh makes zsh the default for the
    # whole file (defaults at column 0) or for its job (defaults indented inside a job).
    for (( i = 1; i <= nst; i++ )); do
        [[ "${lines[i]}" =~ ${defaults_re} ]] || continue
        for (( k = i + 1; k <= i + 3 && k <= nst; k++ )); do
            [[ "${lines[k]}" =~ ${zsh_re} ]] || continue
            if [[ "${lines[i]}" != [[:space:]]* ]]; then zfile=1; else zjob[${lnjob[i]}]=1; fi
            break
        done
    done

    # Pass 2: each step, from its own start line to the line before the next step or job.
    for (( s = 1; s <= ns; s++ )); do
        ss=${st_start[s]}; se=${st_end[s]}
        name=""
        for (( k = ss; k <= se; k++ )); do
            if [[ "${lines[k]}" =~ ${name_re} ]]; then
                name="${match[2]}"
                name="${name%%[[:space:]]#}"
                break
            fi
        done
        r=0
        for (( k = ss; k <= se; k++ )); do
            if [[ "${lines[k]}" =~ ${run_re} ]]; then r=${k}; break; fi
        done
        has_shell=0
        for (( k = ss; k <= se; k++ )); do
            if [[ "${lines[k]}" =~ ${shell_any_re} ]]; then has_shell=1; break; fi
        done
        for (( k = ss; k <= se; k++ )); do
            [[ "${lines[k]}" =~ ${shell_re} ]] || continue
            (( ci_steps += 1 ))
            if [[ "${name}" != "Install dependencies" ]]; then
                ci_viol+=("W1 ${wf}:${k} shell: bash or sh on step \"${name}\"; only an \"Install dependencies\" step may use bash or sh")
                continue
            fi
            block=""
            (( r )) && block="${(F)lines[r,se]}"
            if (( ! r )) || [[ "${block}" != *"apt-get install"* || "${block}" != *zsh* ]]; then
                ci_viol+=("W1 ${wf}:${k} \"Install dependencies\" step must install zsh with apt-get in its run: content")
            fi
            prev=""
            (( ss > 1 )) && prev="${lines[ss-1]}"
            if ! [[ "${prev}" =~ '^[[:space:]]*# Mandate C exception \(CI bootstrap\)' && "${prev}" == *"docs/governance/bash-exceptions.md"* ]]; then
                ci_viol+=("W2 ${wf}:${ss} no \"# Mandate C exception (CI bootstrap)\" comment directly above this step, citing docs/governance/bash-exceptions.md")
            fi
        done
        # A run: step with no shell: key uses the runner's default bash unless zsh is the default.
        key=${st_job[s]}
        dz=${zjob[${key}]:-0}
        if (( r && ! has_shell && ! zfile && ! dz )); then
            ci_viol+=("W4 ${wf}:${r} run: step \"${name}\" has no shell: key and would run in the runner's default bash; set shell: zsh {0}")
        fi
    done

    # Shell lines outside any step (a defaults: block or job-level key) are bash/sh too.
    for (( i = 1; i <= nst; i++ )); do
        (( stepof[i] == 0 )) || continue
        [[ "${lines[i]}" =~ ${shell_re} ]] || continue
        (( ci_steps += 1 ))
        ci_viol+=("W1 ${wf}:${i} shell: bash or sh outside any step (defaults or job level); only an \"Install dependencies\" step may use bash or sh")
    done
    return 0
}

test_start "CI bootstrap W1: shell: bash only on an Install dependencies step that installs zsh"
typeset w1_bad=0 ci_wf ci_v
for ci_wf in .github/workflows/*.yml; do
    ci_bootstrap_scan "${ci_wf}"
    for ci_v in "${ci_viol[@]}"; do
        [[ "${ci_v}" == W1* ]] || continue
        test_fail "bash/sh step outside the CI bootstrap rule" "${ci_v#W1 }"
        w1_bad=1
    done
done
(( w1_bad )) || test_pass "every shell: bash step is an Install dependencies step that installs zsh"

test_start "CI bootstrap W2: each Install dependencies bash step carries the exception comment"
typeset w2_bad=0
for ci_wf in .github/workflows/*.yml; do
    ci_bootstrap_scan "${ci_wf}"
    for ci_v in "${ci_viol[@]}"; do
        [[ "${ci_v}" == W2* ]] || continue
        test_fail "missing CI bootstrap exception comment" "${ci_v#W2 }"
        w2_bad=1
    done
done
(( w2_bad )) || test_pass "every bootstrap step has the Mandate C exception comment above it"

test_start "CI bootstrap W3: the allowlist table has a row per workflow with bash steps, and each row matches its file"
typeset w3_bad=0 w3_k w3_found w3_ln
typeset -a w3_lines
for ci_wf in .github/workflows/*.yml; do
    ci_bootstrap_scan "${ci_wf}"
    (( ci_steps )) || continue
    w3_found=0
    for (( w3_k = 1; w3_k <= ${#al_script}; w3_k++ )); do
        [[ "${al_script[w3_k]}" == ".github/workflows/${ci_wf:t}" ]] && w3_found=1
    done
    if (( ! w3_found )); then
        test_fail "workflow with shell: bash steps has no row in the table" "${ci_wf}"
        w3_bad=1
    fi
done
for (( w3_k = 1; w3_k <= ${#al_script}; w3_k++ )); do
    [[ "${al_script[w3_k]}" == .github/workflows/* ]] || continue
    w3_found=0
    if [[ -f "${al_script[w3_k]}" ]]; then
        w3_lines=("${(@f)$(<${al_script[w3_k]})}")
        for w3_ln in "${w3_lines[@]}"; do
            [[ "${w3_ln}" == *"${al_match[w3_k]}"* ]] && { w3_found=1; break; }
        done
    fi
    if (( ! w3_found )); then
        test_fail "table row matches no line of its workflow file" "${al_script[w3_k]} :: ${al_match[w3_k]}"
        w3_bad=1
    fi
done
(( w3_bad )) || test_pass "every workflow with bash steps has a table row, and every workflow row matches its file"

test_start "CI bootstrap self-check: the W1 check reports a bash step named Run yamllint"
typeset ci_tmp ci_hit=0
ci_tmp="$(mktemp -d)" || exit 1
print -rl -- "jobs:" "  lint:" "    steps:" "      - name: Run yamllint" "        shell: bash" "        run: yamllint ." > "${ci_tmp}/wf.yml"
ci_bootstrap_scan "${ci_tmp}/wf.yml"
for ci_v in "${ci_viol[@]}"; do
    [[ "${ci_v}" == "W1 ${ci_tmp}/wf.yml:5 "* ]] && ci_hit=1
done
rm -rf -- "${ci_tmp}"
if (( ci_hit )); then test_pass "the check reports Run yamllint (wf.yml:5) as a bash step outside Install dependencies"
else test_fail "self-check" "W1 did not report the Run yamllint bash step"; fi

test_start "CI bootstrap W4: every run: step sets a shell or inherits zsh from a defaults block"
typeset w4_bad=0
for ci_wf in .github/workflows/*.yml; do
    ci_bootstrap_scan "${ci_wf}"
    for ci_v in "${ci_viol[@]}"; do
        [[ "${ci_v}" == W4* ]] || continue
        test_fail "run: step with no shell: key" "${ci_v#W4 }"
        w4_bad=1
    done
done
(( w4_bad )) || test_pass "every run: step sets shell: zsh or inherits zsh from a defaults block"

# ci_sc_check LABEL FILE PREFIX: the scan must report a violation starting with PREFIX.
ci_sc_check() {
    local label="$1" file="$2" want="$3" v found=0
    test_start "CI bootstrap self-check: ${label}"
    ci_bootstrap_scan "${file}"
    for v in "${ci_viol[@]}"; do
        [[ "${v}" == "${want}"* ]] && found=1
    done
    if (( found )); then test_pass "${label} is reported (${want})"
    else test_fail "self-check" "${label}: the scan did not report ${want}"; fi
}

typeset ci_sc_tmp
ci_sc_tmp="$(mktemp -d)" || exit 1
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" "        shell: /bin/bash" "        run: make" > "${ci_sc_tmp}/abs.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: "bash"' "        run: make" > "${ci_sc_tmp}/quoted.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: sh -e {0}' "        run: make" > "${ci_sc_tmp}/sh-args.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" "        run: make" > "${ci_sc_tmp}/noshell.yml"
print -rl -- \
    "jobs:" \
    "  lint:" \
    "    steps:" \
    "      - uses: actions/checkout@v4" \
    "      # Mandate C exception (CI bootstrap): see docs/governance/bash-exceptions.md" \
    "      - name: Install dependencies" \
    "        shell: bash" \
    "        run: |" \
    "          sudo apt-get update" \
    "          sudo apt-get install -y zsh" \
    "      - name: Run lint" \
    "        shell: zsh {0}" \
    "        run: make lint" > "${ci_sc_tmp}/clean.yml"

ci_sc_check "shell: /bin/bash on a build step" "${ci_sc_tmp}/abs.yml" "W1 ${ci_sc_tmp}/abs.yml:5 "
ci_sc_check 'shell: "bash" (quoted) on a build step' "${ci_sc_tmp}/quoted.yml" "W1 ${ci_sc_tmp}/quoted.yml:5 "
ci_sc_check "shell: sh -e {0} on a build step" "${ci_sc_tmp}/sh-args.yml" "W1 ${ci_sc_tmp}/sh-args.yml:5 "
ci_sc_check "run: step with no shell: key" "${ci_sc_tmp}/noshell.yml" "W4 ${ci_sc_tmp}/noshell.yml:5 "
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: /usr/bin/env bash {0}' "        run: make" > "${ci_sc_tmp}/env-bash.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: env bash' "        run: make" > "${ci_sc_tmp}/env-bare.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: bash # comment' "        run: make" > "${ci_sc_tmp}/bash-comment.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: zsh {0}' "        run: make" > "${ci_sc_tmp}/zsh-args.yml"
print -rl -- "jobs:" "  build:" "    steps:" "      - name: Run build" '        shell: /usr/bin/env zsh {0}' "        run: make" > "${ci_sc_tmp}/env-zsh.yml"
ci_sc_check "shell: /usr/bin/env bash {0} (env wrapper)" "${ci_sc_tmp}/env-bash.yml" "W1 ${ci_sc_tmp}/env-bash.yml:5 "
ci_sc_check "shell: env bash (bare env wrapper)" "${ci_sc_tmp}/env-bare.yml" "W1 ${ci_sc_tmp}/env-bare.yml:5 "
ci_sc_check "shell: bash # comment" "${ci_sc_tmp}/bash-comment.yml" "W1 ${ci_sc_tmp}/bash-comment.yml:5 "

# ci_sc_absent LABEL FILE: the scan must report nothing for FILE.
ci_sc_absent() {
    local label="$1" file="$2"
    test_start "CI bootstrap self-check: ${label}"
    ci_bootstrap_scan "${file}"
    if (( ${#ci_viol} )); then test_fail "${label}" "reported: ${(j:; :)ci_viol}"
    else test_pass "${label} is not reported"; fi
}
ci_sc_absent "shell: zsh {0} is not bash" "${ci_sc_tmp}/zsh-args.yml"
ci_sc_absent "shell: /usr/bin/env zsh {0} is not bash" "${ci_sc_tmp}/env-zsh.yml"

test_start "CI bootstrap self-check: a clean bootstrap (exception comment, then zsh steps) is not reported"
ci_bootstrap_scan "${ci_sc_tmp}/clean.yml"
if (( ${#ci_viol} )); then test_fail "clean bootstrap" "reported: ${(j:; :)ci_viol}"
else test_pass "clean bootstrap is not reported"; fi
rm -rf -- "${ci_sc_tmp}"

echo "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
(( TESTS_FAILED == 0 ))
