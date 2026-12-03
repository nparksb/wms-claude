---
name: doc-cite-sweeps-need-exhaustive-read
description: "sbdocs line-cite sweeps — a diff-mapped sweep moves correct cites onto wrong lines; samples underestimate; read every cite; \"two instruments\" sharing a filter are not independent"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 89027298-ed3b-4a48-ac9b-c50f5650e79d
  modified: 2026-11-29T05:34:03.749Z
---

Measured on the 2026-11-28 verify-docs pass after SBDEV-4227. The pass covered 29 wms2 docs and about 2,175 cites.

- **A diff-mapped sweep made things worse in places.** It remapped each `File.java:N` from the doc's last-verified SHA through `git diff`. That moved about 10 already-correct cites onto wrong lines, and it overwrote fresher manual fixes made earlier the same day (role-matrix `UtilRestController:334-335` became `:230-231`).
- **Sampling underestimates.** Reviewers sampled the "weak match" cites and estimated ~3% wrong. An exhaustive line-by-line read found 7.4% (48 of 648 in workflows/design), mostly bare table/diagram cites (`| 130 |`, `[line 1599]`) that the regex extractors never saw.
- **Two instruments sharing one filter are not independent.**
  - **Type filter:** the sysprop "companion default" count matched `String` constants only, so both instruments missed two `int` `_DEFAULT_VALUE`s. That falsely "disproved" a correct old figure (104/48).
  - **Comment stripping:** a perl stripper and a python stripper both treated the `/**` inside a `//` comment as a block-comment start (`AdminActionController.java:155`). That swallowed a real call site (`:207`), so the shared count of 210 was wrong; it is 211.

**Why:** a sweep that moves a correct cite is worse than leaving it, and agreement between instruments proves nothing when they share a predicate.

**How to apply:**
- For a doc-drift fix, run the sweep, then an exhaustive read of every remaining cite (line plus sentence), then an independent review.
- Never re-sweep a doc that got manual fixes the same session without excluding those lines.
- For counts, make the second instrument differ in its predicate (type-agnostic, string-aware), not just its tool.

Related: [[hub-evidence-discipline]], [[hub-scan-instruments-lie]].
