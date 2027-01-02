# Conformance Matrix (public)
<!-- @forge (Governance Sentinel) -->

This matrix records where the project conforms to a published standard. Each row says what the standard requires, whether the project meets it, the evidence, the date, which standard and version it is, and which primary source was read. The rule behind it is `.gemini/RULES/standards-conformance.md`.

**What is on this page.** Only matches and fixed items. The full matrix is kept outside the repository (`.gemini/RULES/security.md`). A requirement appears on this page as a match once it is met.

**How to read a row.**
- Status is `met`, `not applicable` or `documented deviation`. A deviation gives its reason in the Evidence field as `Reason: ...`, worded generically.
- Evidence names the files that show it between backticks, so the checker can confirm each exists, or a command (`gh ...` or `git ...`) between backticks that shows it.
- The date is the day the row was last checked.
- The source column names the text of the standard that was read, never a summary from memory. A row that cannot name its source is not written.

**How it is checked.** `bin/vde-conformance-matrix-check.zsh docs/governance/conformance-matrix.md` checks every row: six fields, none empty, a status from the list, a real calendar date, a standard that gives its version (or says the publisher shows none), a source that gives the day it was read, and evidence that names files that exist. The suite `tests/unit/conformance-matrix.test.zsh` runs it on this file and shows on fixtures that each check can fail. A status of `not met` is refused here.

| Requirement | Status | Evidence | Date | Standard and version | Primary source read |
| --- | --- | --- | --- | --- | --- |
| The standards-conformance rule states its requirements in the key words of BCP 14 and carries the key-word sentence of RFC 8174 exactly | met | `tests/unit/standards-conformance-rule-wiring.test.zsh` and `tests/mutations/standards-conformance-rule.mut` (each check is shown to fail on a broken copy) | 2027-01-01 | BCP 14: RFC 2119 (S. Bradner, March 1997) and RFC 8174 (B. Leiba, May 2017), published by the IETF | The RFC Editor texts rfc2119.txt and rfc8174.txt, read 2027-01-01 (recorded in the rule's own Basis section) |
| The rule writes MUST, MUST NOT and SHOULD in capitals, the only form that carries the requirement meaning (RFC 8174) | met | `.gemini/RULES/standards-conformance.md` and `tests/unit/standards-conformance-rule-wiring.test.zsh` | 2027-01-01 | BCP 14: RFC 8174 (B. Leiba, May 2017), published by the IETF | The RFC Editor text rfc8174.txt, read 2027-01-01 |
| A dependency update tool is enabled (the Dependency-Update-Tool check tests whether Dependabot or Renovate is enabled) | met | `.github/dependabot.yml` (the pip and github-actions ecosystems, updated weekly) | 2027-01-01 | OpenSSF Scorecard checks (the file carries no version; read from the main branch) | ossf/scorecard docs/checks.md, as served at raw.githubusercontent.com, read 2027-01-01; the check tests that the tool is enabled, not that its pull requests are merged |
| The repository has a README that GitHub recognises in its community profile | met | `README.md`; the community profile of the repository lists it (read with the GitHub API on 2027-01-01) | 2027-01-01 | GitHub community profiles for public repositories (GitHub Docs, no version) | GitHub Docs, "About community profiles for public repositories", read 2027-01-01 |
| The repository has a pull request template that GitHub recognises in its community profile | met | `.github/PULL_REQUEST_TEMPLATE.md`; the community profile of the repository lists it (read with the GitHub API on 2027-01-01) | 2027-01-01 | GitHub community profiles for public repositories (GitHub Docs, no version) | GitHub Docs, "About community profiles for public repositories", read 2027-01-01 |
