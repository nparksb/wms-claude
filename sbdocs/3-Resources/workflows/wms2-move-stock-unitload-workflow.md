---
title: "WMS v2 — Move Stock + Move Unitload Workflow"
type: workflow
status: active
version: v2
scope: move-stock-unitload
owner: Nam Park
created: 2026-04-19
updated: 2026-11-28
last_verified: 2026-11-28
verified_by: "Full re-verification 2026-11-28 (lane C, round 2) at wms2-api origin/develop 650b8679, wms2-web-ui origin/develop 4d1cdcec, wms2-mobile-ui origin/develop 3481672c — every file:line cite in §3, §4, §6, §8 and §10 re-derived by git show / git grep at the named SHAs; claims about live data, sysprop defaults and other repos are NOT re-verified (listed in the §12 2026-11-28 row). Earlier passes: SBDEV-3755 doc pass 2026-10-13 — re-verified ONLY the new §6 Move Stock replen-hold guard row and the replen-hold note under 'Core API: StockunitBusinessService.transferStockToUnitLoad', by reading StockunitBusinessService, ReplenHoldPolicy and the ALLOW_ANY call sites in worktree .claude/worktrees/wms2-api/SBDEV-3755-fix1 (branch fix/SBDEV-3755-transferstock-replen-held-opt-in @ 75346acd, unmerged, stacked on PR #510). last_verified and updated deliberately NOT bumped; nothing else in this doc was re-derived. Prior: code read of v2/wms2-api MobileMoveUnitloadService + MobileMoveStockService + UnitloadBusinessService + StockunitBusinessService; §4 re-verified 2026-08-28 against SBDEV-2996 (moveStock/scanDestination retired); source-lock row re-verified 2026-09-14 against origin/develop d80b5083 for SBDEV-3341 (it was wrong); handleTruckOffLoading source-label + CLOSED-position rows re-verified 2026-09-24 for SBDEV-3487; scanDestination source-guard rows for SBDEV-3490 (merged 5fa9bef0)"
related:
  - ../architecture/wms2-transaction-osiv-boundary-map.md
  - ../architecture/wms2-tenant-routing-datasource-topology.md
  - ../data-dictionary/wms2-sysprop-catalog.md
  - ./wms2-receiving-putaway-workflow.md
  - ./wms2-bol-truck-loading-workflow.md
tags:
  - workflow
  - move-stock
  - move-unitload
  - wms2
---

# WMS v2 — Move Stock + Move Unitload Workflow

**Scope:** Two mobile-only flows that relocate inventory on the warehouse floor — full unit load moves and partial stock splits · **Version:** v2
**Owner:** Nam Park · **Last verified:** 2026-11-28

---

## 1. Overview

Two mobile pages, one concept with an important split:

- **Move Unitload** (`/mobile/move-unitload`, role `MOBILE_UI_VIEW_TRANSFER`) — moves a whole unit load (pallet or tote) to a new location or onto a carrier pallet. One entity row changes location; no stock unit rows created or destroyed.
- **Move Stock** (`/mobile/move-stock`, role `MOBILE_UI_VIEW_STOCK_TRANSFER`) — splits a stock unit's contents. A new `Stockunit` row is created at the destination; the source stock unit's `amount` decrements. Activity code: `CODE_MANUAL_SPLIT`.

Two things to hold:

1. **Both flows write audit trails** (`stockrecord`, `unitload_record`) and **fire `WEBSERVICE_STOCK_UPDATE`** via `MessageService.sendStockChangeMessage` when inventory changes.
2. **Move Unitload of an outbound pallet to a location** cleans up orphaned `BillofladingPosition` rows via `handleTruckOffLoading()` when the **source** unit-load label (the pallet being moved, `dto.getUnitLoadLabel()`) matches the outbound-pallet regex. The destination label is never tested. Without that cleanup, a BOL would reference a unit load that's no longer on its gate location. ⚠ Since SBDEV-3487, a pallet that already has a **CLOSED** (shipped) BOL position is **rejected** here with `billOfLadingPositionUnxepectedStateFound` rather than purged — see §10 item 4.

---

## 2. Entities and Audit Trail

| Entity | Role | Written by both flows? |
|---|---|---|
| `Unitload` | Pallet / tote / carton — carrier of stock | Yes (`storagelocationId`, `carrierunitloadId`) |
| `Stockunit` | Amount at a location — the thing that actually splits in Move Stock | Move Stock only |
| `Stockrecord` | Stock-movement audit ledger | Yes — via `StockrecordService.recordTransferStockUnit / recordRemoval / recordCreation` |
| `UnitloadRecord` | Unit-load movement history | Yes (Move Unitload) — via `UnitloadRecordService.recordForTransferUnitLoad` |
| `Message` / `MessageArchived` | OMS callback audit | Yes when inventory changes |

---

## 3. Move Unitload — Flow

```
Operator scans UL label on mobile
  │  GET /v3/moveUnitload/selectSource/{input}    [MoveUnitloadController]
  ▼
MobileMoveUnitloadService.scanUnitLoad()           [line 150]
  ├── Validate label not empty, not "NIRVANA"
  ├── Look up Unitload; validate:
  │     · not the Nirvana UL
  │     · not on NIRVANA or SHIPPED location
  │     · not ON_HOLD lock (the unit load, and each of its own stock units)
  │     · no fixed-location assignment
  │     · no reserved stock held by an in-progress pick (walks child unit loads; checkReservedStock)
  └── Return TransferInfoDto (UL + current location + carrier + FLA hints)

Operator scans destination (location OR pallet label)
  │  POST /v3/moveUnitload/selectDestination      [TransferInfoDto]
  ▼
MobileMoveUnitloadService.scanDestination()        [line 360]  @Transactional(tenantTransactionManager)
  │
  ├── SBDEV-4047 ✓ merged(SBDEV-4047: #639 0b9704dd, 2026-11-07): refuse a carrier self-reference (no same-named
  │   Location, !moveStock, dest == source) before any unit-load read; plain-read the destination
  │   (skipped when dest == source, so the source is still first-touched by its lock) and classify
  │   it once. On CARRIER_WHOLE with a type whose unitloadallowed=true, lock the DESTINATION pallet
  │   first (lockCarrierDestinationIfJoin), so the gate guard and Damaged rule read committed state
  │
  ├── Resolve the source with findByLabelidForUpdate (SBDEV-3442): the first row lock on every arm
  │   except CARRIER_WHOLE, where it is second (destination pallet, then source). Taken before any
  │   guard, so every guard below judges committed state. Lock-order residuals N1–N3 at the call site
  │
  ├── SOURCE guards, ahead of every branch (SBDEV-3490 — repeated from scanUnitLoad because this
  │   endpoint can be called without selectSource): not the Nirvana sentinel / not on the Nirwana
  │   location / not on Shipped / not ON_HOLD / no fixed-location assignment / reserved-stock rules
  │
  ├── Effective destination location, resolved ONCE before any branch ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25):
  │     the scanned Location, else the destination unit load's storagelocation (plain findByLabelid,
  │     never ForUpdate), and for a flow bin the location of its existing fixed assignment's unit
  │     load. One `DestArm` value drives both the rules below and the branch fork. Before
  │     SBDEV-3862 every destination rule keyed on findByName(label) only, which is null for a
  │     unit-load label, so Damaged/Shipped/Nirvana were silently skipped for pallets (since e1b93713).
  │     Order: Nirvana/Shipped → stock-arm onto Damaged REFUSED for everyone ("Moving stock onto a unit
  │     load on Damaged is not allowed! Move the whole unit load to Damaged instead!") → permission
  │     WEB_UI_ACTION_ADJUST_LOCK_DAMAGED once if either end is Damaged → set/remove damaged lock
  │     (whole-UL arms; Damaged→Damaged keeps it) → fork.
  │
  ├── Destination = location?
  │     Guards (DESTINATION): not locked / not Nirvana / not Shipped / stock compatibility / flowbin rules
  │     Before the lock writes (SBDEV-3452 + SBDEV-3492): assertSourceCarrierNotOnTruck (a parcel whose carrier is
  │     shipped / on a truck is refused) and assertParcelNotIntoStorageArea (a Package may not be stood in a location
  │     whose area has useforstorage or useforpicking set; destination fails CLOSED, source type fails OPEN)
  │     → unitloadBusinessService.transferUnitLoadToLocation(source, dest, false, CODE_TRANSFER, ...)
  │     → handleTruckOffLoading(dto.unitLoadLabel)      ← tests the SOURCE label, not the destination
  │         · source label matches STRING_PATTERN_OUTBOUND_PALLET or the regex derived from PRINTING_PATTERN_OUTBOUND_PALLET_LABEL?
  │           (neither configured → purge skipped with a WARN, SBDEV-3493)
  │             · CLOSED BOL position for it? → throw billOfLadingPositionUnxepectedStateFound (SBDEV-3487)
  │             · else delete its non-CLOSED BOL positions (pallet row + carrierId chain)
  │
  ├── Destination = unitload label (pallet)?
  │     Guards: not circular / not same UL; Damaged/Shipped/Nirvana judged on the pallet's own
  │     location ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25). Stock arms (moveStock, flow bin, fixed-assignment UL)
  │     re-check the destination under its row lock after transferStockToUnitLoad and refuse if it
  │     was moved onto Damaged mid-move. The carrier arm takes no destination lock: a concurrent
  │     whole move of the pallet is an accepted residual window (detected by stock QUALITY_FAULT
  │     off Damaged / stock on Damaged not QUALITY_FAULT queries).
  │     Carrier arm (CARRIER_WHOLE) also runs, before the lock writes: assertSourceCarrierNotOnTruck, assertNotFencedToteOntoCarrier
  │     (SBDEV-3547: a Tote with stock at PICKED_FOR_GOODSOUT may not go onto a carrier), billofladingPositionService.assertPalletNotAssignedToGate,
  │     and assertParcelNotIntoStorageArea (judged on the pallet's location, so scanning the pallet cannot route around it)
  │     → unitloadBusinessService.transferUnitLoadToCarrier(source, parentPallet, CODE_TRANSFER, ...)
  │     (no BOL cleanup on this branch)
  │
  ├── Stock arms (moveStock / flow bin / fixed-assignment UL) → private MobileMoveUnitloadService.transferStock: refuses a Package source
  │   (SourceContainerGuard.assertNotParcel, SBDEV-3353) and a source stock unit held by a replen order, naming it (SBDEV-3747),
  │   then transferStockToUnitLoad(..., ignoreLock=false, removeUnitLoadIfEmpty=false)
  │
  └── Commit — UL row updated, unitload_record appended; on the two whole-UL arms, one STOCK_RELOCATED stockrecord
      per non-zero stock unit on the UL and its child ULs (skipped, with a WARN, if the pallet has no location) ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27). Before SBDEV-2907 these arms wrote
      NO stockrecord (WineCo PRD, 30 days: 3 of 1,072 such moves had one), so the move was invisible in the Stock Unit Record
```

