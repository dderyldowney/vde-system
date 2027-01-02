# Special zsh Names Are Not Variable Names (binding for every agent)
<!-- @forge (Governance Sentinel) -->

The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 [RFC2119] [RFC8174] when, and only when, they appear in all capitals, as shown here.

Standing order from the owner (2027-01-01, #1021). In zsh several plain words are parameters the shell owns. `path` is tied to `PATH`, so assigning to it replaces the command search path; `status` is read-only, so assigning to it ends the script; `argv` is the list of positional parameters. The word makes sense in the sentence and breaks the shell, and it is easy to repeat. On 2027-01-01 an agent wrote a loop that read `thread_id comment_id path`; it replaced the command search path and the next command failed with "command not found" for a tool that had worked a minute earlier.

## The Rule
1. An agent MUST NOT use a special zsh name, as listed under "The names" below and in `.gemini/RULES/special-zsh-names.txt`, as the name of a variable of its own. That covers a `for` or `select` loop variable, a `read`, `vared` or `getopts` target, a name declared with `local`, `typeset`, `declare`, `integer`, `float`, `readonly`, `private` or `export`, the left side of an assignment (also in front of a command, in an element such as `path[1]=x`, and in `let`), and the target of `print -v` or `printf -v`. It covers every command an agent runs, every script and every example it writes, in a shell, in a file or in a document.
2. An agent MUST name a variable for what it holds, with a qualifier: `file_path`, `exit_code`, `thread_id`, `container_state`, `grep_options`, never a bare common word.
3. An agent MUST scan the variable names of a multi-line command against the list before it runs the command. When a command fails with "command not found" for a tool that worked a minute earlier, an agent SHOULD suspect a clobbered `PATH` first.
4. A setting an agent sets for what it means (kind "own-job" below) MAY be set on purpose: `PATH=dir command`, `local IFS`, `IFS= read -r line`, `HOME=dir command`, `SECONDS=0`. It MUST NOT be a loop variable, a read target or a `print -v` target. The names the manual reserves for results (kind "result" below) MAY also be read into or printed into, and MUST NOT be a loop variable. Setting one element of a special table on purpose (`options[extglob]=on`, `functions[name]=body`) is the table used for its own job and MAY be done.
5. A finding MUST be fixed by choosing a descriptive name. There is no list of exceptions, and an agent MUST NOT add a name to the check's allowances to make a finding go away.
6. The names come from the zsh manual, never from memory. An agent that meets a special name the list lacks MUST add it to `.gemini/RULES/special-zsh-names.txt` and to "The names" below, through the normal Strike steps, and MUST say which zsh version and which manual page it read.
7. A name that is special only while a module is loaded is labelled with the module, and the rule keeps it on the list. A name the zsh 5.9 NEWS file dates is labelled with the release from which it is special (under "The names"). The NEWS says nothing about the other names, so they carry no label (unverified): avoiding a name an older zsh does not treat as special costs nothing.

## The names
The list is the parameters of zsh 5.9 (zshparam(1), sections "Parameters Set By The Shell" and "Parameters Used By The Shell", and zshmodules(1)), without the punctuation names (`!`, `#`, `*`, `-`, `?`, `@`, `$`, `0`, `_`), which cannot be written as a variable name. The file `.gemini/RULES/special-zsh-names.txt` holds the same names, one per line with its kind and attribute, and `tests/unit/special-names-rule-wiring.test.zsh` checks that this section and the file name the same set.

**Kind "never": the shell owns the name. An agent MUST NOT bind it in any form.**
- Read-only (assigning to one is an error that ends a script): `ARGC` `status` `HISTCMD` `LINENO` `PPID` `TTYIDLE` `zsh_eval_context` `ZSH_EVAL_CONTEXT` `ZSH_SUBSHELL`. The parameters of the modules `zsh/datetime` (below) and the two of `zsh/system` are read-only as well.
- Tied to a scalar (the array and the scalar are one value seen twice; changing one changes the other): `cdpath` (with `CDPATH`) `fignore` (with `FIGNORE`) `fpath` (with `FPATH`) `mailpath` (with `MAILPATH`) `manpath` (with `MANPATH`) `module_path` (with `MODULE_PATH`) `path` (with `PATH`) `psvar` (with `PSVAR`) `watch` (with `WATCH`)
- Special in the shell itself: `argv` `pipestatus` `CPUTYPE` `EGID` `EUID` `ERRNO` `FUNCNEST` `GID` `HOST` `LOGNAME` `MACHTYPE` `OSTYPE` `SHLVL` `signals` `TRY_BLOCK_ERROR` `TRY_BLOCK_INTERRUPT` `TTY` `UID` `USERNAME` `VENDOR` `ZSH_ARGZERO` `ZSH_EXECUTION_STRING` `ZSH_NAME` `ZSH_PATCHLEVEL` `zsh_scheduled_events` `ZSH_SCRIPT` `ZSH_VERSION` `histchars` `HISTCHARS` `match` `mbegin` `mend` `MATCH` `MBEGIN` `MEND` `prompt`
- Set by the line editor: `ZLE_LINE_ABORTED`
- Special while the module `zsh/parameter` is loaded (the tables of the shell): `options` `commands` `functions` `dis_functions` `functions_source` `dis_functions_source` `builtins` `dis_builtins` `reswords` `dis_reswords` `patchars` `dis_patchars` `aliases` `dis_aliases` `galiases` `dis_galiases` `saliases` `dis_saliases` `parameters` `modules` `dirstack` `history` `historywords` `jobdirs` `jobtexts` `jobstates` `nameddirs` `userdirs` `usergroups` `funcfiletrace` `funcsourcetrace` `funcstack` `functrace`
- Special while the module `zsh/datetime` is loaded (all read-only): `EPOCHREALTIME` `EPOCHSECONDS` `epochtime`
- Special while the module `zsh/system` is loaded (both read-only): `errnos` `sysparams`
- Special while the module `zsh/mapfile` is loaded: `mapfile`
- Special while the module `zsh/langinfo` is loaded: `langinfo`
- Special while the module `zsh/termcap` is loaded: `termcap`
- Special while the module `zsh/terminfo` is loaded: `terminfo`
- Special while the module `zsh/zleparameter` is loaded: `keymaps` `widgets`
- Special while the module `zsh/curses` is loaded (all read-only): `ZCURSES_COLORS` `ZCURSES_COLOR_PAIRS` `zcurses_attrs` `zcurses_colors` `zcurses_keycodes` `zcurses_windows`
- Special while the module `zsh/db/gdbm` is loaded: `zgdbm_tied`

**Kind "own-job": a setting. An agent MAY set it on purpose for what it means, and MUST NOT make it a loop variable, a read target or a `print -v` target.**
- Special in the shell: `OLDPWD` `OPTARG` `OPTIND` `PWD` `RANDOM` `SECONDS` `CDPATH` `COLUMNS` `FIGNORE` `FPATH` `HISTSIZE` `HOME` `IFS` `LANG` `LC_ALL` `LC_COLLATE` `LC_CTYPE` `LC_MESSAGES` `LC_NUMERIC` `LC_TIME` `LINES` `MAILPATH` `MANPATH` `MODULE_PATH` `NULLCMD` `PATH` `POSTEDIT` `PROMPT` `PROMPT2` `PROMPT3` `PROMPT4` `PS1` `PS2` `PS3` `PS4` `PSVAR` `READNULLCMD` `RPROMPT` `RPS1` `RPROMPT2` `RPS2` `SPROMPT` `TERM` `TERMINFO` `TERMINFO_DIRS` `WORDCHARS` `ZLE_RPROMPT_INDENT`
- Used by the shell but not marked special: `BAUD` `CORRECT_IGNORE` `CORRECT_IGNORE_FILE` `DIRSTACKSIZE` `ENV` `FCEDIT` `HISTFILE` `HISTORY_IGNORE` `KEYBOARD_HACK` `KEYTIMEOUT` `LISTMAX` `MAIL` `MAILCHECK` `PROMPT_EOL_MARK` `REPORTMEMORY` `REPORTTIME` `SAVEHIST` `STTY` `TIMEFMT` `TMOUT` `TMPPREFIX` `TMPSUFFIX` `ZBEEP` `ZDOTDIR` `zle_bracketed_paste` `zle_highlight` `ZLE_REMOVE_SUFFIX_CHARS` `ZLE_SPACE_SUFFIX_CHARS`

**Kind "result": the manual reserves the name by convention to pass values between scripts and builtins. An agent MAY bind it to hand a value back, and MUST NOT make it a loop variable.**
- `REPLY` (a string) and `reply` (an array).

**Kind "own-job", from modules and from the environment.**
- Settings of the module `zsh/watch` (built into the shell before zsh 5.9, whose NEWS says the log builtin and the WATCH parameter were broken out into that module, enabled by default): `WATCH` `LOGCHECK` `WATCHFMT`
- Settings of the module `zsh/complist`: `ZLS_COLORS` `ZLS_COLOURS` `LISTPROMPT`
- An environment variable, not a zsh parameter (see below): `USER`

**Labelled by release.** Where the zsh 5.9 NEWS file dates a name, the list labels it (`from:`) and the rule says it here; the other names are not dated by the NEWS (unverified).
- Present from zsh 5.0.0 (listed as new in the NEWS changes between 4.2 and 5.0.0): `CORRECT_IGNORE` `KEYBOARD_HACK` `ZSH_PATCHLEVEL` `ZSH_SUBSHELL` `zle_highlight` `ZLE_LINE_ABORTED` `ZLE_REMOVE_SUFFIX_CHARS` `ZLE_SPACE_SUFFIX_CHARS` `funcsourcetrace` `funcfiletrace` `usergroups`
- Present from zsh 5.0.8 (listed as new in the NEWS changes from 5.0.0 to 5.0.8): `HISTORY_IGNORE` `ZLE_RPROMPT_INDENT`
- Present from zsh 5.4.2 (listed as new in the NEWS changes from 5.3.1 to 5.4.2): `functions_source` `dis_functions_source`

**`USER` is not a zsh parameter.** The manual lists `USERNAME` and `LOGNAME`, and `USER` is an environment variable that login sets. The issue (#1021) names it, and binding it changes the environment every command inherits, so the list holds it as kind "own-job" with the attribute `environment`: it MAY be set on purpose and MUST NOT be a loop variable, a read target or a `print -v` target. Lowercase names the manual does not list are the agent's own and are fine.

## Why
A loop variable, a `read` target or a `local` that carries one of these names changes the shell, and the damage shows up in a later command that has nothing to do with the name. The five cases below were run on zsh 5.9 (each shows the traced effect; `tests/unit/special-names-check.test.zsh` runs them on every test run): reading into `path` empties the command search path; a loop over `path` leaves the last word as the search path; a `local path` hides the tools inside its function; assigning to `status` is an error that ends the script; a loop over `argv` replaces the positional parameters. Naming a variable for what it holds, with a qualifier, costs nothing and cannot collide.

## Basis of this rule (its own conformance record)
- Standards: BCP 14, made of RFC 2119 (S. Bradner, March 1997) and RFC 8174 (B. Leiba, May 2017), published by the IETF, for the wording of this rule; the key-word sentence above is copied from section 2 of RFC 8174 as `.gemini/RULES/standards-conformance.md` copies it. The list of names is not a standard but the reference manual of the shell.
- Primary source read on 2027-01-01: the manual pages zshparam(1) and zshmodules(1) of zsh 5.9 (the pages installed with the shell, published by the zsh project at https://zsh.sourceforge.io/Doc/), sections "Parameters Set By The Shell", "Parameters Used By The Shell" and the parameter sections of the modules `zsh/parameter`, `zsh/datetime`, `zsh/system`, `zsh/mapfile`, `zsh/langinfo`, `zsh/termcap`, `zsh/terminfo`, `zsh/zleparameter`, `zsh/curses`, `zsh/db/gdbm`, `zsh/watch`, `zsh/sched` and `zsh/complist`; the other modules of zshmodules(1) have no parameter section, and `zsh/zftp` says its parameters are not special. The parameters of the line editor widgets (zshzle(1): `BUFFER`, `CURSOR` and the like) are special only inside a widget and were not read: a script that meets one MUST add it to the list (item 6). The release labels come from the NEWS file of zsh 5.9 (`/usr/share/doc/zsh/NEWS.gz`, read on 2027-01-01).
- Evidence: `tests/unit/special-names-check.test.zsh` runs `bin/vde-special-names-check.zsh` on small trees and shows each form reported and each fine form accepted; `tests/unit/special-names-this-repository.test.zsh` runs it on this repository; `tests/unit/special-names-rule-wiring.test.zsh` checks this file, the list and every place an agent loads; `tests/mutations/special-names-check.mut` and `tests/mutations/special-names-rule.mut` show each check bites.
- Status: met (2027-01-01). This rule file conforms to BCP 14: the key-word sentence of RFC 8174 is present exactly and the key words are written in capitals. The list matches zsh 5.9; it was run on Linux only and is unverified on macOS and on Windows (through WSL2), where the installed zsh may be another 5.x release. A name on the list that an older zsh does not treat as special is avoided for nothing, which is harmless (the NEWS dates only the names labelled above; the rest are unverified); a name a newer zsh adds is a gap until item 6 is done.
- In plain words: the zsh manual names the parameters the shell itself uses. Using one of those names for your own data changes what the shell does, in ways that appear somewhere else. This rule lists the names, says which ones are settings you may set on purpose, and has a check that finds a violation in any script or example in the repository.

## Enforcement
- `bin/vde-special-names-check.zsh` (read-only) judges every tracked zsh script and every zsh or shell example in a tracked Markdown file; it runs in `bin/vde-wider-checks.zsh` (step `special-names`) before a push.
- The reviewer (`.gemini/SKILLS/reviewer.md`, `.gemini/RULES/review.md`) returns BLOCKED for a special name used as a variable in a change.
- Every sub-agent prompt carries it through item 15 of `.gemini/RULES/security-preamble.md`, and every code sub-agent prompt also through item 18 of `.gemini/RULES/testing-preamble.md`.
- It is listed in READING LOCATIONS of `.gemini/instructions.md` and `AGENTS.md`.
- `tests/unit/special-names-rule-wiring.test.zsh` pins all of it.

Related: `.gemini/RULES/standards-conformance.md`, `.gemini/RULES/verify-before-done.md` and `.gemini/RULES/tool-errors.md`.
