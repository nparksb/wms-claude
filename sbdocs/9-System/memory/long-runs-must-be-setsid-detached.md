---
name: long-runs-must-be-setsid-detached
description: Session restarts kill subagents and run_in_background bash; launch long mvn runs with setsid nohup and write counts to files
metadata:
  node_type: memory
  type: feedback
  originSessionId: fb0cce36-2705-4fd8-9ec7-cf76e3a0286f
  modified: 2026-11-27T16:49:24.194Z
---

A Claude Code session restart kills every subagent and every `run_in_background` Bash task with it. On SBDEV-3172 (2026-11-27) this happened three times in one afternoon, and each time it wiped out ~20-minute full-suite runs across six worktrees. Agents also came back "stopped", leaving their work uncommitted.

**Why:** restarts happened about every 15–30 minutes. A run that lives inside the session never finished, so evidence had to be re-derived again and again.

**How to apply:**
- **Long runs (full unit lane, `-Pci`, mutant loops, PIT):** launch them as `setsid nohup <script> >/dev/null 2>&1 </dev/null &`. Have the script write its counts from the worktree's own `target/surefire-reports/TEST-*.xml` (and failsafe's) to a `.counts` file. Never parse a log, and never use a shared scratchpad log name, because sibling runs overwrite each other.
- **Watching:** use a Monitor over the counts files. Its pgrep must match the runner script names, not mvn: mvn's command line does not contain the worktree path.
- **Subagents:** keep tasks short ("finish within one restart window") and have them commit as soon as the work is green. A shared `mvn` they leave running dies with them.
- **State:** record the pipeline in `work_state_write` so a restarted session can resume.

Related: [[hub-tooling-shell-git]], [[subagents-must-write-deliverable-to-a-file]], [[never-print-process-command-lines]].
