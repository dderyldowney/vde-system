# Terminology (binding for every agent)
<!-- @forge (Governance Sentinel) -->

The owner's standing order (2026-12-10). It binds every agent however it is activated (main agent, sub-agent, skill or command); every sub-agent prompt carries it through `.gemini/RULES/security-preamble.md`.

## 1. The formal terms

The three tag words have formal terms. Use them, formally and consistently, now and going forward:

- `armor` = **Toolset**: the student-facing development environment. It depends only on zsh, git, docker and ssh.
- `forge` = **Governance**: the governance and development automation. It manages GitHub through `gh`, enforces the mandates and audits the work.
- `shared-law` = **Shared**: a file or rule that applies to both.

## 2. What the rule covers: everything an agent writes

The engine stays bound by the mythos: the Contract, the startup ritual, the rule files and the role-play wording in `.gemini/instructions.md` keep binding how the agent works. They do not shape what the agent outputs. Everything the engine outputs uses professional industry wording:

- commit messages, code comments and test names
- issues, pull requests, pull request descriptions and their replies, bot replies and GitHub discussions
- the text of every GitHub Project item
- reports and replies to the owner

Say issue, pull request, review, step, merge and approval. Do not use the mythos vocabulary (the Signet, Chronicle, Strike, Beskar, Gauntlet, Creed, Helmet, Armorer and Clan Leader words and their kin) in anything written.

Quoting is not writing: verbatim output of a tool, a test or a file that the agent must report (for example the literal failing and passing output a pull request requires) is quoted as it is. The rule applies to the words the agent chooses, not to what a tool printed.

## 3. What is not renamed yet

The owner converts the mythos out of the user-side documentation later. Until then nothing is renamed on an agent's own initiative:

- the tags `@armor`, `@forge` and `@shared-law`, file and directory names, the templates and the existing text stay as they are (not renamed)
- when a template forces an old heading, the agent keeps the heading and fills it in with plain words
- already pushed history is never rewritten to remove a word

A change that renames or removes the old vocabulary is its own work item, started by the owner.
