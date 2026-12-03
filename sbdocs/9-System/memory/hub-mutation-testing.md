---
name: hub-mutation-testing
description: "Mutation testing pitfalls (harness traps, PIT KILLED attribution, fixture bands). Hub: one line per member memory"
metadata:
  node_type: memory
  type: reference
  originSessionId: 4ddfcc59-1650-45c2-b27a-e5f4e6c95b90
  modified: 2026-11-02T03:20:57.298Z
---

Hub for **Mutation-testing traps**. Moved out of MEMORY.md on 2026-10-15 to keep the index under its size limit; each line links the member memory.

- [[mutation-harness-traps]]: Mutation harness traps (incl. pom version mutants: nonexistent version, insert-into-comment)
- [[pit-killed-does-not-mean-the-assertion-killed-it]]: PIT KILLED ≠ assertion killed it
- [[mutation-fixture-needs-a-row-in-the-dominant-value-band]]: Mutation fixture: row in dominant band
- [[cross-field-setter-silently-unpins-fixtures]]: Cross-field setter un-pins fixtures
- [[order-by-limit-1-needs-a-mirrored-test-pair]]: ORDER BY…LIMIT 1 needs a mirrored test pair
