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
    check_gone AC1 "${gone[@]}"
    check_present AC2 "${present[@]}"
    check_named_things_exist

    print
    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 ))
}

main "$@"
