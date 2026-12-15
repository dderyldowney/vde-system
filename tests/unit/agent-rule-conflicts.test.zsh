#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: the agent files do not contradict each other or name things that do not exist (Refs #782).
#
# An agent that works from the repository alone follows whatever file it happens to read. Each AC pair pins one
# contradiction: the old wording is gone and the wording that replaces it is there. AE checks that every test file and
# every /command the agent files name exists. Read-only.

typeset ROOT="${0:A:h:h:h}"
typeset TESTS_PASSED=0 TESTS_FAILED=0
if [[ -t 1 ]]; then
    typeset GREEN='\033[0;32m' RED='\033[0;31m' YELLOW='\033[0;33m' RESET='\033[0m'
else
    typeset GREEN='' RED='' YELLOW='' RESET=''
fi
test_start() { print -P "${YELLOW}[TEST]${RESET} $1"; }
test_pass()  { print -P "${GREEN}[PASS]${RESET} $1"; TESTS_PASSED=$(( TESTS_PASSED + 1 )); }
test_fail()  { print -n -P "${RED}[FAIL]${RESET} "; print -r -- "$1: $2"; TESTS_FAILED=$(( TESTS_FAILED + 1 )); }

# check_gone / check_present ID "file|phrase"...: a missing file is a FAIL, never a silent pass.
check_gone() {
    local id="$1" entry file phrase
    shift
    for entry in "$@"; do
        file="${entry%%|*}"; phrase="${entry#*|}"
        test_start "${id}: ${file} no longer says: ${phrase}"
        if [[ ! -f "${ROOT}/${file}" ]]; then test_fail "${id} ${file}" "the file is missing"
        elif grep -q -i -F -- "${phrase}" "${ROOT}/${file}"; then test_fail "${id} ${file}" "still says: ${phrase}"
        else test_pass "${id} ${file}: ${phrase}"; fi
    done
}
check_present() {
    local id="$1" entry file phrase
    shift
    for entry in "$@"; do
        file="${entry%%|*}"; phrase="${entry#*|}"
        test_start "${id}: ${file} says: ${phrase}"
        if grep -q -F -- "${phrase}" "${ROOT}/${file}"; then test_pass "${id} ${file}: ${phrase}"
        else test_fail "${id} ${file}" "the sentence is missing: ${phrase}"; fi
    done
}

