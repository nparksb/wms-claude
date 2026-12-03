---
title: "Runbooks — MOC"
type: index
status: active
scope: runbooks
updated: 2026-07-09
tags: [moc, index, runbooks]
---

# Runbooks — MOC

Oncall-ready recovery playbooks for WMS / OMS operational events. Each runbook assumes the reader is in triage — pages are scannable, commands are copy-pastable, and every rollback / force path names its preconditions.

See also: [vault index](../../INDEX.md) · [runbook template](../../9-System/templates/wms-runbook-template.md) · [symptom index](../../_symptom-index.md)

---

## 1. How to read this folder

- **One runbook per recoverable failure mode.** If an operation has multiple distinct failure modes, they get their own files, not sections inside one.
- **Runbooks are oncall docs, not design docs.** When the background of a problem gets too long, spin off an architecture or investigation doc under `3-Resources/` and link back.
- Start at §2 (by scope), or jump in via the [symptom index](../../_symptom-index.md) if you have an error message but not a system.

---

## 2. Active runbooks

| Runbook | Scope | Severity | When to use |
|---|---|---|---|
| [wms1-cancel-preqa-parcel.md](./wms1-cancel-preqa-parcel.md) | wms-api v1 | SEV3 | Cancelling **one** parcel of a multi-parcel order that is **not yet packed** (state < PACKED 650) — standard `POST /rest/order/cancelPositions`, no manual SQL. Covers the correct `batch_id`/`unique_id` payload, per-parcel isolation (each parcel is its own `customerorder`/batch), and `cancelOrder` → batch-finalize verification |
| [wms1-cancel-packed-parcel.md](./wms1-cancel-packed-parcel.md) | wms-api v1 | SEV3 | Cancelling a customer order past QA (state ≥ PACKED 650) — REST blocks this for PICK_PACK, runbook covers the CLUB REST path and the manual-SQL path with OMS notification + BOL cleanup |
| [wms1-revert-shipped-order-to-cancelled.md](./wms1-revert-shipped-order-to-cancelled.md) | wms-api v1 | SEV3 | Reverting an order that WMS shipped *after* OMS cancelled it — order state 700/800 with parcel still on `Shipped`. Covers the pallet-detach, Option A (parcel→Clearing only) vs Option B (return quantities to source stockunits), sibling-order safety, and BOL-position rollback |
| [wms2-resend-picking-finished-notification.md](./wms2-resend-picking-finished-notification.md) | wms2-api v2 | SEV2 | OMS reports "No Parcel Found" / QA does not trigger after picking — dropped `ORDER_BATCH_PICKING_FINISHED` notification due to double `afterCommit` registration. Covers curl resend, `batch_criteria.batch_label` fix, direct OMS SQL repair, and outbox INSERT fallback |
| [wms1-release-orphaned-stock-reservation.md](./wms1-release-orphaned-stock-reservation.md) | wms-api v1 | SEV2 | Pick line stuck on "Not enough stock on location" while the SKU report shows stock present (Total = Reserved). Confirms the reservation is held by no live picking/replenish order, then releases it (supervised `reservedamount` correction, in-app stock move, cycle count, or physical fallback) so the order ships. Worked example: BW23CPN / 10-B01 |
| [wms2-sku-trim-data-cleanup.md](./wms2-sku-trim-data-cleanup.md) | wms2-api v2 | SEV3 | Phase 2 of plan 260610 (SKU trim normalization) — per-tenant `itemdata.item_nr`/`name` whitespace cleanup. Collision census, duplicate-pair resolution (e.g., hydra `BONMFPN23`), gated trim UPDATEs, and the Phase 1b deploy sequencing choreography |
| [wms2-unstick-held-outbox-aggregate.md](./wms2-unstick-held-outbox-aggregate.md) | wms2-api v2 | SEV2 | SBDEV-2381 fail-closed gate aftermath — an OMS event stuck behind a lower-`id` `FAILED_TERMINAL` sibling holds the later PICKING_FINISHED for that order. Diagnosis query, re-drive vs. manual mark-SENT (per-tenant SQL on `outbox_message`), and the paired stuck-aggregate metric prerequisite |
| [wms2-apply-pending-tenant-flyway.md](./wms2-apply-pending-tenant-flyway.md) | wms2-api v2 / DEV + UAT + PRD | SEV3 (SEV2 on PRD) | Deploy step for every PRODUCTION promotion, every UAT `wms2-api:rc-*` release, and every DEV `develop` merge carrying a new `V2.2.x` — bring **every** tenant DB up to that environment's branch `db/migration` set (`develop` / `release` / `main`). Tenant list is discovered from the landlord, so newly onboarded clients are picked up automatically. Covers the required `--env dev\|uat\|prd` profile (each has a different landlord DB name, and PRD a different role `wms2_landlord_app`; DEV's is `dev_landlord`, *not* the stale `landlord` beside it), the PRD `--confirm-production` gate + behind-upstream refusal + the live-v1-databases co-tenancy hazard, the DEV auto-deploy ordering that removes the pre-deploy window, the `--status`/`--apply` driver script, the manual baseline path for DBs with no `flyway_schema_history` (V2.2.03 is a non-idempotent `ADD COLUMN`), the landlord `L00x` deploy gate that Flyway does **not** manage, and checksum-drift / partial-migrate recovery |
| [wms2-tenant-warehouse-onboarding.md](./wms2-tenant-warehouse-onboarding.md) | wms2-api + OMS + portal v2 / DEV + UAT + PRD | SEV3 · **draft** | Onboarding a **new client or warehouse** onto WMS v2 (SBDEV-3193, absorbs SBDEV-1535). One-time per-env prerequisites (landlord `CREATEDB CREATEROLE`, `create-realm`, issuer alignment, wildcard DNS/TLS), New Tenant Wizard → Facilities ▸ "Set up WMS warehouse" (idempotent `PUT /landlord/tenants/{t}/warehouses/{w}`: DB + role + Flyway + sysprops + 4 landlord rows, then OMS-side Keycloak groups/claims/redirects), manual follow-ups (pool size 2/0, predictable `admin` password, reporting DB), a 14-row verification checklist, deactivate/reactivate SQL, and the two-key trap (`<wh>-<tenant>` discovery vs `first4(tenant)-<wh>` routing). Traefik/Portainer sections await infra (Joe) |
| [sbdev-4106-message-created-backfill.md](./sbdev-4106-message-created-backfill.md) | wms2-api v2 / PRD | SEV3 · **proposed** | One-off backfill of NULL `message.created` on legacy v1 resend rows (WineCo 51, ShipItEz wh01 7), so that `CleanUpOldMessagesJob` can age them, and the originals they pin, out. Guarded per-tenant `DO` block, an id-file rollback record, and a DEV dry run that also showed the guard refusing a re-run. **Blocked until SBDEV-4095 is on prod.** Rollback only works until the next nightly run moves the rows to `message_archived` |
| [wms2-dev-rollback-to-immutable-image.md](./wms2-dev-rollback-to-immutable-image.md) | wms2-api v2 / DEV | SEV3 | Roll DEV `omsv2-wms` stack (`wms-api` + `wms-cron`) back to (or pin to) an immutable `:develop-<sha>` image in Portainer, then restore `:develop`. Schema-delta and shared-DEV checks before pinning, verifying via `/actuator/info` `image.commit`, and the trap that a pinned stack silently swallows develop deploys (SBDEV-4081) |
| [wms1-verify-move-stock-lost-update-on-dev.md](./wms1-verify-move-stock-lost-update-on-dev.md) | wms-api v1 | VERIFY | **Verification**, not remediation — proves the SBDEV-3003 Move Stock lost-update fix holds on WineCo v1 dev. Concurrent-replay test via the API (isolates the API fix from the UI guard, which deploy separately), UI double-tap, and the club-run case where 2+ orders split ONE shared staging stock unit — the scenario that killed two candidate fixes and which no automated test can cover (v1 IT lane dead, SBDEV-2384). Carries the full `PUT /rest/order/create` CLUB payload with every required field, the duplicate-removal detector for finding existing victims, and three traps that cost real round trips: `created` is warehouse-local while `now()` is UTC (empty result reads as "nothing happened"), `priority` is 1–5 on input not the stored scale, and `activateBatch` wants the numeric PK while `runClubLine` wants the batchid string |
| [SBDEV-2481-stale-pick-line-move-qa-checklist.md](./SBDEV-2481-stale-pick-line-move-qa-checklist.md) | wms-api v1 | QA checklist | Manual test plan for the SBDEV-2481 fix (PR #176) — verify pick lines realign (not-started) or moves block (active picking) on fixed-assignment / unit-load / stock / replenish / nirvana moves, plus outbound + split pass-through regression guards. Includes precondition setup, 11-scenario matrix, and SQL verification |

---

## 3. Dataview — runbook inventory (Obsidian only)

```dataview
TABLE scope AS "Scope", severity AS "Severity", last_verified AS "Last verified"
FROM "2-Areas/runbooks"
WHERE type = "runbook"
SORT last_verified DESC
```

```dataview
TABLE scope AS "Scope", last_verified AS "Last verified", updated AS "Updated"
FROM "2-Areas/runbooks"
WHERE type = "runbook" AND last_verified AND (date(today) - date(last_verified)) > dur(90 days)
SORT last_verified ASC
```

---

## 4. Conventions

- **`type: runbook`** — mandatory on every file here.
- **`severity:`** — `SEV1` (paging, customer-facing outage), `SEV2` (degraded ops), `SEV3` (manual intervention, no alert).
- **`alert:`** — the exact alert name, ticket pattern, or support escalation phrase that maps here. A runbook with no `alert:` is hard to find when it's 2am.
- **`last_verified:`** — re-verify every **90 days** or after any underlying code change that touches the runbook's SQL / commands. Update `verified_by` too.
- **Command-level specificity.** No "contact the DBA" — write the exact SQL they'll run. If the command varies by env, name the variable and show where to look it up.
- **Every destructive block inside a transaction.** `BEGIN` / verify / `COMMIT`-or-`ROLLBACK`. Never present a raw `UPDATE`/`DELETE` as standalone.
- **Cite code line numbers** for any behavior the runbook depends on, so future drift is obvious when the line moves.

---

## 5. Adding a new runbook

1. Start from the [runbook template](../../9-System/templates/wms-runbook-template.md).
2. File name: `<system>-<action>.md` — e.g. `wms1-cancel-packed-parcel.md`, `wms2-unstick-stuck-pickingorder.md`, `oms-retry-failed-batch.md`.
3. Fill the frontmatter — especially `alert`, `severity`, `last_verified`, `verified_by`, `related`.
4. Follow the template sections: triage → diagnosis → recovery → escalation → verification → post-incident → related.
5. Add a row in §2 above.
6. If the runbook answers a recurring support symptom, register it in [_symptom-index.md](../../_symptom-index.md).
