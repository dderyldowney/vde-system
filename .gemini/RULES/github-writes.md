# GitHub writes (binding for every agent)
<!-- @forge (Governance Sentinel) -->

The owner's standing order (2026-12-10). It binds every agent however it is activated (main agent, sub-agent, skill or command); every sub-agent prompt carries it through `.gemini/RULES/security-preamble.md`.

## 1. Why

The `gh` on the maintainer's machine is 2.45.0, the newest version the Ubuntu package archive offers. It asks GitHub for `PullRequest.projectCards`, a field GitHub removed when it retired Projects (classic), so every `gh` command that loads the whole pull request or issue object fails with "Projects (classic) is being deprecated". Observed: `gh pr edit`, plain `gh pr view` and plain `gh issue view` fail; `gh issue edit` shares the loader and is treated as failing. Upstream: cli/cli issue 11983, reported on this exact version. A newer `gh` may not fix it (a fix is reported in 2.82.1 and later reports dispute it), so this rule stays until a test on this machine shows otherwise.

## 2. The rule

- **Editing a pull request or an issue (title, body, labels, state), commenting, and replying to a review thread use the REST API with `gh api`.** Use a method flag and a file for long text:
  `gh api -X PATCH repos/dderyldowney/vde-system/pulls/N -F body=@file`, `gh api -X POST repos/dderyldowney/vde-system/pulls/N/comments/ID/replies -f body=...`, `gh api -X PATCH repos/dderyldowney/vde-system/issues/N -F body=@file`, `gh api -X POST repos/dderyldowney/vde-system/issues/N/comments -f body=...`. Any other write whose `gh` subcommand has not been shown to work uses REST too.
- **Never run `gh pr edit` or `gh issue edit`.**
- **Reads use `--json <fields>`** (`gh pr view N --json headRefOid,mergeable,statusCheckRollup`, `gh issue view N --json title,state,body`); never the plain view. `gh api graphql` reads are fine.
- **These stay on `gh`, because they were shown to work on this version:** `gh pr create`, `gh pr merge N --merge --delete-branch --match-head-commit <sha> --subject ... --body ...` (as the merge procedure in `CLAUDE.md` prescribes), `gh pr close`, `gh run rerun`.
- **A merge through REST** (`PUT repos/dderyldowney/vde-system/pulls/N/merge`) must always pass `sha=<the approved head>` and `merge_method=merge`. Without `sha` it can merge whatever the head is: a probe without it on a closed pull request answered "Head branch is out of date" and changed nothing. Prefer the documented `gh` merge command with `--match-head-commit`.
- **`gh issue create` stays.** It is the documented first step of every unit of work (`CLAUDE.md`). It was not run on this version when the rule was written (a new issue needs the owner's approval), so if it fails with the projectCards error, create the issue with `gh api -X POST repos/dderyldowney/vde-system/issues -f title=... -F body=@file` and report that it failed.
- **Marking a draft pull request ready for review has only a GraphQL form** (the `markPullRequestReadyForReview` mutation: `gh api graphql -f query='mutation { markPullRequestReadyForReview(input: {pullRequestId: "ID"}) { pullRequest { number } } }'`); the REST update-a-pull-request endpoint takes no draft parameter (read from its documented parameters; not re-verified). Do not send this one to REST.
- **One writer per body.** A PATCH replaces the whole body, so two agents editing the same pull request or issue overwrite each other. Edit one resource at a time; read the body immediately before the PATCH and note its `updated_at`; read it again just before sending, and if `updated_at` changed, merge your change into the new body and retry.
- **Two reads have no REST form, so GraphQL stays for them:** review-thread resolved state (`reviewThreads.isResolved`) and GitHub Projects v2 (the `wo` command). If one of them breaks, say so; do not work around it silently.

## 3. Verified and not verified

Verified on 2026-12-10, with the REST endpoints aimed at targets that cannot change (a closed pull request, a missing issue, a missing branch): PATCH on pulls and issues, POST pulls, POST issue comments, POST issue labels, DELETE git refs, POST review-thread replies, PUT merge. Each was reachable and authorised. Not verified: `gh issue create`, `gh issue edit`, `gh pr comment`, `gh issue comment`, `gh pr ready` and `gh pr review` on this version were not run; use REST for them, except `gh issue create` (above) and the draft transition (GraphQL only).

## 4. When `gh` is upgraded

Install nothing on the owner's machine without the owner. After the owner has upgraded `gh`, the rule is re-tested: run `gh pr edit` on a pull request of your own with its existing body, and `gh issue edit` on an issue of your own with its existing title, and the plain `view` commands. The re-test is the one case in which those commands may be run. The rule is relaxed only when all of them work, and the relaxation is its own pull request. The rule is re-tested, never silently dropped.

## 5. Quoting and scope

Output a tool printed is quoted as it is. The rule covers writes to GitHub; it does not rename or change `git push`, which is not an API call.
