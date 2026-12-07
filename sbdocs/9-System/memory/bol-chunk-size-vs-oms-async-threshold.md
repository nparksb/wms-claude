---
name: bol-chunk-size-vs-oms-async-threshold
description: "WMS BOL-shipped chunk size (40) sits under the OMS finishedShipping async threshold (50), so chunks run synchronously at ~0.19 s/parcel; SBDEV-4073 fix = sysprop 60"
metadata:
  node_type: memory
  type: project
  originSessionId: 3a2d7026-06f3-4515-a6d8-16bea93efd77
  modified: 2026-11-08T12:24:17.049Z
---

WMS `WMS_BOL_SHIPPED_OMS_CHUNK_SIZE` (SBDEV-3672, default 40, ceiling 60) and OMS `wms.finished_shipping.async_threshold` (SBDEV-3757, 50; config/wms.php in oms-laravel-api) were built the same day (2026-10-16) for the same 1,528-parcel BOL without knowing about each other. A finishedShipping call over 50 parcels is stored as a receipt and answered at once ("Received N parcels; processing"). At 50 or under it ships synchronously at ~0.19 s/parcel. So 40-parcel chunks each take ~8 s and hold the CLUB lane (c1wh BOL 12245859300: 30 chunks, 239 s).

**Why:** if either side's number changes, re-check the other. Chunks ≤ threshold = slow; > threshold = async, so the WMS marks the BOL delivered before the OMS ships it (failures surface via the OMS watchdog, not the WMS per-BOL status).

**How to apply:** Nam chose sysprop 60 on PRD, config only, no code (SBDEV-4073, 2026-11-08). The PRD OMS env override of the threshold is unverified; the OMS log line `finishedShipping: BOL answered` carries `mode`/`duration_ms`. Related: [[club-oms-chunking-rollout-dropped]] (a different chunk size, club line, stays 1).

**Verified 2026-11-19:** c1wh PRD at 60. BOL 12259834700 (817 parcels, 14 chunks) drained in 1.33 s, every answer `Received N parcels; processing`. All 4 PRD tenants are at 60 as of 2026-11-20 ~02:17 UTC (Nam). WSL/nywh post-change check DONE 2026-12-06 (see below). Still open: AC 2 needs a 1,000+ parcel BOL. ⚠ The documented trade-off is mostly already the status quo: on the SYNC path an OMS `Status:Error` 200 is still marked SENT (SBDEV-2736 Phase 1 is observe-only), so the WMS BOL status already shows CONFIRMED. WSL outbox 51343 (an Error answer) is SENT. Going to 60 loses only the `wms2.outbox.oms_rejected` counter, the WARN line and the answer text. OMS `answer()` returns the final verdict when the same payload is re-sent (the payload_hash dedupe), so the WMS can poll by re-sending.

**2026-12-06:** SBDEV-4073 moved to on dev (P103 merged to OMS develop via PR #1028 on 2026-11-20). Nam decided the P103 DEV Error Log check waits for the next REAL BOL on DEV whose receipt ends with an unprocessed parcel. Do not propose a synthetic 51-fake-parcel probe again: it leaves OMS DEV rows that can't be cleaned up, and there are no OMS DEV creds or DB access here.

**WSL/nywh check 2026-12-06:** WSL had 5 chunked BOLs (up to 943 parcels / 16 chunks), every chunk answered async, drain 0.14–1.41 s, 0 errors. Chunks of 50 or fewer go async too because `shouldReceive` routes any payload whose bol_key already has a receipt to the async path. nywh-hydra had only single-send BOLs of 45 parcels or fewer (sync, up to 10 s). nywh-shipitez has had no BOLs since 2026-02-11. WSL's outbox keeps ~6 days of rows, so use the `message` table (process ORDER_BATCH_SHIPPED) for older windows.
