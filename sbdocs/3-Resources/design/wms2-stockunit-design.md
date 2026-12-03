---
type: design
status: active
system: wms2
last_verified: 2026-09-30
verified_by: "SBDEV-3984 doc pass 2026-11-02: re-verified ONLY the §3 amount-parse note (formerly the bulkTransferToDamaged 500 known gap) and the ledger-table parse mention, against branch bugfix/SBDEV-3984-stockunit-amount-exact-parse, merged to develop as #600 6099204f on 2026-11-02 and deployed to dev. `last_verified` deliberately NOT bumped. Prior: SBDEV-3755 doc pass 2026-10-13 — re-verified ONLY the §2 `transferStockToUnitLoad` row, the §6 'Key invariant' paragraph and the §10 `transferStockToUnitLoad` overload row, by reading `StockunitBusinessService`, `ReplenHoldPolicy`, `TransferOutcome`, `ReplenishmentMaintenanceTrigger` and the four opt-in call sites (`MobileReplenishService`, `PickingorderBusinessService`, `StockunitService`, `UnitloadService`) in worktree .claude/worktrees/wms2-api/SBDEV-3755-fix1 (branch fix/SBDEV-3755-transferstock-replen-held-opt-in @ 75346acd, unmerged, stacked on PR #510). `last_verified` deliberately NOT bumped; nothing else in this doc was re-derived. Prior: SBDEV-3688 doc pass 2026-10-08 — re-verified ONLY the UnitloadService create rows (createUnitload both shapes, createNewUnitload, mintUnitloadLabel/nextFreeLabel) against branch fix/SBDEV-3688-refuse-taken-minted-label (unmerged; on develop until it merges, the label-less overloads still return an existing unit load). Prior: SBDEV-3622 doc pass 2026-10-02 — re-verified ONLY the adjustReservedAmount rows/notes (method table, transaction note, ledger row, the two recalculation notes, new preview GET + UI dialog pointer) against branch bugfix/SBDEV-3622-adjust-reserved-attributes-cut (unmerged, stacked on SBDEV-3621 PR #444). Prior: SBDEV-3618 doc pass 2026-10-01 — re-verified ONLY the new §6 shared-arithmetic paragraph (ReservationShare, ownShareOfReservation delegation) against branch bugfix/SBDEV-3618-recalc-held-share. Prior: SBDEV-3605 doc-drift pass 2026-09-30 — re-verified ONLY the new §6 holder-invariant subsection against branch SBDEV-3605 @ a1b8d5e1 (MobileReplenishService.ownShareOfReservation, applyExplicitSourceToOrder's two-row release) and the plan's own DEV-wineco measurement (430 exact / 1,753 leak, 1,658 stranded / 55 under). NOTHING ELSE in this doc was re-derived on this pass — treat every other claim as carrying its previous verification date. Prior: Claude (SBDEV-3382) — full-move stockrecord table re-derived from origin/develop + SBDEV-3382; line-number columns dropped (they had drifted). Earlier: Claude (SBDEV-3135) — caching section only: expiry policy, cache-key prefix, SpEL example and all eviction method names re-derived from origin/develop. The stock-mutation-path call-site list was NOT re-verified."
tags: [wms2, stock, inventory, unitload, reservation, caffeine, multi-tenant]
---

# WMS2 Stock Unit / Unit Load Design

Module-level design for the `Stockunit` / `Unitload` inventory layer in `v2/wms2-api`.
Audience: engineers about to touch any code path that reads or writes stock quantities, reservations, or unit-load placement.

See `wms1-stockunit-design.md` for the v1 baseline. §10 of this document covers differences.

---

## §0 Module Inventory

| Class | Role | Covered in |
|---|---|---|
| `Stockunit` (entity) | Physical stock record: SKU + qty + reservation | §4 |
| `Unitload` (entity) | Physical container holding stock units | §4 |
| `UnitloadRecord` (entity) | Immutable audit log of every unit-load movement | §4 |
| `UnitloadType` (entity) | Container type master (`stockunitallowed`, `differentstockallowed`, `unitloadallowed`, `onotherunitloadallowed`) | §4 |
| `PickingorderUnitload` (entity) | Tote/pallet assigned to a picking order | §4 |
| `StockunitService` | User-facing mutation API (transfer, lock, adjust, label) | §2, §3 |
| `StockunitBusinessService` | Core mutation primitives (create, transfer, changeAmount, changeReservedAmount, sendToNirvana) | §2, §3 |
| `UnitloadService` | Unit-load creation, deletion, label reprint | §2, §3 |
| `UnitloadBusinessService` | Unit-load placement primitives (sendToNirvana, transferToLocation, transferToCarrier) | §3 |
| `UnitloadRecordService` | Writes `UnitloadRecord` audit rows | §3 |
| `MobileMoveUnitloadService` | Mobile handheld unit-load move flow | §8 |
| `PickingorderUnitloadService` | Associates totes/pallets with picking orders | §8 |
| `StockunitRepository` | JPA repo with native queries for stock queries | §9 |
| `UnitloadRepository` | JPA repo with native queries for unit-load queries | §9 |
| `CacheConfig` | Caffeine L1 cache configuration (sysprops, clients, locations, itemdata) | §7 |
| `ItemdataService` | Cached SKU lookup (`@Cacheable("itemdata")`) — called frequently by stock mutations | §7 |
| `ReplenishmentOrderMaintenanceService` | Re-evaluates open replenishment orders after stock moves | §8 |
| `PickingorderBusinessService` | Calls `changeReservedAmount` + `transferStockToUnitLoad` at pick-confirm | §8 |
| `BillofladingService` | Calls `transferStockToUnitLoad` at BOL close | §8 |
| `MobileCycleCountService` | Reads stock units for cycle count scope | §8 |
| `WmsConstants.BusinessObjectLockState` | Integer lock-state constants on `entityLock` field | §5 |
| `WmsConstants.StockRecordType` | String type constants written to `Stockrecord.type` | §5 |
| `WmsConstants.CODE_*` | Activity code strings threaded through every mutation | §5 |

---

## §1 Purpose

### What it does

The stock unit / unit load subsystem is the **source of truth for physical inventory** in WMS2.

- A **`Stockunit`** records that a specific SKU (`itemdata_id`) for a specific client (`client_id`) is physically located on a container (`unitload_id`) in some quantity (`amount`). The `reservedamount` field tracks how much of that quantity is already committed to open orders — the available quantity is always `amount − reservedamount`.
- A **`Unitload`** is a physical container (box, tote, pallet, cart …) sitting at a named storage location (`storagelocation_id`). Containers can be nested: a box can sit on a pallet via `carrierunitload_id`.
- Every mutation writes an immutable audit row to `Stockrecord` (stock moves) or `UnitloadRecord` (container moves).

### What it deliberately does NOT do

- No cross-client stock merging — each `Stockunit` belongs to exactly one client.
- No soft-delete — zero-amount stock units are sent to the "Nirwana" unit load and marked `GOING_TO_DELETE (2)`; **no cleanup job deletes them.** A `git grep` of both repos' `src/main` (2026-09-24, SBDEV-3500) found no `stockunit`/`unitload` repository `delete*`/`remove` call and no `DELETE FROM stockunit|unitload` in `db/migration`; the UI's "delete container" (`UnitloadService.deleteUnitLoad`) is itself a send-to-Nirwana. Blind spots: both repositories extend `CrudRepository`, so a Spring Data REST `DELETE` route was not ruled out, and DB-side functions/triggers were not swept. PRD agrees — c1wh holds 11,600 lock-2 stock units (oldest 2022) and 16,240 lock-2 unit loads. They are hidden from the Handling Units grids by lock instead.
- No multi-SKU merging — `transferStockToUnitLoad` rejects mixed-SKU transfers when `UnitloadType.differentStockAllowed = false`.
- No cross-replica cache coordination — Caffeine caches are JVM-local (see §7 for implications).

---

## §2 Public API / Contract

All methods throw `BusinessException` (user-facing) or `FacadeException` (system-keyed) unless noted.

### `StockunitService` — user-facing API

