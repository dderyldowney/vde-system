# Pull Request: Submission of Beskar
<!-- @forge (Governance Sentinel) -->

> **MANDATE**: PR Title MUST follow Conventional Commits: `type(scope): description` or `type!: description`.

### **I. Context (The Why)**
*Summary of the mission and intent.*

### **II. Signet Link (Mission Tracking)**
- [ ] **Unbreakable Link**: Closes # (Must use 'Closes #N' to auto-close the Signet)
- [ ] **Project item**: the item is in the owner's private Project with its Goal, the pull request is added to it (`wo place pr N GOAL`); Waiting on = You at the halt, Done at the merge

### **III. Test evidence (RED and GREEN)**
**Mandatory Evidence of the Heartbeat**:
- [ ] **RED**: *Describe/Link the failing test created, and paste its literal failing run below.*
- [ ] For a behaviour-preserving refactor, write `RED: not applicable (refactor)` and paste the passing characterization run from before the change in its place (`.gemini/RULES/workflow.md`).
- [ ] **GREEN**: *The same test passing after the change; paste its literal passing run below. Both the RED run and the GREEN run must appear in this PR.*
> **MANDATE**: Paste the **LITERAL TERMINAL OUTPUT** of the verification suite below. Paraphrasing or summaries are forbidden.
```text
(Paste terminal output here)
```

### **IV. File Impact List (The Beskar Plates)**
*List of files created or modified in this strike.*

### **V. Architectural Tagging Report (@armor | @forge | @shared-law)**
> **MANDATE**: For EVERY strike, you MUST list each touched artifact and its classification according to the **Test of the Two Fires**.

| Artifact | Classification | Justification |
| :--- | :--- | :--- |
| (Path) | `@armor` / `@forge` / `@shared-law` | (Brief reason) |

### **VI. Refactoring Rationale (The Refiner's Fire)**
*Explain why the code was structured this way. How does this strengthen the armor of the VDE?*

### **VI. Discussion Summary (The Signet's Record)**
*Briefly summarize any key decisions recorded on the Signet (Issue) that guided this forge.*

### **VII. Checklist of the Creed**
- [ ] **Focused Strike**: Scope is strictly limited to the Signet; no tangential changes.
- [ ] **UAP Enforced**: \`bin/vde-enforce-uap.zsh\` passes.
- [ ] **Spine Check**: \`bin/vde-spine-check.zsh\` is green.
- [ ] **Gateway Passed**: \`gateway-pillars.feature\` is 100% successful.
- [ ] **Proof of Life**: \`proof-of-life-the-contract.feature\` is certified.
- [ ] **Dual-Gate Review**: Code-reviewer sub-agent has audited and approved the changes.
- [ ] **Documentation**: \`docs/guides/getting-started.md\` and \`docs/operations/installation.md\` are updated.

---
**This is the Way.**