### Core API: `UnitloadBusinessService`

| Method | Line | What changes |
|---|---|---|
| `transferUnitLoadToLocation(Unitload, Location, ignoreLock, code, ref, null)` | 221 | `unitload.storagelocationId = destination.id`; clears `carrierunitloadId` if was nested; recursively transfers children; writes `unitload_record`. ⚠️ `ignoreLock` gates **only the destination location's** lock — there is deliberately **no** source guard (not the unit load's own lock, not the source location's, not the carried stock's), because truck loading relocates pallets of `PICKED_FOR_GOODSOUT` stock at `ignoreLock=false`. SBDEV-3341; see the method javadoc. ⚠️ **One source-side refusal exists since SBDEV-3999** ✓ merged(SBDEV-3999: #611 da09d9ed, 2026-11-03): the move is refused (`"Cannot move fixed assigned unit load <label> off its fixed location"`) when the unit load is a `FixLocationAssignment`'s container **and** sits on that FLA's bin **and** the destination differs, unless the code is `MOVE_FIX_ASSIGNMENT` or `DELETE_FIX_ASSIGNMENT`. It is keyed on the container *and* its bin, so a foreign unit load still leaves an FLA bin and a container already stranded off its bin stays retirable (BOL build-truck). This is not a lock guard; the no-lock-guard statement above still holds. Deletes never reach it: all three delete endpoints first call `UnitloadService.deleteUnitLoadRecursivePreRun`, which refuses any FLA container ("Fix assignment exists"; its `findByAssignedlocationIdIn` is misnamed and matches `assignedunitload_id`), and bulk delete now runs that check for every id before the first delete. |
| `transferUnitLoadToCarrier(Unitload source, Unitload destination, code, ref, null)` | 350 | `source.carrierunitloadId = destination.id`; validates no circular parent chain |

**No optimistic-lock retry wrapper (corrected 2026-11-28).** This section previously said the carrier-clear step is wrapped by `optimisticLockRetry.executeWithRetry(...)` at lines 161–166. At `650b8679` neither the wrapper nor the identifier exists in `UnitloadBusinessService`; the carrier-clear step (`unitload.setCarrierunitloadId(null)` in `transferUnitLoadToLocation`) carries the comment "No retry wrapper: this runs inside the surrounding tenant transaction where an optimistic-lock conflict only surfaces at commit (mapped to HTTP 409)". The `FLA_BIN_DEPARTURE_ALLOWED_CODES` check is `refuseFixedAssignmentBinDeparture` (`:596`).

---

## 4. Move Stock — Flow

```
Operator scans stock unit ID or UL label
  │  GET /v3/moveStock/selectSource/{input}     [MoveStockController:45]
  ▼
MobileMoveStockService.selectSource()            [line 74]
  └── Return StockTransferDto with all stockunits on that UL (sorted by item number)

Operator selects stockunit + enters transfer amount
  │  GET /v3/moveStock/selectStockUnit/{id}/{input}    [MoveStockController:68; no @Transactional — see §8]
  ▼
MobileMoveStockService.selectStockUnit()         [line 177]
  ├── Guard (in the controller, :78-80): stockunit.availableamount >= input, else "Entered amount more than available"
  └── Return candidate destinations (flowbins + overstocks, sorted by DefaultStrategy; direction controlled by PICK_PATH_DIRECTION sysprop via PickPathConfig → DefaultStrategy)

Operator scans destination (location OR UL label)
  │  POST /v3/stockUnit/transferStock            [shared with the desktop]
  ▼
StockunitService.transferStock()
  │  (see §4.1 — the mobile screen has used this path since SBDEV-2994)
  └── ... → StockunitBusinessService.transferStockToUnitLoad (below)
```

### 4.1 ⚠️ `POST /v3/moveStock/scanDestination` was RETIRED by SBDEV-2996 (2026-08-28)

Until 2026-08-28 this section documented a second destination-scan path —
`POST /v3/moveStock/scanDestination` → `MobileMoveStockService.selectDestination` — as if it were the
live one. **It was not reachable.** `wms2-mobile-ui store/moveStock.js` held a `scanDestination`
action that nothing dispatched; `components/moveStock/scanDestination.vue` dispatches
`moveStock/checkContainer` then `moveStock/transferStock`, and `wms2-web-ui` never referenced the
route. The endpoint, the service method and the dead store action were deleted.

**The semantics that survive** (this is the answer AC2 of SBDEV-2996 asked to be written down): an
**unknown but well-formed destination label is REJECTED**, with a message naming the container —
the behaviour SBDEV-2994 shipped on `StockunitService.transferStock`. The retired path did the
opposite: it validated the label against `STRING_PATTERN_SEPARATE_STOCK` (`SU-\d{6}`) and
**auto-created** the container at `Clearing`. Two conventions for one operator gesture is what the
retirement removed. Measured at retirement time, zero unitloads matched `^SU-[0-9]{6}$` on either
WineCo dev or Hydra UAT, so the auto-create branch had produced nothing.

What the retired path guarded, and whether the live path guards it too. ⚠️ **This table has now been
wrong three times.** The first draft claimed four gaps; a verifier lane knocked out two; a code-review
lane then knocked out a third. Corrected 2026-08-28 — and **the correction was itself wrong**: the
"source stock unit is locked" row asserted a guarantee that did not hold, because it enumerated call
sites of one primitive rather than routes through the method (SBDEV-3341, 2026-09-14). Both defects
have the same shape, which is worth stating once: *a completeness claim must name the axis it
searched.* "Four of its six call sites" was true and irrelevant — the gap was on a route that called
a different primitive:

| Guard | On the live path (`StockunitService.transferStock`)? |
|---|---|
| Destination is Nirvana | ✅ **yes** — `StockunitService:579` calls `destinationEligibilityService.assertCanReceiveStock(unitLoad)` on the existing-container branch (and `:549` on the pallet-carrier branch), and that sentinel refusal sits **outside** the `TRANSFER_DESTINATION_ELIGIBILITY_ENABLED` gate (`DestinationEligibilityService:115`). Shipped by **SBDEV-2994 Fix B**. |
| Source stock unit is locked | ✅ **yes — but only since SBDEV-3341, and this row was WRONG until then.** `StockunitBusinessService.transferStockToUnitLoad` throws for **any** `entityLock != NOT_LOCKED` when `ignoreLock == false`, and `transferStock` passes `false` at four of its six calls to *that* primitive (the two `ignoreLock = true` sites are the damaged-stock branches, deliberately). ⚠️ **That enumeration counted calls to one primitive and concluded about the whole method.** `transferStock` has a second movement route: when `amount == amountToTransfer && no FLA && single SU` it relocates the whole container via `UnitloadBusinessService.transferUnitLoadToLocation`, which has **no source-lock guard at all** — so a locked source passed silently on exactly that route. SBDEV-3341 added `StockunitService.assertWholeContainerSourceUnlocked` at that call site, checking the same three sources with the same message shape. The primitive's own missing guard is deliberate and stays — see its javadoc. |
| Flowbin `FixLocationAssignment` SKU match | ✅ **yes** — `StockunitService:623`, `"Flow bin has different SKU "`. The retired path spelled it `"Flowbin has different SKU "` (no space), which is what made it look absent. |
| Destination must be a FLOWBIN when it is a Location | ❌ **absent — deliberately.** The retired path threw `"Destination is not a flowbin!"`; the live path takes the non-flowbin `else` branch (`StockunitService:~630`, after the flowbin `if`) and relocates or creates a unit load at the location instead. Restoring the refusal would be a **regression** in capability, not a fix. |

⚠️ **Do not read this table as a to-do list.** An earlier draft of it named SBDEV-2995 as tracking the
Nirvana gap. That is wrong twice over: the guard is present, and **SBDEV-2995 was rewritten on
2026-08-19** and no longer concerns `transferStock` destinations at all — it now covers outbound
palletising type checks and the `MobileMoveUnitloadService` sentinel. The Nirvana-destination concern
was always SBDEV-2994's, and it shipped in PR #167.

The retirement also deleted **two `WEB_UI_ACTION_ADJUST_LOCK_DAMAGED` permission checks** that lived
in `selectDestination`. No authorization was lost: the live path gates the same function at
`StockunitService:791-796`, and the two deleted checks were unreachable along with the method.

---

### Core API: `StockunitBusinessService.transferStockToUnitLoad`

At lines 250–540 (`TransferOutcome` overload; the 8/9-arg overloads at `:194`/`:203` delegate to it). Two code paths:

| Scenario | Effect | Stockrecord |
|---|---|---|
| Full move (entire source amount, no split) | Reattach `sourceStockunit.unitloadId ← destinationUnitload.id`; source row preserved | `recordTransferStockUnit` |
| Split move (partial) | Source `amount -= transfer`; create new stockunit at destination with `amount = transfer` | `recordRemoval(source)` + `recordCreation(destination)` |

**Pessimistic `PESSIMISTIC_WRITE` lock** on source stockunit via `StockunitRepository.findByIdForUpdate()` (`LockReads.forUpdate(... stockunitRepository::findByIdForUpdate)` at `:277`) — prevents TOCTOU under concurrent splits.

**Replen-hold displacement guard — SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f).** The full-move row above (re-parent) and the drain-to-zero merge both strand an active replenishment order that holds the source stock unit, so the method now refuses them by default. The `ReplenHoldPolicy`-taking overload (returns `TransferOutcome`) carries the body; the 8/9-argument overloads delegate with `REFUSE`. The guard is skipped when an FLA is in play, when `amount < source.amount` (a split or partial merge), or on a true self-merge (the chosen destination stock unit is the source itself). Four call sites pass `ALLOW_ANY` (derived by grepping `ALLOW_ANY` over `src/main` in the worktree): the replen finish (`MobileReplenishService`), the pick confirm (`PickingorderBusinessService`), the Damaged arm of `StockunitService.transferStock` (`:810`; corrected 2026-11-28 — there is no `StockunitService.moveStock`), and `UnitloadService.moveStockToNewDamagedContainer` (`:216`). Re-derived 2026-11-28 at `650b8679` by two instruments: `git grep -n ReplenHoldPolicy.ALLOW_ANY` filtered to non-comment lines, and a python comment-stripping regex over `git show` of every `.java` — the python count is 5 (the fifth is the `policy == ReplenHoldPolicy.ALLOW_ANY` comparison at `StockunitBusinessService:422`, not a caller), so 4 call sites: `PickingorderBusinessService:1371`, `StockunitService:810`, `UnitloadService:216`, `MobileReplenishService:334`. Blind spot of both: a caller that statics-imports the enum. Every other `transferStockToUnitLoad` caller, including Move Stock's non-Damaged arms in `StockunitService`, calls an 8/9-argument overload and so gets `REFUSE`. The guard block is at `StockunitBusinessService:~410-435` and `refuseIfHeld` at `:550` (the `REPLEN_HELD_REFUSED` WARN at `:561`); the worktree pins `:385-410` / `:~528-545` that this paragraph used to carry were for the unmerged branch. See `wms2-stockunit-design.md` §2 for the full contract, and `wms2-replenishment-design.md` §9 for the Move Unit Load multi-holder path, which is a different mechanism (`syncForMovedStockUnit`).