| Method | Signature summary | `@Transactional` | Throws | Notes |
|---|---|---|---|---|
| `create` | `(clientId, unitLoadId, itemDataId, amount) → Stockunit` | No | — | Low-level raw create; no `Stockrecord` written. Used only in import/legacy paths. |
| `transferStock` | `(stockUnit, amountToTransfer, isTransferToExistingContainer, locationName, unitLoadLabelId, comment, printLabel)` | Yes — `tenantTransactionManager` | B, F | Orchestrates all manual split/transfer flows. Handles pallet, flowbin, and plain location cases. **Does NOT trigger replenishment recalc** (removed by SBDEV-2033 / `38fcc13`: a synchronous recalc re-grabbed the still-`NOT_LOCKED` source the operator just moved). |
| `setLockOnHold` | `(stockUnit, comment, principal) → Stockunit` | Yes — `tenantTransactionManager` | B, F | Sets `entityLock = ON_HOLD (104)`. Guards: stock must be `NOT_LOCKED (0)`, unit load unlocked, location unlocked, location not a flowbin, single SU on unit load, unit load not on a carrier, amount > 0, no reserved amount. **Triggers `recalculateForItem` (SBDEV-2033 follow-up / `d3f5ce18`)** as the last statement before return; safe because the now-relocated, ON_HOLD UL is excluded by `isSourceUsable`. |
| `setLockDamaged` | `(stockUnit, amount, comment, printLabel, principal) → Stockunit` | No | B, F | Transfers `amount` to a new Box-type unit load at location "Damaged", sets `entityLock = QUALITY_FAULT (103)`. Only allowed when source is `NOT_LOCKED`. Clamps to `stockUnit.amount` if given amount exceeds it. Requires `availableamount >= amount`. **Since SBDEV-3086** the container-create + transfer + `QUALITY_FAULT` write happen inside `UnitloadService.moveStockToNewDamagedContainer`, which IS `@Transactional` — this method itself stays unannotated on purpose. **Triggers `recalculateForItem`** (excluded source = the new QUALITY_FAULT UL at the Damaged location). |
| `adjustAmount` | `(stockUnit, amount, comment) → Stockunit` | No | F, B | Sets absolute quantity. Blocked on `SHIPPED` or `GOING_TO_DELETE`. Delegates to `changeAmount`. Sends OMS stock-change notification via `messageService`. **Triggers replenishment recalculation** — kept ON in v2 (deliberate divergence from v1, which deferred it: an amount edit changes availability and is not a re-reservation path). |
| `adjustReservedAmount` | `(stockUnit, reservedAmount, comment) → Stockunit`; 4-arg overload `(stockUnit, reservedAmount, comment, expectedOrderIds)` | Yes — `tenantTransactionManager` | F, B | Sets absolute reserved amount. Blocked if any linked picking position has `state >= STARTED`. **SBDEV-3622 (branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged, stacked on SBDEV-3621 PR #444):** a *cut* is attributed in the same tx to the open `Replenishorder`s holding the SU (`ReservationCut.plan`, one `MANUAL_ADJUSTMENT` row per affected order) and refuses with `RESERVATION_CUT_ORDER_IN_PROGRESS` (a holder > `PROCESSABLE`), `RESERVATION_CUT_BELOW_PICKS` (target below open picks) or `RESERVATION_CUT_CHANGED` (holder set moved / differs from `expectedOrderIds`). Locks picking orders → orders ≤ `PROCESSABLE` ascending → SU (`findByIdForUpdate`, first touch) → re-probe. Increases unchanged. Read-only twin: `previewReservationCut(id, target)`. Still does NOT call `triggerReplenishmentMaintenance` (SBDEV-2033 re-reservation boundary) — see the note at the end of §7. |
| `removeLock` | `(stockUnitId, comment, principal) → Stockunit` | No | B | Clears `entityLock` back to `NOT_LOCKED`. Only works for `QUALITY_FAULT` and `ON_HOLD`. Blocked on flowbin locations. `SHIPPED` and `GOING_TO_DELETE` throw. **Triggers `recalculateForItem` (SBDEV-2033 follow-up / `d3f5ce18`)** in its own tenant tx (method is non-`@Transactional`); re-enabling the freed stock as a replenishment source is the intended outcome. |
| `getStockunitDetails` | `(id) → Map<String, Object>` | No | — | Read-only detail map for UI. |
| `createCaseLabel` | `(unitLoad, stockUnit, warehouseName) → byte[]` | No | — | Generates ZPL case label bytes (single-SKU). |
| `createCaseLabelMultiStock` | `(unitLoad, warehouseName, amount, clientName) → byte[]` | No | — | Multi-SKU label variant. |

**B** = `BusinessException`, **F** = `FacadeException`

### `StockunitBusinessService` — mutation primitives

| Method | Signature summary | `@Transactional` | Notes |
|---|---|---|---|
| `createStockUnit` | `(client, item, amount, recordZeroAmount, unitload, activityCode, orderNumber) → Stockunit` | No | Creates SU + writes `STOCK_CREATED` `Stockrecord`. Two overloads: one auto-fetches location/type-name; second accepts pre-fetched values for loop efficiency (e.g. `receiveGoods`). |
| `transferStockToUnitLoad` | `(sourceStockunit, destinationUnitload, amount, activityCode, orderNumber, comment, ignoreLock, removeUnitLoadIfEmpty) → Stockunit` | Yes — `tenantTransactionManager` | Core transfer primitive. Two overloads: second accepts pre-fetched `FixLocationAssignment` for loop efficiency (e.g. `runClubLine`). If same SKU exists on dest, merges amounts. If source becomes 0 and no FLA, sends source SU to Nirvana and optionally sends source unit load to Nirvana. **Replen-hold displacement guard — SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f).** A third overload, `transferStockToUnitLoad(…, FixLocationAssignment preloaded, ReplenHoldPolicy policy) → TransferOutcome` (`record TransferOutcome(Stockunit stock, List<ReplenishorderHolderView> displacedHolders)`, both non-null), now carries the body; the 8- and 9-argument overloads above delegate to it with `ReplenHoldPolicy.REFUSE` and return `.stock()`, so a new or forgotten caller refuses by default. The guard runs after the source-SU lock and FLA resolution and before the first write, and applies only when the transfer is DISPLACING: `fixLocationAssignment == null && source.amount <= amount && !selfMerge`, i.e. a re-parent of the whole SU (`setUnitloadId`) or a drain-to-zero merge (`sendStockUnitToNirvana`). Splits, partial merges and FLA drains are never refused (an FLA drain-to-zero is excluded on purpose: the SU stays on its location and `isSourceUsable`'s `amount <= 0` heals the order at PROCESSABLE). `selfMerge` is true only when the chosen destination stock unit IS the source (`destinationStockUnit.getId()` equals `sourceStockunit.getId()`); a merge into a same-item SIBLING on the source's own unit load drains the source and is guarded like any other drain. It reads the holders PROJECTION (`findHoldersByStateLessThanAndStockunitIdOrderById`) and never locks an order (every replen locker takes orders before the SU, and this method already holds the SU; `StockunitBusinessServiceReplenLockFenceArchTest`, rail A14, fences it). The read is a stale snapshot by design: a holder created concurrently (`ReplenishGeneratorService.calculateOrder` saves the order before `changeReservedAmount` locks the SU) is invisible and heals at PROCESSABLE. **REFUSE** names the first blocking holder (`>= STARTED`), else the lowest id, skipping a row gone since the projection, logs WARN `REPLEN_HELD_REFUSED su= ul= code= holder=NUMBER@state` and throws `BusinessException` (nothing written). **ALLOW_ANY** proceeds, excludes the caller's own `orderNumber`, logs one WARN `REPLEN_HELD_DISPLACED su= ul= code= holders=[NUMBER@state]` and returns the displaced holders. Opt-ins to `ALLOW_ANY` (found by grepping `ALLOW_ANY` over `src/main`, four call sites): the replen finish (`MobileReplenishService`, D1, passes its own order number, no heal requested), the pick confirm (`PickingorderBusinessService`, D2), the Damaged arm of `StockunitService.moveStock` (D3) and `UnitloadService.moveStockToNewDamagedContainer` (D3; no heal there because `setLockDamaged` already requests maintenance after its transaction). The pick confirm and the `StockunitService` Damaged arm heal after commit with `ReplenishmentMaintenanceTrigger.requestIfDisplaced(outcome, itemDataId)`, which calls `requestForItem` only when `displacedHolders` is non-empty. ⚠ ALLOW_ANY over a STARTED holder strands it (its own finish is then refused by the lock-state guard and the recalc does not heal 400/500); the `@state` in the WARN makes that visible. |
| `sendStockUnitToNirvana` | `(staleStockUnit, activityCode, orderNumber, comment)` | Yes — `tenantTransactionManager`, rollbackFor B+F (SBDEV-3854 ✓ merged(SBDEV-3854: wms2-api #552 c9e8f9a1, 2026-10-21); was No) | Zeroes amount then moves SU to Nirvana unit load, sets `GOING_TO_DELETE (2)`. Guard: throws `FacadeException("STOCKUNIT_HAS_RESERVATION")` if `reservedamount > 0`. After `changeAmount` it reads the SU back with `findById` (the managed instance `changeAmount` locked and refreshed when the amount was > 0; the caller's own instance otherwise). ⚠ Its `changeAmount` call is a **self-invocation**, so `changeAmount`'s own `@Transactional` never applies here: until SBDEV-3854 a caller with no transaction (the container deletes, the mobile recount-to-zero paths) got `IllegalStateException: No transactional EntityManager available` from the lock read, i.e. HTTP 500 — on WineCo PRD no stock-holding container delete succeeded 2026-09-11 → fix. A caller inside a transaction must not catch its exceptions and continue (the joined tx is rollback-only); `FixLocationAssignmentService.delete` pre-refuses a reserved SU for that reason. |
| `changeAmount` | `(staleStockUnit, amount, activityCode, orderNumber, comment) → Stockunit` | Yes — `tenantTransactionManager` | **Pessimistic lock**: `LockReads.forUpdate` over `findByIdForUpdate` (since SBDEV-3286 slice 4, PR #483 `a93da998`, 2026-10-09; see the note below). Sets absolute amount. Guard: cannot reduce below `reservedamount`. Writes `STOCK_ALTERED` record. |
| `changeReservedAmount` | `(staleStockUnit, amount, zeroIfNegative, activityCode, orderNumber, comment) → Stockunit` | Yes — `tenantTransactionManager` | **Pessimistic lock**: same as `changeAmount`. Positive `amount` = reserve more; negative = release. `zeroIfNegative=true` clamps to 0 rather than throwing. |

**Critical note on the lock read (SBDEV-3286 slice 4, [PR #483](https://github.com/SiteBossInc/wms2-api/pull/483), merged 2026-10-09 as `a93da998`).** Before that PR, `changeAmount`, `changeReservedAmount` and the six lock reads in `transferStockToUnitLoad` did `findByIdForUpdate` then `entityManager.refresh(x)`. That refresh was **unreachable in the race it was written for**: when the caller already loaded the row in the same transaction, the locking finder is a lock UPGRADE and Hibernate's `checkVersion` throws `StaleObjectStateException` before the refresh runs. The PR routed all of them, and `UnitloadBusinessService`'s two, through `LockReads.forUpdate` (package-private then; public since SBDEV-3729, PR #505, for `MobilePalletizeWriteService`'s pallet re-take):
- **Row not managed:** the site's locking finder runs as the first touch.
- **Row managed:** a scalar JPQL id query at `PESSIMISTIC_WRITE`, then `refresh(x, PESSIMISTIC_WRITE)` in place. Neither statement can version-check. The dialect renders the finder's own clause: `FOR NO KEY UPDATE` on PostgreSQL (measured on Hibernate 6.6; not re-measured on 7.4.15 since SBDEV-3172, see *Pessimistic lock pattern* below), `FOR UPDATE` on H2.

### `UnitloadService` — unit-load lifecycle

| Method | Signature summary | Notes |
|---|---|---|
| `createUnitload` (label-less) | `(location, typeId, clientId, activityCode[, boxtypeId])`, plus a pre-fetched `spawnLocation` overload for loops | Takes the next FREE label from `mintUnitloadLabel()` and creates through `createNewUnitload`. Never returns an existing unit load (SBDEV-3688; before it, a taken minted label silently returned the holder). Writes `UnitloadRecord`. |
| `createUnitload` (with a label) | `(name, location, typeId, clientId, activityCode[, boxtypeId])`, `(…, spawnLocation, boxtypeId)` | **Find-or-create**: returns the unit load that already carries exactly `name` (case-sensitive), else creates it. Only for scanned / natural-key labels (pallet scan, parcel number, location name); its callers are pinned by `FindOrCreateUnitloadCallerArchTest`. |
| `createNewUnitload` | `(label, location, typeId, clientId, activityCode, boxtypeId)`, `(…, spawnLocation, boxtypeId)` | SBDEV-3688. Refuses a label any unit load carries, ignoring case, with `BusinessException.UnitloadLabelTaken`; the backstop for a label taken between the draw and the create. |
| `mintUnitloadLabel` / `nextFreeLabel` | `()` / `(sequenceName, pattern, exhaustedKey)` | SBDEV-3688. Draw the next label no unit load carries (ignoring case), skipping taken ones; after `LABEL_DRAW_BUDGET` (100) taken labels in a row they refuse (`UnitloadSequenceBehind` / the caller's key: `PalletSequenceBehind` for outbound pallets, `ToteSequenceBehind` for the Dashboard tote print). |
| `reprintLabel` | `(unitLoad, printerId)` | Checks `NOT_LOCKED` state, finds stock units, generates label, sends to CUPS printer. Falls back to default inbound printer if `printerId` is null. |
| `deleteUnitLoad` | `(unitLoad, comment, notifyCRM, principal)` | Sends all SUs to Nirvana, then sends unit load to Nirvana. Throws if children exist. **SBDEV-3854 ✓ merged(SBDEV-3854: wms2-api #552 c9e8f9a1, 2026-10-21):** `@Transactional(tenantTransactionManager)` — one transaction, so a refusal part-way rolls back; locks each SU (`LockReads.forUpdate`) in id order before its amount becomes the OMS delta, refusing if one moved off or vanished meanwhile; STOCK_UPDATE (sent only when `notifyCRM` is true) goes after commit. |
| `deleteUnitLoadRecursive` | `(unitLoad, comment, notifyCRM, principal)` | Depth-first recursive delete of container tree. **SBDEV-3854 ✓ merged(SBDEV-3854: wms2-api #552 c9e8f9a1, 2026-10-21):** its own `@Transactional` (its `deleteUnitLoad` calls are self-invocations), children in id order; all-or-nothing, one STOCK_UPDATE after commit. |
| `deleteUnitLoadRecursivePreRun` | `(unitLoad, unitLoadList)` | Validation pass — checks for self-reference cycles and existing `FixLocationAssignment` before destructive delete. |

---

## §3 Service Dependency Tree

```
StockunitService          (orchestration, user-facing — no @Transactional at class level)
  ├─► StockunitBusinessService   (primitives: create, transfer, changeAmount, changeReservedAmount, nirvana)
  │     ├─► StockrecordService         (writes Stockrecord audit rows)
  │     ├─► UnitloadBusinessService    (sendToNirvana, transferToLocation, transferToCarrier)
  │     └─► ItemdataService            (cached @Cacheable("itemdata"))
  ├─► UnitloadService            (createUnitload)
  │     ├─► UnitloadRecordService      (writes UnitloadRecord audit rows)
  │     └─► UnitloadBusinessService
  ├─► ReplenishmentOrderMaintenanceService  (recalculateForItem on lock-state changes + amount edits — see §8)
  │     └─► [StockunitRepository, ReplenishorderRepository, …]
  ├─► MessageService             (OMS stock-change notifications via sendStockChangeMessage —
  │                                SBDEV-2214: delegates to StockChangeNotificationService →
  │                                OmsNotificationService.sendAfterCommit; POST is post-commit deferred)
  ├─► PrintService               (CUPS label printing)
  ├─► SyspropService             (cached @Cacheable("sysprops") — warehouse name for labels)
  ├─► AccessService              (permission checks, e.g. WEB_UI_ACTION_ADJUST_LOCK_DAMAGED)
  └─► FixLocationAssignmentService / Repository  (flowbin assignment enforcement)

UnitloadBusinessService   (unit-load placement primitives)
  ├─► UnitloadRecordService
  ├─► LocationConstraintRepository  (type-based placement rules)
  ├─► FixLocationAssignmentRepository
```

**Transaction boundary note (v2)** — *rewritten 2026-08-26 for post-SBDEV-3086 `develop` (`dae5e79a`).*

`StockunitService` has no class-level `@Transactional`. Three of its methods carry one — `transferStock` (`:450`), `setLockOnHold` (`:935`) and `adjustReservedAmount` (`:1252`) — each as `@Transactional(value = "tenantTransactionManager", rollbackFor = {BusinessException.class, FacadeException.class})`. The primitives `changeAmount` and `changeReservedAmount` in `StockunitBusinessService` are individually transactional. **SBDEV-3622 (branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged):** `adjustReservedAmount(…, expectedOrderIds)` now takes the SU lock itself — `stockunitRepository.findByIdForUpdate(stockUnitId)` — after locking the owning picking orders and the shrinkable holder orders, and reads R from that locked row (the controller's detached entity supplies the id only); `previewReservationCut` is `@TenantTransactionalReadOnly` and takes no `FOR UPDATE`.

The other three comment-bearing entry points — `setLockDamaged` (`:1079`), `adjustAmount` (`:1197`) and `removeLock` (`:1492`) — **remain unannotated, deliberately**, and no caller supplies a boundary (`StockUnitController` and its base `AdminController` both declare zero `@Transactional`). SBDEV-3086 did **not** wrap them. What it changed is *what happens inside* them, so a late failure no longer leaves a half-applied write:

- **`setLockDamaged` — the multi-write core moved into a real boundary.** The container-create + stock-transfer + `QUALITY_FAULT` write now live in `UnitloadService.moveStockToNewDamagedContainer` (`UnitloadService:191-192`), which carries the literal `@Transactional(value = "tenantTransactionManager", rollbackFor = {BusinessException.class, FacadeException.class})`. This is `UnitloadService`'s **first and only** transaction boundary — it had none before (verified against `353a3484`) — so the bean is now proxied for the first time. Two mechanics are load-bearing and easy to break: the label is minted **outside** the boundary via `unitloadService.mintUnitloadLabel()`, because the sequence write is `REQUIRES_NEW` and must not run inside this lock-holding transaction (SBDEV-3688: the mint now also skips labels already in use, so a skip's extra draws happen outside it too; the label-less `createUnitload` overloads call the same mint from inside their callers' transactions, where they always drew the sequence); and the helper is reached **cross-bean** through `unitloadService`, never `this.`, or the advice evaporates. The boundary is scoped to the helper on purpose so `triggerReplenishmentMaintenance` stays *outside* it, keeping the `ReplenishmentOrderMaintenanceService:175-182` rollback-only hazard unreachable.
- **`removeLock` — saves, then notifies.** `stockunitRepository.save(...)` runs first and `messageService.sendStockChangeMessage(list)` exactly once after (save `:1536`, send `:1540`). Previously the send fired from inside the `switch` arms, announcing to OMS an unlock a later throw could still prevent. The method is still non-transactional, so the unlock commits and `recalculateForItem` (`REQUIRED`) opens its own short tenant tx — best-effort, v1 parity.
- **`adjustAmount` — validates, then mutates.** The lock-state `switch` (`:1218`) now runs **before** `changeAmount` (`:1239`). Its `default:` arm says *"value not changed"*, which was false while `changeAmount` committed first.
- **`printLabel` is last.** In `setLockDamaged` the print is the final statement before `return`, so a printer outage no longer skips the replenishment recalc — and, per M1, no longer reports a committed damage transfer as failed.

The residual `location[Damaged]` ↔ `location[src]` ABBA against `transferStock`'s damaged-destination branch is **unchanged and expected**: a low-frequency `40P01` there is not a regression.

> **Changelog — SBDEV-3086 landed 2026-08-26.** Merged as `206ad9ed` (wms2-api [#198](https://github.com/SiteBossInc/wms2-api/pull/198)),
> `d3fb6ac` (wms2-web-ui [#79](https://github.com/SiteBossInc/wms2-web-ui/pull/79)) and `98060c99`
> (wms2-api [#203](https://github.com/SiteBossInc/wms2-api/pull/203)); deployed to dev and live-verified.
> The section above was rewritten for the post-3086 code. For the **pre-3086** residue analysis —
> the orphan-container, notify-before-save and commit-before-validate failure modes as they existed,
> with the measured exposure figures — see the archived plan's §1.3 and §2 at
> `sbdocs/4-Archieves/wms2/plan/SBDEV-3086-stockunit-nontransactional-write-paths.md`.

**Bulk endpoints — per-item outcomes (SBDEV-3086 F5).** `bulkSetLockOnHold`, `bulkTransferToDamaged`
and `bulkRemoveLock` now put the `try` **inside** the per-id loop and return
`{requested, succeeded[, errors[{id, field, message}]]}`. One bad id no longer abandons the batch:
each id is reported individually, and the `errors` key is **omitted entirely** — not emitted empty —
on total success (D7), which keeps the already-deployed UI's `if (results.errors)` safe.

Three details that look like accidents and are not:

- **The failing id appears in BOTH `errors[].id` and inside `errors[].field`.** Different consumers:
  `id` is read programmatically by the web-UI's `failedIdsFrom()` to narrow the grid to failed rows
  (load-bearing — `setLockDamaged` is not idempotent, so retrying a whole-batch selection damages
  already-succeeded stock twice), while `field` is what the operator reads, since the toast renderer
  `util/commonUtility.js:32` prints `${field}: ${message}` and knows nothing about `id`. Pinned by
  `StockUnitControllerUnitTest.bulkSetLockOnHold_failingId_isFoldedIntoField`; do not "clean up" the
  interpolation.
- **`bulkRemoveLock` keeps its no-lookup shape** — it passes `parsedId` straight to the service and
  lets `EntityNotFoundException` originate there. Do not add a `findById` to it.
- **The sibling bulk endpoints were left on the old abort-the-batch shape by design** (D4):
  `bulkAdjustAmount`, `bulkAdjustReservedAmount` and `UnitLoadController.bulkDeleteContainer` (`:139`).

~~Known gap, unrelated to F5: `bulkTransferToDamaged` returns HTTP 500 when the request omits `amount`.~~ Closed by SBDEV-3984 ✓ merged(SBDEV-3984: #600 6099204f, 2026-11-02). All six amount endpoints (`transferStock`, `bulkTransferStock`, `adjustAmount`, `bulkAdjustAmount`, `transferToDamaged`, `bulkTransferToDamaged`) now parse with `StockAmount.parse(amount, STOCK_AMOUNT_INVALID)`, which is exact (no `double`) and bounded to `numeric(17,4)`. A missing, malformed, more-than-4-decimal or more-than-13-integer-digit amount gets one `{errors:[...]}` refusal, HTTP 200, before any id is touched. Before this change it was a 500 (`Integer.parseInt` then `Double.parseDouble(null)` NPE, measured on dev 2026-08-26), or a value carrying binary noise (`"0.2"` became `0.2000000000000000111…`). `ReservationCut.parseAmount` delegates to the same parser and keeps its own `RESERVATION_CUT_TARGET_INVALID` key. All six read `amount` whether it arrives as a JSON string or a JSON number. `GoodsReceiptPositionController.adjust` uses the same parser for **whole numbers only** (scale 0, Nam 2026-11-02), under `GOODS_RECEIPT_AMOUNT_INVALID`. The reasons: every PRD item is `itemdata.scale = 0`; no goods-receipt, advice or stock-record row has ever held a fraction; and adjust reports the change to the OMS as `diffAmount.intValue()`, so a fraction would put WMS and OMS out of step silently. For the same reason the amount is capped at `Integer.MAX_VALUE` (2147483647); past that the `int` wraps, so a scanned 12-digit UPC would be stored and mis-reported.

**Dual transaction manager:** All `@Transactional` annotations in this subsystem explicitly specify `value = "tenantTransactionManager"`. The `@Primary` transaction manager is the landlord TM — omitting `value` would silently route operations to the master config database. See `wms2-api/CLAUDE.md` for the full dual-TM rules.

---

## §4 Data Model

### Entity Relationship Sketch

```
Location     1 ──< N  Unitload       (storagelocation_id)
Unitload     1 ──< N  Unitload       (carrierunitload_id — nesting: box on pallet)
Unitload     1 ──< N  Stockunit      (unitload_id)
Itemdata     1 ──< N  Stockunit      (itemdata_id)
Client       1 ──< N  Stockunit      (client_id)
Client       1 ──< N  Unitload       (client_id)
UnitloadType 1 ──< N  Unitload       (type_id)
Stockunit    1 ──< N  Stockrecord    (via fromstockunitidentity / tostockunitidentity — string FK)
Unitload     1 ──< N  UnitloadRecord (via label — string FK)
Pickingorder 1 ──< N  PickingorderUnitload  (pickingorder_id)
Unitload     1 ──< 1  PickingorderUnitload  (unitload_id — nullable)
```

### `stockunit` table

| Column | Type | Constraints | Notes |
|---|---|---|---|
| `id` | `bigint` | PK | Sequence via `seqentities` |
| `amount` | `numeric(17,4)` | NOT NULL, default 0 | Physical quantity on hand |
| `reservedamount` | `numeric(17,4)` | nullable, default 0 | Quantity committed to open orders |
| `entity_lock` | `integer` | nullable | See `BusinessObjectLockState` §5 |
| `client_id` | `bigint` | NOT NULL, FK → client | |
| `itemdata_id` | `bigint` | NOT NULL, FK → itemdata | |
| `unitload_id` | `bigint` | NOT NULL, FK → unitload | The container holding this stock |
| `additionalcontent` | `varchar(255)` | nullable | Free-text operator comment (set on lock operations). **Clamped to 200 chars on write, not 255** — `AuditCommentUtil.clamp` (SBDEV-3085), applied as the first statement of all six comment-bearing `StockunitService` entry points. The 55-char gap is deliberate headroom for the `" - moved to damaged location"` append on the transfer-to-Damaged path (`StockunitService:818-831`), which concatenates onto the *stored* source value and is clamped separately at 255. `null` stays `null`. |
| `version` | `integer` | NOT NULL | JPA `@Version` — optimistic lock |
| `created` / `modified` | `timestamp` | auditing | Set by `AuditingEntityListener` |

**Computed (transient):** `getAvailableamount() = amount − reservedamount` — not persisted, calculated in-memory by the `@Transient` getter.

### `unitload` table

| Column | Type | Constraints | Notes |
|---|---|---|---|
| `id` | `bigint` | PK | |
| `labelid` | `varchar(255)` | NOT NULL | Human-readable barcode / scan label. Prefixed `"UL"` for generated unit loads. Suffixed `"-X-{id}"` after Nirvana send. |
| `client_id` | `bigint` | NOT NULL | |
| `type_id` | `bigint` | FK → unitload_type | Controls what stock is allowed |
| `storagelocation_id` | `bigint` | NOT NULL, FK → location | Current physical location |
| `carrierunitload_id` | `bigint` | nullable, FK → unitload (self) | Non-null when this container is on a pallet |
| `boxtype_id` | `bigint` | nullable, FK → boxtype | Box dimensions |
| `shippingmethod_id` | `bigint` | nullable | |
| `entity_lock` | `integer` | nullable | Same `BusinessObjectLockState` as stockunit |
| `version` | `integer` | NOT NULL | `@Version` |

### `unitload_record` table

Immutable audit log for container moves. Written by `UnitloadRecordService`.

| Column | Type | Notes |
|---|---|---|
| `id` | `bigint` | PK |
| `recordtype` | `varchar(255)` | `UnitloadRecordType` constant (CREATED, TRANSFERRED) |
| `activitycode` | `varchar(255)` | `CODE_*` constant |
| `fromlocation` / `tolocation` | `varchar` | Location name strings |
| `fromunitload` / `tounitload` | `varchar` | Unitload labelid strings |
| `label` | `varchar` | The moved unit load's labelid |
| `unitloadtype` | `varchar` | Unitload type name |
| `operator` | `varchar` | Username from `SecurityContextUtils.getUserName()` |
| `ordernumber` | `varchar` | Order reference |
| `client_id` | `bigint` | |

### `unitload_type` table (via `UnitloadType` entity)

Controls what stock operations are allowed on containers of this type.

| Field | Type | Notes |
|---|---|---|
| `name` | `varchar` | See unit load type names below |
| `stockunitallowed` | `boolean` | If false, `transferStockToUnitLoad` throws |
| `differentstockallowed` | `boolean` | If false, multi-SKU transfers throw |
| `unitloadallowed` | `boolean` | If false, no child unit loads allowed on this type |
| `onotherunitloadallowed` | `boolean` | If false, this type cannot be placed on a carrier |
| `depth` / `height` / `width` / `weight` / `volume` | `numeric` | Physical dimensions |

**Known unit load type names** (`WmsConstants`):

| Constant | String value | Notes |
|---|---|---|
| `UNIT_LOAD_TYPE_DEFAULT` | `"Default"` | Nirvana unit load type |
| `UNIT_LOAD_TYPE_PICKLOCATION` | `"PickLocation"` | Fixed pick-face containers |
| `UNIT_LOAD_TYPE_TOTE` | `"Tote"` | Outbound tote |
| `UNIT_LOAD_TYPE_PACKAGE` | `"Package"` | |
| `UNIT_LOAD_TYPE_BOX` | `"Case"` | Default for most stock; always used for damaged stock |
| `UNIT_LOAD_TYPE_PALLET` | `"Pallet"` | Carrier container — stock goes on a child box |
| `UNIT_LOAD_TYPE_CART` | `"Cart"` | |

### `pickingorder_unitload` table

Associates a tote/pallet with a picking order. Not a stock-bearing table.

| Column | Notes |
|---|---|
| `pickingorder_id` | FK → pickingorder |
| `unitload_id` | FK → unitload (nullable — tote assigned later) |
| `state` | `WmsConstants.State` integer |
| `customerordernumber` | Denormalized for display |
| `historytote` / `positionindex` | Tote history and position |

---

## §5 State Model

### `Stockunit.entityLock` / `Unitload.entityLock` — `BusinessObjectLockState`

Both `Stockunit` and `Unitload` share the same `BusinessObjectLockState` integer enum on their `entity_lock` column.

| Value | Constant | Meaning | How set | How cleared |
|---|---|---|---|---|
| `0` | `NOT_LOCKED` | Normal, available stock | Default on creation | `removeLock()` |
| `2` | `GOING_TO_DELETE` | Zeroed, awaiting DB cleanup | `sendStockUnitToNirvana` / `sendToNirvana` | Not clearable |
| `100` | `PICKED_FOR_GOODSOUT` | On BOL parcel, awaiting shipment | `BillofladingService` bulk update | BOL cancel |
| `103` | `QUALITY_FAULT` | Damaged stock at "Damaged" location | `setLockDamaged()`, `transferStock` to Damaged | `removeLock()` |
| `104` | `ON_HOLD` | Manually quarantined | `setLockOnHold()` | `removeLock()` |
| `403` | `NOT_FOUND` | Missing from cycle count | `MobileCycleCountService` | Cycle count resolution |
| `404` | `TRANSFER` | In-transit intercompany transfer | Transfer order flow | Transfer acceptance |
| `405` | `SHIPPED` | Shipped and closed | BOL close / shipping | Not clearable |

**Lock transitions that `transferStockToUnitLoad` respects:**
- When `ignoreLock = false`: throws `BusinessException` if source SU, source UL, source location, destination SU, destination UL, or destination location has any value other than `NOT_LOCKED (0)`.
- When `ignoreLock = true` (picking confirm, BOL packing): all lock checks are bypassed entirely.

**Lock propagation in `transferStock`:** When moving stock to the "Damaged" location and the source SU is `NOT_LOCKED`, the destination SU automatically gets `QUALITY_FAULT (103)`. When moving already-damaged stock from within the "Damaged" location, the destination SU preserves `QUALITY_FAULT` (requires `WEB_UI_ACTION_ADJUST_LOCK_DAMAGED` permission).

### `StockRecordType` — audit record types

| Constant | String | When written |
|---|---|---|
| `STOCK_CREATED` | `"STOCK_CREATED"` | `createStockUnit` |
| `STOCK_SPLITTED` | `"STOCK_SPLITTED"` | Legacy split path |
| `STOCK_ALTERED` | `"STOCK_ALTERED"` | `changeAmount` |
| `STOCK_REMOVED` | `"STOCK_REMOVED"` | `StockrecordService.recordRemoval` |
| `STOCK_TRANSFERRED` | `"STOCK_TRANSFERRED"` | `StockrecordService.recordTransferStockUnit` — **writes `amount = 0` and carries the quantity in `amountstock`** (see below) |
| `STOCK_COUNTED` | `"STOCK_COUNTED"` | Cycle count adjustment |
| `STOCK_RESERVED_CHANGED` | `"STOCK_RESERVED_CHANGED"` | `changeReservedAmount` |
| `STOCK_RELOCATED` | `"STOCK_RELOCATED"` | `StockrecordService.recordRelocation`: the whole unit load moved, same SU and UL on both sides, from/to location explicit. Written by Move Fixed Location (`MOVE_FIX_ASSIGNMENT`), web Move Stock whole-UL (`MANUAL_TRANSFER`), both SBDEV-2488, and the two handheld Move Unit Load arms (`TRANSFER`: onto a location / onto a pallet, one row per non-zero SU on the UL **and on its child ULs**, the left/entered pallet named in `additionalcontent` when the label is non-blank and fits varchar(255) whole; a label that does not fit is dropped, never truncated. The comment describes the moved UL and is repeated on its children's rows) ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27). In no transaction-report allow-list |

### ⚠ `amount` vs `amountstock` — `amount` has no invariant

Any report or query reading a `Stockrecord` quantity must know **which column that writer populated**. `amountstock` is consistent; `amount` is not.

| Writer | `amount` | Kind |
|---|---|---|
| `recordCreation` | `amount` param | **delta** |
| `recordChange` | `amount` param | **delta** |
| `recordRemoval` | `amount` param (negated) | **delta** |
| `recordChangeReservedAmount` | `BigDecimal.ZERO` | **zero** |
| **`recordTransferStockUnit`** | **`BigDecimal.ZERO`** | **zero** — quantity is in `amountstock` |
| `recordCreationFromSource` ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27) | `amount` param | **delta** (same row as `recordCreation`, but from* = the source SU/UL/location) |
| `recordRelocation` | `stockunit.getAmount()` | **level** ⚠ the one writer that breaks the dominant convention |
| `recordCounting` | *(not set)* | — |

**All of them set `amountstock = stockUnit.getAmount()`** — the stock unit's level after the operation. That column has a real invariant; `amount` does not.

`amount = 0` on a full move is *semantically correct*, not a bug: a full move does not change the stock unit's quantity, only which unit load holds it.

**This omission caused SBDEV-2890 twice** (originally SBDEV-1319). `transaction_detail()` filtered picking rows on `sr.amount != 0` while valuing `STOCK_TRANSFERRED` rows from `sr.amountstock`, so every full-move unit-load pick evaluated `0 != 0` and vanished from the Detailed Transaction Report. Fixed in `V2.2.12`; v1 carries the same defect. **Before filtering or summing a stockrecord quantity, check this table.**

### `UnitloadRecordType` — unit-load audit types

| Constant | String | When written |
|---|---|---|
| `CREATED` | `"CREATED"` | `createUnitload` |
| `TRANSFERRED` | `"TRANSFERRED"` | `transferUnitLoadToLocation`, `transferUnitLoadToCarrier` |

### `CODE_*` Activity codes (key ones)

| Constant | String | Context |
|---|---|---|
| `CODE_RECEIVING_REGULAR` | `"RECEIVING"` | Goods receipt |
| `CODE_RECEIVING_RETURN` | `"RETURN"` | Returns receipt |
| `CODE_STOCK_IMPORT` | `"STOCK_IMPORT"` | Import/initial stock load |
| `CODE_MANUAL_SPLIT` | `"MANUAL_SPLIT"` | Manual stock transfer/split via UI |
| `CODE_MANUAL_TRANSFER` | `"MANUAL_TRANSFER"` | Manual full unit-load move |
| `CODE_PICKING` | `"PICKING"` | Pick confirmation |
| `CODE_REPLENISHMENT` | `"REPLENISHMENT"` | Replenishment execution |
| `CODE_REPLENISHMENT_CREATED` | `"REPLENISHMENT_CREATED"` | Reserve on new replenishment order |
| `CODE_REPLENISHMENT_CANCELLED` | `"REPLENISHMENT_CANCELLED"` | Release on cancel |
| `CODE_REPLENISHMENT_SWITCHED` | `"REPLENISHMENT_SWITCHED"` | Source redirected |
| `CODE_CYCLE_COUNT` | `"CYCLE_COUNT"` | Cycle count adjustment |
| `CODE_SEND_TO_NIRVANA` | `"SEND_TO_NIRWANA"` | Nirvana / soft-delete |
| `CODE_MANUAL_REMOVAL` | `"MANUAL_REMOVAL"` | Manual unit-load delete |
| `CODE_DAMAGED` | `"DAMAGED"` | Damaged stock move |
| `CODE_ON_HOLD` | `"ON_HOLD"` | On-hold lock set |
| `CODE_MANAGE_INVENTORY` | `"MANAGE_INVENTORY"` | Manual quantity adjustment |
| `CODE_MANUAL_ADJUSTMENT` | `"MANUAL_ADJUSTMENT"` | Manual reserved amount adjustment |
| `CODE_SHIPPING` | `"SHIPPING"` | BOL / shipping |
| `CODE_TRUCK_LOADING` | `"TRUCKLOADING"` | Truck loading |
| `CODE_TRANSFER` | `"TRANSFER"` | Intercompany transfer |

---

## §6 Reservation Model

### How reservations work

`Stockunit.reservedamount` is the exclusive field governing what is committed. Available = `amount − reservedamount` (transient `getAvailableamount()`).

### Holder invariant (SBDEV-3605)

`reservedamount` has no single owning column of its own — it is a sum that several holders contribute to, and nothing enforces that the sum stays explained. The invariant, as `MobileReplenishService.ownShareOfReservation` reads it under a row lock:

```
reservedamount == Σ requestedamount of open replenish orders on this SU (state < FINISHED, i.e. < 700)
                 + Σ amount of open pick positions pick-from-ing this SU (state < PICKED, i.e. < 600)
                 + holder-less (manual) reservation
```

**Measured on DEV wineco, 2026-09-30:** 430 SUs hold the invariant exactly. 1,753 leak — `reservedamount` sits above what the two sums explain — of which 1,658 are fully stranded (no holder at all) and 55 are *under*-reserved (the sums exceed `reservedamount`, a distinct, smaller class the multi-UL fix does not touch). The multi-UL replenish path is one way the leaked class gets created (Bug 1, plan `SBDEV-3605-multi-ul-pick-releases-other-orders-reservation.md` §2) and, as of this fix, the first path that releases its own leak in the same transaction rather than waiting for a reconcile job.

**How the multi-UL release books it.** `MobileReplenishService.applyExplicitSourceToOrder` writes the recovered `ownShare` as **two** `changeReservedAmount` rows against the old SU, both under the releasing order's number: a `CODE_REPLENISHMENT_FINISHED` row for `−min(req⁺, ownShare)` (the part the order's own `requestedamount` explains), then a `CODE_MANUAL_ADJUSTMENT` row for the remainder, carrying the comment `"SBDEV-3605 unexplained reservation released"` — the same precedent as SBDEV-2610's reconcile row. `req⁺ = max(0, requestedamount)`, so the two rows always sum to exactly `ownShare`.

**Reads AC-5 differently than before.** Plan revision 260709/AC-5 credited only `min(requestedamount, reserved)` and never released more — SBDEV-3605 (D2) reverses that: the credit now equals the full release, so a stranded reservation this order didn't cause is visibly released, not left leaked. See the multi-unitload workflow doc's changelog for the reversal.

**Shared arithmetic, and the recalc rule (SBDEV-3618, 2026-10-01).** The invariant's arithmetic now lives in `service/ReservationShare` (pure static functions; `null` reads as 0). `MobileReplenishService.ownShareOfReservation` keeps its two queries and calls it. `ReplenishmentOrderMaintenanceService` uses the same functions to size and book open orders: an order **holds** `min(requested⁺, ownShare)`, so it never claims holder-less surplus. On DEV, 93 SUs carried reservation no open order explains, and recalc leaves it alone. An order holding less than it requests (an admin cut) is shrunk, never re-reserved. See `wms2-replenishment-design.md` §2.

**Reserve (increase):**
```
changeReservedAmount(su, +qty, zeroIfNegative=false, activityCode, orderNumber, null)
```
Throws `FacadeException("CANNOT_RESERVE_MORE_THAN_AVAILABLE")` if `amount < reservedamount + qty`.

**Release (decrease):**
```
changeReservedAmount(su, -qty, zeroIfNegative=true, activityCode, orderNumber, null)
```
`zeroIfNegative=true` clamps to 0 to handle races where the same amount is released twice.

**Pessimistic lock pattern (v2, SBDEV-3286 slice 4, [PR #483](https://github.com/SiteBossInc/wms2-api/pull/483), merged `a93da998`; 8 `LockReads.forUpdate` call sites in `StockunitBusinessService`, 2 in `UnitloadBusinessService` at `d218ea61`; snippet from `changeAmount`, `StockunitBusinessService.java:614-615`):**
```java
Stockunit stockUnit = LockReads.forUpdate(entityManager, Stockunit.class, staleStockUnit.getId(),
        stockunitRepository::findByIdForUpdate)
    .orElseThrow(() -> new FacadeException("Stockunit not found", String.valueOf(staleStockUnit.getId())));
```
`findByIdForUpdate` uses `@Lock(LockModeType.PESSIMISTIC_WRITE)`, which Hibernate 6.6 rendered on PostgreSQL as `SELECT ... FOR NO KEY UPDATE`, not `FOR UPDATE` (measured 2026-10-05: `StockunitSkipLockedIT` IT-3c captured the clause for the sibling `findByIdForUpdateSkipLocked`, and the SBDEV-3637 gate IT's backend_xid probe captured the same clause for `findByIdForUpdate` itself; see the IT's comment at `StockunitSkipLockedIT.java:251-256`). Not re-measured on Hibernate 7.4.15, which Boot 4.1.3 brings in (SBDEV-3172, #706 `d218ea61`): its `PostgreSQLDialect` still contains the `for no key update` clause (in 6.6 it sat in `PostgreSQLSqlAstTranslator`), but that shows the clause exists, not that this finder emits it, and `StockunitSkipLockedIT` accepts either clause (`:269`) so it cannot tell them apart. The pre-#483 shape (finder, then `entityManager.refresh`) threw on a row the caller already loaded; see the note above. v1 used `detach()` before the lock instead.

**Race site:** If two threads call `changeReservedAmount` on the same SU concurrently, one will block on the DB row lock. This is by design.

**`adjustReservedAmount` intentionally skips replenishment recalculation** (comment at `StockunitService:1360-1362`): Triggering recalculation would immediately re-reserve the stock the user just released. The scheduled `ReplenishOrderJob` re-evaluates on its next cycle. **SBDEV-3622 (branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged):** still true that it does not trigger recalculation, but a cut now cancels or shrinks the holding orders itself in the same tx (`ReplenishmentOrderMaintenanceService.markCancelled` at 0; `order.setRequestedamount(cut.newRequested())` otherwise — code comment: "a PARTIAL cut leaves the order holding all it requests, so the next recalc may regrow it from free stock (accepted, D-H1)"). Preview: `GET /v3/stockUnit/reservationHolders/{id}?target=T` (`StockUnitController.reservationHolders`, same `WEB_UI_ACTION_ADJUST_RESERVED_AMOUNT` gate), consumed by the Adjust Reserved Amount dialog (wms2-web-ui `components/handlingUnits/popups/adjustAmount.vue`, `data-test="reservation-holders-preview"`, store action `fetchReservationHolders`; branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged).

### Reservation lifecycle by subsystem

| Event | Method called | `amount` sign | `zeroIfNegative` | Activity code |
|---|---|---|---|---|
| Replenishment order created | `ReplenishGeneratorService` → `changeReservedAmount` | positive | false | `REPLENISHMENT_CREATED` |
| Replenishment source redirected (old source) | `ReplenishorderService` | negative | true | `REPLENISHMENT_SWITCHED` |
| Replenishment source redirected (new source) | same | positive | false | `REPLENISHMENT_SWITCHED` |
| Replenishment cancelled | `ReplenishorderService` | negative | true | `REPLENISHMENT_CANCELLED` |
| Replenishment maintenance recalc | `ReplenishmentOrderMaintenanceService` | delta | true | `REPLENISHMENT` / `REPLENISHMENT_SWITCHED` / `REPLENISHMENT_CANCELLED` |
| Pick position confirmed | `PickingorderBusinessService.confirmPickPosition` | negative | true | `PICKING` |
| Manual reserved amount edit | `StockunitService.adjustReservedAmount` (increase) · `StockunitBusinessService.applyReservedCut` (cut, SBDEV-3622, branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged) | delta (increase) · one row per affected order, negative `cut` (cut) | true | `MANUAL_ADJUSTMENT` — a cut books one row under each affected order's number plus the operator comment (code: `recordChangeReservedAmount(lockedSu, row.cut().negate(), activityCode, row.orderNumber(), comment)`); a null-order row only for the holder-less surplus; every order the cut **cancels** gets a row, with amount 0 when nothing was allocated to it (Nam, 2026-10-02 — so each cancel is attributed in the ledger). The amount is parsed exactly and bounded to `numeric(17,4)` by `ReservationCut.parseAmount` (both POSTs and the preview), which delegates to `StockAmount.parse` since SBDEV-3984 ✓ merged(SBDEV-3984: #600 6099204f, 2026-11-02) |

**Key invariant:** `transferStockToUnitLoad` checks `amount − reservedamount >= amountToTransfer` before any mutation and throws `BusinessException` if violated. **Second guard, SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f):** a DISPLACING transfer (re-parent or drain-to-zero, no FLA, not a true self-merge) of a stock unit that an active replen order holds is refused under `ReplenHoldPolicy.REFUSE` before any write, and logged and returned as displaced under `ALLOW_ANY` (see the §2 row).

---

## §7 Caffeine Cache Layer

### Overview

WMS2 uses Spring Cache with Caffeine as the L1 backing store. Configuration lives entirely in `CacheConfig` (`net.aim_ai.wms.config`). All caches are JVM-local — there is no distributed cache layer. A comment in `CacheConfig` explicitly notes: _"TTLs reduced for multi-replica safety — local Caffeine caches become stale across replicas. Plan Redis migration for full cross-replica consistency."_

### Cache registry

> ⚠ **This section was substantially wrong and was corrected on 2026-08-31 (SBDEV-3135).** Four
> independent claims were measured false against `origin/develop`: the expiry policy, the cache-key
> prefix, the SpEL example, and **all five** method names in the eviction table (none of
> `ItemDataController.updateItemData`, `FileImportController.importItemData`,
> `SkuRestController.createSku`, `SkuRestController.updateSku`, `ItemdataService.evictItemdataCache`
> exists anywhere in `src/main`; `ItemdataService` carries **zero** `@CacheEvict`). The tables below
> are the corrected versions. The authority for cache behaviour is
> [wms2-caching-strategy.md](../architecture/wms2-caching-strategy.md) — prefer it over this section,
> which exists only to explain the cache's effect on the stock mutation path.
>
> *Not re-verified in that pass:* the "Impact on the stock mutation path" call-site list below. Treat
> those four bullets as unconfirmed.

| Cache name | Max entries | TTL (`expireAfterWrite`) | What is cached | Key pattern |
|---|---|---|---|---|
| `sysprops` | 200 | 2 minutes | `Sysprop` values by syskey | `{tenantName}:{facilityCode}:{syskey}` |
| `clients` | 100 | 5 minutes | `Client` entities by client number or system marker | `{tenantName}:{facilityCode}:{clientNumber}` or `…:SYSTEM` |
| `locations` | 2000 | 5 minutes | `Location` entities by name | `{tenantName}:{facilityCode}:{name}` |
| `itemdata` | 3000 | 5 minutes | `Itemdata` entities by id or by `(clientId, itemNr)` | `{tenantName}:{facilityCode}:id:{id}` or `…:{clientId}:{itemNr}` |

All caches use **`expireAfterWrite`** (`CacheConfig:90`), so the TTL is a **hard** ceiling — an entry
expires that long after it was written no matter how often it is read. This doc previously asserted
the opposite (`expireAfterAccess`, "an entry that is accessed continuously will never expire");
`expireAfterAccess` appears **zero** times in `src/`. Commit `695a4549` (SBDEV-2218, 2026-05-12)
deliberately moved off the sliding policy to get that hard bound. Note also that `sysprops` is
**2** minutes, not 5.

`recordStats()` is enabled on every cache — metrics are exported via Micrometer/Actuator.

### Multi-tenant cache key isolation

Every cache key is prefixed with `TenantKeyBuilder.cacheKey(TenantContext.getCurrentTenant())`, which
returns **`{full tenantName}:{facilityCode}`**.

⚠ **This doc previously said the prefix was `getCurrentTenant()?.getFacilityCode()` alone, and called
that "the isolation boundary".** That was the SBDEV-3033 defect, not the design: `facilityCode` is
**not** unique across tenants — on the UAT landlord, warehouse `nywh` is shared by `hydra` and
`shipitez`, so the two tenants shared entries in all four caches, and because the evict keys had the
same shape each tenant's writes evicted the other's. `cacheKey` deliberately uses the **full** tenant
name, unlike `TenantKeyBuilder.buildKey`, whose 4-character truncation is a datasource-routing concern
and would leave a narrower version of the same collision. Pinned by
`unit/config/TenantCacheKeyUnitTest`.

With no tenant in context the prefix is the named bucket **`"no-tenant"`**, not `null:` — a deliberate
choice so scheduled jobs and unauthenticated paths do not throw. Jobs across tenants do still share
that one bucket, which is the remaining risk (see the caching-strategy §7 row).

**Example key construction (SpEL) — the current, correct form:**
```java
@Cacheable(value = "itemdata",
    key = "T(net.aim_ai.wms.landlord.config.TenantKeyBuilder).cacheKey("
        + "T(net.aim_ai.wms.landlord.config.TenantContext).getCurrentTenant()) + ':id:' + #id")
```

### Eviction triggers

Verified against **this branch** on 2026-08-31 (review round 4). ⚠ An earlier version of this table was
verified against `origin/develop` and then never re-derived against the branch it documents, so 3 of its
4 rows were stale the moment they were written — the mechanisms changed and four write paths were
missing. **Every method name in the version before that was fictional** — see the warning at the top of
the section.

| Cache | Eviction trigger | Where (real names) |
|---|---|---|
| `itemdata` | **mixed** | `SkuRestController.create` · `.update` · `.delete` — all three **programmatic**, a `finally` block over an injected `CacheManager`, **no annotation** (SBDEV-3135; an annotation cannot cover an exception escaping after the commit). `FileImportController.importSkus` — `@CacheEvict(allEntries = true)`. `PutawayConfigService` (2 sites) — key-scoped `@Caching` |
| `sysprops` | **mixed** | `SyspropService.createSystemProperty` · `.setSysvalue` — by key. `SyspropService.getStringDefault` — **programmatic** (SBDEV-3135; its intra-bean call to `createSystemProperty` bypasses that method's own annotation). `SystemPropertyController.updateValue` — by key; **`.createSystemProperty` and `.updateClient` — `allEntries`** (both added SBDEV-3135). `PutawayConfigService` (2 sites) |
| `locations` | **mixed** | `LocationService.createLocation` — by key. **`.createLocationFromRequest` and `.updateLocation` — `allEntries`**, and **`FileImportController.importLocations` — `allEntries`** (all three added SBDEV-3135). `allEntries` is *required* on `updateLocation`: it can rename, `getByName` is name-keyed, and the old name is not a parameter of the method so no SpEL can reach it |
| `clients` | `@CacheEvict(allEntries = true)` | **`FileImportController.importClients`**, and **`ClientController.create` · `.setSection` · `.setPrinter` · `.toggleReceiving`** (all five added SBDEV-3135) · `PutawayConfigService` (2 sites, by key) |

`ItemdataService` itself carries **no** `@CacheEvict` — only the two `@Cacheable` readers — and no
`evictItemdataCache` method. (A private helper of that name does now exist, but on
`SkuRestController`, added by SBDEV-3135. The fictional name in the old version of this table was
`ItemdataService.evictItemdataCache`, which still does not exist.)

**Important:** the `itemdata` bulk write paths use `allEntries = true`, so the entire cache is flushed
— across every tenant sharing the JVM — on any SKU write. That is deliberate (correctness over
efficiency; a batch can touch many items), but a burst of SKU imports causes repeated full-cache
rebuilds.

### Impact on the stock mutation path

The stock mutation path calls `ItemdataService.getById()` in multiple hot spots:

- `StockunitBusinessService.transferStockToUnitLoad` — looks up `Itemdata` for both source and destination SUs on every merge.
- `StockunitService.setLockDamaged` — looks up `Itemdata` to set `boxtypeId` on the new damaged unit load.
- `StockunitService.adjustAmount` — looks up `Itemdata` for the OMS stock-change notification DTO.
- `UnitloadService.deleteUnitLoad` — looks up `Itemdata` for each SU being sent to Nirvana.

All of these are served from the `itemdata` Caffeine cache after the first DB fetch. A cache miss results in a direct `itemdataRepository.findById()` call against the tenant DB.

**No `Stockunit` or `Unitload` entities are cached.** All stock mutation reads (`findById`, `findByUnitloadId`, etc.) go directly to the DB on every call. The Hibernate L1 cache (first-level, per-transaction) provides intra-transaction deduplication only.

### Caffeine in `KeycloakService`

`KeycloakService` maintains a separate Caffeine cache (`Cache<String, UserRepresentation>`) instantiated directly (not via Spring Cache) — `KeycloakService:61-64`:
```java
private final Cache<String, UserRepresentation> userCache = Caffeine.newBuilder()
    .expireAfterWrite(15, TimeUnit.MINUTES)
    .maximumSize(500)
    .build();
```
⚠ The block above previously read `.expireAfterAccess(5, TimeUnit.MINUTES)` — **both** the policy and
the duration were wrong; it is `expireAfterWrite(15, …)`. Corrected 2026-08-31 (SBDEV-3135).
This is not registered in `CacheConfig` and is not visible to Spring's `CacheManager`. It is unrelated to the stock mutation path.

---

## §8 Cross-Service Interactions

### Picking (`PickingorderBusinessService`)

At pick confirmation (`confirmPickPosition`):

1. Load `Stockunit` by `pickingPosition.pickfromstockunitId`.
2. Call `changeReservedAmount(su, -amount, true, CODE_PICKING, …)` — releases the reservation.
3. Call `transferStockToUnitLoad(su, puUnitLoad, amount, CODE_PICKING, …, ignoreLock=true, removeUnitLoad=true)` — moves picked qty to the pick-up (PU) unit load. **This splits into two paths that write different stockrecord shapes** — see below.
4. Source SU may be sent to Nirvana if emptied; source unit load sent to Nirvana if also emptied.
5. `pickingPosition.pickfromstockunitId` is set to `null` after confirm.

#### Full move vs partial move — they write different stockrecord shapes

`StockunitBusinessService:437` diverts to placeholder-creation when
`sourceStockunit.getAmount().compareTo(amount) > 0 || fixLocationAssignment != null`. So the
full-move branch at `:446` fires **only when the entire stock unit moves**.

| Path | Writer | `type` | `amount` | `amountstock` |
|---|---|---|---|---|
| **Full move** (whole SU / unit-load pick) | `recordTransferStockUnit` | `STOCK_TRANSFERRED` | **0** | moved qty |
| **Full move, `CODE_DAMAGED` only** *(SBDEV-3382)* | `recordCreation`, in addition to the row above | `STOCK_CREATED` | damaged qty | damaged qty |
| Placeholder SU creation | `createStockUnit` *(inline, bypasses `StockrecordService`)* | `STOCK_CREATED` | **0** | 0 |
| **Partial move / merge** | `recordCreationFromSource` ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27) (was `recordCreation`) | `STOCK_CREATED` | moved qty | dest SU total |
| Partial move, source side | `recordRemoval` | `STOCK_REMOVED` | −qty | — |

**SBDEV-2907 — the merge/split destination row names its source** ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27). `recordCreation` writes
from* == to* (the stock unit's own id, unit load and location), so after a merge drained the source to Nirvana the
destination's history could not say where its stock came from. The partial-move/merge branch now calls
`recordCreationFromSource`: to*, amount, amountstock and unit-load type are unchanged; from* = the source SU id, source UL
label and source location. Report-neutral: `transaction_detail` reads only `tostoragelocation`/`tounitload`, and no report
function (`transaction_detail` / `transaction_summary` / `stock_history`) reads from*; `stockrecord_view` only projects
the columns for the Stock Unit Record's display and search. The Stock Unit Record keyword search (`StockrecordViewRepository.KEYWORD_CLAUSE`,
export `StockrecordRepository.NATIVE_KEYWORD_CLAUSE`) now also matches `tostoragelocation` and `tounitload`, so a
destination container's label still finds these rows. The whole-unit DAMAGED row (SBDEV-3382) and the zero-amount
placeholder row still use from* == to*.

**SBDEV-3382 — the full-move branch writes a second row for damage, and only for damage.** Until
that fix a whole-stock-unit damage produced *only* the `STOCK_TRANSFERRED` row above, whose `amount`
is 0 — and both client-facing transaction reports bucket `damaged` on
`(activitycode = 'DAMAGED' AND type = 'STOCK_CREATED')` summing `amount`, so a full damage showed as
**zero** on the transaction axis while `stock_view.damaged` (keyed on `entity_lock = 103`) showed it
correctly. Measured before the fix: 9 such rows on wsl-wineco UAT (10 units) and 1 on c1wh-shipitez
UAT, 2020-12-11 → 2026-07-22. The extra `recordCreation` is gated on `CODE_DAMAGED`, so every other
activity code still writes exactly the single `STOCK_TRANSFERRED` row. ⚠ Note the asymmetry with the
partial path: a partial damage writes `STOCK_REMOVED` + `STOCK_CREATED`, a full damage writes
`STOCK_TRANSFERRED` + `STOCK_CREATED`. No `STOCK_REMOVED` is written on the full path and none is
needed — no report matches `(DAMAGED, STOCK_REMOVED)`.

⚠ **A whole-unit damage out of a FIX-ASSIGNED location never reached the full-move branch** and was
always correct: the `fixLocationAssignment != null` disjunct sends it down the partial/merge path.
The defect was precisely *whole stock unit **and** no fix-location assignment on the source*.

**Why this matters for reporting:** a full-move pick and a partial-move pick of the same
quantity produce rows that differ in *both* type and which column holds the quantity. Report
predicates must handle both — filtering on `amount` alone silently drops every full-move pick
(SBDEV-1319, SBDEV-2890).

**Latent defect (unfixed):** `createStockUnit`'s `recordZeroAmount` parameter (`:118`) is never
read — `:124` delegates to `createStockUnitCore` without it, and `:161` saves unconditionally.
That path hand-rolls its `Stockrecord` inline instead of calling `StockrecordService.recordCreation`,
which *does* guard zero amounts (`StockrecordService:251`). Two write paths for `STOCK_CREATED`, one guarded and
one not — the reason the SQL-side zero-amount guard was needed at all.

`ignoreLock=true` means picking bypasses all lock checks. A `QUALITY_FAULT` SU can technically be picked if a position was assigned before the lock was set.

### Replenishment (`ReplenishGeneratorService`, `ReplenishorderService`, `ReplenishmentOrderMaintenanceService`)

**At replenishment order creation:**
1. Query `getStockUnitsByNotLockedAndItemIdAndUseForDeepStorage` — source candidates (unlocked, unreserved, ordered by amount ASC then created ASC).
2. Call `changeReservedAmount(source, requestedAmount, false, CODE_REPLENISHMENT_CREATED, …)`.
3. Save replenishment order with `stockunit_id` pointing to the reserved SU.

**At replenishment completion (`MobileReplenishService`):**
- Source SU stock is transferred to the pick-face unit load; reservation is released as part of the transfer.

**At replenishment maintenance (`ReplenishmentOrderMaintenanceService.recalculateForItem`):**
- Requested via `ReplenishmentMaintenanceTrigger.requestForItem(itemDataId)` (SBDEV-3286 — it replaced the private `triggerReplenishmentMaintenance` copies) from four lock-state / amount sites: `setLockOnHold`, `setLockDamaged`, `removeLock` (the three restored by SBDEV-2033 follow-up `d3f5ce18`), and `adjustAmount` (kept ON in v2). **NOT** called from `transferStock` or `adjustReservedAmount` (the SBDEV-2033 re-reservation paths — see the method table).
- May switch source SU, adjust `reservedamount`, or cancel orders.
- Inside a transaction the trigger DEFERS the recalc until that transaction commits and runs it in its own `REQUIRES_NEW` transaction (SBDEV-3286); outside one it runs now. Failures are logged as warnings and never roll back the host operation. Consequence: between the host commit and the deferred run an order can still source a just-locked SU (non-atomic, as `removeLock` always was); the replenishment cron is the backstop.

**At cancel:**
- `changeReservedAmount(sourceStock, -requestedAmount, true, CODE_REPLENISHMENT_CANCELLED, …)`.

### Bill of Lading (`BillofladingService`)

At BOL close:
1. For each unit load assigned to the BOL, load all `Stockunit` rows via `findByUnitloadId`.
2. Call `transferStockToUnitLoad(su, parcel, su.getAmount(), CODE_SHIPPING, …)` for each SU.
3. Entity locks on child unit loads are advanced to `PICKED_FOR_GOODSOUT (100)`.

At BOL shipment: entity lock advanced to `SHIPPED (405)`.

### Cycle Count (`MobileCycleCountService`)

- Uses `getStockUnitsBySkuSetAndAreaSetAndStates` to find SUs within count scope.
- Query filters `entity_lock NOT IN (SHIPPED=405, GOING_TO_DELETE=2)`.
- Discrepant units may be set to `NOT_FOUND (403)`.
- At count completion, `changeAmount` is called to reconcile differences; writes `STOCK_COUNTED` record.

### Mobile Move Unitload (`MobileMoveUnitloadService`, `MoveUnitloadController`)

- Calls `UnitloadBusinessService.transferUnitLoadToLocation` for standard moves.
- Calls `UnitloadBusinessService.transferUnitLoadToCarrier` for pallet palletising flows.
- **SBDEV-2907** ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27): both whole-UL arms of `scanDestination` then write `STOCK_RELOCATED` via `recordRelocation` for every non-zero SU on the moved UL and its child ULs (from = the source location captured before the move). Logged at these call sites, not inside `transferUnitLoadToLocation`, because `sendToClearing` and the empty-pool moves pass the same `CODE_TRANSFER`. A pallet with no location skips the rows with a WARN rather than refusing the move.
- Carrier-clear in `UnitloadBusinessService.transferUnitLoadToLocation` is a plain mutate+save inside the tenant transaction (the former `OptimisticLockRetry` wrapper was removed as inert — 260610 Phase A; a conflict surfaces at commit as HTTP 409).

### Transfer Orders (`TransferOrderService`, `MobileTransferOrderService`)

- The handheld transfer-order pick (`MobileTransferOrderService`) creates a unit load on the transfer lane and moves the stock onto it with `transferStockToUnitLoad(…, CODE_MANUAL_SPLIT, …)`. Its stockrecord rows therefore carry activity code `MANUAL_SPLIT`, **not** `TRANSFER`. Corrected 2026-10-27 (SBDEV-2907 review): this doc previously said `CODE_TRANSFER`, which no transfer-order code passes. In code, `CODE_TRANSFER` comes only from the handheld Move Unit Load flows and `sendToClearing`.
- `entityLock = TRANSFER (404)` (stock in transit to another warehouse) is set by `BillofladingService`, not by either transfer-order service. It is set only when a BOL of type `TRANSFER_INTRACOMPANY` closes, which writes activity code `CODE_TRANSFER_TRANSFER_IN_SHIPPING` (`"TRANSFER_IN_SHIPPING"`) and BOL state `TRANSFER`. Every other BOL type closes with `SHIPPED` / `CODE_SHIPPING`.

---

## §9 Repository Native Queries

### `StockunitRepository`

| Method | Type | Purpose |
|---|---|---|
| `findByIdForUpdate(id)` | JPQL + `@Lock(PESSIMISTIC_WRITE)` | Row-level lock for `changeAmount` / `changeReservedAmount` |
| `findByUnitloadId(unitloadId)` | Spring Data | All SUs on a container — most frequent call |
| `findByUnitloadIdAndItemdataId` | JPQL | Same-SKU lookup in `transferStockToUnitLoad` |
| `findByItemdataId` | Spring Data | All SUs for a SKU |
| `findByUnitloadIdIn` | JPQL | Batch fetch by multiple unit load IDs |
| `getAmountAvailable` | native | Sum stock qty by location and itemdata |
| `getStockAndReservedForLocation` | native | Total + reserved qty at a specific location (all locks = 0) |
| `getStockAndReservedForPickingAreas` | native | Total + reserved qty in picking areas (all locks = 0, `useforpicking = true`) |
| `getStockUnitsByItemDataId` | native | Unlocked SUs in pick areas, ordered by amount DESC |
| `getStockUnitsByItemDataIdForUpdate` | native | Same with `FOR UPDATE OF stockunit`. **Un-exported** from SDR since SBDEV-3286 (it was a GET-reachable multi-row lock); `SdrLockingSearchNotExportedContextTest` now detects a lock clause in `@Query` text |
| `getListByStorageLocationId` | native | `(itemdataId, amount)` pairs by location |
| `getStockUnitsByNotLockedAndItemIdAndUseForDeepStorage` | native | Source candidates for replenishment (unreserved, `useForReplenish = true`, ordered by amount ASC, created ASC) |
| `getStockUnitsForReplenishment` | native | Unlocked, unreserved SUs in replenish areas, ordered by labelid ASC |
| `getStockUnitInfoForReplenishment` | native | View with `(id, amount, unitLoadLabelId, locationName)` for replenishment UI |
| `getAvailableReplenishmentSources` | native | `(id, amount, reservedamount, unitload_id, locationId, locationName, areaId)` — amount > reservedamount |
| `getStockUnitAvailable` | native | Total and reserved for an itemdata in pick areas |
| `getStockUnitsBySkuSetAndAreaSetAndStates` | native | Cycle count scope query — lock NOT IN (`SHIPPED`, `GOING_TO_DELETE`) |
| `getDetailViewByKeyword` + `…AndClient` + `…AndItemdata` + `…AndClientAndItemdata` | native | Paginated search UI — Shipped (405) always hidden; To-Delete (2) hidden unless `includeToDelete` (the "Show To Delete" switch, default off; SBDEV-3500). **SBDEV-3436 split this from one three-valued method into four, one per filter shape**, each carrying plain equalities only: a parameter-only `OR` arm is not indexable under a generic plan, and pgjdbc reaches one after five executions. Measured on `dev_wh01_om1` 2026-10-06 under `force_generic_plan`: the unfiltered page load 6,102 ms / 894,731 buffers → 632 ms / 36,702; a shipper-filtered page 796 ms → 70 ms, recovering `index_stockunit_client_id`. ⚠ Fixing only the shipper arm moves nothing (738 ms, buffers unchanged) — the `itemdataId` arm is what makes the planner drive from `itemdata`. `ViewDtoService.isFiltered` picks the variant; `0` is a real shipper, so it tests `== null \|\| == -1L`, never truthiness. |
| `getByUnitLoadLabelId` | native | Single SU by unit load label |
| `getStockUnitItemIdAndNotLocked` | native | Unlocked SUs for transfer areas (`usefortransfer = true`) |
| `getListByLocationIdWithClient` | native | SUs at a location filtered by client |
| `getListByLocationId` | native | All SUs at a location |

**Native query sensitivity:** All `nativeQuery=true` queries hardcode column names (`unitload_id`, `storagelocation_id`, `entity_lock`, `reservedamount`, `useforpicking`, `usefordeepstorage`, `useforreplenish`, `usefortransfer`). Schema column renames break these silently.

### `UnitloadRepository`

| Method | Type | Purpose |
|---|---|---|
| `findByIdForUpdate` | JPQL + `@Lock(PESSIMISTIC_WRITE)` | Row-level lock |
| `findByStoragelocationId` | Spring Data | All ULs at a location |
| `findByCarrierunitloadId` | Spring Data | Children of a pallet / carrier |
| `findByLabelid` | Spring Data | Lookup by scan barcode |
| `findByLabelidIgnoreCase` | native | Case-insensitive barcode lookup (LIMIT 1) |
| `findEmptyByStoragelocationId` | native | ULs with no SUs and no child ULs |
| `findDetailsByCarrierunitloadId` | native | `(labelid, type.name, entity_lock)` for pallet children |
| `findStockUnitDetailByUnitLoadId` | native | `(id, name, itemNr, amount, reservedAmount)` — children detail view; skips `entity_lock IN (405, 2)` stock units (SBDEV-3500) |
| `findByTypeNameAndLocatioNamesIn` | native | ULs of a given type at specific locations |
| `findByLabelidIn` | JPQL | Batch fetch by set of labelids |
| `findCountByCarrierunitloadId` | native | Count ULs without carrier (or with specific carrier) |
| `getBatchLocationsByItemIdAndLaneName` | native | ULs with a given SKU at a staging lane |
| `getBatchLocationsByItemIdAndTransferableAreas` | native | ULs with SKU sourceable by transfer picking / club runs: any staging lane, the Clearing location, any area flagged `location_area.usefortransfer`, or the `users` area. **Renamed from `getBatchLocationsByItemIdAndNamedLocations` and its 3rd `locationNameList` param dropped by SBDEV-2952**, which replaced a hardcoded six-area-name whitelist with the `usefortransfer` flag (behaviour-identical on all six tenant DBs at the time). The old HAL search endpoint was removed, not deprecated. |
| `findUnitloadsByItemDataIdForReplenish` | native | Distinct ULs with available stock in replenish areas |
| `getDetailViewByKeyword` + `…AndClient` | native | Paginated search UI — Shipped (405) always hidden; To-Delete (2) hidden unless `includeToDelete` (the "Show To Delete" switch, default off; SBDEV-3500). **SBDEV-3436 split this into two**, same reasoning as the Stockunit row above. Measured 2026-10-06: unfiltered 777 ms / 305,064 buffers → 192 ms / 118,376. ⚠ Different mechanism from Stockunit's — `index_unitload_client_id` was used in both filtered forms already (buffers neutral); the win is on the unfiltered path and from parallel workers the disjunct suppressed. Do not expect an index to appear in a filtered EXPLAIN diff. |

---

## §10 v1 vs v2 Differences

| Aspect | v1 (wms1-api) | v2 (wms2-api) |
|---|---|---|
| **Java / Spring Boot** | Java 8, Spring Boot 2.3.7 | Java 21, Spring Boot 4.1.3 (3.5.x until SBDEV-3172, 2026-11-30) |
| **Jakarta EE** | `javax.persistence.*` | `jakarta.persistence.*` |
| **L1 cache stale-entity fix** | `entityManager.detach(staleEntity)` before `findByIdForUpdate` | `LockReads.forUpdate` (SBDEV-3286 slice 4, [PR #483](https://github.com/SiteBossInc/wms2-api/pull/483), merged `a93da998` 2026-10-09). It replaced `entityManager.refresh(locked)` after `findByIdForUpdate`, which threw on a caller-managed row |
| **L2 / application cache** | None (no Caffeine) | Caffeine L1 on `sysprops`, `clients`, `locations`, `itemdata` (see §7) |
| **Multi-tenant datasource** | **No in-app tenant routing at all** — one deployment per warehouse bound to a static `spring.datasource.url` (`application.properties:24`); no `TenantFilter`, no `AbstractRoutingDataSource` in `src/main` | HTTP header routing on **`X-Tenant-ID`** + `facility_code` (`landlord/config/TenantFilter.java:23-24`) → dynamic datasource. Note `tenant_name` does **not** route — it appears only on `TenantHealthController`. Explicit `value = "tenantTransactionManager"` required on all `@Transactional` (dual-TM architecture) |
| **`@Transactional` default** | `@Primary` = landlord TM same risk as v2 | `@Primary` = landlord TM — omitting `value` silently breaks tenant writes |
| **Optimistic lock retry** | None in stock path | None anywhere. 260610 Phase A removed the inert `transferUnitLoadToLocation` wrapper; **SBDEV-3398 (2026-09-17) deleted the `OptimisticLockRetry` utility outright** once its last consumer, `MobilePalletizingService.scanPallet`, acquired a transaction boundary and pessimistic row locks — which falsified the utility's own stated precondition that each invocation run in a fresh transaction |
| **`createStockUnit` overload** | Single signature | v2 adds pre-fetched-location overload to avoid repeated DB lookups in batch receives |
| **`transferStockToUnitLoad` overload** | Single signature | v2 adds pre-fetched-`FixLocationAssignment` overload for club-line batch efficiency. SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f): and a `ReplenHoldPolicy`-taking overload returning `TransferOutcome` that carries the replen-hold displacement guard; the 8/9-argument overloads delegate to it with `REFUSE`. |
| **`createUnitload` overload** | Single signature | v2 adds pre-fetched-`spawnLocation` overload; SBDEV-3688 (branch, unmerged) splits create-new (`createNewUnitload`, refuses a taken label) from find-or-create (`createUnitload(String, …)`), and the label-less overloads skip taken labels |
| **`UnitloadBusinessService` initialization** | `@PostConstruct` runs synchronously | v2 wraps in tenant-context guard: skips initialization during bootstrap (`BOOTSTRAP` facility code); `ensureInitialized()` lazy-re-init pattern |
| **Nirvana unit-load labelid after send** | Unchanged | v2 appends `"-X-{id}"` suffix to avoid labelid collision on re-use |
| **Scheduled jobs tenant context** | Must be set explicitly | Same — jobs run outside HTTP scope, must set/clear `TenantContext` manually |
| **`StockView` entity** | Present (read-only view) | Not observed in v2 source — may be replaced by repository projections |
| **`Itemunit` entity** | Present | Not observed in v2 source as part of stock mutation path |
| **`updateEntityLockByUnitloadIds` bulk update** | Present (500-row chunks, BOL) | Not found in v2 `StockunitRepository`; BOL bulk-lock path may differ |

---

## §11 Known Limitations

1. **No outer transaction on `setLockDamaged`:** The method creates a new unit load then calls `transferStockToUnitLoad`, but has no outer `@Transactional`. A failure between unit-load creation and SU lock assignment leaves an orphaned unit load at the Damaged location. The TODO comments in the code acknowledge the missing lock checks on the unit load and location.

2. **`adjustReservedAmount` deliberately skips replenishment recalculation** (comment at `StockunitService:1360-1362`): This is by design — triggering recalculation would immediately re-reserve stock the user just released. However, replenishment orders sit over-reserved until the next scheduled recalculation cycle. **SBDEV-3622 (branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged):** the over-reservation window is closed for a cut — the holding orders are cancelled (cut to 0) or shrunk in the same tx; a partially reduced order holds all it requests afterwards and may regrow from free stock on the next recalc (D-H1, accepted).

3. **Caffeine L1 caches are JVM-local:** In a multi-replica deployment, `itemdata`, `locations`, `sysprops`, and `clients` can be stale for up to 5 minutes per replica after a write. A SKU update evicts the `itemdata` cache on the replica that handled the write — other replicas continue serving stale data until their TTL expires. The CacheConfig comment explicitly notes a plan for Redis migration.

4. **`create()` in `StockunitService` writes no `Stockrecord`:** The low-level `create()` method used in some import paths does not audit the creation. Only `createStockUnit()` in `StockunitBusinessService` writes a `STOCK_CREATED` record.

5. **String FK in `Stockrecord`:** `fromstockunitidentity` and `tostockunitidentity` are `varchar`, not `bigint` FKs. No referential integrity — a deleted SU leaves orphaned audit rows as string IDs.

6. **`findByIdForUpdate` uses `@Lock(LockModeType.PESSIMISTIC_WRITE)` with JPQL:** This relies on the JPA provider generating a row lock: Hibernate 6.6 emitted `FOR NO KEY UPDATE` on PostgreSQL (see *Pessimistic lock pattern* above: the SBDEV-3637 gate IT's backend_xid probe). The app has run Hibernate 7.4.15 since SBDEV-3172 (#706 `d218ea61`, 2026-11-30) and the clause has not been re-measured there; re-measure whenever the Hibernate major version changes.

7. **`StockunitBusinessService` `@Lazy` annotation is absent:** `UnitloadBusinessService` is annotated `@Lazy` at the class level and has an explicit null-guard `ensureInitialized()`. `StockunitBusinessService` has `@Lazy` on its `@PostConstruct` method only — the class itself is eagerly wired. If the tenant DB is unavailable at startup, the nirvana-unitload lookup will fail and `initialized` stays `false`, causing deferred initialization on every call to `ensureInitialized()`.

8. **`transferStockToUnitLoad` ID comparison for entity equality:** Uses `.equals()` on `Itemdata` entities for the same-SKU merge check (`destFirstItemdata.getId().equals(sourceStockunitItemdata.getId())`). This is correct (ID comparison). However, the destination-stock-unit loop at line 217 uses `.equals()` on `itemdataId` (Long), which is also correct. The v1 issue with reference equality does not apply here.

---

## §12 Related Docs

- `sbdocs/3-Resources/design/wms1-stockunit-design.md` — v1 baseline for comparison
- `sbdocs/3-Resources/architecture/` — entity reports, state machine catalog, transaction/OSIV maps
- `v2/wms2-api/src/main/java/net/aim_ai/wms/service/WmsConstants.java` — all state/lock/code constants
- `v2/wms2-api/src/main/java/net/aim_ai/wms/config/CacheConfig.java` — Caffeine cache definitions
- `v2/wms2-api/src/main/java/net/aim_ai/wms/service/ReplenishmentOrderMaintenanceService.java` — replenishment recalc
- `v2/wms2-api/src/main/java/net/aim_ai/wms/service/PickingorderBusinessService.java` — pick-confirm flow
- `v2/wms2-api/CLAUDE.md` — dual transaction manager rules (critical background)

---

## §13 Verification Log

| Date | Verified by | Method | Notes |
|---|---|---|---|
| 2026-04-27 | Claude (executor) | Full source read + grep | `StockunitService.java` (600 lines), `StockunitBusinessService.java` (423 lines), `UnitloadService.java` (457 lines), `UnitloadBusinessService.java` (311 lines), `UnitloadRecordService.java` (140 lines), all model entities, `WmsConstants.java` (lock states, record types, codes, special locations), `CacheConfig.java`, `StockunitRepository.java` (254 lines), `UnitloadRepository.java` (143 lines), cross-service caller list (27 callers), `wms1-stockunit-design.md` for structural reference |
| 2026-11-28 | Claude (cite-sweep lane) | Line-cite sweep vs wms2-api `origin/develop` | line cites re-synced to wms2-api `origin/develop` @ `650b8679` (1 shifted, 0 gone); pass 2: 10 shifted, 0 gone/corrected (bare table/diagram cites resolved from section/row context; UI-repo cites checked against wms2-web-ui `4d1cdcec` / wms2-mobile-ui `3481672c`); historical log-row cites left as written; `last_verified` NOT bumped; + review fixes / exhaustive read: 12 fixed |
| 2026-11-30 | Claude (Boot 4 doc pass) | Read vs wms2-api `origin/develop` @ `d218ea61` (SBDEV-3172 Boot 4.1.3, #706); `gh pr view 483`; `mvn dependency:list`; grep of both hibernate-core jars | PR #483 was merged 2026-10-09 (`a93da998`) but six passages still said "pending merge": rewritten (`StockunitBusinessService` 8× / `UnitloadBusinessService` 2× `LockReads.forUpdate`, 0 `entityManager.refresh`). Stack row Boot 4.1.3; `FOR NO KEY UPDATE` claim (§2 row-managed note, §6 lock pattern, §11 item 6) kept as measured on Hibernate 6.6, sources named (SBDEV-3637 backend_xid probe for `findByIdForUpdate`, `StockunitSkipLockedIT` for the SKIP LOCKED sibling), marked NOT re-measured on 7.4.15; lock snippet corrected to the real exception. Independent review: APPROVE after one fix round (all Low findings fixed; two Nits needed no change). last_verified NOT bumped. |
