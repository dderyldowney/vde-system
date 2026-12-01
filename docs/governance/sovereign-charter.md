# SOVEREIGN CHARTER
<!-- @shared-law (Sovereign Law) -->
# VDE Sovereign Charter: The Law of the Two Projects

This Charter defines the dual-mission architecture of the VDE. It is the foundational covenant that ensures the absolute integrity of the product and its governed evolution.

---

## I. The Sovereign Architecture Definition

The VDE ecosystem is architected as two distinct projects that operate independently but work in hierarchical harmony to ensure the absolute integrity of the product and its development.

### 1. Project 1: The Armor (The VDE Engine Product) — @armor
**The Armor** is the physical, student-facing product—the core engine that enables the Virtual Development Environment.

*   **Individual Use**: Providing a robust, isolated, and standardized CLI for "Foundlings" (students) to ignite development Spokes (VMs). It handles container orchestration, network isolation, and workspace management.
*   **Target**: **Specific**. It serves *this* project (VDE) and its specialized container requirements.
*   **Sovereign Dependencies**: It depends **exclusively** on the **Unyielding Tetrad** (zsh, git, docker, ssh).
*   **AI-Blindness**: It is designed to be **AI-unaware** and **Hub-blind**. It must function perfectly without any Project 2 components or `gh` CLI access.
*   **Integrity Gate**: Protected by the **Lightweight Technical Gate** (`bin/vde-check-tetrad.zsh`).
*   **Architectural Tag**: `@armor` — Explicitly marks all Project 1 related files.

### 2. Project 2: The Forge (Development AI-Governance System) — @forge
**The Forge** is the universal development, auditing, and governance rig.

*   **Individual Use**: Enforcing the **Rule Spine** (Mandalorian Creed) and Mandates during the development lifecycle. It owns "GitHub Life," managing Issues, PRs, CI/CD, and release synchronization.
*   **Target**: **Universal**. It serves **"Any Thing"**—tools and protocols that could theoretically serve *any* project (regardless of tech stack) to ensure governed development.
*   **Core Tools**: It uses the **GitHub CLI (`gh`)** as its foundational binary to interact with the Hub. It includes all agent instructions, Forge rules, and CI workflows.
*   **Role**: It acts as the "Architect" that builds the Armor.
*   **Architectural Tag**: `@forge` — Explicitly marks all Project 2 related files.

### 3. The Spinal Cord (The Foundation) — @shared-law
**The Spinal Cord** represents the shared files and foundational pillars that both projects rely upon to maintain the integrity of the combined system.
*   **Architectural Tag**: `@shared-law` — Explicitly marks all shared foundational files.

---

## II. Operational Modes

To maintain strict focus and project separation, the VDE utilizes two primary operational modes:

1.  **Armor Mode**: Activated by the command "We are in Armor mode". The agent automatically switches focus to Project 1 (@armor) files and runtime product requirements. This is the top-level view of work until told otherwise.
2.  **Forge Mode**: Activated by the command "We are in Forge mode". The active work surface is @forge and allowed @shared-law files only. However, unless explicitly stated otherwise, the PRIMARY MISSION TARGET is the Armor product (@armor). Any change to Forge should be designed and evaluated by how well it improves the creation, reliability, and maintainability of Armor. Think: "Forge mode, Armor mission" — we touch Forge to better build Armor, not for its own sake. This is the top-level view of work until told otherwise.

**The Decision Rule**: When working on the Armor, if a change is needed to the Forge to better create the product, the mode must be explicitly switched to Forge mode.

### Forge-only development artifacts (not part of the Armor)

`plans/` and `conductor/` are development artifacts of the Forge. They are working material for the people and agents who build VDE, not part of the student-facing Armor. In armor-only mode nothing reads or executes them: no Armor command sources a script from either directory. Three things refer to them, none of which the Armor needs: the Forge's Heavy Governance Gate (`bin/vde-enforce-uap.zsh`) enforces a Ghost Zone rule on `plans/`: it reports any subdirectory of `plans/` other than `scripts` and `archive`, names it and halts the audit (Rule 3), but never deletes anything (move the directory under `plans/archive/` or remove it deliberately, then re-run the audit); the `vde prune` housekeeping command tidies old files under `plans/` and `plans/scripts/` and simply skips them when the directory does not exist; and the agent startup checklist reads `plans/session_handover_remediation.md`.

