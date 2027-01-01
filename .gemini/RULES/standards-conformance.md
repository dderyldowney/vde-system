# Standards Conformance (binding for every agent)
<!-- @forge (Governance Sentinel) -->

The key words "MUST", "MUST NOT", "REQUIRED", "SHALL", "SHALL NOT", "SHOULD", "SHOULD NOT", "RECOMMENDED", "NOT RECOMMENDED", "MAY", and "OPTIONAL" in this document are to be interpreted as described in BCP 14 [RFC2119] [RFC8174] when, and only when, they appear in all capitals, as shown here.

Standing order from the owner (2027-01-01, #1019). The project works against the standards the industry uses, and every agent, in every task, MUST look for ways to conform to them and MUST change whatever the repository needs to align, through the normal Strike steps (issue, branch, pull request, the owner's approval). It is a standing rule, not a one-off project. Work under it goes under the goal "Standards Conformance" of the private Project.

## The Rule
1. An agent MUST name the standard, its version and where it is published before it claims the repository conforms to it.
2. An agent MUST read the primary source of that standard, the text the publisher issues, and what a standard says MUST be taken from that source, never from memory. If a source cannot be read, the agent MUST say so and MUST NOT fill the gap from memory.
3. Conformance MUST be recorded in the conformance matrix: the requirement, its status (met, not met, not applicable or a documented deviation), the evidence and the date. The matrix MUST list the gaps as well as the matches. The matrix is two files, built under the goal "Standards Conformance": the public `docs/governance/conformance-matrix.md`, which holds matches and fixed items only (item 9) and is checked by `bin/vde-conformance-matrix-check.zsh`, and the full matrix with the gaps, which stays outside the repository and is checked by the same tool with `--full`. Each row also names the standard with its version and the primary source that was read. The four fields are also recorded in the commit message and the pull request of each change (item 4).
4. A change that claims conformance MUST carry a conformance record for itself in its commit message and its pull request: the requirement, its status, the evidence and the date (the four fields of item 3), with the standard and version and the primary source that was read. A rule that introduces conformance MUST be shown working from its first commit.
5. The wording MUST say "conforms to <standard and version>" for a voluntary standard, and "complies with" only where a contract, a law or a regulator requires it, naming that source.
6. A deviation MUST be written in the repository with its reason, never only in an agent's memory. The reason MUST be stated generically: personal circumstances MUST NOT appear in any document.
7. An agent MUST explain to the owner, in plain words, what the standard requires and why it exists (and who publishes it) for each change, because the owner learns the standards through the work.
8. Anything that could not be checked MUST be labelled unverified, and an agent SHOULD keep that label to the minimum by checking first.
9. Weakness detail found by a conformance audit MUST stay private until its fix has shipped (`.gemini/RULES/security.md`): the full matrix is private, and only matches and fixed items go into public text.

## Why
The owner wants the project, and the owner as its primary developer, to work against the published standards, to show that it adheres to them as a primary goal, and to learn them through the work. A claim written from memory is the same failure as a claim that was never run (`.gemini/instructions.md`, "Well documented, empirically tested").

## Basis of this rule (its own conformance record)
- Standard: BCP 14, made of RFC 2119 (S. Bradner, March 1997, key words for requirement levels) and RFC 8174 (B. Leiba, May 2017, ambiguity of uppercase and lowercase in those key words), published by the IETF.
- Primary source read on 2027-01-01: the texts of both RFCs as served by the RFC Editor (https://www.rfc-editor.org/rfc/rfc2119.txt and https://www.rfc-editor.org/rfc/rfc8174.txt); the key-word sentence above is copied from section 2 of RFC 8174.
- Evidence: `tests/unit/standards-conformance-rule-wiring.test.zsh` checks that the sentence is present exactly, that the rule uses MUST, MUST NOT and SHOULD in capitals, and that every place an agent loads names the rule; `tests/mutations/standards-conformance-rule.mut` shows each check bites.
- Status: met (2027-01-01). This rule file conforms to BCP 14: the key-word sentence of RFC 8174 is present exactly and the key words are written in capitals; no gap and no deviation is known.
- In plain words: BCP 14 is the IETF's rule for writing a requirement so that nobody can mistake it for a suggestion. RFC 2119 defines the key words (MUST, SHOULD, MAY and their negatives) and how strict each one is; RFC 8174 adds that they carry that meaning only when written in capitals. The IETF publishes it, and this project uses it so that an agent, a test and a reviewer read each rule the same way.

## Enforcement
- The reviewer (`.gemini/SKILLS/reviewer.md`, `.gemini/RULES/review.md`) returns BLOCKED for a conformance claim about the repository, a change or a component that shows no source read, names the standard from memory, or leaves out the standard, its version or its publisher.
- Every sub-agent prompt, code or not, carries it through item 14 of `.gemini/RULES/security-preamble.md`, and every code sub-agent prompt also through item 17 of `.gemini/RULES/testing-preamble.md`.
- It is listed in READING LOCATIONS of `.gemini/instructions.md` and `AGENTS.md`.
- `tests/unit/standards-conformance-rule-wiring.test.zsh` pins all of it.

Related: `.gemini/RULES/verify-before-done.md`, `.gemini/RULES/security.md` and `.gemini/RULES/terminology.md`.
