#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/wiring-check.zsh" || exit 1

# The owner ordered (2027-01-01, #1021) a written rule against special zsh names as variable names, with a check. The rule is
# written once (.gemini/RULES/special-zsh-names.md), in the key words of RFC 2119 as clarified by RFC 8174 (BCP 14). The names come
# from the zsh manual and live in one list (.gemini/RULES/special-zsh-names.txt) that the check reads; the rule names the same
# set, says which names are read-only and which are tied, and must be in each place an agent loads: the sub-agent preambles,
# the reading locations of both entry files, the reviewer's own checklist, the wider checks and the documents that describe the
# tools. Read-only: it reads the listed files and never writes.

setopt extended_glob

typeset -g ROOT="${VDE_ROOT_DIR:-${_VDE_SELF:A:h:h:h}}"
typeset -g RULE=".gemini/RULES/special-zsh-names.md"
typeset -g NAMES_FILE=".gemini/RULES/special-zsh-names.txt"

typeset -g KEYWORD_SENTENCE='The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 [RFC2119] [RFC8174] when, and only when, they appear in all capitals, as shown here.'
# The requirement sentences themselves, checked with the exact capitals: a lowercase "must" is not a requirement under BCP 14.
typeset -ga RULE_REQUIREMENTS=(
    'An agent MUST NOT use a special zsh name'
    'An agent MUST name a variable for what it holds'
    'An agent MUST scan the variable names of a multi-line command against the list before it runs the command'
    'an agent SHOULD suspect a clobbered `PATH` first'
    'MAY be set on purpose'
    'It MUST NOT be a loop variable, a read target or a `print -v` target'
    'A finding MUST be fixed by choosing a descriptive name'
    'an agent MUST NOT add a name to the check'
    'The names come from the zsh manual, never from memory'
    'MUST add it to `.gemini/RULES/special-zsh-names.txt`'
)
typeset -ga RULE_FRAGMENTS=( 'tied to' 'read-only' 'USER' 'zshparam(1)' 'zshmodules(1)' 'zsh 5.9' 'unverified' 'macOS' 'WSL2' 'no list of exceptions' )
# The rule's own conformance record gives the status and explains the source in plain words.
typeset -ga RULE_RECORD_PARTS=( '- Status: met (2027-01-01). This rule file conforms to BCP 14' '- In plain words: the zsh manual names the parameters' '- Primary source read on 2027-01-01: the manual pages zshparam(1) and zshmodules(1) of zsh 5.9' )
typeset -g REVIEWER_BLOCK_DIRECTIVE='and BLOCK a change that uses a special zsh name'
typeset -g REVIEW_BLOCK_DIRECTIVE='- Block a change that uses a special zsh name'

# the_file_lacks FILE FRAGMENT...: prints each fragment the file does not hold (exact, case-sensitive); nothing when it holds all.
the_file_lacks() {
    local file="${ROOT}/$1"
    shift
    [[ -f "${file}" ]] || { print -r -- "${file:t} is not a file"; return 0; }
    missing_frags_bare "$(<"${file}")" "$@"
}

# the_rule_never_writes_in_capitals KEYWORD: prints a line when the rule never writes KEYWORD in capitals, as whole words.
the_rule_never_writes_in_capitals() {
    grep -qE -- "(^|[^A-Za-z])$1([^A-Za-z]|\$)" "${ROOT}/${RULE}" || print -r -- "${RULE:t} never writes '$1' in capitals"
}

