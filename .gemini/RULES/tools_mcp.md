# TOOLS & AGENTS REFERENCE
<!-- @forge (Governance Sentinel) -->
- Tool choice: Use MCP services (sequential-thinking, github, context7, fetch) where they supply facts or a capability that local tools lack; a local tool used directly is never a violation | Explore Agent: Codebase exploration | yume-implementer: Fixing guardian issues | yume-guardian: Reviewing for fake testing patterns | code-reviewer: Security and logic audits
## Sub-Agents (Task Tool)
| Agent | Purpose | Phase |
|-------|---------|-------|
| Explore | Codebase exploration, finding files, understanding architecture | Before Phase 1 |
| Plan | Designing implementation strategies | Phase 1 |
| yume-implementer | Fixing specific issues identified by yume-guardian | Phase 3 |
| yume-guardian | Review for fake testing patterns | Phase 3, Phase 5 |
| code-reviewer | Review for bugs, security, style | Phase 4 |
| general-purpose | Multi-step tasks, complex research, cross-file search | Any |
## MCP Services (use where they supply facts or a capability that local tools lack)
| MCP Service | Purpose | When to Use |
|-------------|---------|-------------|
| `sequential-thinking` | Complex reasoning, debugging, planning | Multi-step thinking where the structure helps |
| `github` | PRs, issues, file operations, search, code review | GitHub work the service covers better than `gh` |
| `context7` | Library/API docs, code examples from official sources | Documentation queries |
| `fetch` | Web requests, fetch HTML/JSON/Markdown/TXT | URL-based queries |
| `memory` | Knowledge graph - create entities, relations, observations | Cross-session context |
| `web_reader` | Web-to-Markdown conversion with image handling | Reading web content |
## File Command Priority Order
Choose the tool by what it supplies, not by a fixed order. **1. MCP File Services** - Use for: GitHub search, fetch, web_reader - When they supply facts or a capability that local tools lack | **2. Local Toolsets** - Use when: MCP adds nothing, or is unavailable - Tools: `jq`, `grep`, `find`, `cat`, `head`, `tail`, `sed`, `awk` | **3. Internal Toolsets** - Use when: neither of the others fits - Tools: Read tool, Grep tool, Glob tool, Edit tool