Because they are not product code they are deliberately outside the audit's strict checks. In particular the zsh shibboleth check (`lib/vde-shibboleth`, enforced by `bin/vde-enforce-uap.zsh`) excludes `plans/` and `conductor/`, together with the retired code in `bin/archive/`. Every other tracked zsh file, including any under `docs/`, `tests/docker/` or `.github/`, is swept. That exclusion list lives in `VDE_SHIBBOLETH_EXCLUDED_PREFIXES` in `lib/vde-shibboleth`. The audit judges the COMMITTED bytes as well as the working copy (a fix that exists only in the working copy does not count until it is committed), and the pre-commit hook sweeps the STAGED zsh files. The shrink-only baseline check compares against `origin/develop` (override with `VDE_SHIB_BASE_REF`); the pre-push gate refreshes an `origin/*` base ref first (a local ref named by the override is yours to keep current), and a clone without that ref (a fork cloned from `main`, or offline with no cached ref) must fetch it or set the variable, or the audit fails closed. In a shallow checkout (what CI uses) there is no merge-base, so the check first deepens the clone until it finds one; if it cannot (offline, or a very old branch) it falls back to comparing against the base tip, which can block a branch whose baseline still lists an entry the base removed after the branch was cut until `develop` is merged forward, but never lets growth through.

---

## III. The Hierarchical Component Outline

*   **VDE Sovereign System**
    *   **Project 1: The Armor (@armor)**
        *   **Code (Binaries)**: `bin/vde`, `bin/ssh-vm`, `bin/vde-init`, `bin/vde-rebuild`, `bin/vde-ps`, `bin/list-vms`, `bin/vde-info`, `bin/vde-port`, `bin/vde-health`, `bin/vde-images`, `bin/vde-stats`, `bin/vde-logs`, `bin/vde-bootstrap`, `bin/vde-cluster`, `bin/vde-dns-check.zsh`, `bin/vde-spine-check.zsh`, `bin/vde-check-tetrad.zsh`.
        *   **Code (Libraries)**: `lib/vde-core`, `lib/vde-constants`, `lib/vde-shell-compat`, `lib/vm-common`, `lib/vde-docker`, `lib/vde-ssh`, `lib/vm-lock`, `lib/vde-naming`, `lib/vde-path-utils`, `lib/vde-progress`.
        *   **Data**: `data/vm-types.json`, `data/vm-types.conf`, `data/vm-types.schema.json`.
        *   **Docs**: `docs/operations/installation.md`, `docs/guides/getting-started.md`, `docs/guides/foundling-guide.md`.
        *   **Tests**: `tests/unit/*.zsh` (Engine Unit Tests).
        *   **Rituals**: Engine Ignition (`vde init`), Spoke Smelting (`vde rebuild`), Transversal Bridge (`vde enter`).
    *   **Project 2: The Forge (@forge)**
        *   **Code (Binaries)**: `bin/vde-enforce-uap.zsh`, `bin/paired_update_enforcer`, `bin/cleanup-ports`, `bin/vde-tactical-sweep.zsh`.
        *   **Code (Libraries)**: `lib/vde-audit`, `lib/vde-metrics` (Generic Governance).
        *   **Docs**: `AGENTS.md`, `GEMINI.md`, `docs/development/github-lifecycle.md`, `docs/development/contributing.md`.
        *   **Tests**: `tests/features/*.feature` (BDD Features), `tests/features/steps/*.py` (Step Definitions), CI/CD Workflows.
        *   **Rituals**: The Signet and Chronicle (GitHub Flow), Code Review Gates, AI-Agent Dispatch.
    *   **The Foundation (@shared-law)**
        *   **The Spinal Cord**: The foundational bridge and shared law defining the relationship between Armor and Forge.
        *   **Docs (The Gospel)**: `docs/architecture/overview.md`, `docs/architecture/data-flow.md`, `docs/changelogs/current.md`, `docs/governance/vde-spec.md`, `USE_CASES.md`, `VDE_ANALYSIS.md`, `PROJECT_STATUS.md`, `docs/governance/sovereign-charter.md`, `docs/api/library-api.md`.
        *   **Records**: `.gemini/STATE/MEMORY.md`.
        *   **Infrastructure**: `Makefile`, `.gitignore`, `.editorconfig`.

