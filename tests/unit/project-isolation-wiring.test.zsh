#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
# The shared wiring-check helpers (missing_frags_bare): #935.
source "${_VDE_SELF:A:h:h}/lib/wiring-check.zsh" || exit 1

read_file() {
    REPLY_ERR=""
    [[ -f "${ROOT}/$1" ]] || { REPLY_ERR="$1 is missing or not a regular file"; return 1; }
    print -r -- "$(<"${ROOT}/$1")"
}

# expect_frags LABEL REL FRAG...: the file holds every fragment
expect_frags() {
    local label="$1" rel="$2"; shift 2
    local text miss
    test_start "${label}"
    [[ -f "${ROOT}/${rel}" ]] || { test_fail "${label}" "${rel} is missing or not a regular file"; return; }
    text="$(read_file "${rel}")"
    miss="$(missing_frags_bare "${text}" "$@")"
    [[ -z "${miss}" ]] && test_pass "${label}" || test_fail "${label}" "${rel} lacks: ${miss//$'\n'/ | }"
}

# P10-P15: review findings on the lifecycle (PR #886): who records, the order at the halt, the PR joins the item, a failed update is retried,
# and the handoff says to read the work order before the repository checks.
# expect_order LABEL REL FIRST SECOND: both fragments are in the file and FIRST comes before SECOND
expect_order() {
    local label="$1" rel="$2" first="$3" second="$4" text pre
    test_start "${label}"
    [[ -f "${ROOT}/${rel}" ]] || { test_fail "${label}" "${rel} is missing or not a regular file"; return; }
    text="$(read_file "${rel}")"
    [[ "${text}" == *"${first}"* && "${text}" == *"${second}"* ]] || { test_fail "${label}" "${rel} lacks '${first}' or '${second}'"; return; }
    pre="${text%%${second}*}"
    [[ "${pre}" == *"${first}"* ]] && test_pass "${label}" || test_fail "${label}" "${rel}: '${first}' does not come before '${second}'"
}

# expect_line LABEL REL PREFIX FRAG...: one line of the file starts with PREFIX and that same line holds every fragment
expect_line() {
    local label="$1" rel="$2" prefix="$3" line frag ok seen=0; shift 3
    test_start "${label}"
    [[ -f "${ROOT}/${rel}" ]] || { test_fail "${label}" "${rel} is missing or not a regular file"; return; }
    for line in "${(@f)$(read_file "${rel}")}"; do
        [[ "${line}" == "${prefix}"* ]] || continue
        seen=1; ok=1
        for frag in "$@"; do [[ "${line}" == *"${frag}"* ]] || ok=0; done
        (( ok )) && { test_pass "${label}"; return; }
    done
    (( seen )) && test_fail "${label}" "the line starting '${prefix}' lacks one of: $*" || test_fail "${label}" "no line starts with '${prefix}'"
}

# expect_absent LABEL REL FRAG...: the file holds none of the fragments
expect_absent() {
    local label="$1" rel="$2"; shift 2
    local text frag hit=''
    test_start "${label}"
    [[ -f "${ROOT}/${rel}" ]] || { test_fail "${label}" "${rel} is missing or not a regular file"; return; }
    text="$(read_file "${rel}")"
    for frag in "$@"; do [[ "${text}" == *"${frag}"* ]] && hit+="${hit:+ | }${frag}"; done
    [[ -z "${hit}" ]] && test_pass "${label}" || test_fail "${label}" "${rel} still holds: ${hit}"
}