---

## 4.2 Scanned-identifier case resolution (SBDEV-3134, PR #234 + mobile-ui #50, merged 2026-08-29)

Before this, both move flows resolved identifiers through `LocationRepository.findByName` and
`UnitloadRepository.findByLabelid` — **exact and case-sensitive** — while Putaway and Replenish
already tolerated the case an operator types (`findByLabelidIgnoreCase`). Nothing had decided the
rule; each screen picked one. `ScannedCodeResolver` is now the single place it is decided.

### The rule

| Step | Behaviour |
|---|---|
| **Exact match first, always** | The case-insensitive query runs *only after* an exact miss. No scan that works today changes behaviour, query plan or cost. |
| **Case-insensitive fallback** | Resolves to the **stored** spelling; the caller then runs its existing, unchanged lookup. |
| **Two or more stored spellings** | **Refused** — never guessed. Raises `scanCodeAmbiguous*` (see the exception taxonomy §5). |
| **No match** | Input returned unchanged, so the caller's own "not found" error still fires. |
| **Case only** | Nothing is trimmed or otherwise rewritten. Pinned by `ScannedCodeResolverUnitTest.surroundingWhitespaceIsNotTrimmed` (`:181`), so the resolver cannot quietly grow a trim. |

⚠ **Why ambiguity is refused.** Verified 2026-08-29 on **both** UAT and PRD hydra: `location.name`
carries `uk_sahixf1v7f7xns19cbg12d946` and `unitload.labelid` carries `uk_s2ujivixnde5dqb2stih8m2vh`
(plus a redundant `uq_unitload_labelid`) — all plain `btree(name)` / `btree(labelid)`, **not**
`lower(...)`. So uniqueness is enforced case-sensitively and `SH-A015` / `sh-a015` can both exist as
separate rows. The pre-existing `findByLabelidIgnoreCase` cannot be reused for the verdict because
its query ends `limit 1` (`UnitloadRepository:176`) and picks one arbitrarily; the two new methods
return `List` for exactly this reason — `findAllByLabelidIgnoreCase` (`UnitloadRepository:214`) and
`findAllByNameIgnoreCase` (`LocationRepository:96`).