# agent_files: every file that gives an agent instructions.
agent_files() {
    reply=(CLAUDE.md AGENTS.md .gemini/instructions.md .gemini/STATE/handoff.md "${ROOT}"/.gemini/(RULES|SKILLS|COMMANDS)/*.md(N))
    reply=("${reply[@]#${ROOT}/}")
}

check_named_things_exist() {
    local file word
    local -a missing_paths missing_cmds reply
    agent_files
    for file in "${reply[@]}"; do
        for word in ${(f)"$(grep -o -E 'tests/[A-Za-z0-9_./-]+\.(feature|zsh|py)' "${ROOT}/${file}")"}; do
            [[ -e "${ROOT}/${word}" ]] || missing_paths+=("${file} -> ${word}")
        done
        for word in ${(f)"$(grep -o -E '`/(vde|yume)-[a-z-]*[a-z]' "${ROOT}/${file}")"}; do
            word="${word#\`/}"
            [[ -f "${ROOT}/.gemini/COMMANDS/${word}.md" || -f "${ROOT}/.gemini/SKILLS/${word}.md" ]] \
                || missing_cmds+=("${file} -> /${word}")
        done
    done
    test_start "AE1: every test file an agent file names exists"
    if (( ${#missing_paths} == 0 )); then test_pass "AE1"; else test_fail "AE1" "${(j:; :)${(@u)missing_paths}}"; fi
    test_start "AE2: every /vde- and /yume- command an agent file names exists"
    if (( ${#missing_cmds} == 0 )); then test_pass "AE2"; else test_fail "AE2" "${(j:; :)${(@u)missing_cmds}}"; fi
}

main() {
    local -a gone=(
        # a test run must not stop containers it did not start
        ".gemini/SKILLS/tester.md|xargs -r docker stop"
        ".gemini/SKILLS/tester.md|only the names that are new"
        # local tools are never a violation (AGENTS.md)
        ".gemini/RULES/constraints.md|Use MCP services BEFORE internal/local commands"
        ".gemini/RULES/failure_patterns.md|MCP services first"
        # commit messages carry the literal RED and GREEN runs
        ".gemini/RULES/token_economy.md|Short commits: 1 subject line"
        ".gemini/RULES/token_economy.md|the literal RED and GREEN runs"
        # the owner's evidence format is its own change: the rules say where the evidence goes, not what a commit holds
        # the build cache is not pruned by hand (#858), and scratch is removed
        # #778 is closed (2026-12-15, #928): no state file may still say it stays open
        ".gemini/STATE/MEMORY.md|#778 stays open"
        ".gemini/STATE/session_handover.md|#778 stays open"
        ".gemini/STATE/handoff.md|#778 stays open"
        "plans/session_handover_remediation.md|#778 stays open"
        # the refactor question is ruled (2026-12-15) and the third ruleset exists
        ".gemini/RULES/workflow.md|is the owner's open decision"
        ".gemini/STATE/handoff.md|two repository rulesets"
        ".gemini/STATE/MEMORY.md|two repository rulesets"
        ".gemini/STATE/session_handover.md|two repository rulesets"
        "plans/session_handover_remediation.md|two repository rulesets"
        ".gemini/STATE/handoff.md|docker builder prune"
        ".gemini/STATE/handoff.md|inside the scratchpad and leave it"
        # nothing is written inside the project for debugging, and nothing is staged wholesale
        ".gemini/RULES/cleanup.md|DEBUG_LOG"
        ".gemini/RULES/cleanup.md|git checkout [files]"
        ".gemini/RULES/efficiency.md|DEBUG_LOG"
        ".gemini/COMMANDS/vde-commit.md|DEBUG_LOG"
        ".gemini/COMMANDS/vde-commit.md|git add ."
        ".gemini/COMMANDS/vde-commit.md|1.  **Stage**"
        ".gemini/COMMANDS/vde-commit.md|(\`.gemini/RULES/scratch.md\`)"
        ".gemini/RULES/cleanup.md|(\`.gemini/RULES/scratch.md\`)"
        ".gemini/COMMANDS/vde-enforce.md|parallel swarms"
        "AGENTS.md|(\`gh issue view/list\`, \`gh pr view/list\`)"
        # an unverified statement is labelled, not forbidden
        ".gemini/RULES/efficiency.md|Do not use tentative language"
        ".gemini/RULES/throttle.md|Avoid Tentative Language"
        # helpers that do not exist
        ".gemini/RULES/tools_mcp.md|yume-"
        ".gemini/RULES/fake_tests.md|yume-"
        ".gemini/RULES/workflow.md|yume--"
        "AGENTS.md|yume-"
        # an open configuration gap and an unverified claim stay out of public text; the refactor question is the owner's
        ".gemini/STATE/handoff.md|\`stable\` is not covered"
        ".gemini/STATE/handoff.md|should also refuse deletion"
        ".gemini/STATE/handoff.md|refused for every account"
        ".gemini/RULES/workflow.md|Never invent a failing run"
        ".gemini/RULES/workflow.md|is refused by the guards"
        # no standing permission to open issues or pull requests
        "AGENTS.md|PRE-AUTHORIZED"
    )
    local -a present=(
        ".gemini/SKILLS/tester.md|only the containers this run started"
        ".gemini/RULES/constraints.md|using a local tool is never a violation"
        ".gemini/RULES/failure_patterns.md|using a local tool is never a violation"
        ".gemini/RULES/token_economy.md|where docs/development/testing.md says"
        ".gemini/RULES/cleanup.md|the rule is in \`.gemini/RULES/scratch.md\`"
        ".gemini/COMMANDS/vde-commit.md|Stage each changed file by name"
        ".gemini/COMMANDS/vde-commit.md|1.  **Clean**"
        ".gemini/COMMANDS/vde-commit.md|the rule is in \`.gemini/RULES/scratch.md\`"
        ".gemini/COMMANDS/vde-enforce.md|only when a swarm is worth the helper's measured cost"
        ".gemini/COMMANDS/vde-test.md|agent instruction file"
        ".gemini/SKILLS/tester.md|only containers you know this run started"
        ".gemini/SKILLS/tester.md|\`_cleanup_feature_containers\`"
        "AGENTS.md|\`gh issue list --json\`"
        "AGENTS.md|Execute \`gh issue create\` with the User's go-ahead"
        "AGENTS.md|Signet OPEN with Issue number confirmed (opened with the User's go-ahead)"
        ".gemini/RULES/efficiency.md|label it unverified"
        ".gemini/RULES/throttle.md|label it unverified"
        "AGENTS.md|only with the User's go-ahead"
    )
    # AC3: the rules the process depends on are written in the repository, not only in an agent's memory (Refs #782).
    local -a written=(
        ".gemini/RULES/workflow.md|approve merging #N at head <sha8>"
        ".gemini/RULES/workflow.md|A bare \"merge\""
        ".gemini/RULES/workflow.md|Hold while any check is pending or has failed"
        ".gemini/RULES/workflow.md|approved head is on the remote"
        ".gemini/RULES/workflow.md|Set Waiting on to You before the halt"
        ".gemini/RULES/workflow.md|zsh script file that sets \`SHA\`, \`SUBJECT\` and \`BODY\`"
        ".gemini/RULES/workflow.md|\`wo verify\`"
        ".gemini/RULES/workflow.md|fast-forward the main checkout"
        ".gemini/RULES/workflow.md|bin/vde-check-pr-evidence.zsh"
        ".gemini/RULES/workflow.md|passing characterization run"
        ".gemini/RULES/workflow.md|refresh the counts"
        ".gemini/RULES/workflow.md|prove each finding before you fix it"
        ".gemini/RULES/workflow.md|after the remote head shows the fix"
        ".gemini/RULES/workflow.md|read each FAIL line"
        ".gemini/RULES/workflow.md|a backtick inside double quotes runs a command"
        ".gemini/RULES/workflow.md|has no mutant"
        ".gemini/RULES/workflow.md|amend a commit that is not pushed"
        ".gemini/STATE/handoff.md|Ask which existing issue"
        ".gemini/STATE/handoff.md|A suggestion from the owner is a hypothesis"
        ".gemini/STATE/handoff.md|Say so before you skip a step the owner approved"
        ".gemini/STATE/handoff.md|no money amounts in public text"
        ".gemini/STATE/handoff.md|wo found"
        ".gemini/STATE/handoff.md|counts a skipped job as a success"
        ".gemini/STATE/handoff.md|three repository rulesets"
        ".gemini/STATE/handoff.md|its alias workflow still force-pushes it"
        ".gemini/STATE/handoff.md|deployed within the test suite in its appropriate place"
        ".gemini/STATE/handoff.md|Done, Waiting on you, Next"
        ".gemini/RULES/workflow.md|Owner's ruling, 2026-12-15"
        ".gemini/RULES/workflow.md|never present a made-up failing run"
        ".gemini/RULES/workflow.md|RED: not applicable (refactor)"
        ".github/PULL_REQUEST_TEMPLATE.md|For a behaviour-preserving refactor"
        ".gemini/RULES/testing-preamble.md|A behaviour-preserving refactor has no failing output"
        "docs/development/testing.md|has no failing run to show"
        ".gemini/STATE/handoff.md|counts toward the two only after the baseline is deployed"
        "docs/governance/vde-spec.md|The one exception is the stable alias"
        "docs/governance/vde-spec.md|force-pushes stable to the tip of main"
        ".gemini/RULES/workflow.md|\`wo set N waiting You\` for an issue"
        ".gemini/RULES/workflow.md|or mergeability is UNKNOWN"
        ".gemini/RULES/workflow.md|whose head branch is in this repository"
        ".gemini/RULES/workflow.md|never write a title into the script text"
        ".gemini/RULES/workflow.md|write [REDACTED] in its place"
        ".gemini/RULES/workflow.md|no commit to name"
        ".gemini/RULES/workflow.md|entry point in the same pull request"
        ".gemini/STATE/handoff.md|the exact scratch root your run created"
        ".gemini/STATE/handoff.md|When you recommend a tool or a practice, name the industry standard"
        ".gemini/STATE/handoff.md|Remove your own worktrees"
        ".gemini/RULES/workflow.md|Wait on CI, a push gate"
        ".gemini/RULES/workflow.md|never by running a status command turn after turn"
        ".gemini/RULES/workflow.md|no model turn is spent while it waits"
        ".gemini/RULES/workflow.md|the 10-minute cap is for foreground commands"
        ".gemini/RULES/workflow.md|zmodload zsh/zselect"
        ".gemini/RULES/workflow.md|a timeout returns 1"
        ".gemini/RULES/workflow.md|is not empty and nothing is pending"
        ".gemini/RULES/workflow.md|is no longer UNKNOWN"
        ".gemini/STATE/handoff.md|not in the foreground"
        ".gemini/STATE/handoff.md|Waiting costs no tokens"
        ".gemini/RULES/workflow.md|has been refused by the permission guards (observed)"
    )
    check_present AC3 "${written[@]}"
    check_gone AC1 "${gone[@]}"
    check_present AC2 "${present[@]}"
    check_named_things_exist

    print
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 ))
}

main "$@"