---

## III. How They Work Together (The Symbiotic Covenant)

The relationship is hierarchical: **The Forge builds the Armor.**

1.  **The Foundation Link**: The Forge cannot be lit without the Armor. The Heavy Gate (P2) ALWAYS trips the Technical Gate (P1) first.
2.  **The Shielded Product**: During development, we use the Forge (AI agents, `gh`, CI/CD) to modify the codebase. However, the resulting code (The Armor) is meticulously decoupled so that it remains purely driven by the Tetrad.
3.  **The Forge Restriction (Core Tenet)**: The Forge (AI-Agentic Intelligence, GitHub automation, and Governance auditing) burns exclusively for the Armorer-Architect during the development strike. Once the Armor is forged and delivered to the Foundling, the Forge is quenched. The Forge SHALL NOT be running, available, or accessible during the student's primary runtime. The Armor must remain 100% autonomous, deterministic, and AI-blind.
4.  **The Decision Rule (Test of the Two Fires)**: Before a strike acts, classify the strike:
    - **Armor Strike (@armor)**: Satisfies a physical runtime requirement for the specific VDE product (Naked Machine Audit).
    - **Forge Strike (@forge)**: Satisfies a universal requirement for governed development, "Any Thing" automation, or AI discipline (Governance Guard Audit).
    - **Shared-Law Strike (@shared-law)**: Modifies the foundational bridge or pillars used by both (Symbiotic Link Audit).

4.  **The Strike line**: every Pull Request body carries a `Strike: @armor`, `Strike: @forge` or `Strike: @shared-law` line (checked by the `pr-evidence` CI job), and every tracked file carries its own owner, either as a tag inside the file or as a line in `docs/governance/ownership-manifest.txt`. The classification of every touched artifact is therefore recorded in the file and in the Chronicle, which builds the empirical database of architectural ownership.

## IV. Sovereign Tagging Specification

To ensure total architectural accountability, all artifacts MUST adhere to the following specification:

### 1. The Positioning Law
Architectural tags sit exclusively on **line 2 or 3**. Line 1 is reserved for shebangs, primary document headers, or JSON root structures.

### 2. The Literate Syntax Standard
| Language / Format | Literate Syntax | Example |
| :--- | :--- | :--- |
| **ZSH / Python / Shell / ENV** | `# @tag (Effect)` | `# @armor (Engine Core)` |
| **JSON / JSON-Schema** | `"@tag": "(Effect)",` | `"@shared-law": "(Data Schema)",` |
| **Markdown** | `<!-- @tag (Effect) -->` | `<!-- @forge (Governance) -->` |
| **YAML / Dockerfile** | `# @tag (Effect)` | `# @armor (Base Image)` |
| **SQL** | `-- @tag (Effect)` | `-- @shared-law (Storage)` |
| **INI / CONF / TXT / registry and plain-data text** | `# @tag (Effect)` | `# @armor (Beskar Registry)` |
| **No comment syntax: images, archives, strict JSON whose schema rejects extra keys** | no tag in the file; one line `@tag path` in `docs/governance/ownership-manifest.txt` | `@shared-law docs/imgs/vde-system-logo.png` |

The audit judges every tracked file (git index), in every directory, except retired code under `bin/archive/`: a text file needs its tag on line 2 or 3; a file that cannot carry one needs a manifest line; a symbolic link is owned through its target. A manifest entry for a file that now carries a tag, for a path that is not tracked, or with an unknown owner is an error, so the manifest can only shrink toward the files that truly cannot hold a tag.

### 3. Verification
Tag compliance is verified by the **UAP Sentinel** via the **Universal Architectural Regex**. Non-compliant artifacts constitute a **Protocol Fracture** and must be remediated before any further work proceeds.