Note the asymmetry that is *not* a bug: **two distinct stored spellings** (location `DOCK-1`,
container `Dock-1`) is refused, because the string itself is ambiguous; **one shared spelling**
(both `DOCK-1`) resolves, because nothing is guessed — `scanDestination`'s pre-existing
location-first precedence then decides which entity it denotes.

### Call sites — 9 on `origin/develop` at `650b8679` (were 7 at `e5daa8ca`)

| Site | Method |
|---|---|
| `StockunitService.java:361` | `canonicalLocationName` (return-to-stock preview, SBDEV-3804) |
| `StockunitService.java:504` | `canonicalUnitLoadLabel` |
| `StockunitService.java:594` | `canonicalLocationName` |
| `MobileMoveStockService.java:119` | `canonicalUnitLoadLabel` (source) |
| `MobileMoveUnitloadService.java:165` | `canonicalUnitLoadLabel` (`scanUnitLoad`) |
| `MobileMoveUnitloadService.java:366` | `canonicalUnitLoadLabel` (`scanDestination`) |
| `MobileMoveUnitloadService.java:371` | `canonicalDestinationCode` |
| `StockUnitController.java:902` | `canonicalUnitLoadLabelForProbe` — the **TOTAL** variant |
| `RtsDestinationValidator.java:113` | `canonicalLocationName` (new since the 7-site census) |

Count method (re-derived 2026-11-28): (1) `git grep -n 'canonical(UnitLoadLabel|LocationName|DestinationCode|UnitLoadLabelForProbe)(' 650b8679 -- src/main/java`, minus `ScannedCodeResolver` itself and comment lines → 9; (2) a python parser over `git show` of every `.java` that strips `/* */` and `//` comments before matching → 9. Both agree. Blind spot: a call through a differently named wrapper.

⚠ `canonicalUnitLoadLabelForProbe` never throws. `isUnitLoadIdValid` is declared to return a bare
`Boolean` and has no room for an error, so the probe swallows the ambiguity and returns the input
unchanged. Do not "simplify" it to the throwing variant.

### The mobile half is not optional

`components/moveStock/scanDestination.vue` is a `v-autocomplete`: `v-model` only ever holds a value
the component **committed from `:items`**, so scanned text that was never confirmed leaves it `null`
and *no request was made at all*. The server-side fix could not have rescued that screen. The UI now
resolves the entered text against the same list the menu is drawn from
(`/stockUnit/storageLocationsForStockMovement`, `StockUnitController:867`), via `util/commonUtility.resolveIgnoreCase`, which
mirrors this rule.

⚠ `moveUnitload`'s `isDamagedDestination` predicts the backend's `setStockDamaged` branch and was
case-sensitive (⚠ **not re-verified 2026-11-28**: `wms2-mobile-ui` `components/moveUnitload/scanDestination.vue` now has both `isDamagedDestination` and `isDamagedDestinationExact` (`:110`), so this description of the UI predicate may be stale) **on the stated grounds that `findByName` is too**. This change falsifies that premise
— which is why **mobile-ui #50 had to merge before api #234**. With the API case-insensitive and the
UI not, a lower-case scan takes the damaged path on the server while the operator is never prompted,
and the shipper's alert carries the `DAMAGED_LOCATION_NAME` placeholder text.

**No sysprop gate**, deliberately: a rule that can only *widen* acceptance has nothing to roll back.

## 5. Activity Codes

Written to `stockrecord.activitycode` and/or `unitload_record.activitycode`. From `WmsConstants`:

| Code | When | Written by |
|---|---|---|
| `CODE_TRANSFER` | Move unitload (to location or carrier) | `MobileMoveUnitloadService.scanDestination` |
| `CODE_MANUAL_SPLIT` | Move stock split or full move | `StockunitService.transferStock` (was `MobileMoveStockService.selectDestination`, retired by SBDEV-2996) |
| `CODE_CREATE_INBOUND_PALLET` | Move unitload to a location matching inbound pattern creates a new pallet | `MobileMoveUnitloadService.scanDestination` (`unitloadService.createUnitload(... CODE_CREATE_INBOUND_PALLET)` at `:649`) |
| `CODE_SEND_TO_NIRVANA` | Source becomes empty, deleted from inventory | `unitloadBusinessService.sendToNirvana` / `stockunitBusinessService.sendStockUnitToNirvana` |

Never invent a new code at a call site — add a constant to `WmsConstants` first. See also [wms2-sysprop-catalog.md §11](../data-dictionary/wms2-sysprop-catalog.md) for the canonical code set (`WmsConstants:1133-1153` — `CODE_TRANSFER` `:1133`, `CODE_CREATE_INBOUND_PALLET` `:1138`, `CODE_SEND_TO_NIRVANA` `:1145` (value `"SEND_TO_NIRWANA"`), `CODE_MANUAL_SPLIT` `:1153`).

---

## 6. Guards (short list — the hot ones)

### Move Unitload