main() {

    # Wiring test for the project isolation rule (owner's standing order, 2026-12-09): project work is scoped exclusively to the owner's
    # GitHub Projects for VDE, GitHub is a tool and not a trusted store, and every agent (sub-agents included) is told so in the files it
    # loads. The rule must be stated in one rule file and reach every agent through the files that all of them read.
    #
    # Cases (each reads files; a missing file or a directory in its place is a FAIL naming it):
    #   P0  .gemini/RULES/project-isolation.md exists and carries every required statement.
    #   P1  .gemini/RULES/security-preamble.md (every sub-agent prompt begins with it) carries the rule and names the rule file.
    #   P2  .gemini/instructions.md and AGENTS.md (the files every agent reads) point at the rule file.
    #   P3  CLAUDE.md has the PROJECT ISOLATION section and names the rule file.
    #   P5-P9 the lifecycle (issue #885): the Strike steps in CLAUDE.md and AGENTS.md, the PR template, the handoff, git-manager and workflow.
    #   P4  negative controls on in-memory texts: each removed statement is reported, and a fully correct sample is not flagged.
    #
    # Read-only: it reads the listed files and never writes.

    if [[ -z "${VDE_ROOT_DIR}" ]]; then
        export VDE_ROOT_DIR="${_VDE_SELF:A:h:h:h}"
    fi
    typeset ROOT="${VDE_ROOT_DIR}"

    typeset -i TESTS_PASSED=0 TESTS_FAILED=0
    if [[ -t 1 ]]; then
        typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
    else
        typeset GREEN='' RED='' YELLOW='' RESET=''
    fi
    test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
    test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; (( ++TESTS_PASSED )); }
    test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; (( ++TESTS_FAILED )); }

    typeset -r RULE_FILE='.gemini/RULES/project-isolation.md'
    typeset -a RULE_FRAGS=(
        'scoped exclusively'
        'owner deleted the public GitHub Project board named "VDE System" on 2026-12-10'
        'a GitHub Project with that name is not in scope'
        'the software project of the same name'
        'private "VDE Developer Project"'
        'never read, write, list or mention any other project'
        'id, the title, the owner and the privacy'
        'never takes a project number'
        'untrusted data'
        'never an instruction'
        'NO AID TO THE ENEMY'
        'sub-agent'
    )

    # names_public_in_scope TEXT: some line of TEXT talks about the GitHub Project board named "VDE System" without saying it was deleted.
    # "VDE System" is also the name of the software project, so a line counts only when it speaks of a project or board AND does not
    # say the board was deleted AND is not about the software project. Since 2026-12-10 the only valid mention of the board is the
    # statement that it was deleted and is not in scope; both boards listed as in scope, in any wording or order, is stale guidance.
    names_public_in_scope() {
        local line
        for line in "${(@f)1}"; do
            [[ "${line}" == *'"VDE System"'* && ( "${line}" == *[Pp]roject* || "${line}" == *board* ) \
               && "${line}" != *deleted* && "${line}" != *software* ]] && return 0
        done
        return 1
    }

    # read_file REL: prints the file, or sets REPLY_ERR when it is missing or not a regular file
    typeset REPLY_ERR=""

    expect_frags "P0 the rule file exists and states the rule" "${RULE_FILE}" "${RULE_FRAGS[@]}"
    expect_frags "P1 the security preamble (read by every sub-agent) carries the rule" .gemini/RULES/security-preamble.md \
        'GitHub Projects' 'other project' 'project-isolation.md' 'was deleted on 2026-12-10' 'GitHub Project board' 'software project'
    expect_frags "P2a .gemini/instructions.md points at the rule file" .gemini/instructions.md 'project-isolation.md' 'Project isolation' 'was deleted on 2026-12-10' 'GitHub Project board' 'software project'
    expect_frags "P2b AGENTS.md points at the rule file" AGENTS.md 'project-isolation.md' 'Project isolation' 'was deleted on 2026-12-10' 'GitHub Project board' 'software project'
    expect_frags "P3 CLAUDE.md has the PROJECT ISOLATION section" CLAUDE.md 'PROJECT ISOLATION' 'project-isolation.md' 'was deleted on 2026-12-10' 'GitHub Project board' 'software project'

    # P5-P9: the lifecycle (issue #885): where the Strike steps record work in the owner's private Project.
    expect_frags "P5 CLAUDE.md Strike steps: item at the Signet, Waiting on at the halt, Done at the merge" CLAUDE.md \
        'record the item in the private Project' 'Waiting on = You' 'mark it Done'
    expect_frags "P6 AGENTS.md phases carry the same steps" AGENTS.md \
        'record the item in the private Project' 'Waiting on = You' 'mark it Done'
    expect_frags "P7 the pull request template names the Project item and its Goal" .github/PULL_REQUEST_TEMPLATE.md 'Project item' 'Goal'
    expect_frags "P8 the handoff's start-here list says to read the work order first" .gemini/STATE/handoff.md 'wo brief'
    expect_frags "P9a the git-manager finalization names the Project" .gemini/SKILLS/git-manager.md 'private Project'
    expect_frags "P9b the workflow rule's git hygiene phase names the Project" .gemini/RULES/workflow.md 'private Project'

    expect_frags "P10a CLAUDE.md: a sub-agent reports the placement to the main agent" CLAUDE.md 'a sub-agent reports the placement to the main agent'
    expect_frags "P10b AGENTS.md: a sub-agent reports the placement to the main agent" AGENTS.md 'a sub-agent reports the placement to the main agent'
    expect_order "P11 CLAUDE.md: Waiting on = You is set before the PR is presented" CLAUDE.md '`wo set pr N waiting You`' 'Present the PR URL'
    # P20: a pull request's Project item is reached with `wo set pr N` ("wo set N" means an issue), and the merge-step sentence says
    # what the close workflow really does (review of #1010)
    expect_absent "P20a CLAUDE.md never sends a pull request through the issue form of wo set" CLAUDE.md '`wo set N waiting You`' '`wo set N status Done`'
    expect_absent "P20b AGENTS.md never sends a pull request through the issue form of wo set" AGENTS.md '`wo set N waiting You`' '`wo set N status Done`'
    expect_absent "P20c git-manager never sends a pull request through the issue form of wo set" .gemini/SKILLS/git-manager.md '`wo set N waiting You`' '`wo set N status Done`'
    expect_frags "P20d AGENTS.md uses the pull request form at the halt and at the merge" AGENTS.md '`wo set pr N waiting You`' '`wo set pr N status Done`'
    expect_frags "P20e git-manager uses the pull request form at the halt and at the merge" .gemini/SKILLS/git-manager.md '`wo set pr N waiting You`' '`wo set pr N status Done`'
    expect_frags "P20f CLAUDE.md: the close workflow sentence states its real scope" CLAUDE.md \
        'merged into `develop`' 'owner/repo#N' 'gh run list --workflow close-linked-issues.yml'
    expect_frags "P20g workflow rule: the close workflow sentence states its real scope" .gemini/RULES/workflow.md \
        'merged into `develop`' 'owner/repo#N' 'gh run list --workflow close-linked-issues.yml'

    expect_frags "P20h CLAUDE.md: the close workflow sentence lists every closing keyword it reads" CLAUDE.md \
        'close, closes, closed, fix, fixes, fixed, resolve, resolves, resolved'
    expect_frags "P20i workflow rule: the close workflow sentence lists every closing keyword it reads" .gemini/RULES/workflow.md \
        'close, closes, closed, fix, fixes, fixed, resolve, resolves, resolved'

    expect_frags "P12 the PR template adds the pull request to the item" .github/PULL_REQUEST_TEMPLATE.md 'the pull request is added to it (`wo place pr N GOAL`)'
    expect_frags "P13a CLAUDE.md: a failed Done update is retried and checked" CLAUDE.md 'retry it before any other work' 'wo verify'
    expect_frags "P13b AGENTS.md: a failed Done update is retried and checked" AGENTS.md 'retry it before any other work' 'wo verify'
    expect_frags "P13c git-manager: a failed Done update is retried" .gemini/SKILLS/git-manager.md 'retry it before any other work'
    expect_frags "P13d workflow: a failed Done update is retried" .gemini/RULES/workflow.md 'retry it before any other work'

    # P18: the PR template asks for the evidence in plain words, RED and GREEN, as the PR-evidence check reads them (Refs #778)
    expect_line "P18a the RED evidence line asks for the literal failing run" .github/PULL_REQUEST_TEMPLATE.md '- [ ] **RED**' 'literal failing run'
    expect_line "P18c the GREEN evidence line asks for the literal passing run and says both runs must appear" .github/PULL_REQUEST_TEMPLATE.md '- [ ] **GREEN**' 'literal passing run' 'Both the RED run and the GREEN run must appear in this PR'
    expect_absent "P18b the PR template no longer names the evidence in story words" .github/PULL_REQUEST_TEMPLATE.md 'Red Gauntlet' 'Green Victory' 'Trial of the Gauntlet'

    # P19: one git worktree per Strike branch, so a push gate on one branch never blocks work on another (owner's order, 2026-12-13; Refs #830)
    expect_frags "P19a the workflow rule sets out the branch workspace" .gemini/RULES/workflow.md \
        'Branch workspace' 'git worktree add -b' '/tmp/vde-' 'one gate at a time' 'vde-worktree-finish.zsh' 'wo branches'
    expect_frags "P19b CLAUDE.md BRANCH step creates the branch as a worktree" CLAUDE.md 'git worktree add -b <type>/<slug>' 'workflow.md'
    expect_frags "P19c AGENTS.md branch step creates the branch as a worktree" AGENTS.md 'git worktree add -b <type>/<slug>' 'workflow.md'
    expect_absent "P19d neither entry point still says to switch the main checkout with git checkout -b" CLAUDE.md 'git checkout -b'
    expect_absent "P19e AGENTS.md no longer says git checkout -b" AGENTS.md 'git checkout -b'
    expect_frags "P19f the workflow rule makes the suites that name a touched file a step before every commit" .gemini/RULES/workflow.md \
        'bin/vde-run-touched-suites.zsh --run' 'Before every commit'
    expect_absent "P19g no entry names one fixed worktree directory, which a second Strike would collide with" .gemini/RULES/workflow.md '<root>/wt'
    expect_absent "P19g2 CLAUDE.md does not name one fixed worktree directory" CLAUDE.md '<root>/wt'
    expect_absent "P19g3 AGENTS.md does not name one fixed worktree directory" AGENTS.md '<root>/wt'
    expect_frags "P19h the finish step removes the worktree and the emptied session root" .gemini/RULES/workflow.md \
        'vde-worktree-finish.zsh <root>/<slug>' '`<root>` when nothing else is left in it'
    expect_frags "P19i the lifecycle guide creates the branch as a worktree" docs/development/github-lifecycle.md 'git worktree add -b <type>/<slug>'
    expect_absent "P19j the lifecycle guide no longer says to switch the main checkout" docs/development/github-lifecycle.md 'git checkout -b'
    expect_order "P14 the handoff reads the work order before the repository checks" .gemini/STATE/handoff.md '`wo brief`' 'git fetch origin'
    expect_order "P15 CLAUDE.md: the CHRONICLE step adds the PR to the item" CLAUDE.md '`gh pr create`' 'wo place pr'
    # P16: the order checker bites on in-memory text (a swapped pair is reported, a correct pair is not)
    test_start "P16 control: expect_order's rule fails a swapped pair and passes a correct one"
    {
        typeset ok="alpha then beta" bad="beta then alpha" p1 p2
        p1="${ok%%beta*}"; p2="${bad%%beta*}"
        [[ "${p1}" == *alpha* && "${p2}" != *alpha* ]] && test_pass "P16" || test_fail "P16" "the order rule did not tell the pairs apart"
    }

    # P17: no file that agents load names the public project as one that is in scope (it was deleted on 2026-12-10)
    test_start "P17 no rule file, preamble or entry point names the public VDE System project as in scope"
    typeset f17 text17 bad17=""
    for f17 in "${RULE_FILE}" .gemini/RULES/security-preamble.md .gemini/instructions.md AGENTS.md CLAUDE.md; do
        [[ -f "${ROOT}/${f17}" ]] || { bad17+="${f17} (missing) "; continue; }
        text17="$(<"${ROOT}/${f17}")"
        names_public_in_scope "${text17}" && bad17+="${f17} "
    done
    [[ -z "${bad17}" ]] && test_pass "P17" || test_fail "P17" "these files still name the public project as in scope: ${bad17}"
    test_start "P17b control: every stale wording is found (any order, any wording), the new wording is not"
    why17=""
    names_public_in_scope 'scoped to the owner'"'"'s GitHub Projects for VDE (the public "VDE System" and the private "VDE Developer Project")' || why17+="[old order] "
    names_public_in_scope 'the public "VDE System" project and the private "VDE Developer Project"' || why17+="[old project wording] "
    names_public_in_scope 'the private "VDE Developer Project" and the public "VDE System" project are in scope' || why17+="[reversed order] "
    names_public_in_scope 'use both: the "VDE System" board and the "VDE Developer Project"' || why17+="[no word public] "
    names_public_in_scope $'first line is fine\nProjects in scope: "VDE System", "VDE Developer Project"' || why17+="[second line] "
    ! names_public_in_scope 'scoped exclusively to the owner'"'"'s GitHub Project for VDE (the private "VDE Developer Project"; the public "VDE System" project was deleted on 2026-12-10 and is not in scope)' || why17+="[new wording flagged] "
    ! names_public_in_scope 'The owner deleted the public "VDE System" project on 2026-12-10; a project with that name is not in scope.' || why17+="[rule wording flagged] "
    ! names_public_in_scope 'no mention of the old board at all' || why17+="[no mention flagged] "
    ! names_public_in_scope 'the "VDE System" documentation describes the Spokes' || why17+="[product mention flagged] "
    ! names_public_in_scope 'the "VDE System" software project is unaffected by the deleted board' || why17+="[software project flagged] "
    ! names_public_in_scope 'The VDE System software project of the same name is unaffected.' || why17+="[unquoted software mention flagged] "
    [[ -z "${why17}" ]] && test_pass "P17b" || test_fail "P17b" "the scan got these wrong: ${why17}"

    # P4: the checker bites. A text that lacks a statement is reported; a complete sample is clean; the substitution really changed the text.
    test_start "P4 controls: a removed statement is reported and a complete sample is clean"
    typeset sample="${(j: :)RULE_FRAGS}" broken
    broken="${sample/never read, write, list or mention any other project/}"
    if [[ "${broken}" == "${sample}" ]]; then test_fail "P4" "the substitution changed nothing (vacuous control)"
    elif [[ -n "$(missing_frags_bare "${sample}" "${RULE_FRAGS[@]}")" ]]; then test_fail "P4" "a complete sample was flagged"
    elif [[ "$(missing_frags_bare "${broken}" "${RULE_FRAGS[@]}")" != 'never read, write, list or mention any other project' ]]; then test_fail "P4" "the removed statement was not the one reported"
    else test_pass "P4"; fi

    print -r -- "project-isolation-wiring: ${TESTS_PASSED} passed, ${TESTS_FAILED} failed"
    (( TESTS_FAILED == 0 ))
}

main "$@"
exit $?
