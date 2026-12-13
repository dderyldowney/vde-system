#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${0:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1

# Unit Tests: Dependabot's pull request titles follow the project's title rule (Refs #823, the Conventional Commits wiring).
#
# .github/workflows/verify-pr-title.yml requires a Conventional Commits title: a type from its list, an optional scope and a
# subject that does not start with an uppercase letter. Dependabot's default title ("Bump x from 1 to 2") has no type and
# fails it. The setting `commit-message` in .github/dependabot.yml gives each ecosystem a prefix (the type) and, with
# `include: scope`, the scope `deps` or `deps-dev`.
#
# The capitalisation is not ours to set: dependabot-core copies it from the last Dependabot commit on the default branch
# (common/lib/dependabot/pull_request_creator/pr_name_prefixer.rb, capitalise_first_word_from_last_dependabot_commit_style;
# the explicit prefix is not consulted), and that commit here reads "chore(deps-dev): Bump pyyaml from 6.0.3 to 6.0.4". So
# the title rule applies the lowercase-subject pattern to people and a Dependabot pattern (Bump, bump or Update) to
# dependabot[bot], in one expression on the subjectPattern line that reads the PR author from the job's PR_AUTHOR variable.
#
# This suite proves the configuration, not Dependabot: that both ecosystems name a prefix that is a type the title rule
# allows (read from the workflow itself) and include the scope, and that the rule accepts Dependabot's subject forms.
#
#   D1  pip and github-actions each have a commit-message prefix and include: scope, at the depth Dependabot reads them.
#   D2  every prefix is a type in the types list of verify-pr-title.yml.
#   D3  the validator's own `with:` block holds one subjectPattern expression: the lowercase-subject rule for other authors,
#       a pattern for dependabot[bot] that accepts the sample titles built from each block (Bump, bump and Update
#       subjects), and the job sets PR_AUTHOR from the pull request's author.
#   D4  controls: the reader reports a missing ecosystem, a block without commit-message, one with an unknown type, one
#       without the scope, one whose commit-message sits under schedule, a subjectPattern that is only a comment or sits
#       outside the `with:` block, and a rule with no Dependabot pattern.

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

typeset SCRATCH
SCRATCH="$(vde_test_env_dir)" && [[ -n "${SCRATCH}" ]] || exit 1
SCRATCH="$(mktemp -d "${SCRATCH}/dependabot-titles.XXXXXX")" || exit 1
trap 'rm -rf -- "${SCRATCH}"' EXIT

typeset -a BLOCKS=() TYPES=()
typeset -a EXPECTED_ECOSYSTEMS=( pip github-actions )
typeset SUBJECT_PATTERN='' BOT_PATTERN='' OTHER_PATTERN=''

read_blocks() {  # read_blocks FILE -> BLOCKS: one entry per package-ecosystem block: "ecosystem|prefix|include" (empty when absent)
    local line eco='' pre='' inc='' have=0 in_cm=0
    BLOCKS=()
    for line in "${(@f)$(<"$1")}"; do
        if [[ "${line}" =~ '^[[:space:]]*-[[:space:]]+package-ecosystem:[[:space:]]*"?([^"[:space:]]+)"?' ]]; then
            (( have )) && BLOCKS+=( "${eco}|${pre}|${inc}" )
            eco="${match[1]}"; pre=''; inc=''; have=1; in_cm=0
        elif [[ "${line}" =~ '^ {4}commit-message:' ]]; then
            in_cm=1
        elif (( in_cm )) && [[ "${line}" =~ '^ {6}prefix:[[:space:]]*"?([^"#]*[^"#[:space:]])"?' ]]; then
            pre="${match[1]}"
        elif (( in_cm )) && [[ "${line}" =~ '^ {6}include:[[:space:]]*"?([a-z]+)"?' ]]; then
            inc="${match[1]}"
        elif [[ "${line}" =~ '^[[:space:]]{4}[a-z-]+:' && ! "${line}" =~ 'commit-message' ]]; then
            in_cm=0
        fi
    done
    (( have )) && BLOCKS+=( "${eco}|${pre}|${inc}" )
}

missing_ecosystems() {  # missing_ecosystems -> prints the expected ecosystems that BLOCKS does not hold
    local e b found
    for e in "${EXPECTED_ECOSYSTEMS[@]}"; do
        found=0
        for b in "${BLOCKS[@]}"; do [[ "${${(@s:|:)b}[1]}" == "${e}" ]] && found=1; done
        (( found )) || print -rn -- " ${e}"
    done
}

