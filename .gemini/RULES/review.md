# Code Review Protocol
<!-- @forge (Governance Sentinel) -->

When performing a review in this project, adhere to the following standards:

## 1. Security First
- Flag any hardcoded secrets, API keys, or credentials.
- Identify potential SQL injection, XSS, or insecure data handling.
- Ensure input validation is present for all public-facing methods.

## 2. Performance & Logic
- Check for inefficient loops or unnecessary database queries.
- Identify potential race conditions in asynchronous code.
- Ensure edge cases (null values, empty arrays) are handled.

## 3. Maintainability
- Verify that complex logic is documented or simplified.
- Check that variable and function names follow the project's style.
- Ensure the code does not violate DRY (Don't Repeat Yourself) principles.

## 4. Response Format
- Provide a summary of the most critical issues first.
- Use inline code snippets to show suggested refactors.
- Categorize feedback as: **[Critical]**, **[Major]**, or **[Minor/Nit]**.

## 4a. Tool errors and verification (BLOCK)
- Block a change that hides the output of a docker, ssh or git action (`.gemini/RULES/tool-errors.md`).
- Block a change whose evidence lacks the change's own suite result, the before and after sweep of agents, sockets, containers and scratch folders, or the wider-checks result (`.gemini/RULES/verify-before-done.md`).
- Block a claim that the repository, a change or a component conforms to a standard when the change shows no source read, names the standard or its requirements from memory, or leaves out the standard, its version or its publisher (`.gemini/RULES/standards-conformance.md`).
- Block a change that uses a special zsh name (`path`, `status`, `argv` and the others on the list) as the name of a variable of its own: a loop variable, a `read` target, a declaration, an assignment or a `print -v` target (`.gemini/RULES/special-zsh-names.md`).

## 5. Exit Gate (MANDATORY — review is not complete until BOTH pass)

1. **Code-reviewer approval** — the reviewing agent explicitly states approval.
2. **User approval** — the user explicitly approves.

Both approvals are independently required. Code-reviewer approval alone does NOT permit a push. Work is blocked until the user also approves.

## 6. When the review happens (owner's ruling, 2026-12-16)

- Every batch of local commits is reviewed at least once before it is pushed, and that review covers its commits. A local commit does not wait for a review of its own, and neither a local commit nor a review of it needs the Proof of Life. The Proof of Life is never left out of a pull request: the head that is pushed for it is certified with it, and nothing that is pushed is ever exempt. A local commit that touches Spokes does need the Proof of Life.
- A review counts only if it is actually carried out, it covers every commit in the batch, and its findings are applied: each is fixed (or shown wrong and decided by the User) and the result reviewed again until approved. Commits added afterwards are reviewed before the push.
- The User may grant standing permission to commit locally for named work. It never covers a push, pull request, issue change or merge.
- The review before a push is the reviewer procedure run by the agent over the batch. The bots cannot do it: they see only what has been pushed.
- The independent review, before the merge, is the review bots on the pull request (Sourcery reads the code, CodeQL scans it). This is interim, because the project has one developer: when human developers join, their reviews count instead. A bot that did not review the head commit does not count, and the User is told so. Dependabot reviews no code.

**No-push policy:** DO NOT `git push` without explicit user instruction, even after both approvals.