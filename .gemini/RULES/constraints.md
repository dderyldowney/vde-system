# CRITICAL OPERATING CONSTRAINTS
<!-- @forge (Governance Sentinel) -->
- Context7 REQUIRED for library documentation | MCP services are used where they supply facts or a capability that local tools lack; using a local tool is never a violation
- No code/tests/implementation before Phase 2 (Planning first), mode transitions strict (Phase 1 return permitted per workflow.md violation protocol), no commits before final approval
- **CODE REVIEW MANDATORY**: All code changes MUST be reviewed before a push. See Phase 4 workflow and `.gemini/RULES/review.md`.
- **DRY Principle MANDATORY**: All code and tests must follow DRY. See `.gemini/RULES/dry_requirement.md`
- **Violations:** Phase 1 (no approval)→STOP/return Plan | Phase 2 (beyond plan)→return Phase 1 | Phase 3 (git during audit)→STOP | Phase 4 (no approvals)→STOP | Phase 5 (skip verification)→STOP | No code review→STOP