read_subject_pattern() {  # read_subject_pattern WORKFLOW -> SUBJECT_PATTERN: the value of the active subjectPattern line inside a `with:` block (8 spaces), or empty
    local line in_with=0
    SUBJECT_PATTERN=''
    for line in "${(@f)$(<"$1")}"; do
        if [[ "${line}" =~ '^ {8}with:[[:space:]]*$' ]]; then
            in_with=1
        elif [[ "${line}" =~ '^ {0,8}[^[:space:]#]' ]]; then
            in_with=0
        elif (( in_with )) && [[ "${line}" =~ '^ {10}subjectPattern:[[:space:]]*(.*[^[:space:]])[[:space:]]*$' ]]; then
            SUBJECT_PATTERN="${match[1]}"
            return 0
        fi
    done
}

read_rule() {  # read_rule EXPRESSION -> BOT_PATTERN, OTHER_PATTERN: the two patterns of the whole expression, or empty when it has another shape
    local q="'" re
    re="^[$][{][{] env[.]PR_AUTHOR == ${q}dependabot\[bot\]${q} && ${q}([^${q}]+)${q} [|][|] ${q}([^${q}]+)${q} [}][}]\$"
    BOT_PATTERN=''; OTHER_PATTERN=''
    if [[ "$1" =~ ${re} ]]; then
        BOT_PATTERN="${match[1]}"; OTHER_PATTERN="${match[2]}"
    fi
}

has_pr_author_env() {  # has_pr_author_env WORKFLOW: succeeds when the job (6 spaces) sets PR_AUTHOR from the pull request's author
    grep -qE '^ {6}PR_AUTHOR: [$][{][{] github[.]event[.]pull_request[.]user[.]login [}][}][[:space:]]*$' "$1"
}

read_types() {  # read_types WORKFLOW -> TYPES: the lines of the `types: |` list
    local line in_types=0
    TYPES=()
    for line in "${(@f)$(<"$1")}"; do
        if (( in_types )); then
            if [[ "${line}" =~ '^[[:space:]]+([a-z]+)[[:space:]]*$' ]]; then TYPES+=( "${match[1]}" ); else break; fi
        elif [[ "${line}" =~ '^[[:space:]]+types:[[:space:]]*\|' ]]; then
            in_types=1
        fi
    done
}

main() {
    local DEPENDABOT="${ROOT}/.github/dependabot.yml" WORKFLOW="${ROOT}/.github/workflows/verify-pr-title.yml"
    local d1 d2 d3 b p e i title subject missing
    local -a prefixes=()
    local -i bad=0
    read_blocks "${DEPENDABOT}"
    read_types "${WORKFLOW}"

    # D1
    test_start "D1 pip and github-actions each have a commit-message prefix and include: scope"
    d1=''
    missing="$(missing_ecosystems)"
    [[ -z "${missing}" ]] || d1+=" missing ecosystem(s):${missing};"
    for b in "${BLOCKS[@]}"; do
        [[ "${${(@s:|:)b}[2]}" != '' && "${${(@s:|:)b}[3]}" == scope ]] || d1+=" ${${(@s:|:)b}[1]}(prefix='${${(@s:|:)b}[2]}' include='${${(@s:|:)b}[3]}')"
    done
    [[ -z "${d1}" ]] && test_pass "D1 ${#BLOCKS} ecosystems (${EXPECTED_ECOSYSTEMS[*]}), each with a prefix and include: scope" || test_fail "D1 commit-message" "${d1# }"

    # D2
    test_start "D2 every prefix is a type the title rule allows"
    d2=''
    (( ${#TYPES} )) || d2="no types were read from verify-pr-title.yml"
    for b in "${BLOCKS[@]}"; do
        p="${${(@s:|:)b}[2]}"
        (( ${TYPES[(Ie)${p}]} )) || d2+=" ${${(@s:|:)b}[1]}:'${p}'"
        prefixes+=( "${p}" )
    done
    [[ -z "${d2}" ]] && test_pass "D2 prefixes ${(j:, :)prefixes} are all in the ${#TYPES} allowed types" || test_fail "D2 allowed types" "${d2# } (allowed: ${TYPES[*]})"

    # D3
    test_start "D3 the title rule keeps the lowercase subject for people and accepts Dependabot's own subject, Bump or bump"
    d3=''
    read_subject_pattern "${WORKFLOW}"
    read_rule "${SUBJECT_PATTERN}"
    if [[ -z "${SUBJECT_PATTERN}" ]]; then
        d3="the validator's with: block has no active subjectPattern (a comment or a line outside the block does not count)."
    elif [[ -z "${BOT_PATTERN}" ]]; then
        d3="the active subjectPattern '${SUBJECT_PATTERN}' has no pattern for dependabot[bot]: Dependabot copies the capitalisation of its last commit in the repository (\"chore(deps-dev): Bump ...\"), so its titles read \"Bump\" and fail the lowercase rule."
    else
        [[ "${OTHER_PATTERN}" == '^(?![A-Z]).+$' ]] || d3+=" other authors get '${OTHER_PATTERN}', not the lowercase-subject rule ^(?![A-Z]).+\$."
        has_pr_author_env "${WORKFLOW}" || d3+=" the job does not set PR_AUTHOR from github.event.pull_request.user.login, so the rule never sees the author."
        for b in "${BLOCKS[@]}"; do
            for subject in 'Bump example from 1 to 2' 'bump example from 1 to 2' 'Update example requirement from 1 to 2'; do
                title="${${(@s:|:)b}[2]}(deps): ${subject}"
                [[ "${title}" =~ '^([a-z]+)(\([a-z-]+\))?: .+' ]] || d3+=" '${title}' is not type(scope): subject."
                [[ "${subject}" =~ ${BOT_PATTERN} ]] || d3+=" '${title}' is rejected by the Dependabot pattern ${BOT_PATTERN}."
            done
        done
    fi
    [[ -z "${d3}" ]] && test_pass "D3 lowercase subjects for other authors; Dependabot pattern ${BOT_PATTERN} accepts Bump, bump and Update titles" || test_fail "D3 title rule" "${d3# }"

    # D4: the readers themselves must see the defects
    test_start "D4 controls: every planted defect is reported by the readers"
    cat > "${SCRATCH}/bad.yml" <<'YML'
version: 2
updates:
  - package-ecosystem: pip
    directory: /
    schedule:
      interval: weekly
  - package-ecosystem: npm
    directory: /
    commit-message:
      prefix: Bump
      include: scope
  - package-ecosystem: github-actions
    directory: /
    commit-message:
      prefix: ci
  - package-ecosystem: docker
    directory: /
    schedule:
      interval: weekly
      commit-message:
        prefix: chore
        include: scope
YML
    read_blocks "${SCRATCH}/bad.yml"
    for b in "${BLOCKS[@]}"; do
        e="${${(@s:|:)b}[1]}" p="${${(@s:|:)b}[2]}" i="${${(@s:|:)b}[3]}"
        case "${e}" in
            pip) [[ -z "${p}" ]] && bad+=1 ;;
            npm) (( ! ${TYPES[(Ie)${p}]} )) && bad+=1 ;;
            github-actions) [[ "${i}" != scope ]] && bad+=1 ;;
            docker) [[ -z "${p}" && -z "${i}" ]] && bad+=1 ;;
        esac
    done
    cat > "${SCRATCH}/one.yml" <<'YML'