| Guard | Exception | Line |
|---|---|---|
| UL is Nirvana UL | `"Can not move <nirvana UL>"` | `assertNotNirvanaSentinel` `:261`; called from `scanUnitLoad:174` and `scanDestination:486` |
| UL on NIRVANA location | `"Can not move unit load from <Nirwana location>"` | `scanUnitLoad:180` — also repeated in `scanDestination:495` ([SBDEV-3490](https://app.clickup.com/t/868m8t1ag)) |
| UL on SHIPPED location | `"Can not move unit load from <Shipped location>"` | `scanUnitLoad:185` — also repeated in `scanDestination:499`, ahead of every branch ([SBDEV-3490](https://app.clickup.com/t/868m8t1ag)); before it, a direct `selectDestination` could move a shipped UL out of Shipped |
| UL / stockunit ON_HOLD lock | `"Unit load is locked on hold!"` / `"Stock unit is locked on hold!"` (two messages, corrected 2026-11-28) | `scanUnitLoad:189`, `:195`; `scanDestination:503`, `:509` |
| UL has fixed assignment | `"Cannot move fixed assigned unit load <label>"` | `scanUnitLoad:202` — also repeated in `scanDestination:515` (SBDEV-3490). Separately, `UnitloadBusinessService.refuseFixedAssignmentBinDeparture` (`:596`, SBDEV-3999) refuses an FLA container leaving its bin |
| Reserved stock held by an in-progress pick (state<600) | `"Stock is reserved by in-progress pick <PICK#>; complete or cancel it before moving unit load <label>"` | `checkReservedStock:350` (walks child unit loads) |
| Reserved stock, no active replen, no active pick (stranded) | **allowed** — warn + proceed (SBDEV-2610 B1; the old `"Reserved stock! can not move"` dead-end throw was removed) | `checkReservedStock:354` (the `stranded reservation` WARN) |
| Destination = Nirvana | `"Can not move unit load to nirvana location: <id>"` — judged on the **effective** destination location (Location, pallet's location, or flow bin's assigned UL's location) ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25) | `assertNotOntoNirvanaOrShipped` `:881` (`:883`), called `scanDestination:543`, `:556` |
| Destination = Shipped | `"Can not move unit load to shipped location:<id>"` — same effective location ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25) | same (`:886`) |
| Stock-arm move onto Damaged (moveStock, flow bin, fixed-assignment UL) | `"Moving stock onto a unit load on Damaged is not allowed! Move the whole unit load to Damaged instead!"` — for everyone, before the permission check ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25) | `scanDestination:566` |
| Stock-arm destination moved onto Damaged mid-move | `"Destination unit load <label> was moved onto Damaged during this move! Scan the destination again!"` — post-lock re-check in the **private** `MobileMoveUnitloadService.transferStock` ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25) | `MobileMoveUnitloadService.transferStock:1215`, after `transferStockToUnitLoad` |
| Target pallet not empty (empty-pallet destination) | `"Pallet not empty!"` | `scanDestination:682` |
| Non-flowbin stock split disallowed | `"Moving stock to location ... not allowed! Move Unit Load instead!"` | `scanDestination:673` |
| Flowbin with multiple stocks and no assignment | `"Multiple stock not allowed on flow bin"` (and `"No stock to assign to flow bin"` at `:708`) | `scanDestination:711` |
| Stock already assigned elsewhere | `"SKU already assigned to flow bin ..."` | `scanDestination:718` |
| Destination carrier is the unit load itself (no same-named Location, `!moveStock`, dest == source) | `FacadeException("CARRIER_SELF_REFERENCE")` — SBDEV-4047, before any unit-load read | `scanDestination:402` |
| **Parcel (`Package`) moved whole into a location whose area has `useforstorage` or `useforpicking`** (SBDEV-3492; all three whole-container arms; source type fails OPEN, destination fails CLOSED) | `WmsConstants.MSG_MOVE_PARCEL_INTO_STORAGE_AREA` / `MSG_MOVE_PARCEL_INTO_LOCATION_WITHOUT_AREA` | `assertParcelNotIntoStorageArea` `:937`; called `:590`, `:597`, `:644` |
| Source parcel/pallet's carrier already shipped or on a truck (SBDEV-3452) | keyed `BusinessException` from `BillofladingPositionService.assertParcelCarrierNotShipped` / `assertParcelCarrierNotOnTruck` | `assertSourceCarrierNotOnTruck` `:986`; called `:586`, `:596`, `:631` |
| Tote with stock at `PICKED_FOR_GOODSOUT` onto a carrier (SBDEV-3547 B-2) — carrier arm only, not the location arm | `"Tote <label> holds stock unit <id> locked=... and cannot go onto a carrier"` | `assertNotFencedToteOntoCarrier` `:1012`; called `:587`, `:633` |
| Stock arms: source is a parcel (SBDEV-3353) | keyed `BusinessException(transferStockSourceIsParcel)` | `MobileMoveUnitloadService.transferStock:1186` |
| Stock arms: source stock unit held by a replen order (SBDEV-3747) | `ReplenishmentOrderMessages.replenBlockMessage(order)` when `blocksMove`, else `replenHoldsStockMessage(order)` | `MobileMoveUnitloadService.transferStock:1196` |
| Damaged-stock permission | `"No permission to alter damaged stock"` — checks `FunctionEnum.WEB_UI_ACTION_ADJUST_LOCK_DAMAGED` once when the effective source OR destination location is Damaged — including a pallet standing on Damaged ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25); before that fix a pallet destination skipped it | `scanDestination:570-571` |

### Move Stock

⚠️ **Re-measured 2026-08-28 (SBDEV-2996).** Four of the six rows here cited
`MobileMoveStockService.selectDestination`, which no longer exists — that file is now 195 lines, so
the old pins at 228/273/279/288 pointed past its end. The destination half of the Move Stock flow
lives on `StockunitService.transferStock`; both halves are listed below.

**Source + amount — `MobileMoveStockService` / `MoveStockController` (still live):**

| Guard | Exception | Line |
|---|---|---|
| Source UL is the Nirvana UL | `"Can not move stock from <label>"` | `MobileMoveStockService:126` |
| Source UL on NIRVANA location | `"Can not move unit load from <Nirwana location name>"` | `MobileMoveStockService:133` |
| Source UL on SHIPPED location (row added 2026-11-28; the guard is in `selectSource`) | `"Can not move unit load from <Shipped location name>"` | `MobileMoveStockService:139` |
| `transfer > available` (`availableamount < input`) | `"Entered amount more than available"` | `MoveStockController:80` |
| Active replen order holds the source stock unit and the transfer re-parents it or drains it to zero (no FLA, not a self-merge) — **SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f)** | `BusinessException`: `"Stock unit <id> on unit load <label>: "` + `ReplenishmentOrderMessages.replenBlockMessage(order)` when the holder is `>= STARTED`, else `replenHoldsStockMessage(order)`; WARN `REPLEN_HELD_REFUSED`. Opt-in callers (`ALLOW_ANY`) are not refused | `StockunitBusinessService.transferStockToUnitLoad` guard block (`:~410-435`, merged) + `refuseIfHeld` (`:550`) |

**Source container — `SourceContainerGuard` (SBDEV-3353, commit `6a3d6a05`, 2026-09-24; on `origin/develop` at `650b8679` — the earlier "branch not yet merged" no longer holds).** There are three entry points, and each call site uses exactly one:
- `assertUnitloadNotParcel(Long unitloadId, Long stockunitId, …)` (`SourceContainerGuard:97`): `StockunitService.transferStock` (`:486`). It is handed the unit load **id** read as a scalar, so nothing gets managed before `transferStockToUnitLoad`'s `findByIdForUpdate`.
- `assertStockNotInParcel(Stockunit, …)`: `setLockDamaged`, RTS `completeReversal`, mobile `transferStock`.
- `assertNotParcel(Unitload, …)`: mobile Move Unit Load and putaway, which already hold the unit load.

All three read the unit load's label and type id as scalars (`UnitloadRepository.findParcelGuardViewById`) or from the caller's entity. None loads a `Unitload` entity itself.

| Guard | Exception | Called from |
|---|---|---|
| Source stock unit's container is a `Package` (parcel), keyed on type name only, every amount, every arm | keyed `BusinessException(transferStockSourceIsParcel)`, `%1$s` = parcel label (id if blank) | top of `StockunitService.transferStock` (`:486`; covers both web endpoints and RTS) · `StockunitService.setLockDamaged` (`:1138`; `/transferToDamaged`, `/bulkTransferToDamaged`) · `MobileTransferOrderService.transferStock` (`:390`) · `MobileMoveUnitloadService.transferStock` stock-move arm (`:1186`) · `MobilePutAwayService.storeBoxOnLocation` flow-bin arm (`:632`) · `CancellationReversalService.completeReversal` pre-validate loop (`:863`, before the lock-100 clear). **Six call sites**, derived by two instruments: `git grep` of `SourceContainerGuard\.` over `src/main/java` (non-comment) and a comment-stripping python regex over `git show` — both 6. Blind spot: a static import of the guard's methods. |