# the_names_in_the_list: the names of the list file, one per line, sorted.
the_names_in_the_list() {
    local line
    local -a fields
    while IFS= read -r line; do
        [[ "${line}" == [[:space:]]#('#'*|) ]] && continue
        fields=( ${=line} )
        print -r -- "${fields[1]}"
    done < "${ROOT}/${NAMES_FILE}" | sort
}

# the_names_in_the_rule: the names in the backticks of the bullet lines under "The names" in the rule, sorted. A backtick word
# that is not a variable name (zsh/parameter) is left out.
the_names_in_the_rule() {
    awk '/^## The names/ { inside = 1; next } /^## / { inside = 0 } inside && /^- / { print }' "${ROOT}/${RULE}" \
        | grep -o '`[A-Za-z_][A-Za-z_0-9]*`' | tr -d '`' | sort -u
}

the_list_and_the_rule_name_the_same_names() {
    local only_in_list only_in_rule
    only_in_list="$(comm -23 <(the_names_in_the_list) <(the_names_in_the_rule))"
    only_in_rule="$(comm -13 <(the_names_in_the_list) <(the_names_in_the_rule))"
    [[ -z "${only_in_list}" ]] || print -r -- "in the list but not in the rule: ${only_in_list//$'\n'/ }"
    [[ -z "${only_in_rule}" ]] || print -r -- "in the rule but not in the list: ${only_in_rule//$'\n'/ }"
}

the_list_has_no_name_twice() {
    local twice
    twice="$(the_names_in_the_list | uniq -d)"
    [[ -z "${twice}" ]] || print -r -- "named twice: ${twice//$'\n'/ }"
}

# Every line of the list holds a name, a kind the tool knows and an attribute.
the_list_lines_are_well_formed() {
    local line
    local -a fields
    while IFS= read -r line; do
        [[ "${line}" == [[:space:]]#('#'*|) ]] && continue
        fields=( ${=line} )
        [[ ${#fields} -ge 3 && ${#fields} -le 4 && "${fields[2]}" == (never|own-job|result) \
            && "${fields[3]}" == (readonly|special|setting|environment|tied:[A-Za-z_]##|module:zsh/[a-z/]##) \
            && ( ${#fields} -eq 3 || "${fields[4]}" == from:[0-9].[0-9].[0-9]## ) ]] \
            || print -r -- "a malformed line: ${line}"
    done < "${ROOT}/${NAMES_FILE}"
}

# The repository ignores *.txt files unless .gitignore names them, and a list that git ignores is never committed.
the_list_is_not_ignored_by_git() {
    git -C "${ROOT}" check-ignore -q -- "${NAMES_FILE}" && print -r -- "${NAMES_FILE} is ignored by git: add an exception to .gitignore"
    return 0
}

# The rule's read-only bullet names exactly the names the list marks read-only, and each tied name is named with its scalar.
the_rule_says_which_names_are_read_only() {
    local in_list in_rule
    in_list="$(awk '$2 == "never" && $3 == "readonly" { print $1 }' "${ROOT}/${NAMES_FILE}" | sort | paste -sd' ' -)"
    in_rule="$(grep -m1 '^- Read-only' "${ROOT}/${RULE}" | sed 's/^[^:]*://; s/\. .*//' | grep -o '`[A-Za-z_]*`' | tr -d '`' | sort | paste -sd' ' -)"
    [[ "${in_list}" == "${in_rule}" ]] || print -r -- "read-only in the list: ${in_list}; in the rule: ${in_rule}"
}

# Every name the issue (#1021) lists as an example is on the list, USER included.
typeset -ga NAMES_THE_ISSUE_LISTS=( path fpath cdpath manpath status pipestatus argv options commands functions aliases parameters signals reply REPLY prompt terminfo PWD OLDPWD HOME USER UID EUID LINENO RANDOM SECONDS ERRNO TTY )
the_list_holds_every_name_the_issue_lists() {
    local name
    for name in "${NAMES_THE_ISSUE_LISTS[@]}"; do
        grep -q "^${name} " "${ROOT}/${NAMES_FILE}" || print -r -- "the list lacks ${name}, which the issue lists"
    done
}

# A name the list labels from:X.Y.Z is named with that release in the rule: a bullet "Present from zsh X.Y.Z" holds it.
the_rule_says_from_which_release_a_name_is_special() {
    local name release
    awk '$4 ~ /^from:/ { sub(/^from:/, "", $4); print $1, $4 }' "${ROOT}/${NAMES_FILE}" | while read -r name release; do
        grep "^- Present from zsh ${release} " "${ROOT}/${RULE}" | grep -qF -- "\`${name}\`" || print -r -- "the rule does not say that ${name} is special from zsh ${release}"
    done
}

the_rule_says_which_names_are_tied() {
    local name scalar
    awk '$3 ~ /^tied:/ { sub(/^tied:/, "", $3); print $1, $3 }' "${ROOT}/${NAMES_FILE}" | while read -r name scalar; do
        grep -qF -- "\`${name}\` (with \`${scalar}\`)" "${ROOT}/${RULE}" || print -r -- "the rule does not say that ${name} is tied to ${scalar}"
    done
}

tests() {
    feature "Every agent avoids special zsh names as variable names, and the rule is where agents look"

    scenario "The rule is written once, in the key words of RFC 2119 and RFC 8174"
    it_finds_nothing "The rule carries the key-word sentence of BCP 14 exactly" the_file_lacks "${RULE}" "${KEYWORD_SENTENCE}"
    it_finds_nothing "The rule states each requirement as a MUST, MUST NOT or SHOULD sentence" the_file_lacks "${RULE}" "${RULE_REQUIREMENTS[@]}"
    it_finds_nothing "The rule holds every required statement" the_file_lacks "${RULE}" "${RULE_FRAGMENTS[@]}"
    it_finds_nothing "The rule's own record states its status, its source and what it means in plain words" the_file_lacks "${RULE}" "${RULE_RECORD_PARTS[@]}"
    it_finds_nothing "The rule writes MUST in capitals" the_rule_never_writes_in_capitals MUST
    it_finds_nothing "The rule writes MUST NOT in capitals" the_rule_never_writes_in_capitals 'MUST NOT'
    it_finds_nothing "The rule writes SHOULD in capitals" the_rule_never_writes_in_capitals SHOULD
    it_finds_nothing "The rule writes MAY in capitals" the_rule_never_writes_in_capitals MAY

    scenario "The names are taken from the zsh manual and kept in one list"
    it_finds_nothing "Every line of the list has a name, a kind and an attribute" the_list_lines_are_well_formed
    it_finds_nothing "The list file is not ignored by git, so it is committed" the_list_is_not_ignored_by_git
    it_finds_nothing "No name is in the list twice" the_list_has_no_name_twice
    it_finds_nothing "The rule names exactly the names the list holds" the_list_and_the_rule_name_the_same_names
    it_finds_nothing "The rule says which names are read-only" the_rule_says_which_names_are_read_only
    it_finds_nothing "The rule says which names are tied and to what" the_rule_says_which_names_are_tied
    it_finds_nothing "The list holds every name the issue lists" the_list_holds_every_name_the_issue_lists
    it_finds_nothing "The rule says from which release the dated names are special" the_rule_says_from_which_release_a_name_is_special
    it_finds_nothing "The list names the manual pages it was taken from" the_file_lacks "${NAMES_FILE}" 'zshparam(1)' 'zshmodules(1)' 'zsh 5.9'

    scenario "The rule is in every place an agent loads"
    it_finds_nothing "The instructions every agent reads list the rule and the list of names" the_file_lacks .gemini/instructions.md 'Special zsh names (binding)' 'special-zsh-names.md' 'special-zsh-names.txt' 'bin/vde-special-names-check.zsh'
    it_finds_nothing "The agents file lists the rule and the list of names" the_file_lacks AGENTS.md 'Special zsh names (binding)' 'special-zsh-names.md' 'special-zsh-names.txt' 'bin/vde-special-names-check.zsh'
    it_finds_nothing "The preamble that starts every sub-agent prompt carries the rule" the_file_lacks .gemini/RULES/security-preamble.md '15. Special zsh names:' 'special-zsh-names.md' 'special-zsh-names.txt'
    it_finds_nothing "The preamble that starts every code sub-agent prompt carries the rule" the_file_lacks .gemini/RULES/testing-preamble.md '18. Special zsh names:' 'special-zsh-names.md'
    it_finds_nothing "The reviewer procedure names the rule and blocks a special name used as a variable" the_file_lacks .gemini/SKILLS/reviewer.md special-zsh-names.md "${REVIEWER_BLOCK_DIRECTIVE}"
    it_finds_nothing "The review rules name the rule and block a special name used as a variable" the_file_lacks .gemini/RULES/review.md special-zsh-names.md "${REVIEW_BLOCK_DIRECTIVE}"

    scenario "The check is part of the wider checks and is described where its neighbours are"
    it_finds_nothing "The wider checks run the special-names check as a step of their own" the_file_lacks bin/vde-wider-checks.zsh 'special-names   vde-special-names-check.zsh' 'special-names     bin/vde-special-names-check.zsh'
    it_finds_nothing "The scripts reference describes the check" the_file_lacks docs/reference/scripts.md '`vde-special-names-check.zsh`' 'special-zsh-names.txt'
    it_finds_nothing "The style guide names the check next to the indentation check" the_file_lacks STYLE_GUIDE.md '**Variable names**' 'bin/vde-special-names-check.zsh'
    it_finds_nothing "The check reads the list the rule names" the_file_lacks bin/vde-special-names-check.zsh '.gemini/RULES/special-zsh-names.txt'

    spec_summary
}

setup() { :; }
cleanup() { :; }
main() {
    suite_run setup tests cleanup
}

main "$@"
exit $?
