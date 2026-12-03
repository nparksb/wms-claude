---
name: sweep-in-flight-branches-before-filing-a-ticket
description: "Before filing a \"proposed\" WMS ticket from a review finding, sweep remote branches + open tickets for the same site — a review lane reading origin/develop cannot see in-flight fixes"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 33a9076d-fffb-489e-b774-2ede5ebb0137
  modified: 2026-10-02T00:50:40.636Z
---

On 2026-10-02 I filed SBDEV-3632 (web/job cancel releases requested, not held share) from an Architect review finding. Within the hour it turned out to be a duplicate of SBDEV-3621: already `pr submitted`, branch pushed that day, fixing the same line plus three more sites. Nam had me close 3632.

**Why:** review lanes are told to read `origin/develop`, so every in-flight fix looks like an open defect to them. A finding being "real on develop" is not the same as "unowned".

**How to apply:** before filing (or proposing) a ticket for a code site, run both:
- `for b in $(git for-each-ref --format='%(refname:short)' refs/remotes/origin); do git diff origin/develop...$b -- <file> | grep -q '<literal>' && echo $b; done` (after `git fetch`)
- a ClickUp search for the method/class name in open + `pr submitted` tickets.

Also run `ListAgents`, since a busy peer session may own the branch. Related: [[consolidate-tickets-dont-file-one-per-finding]], [[derive-cross-repo-claims-from-origin-develop]], [[check-peer-sessions-before-resuming-a-ticket]].

**Same rule for PRs (2026-11-04):** opened wms2-api #617 (collision script, local branches) ~15 min after a peer session (owl-76) opened #616 for the same defect; #616 was broader and #617 was closed. **How to apply:** before branching a tooling/product fix, run `gh pr list --state open --search "<file or keyword>"` and `ListAgents` (ask peers on the same repo) — a defect one session hits, the peer that caused it is often already fixing.

**2026-11-20, a second miss (SBDEV-4194 duplicated SBDEV-3757's Phase 2/3):** a branch sweep is not enough. The OMS→WMS BOL result callback was already designed in `oms-laravel-api` `docs/plans/2026-10-13-async-finished-shipping-large-bol.md` and is owned by another developer on SBDEV-3757 (`in development`, urgent). It was found only by the architect lane, after filing. Before filing, also: (1) `clickup_search` the distinctive names (endpoint, job, table, column such as `callback_status`); (2) `git grep` the other repo's `docs/plans/` for the feature; (3) read the existing code's comments for "Phase 2" references to a plan.