**Fail-open on unknown**, deliberately: an unresolvable unit load or type row means the source is **not** treated as a parcel, so the move **proceeds** and a WARN is logged. No row reaches this today: the columns are NOT NULL and there are 0 orphans on all 6 tenants (2026-09-24). **Deliberately not guarded:** a **whole**-parcel relocation, which moves the container without emptying it (ticket 868m9914u), `handleTruckOffLoading` (Nam's decision), and `adjustAmount`, which is a count correction, not a move. `Package` also left `UnitloadService.TYPES_THAT_REST_IN_A_STORAGE_LOCATION` in the same change (the set at `UnitloadService:964` is Box, PickLocation, Default — Package absent, confirmed). The "0 orphans on all 6 tenants (2026-09-24)" count was **not re-measured**.

**Destination — `StockunitService.transferStock` (the path both UIs use):**

| Guard | Exception | Line |
|---|---|---|
| Scanned destination label does not resolve | keyed `BusinessException(transferStockDestinationUnitloadNotFound)` | `StockunitService:507` (existing container), `:543` (pallet carrier) |
| Destination cannot receive stock (Nirvana sentinel ungated; lock/Shipped sysprop-gated) | keyed `BusinessException(transferStockDestinationNotUsable)` | `:549` (pallet), `:579` (container) → `DestinationEligibilityService:115, :124` |
| **Manual split onto an EXISTING container standing at Damaged — refused for every user** (SBDEV-4070, shipped to dev 2026-11-08; closes the existing-container half of proposal P21) | `StockunitService.MSG_SPLIT_ONTO_DAMAGED`: "Moving stock onto a unit load on Damaged is not allowed! Transfer it to a new container at Damaged instead!" | `assertSplitNotOntoDamaged` `:1073` (called `:552`, `:581`); `isAtDamaged` `:1054`; the `/isUnitLoadIdValid` probe answers false for the same containers (`StockUnitController:~903`) |
| Flowbin `FixLocationAssignment` SKU mismatch | `"Flow bin has different SKU <name>"` | `:623` |
| Damaged-stock permission | `"No permission to alter damaged stock"` (`WEB_UI_ACTION_ADJUST_LOCK_DAMAGED`) | `:791-796` |

**Retired by SBDEV-2996, listed so nobody hunts for them:** `"Stock unit is locked on hold!"`,
`"Destination is not a flowbin!"`, `"Flowbin has different SKU"` (no space — distinct from the live
one above) and the `noValidString` destination-regex check all lived in `selectDestination`. Only the
first two are genuine gaps on the live path; see §4.1.

#### Destination error contract — `POST /v3/stockUnit/transferStock` (SBDEV-2994, 2026-08-19)

This endpoint is the **desktop + mobile Move Stock** path (distinct from `/v3/moveStock/*`, which is the
mobile-only flow above). Its destination failures now have a stated contract:

| Condition | Type | HTTP | Operator sees |
|---|---|---|---|
| Scanned destination label does not resolve | `BusinessException(transferStockDestinationUnitloadNotFound)` | **200** `{errors:[{field,message}]}` | *"Container UL314581 was not found. It may have been emptied or removed — scan a container that is currently in use."* |
| Client-supplied destination location does not resolve | `BusinessException(transferStockDestinationLocationNotFound)` | **200** `{errors:…}` | *"Location X was not found."* |
| Destination exists but cannot receive stock | `BusinessException(transferStockDestinationNotUsable)` | **200** `{errors:…}` | *"Container UL1 is To Delete / retired / already shipped and cannot receive stock."* |
| Internal reference lookup fails (`UnitloadType`, `Location` by id, `Client`, FLA …) | `EntityNotFoundException`, caught at the controller | **200** `{errors:[{field:"Runtime Error"}]}` | a fixed *"This move could not be completed. Please report reference <id> to support."* — never the exception's own text |
| Bad `stockUnit.id` (surgorate key, before the `try`) | `EntityNotFoundException` → advice | **404** | deliberately unchanged |

The discriminator behind that split — operator-supplied vs internally-derived — is documented in
[[wms-exception-taxonomy]] §3. Before SBDEV-2994 the first row threw `EntityNotFoundException` and
returned **404**, which both UIs render as *"Request failed due to a network or server issue"*: the
scanned-label case, the most likely failure on the screen, produced the least informative message.

**Destination eligibility** is centralised in `DestinationEligibilityService`, with two entry points over
one rule — `assertCanReceiveStock` (throws, write paths) and `canReceiveStock` (**TOTAL**, never throws,
backs the `isUnitLoadIdValid` probe both UIs pre-validate with). A destination may receive stock only
while its lock is `NOT_LOCKED` — an allowlist, because `BusinessObjectLockState` has eight members and a
denylist silently drifts on the next addition.

> [!warning] The probe must never throw
> `canReceiveStock` backs `GET /v3/stockUnit/isUnitLoadIdValid/{labelId}`, which has no `try` and whose
> contract is a bare `Boolean`. `Unitload.storagelocationId` is a plain `Long` with no FK guarantee and
> `findById(null)` raises `InvalidDataAccessApiUsageException`, so a null or dangling location would turn
> the probe into a 404 — reproducing this exact ticket's toast on the desktop, on a healthy container.
> Contract: null or unresolvable `storagelocation_id` ⇒ `false`.
>
> Note the deliberate asymmetry: the probe fails **closed** there, while `assertCanReceiveStock` does not
> refuse the same data. A probe cannot explain itself, so "no" is the safe answer; the write path will not
> invent an ungated rejection over unresolvable reference data.

---

## 7. OMS Callback

Both flows fire `MessageService.sendStockChangeMessage(List<StockChangeDto>)` when inventory amount changes (any split; full unit-load moves that don't alter stock *amount* don't fire). **SBDEV-2214 (2026-05-10):** the call now delegates to `StockChangeNotificationService.sendAfterCommit(...)` → `OmsNotificationService.sendAfterCommit(urlPath, payload, STOCK_UPDATE)`, which registers a `TransactionSynchronization.afterCommit` listener. The HTTP POST fires post-commit only — rollback silently drops it.

- URL: sysprop `SYSTEM_PROPERTY_WEBSERVICE_STOCK_UPDATE_URL_KEY` (`WmsConstants:1216`), read in `StockChangeNotificationService.sendAfterCommit` (`:38`); `MessageService.sendStockChangeMessage` (`:171`) delegates to it. ⚠ The claim above that "both flows fire it when amount changes" was **not re-verified** call-site by call-site in this pass
- Process type: `MessageProcessType.STOCK_UPDATE`
- Audit: `message` table row with SENT/FAILED status

See [wms2-bol-truck-loading-workflow.md §7](./wms2-bol-truck-loading-workflow.md) for the broader OMS-callback pattern.

---

## 8. Transaction Boundaries

- `MobileMoveUnitloadService.scanDestination` (`:359`) — single `@Transactional("tenantTransactionManager", rollbackFor={BusinessException, FacadeException})`. All entity mutations + audit + BOL cleanup atomic.
- `StockunitService.transferStock` (`:450`, same `@Transactional(tenantTransactionManager, rollbackFor=...)`) — the live Move Stock write. (`MobileMoveStockService.selectDestination` carried the same annotation and is listed in this doc's history only; SBDEV-2996 retired it — see §4.1.)
- `MobileMoveStockService.selectStockUnit` (`:177`) is **not** `readOnly` — corrected 2026-11-28. `MobileMoveStockService` has no `@Transactional` import or annotation at all, `MoveStockController` has none, and `git log -S readOnly -- MobileMoveStockService.java` finds no commit that ever added one; the earlier "readOnly=true (line 162; re-measured 2026-08-28)" claim has no support in code or history at `650b8679`. It runs outside any transaction (OSIV is off).
- `transferStockToUnitLoad` takes a pessimistic write lock on the source stockunit row — this is the primary concurrency guard in the split path.

See [wms2-transaction-osiv-boundary-map.md §8](../architecture/wms2-transaction-osiv-boundary-map.md) for the pessimistic-lock site inventory.

---

## 9. Sysprop Gates

| Sysprop | Purpose |
|---|---|
| `STRING_PATTERN_INBOUND_PALLET` (`CART-\d{4}\|IN-\d{6}`) | Move Unitload: destination matching this pattern creates a new inbound pallet at PUTAWAY_LANE |
| `STRING_PATTERN_OUTBOUND_PALLET` (`OUT-\d{6}`) | `handleTruckOffLoading` uses this to decide whether the moved UL is an outbound pallet (triggers BOL cleanup). The default value is a catalogue claim, **not re-verified** (no `_DEFAULT_VALUE` constant exists in `WmsConstants`) |
| `PRINTING_PATTERN_OUTBOUND_PALLET_LABEL` (`OUT-%1$06d`) | Secondary match: converted to a regex (`StringConverter.convertFormatToRegex`) and OR-ed with the primary by `OutboundPalletLabelGuard.matchesConfiguredPattern`; when **neither** is configured the purge is skipped with a WARN (SBDEV-3493). A malformed value is refused on save since SBDEV-4222 (commit `bf4c80c8`, 2026-11-25). The default is **not re-verified** |
| `STRING_PATTERN_SEPARATE_STOCK` (`SU-\d{6}`) | ⚠ **Dead since SBDEV-2996** (corrected 2026-11-28): the key constant `WmsConstants.SYSTEM_PROPERTY_STRING_PATTERN_SEPARATE_STOCK_KEY` (`:1365`) has **no reader** anywhere in `src/main/java` (git grep + python comment-stripped scan, both find only the declaration). It used to drive the retired `selectDestination` auto-create at CLEARING |
| `WEBSERVICE_STOCK_UPDATE` | Target URL for stock-change notification to OMS |
| `TRANSFER_DESTINATION_ELIGIBILITY_ENABLED` (**default `false`**, seeded by `V2.2.17`) | SBDEV-2994: when `true`, `transferStock` refuses a destination whose lock is not `NOT_LOCKED` or which sits at `Shipped`. While `false` the rule runs in **shadow mode** — evaluated and logged as `SBDEV-2994 shadow: …` at WARN, but the move is **allowed**. Read via the house pattern `Boolean.parseBoolean(getSysvalue(KEY))`, so an absent row is OFF. ⚠ The **Nirvana-sentinel** refusal is deliberately **outside** this gate: it is the SBDEV-2995 silent-data-loss path |

---

## 10. Known Landmines

1. **Two distinct flows, same backend audit.** Move Unitload writes `unitload_record`, and on its whole-UL arms a `STOCK_RELOCATED` `stockrecord` per non-zero stock unit (including child ULs' stock) ✓ merged(SBDEV-2907: #571 c9c8b521, 2026-10-27). Until SBDEV-2907 it wrote no `stockrecord` at all on those arms, despite this line saying otherwise. Move Stock writes only `stockrecord` for the split. If a user report says "audit row is missing for a UL move," check the unit_load_record side first.
2. **Pessimistic lock in split path.** High-contention flowbins under concurrent split attempts will serialize and may time out. No timeout hint set on `StockunitRepository.findByIdForUpdate` — it waits on the session default. Document this before scaling up replicas.
3. **BOL cleanup only fires when the SOURCE label matches the outbound-pallet pattern**, and only on the move-to-location branch. A UL that was erroneously placed on a BOL gate without its own label matching the regex will orphan its `BillofladingPosition` when moved. Symptom: BOL close fails with "unit load not at gate."
4. **`handleTruckOffLoading` is destructive** (deletes `BillofladingPosition` rows). Recoverable only by replaying the truck-loading flow. Don't run this on production during a tenant migration without pausing truck-loading. **SBDEV-3487:** it now throws `billOfLadingPositionUnxepectedStateFound` (naming the BOL) when the label has a **CLOSED** position, and the four purge statements R3–R6 carry `bp.state IS NULL OR bp.state <> 'CLOSED'`, so a shipped BOL's positions are never deleted. `TRANSFER` positions are still purged (same as `checkPallet`). The scanGate twin `handleTruckOffLoadingNoClear` has the same backstop.
5. **Move Unitload's ON_HOLD and fixed-assignment guards look at the scanned unit load only, not its children** (corrected 2026-11-28 — this item used to say the reserved-stock guard also skips children, which is false: `checkReservedStock` recurses through `findByCarrierunitloadId`, with a cycle guard since SBDEV-2907, and `findBlockingReplen` walks children too since SBDEV-3755). What still stops at the scanned unit load: the `ON_HOLD` check on stock units (`scanUnitLoad:195`) and the `findByAssignedunitloadId` fixed-assignment check (`:202`). A child carrying an `ON_HOLD` stock unit or an FLA is therefore not caught by those two guards. Not live-probed.
6. **Move Stock to a flowbin without an assignment** creates an implicit fixed-assignment on first scan (`StockunitService.transferStock:613` for Move Stock; `MobileMoveUnitloadService.scanDestination:721` for the Move Unitload flow-bin arm). This is intentional — it's how flowbins get populated the first time. But an operator who scans the wrong flowbin locks that SKU into that location until an admin removes the assignment.
7. **`removeUnitLoadIfEmpty=true` default** relocates the emptied source UL via `UnitloadBusinessService.relocateEmptiedContainer` (`:673`) when `amount` hits zero (corrected 2026-11-28 — it is not always Nirvana): Pallet and Cart go to the `EmptyPallets` location, Tote to `EmptyTotes`, and every other type (Case / PickLocation / Package / Default) is retired via `sendToNirvana`. Desirable for manual splits; unexpected if a caller is iterating splits and expects to reuse the source UL. Audit `transferStockToUnitLoad` call sites before changing this flag. ⚠ For a **`Package`** source this is permanent damage: `relocateEmptiedContainer`'s `default:` branch (`:703-713`) retires the parcel (label rewritten to `<label>-X-<id>`, carrier link nulled) while `customerorder.parcel_id` and open BOL positions still reference it, and there is no recovery path. SBDEV-3353 refuses operator moves out of a parcel for exactly this reason. Do not add a new caller that drains a Package without a disposition that is not Nirvana.
8. **No OMS callback for `CODE_TRANSFER` when stock amount doesn't change.** Pure unit-load relocation (moving a pallet to a different location) is invisible to OMS. If OMS needs location visibility, it has to poll or subscribe to the monitor-view endpoints.
9. **Damaged-stock permission gate** (`FunctionEnum.WEB_UI_ACTION_ADJUST_LOCK_DAMAGED`) is checked in both flows — `MobileMoveUnitloadService.scanDestination` for Move Unitload (on the effective destination location, pallets included ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25); the old `:303, 308` pins are retired), and `StockunitService:791-796` for Move Stock. ⚠ Known siblings that still skip the Damaged rule: Move Stock's **existing-container arm is no longer one** — SBDEV-4070 (P74, shipped to dev 2026-11-08) refuses a split onto an existing Damaged container for everyone, so P21's existing-container half is closed (its whole-container-arm half was **not re-verified**); mobile put-away `storePalletOnLocation` (P22, `PutawayController:141`) is still proposed-not-fixed per the register — see `sbdocs/2-Areas/proposals-register.md`. ⚠️ Re-measured 2026-08-28: the old "stock lines 240–247" pin referred to `MobileMoveStockService.selectDestination`, retired by SBDEV-2996; the gate on the stock flow is now solely the `StockunitService` one. A Keycloak realm that doesn't grant this role blocks all moves involving damaged stock. Check the role matrix before provisioning a new operator composite role.
10. **`CODE_MANUAL_SPLIT` reused for full-move scenarios** in `transferStockToUnitLoad` when the transfer amount equals the source amount. Reports that count "splits" by this code over-count by the number of full moves. Downstream analytics need to check source vs destination unit load IDs to distinguish.

---

## 11. How to debug

| Symptom | Start here |
|---|---|
| "Moved a pallet but its BOL position still exists" | §3 + §10 item 3 — the **source** label didn't match the outbound regex, or the move went onto a carrier pallet (no cleanup on that branch), or the position is CLOSED (deliberately kept, SBDEV-3487) |
| "Move rejected: billOfLadingPositionUnxepectedStateFound" | §10 item 4 — the pallet is already on a CLOSED (shipped) BOL; SBDEV-3487 refuses to purge it |
| "Cannot move pallet — fixed assignment error" | §6 Move Unitload guard + remove the FLA via admin UI first |
| "Cannot move parcel into <location>" (storage/picking area) | §6 SBDEV-3492 row — the destination's `location_area` has `useforstorage`/`useforpicking` |
| "Stock split silently consumed entire source" | §4 — if `amount == source.amount`, the split becomes a full move |
| "OMS never saw a UL relocation" | §10 item 8 — pure location moves don't fire |
| "Flowbin now has a SKU I didn't intend" | §10 item 6 — implicit fixed-assignment creation |
| "Move is slow under burst operator activity" | §10 item 2 — pessimistic lock contention |
| "Operator without damaged-stock role can't move anything" | §6 / §10 item 9 — check composite role |

---

## 12. Verification Log

| Date | What was checked | Result | Checked by |
|---|---|---|---|
| 2026-11-28 | **Re-verification** of every `file:line` cite and every code-behaviour claim in §3/§4/§6/§8/§10 (method: `git show` / `git grep` at the SHAs named, plus two-instrument counts; blind spots: live-DB counts, sysprop defaults, UI predicates, claims not mapped to a cite) at wms2-api `origin/develop` @ `650b8679`, wms2-web-ui @ `4d1cdcec` (2026-11-26), wms2-mobile-ui @ `3481672c` (2026-11-18); `git log --since=2026-09-24` over the Move Unitload / Move Stock services and controllers (≈40 commits: SBDEV-3452/3492 parcel + truck guards, 3547 fenced tote, 3747/3755 replen holds, 3862 destination judgement, 2907 stock history, 3999 FLA bin, 4047 lock order, 4070 split onto Damaged, 4108 print after commit). **Corrected:** all §3/§4/§6/§8/§10 line pins (the file grew ~145 lines: `scanUnitLoad` 111→150, `scanDestination` 205→360, `UnitloadBusinessService` 108/179→221/350, `MobileMoveStockService` 70/111/118/162→74/126/133/177, `StockunitService` :171/:177/:230/:232/:265→:507/:549,:579/:623/:794); the false `@Transactional(readOnly=true)` on `selectStockUnit` (never existed); the false `optimisticLockRetry.executeWithRetry` claim; the wrong `StockunitService.moveStock` name (it is `transferStock`); landmine 5 (reserved-stock guard DOES recurse into children); landmine 7 (emptied container goes to EmptyPallets/EmptyTotes for Pallet/Cart/Tote, Nirvana otherwise); `STRING_PATTERN_SEPARATE_STOCK` is dead (no reader); SBDEV-3353 is merged (was "branch not yet merged"); §4.2 call-site census 7→9; the two-message ON_HOLD guard text. **Added:** SBDEV-3492 parcel-into-storage-area, SBDEV-3452 truck/shipped-carrier, SBDEV-3547 fenced-tote, SBDEV-3747 replen-held stock arms, SBDEV-4047 carrier self-reference, SBDEV-4070 split-onto-Damaged (+ probe), `MobileMoveStockService` Shipped-source guard, SBDEV-3493 pattern handling. Counts (two instruments each, agreeing): scanned-code call sites 9 (git grep / python), `SourceContainerGuard` call sites 6, `ReplenHoldPolicy.ALLOW_ANY` call sites 4. **Not re-verified:** the Hibernate/ledger statements in the SBDEV-2907 note, the "3 of 1,072" PRD census, the "0 orphans on 6 tenants" count, `OUT-\d{6}` / `OUT-%1$06d` defaults, call-site-by-call-site `sendStockChangeMessage` coverage, mobile `isDamagedDestination` semantics after `isDamagedDestinationExact` was added, whole-container-arm half of P21, unique-index facts in §4.2 (live DB, not re-queried), the `RestExceptionHandler` 404 mapping for a bad `stockUnit.id`. No tests were run. | Full pass; ~20 corrections, 8 additions, 8 items marked not re-verified | Code read via `git show`/`git grep` at the SHAs named (lane C, round 2) |
| 2026-11-07 | **SBDEV-4047** — §3 flow box: carrier self-reference refusal, hoisted destination classification, destination-first lock on CARRIER_WHOLE ✓ merged(SBDEV-4047: #639 0b9704dd, 2026-11-07) | Updated from the SBDEV-4047 worktree; rest of §3 not re-verified | SBDEV-4047 docs pass |
| 2026-10-24 | **SBDEV-3862** — §3 flow box (effective destination location, stock-arm refusal, post-lock re-check, carrier window), §6 Nirvana/Shipped/Damaged rows + two new rows, §10 item 9. Marked ✓ merged(SBDEV-3862: #566 ab983389, 2026-10-25). | Code read of branch `bugfix/SBDEV-3862-damaged-pallet-destination` @ 4b9742dd (worktree `.claude/worktrees/wms2-api/SBDEV-3862`). **Scoped check — the rest of the doc was NOT re-verified**, incl. the other §6 line pins. Mobile `isDamagedDestination` (§4.2) still compares the scanned label, so a pallet on Damaged gets no reason prompt — UI follow-up. | Claude (SBDEV-3862) |
| 2026-08-29 | **New §4.2 — scanned-identifier case resolution** (SBDEV-3134; wms2-api PR #234 + mobile-ui PR #50, both merged 2026-08-29). Documents the exact-first / case-insensitive-fallback / refuse-ambiguity rule, all 7 call sites, the TOTAL probe variant, the mobile `v-autocomplete` half, and the merge-order constraint between the two PRs. | All 7 call sites confirmed line-exact on `origin/develop` at `e5daa8ca`. `findByLabelidIgnoreCase`'s `limit 1` confirmed at `UnitloadRepository:80`; the two new `List`-returning methods at `UnitloadRepository:118` and `LocationRepository:60`. **UNIQUE-but-case-sensitive confirmed by live query on BOTH UAT and PRD hydra** — `uk_sahixf1v7f7xns19cbg12d946` on `location(name)` and `uk_s2ujivixnde5dqb2stih8m2vh` on `unitload(labelid)`, both plain `btree`, not `lower(...)`. `/storageLocationsForStockMovement` confirmed at `StockUnitController:749`. **Scoped check — the rest of the doc was NOT re-verified.** | Code read on `origin/develop` + `pg_index` on `wms2-hydra` (PRD) and `nywh-hydra-uat` |
| 2026-09-24 | **SBDEV-3442** — §3 flow box: `scanDestination` now locks its source (`findByLabelidForUpdate`) before any guard; `ScannedCodeResolver`'s exact-hit probes are scalar (`existsByLabelid`) so the lock is the row's first touch. | Code read of branch `bugfix/SBDEV-3442-scandestination-row-lock` @ 2f0ceb04, merged to develop as 45433631 (PR #414); pinned by `MoveUnitloadLockOrderProbeIT` | Claude (SBDEV-3442) |
| 2026-09-24 | **SBDEV-3490** — §3 flow box and §6 nirvana / shipped / fixed-assignment rows: `scanDestination` now repeats `scanUnitLoad`'s three source guards ahead of every branch. | Code read of branch `bugfix/SBDEV-3490-shipped-source-guard` (06503426); merged to develop as `5fa9bef0` (PR #413, 2026-09-24); line numbers in §6 are `scanUnitLoad`'s and were not re-derived. Scoped check only. | Code read |
| 2026-09-24 | **SBDEV-3487** — §1 item 2, §3 flow box, §6 `from shipped` row, §10 items 3–4, §11: corrected the false "**destination** label matches the outbound regex" claim (the code tests the **source** label, `handleTruckOffLoading(dto.getUnitLoadLabel())`, on the move-to-location branch only), flagged the Shipped-source check as `scanUnitLoad`-only (SBDEV-3490), recorded the CLOSED-position rejection + R3–R6 predicate. | Code read in the SBDEV-3487 worktree. **Scoped check — the rest of the doc was NOT re-verified.** | Code read |
| 2026-04-19 | `MobileMoveUnitloadService` (scanUnitLoad, scanDestination, handleTruckOffLoading), `MobileMoveStockService` (selectSource, selectStockUnit, selectDestination), `UnitloadBusinessService.transferUnitLoadToLocation / transferUnitLoadToCarrier`, `StockunitBusinessService.transferStockToUnitLoad`, REST endpoints, activity code constants, pessimistic lock site | All file:line refs confirmed against `src/main/java` | Code read (grep-based) |

**Re-verify every 90 days.** Next due: **2027-02-26**.

_2026-07-22 (SBDEV-2610): reserved-stock guard (`checkReservedStock`) rewritten — now blocks only on an in-progress pick and allows stranded reservations; `TransferInfoDto.activeReplenNumber` added and surfaced on the source-scan screen._

_2026-08-28 (SBDEV-2996): `POST /v3/moveStock/scanDestination` and
`MobileMoveStockService.selectDestination` **retired** as unreachable code — see §4.1. §6's Move Stock
guard table re-measured (four of six rows pointed into the deleted method), §10 landmine 9 corrected,
and the create-vs-reject semantics written down. Verified by an independent review lane, which found
and corrected two wrong rows in §4.1's own guard table._

_2026-08-19 (SBDEV-2994): destination error contract added to §6 — operator-supplied lookups on
`POST /v3/stockUnit/transferStock` now raise keyed `BusinessException`s instead of 404-ing, internal
lookups are netted at the controller with an operator-safe string, and destination eligibility is
centralised in `DestinationEligibilityService` behind `TRANSFER_DESTINATION_ELIGIBILITY_ENABLED`
(default OFF, shadow-logging). `RestExceptionHandler`'s `EntityNotFoundException` log raised debug→warn._