## V. The Agent Isolation Law (The Law of the Two Keyrings)

VDE has its **own** ssh-agent, separate from the user's. This Law binds **both** projects: the Armor (the standalone, student-facing product) and the Forge (the development rig and its tests), in daily operation and in tests alike.

### 1. VDE's Agent
*   **Where it lives**: entirely inside `~/.ssh/vde` (the `VDE_SSH_DIR`). It listens on the dedicated socket `~/.ssh/vde/agent.sock` (`VDE_SSH_AGENT_SOCK`), and `~/.ssh/vde/agent_env` records it.
*   **What it holds**: exactly VDE's allowed key set, preloaded onto it: `vde_student`, the key for the Spokes' `devuser` account.
*   **What identifies it**: the socket path alone. An `agent_env` that records any other socket (the user's agent, a legacy agent on a random `/tmp` socket) is invalid and is replaced; an agent on any other socket is never VDE's to use, stop, clean up or kill.

### 2. The User's Agent
*   VDE tooling, tests and the Forge SHALL NOT use, read, load keys into, forward, or kill the user's personal agent (or the desktop session's agent), and SHALL NOT read the user's own keys in `~/.ssh`.
*   VDE knows only two identities: `devuser`, the account inside the Spokes, and `~/.ssh/vde`. The local user is the person at the keyboard and is not VDE's concern.
*   VDE's agent is never exported into the user's shell. It is started in a subprocess (`vde ssh-setup start`, the spine check, `ensure_ssh_agent`).

### 3. Connections to Spokes
*   Every host entry VDE generates pins `IdentityAgent` to VDE's socket with `IdentitiesOnly yes`, so `ForwardAgent` forwards only VDE's agent. This holds for the template (`templates/ssh-config.tmpl` and its generated artifacts), the `lib/vde-ssh` generators, and `bin/add-vm-type`; `bin/ssh-vm` pins the same agent.
*   The socket VDE mounts into the Spokes is VDE's own (`vde_get_host_ssh_sock`); it never falls back to the caller's `SSH_AUTH_SOCK`.

### 4. The Forge's Tests
*   Step definitions and helpers use only VDE's agent, through `tests/features/steps/ssh_helpers.py`. If it is not running they start it the VDE way and never fall back to the user's agent.
*   Cleanup helpers delegate to `bin/ssh-setup cleanup`, which is an allowlist: only a stray agent on a socket inside `~/.ssh/vde` is ever killed.

### 5. The Fail-Safe
Ownership is established by the dedicated socket path (section 1): VDE may adopt and record a responsive agent found on `~/.ssh/vde/agent.sock`. Outside that path ownership is never assumed: an agent on any other socket is left alone, and VDE says so.

On the dedicated socket itself, when VDE cannot be sure what it would be acting on (a socket that does not answer, a recorded PID that cannot be found or now belongs to another process, a path that cannot be resolved), VDE kills, deletes and replaces nothing and reports it instead.

A directory (or any other non-socket) found on the dedicated socket path is a blocked agent, not a stale one: Docker creates it, empty and owned by root, when a Spoke starts before the agent is listening (Signet #616). VDE removes it only with `rmdir`, which cannot remove a directory that has contents (and which succeeds on Docker's root-owned directory, because the user owns the folder it sits in). Otherwise it leaves the path untouched, names the cause and prints the exact command for the person to run; it never deletes data it did not create and never reaches for root. `vde start` therefore starts the VDE agent before it runs Docker, and refuses to start a Spoke when the agent cannot be started (`vde_preflight_agent_socket`). The generated Compose manifests close the same hole for anything that runs Docker Compose on them directly: both agent-socket mounts use the long form with `bind.create_host_path: false`, so Docker refuses to start the container instead of creating the directory (Signet #618).

`ssh-setup cleanup` is the separate, narrower case of section 4: it kills only a stray agent whose own command line shows it was started on a socket inside `~/.ssh/vde` (never the dedicated one, the one `agent_env` records, or the one the caller exports), and compares resolved absolute paths only.

---

**This is the Way.**
