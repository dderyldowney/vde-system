#!/usr/bin/env zsh
# @forge (Governance Sentinel)
# ZSH-native shibboleth (Rule 1)
typeset _ZSH_PURE=${(%):-%x}

# This script's own path, kept before main(): inside a function $0 is the function name.
typeset -g _VDE_SELF="${0:A}"
# Test runs use their own scratch Projects base (lib/vde-test-env), never the caller's.
source "${_VDE_SELF:A:h:h:h}/lib/vde-test-env" && vde_test_env_enter || exit 1
source "${_VDE_SELF:A:h:h:h}/tests/lib/suite-vocabulary.zsh" || exit 1

# The owner ordered (2027-01-01, #1021) a written rule against special zsh names as variable names, with a check. On that day
# `while read thread_id comment_id path` replaced the command search path and the next command failed. In zsh a plain word such
# as path, status or argv is a parameter the shell owns. bin/vde-special-names-check.zsh reports such a name where a script makes
# it a variable of its own: a loop variable, a read target, a declaration, an assignment or a print -v target. The names come
# from .gemini/RULES/special-zsh-names.txt. This suite runs the real tool on small git trees; tests/unit/special-names-this-repository.test.zsh
# runs it on this repository.
# Each fixture is a single line kept inside quotes, so this file never binds a special name itself.

typeset -g ROOT="${_VDE_SELF:A:h:h:h}"
typeset -g TOOL="${ROOT}/bin/vde-special-names-check.zsh"
typeset -g SCRATCH=""

setup() {
    SCRATCH="$(mktemp -d "$(vde_test_env_dir)/special-names.XXXXXX")" || return 1
}

cleanup() {
    [[ -n "${SCRATCH}" && -d "${SCRATCH}" ]] && rm -rf -- "${SCRATCH}"
    return 0
}

# make_tree FILE_NAME CONTENT: a scratch git tree holding one tracked file; prints the tree's folder.
make_tree() {
    local file_name="$1" content="$2"
    local tree_dir
    tree_dir="$(mktemp -d "${SCRATCH}/tree-XXXXXX")" || return 1
    mkdir -p -- "${tree_dir}/${file_name:h}" && git -C "${tree_dir}" init -q || return 1
    print -r -- "${content}" > "${tree_dir}/${file_name}"
    git -C "${tree_dir}" add -A
    print -r -- "${tree_dir}"
}

# the_tool_in TREE_DIR [OPTION...]: runs the tool on the tree and prints what it says; the status is the tool's.
the_tool_in() {
    local tree_dir="$1"
    shift
    zsh "${TOOL}" --root "${tree_dir}" "$@" 2>&1
}

# the_tool_reports FILE_NAME CONTENT EXPECTED: the tool exits 1 and its output holds EXPECTED.
the_tool_reports() {
    local tree_dir output
    tree_dir="$(make_tree "$1" "$2")" || return 1
    output="$(the_tool_in "${tree_dir}")"
    (( $? == 1 )) || { print -r -- "expected exit 1; got: ${output}"; return 1; }
    [[ "${output}" == *"$3"* ]] || { print -r -- "expected '$3' in: ${output}"; return 1; }
}

# the_tool_accepts FILE_NAME CONTENT: the tool exits 0 and reports no finding.
the_tool_accepts() {
    local tree_dir output
    tree_dir="$(make_tree "$1" "$2")" || return 1
    output="$(the_tool_in "${tree_dir}")"
    (( $? == 0 )) || { print -r -- "expected exit 0; got: ${output}"; return 1; }
    [[ "${output}" == *"0 special-name findings"* ]] || { print -r -- "expected the summary '0 special-name findings'; got: ${output}"; return 1; }
}

# shell_says PROGRAM: runs the program in a bare zsh (no startup files, a minimal environment) and prints what it says.
shell_says() {
    env -i PATH=/usr/bin:/bin zsh -f -c "$1" 2>&1
}

# every_row_is_reported ROW...: each row is "SENTENCE@@CODE@@NAME"; a one-line script holding CODE is reported for NAME.
every_row_is_reported() {
    local row sentence code name reason
    for row in "$@"; do
        sentence="${${(s:@@:)row}[1]}" code="${${(s:@@:)row}[2]}" name="${${(s:@@:)row}[3]}"
        reason="$(the_tool_reports a.zsh "${code}" "a.zsh:1: '${name}'")" || print -r -- "not reported: ${sentence}: ${reason}"
    done
}