version: 2
updates:
  - package-ecosystem: pip
    directory: /
    commit-message:
      prefix: chore
      include: scope
YML
    read_blocks "${SCRATCH}/one.yml"
    [[ "$(missing_ecosystems)" == " github-actions" ]] && bad+=1
    cat > "${SCRATCH}/commented.yml" <<'YML'
        with:
          # subjectPattern: ^(?![A-Z]).+$
          types: |
            feat
YML
    read_subject_pattern "${SCRATCH}/commented.yml"
    [[ -z "${SUBJECT_PATTERN}" ]] && bad+=1
    cat > "${SCRATCH}/outside.yml" <<'YML'
        with:
          types: |
            feat
    subjectPattern: ${{ env.PR_AUTHOR == 'dependabot[bot]' && '^([Bb]ump|[Uu]pdate) .+$' || '^(?![A-Z]).+$' }}
YML
    read_subject_pattern "${SCRATCH}/outside.yml"
    [[ -z "${SUBJECT_PATTERN}" ]] && bad+=1
    read_rule '^(?![A-Z]).+$'
    [[ -z "${BOT_PATTERN}" ]] && bad+=1
    cat > "${SCRATCH}/real-form.yml" <<'YML'
        with:
          subjectPattern: ${{ env.PR_AUTHOR == 'dependabot[bot]' && '^([Bb]ump|[Uu]pdate) .+$' || '^(?![A-Z]).+$' }}
YML
    read_subject_pattern "${SCRATCH}/real-form.yml"
    read_rule "${SUBJECT_PATTERN}"
    [[ "${BOT_PATTERN}" == '^([Bb]ump|[Uu]pdate) .+$' && "${OTHER_PATTERN}" == '^(?![A-Z]).+$' ]] || bad+=100
    (( bad == 8 )) && test_pass "D4 all eight defects are seen (${bad} of 8: four block defects, a missing ecosystem, a comment-only rule, a rule outside the with: block, a rule with no Dependabot pattern) and the readers find both patterns in the real expression form" || test_fail "D4 controls" "defects seen ${bad} (expected 8; 100 or more means the real expression form was not read): bot pattern '${BOT_PATTERN}', other pattern '${OTHER_PATTERN}'"

    print -r -- "Passed: ${TESTS_PASSED}  Failed: ${TESTS_FAILED}"
    (( TESTS_FAILED == 0 )) || exit 1
    exit 0
}

main "$@"
