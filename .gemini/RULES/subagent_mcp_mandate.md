# SUB-AGENT & MCP MANDATE (MANDATORY)
<!-- @forge (Governance Sentinel) -->

## Core Mandate

**Use sub-agents and MCP services where they are worth their cost. The main agent works directly by default.**

Measured 2026-12-04 (Signet #857): each run of the built-in `worker` helper, as it was used (all tools, the project's instruction files in its context, a loose prompt), used 83,000 to 88,000 tokens in total for an edit of 2 to 4 lines; how much of that was start-up and how much was the edit is unverified. A helper built for the job (`omitClaudeMd`, tools Read and Edit, a small model, the exact old and new text as its whole task) used 10,438 tokens in total for a one-line edit, and the rule is to go by the measured cost of whatever helper is used. The main agent's own cost for the same edit has not been measured: a few thousand tokens is an estimate, not a measurement. Cost is a design constraint of this project. A helper pays for work that is large, independent of the rest, or too big for the main context (a broad search of many files, a long parallel run). Whenever a helper is used, its measured token use is reported to the User in the same turn.

---

## Sub-Agent Swarm Protocol

### When to Use Swarms

A swarm is a tool, not a duty. These are the configurations to use when a swarm is worth its cost:

| Task Type | Swarm Configuration |
|-----------|---------------------|
| Complex analysis | 3+ explore agents in parallel |
| Test execution | Test runner + Docker monitor + Log analyzer |
| Code changes | Coder + Reviewer + Tester |
| Research | Researcher + Context7 lookup + Web search |
| Debugging | Debugger + Log analyzer + Scout |
| Fix/edit batch (>1 item or >1 file) | The main agent edits one file per step; a swarm (coder agents) only when each file's job is large enough to be worth the helper's measured cost, with that cost reported to the User in the same turn |

### Swarm Execution Rules

1. **Parallel Launch**: Spawn all agents in a single message block
2. **Independent Tasks**: Each agent gets isolated, non-overlapping work
3. **Result Aggregation**: Main agent synthesizes the results of the swarm it chose to spawn, and does the work itself whenever that costs less than a helper
4. **No Sequential Chaining**: Avoid `Agent A → Agent B` if they can run in parallel

### Example Swarm Invocation

```
Launch simultaneously:
- Agent 1: Run test suite, capture full output
- Agent 2: Monitor Docker containers during tests
- Agent 3: Analyze test structure and patterns
```

---

## MCP Service Priority

**Prefer an MCP service where it gives something the local tools cannot** (current library documentation from `context7`, for example); a local tool is fine otherwise.

### Priority Order

| Priority | Tool Type | When to Use |
|----------|-----------|-------------|
| 1 | MCP Services | When they give current or structured facts the local tools cannot |
| 2 | Sub-Agents | For work large enough to be worth the helper's cost |
| 3 | Local CLI | Whenever it does the job (git, gh, docker, the test runner) |
| 4 | Internal Tools | Read, Edit and Grep: the default for reading and editing files |

### Available MCP Services

| Service | Purpose | Use Case |
|---------|---------|----------|
| `sequential-thinking` | Complex reasoning | When a problem needs it |
| `context7` | Library/API docs | Documentation queries |
| `fetch` | Web requests | URL-based queries |
| `github` | GitHub operations | PRs, issues, search |
| `memory` | Knowledge graph | Cross-session context |
| `MCP_DOCKER` | Docker operations | Container management, orchestration |
| `filesystem` | File operations | Read/write/search local files |
| `web_reader` | Web-to-Markdown | Web content extraction with images |

---

## Cost Anti-Patterns

| Anti-Pattern | Why | Correct Approach |
|--------------|-----|------------------|
| A helper whose measured cost is far above the work (the built-in `worker` took about 85,000 tokens for a one-to-four line edit) | The cost buys nothing | Edit it yourself, one file per step, or use a helper with minimal context and explicit commands whose measured cost is small |
| A broad search read inline, flooding the main context | Context bloat | An explore agent, when the sweep is large; its summary comes back |
| Independent helpers launched one call after another | Slow | Launch them together, when helpers are used at all |
| A swarm whose cost is not reported | The User cannot see what it cost | Report each helper's measured tokens in the same turn |

---

## Pre-Task Checklist (MANDATORY before any multi-step work)

Before starting any task, answer these questions:

| Question | Threshold | Action if Exceeded |
|----------|-----------|-------------------|
| How many files will I edit? | >1 file | Edit one file per step; a swarm only when each file's job is large enough to be worth the helper's measured cost |
| How many independent fix items? | >1 item | Do them one at a time yourself; parallel coder agents only when each is large enough to be worth the helper's measured cost |
| How wide is the search? | A broad sweep | An explore agent when the sweep is large; direct reads and greps when it is narrow |
| Is this a planning task? | Any | Plan it yourself; a planner agent only when the plan is large |

An exceeded threshold is a prompt to ask whether a helper is worth its cost, not an order to spawn one.

---

## Workflow Integration

### Phase 0: Pre-Work (NEW)

Before any Phase 1 planning:

1. **Understand the codebase context**: direct reads for a narrow question, an explore agent for a broad sweep (state its cost)
2. **Query MCP services** for documentation when the work needs current facts
3. **Check memory** for cross-session context

### Phase 1-5 Integration

Each phase starts by asking whether a helper is worth its cost here; the default answer is no. Then:
- MCP service queries when the phase needs current facts
- Swarm aggregation only when a swarm was spawned

---

## Pre-Edit Gate (MANDATORY BEHAVIORAL STEP — ALL agents, ALL file-modifying actions)

Before EVERY direct Edit, Write, or Bash call that modifies files, execute this protocol:

```
PRE-EDIT GATE:
1. STATE: "I am about to make [N] direct edit(s) to [files]."
2. COUNT: Is N > 1?
   - MAIN AGENT: edit ONE FILE PER STEP, never several in one step. A coder sub-agent swarm only when each file's job is large enough to be worth the helper's measured cost (the built-in `worker` helper took about 85,000 tokens to start, measured 2026-12-04; a lean helper with minimal context and explicit commands took 10,438), reported to the User in the same turn.
   - SUB-AGENT: STOP. Report back: "This task requires >1 file edit. Split into a swarm or re-assign." Do NOT spawn sub-agents. Do NOT proceed.
   - NO → STATE: "1 edit. Proceeding directly." Then execute.
3. AFTER: Run /vde-enforce to verify compliance.
```

This is NOT a description of best practices — it is a mandatory behavioral step that must be executed before every file-modifying action. Skipping the gate is itself a Rule 3 violation.

**Sub-agent refusal protocol:** If a sub-agent receives a task requiring >1 file edit, it MUST respond with:
> "This task requires >1 file edit. Split into a swarm or re-assign."
It must NOT proceed. Expanding scope beyond the assigned file/item is forbidden.

**No exceptions.** "Simple" fixes, "obviously correct" changes, "just a config update" — none of these override the gate. The gate is the spine.

## Sub-Agent Compliance (ALL agents — not just main agent)

Sub-agents (coder, tester, reviewer, scout, debugger, etc.) are bound by the same threshold:

- If a sub-agent receives a task that requires >1 file edit: it MUST report back to the main agent with: **"This task requires >1 file edit. Split into a swarm or re-assign."** It must NOT proceed with multi-file edits.
- Sub-agents must NOT silently expand scope beyond the single file/item assigned to them.
- If a sub-agent discovers additional files need changes during its work, it must STOP and report back rather than editing them directly.