# no_row_is_reported ROW...: each row is "SENTENCE@@CODE"; a one-line script holding CODE is accepted.
no_row_is_reported() {
    local row sentence code reason
    for row in "$@"; do
        sentence="${${(s:@@:)row}[1]}" code="${${(s:@@:)row}[2]}"
        reason="$(the_tool_accepts a.zsh "${code}")" || print -r -- "wrongly reported: ${sentence}: ${reason}"
    done
}

# --- The premise: these names really break a zsh script --------------------------------------------------------------------
reading_into_path_empties_the_search_path() {
    [[ "$(shell_says 'while read first second path; do :; done <<< "a b /x"; print -r -- "[$PATH]"')" == '[]' ]]
}
a_loop_over_path_leaves_the_last_word_as_the_search_path() {
    [[ "$(shell_says 'for path in a b; do :; done; print -r -- "[$PATH]"')" == '[b]' ]]
}
a_local_path_hides_the_tools_inside_its_function_only() {
    local said
    said="$(shell_says 'f() { local path=/nowhere; command -v ls; }; f; command -v ls')"
    # The one line printed is the second lookup, after the function ended; the lookup inside it found nothing.
    [[ "${said}" == /*/ls && "${said}" != *$'\n'* ]]
}
assigning_to_status_is_an_error() {
    [[ "$(shell_says 'status=5; print after')" == *'read-only variable: status'* ]]
}
a_loop_over_argv_replaces_the_positional_parameters() {
    [[ "$(shell_says 'g() { for argv in one two; do :; done; print -r -- "[$*]"; }; g x y')" == '[two]' ]]
}

# --- Every way of binding a name ----------------------------------------------------------------------------------------------
typeset -ga BOUND_FORMS=(
    'a for loop variable@@for path in a b; do :; done@@path'
    'a select variable@@select status in a b; do :; done@@status'
    'a loop over a list in parentheses@@for argv (a b) { :; }@@argv'
    'a read target@@read -r first second path@@path'
    'a read target after flags that take a number@@read -r -u 3 -t 5 line status@@status'
    'a read target with a prompt@@read -r "functions?Go on? "@@functions'
    'a read target after the separator of a loop@@while IFS= read -r line path; do :; done@@path'
    'a local declaration@@local status@@status'
    'a local declaration with a value@@local prompt="${1}"@@prompt'
    'a typeset array declaration@@typeset -a commands@@commands'
    'a declaration that also holds a fine name@@local ok_count status@@status'
    'an integer declaration@@integer LINENO@@LINENO'
    'a readonly declaration@@readonly options=1@@options'
    'an export of a name the shell owns@@export status=1@@status'
    'an assignment@@history=old@@history'
    'an assignment with a plus@@aliases+=x@@aliases'
    'an array assignment@@commands=(a b)@@commands'
    'an assignment after a semicolon@@true; status=1@@status'
    'an assignment after and@@true && argv=x@@argv'
    'an assignment after then@@if true; then fpath=x; fi@@fpath'
    'an assignment that is a command prefix@@status=1 true@@status'
    'a print -v target@@print -v path -r -- x@@path'
    'a printf -v target@@printf -v signals %s x@@signals'
    'a name only a module makes special@@local parameters@@parameters'
    'an uppercase name the shell computes@@local SHLVL@@SHLVL'
    'a setting used as a loop variable@@for HOME in a b; do :; done@@HOME'
    'a setting used as a read target@@read -r PATH@@PATH'
    'a result name used as a loop variable@@for REPLY in a b; do :; done@@REPLY'
    'a name after an escaped quote outside a string@@echo \"; local status@@status'
    'a name after a string that holds an escaped quote@@print -r -- "a \" b"; local status@@status'
    'an element of an array the shell ties to a scalar@@path[1]=/tmp@@path'
    'a let target@@let status=1@@status'
    'a vared target@@vared path@@path'
    'a vared target after an option that takes a text@@vared -p "Go: " path@@path'
    'a getopts target@@getopts "ab" path@@path'
    'the scalar of a tied pair@@typeset -T path LIST_ITEMS@@path'
    'the array of a tied pair@@typeset -T LIST_TEXT path :@@path'
    'a read target written in double quotes@@read -r "path"@@path'
    'a declared name written in double quotes@@local "status"@@status'
    'a loop variable written in double quotes@@for "argv" in a b; do :; done@@argv'
    'a read inside a command substitution in a string@@print -r -- "$(read -r path)"@@path'
    'a declaration inside a command substitution in a string@@file_name="$(local status)"@@status'
    'an environment variable the issue names, as a loop variable@@for USER in a b; do :; done@@USER'
    'a name of the watch module@@local watch@@watch'
    'a parameter of the curses module@@local zcurses_windows@@zcurses_windows'
    'a parameter of the gdbm module@@typeset zgdbm_tied@@zgdbm_tied'
    'a setting of the complist module, as a loop variable@@for LISTPROMPT in a b; do :; done@@LISTPROMPT'
)

# --- What is accepted ---------------------------------------------------------------------------------------------------------
typeset -ga FINE_FORMS=(
    'names that only contain a special word@@for path_count in 1 2; do :; done; local status_code file_path exit_code=$?'
    'a read into descriptive names@@read -r thread_id comment_id file_path'
    'a special name used for what it is, in an expansion@@print -r -- "$path" "${status}" "$argv[1]" $pipestatus $options[extglob]'
    'a special name used as a word in a command@@print -r -- status path'
    'a loop over a special array@@for file_name in $path; do :; done'
    'a test on a special name@@[[ $reply == y && $status -eq 0 ]] && :'
    'the search path set for one command@@PATH=/tmp/bin true'
    'the field separator set for one read@@IFS= read -r line'
    'a local field separator@@local IFS=,'
    'a local search path@@typeset PATH=/tmp/bin:$PATH'
    'an environment setting for one command@@HOME=/tmp/scratch LC_ALL=C true'
    'a timer reset@@SECONDS=0'
    'an option index reset@@OPTIND=1'
    'the result name set by a function@@REPLY="$(print -r -- x)"'
    'the result name declared local@@local REPLY'
    'the result name as a read target@@read -r REPLY'
    'the result array set by a function@@reply=(a b)'
    'an exported setting@@export PATH'
    'a function whose name is a special word@@status_of() { :; }'
    'one element of a special table set on purpose@@options[extglob]=on'
    'a function defined through the special table@@functions[exit]=exit_with_cleanup'
    'a delimiter that is a special name is not a target@@read -d status file_name'
    'a delimiter in a cluster of options is not a target@@read -rd status file_name'
    'a quoted special word as an argument@@echo "path" "status"'
    'a quoted special word in the list of a loop@@for file_name in "path" "status"; do :; done'
    'a vared target that is a fine name@@vared new_text'
    'the text of a vared option is not a target@@vared -p prompt new_text'
    'a getopts target that is a fine name@@getopts "ab" option_letter'
    'a let target that is a fine name@@let count=1'
    'a tied pair of fine names@@typeset -T LIST_TEXT list_items :'
    'an environment variable set for one command@@USER=me true'
    'a setting of a module set on purpose@@LOGCHECK=5'
    'one element of a module table set on purpose@@mapfile[notes.txt]=text'
    'printing a special name binds nothing@@typeset -p status'
    'listing a function binds nothing@@typeset -f status'
    'a default assigned inside an expansion of a fine name@@print -r -- ${file_path:-none}'
)

# --- Code and not code --------------------------------------------------------------------------------------------------------
typeset -ga NOT_CODE=(
    'a comment@@# local status and for path in a b'
    'a comment after code@@true # for path in a b'
    'a comment that holds a second statement@@true # note; local status'
    'text inside double quotes@@print -r -- "local path; for status in a b"'
    'text inside single quotes@@print -r -- '"'"'read -r path'"'"
    'a name inside a quoted word@@echo "a path=b"'
)

# --- The scenarios ------------------------------------------------------------------------------------------------------------
tests() {
    feature "A special zsh name is never a variable of a script"

    scenario "The shell really breaks a script that binds one of these names"
    it "Reading into path empties the command search path" reading_into_path_empties_the_search_path
    it "A loop over path leaves the last word as the command search path" a_loop_over_path_leaves_the_last_word_as_the_search_path
    it "A local path hides the tools inside its function and nowhere else" a_local_path_hides_the_tools_inside_its_function_only
    it "Assigning to status is an error that ends the script" assigning_to_status_is_an_error
    it "A loop over argv replaces the positional parameters" a_loop_over_argv_replaces_the_positional_parameters

    scenario "Every way of making a special name a variable is reported"
    it_finds_nothing "Each form is reported with its file, its line and the name" every_row_is_reported "${BOUND_FORMS[@]}"
    it "A report says what the name is and asks for a descriptive name" the_tool_reports a.zsh 'for path in a b; do :; done' "a.zsh:1: 'path' is a special zsh parameter (tied to PATH) and is bound by a for loop; use a descriptive name"
    it "One finding is counted in the singular" the_tool_reports a.zsh 'for path in a b; do :; done' '1 special-name finding in'
    it "A read-only name says so" the_tool_reports a.zsh 'local status' "(read-only)"
    it "A name the NEWS file dates says from which release it is special" the_tool_reports a.zsh 'for CORRECT_IGNORE in a b; do :; done' 'a shell setting, from zsh 5.0.0)'
    it "A name that is no zsh parameter says so" the_tool_reports a.zsh 'for USER in a b; do :; done' "'USER' is an environment variable that login sets, not a zsh parameter and is bound by a for loop"
    it "The report names the line of the finding" the_tool_reports a.zsh $'true\ntrue\nfor path in a; do :; done' 'a.zsh:3:'
    it "Every finding is reported, not only the first" the_tool_reports a.zsh $'for path in a; do :; done\nlocal status' '2 special-name findings'
    it "A script known only by its shebang is judged" the_tool_reports tool $'#!/usr/bin/env zsh\nlocal status' 'tool:2:'
    it "A binding continued on the next line is reported at the line where it starts" the_tool_reports a.zsh $'true\nread -r first \\\n    path' 'a.zsh:2:'
    it "A binding continued on the last line of a file is judged" the_tool_reports a.zsh $'true\nlocal status \\' 'a.zsh:2:'
    it "The line after a continued binding is numbered right" the_tool_reports a.zsh $'read -r first \\\n    second\nlocal status' 'a.zsh:3:'

    scenario "A name that only looks like a special one is accepted, and so is a special name used for its own job"
    it_finds_nothing "Each fine form is accepted" no_row_is_reported "${FINE_FORMS[@]}"

    scenario "Text that is not code is not judged"
    it_finds_nothing "A comment, a quoted text and a quoted word are not code" no_row_is_reported "${NOT_CODE[@]}"
    it "The body of a here-document is not judged" the_tool_accepts a.zsh $'cat <<EOF\nfor path in a b\nlocal status\nEOF\ntrue'
    it "The body of a quoted here-document is not judged" the_tool_accepts a.zsh $'cat <<\'EOF\'\nlocal status\nEOF\ntrue'
    it "The body of an indented here-document is not judged" the_tool_accepts a.zsh $'cat <<-EOF\n\tlocal status\n\tEOF\ntrue'
    it "A tab-indented ending word ends an indented here-document, so the next line is judged" the_tool_reports a.zsh $'cat <<-EOF\n\tbody\n\tEOF\nlocal status' 'a.zsh:4:'
    it "Quoted text inside a command substitution in a string is not judged" the_tool_accepts a.zsh $'print -r -- "$(print -r -- \'first; local status ok\')"'
    it "A line after a here-document is judged again" the_tool_reports a.zsh $'cat <<EOF\nx\nEOF\nlocal status' 'a.zsh:4:'
    it "A string that runs over several lines is not judged" the_tool_accepts a.zsh $'print -r -- \'first\nlocal status\nlast\'\ntrue'
    it "A text quoted in the ANSI-C way with an escaped quote does not hide the next command" the_tool_reports a.zsh $'print -r -- $\'it\\\'s\'; local status' 'a.zsh:1:'
    it "A line after a multi-line string is judged again" the_tool_reports a.zsh $'print -r -- \'first\nlast\'\nlocal status' 'a.zsh:3:'
    it "A double-quoted string that runs over several lines is not judged" the_tool_accepts a.zsh $'print -r -- "first\nfor path in a\nlast"\ntrue'
    it "A file that is not a zsh script is not judged" the_tool_accepts notes.py $'for path in a:\n    status = 1'
    it "A bash script is not judged" the_tool_accepts run.sh $'#!/usr/bin/env bash\nfor path in a b; do :; done'

    scenario "The zsh examples in the documents are judged like scripts"
    it "A zsh example in a Markdown file is reported with the file and the line" the_tool_reports README.md $'Text\n\n```zsh\nfor path in a b; do :; done\n```' 'README.md:4:'
    it "A shell example without a label is judged" the_tool_reports README.md $'```\nlocal status\n```' 'README.md:2:'
    it "The same words in prose are not judged" the_tool_accepts README.md $'Never write `for path in a b` or local status in prose.'
    it "An example of another language is not judged" the_tool_accepts README.md $'```python\nfor path in a:\n    status = 1\n```'
    it "A line after an example is prose again" the_tool_accepts README.md $'```zsh\ntrue\n```\nlocal status'
    it "An example fenced with tildes is judged" the_tool_reports README.md $'~~~zsh\nfor path in a b; do :; done\n~~~' 'README.md:2:'
    it "A fence of four backticks is not closed by a fence of three, so the example goes on" the_tool_reports README.md $'````zsh\n```\nfor path in a b; do :; done\n````' 'README.md:3:'
    it "A fence of tildes is not closed by backticks" the_tool_reports README.md $'~~~zsh\n```\nlocal status\n~~~' 'README.md:3:'

    scenario "The tool reports clearly"
    it "A clean tree ends with status 0 and says so" the_tool_accepts a.zsh 'print hello'
    it "An unknown option is refused with status 2" tool_refuses_an_option
    it "A folder that is not a git tree is judged file by file" tool_judges_a_folder_that_is_not_a_tree
    it "A folder with no file to judge is reported clean and the tool does not wait for input" tool_does_not_wait_for_input_in_an_empty_folder
    it "A git tree that tracks nothing is judged file by file, never reported as clean with no file judged" tool_judges_a_git_tree_that_tracks_nothing
    it "A folder that does not exist is refused with status 2" tool_refuses_a_missing_folder
    it "A missing names file is refused with status 2" tool_refuses_a_missing_names_file
    it "A name added to the names file is judged too" tool_judges_a_name_from_its_own_file
    it "A name that is not a plain word is refused with status 2" tool_refuses_a_name_that_is_not_a_plain_word
    it "A file that cannot be read is never reported as clean" tool_fails_when_a_file_cannot_be_read

    spec_summary
}

tool_refuses_an_option() {
    local tree_dir output
    tree_dir="$(make_tree a.zsh 'true')" || return 1
    output="$(the_tool_in "${tree_dir}" --no-such-option)"
    (( $? == 2 )) || { print -r -- "expected exit 2; got: ${output}"; return 1; }
}

# The mutation harness runs the suites on a copy of the tree that holds no git data, so the tool must judge such a folder too.
tool_judges_a_folder_that_is_not_a_tree() {
    local plain_dir="${SCRATCH}/plain" output
    mkdir -p -- "${plain_dir}"
    print -r -- 'local status' > "${plain_dir}/a.zsh"
    output="$(the_tool_in "${plain_dir}")"
    (( $? == 1 )) || { print -r -- "expected exit 1; got: ${output}"; return 1; }
    [[ "${output}" == *'a.zsh:1:'* ]] || { print -r -- "expected a.zsh:1: in: ${output}"; return 1; }
}

# The mutation harness copies the tree into a new git work tree that tracks nothing yet: a judge that lists only tracked files would
# say "0 files judged" there and pass, so a tree that tracks nothing is judged file by file as well.
tool_judges_a_git_tree_that_tracks_nothing() {
    local empty_tree="${SCRATCH}/tracks-nothing" output
    mkdir -p -- "${empty_tree}"
    git -C "${empty_tree}" init -q || return 1
    print -r -- 'local status' > "${empty_tree}/a.zsh"
    output="$(the_tool_in "${empty_tree}")"
    (( $? == 1 )) || { print -r -- "expected exit 1; got: ${output}"; return 1; }
    [[ "${output}" == *'a.zsh:1:'* ]] || { print -r -- "expected a.zsh:1: in: ${output}"; return 1; }
}

# a_time_limit_command: prints the command that stops a program after some seconds: timeout, or gtimeout where GNU coreutils is
# installed under that name (macOS); fails when neither exists.
a_time_limit_command() {
    local candidate
    for candidate in timeout gtimeout; do
        command -v "${candidate}" >/dev/null 2>&1 && { print -r -- "${candidate}"; return 0; }
    done
    return 1
}

# A folder with no file to judge must not make the tool wait for input (a prefilter given no file would read the terminal). Its input
# is a pipe that is held open and never written to, and the run is bounded, so a wait shows as exit 124.
tool_does_not_wait_for_input_in_an_empty_folder() {
    local empty_dir="${SCRATCH}/no-files" input_pipe="${SCRATCH}/held-open" output time_limit_command
    local -i held_open exit_code
    time_limit_command="$(a_time_limit_command)" || { print -r -- "this test needs timeout (GNU coreutils; gtimeout on macOS) and found neither"; return 1; }
    mkdir -p -- "${empty_dir}"
    mkfifo "${input_pipe}" || return 1
    exec {held_open}<>"${input_pipe}"
    output="$("${time_limit_command}" 10 zsh "${TOOL}" --root "${empty_dir}" <&${held_open} 2>&1)"
    exit_code=$?
    exec {held_open}>&-
    (( exit_code == 0 )) || { print -r -- "expected exit 0; got ${exit_code}: ${output}"; return 1; }
    [[ "${output}" == *'0 special-name findings in 0 files judged'* ]] || { print -r -- "unexpected output: ${output}"; return 1; }
}

tool_refuses_a_missing_folder() {
    local output
    output="$(the_tool_in "${SCRATCH}/no-such-folder")"
    (( $? == 2 )) || { print -r -- "expected exit 2; got: ${output}"; return 1; }
}

tool_refuses_a_missing_names_file() {
    local tree_dir output
    tree_dir="$(make_tree a.zsh 'true')" || return 1
    output="$(the_tool_in "${tree_dir}" --names "${SCRATCH}/no-such-file")"
    (( $? == 2 )) || { print -r -- "expected exit 2; got: ${output}"; return 1; }
}

tool_judges_a_name_from_its_own_file() {
    local tree_dir output names_file="${SCRATCH}/made-up-names.txt"
    print -r -- 'widget_name never special' > "${names_file}"
    tree_dir="$(make_tree a.zsh 'local widget_name status')" || return 1
    output="$(the_tool_in "${tree_dir}" --names "${names_file}")"
    (( $? == 1 )) || { print -r -- "expected exit 1; got: ${output}"; return 1; }
    [[ "${output}" == *"'widget_name'"* && "${output}" != *"'status'"* ]] || { print -r -- "expected only widget_name in: ${output}"; return 1; }
}

# A name that is not a plain word would be read as a pattern by the search for candidate files, so the tool refuses it.
tool_refuses_a_name_that_is_not_a_plain_word() {
    local tree_dir output names_file="${SCRATCH}/odd-names.txt"
    print -r -- '(odd never special' > "${names_file}"
    tree_dir="$(make_tree a.zsh 'true')" || return 1
    output="$(the_tool_in "${tree_dir}" --names "${names_file}")"
    (( $? == 2 )) || { print -r -- "expected exit 2; got: ${output}"; return 1; }
    [[ "${output}" == *'not a plain name in the names file: (odd'* ]] || { print -r -- "expected the refusal to name the odd name; got: ${output}"; return 1; }
}

# A scan that could not read a file did not judge it: it must say so and fail, never report clean. (A user who can read every file,
# root, cannot make a file unreadable, so the test has nothing to show there.)
tool_fails_when_a_file_cannot_be_read() {
    local tree_dir output
    (( EUID == 0 )) && return 0
    tree_dir="$(make_tree a.zsh 'local status')" || return 1
    chmod 000 "${tree_dir}/a.zsh" || return 1
    output="$(the_tool_in "${tree_dir}")"
    local -i exit_code=$?
    chmod 600 "${tree_dir}/a.zsh"
    (( exit_code == 2 )) || { print -r -- "expected exit 2; got ${exit_code}: ${output}"; return 1; }
}

main() {
    suite_run setup tests cleanup
}

main "$@"
exit $?
