---
title: "WMS v2 — Transaction & OSIV Boundary Map"
type: architecture
status: active
version: v2
scope: transactions
owner: Nam Park
created: 2026-04-19
updated: 2026-11-28
last_verified: 2026-09-30
verified_by: "SBDEV-4047 doc pass 2026-11-07 — added §8.6 only, from the SBDEV-4047 worktree (MobileMoveUnitloadService, StockunitService, LockReads, MoveUnitloadLockOrderProbeIT, AddToGatedPalletRaceIT); nothing else re-derived. Prior: SBDEV-3755 doc pass 2026-10-13 — re-verified ONLY the new SBDEV-3755 lock-order bullet in §8.5 (after the SBDEV-3622 bullet) and the new §12 change-log row, by reading MovedStockUnitHolders, ReplenishmentOrderMaintenanceService.reassignOrCancelForMovedStockUnit, ReplenishmentOrderSourceSyncService.syncForMovedStockUnit, StockunitBusinessService.transferStockToUnitLoad and StockunitBusinessServiceReplenLockFenceArchTest in worktree .claude/worktrees/wms2-api/SBDEV-3755-fix1 (branch fix/SBDEV-3755-transferstock-replen-held-opt-in @ 75346acd, unmerged, stacked on PR #510 branch fix/SBDEV-3755-replen-holder-multi-and-child-banner @ c6f0cbc0). last_verified and updated deliberately NOT bumped; nothing else in this doc was re-derived. Prior: SBDEV-3622 doc pass 2026-10-02 — re-verified ONLY the SBDEV-3622 lock-order bullet next to the findIdsByStateAndItemdataId landmine against branch bugfix/SBDEV-3622-adjust-reserved-attributes-cut (unmerged, stacked on SBDEV-3621 PR #444). Prior: SBDEV-3605 doc-drift pass 2026-09-30 (round 2) — §8.5 re-verified against branch SBDEV-3605 @ d6fa6821 (commit 6a4a1bd3 moved destination assignment before the SU resolve/lock, added a template re-guard after it, and reverted R7's error order): the corrected lock order, the new landmine (assignDestinationForMultiUnitLoads → createFixedLocationAssignment → triggerReplenishmentMaintenance → recalculateForItem can lock OTHER open replenish orders of the same item and their source SUs while only the template lock is held — confirmed by reading ReplenishmentOrderMaintenanceService.recalculateForItem/recalculateOrder/ensureValidSource), the unchanged transferStockToUnitLoad finish-path locks, and ReplenishController.multiUnitLoads's catch(BusinessException|FacadeException) → HTTP 200 with an errors array (checked refusals never reach RestExceptionHandler; only an unchecked PessimisticLockingFailureException does, via §8.4, and surfaces as 409). Round 1 (same date) verified §8.5 against the pre-reorder a1b8d5e1 and is superseded by this pass. Nothing else in this doc was re-derived on this pass — it carries its 2026-06-01 date except §8.3/§5 (SBDEV-3398, 2026-09-17). Prior: SBDEV-3398 — §8.3 and the §5 post-commit table re-derived from v2/wms2-api src/main at ee7bcfdf; only those two sections were re-verified, the rest carries its 2026-06-01 date"
related:
  - ../workflows/wms2-replenish-workflow.md
  - ../../4-Archieves/wms2/plan/260313-WMS_V2_Horizontal_Scaling_Concurrency_Report.md
  - ../../1-Projects/wms2/plan/260405-PgBouncer_Connection_Pool_Strategy_2026-04-05.md
  - ../../4-Archieves/wms2/plan/260424-WMS_OSIV_Disabled_Audit.md
  - ../../4-Archieves/wms2/plan/260424-CONCURRENCY_FIX_PLAN.md
  - ../../4-Archieves/wms2/plan/260424-TRANSACTION_MANAGER_FIX_PLAN.md
  - ../../4-Archieves/wms2/plan/260401-replenish-stockunit-optimistic-lock-debug-plan.md
  - ../../4-Archieves/wms2/plan/260331-recalculate-orders-stale-entity-debug-plan.md
  - ../../4-Archieves/wms2/plan/260331-cron-job-autoflush-optimistic-lock-debug-plan.md
  - ../../4-Archieves/wms2/plan/260424-connection-pool-exhaustion-fix-plan.md
tags:
  - architecture
  - transactions
  - osiv
  - multi-tenancy
  - concurrency
  - wms2
---

# WMS v2 — Transaction & OSIV Boundary Map

**Scope:** Cross-cutting transaction & locking behavior in `v2/wms2-api` · **Version:** v2
**Owner:** Nam Park · **Last verified:** 2026-04-19 (code read against `src/main/java`)

---

## 1. Overview

`wms2-api` runs with OSIV **disabled** and uses **two JPA transaction managers** — one per logical datasource. The landlord manager is marked `@Primary`, which makes it the default for any bare `@Transactional` and creates the single biggest landmine in the codebase: a tenant-data operation without an explicit manager qualifier will silently route to the wrong DB. Optimistic-lock retry is **no longer a thing in this codebase**: the hand-rolled `OptimisticLockRetry` utility was deleted by SBDEV-3398 once its last consumer acquired a pessimistic lock instead (see §8.3). This doc is the authoritative map of those boundaries so every optimistic-lock / stuck-state / connection-pool debug can start from shared ground.

---

## 2. Topology

```
                             HTTP request
                                  ↓
                      TenantInterceptor sets
                      TenantContext (ThreadLocal)
                                  ↓
  ┌───────────────────────────────────────────────────────────────┐
  │  Controller (no @Transactional)                               │
  │      ↓                                                        │
  │  Service (@Transactional("tenantTransactionManager")          │
  │                or @TenantTransactional meta-annotation)       │
  │      ↓                                                        │
  │  tenantTransactionManager  ──→  tenantEntityManagerFactory    │
  │                                         ↓                     │
  │                           TenantDynamicRoutingDataSource       │
  │                                         ↓                     │
  │                  TenantContext.getCurrentTenant() →            │
  │                  TenantKeyBuilder.buildKey(profile) (4 chars)  │
  │                                         ↓                     │
  │                        per-tenant HikariCP pool               │
  │                                         ↓                     │
  │                          PostgreSQL (tenant DB)               │
  └───────────────────────────────────────────────────────────────┘

  Landlord path (landlordTransactionManager, @Primary):
    Admin / config / tenant-directory operations → landlordDataSource → PostgreSQL (landlord DB)

  Scheduled jobs (8 @Scheduled methods + SchedulingConfiguration's CronTrigger jobs; see §9):
    NO @Scheduled method is @Transactional. The scheduler thread starts with no TenantContext;
    the landlord-only ones (TenantConfigLoader, TenantPoolEvictor) never set one, the tenant jobs
    set it per tenant and open their transactions in the services they call.

  Post-commit hooks:
    TransactionSynchronizationManager.registerSynchronization(...) fires after the
    enclosing tenant tx commits (OMS notifications, audits, external dispatch).
```

---

## 3. Configuration Facts

| Fact | Value | Source |
|---|---|---|
| OSIV | **disabled** (`spring.jpa.open-in-view=false`) | `src/main/resources/application.properties:93` |
| `@Primary` manager | **`landlordTransactionManager`** | `net/aim_ai/wms/landlord/config/LandlordDatabaseConfig.java:62-64` |
| Tenant manager | `tenantTransactionManager` (not primary) | `net/aim_ai/wms/landlord/config/TenantDatabaseConfig.java:200-201` |
| Routing DS | `TenantDynamicRoutingDataSource extends AbstractRoutingDataSource` | `net/aim_ai/wms/landlord/config/TenantDynamicRoutingDataSource.java:22` |
| Tenant key | 4 chars = 2-char tenant + 2-char facility, via `TenantKeyBuilder.buildKey(profile)` | same file |
| Tenant context | **ThreadLocal** — not request-scoped | `TenantContext.getCurrentTenant()` |
| Fallback when no tenant ctx | routes to **landlord DS** | `TenantDynamicRoutingDataSource:127-130` |

### OSIV-disabled consequence

Lazy associations cannot be resolved in the controller or view layer. Any fetch must happen inside the `@Transactional` service method. Related debt is tracked under `4-Archieves/wms2/plan/260424-WMS_OSIV_Disabled_Audit.md`.

### The `@Primary` landmine

`landlordTransactionManager` is `@Primary`. That means:

- A bare `@Transactional` picks **landlord** — not tenant.
- 16 of 132 `@Transactional` sites in the codebase have no explicit qualifier and no `@TenantTransactional` meta-annotation. Those sites are suspect and must be reviewed on sight.
- Any **new service method** that touches tenant data MUST use `@Transactional("tenantTransactionManager")` or a meta-annotation (`@TenantTransactional`, `@TenantTransactionalReadOnly`). Default `@Transactional` is forbidden on tenant code paths.

---

## 4. Transaction Manager Beans

### 4.1 `landlordTransactionManager` (@Primary)

- **File:** `net/aim_ai/wms/landlord/config/LandlordDatabaseConfig.java:62-64`
- **Wraps:** `landlordEntityManagerFactory` → `landlordDataSource`
- **Used by:** tenant directory, system config, public `/api/public/authConfig`, admin endpoints
- **NEVER use for:** anything with tenant-scoped entities (orders, unitloads, picking, replenishment, etc.)

### 4.2 `tenantTransactionManager`

- **File:** `net/aim_ai/wms/landlord/config/TenantDatabaseConfig.java:200-201`
- **Wraps:** `tenantEntityManagerFactory` → `TenantDynamicRoutingDataSource`
- **Invoked via:** `@Transactional("tenantTransactionManager")` OR `@TenantTransactional` / `@TenantTransactionalReadOnly` meta-annotations (`net/aim_ai/wms/config/TenantTransactionalReadOnly.java:16`).
- **Used by:** all business services — **163 sites** counted 2026-08-06 (`@Transactional` lines naming `tenantTransactionManager`; 221 `@Transactional` annotations exist in `src/main/java` in total, the remainder being landlord/repository). The former figure was `~116`.

### 4.3 No `ChainedTransactionManager`

There is no chained / multi-DS transaction manager. Operations that need both DBs must use **post-commit hooks** (§6), not a shared transaction.

---

## 5. Boundary Rules (operational playbook)

### Rule 1 — Pick the manager explicitly
```java
@Transactional("tenantTransactionManager")   // tenant data
// or
@Transactional("landlordTransactionManager") // landlord data
// or (preferred)
@TenantTransactional                          // tenant meta-annotation
```
Bare `@Transactional` on tenant code is a bug.

### Rule 2 — `REQUIRES_NEW` for job-step isolation
Use `REQUIRES_NEW` only when each step of a batch must commit independently so the next step sees it (the replenish/release job pattern). All **39** current `REQUIRES_NEW` sites (37 annotations + 2 programmatic `TransactionTemplate`s) are listed in §7 — not all are job steps any more (claims, sequence draws, audit/idempotency rows also use it). (Re-counted 2026-11-28 by the §7 pass; was 29. Earlier: re-counted 2026-08-06 — this line and §10 item 5 had drifted to `20` while §7's own header already said 28.)

### Rule 3 — Never open `@Transactional` on a controller
Controllers in `wms2-api` do not open transactions. Exception-handling at the controller layer (see `PickingController`) is the one acceptable reason the annotation appears there — no method-level `@Transactional` on any current controller.

### Rule 4 — `readOnly = true` for pure-query service methods
**29 sites** as of 2026-08-06 (was documented as 16). This matters more under PgBouncer (transaction pooling mode cannot piggyback prepared statements across autocommit connections), so spreading `readOnly = true` to more query paths is a pending optimization lever.

### Rule 5 — Post-commit side effects go through `TransactionSynchronizationManager`
Never fire an external call (OMS, Keycloak, printer, broker) inside the tenant transaction. Register a post-commit synchronization; see §6 and the `ParcelMonitorViewService` / `OmsNotificationService` patterns.

### Rule 6 — Scheduled jobs have NO tenant context
`@Scheduled` methods run on a dedicated scheduler thread. `TenantContext` is ThreadLocal — it's null there. Only `TenantConfigLoader` and `TenantPoolEvictor` stay landlord-only; every tenant job (§9) sets `TenantContext` per tenant before touching tenant data (corrected 2026-11-28 — this used to say all scheduled methods were landlord-only). **If a new cron must operate on tenant data, it must iterate known tenants and set `TenantContext` per iteration.** This is the root cause pattern of `260331-cron-job-autoflush-optimistic-lock-debug-plan.md`.

### Rule 7 — `@Primary` means landlord wins by default
Spot-fix rule: when reviewing a PR, grep it for `@Transactional` with no argument. If it touches anything under `net/aim_ai/wms/service/`, `net/aim_ai/wms/service/mobile/`, or `net/aim_ai/wms/service/job/`, it's almost certainly wrong.

---

## 6. Post-commit Hooks

`TransactionSynchronizationManager.registerSynchronization(...)` is the canonical way to fire side-effects after the enclosing tenant transaction commits. All live sites (origin/develop `df30fa62`, 2026-11-11):

| File · method | Purpose | No-sync fallback |
|---|---|---|
| `service/OmsNotificationService.java` · `sendAfterCommit` | Direct (non-outbox) OMS notification POST (e.g. `STOCK_UPDATE`) | sends inline |
| `service/ReceivingService.java` · `printAfterCommit` | CUPS label print after a successful receive; print failure is logged, never rolls back | none — registers unconditionally |
| `service/BillofladingService.java` · `reportChildrenWithoutPosition` | SBDEV-4068 WARN + `wms2.bol.child_without_position` counter for unit loads shipped with no BOL position | runs inline |
| `service/BillofladingService.java` · `reportPendingReversalsOnShippedPallets` | Service Log row (receiver OPS) for pallets shipped with pending reversals | WARN only, no row |
| `service/BolOmsNotificationService.java` · `requeue` | INFO log + `wms2.outbox.requeued` counter, so a requeue whose commit fails is not counted | none |
| `service/ClubRunJobService.java` · `kickAfterCommit` | Hands the club-run claim task to the worker pool once the submit row is visible | kicks inline |
| `service/ReplenishmentMaintenanceTrigger.java` · `requestForItem` (+ the SBDEV-3755 variant) | Deferred, per-transaction de-duplicated replenishment recalc per item; re-sets `TenantContext` in the callback | runs now |

> **Connection held during `afterCommit`: MEASURED, held (2026-11-11, [SBDEV-4108](https://app.clickup.com/t/868mv915x) B).**
> No `hibernate.connection.handling_mode` override exists, so Spring's default
> `DELAYED_ACQUISITION_AND_HOLD` applies and `triggerAfterCommit` runs before
> `cleanupAfterCompletion` closes the EntityManager. A slow callback — the OMS POST above in particular —
> keeps the tenant JDBC connection checked out for its whole duration.
> Probe: `TenantConnectionReleasedBeforeAfterCommitIT` (Testcontainers, the app's real tenant EMF and
> `tenantTransactionManager`). Two instruments, both with a positive control taken inside the transaction:
> the transaction's `java.sql.Connection` is **not closed** inside `afterCommit` (`isClosed()=false`), and its
> backend pid is **still in `pg_stat_activity`**, read over a separate connection. Output:
> `insideTx[closed=false alive=true] afterCommit[closed=false alive=true]`.
> Instrument limit: the IT routing datasource hands out raw `DriverManager` connections, not Hikari, so
> "returned" was observed as "closed". Hibernate's handling mode, not the pool, decides when the connection
> is given back, so the result carries over to Hikari. Do not assume an `afterCommit` body is connection-free.
> The fix shape is still open on SBDEV-4108. SBDEV-4108 A moved `transferStock`'s CUPS print into
> `afterCommit`; that releases the row locks, but the connection is still held during the print.

> **2026-11-11 (transaction audit, `3-Resources/reports/261111-wms2-transaction-audit.md`):** rebuilt
> from the grep again. `MobileReplenishService` no longer registers anything (0 hits for
> `registerSynchronization` / `scheduleRefillAfterCommit`) and is removed; five live sites were missing
> and are added; the `ReceivingService` row was mislabelled ("post-commit audit") — the site is a
> post-commit label print.

*Derive this list, do not trust a copy of it:*
`grep -rn "registerSynchronization" src/main/java` *and discard the hits that are comment lines —
after SBDEV-3267 most of them are. Blind spot: it finds the direct*
`TransactionSynchronizationManager` *calls only, not a deferral routed through a helper.*

> **SBDEV-3418 (2026-09-22):** this table had rotted to the point of being actively misleading and
> has been rebuilt from a grep rather than corrected row by row. Of its six rows, **four named sites
> that no longer register anything** — `ParcelMonitorViewService`, `MobilePickingService` and
> `MobileTruckLoadingService` retain only SBDEV-3267's explanatory *comments* at those places, and
> `PickingorderBusinessService` has had no such call at all — and the two real rows
> (`OmsNotificationService`, `ReceivingService`) both had line numbers off by 29 and 92. Meanwhile
> `MobileReplenishService`, which does register one, was missing entirely. The cause is SBDEV-3267
> de-nesting the double deferrals without updating this map; the same rot was found the same day in
> `MobileReplenishService`'s own javadoc, which justified its else-branch by listing "six other
> sites" with a shape that only one class still had. Line numbers are dropped deliberately: they
> were wrong on every row that survived, and they are what made the stale rows look authoritative.

> **SBDEV-3398 (2026-09-17):** the `MobilePalletizingService` row is gone, not moved. That site had
> already been de-nested by SBDEV-3267 (`sendAfterCommit` defers internally, so the outer
> `registerSynchronization` made it a DOUBLE deferral and the inner one was discarded unseen), and
> SBDEV-3398 removed the last reference — neither `MobilePalletizingService` nor the new
> `MobilePalletizeWriteService` registers a synchronization. The notification now runs in a plainly
> non-transactional caller *after* the transactional method returns, which is why that class must
> stay un-annotated: annotating it flips `sendAfterCommit` to its callback branch with no test
> failing.

Programmatic transactions **are** used (corrected 2026-11-28; this line used to say none were). `TransactionTemplate` appears in three classes on `origin/develop` @ `6f7d5f7d`: `service/mobile/MobilePickingService.java:93-95` (`claimTx`, `finalizeTx`, `releaseTx` — SBDEV-2237, see the 2026-05-15 log row), `service/ReplenishmentMaintenanceTrigger.java:75,80` (`requiresNew`, tenant manager — one of §7's 2 programmatic `REQUIRES_NEW` sites), and `landlord/service/TenantWarehouseProvisioningService.java:119,135` (`landlordTransaction`, landlord manager). None registers a post-commit synchronization. Direct `PlatformTransactionManager.getTransaction()` is not used.

---

## 7. `REQUIRES_NEW` Inventory (39 sites: 37 annotations + 2 programmatic)

> **Re-derived 2026-11-28 against `origin/develop` @ `6f7d5f7d`** (verify-docs §7/§8 pass). The previous table
> (header "29 sites") had drifted badly: 7 of its method names no longer exist (`ReplenishGeneratorService`'s
> three `createReplenishOrder*`, `ReplenishOrderJobService.processReplenishOrderRequest` / `processReplenishOrder`
> / `callReceiveDispatch` / `executeReplenishTask`), one row (`streamOrderPositionsForEach`) is `readOnly = true`,
> not `REQUIRES_NEW`, `mergeOrders` is now `mergePickingOrders`, and the `MessageService` row described a defect SBDEV-3674 has since fixed. Two
> instruments, both over `src/main/java`, comments excluded: **(a)** a parser that walks every `@Transactional(...)`
> annotation with balanced parentheses (so multi-line annotations count once) and names the following method —
> **37** carrying `REQUIRES_NEW`; **(b)** `git grep -n "Propagation\.REQUIRES_NEW"` minus `*`/`//` lines — **37**
> lines, one per annotation. Programmatic sites: `git grep PROPAGATION_REQUIRES_NEW` — **2**
> (`TransactionTemplate.setPropagationBehavior`). No class-level `REQUIRES_NEW`; no `isolation =` attribute
> anywhere (0 hits). Line numbers are the annotation's first line.

`REQUIRES_NEW` now spans more than the job-step pattern: scheduled-job services (replenish, release, outbox,
message cleanup, club-run claim), sequence allocation, the service log, the inventory-record export, REST
idempotency, the BOL-OMS chunk verdict, replenishment generation / FLA destination assignment, and two
programmatic `TransactionTemplate`s. The shared reason is unchanged: each inner unit must commit (or roll back)
independently of whatever the caller holds. ⚠ An annotation only applies when the call crosses the Spring proxy;
self-invocation is policed by the ArchUnit rail `SelfInvokedTransactionalArchTest` (exists at develop; not
re-run on this pass), not by this table.

> **SBDEV-2381 (2026-06-01) — MANDATORY enqueue sites (NOT REQUIRES_NEW, so not in the table below):** `CustomerorderBatchService.finalizeClubLine` (`@Transactional("tenantTransactionManager")`, invoked via the `self.*` CGLIB proxy per the 2026-05-21 self-invocation fix) now performs **up to 3 `outboxService.enqueue` calls per club CO** (RELEASE/STARTED/FINISHED) inside its own tenant transaction. `OutboxService.enqueue` uses MANDATORY propagation, so it **joins** the finalize tx — a failed enqueue rolls the whole finalize back (atomic transactional outbox). These are new in-tx write sites; the former non-transactional Phase-4 fire-and-forget OMS calls in `runClubLine` are gone. (Same MANDATORY-join semantics as `BillofladingService.closeBOL`'s enqueue.) REQUIRES_NEW count is unchanged. *(Not re-verified on the 2026-11-28 pass — outside the REQUIRES_NEW census.)*

All annotation rows are `value = "tenantTransactionManager"`. Paths are under `src/main/java/net/aim_ai/wms/`.

| File | Line | Method | Extra attributes / note |
|---|---|---|---|
| `service/BolOmsChunkResultService.java` | 201 | `recordSyncAnswer` | `rollbackFor = Exception.class`. Records OMS's 2xx answer to one `ORDER_BATCH_SHIPPED` outbox row |
| `service/ClubRunJobClaimService.java` | 39 | `claimNext` | `rollbackFor = {BusinessException, FacadeException}`. Club-run job lease claim (`ClubRunJobRepository.claimNext`, `FOR UPDATE SKIP LOCKED`) |
| `service/ClubRunJobClaimService.java` | 60 | `abandon` | same `rollbackFor`. Fenced; leaves the job RUNNING for a later claim |
| `service/ClubRunJobClaimService.java` | 70 | `markStuck` | same `rollbackFor` |
| `service/InventoryRecordService.java` | 34 | `createEntity` | SBDEV-2219 — escapes outer `readOnly=true` tx in `WarehouseStockReportService.streamStockCount`; without REQUIRES_NEW, Postgres rejects every per-row INSERT |
| `service/InventoryRecordService.java` | 56 | `createEntitiesBulk` | SBDEV-2228 Fix C — bulk-insert variant; same rationale |
| `service/InventoryRecordService.java` | 68 | `deleteEntitiesBulk` | SBDEV-4110 #3 — removes rows a failed stock-summary export committed |
| `service/MessageService.java` | 110 | `createServiceLog` | ✅ **Now effective on the `createMessage` path (SBDEV-3674 fix on develop).** Both `createMessage` overloads call `self.createServiceLog(...)` through a `@Lazy @Autowired MessageService self` proxy (`MessageService.java`self` is the `@Lazy` field at `:79-81`; the calls through it are in the overloads at `:100-108`), pinned by `ServiceLogPropagationIT` and `SelfInvokedTransactionalArchTest`. Pre-fix measurement kept for history: 402 of 3,403 allocated `WEBSERVICE_MESSAGE` sequence numbers on Hydra PRD had no surviving `message` row. The row previously warned "INERT ON 37 OF 39 CALL SITES" — that described the pre-fix code and is superseded. Sibling `createServiceLogInCallerTx` (`:124`) is MANDATORY, for audit rows that must commit with the caller |
| `service/OutboxService.java` | 87 | `markSent` | SBDEV-2221 / SBDEV-4110 — per-row outcome commit, fenced native UPDATE ✓ merged(SBDEV-4110: #667 736b6f4b, 2026-11-12) |
| `service/OutboxService.java` | 93 | `markRetry` | SBDEV-2221 / SBDEV-4110 — per-row retry with backoff, fenced ✓ merged(SBDEV-4110: #667 736b6f4b, 2026-11-12) |
| `service/OutboxService.java` | 102 | `markTerminal` | SBDEV-2221 / SBDEV-4110 — per-row terminal failure, fenced ✓ merged(SBDEV-4110: #667 736b6f4b, 2026-11-12) |
| `service/OutboxService.java` | 112 | `linkServiceLog` | SBDEV-3672 Fix B-1 — links a dispatch attempt's service-log row onto its outbox row; best-effort |
| `service/OutboxService.java` | 129 | `reclaimStaleInFlight` | SBDEV-2221 Phase 0 — crashed `IN_FLIGHT` → `FAILED_RETRY` |
| `service/OutboxService.java` | 144 | `claimDueBatch` | SBDEV-2221 Phase 1 — `FOR UPDATE SKIP LOCKED` claim, commits before the Phase-2 HTTP POST |
| `service/PickingOrderMergeService.java` | 45 | `mergePickingOrders` | — (was listed as `mergeOrders`) |
| `service/ReplenishGeneratorService.java` | 117 | `refillSingleFixedLocation` | `rollbackFor = {FacadeException, BusinessException}` |
| `service/ReplenishGeneratorService.java` | 218 | `calculateOrder(Long, BigDecimal, Long, Integer)` | same `rollbackFor`; delegates to the 5-arg overload |
| `service/ReplenishGeneratorService.java` | 227 | `calculateOrder(…, boolean automatic)` | same `rollbackFor`. SBDEV-4031 Fix C — automatic creates lock the FLA (`lockIdByItemdataIdAndLocation`) inside this tx before the insert |
| `service/ReplenishorderService.java` | 484 | `assignFixedDestination` | `rollbackFor = {BusinessException, FacadeException}`. SBDEV-4031 Fix E — R3, one tx per order via self-proxy |
| `service/RestIdempotencyService.java` | 268 | `persistResponse` | `rollbackFor = {BusinessException, FacadeException}`. SBDEV-2222 — dedup row commits independently of the handler |
| `service/SequenceTransactionService.java` | 23 | `getNextSequenceNumber` | — |
| `service/SequenceTransactionService.java` | 57 | `advanceTo` | SBDEV-4050 — moves a sequence forward past already-used numbers; never backwards |
| `service/job/MessageCleanupBatchService.java` | 45 | `moveOnce` | SBDEV-2220 / ✓ merged(SBDEV-4095: #660 df30fa62, 2026-11-11) — per-batch archive+delete in one statement (`MessageRepository.moveExpiredToArchive`). (`countExpiredRetained` at `:55` is `readOnly = true`, not REQUIRES_NEW) |
| `service/job/OutboxDispatchService.java` | 178 | `cleanupSent` | SBDEV-2221 — per-tenant bulk DELETE of old `SENT` rows |
| `service/job/ReleaseOrderJobService.java` | 132 | `releaseOrder` | `rollbackFor = {BusinessException, FacadeException}`. Per-order commit under `streamOrderPositionsForEach`'s `readOnly = true` cursor tx (`:946` — that method is **not** REQUIRES_NEW; it was wrongly listed as a row before) |
| `service/job/ReleaseOrderJobService.java` | 969 | `markClientHasNoSection` | SBDEV-2961 — second inner committer under the `readOnly` cursor tx; a REQUIRED write there would vanish unflushed or raise `25006` |
| `service/job/ReleaseOrderJobService.java` | 992 | `releaseDueFutureTransferOrders` | SBDEV-2945 — transfer orders `FUTURE_PICKING_DATE` → `RAW`, positions first |
| `service/job/ReplenishOrderJobService.java` | 81 | `deleteEmptyFixAssignmentWithoutStockToReplenish` | — |
| `service/job/ReplenishOrderJobService.java` | 101 | `generateReplenishmentForItemDataWithoutFixedAssignment` | — |
| `service/job/ReplenishOrderJobService.java` | 115 | `generateReplenishmentForItemDataWithFixedAssignment` | — |
| `service/job/ReplenishOrderJobService.java` | 212 | `triggerRegularReplenishment` | — |
| `service/job/ReplenishOrderJobService.java` | 241 | `updateReplenishmentOrderPriority` | — |
| `service/job/ReplenishOrderJobService.java` | 258 | `updateReplenishmentOrderPriorityBulk` | — |
| `service/job/ReplenishOrderJobService.java` | 271 | `resetReplenishmentOrderPriorityBulk` | — |
| `service/job/ReplenishOrderJobService.java` | 296 | `refillFixedLocationAssignment` | `rollbackFor = {FacadeException, BusinessException}` |
| `service/job/ReplenishOrderJobService.java` | 309 | `releaseExpiredClaim` | SBDEV-3626 Fix G — releases one abandoned handheld claim, re-checked under the row lock |
| `service/job/ReplenishOrderJobService.java` | 324 | `cancelReplenishmentOrder(long)` | locks the order (`findByIdForUpdate`) before delegating to `ReplenishorderService.cancelReplenishmentOrder` |
| **Programmatic** | | | |
| `service/ReplenishmentMaintenanceTrigger.java` | 81 (use `:187`) | `requiresNew` `TransactionTemplate` | SBDEV-3286 — runs `recalculateForItem` after the caller commits, in its own tx |
| `service/mobile/MobilePickingService.java` | 160 (use `:443`) | `releaseTx` → `releaseClaimQuietly` (`:441`, private) | SBDEV-2237 — compensating RESERVED→PROCESSABLE reset. Now a programmatic template, not an annotation |

None uses a non-default isolation level — everything relies on PostgreSQL's `READ_COMMITTED` (`git grep "isolation\s*="` over `src/main/java`: 0; parser: 0 of the 292 non-comment `@Transactional` annotations (282 with arguments + 10 bare; an earlier parser pass said 290) carry `isolation`).

---

> **SBDEV-2732 (2026-08-10, wms2-api PR #139 — MERGED 2026-08-11) — two more MANDATORY sites, and
> `REQUIRES_NEW` is UNCHANGED at 28.** Verified: the branch adds zero `REQUIRES_NEW` (the only match in
> the diff is prose describing MANDATORY as the anti-`REQUIRES_NEW` device).
>
> - **`PutawayDestinationResolver.resolve`** — `@Transactional("tenantTransactionManager", propagation = MANDATORY)`.
>   Deliberately structural rather than defensive: it makes it *impossible* to call the resolver outside
>   a caller's transaction, so no future caller can reach for `REQUIRES_NEW` and reintroduce the
>   SBDEV-2232 deadlock class. The consequence is that **no controller may call it** — there is zero
>   `@Transactional` under `controller/`, so a direct call raises `IllegalTransactionStateException` (a
>   bare `RuntimeException`) on **every** request. Controllers go through
>   `PutawayDestinationQueryService`, a `readOnly = true` facade that supplies the transaction.
> - **`PutawayConfigAuditService.record`** — MANDATORY, copied from `CancellationLogService.recordCancellation`:
>   the audit row commits with the configuration change or not at all.
>
> Consequence worth knowing: MANDATORY **cannot be called from a Spring Data REST `@HandleBefore*`
> method**, which fires outside any transaction. That is why the HAL channel splits — `Before`
> validates, `After` audits — and why the audit there does *not* get the atomic guarantee the typed
> writers have (the SDR save has already committed by then).

---

## 8. Locking Strategy

### 8.1 Optimistic — `@Version` fields (6)

Re-derived 2026-11-28 at `6f7d5f7d`: (a) comment-stripped scan for `@Version` over `src/main/java` — 6; (b) `git grep "@Version\b"` minus comment lines — 6. Was "(2)".

- **`AbstractBaseEntity.version`** — `model/AbstractBaseEntity.java:40` (`@MappedSuperclass`). ⚠ **Not every tenant entity inherits it** (corrected 2026-11-28): of 74 `@Entity` classes, 44 extend `AbstractBaseEntity`. The 30 that do not include the landlord entities, the `*View` read models, the user/group/role join tables, `RestIdempotency`, `ClubRunJob` (`@Immutable`) and `BillofladingOmsChunkResult` — none of those has optimistic locking unless listed below.
- **`LosSequencenumber.version`** — `model/LosSequencenumber.java:18`, standalone; combined with the pessimistic `findByClassnameForUpdate` (§8.2).
- **`CustomerorderCancellationLog.version`** — `model/CustomerorderCancellationLog.java:22`, standalone; the table also has the pessimistic `findPendingReversalsForUpdateByCustomerorderId` (§8.2).
- **`ManualEntryOverride.version`** — `model/ManualEntryOverride.java:49`, standalone.
- **`OutboxMessage.version`** — `model/OutboxMessage.java:108`, standalone; per its javadoc (`:34`) it stops a stale dispatcher overwriting a re-claimed row.
- **`PutawayConfigAudit.version`** — `model/PutawayConfigAudit.java:32`, standalone.

### 8.2 Pessimistic — `@Lock(PESSIMISTIC_WRITE)` repository methods (24)

Re-derived 2026-11-28 at `6f7d5f7d` (was "(12)" with 13 rows, and the timeout note below already said 15). Two instruments over `src/main/java`, comments excluded: (a) a scanner matching `@Lock(...)` and its `LockModeType` — **24, all `PESSIMISTIC_WRITE`**; (b) `git grep -n "@Lock("` minus comment lines — **24**. 14 repositories. Line = the `@Lock` line, all under `repo/jpa/`.

| Repository | Line | Method | Rows |
|---|---|---|---|
| `AdviceRepository` | 30 | `findByIdForUpdate` | 1 — SBDEV-4107, taken FIRST by receiving (§8.7) |
| `AdvicepositionRepository` | 29 | `findByIdForUpdate` | 1 |
| `BillofladingRepository` | 32 | `findByIdForUpdate` | 1 — carried a 5s hint until SBDEV-3250 removed it as inert |
| `CustomerorderBatchRepository` | 37 | `findByIdForUpdate` | 1 — carried a 5s hint until SBDEV-3250 |
| `CustomerorderCancellationLogRepository` | 54 | `findPendingReversalsForUpdateByCustomerorderId` | multi |
| `CustomerorderPositionRepository` | 32 | `findByOrderIdForUpdate` | multi — sibling-read lock in `confirmPick`/`finishPickingOrder` (SBDEV-2223) |
| `CustomerorderPositionRepository` | 43 | `findByIdForUpdate` | 1 |
| `CustomerorderRepository` | 35 | `findByIdForUpdate` | 1 |
| `FixLocationAssignmentRepository` | 69 | `findByIdForUpdate` | 1 — SBDEV-4031 (§8.5) |
| `FixLocationAssignmentRepository` | 78 | `lockIdByItemdataIdAndLocation` | scalar id — SBDEV-4031 |
| `FixLocationAssignmentRepository` | 84 | `lockIdByItemdataId` | scalar id — SBDEV-4031 |
| `LocationRepository` | 125 | `findByIdForUpdate` | 1 |
| `LocationRepository` | 139 | `lockById` | scalar id — staging-lane / FLA lock (§8.7) |
| `LocationRepository` | 204 | `getAvailableTransferLanesForUpdate` | multi — every available transfer lane |
| `LosSequencenumberRepository` | 25 | `findByClassnameForUpdate` | 1 (+ `@Version`, §8.1) |
| `PickingorderRepository` | 41 | `findByIdForUpdate` | 1 — carried a 1s hint (SBDEV-2237) until SBDEV-3250 |
| `PickingorderRepository` | 60 | `findAllByIdForUpdate` | multi |
| `ReplenishorderRepository` | 29 | `findByIdForUpdate` | 1 |
| `StockunitRepository` | 73 | `findByIdForUpdate` | 1 |
| `StockunitRepository` | 118 | `findByIdForUpdateSkipLocked` | 1, `lock.timeout = -2` → `SKIP LOCKED` (SBDEV-3637, §8.5) |
| `UnitloadRepository` | 33 | `findByIdForUpdate` | 1 |
| `UnitloadRepository` | 103 | `lockIdsForUpdateOrderById` | multi, id-ordered |
| `UnitloadRepository` | 118 | `lockChildIdsForUpdateOrderById` | multi, id-ordered |
| `UnitloadRepository` | 167 | `findByLabelidForUpdate` | 1 (by `uq_unitload_labelid`) |

**Row locks NOT taken through `@Lock`** (not counted above):
- **6 native locking queries** — `git grep -i -E "for (no key )?update|for (key )?share"` over `src/main/java`, comments excluded: `BillofladingOmsChunkResultRepository:71` (`lockForUpdate`, `FOR UPDATE`), `ClubRunJobRepository:63` (`claimNext`, `FOR UPDATE SKIP LOCKED` in an UPDATE subquery), `OutboxMessageRepository:56` (`FOR UPDATE SKIP LOCKED`), `PickingorderRepository:115` (`FOR NO KEY UPDATE SKIP LOCKED`), `StockunitRepository:322` (`getStockUnitsByItemDataIdForUpdate`, `FOR UPDATE OF stockunit`, multi-row, `ORDER BY amount DESC`), `UnitloadRepository:538` (`FOR UPDATE SKIP LOCKED`). No `FOR SHARE` anywhere.
- **`LockReads`** (`service/LockReads.java:103/108/164/172`) — `EntityManager` lock-mode query + `refresh(…, PESSIMISTIC_WRITE)`; a scalar lock plus refresh, used where the row may already be managed (the SBDEV-3244 upgrade trap). It wraps the repository locks above rather than adding new lock targets.
- ⚠ `LockTimeoutHibernateJpaDialect`'s own census javadoc (`landlord/config/LockTimeoutHibernateJpaDialect.java:29-45`) still says "15 … (16 by 2026-10-09)" `@Lock` methods and "4 native row-locking queries"; at develop those are 24 and 6. Code-comment drift, not a behaviour change — proposed, not fixed here.

No `PESSIMISTIC_READ` / `PESSIMISTIC_FORCE_INCREMENT` / `OPTIMISTIC_FORCE_INCREMENT` anywhere (0 non-comment hits, 2026-11-28) — all `@Lock` sites take a write lock, which §8.6/§8.7 record Hibernate rendering as `FOR NO KEY UPDATE` on PostgreSQL.

> ⚠ **CORRECTED 2026-09-07 (SBDEV-3250).** This paragraph used to read "`CustomerorderBatch` and
> `Billoflading` bound their wait to 5s; `PickingorderRepository.findByIdForUpdate` bounds to 1s". **None of
> those hints bounded anything.** Hibernate's `PostgreSQLDialect.withTimeout(String,int)` translates only
> `0` (`NO_WAIT`) and `-2` (`SKIP_LOCKED`) and returns the lock clause unchanged for every other value;
> `PostgreSQLDialect.supportsWait()` returns `false`; and the literal `lock_timeout` appears in zero
> hibernate-core classes, so Hibernate never issued the GUC either. Measured behaviourally too: a move
> waited **30.92 s** on an in-flight pick and then succeeded. Every one of these waits was unbounded.
> Bounds now come from `LockTimeoutHibernateJpaDialect`, which issues `SET LOCAL lock_timeout`
> (`wms.tenant.lock-timeout-ms`, default **3000 ms** — `application.properties` and `TenantDatabaseConfig` `@Value("${wms.tenant.lock-timeout-ms:3000}")`; corrected 2026-11-06, the 10 s figure was stale) when a tenant transaction begins — so the bound applies to
> **all 24** `@Lock(PESSIMISTIC_WRITE)` methods in this section (15 when written; re-counted 2026-11-28), not the three that used to advertise one.

### 8.3 Retry — `OptimisticLockRetry` utility (DELETED 2026-09-17, SBDEV-3398)

**This utility no longer exists.** `net/aim_ai/wms/util/OptimisticLockRetry.java` and both of its test
classes were deleted; `git grep OptimisticLockRetry` over `src/` returns only 2 prose mentions (`MobilePalletizeWriteService.java:685` javadoc, `MobilePalletizingServiceUnitTest.java:1038` comment) — no code (re-checked 2026-11-28). The section is kept
rather than removed because the reasoning is the part worth carrying forward, and because two
archived plans still cite it.

**What it was:** catch `ObjectOptimisticLockingFailureException | StaleObjectStateException`, re-read
inside the lambda, up to 3 retries with `100ms × attempt` backoff, `OptimisticLockRetryException` on
give-up.

**Why it went.** Its own javadoc named the precondition for its correctness: *"use this only where
each invocation runs in a fresh transaction — as `MobilePalletizingService` does, having no
`@Transactional` anywhere in the class."* SBDEV-3398 gave that class a transaction boundary and
`PESSIMISTIC_WRITE` row locks, which falsifies the precondition and makes the retry both unnecessary
and unsafe:

- **Unnecessary** — the order row is now held under a lock from before its state is read until after
  it is written, so no other session can interleave and there is nothing to retry.
- **Unsafe** — inside an open transaction, Hibernate has already marked the session rollback-only by
  the time it raises that exception, so a retry loop would spin on a transaction that can only ever
  roll back. That is precisely why the earlier `PickingorderBusinessService.confirmPick` and
  `UnitloadBusinessService.transferUnitLoadToLocation` call sites were removed as inert in 2026-06.

The utility therefore reached **zero** consumers and was deleted rather than left as a trap for the
next author to reach for.

⚠ **Supersession, recorded because two archived decisions would otherwise sit in open conflict.**
Archived plan `260610-wms2-multi-replica-hardening` Phase A explicitly REJECTED *"delete
`OptimisticLockRetry` entirely"*, and its stated reason was that `scanPallet` is non-transactional.
SBDEV-3398 removes that premise, so the reversal is valid — but do not read the archived plan as
still-current guidance.

**What replaced the protection, which is not the same as deleting it.** The retry's lambda contained a
re-fetch *and a re-check* of the state guard against the fresh instance — the only lost-update
protection on that path. Both survive, in stronger form:
`MobilePalletizeWriteService.advanceOrderToPalletized` (`:697`) re-checks `state < PALLETIZED` on the
pessimistically-locked instance before writing. Pinned by
`unit/service/mobile/MobilePalletizeFirstTouchInvariantUnitTest` (AC-11).

**Still true and still load-bearing:** a retry is only ever meaningful OUTSIDE an open transaction. If
one is ever reintroduced, that constraint is the first thing to check.

Not used: `@Retryable` / `@Recover` from Spring Retry (0 hits in `src/`, 2026-11-28).

### 8.4 Controller-layer handling

- `PickingController` (`controller/mobile/PickingController.java:74-77` for the first endpoint; the same pair recurs at `:141/143`, `:166/168`, `:191/193`, `:216/218`, `:264/268`, `:298/300`, `:323/325`, `:364/366`) catches both `ObjectOptimisticLockingFailureException` and `PessimisticLockingFailureException` per-endpoint and returns a "please try again" error.
- Global fallback: `exceptions/RestExceptionHandler.java:422` maps `ObjectOptimisticLockingFailureException`, and `:431` maps `PessimisticLockingFailureException`, each to a **409** `ProblemDetail` (line was `:125`; moved, re-read 2026-11-28).

### 8.5 Multi-UL replenish lock order (SBDEV-3605)

`MobileReplenishService.fulfillMultipleUnitLoadsTx` (`POST /v3/replenish/multi-unitloads`) takes multiple `Stockunit` locks in one call, so its ordering is worth recording alongside §8.2's per-repository list.

⚠ **Step order corrected — SBDEV-3605, Nam approved 2026-09-30, commit `6a4a1bd3` (branch HEAD `d6fa6821`).** An earlier revision of this entry had the method lock every SU before assigning the destination. It now assigns the destination right after the template lock and the empty-UL guard, BEFORE any SU is resolved or locked — because destination assignment can itself take locks (see the landmine below), and those need to happen while only the template is held, not interleaved with the SU lock set.

- **Lock order.** The template `Replenishorder` is locked FIRST — `replenishorderRepository.findByIdForUpdate(orderId)` — before any `Stockunit` is touched: *"the transaction starts at the self. call and open-in-view is off... Taking it before any SU lock serialises this path with redirectSource, which also locks the order first, and removes the SU-then-order ABBA against the cron"* (`MobileReplenishService.java:944-946`; the template lock itself is `lockOrder` → `replenishorderRepository.findByIdForUpdate` at `:686`. SBDEV-3626 Fix E added a claimed-by-another-user refusal right after it, and the RE-GUARD is now commented as satisfied by the order lock alone since SBDEV-3286). Next, `assignDestinationForMultiUnitLoads` runs holding only that lock (see landmine below), followed by a RE-GUARD of the template's state (maintenance triggered by destination assignment may have finished or cancelled it — the step-1 guard alone is stale by this point). Only then are the scanned unit loads' SU ids resolved **unlocked** (an id-only projection query, no entity read; the own-SU preference reads the template's `stockunitId` as of AFTER destination assignment, not as of request start) — and only after every id is known does the method lock the whole set — the old SU (if any) plus every scanned SU — in **one ascending pass** (`TreeSet<Long>` → `findByIdForUpdate` per id), so each lock is that row's first touch **unless step 3 below already read the same row**, in which case it is a version-checked upgrade (the SBDEV-3244 pattern) that fails closed as a stale-object 409 if that row changed underneath it.
- **RETIRED by SBDEV-3286 (2026-10-08) — kept for history.** Producers now request maintenance through `ReplenishmentMaintenanceTrigger`, which runs `recalculateForItem` only after the caller commits, in its own `REQUIRES_NEW` transaction; nothing below happens inside this transaction any more. **Landmine (historical) — destination assignment could lock OTHER orders and SUs while only the template lock was held.** `assignDestinationForMultiUnitLoads` → `fixLocationAssignmentService.createFixedLocationAssignment` (when the destination's FLA is absent) → `triggerReplenishmentMaintenance` → `ReplenishmentOrderMaintenanceService.recalculateForItem`, all **synchronously inside this same transaction** (`recalculateForItem` is `@Transactional(REQUIRED)`, so it joins rather than opening a new one). `recalculateForItem` enumerates every other `PROCESSABLE` `Replenishorder` on the **same itemdataId** (`findIdsByStateAndItemdataId`) and, per order, `recalculateOrder` → `findByIdForUpdate`s that order and (via `ensureValidSource`/`redirectSource`) its source `Stockunit`. So a multi-UL replenish on an item whose destination needs a fresh FLA can, before it has locked a single `Stockunit` of its own, lock every other open replenish order of that item and their source SUs — a materially larger lock footprint than the template-then-scanned-SUs picture the lock-order bullet above describes in isolation. This is not new contention logic (the same `recalculateForItem` chain already ran from other callers, e.g. `StockunitService.transferStock` — see `ReplenishmentOrderMaintenanceService.java:184-190` — ref moved from `:140-141`, re-read 2026-11-28); what's new is that it can now fire from inside THIS method, ahead of the SU lock set.
- **SBDEV-3622 lock order for `adjustReservedAmount` — ON `develop` (re-verified 2026-11-28 at `6f7d5f7d`: `StockunitService.java:1311` `lockOwningPickingorders` → `:1318` holders probe → `:1324` `findByIdForUpdate` per holder → `:1339` SU `findByIdForUpdate` → `:1350` re-probe; `StockUnitController.java:444-448` maps `PessimisticLockingFailureException` to `RESERVATION_CUT_LOCK_BUSY`; `ReplenishorderRepository.java:215` carries `ORDER BY r.id`).** *(Originally written against branch `bugfix/SBDEV-3622-adjust-reserved-attributes-cut`, unmerged at the time.)* The cut takes locks in the cron's order → SU direction: owning picking orders (`lockOwningPickingorders`) → a probe of the holders (`findHoldersByStateLessThanAndStockunitIdOrderById`, ORDER BY `r.id`) → `findByIdForUpdate` on each holder at most `PROCESSABLE`, ascending id (an order past `PROCESSABLE` is never locked; one found past it on lock refuses `RESERVATION_CUT_ORDER_IN_PROGRESS`) → the SU by `findByIdForUpdate` as its first touch → the probe again; a different set refuses `RESERVATION_CUT_CHANGED`. The controller maps `PessimisticLockingFailureException` (55P03 / 40P01) to `RESERVATION_CUT_LOCK_BUSY`. `findIdsByStateAndItemdataId` now carries `ORDER BY r.id` (code comment: "so recalculateForItem locks an item's orders in the same order as the attributed reserved cut does"), so the landmine above and the cut both lock ascending. **Known bounded residuals (plan §6.1, row 4):** SU-before-order paths remain — ~~the web cancel~~ (2026-11-28: the web cancel `cancelReplenishmentOrderById`, the cron cancel `ReplenishOrderJobService.cancelReplenishmentOrder(long)` and the FLA-delete cancel all lock the order first now — `ReplenishorderService.java:388`, `ReplenishOrderJobService.java:332`, `FixLocationAssignmentService.java:515`; the one caller that was SU-before-order, `UtilRestController.cancelAllNotStartedReplenishmentOrders` (plain `findByStateLessThan`, then the SU lock now at `ReplenishorderService.java:414`, then a detached `@Version` save; it never routed, `UtilRestController` being a `@Service`), was deleted by SBDEV-4227 ✓ merged(SBDEV-4227: #703 650b8679, 2026-11-28), and `CancelReplenishmentOrderCallerAllowlistArchTest` now pins the callers of `cancelReplenishmentOrder(Replenishorder)` to the three order-first ones; `setLockOnHold` → joined `recalculateForItem`, and `recalculateForItem` holding an order and SU then reaching a redirect target's order. Each can deadlock with the cut; PostgreSQL detects it or the global `lock_timeout` (SBDEV-3250; `wms.tenant.lock-timeout-ms=3000`, i.e. 3000 ms, not 5 s — corrected by SBDEV-4031 F5) bounds it. The loser is the cut (`RESERVATION_CUT_LOCK_BUSY`), the per-order cron (retries next cycle) or, in a joined `recalculateForItem`, another operator's action (rethrown, nothing retries it).
- **SBDEV-3755 lock order on the move path (SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f)).** Move Unit Load (`syncForMovedStockUnit` / `reassignOrCancelForMovedStockUnit`) now acts on every active order bound to the moved stock unit, not one (several coexist since SBDEV-3622). Per stock unit the order is: holders PROJECTION (no entity, no lock) → refusal on a projected `>= STARTED` holder, still with no lock (this removes the wait on a STARTED holder that a replen finish may hold, the UL↔order ABBA) → `findByIdForUpdate` on each holder in ASCENDING id order → re-check under lock → the stock unit locked ONCE after all orders (`LockReads.forUpdate`) on the maintenance branch. That is orders ascending, then the SU: the same direction as the attributed cut and the cron. The implementation is `MovedStockUnitHolders.lockForMove`. `StockunitBusinessService.transferStockToUnitLoad` is the opposite case and must stay so: it already holds the source SU when the replen-hold displacement guard runs, so it reads the same holders projection UNDER the SU lock and never locks an order (a refusal does a plain `findById` only after deciding to refuse). Locking an order there would invert order → SU. That is why `StockunitBusinessServiceReplenLockFenceArchTest` (rail A14) exists: the test fails if `StockunitBusinessService` calls anything on `ReplenishorderRepository` other than the holders projection and `findById`, or reaches it by method reference. Verified by reading those files in the SBDEV-3755 worktree; the ArchUnit rule text is in the test's `@DisplayName`s (A14 RAIL cases). **Re-verified on `develop` 2026-11-28:** `MovedStockUnitHolders.java:50-83` (projection → pre-lock `findById` refusal → `sorted()` ids → `findByIdForUpdate` → re-check), `ReplenishmentOrderMaintenanceService.java:284` calls it and `:300` takes the SU via `LockReads.forUpdate`; `StockunitBusinessService.java:420` reads the holders projection under the SU lock (`:277`) and `:556` refuses via plain `findById`; `StockunitBusinessServiceReplenLockFenceArchTest` exists (not re-run). **Not ordered: ACROSS stock units within one move.** `processTransfer` walks `stockunitRepository.findByUnitloadId(...)`, a derived query with no `ORDER BY`. The SU → order edges between a unit load's stock units are therefore taken in unspecified order. PostgreSQL detects a resulting cycle (40P01); it does not hang. Tracked as [SBDEV-3787](https://app.clickup.com/t/868mhwphf), first proposed as SBDEV-3637 P-1 and SBDEV-3755 P-2. Still true 2026-11-28: `UnitloadBusinessService.java:536` iterates `stockunitRepository.findByUnitloadId(...)` (`StockunitRepository.java:127`, derived, no `ORDER BY`).
- **SBDEV-4031 — the FLA row is the lock object for destination decisions** ✓ merged(SBDEV-4031: #637 65444c6b, 2026-11-07). Every path that decides or clears an order's destination from a `FixLocationAssignment` locks that FLA row first: `deleteByUser`/`delete(Long)` and `move` (entity `findByIdForUpdate`, first touch), `calculateOrder` for automatic orders (`lockIdByItemdataIdAndLocation`, gone → no order), `recalculateOrder` (scalar `lockIdByItemdataId` behind a destination-null hint, before the order lock), `recalculateForItem` (once, before the loop) and R3 `assignFixedDestination` (one `REQUIRES_NEW` tx per order). House order: **FLA → owning Pickingorders → L′ → replenishment orders ascending → SU**. Rules: no path locks the FLA after an order (a stale recalc hint skips alignment instead); the multi-UL confirm path never locks the FLA (would close a cycle with move); scalar `@Lock @Query SELECT f.id` (renders `FOR NO KEY UPDATE`) wherever the persistence context may already hold the FLA (SBDEV-3244 upgrade trap). Under READ COMMITTED a waiter whose FLA was deleted gets empty (scalar locks) or a "Can't find fix assignment" not-found refusal (entity locks: `deleteByUser` returns it to the user, the cron catches it) and stops; only C0 (`lockIdByItemdataIdAndLocation`, keyed on location) also sees a *moved* FLA as empty — the id- and item-keyed locks see the moved row and proceed with its new location. Residual: `move`'s Pickingorder pre-walk is a snapshot; a pick line committed during the move can close a cycle with a concurrent transfer, resolved by PostgreSQL 40P01 with no data loss. **Re-verified on `develop` 2026-11-28 (anchors only):** FLA `findByIdForUpdate` first in `move` (`FixLocationAssignmentService.java:165`), `delete(Long)` (`:414`), `deleteByUser` (`:494`); `lockIdByItemdataIdAndLocation` in automatic `calculateOrder` (`ReplenishGeneratorService.java:233-234`); `lockIdByItemdataId` in `recalculateForItem` before its loop (`ReplenishmentOrderMaintenanceService.java:170`, loop ids from `:161`) and in `recalculateOrder` (`:359`); `assignFixedDestination` REQUIRES_NEW (`ReplenishorderService.java:485`); no `lockId*`/`*ForUpdate` call inside `MobileReplenishService.assignDestinationForMultiUnitLoads` (`:1074`, window `:1074-1200` read). The 40P01 residual and the READ COMMITTED waiter outcomes were NOT re-derived.
- **Finish-path locks are unchanged.** Once the template (and, for ad-hoc orders, `createOrderFromTemplate`, REQUIRED — joins this transaction) is ready to finish, `finishReplenishmentOrderWithoutRefill` calls `stockunitBusinessService.transferStockToUnitLoad`, which independently locks source `Stockunit`, source `Unitload`, source `Location`, destination `Unitload`, destination `Stockunit` (if one exists) and destination `Location`, all via `LockReads.forUpdate` over their repository's `findByIdForUpdate` (`StockunitBusinessService.java:277-358`, after the owning-Pickingorder lock at `:272`; refs moved from `:202-283`, re-read 2026-11-28). SBDEV-3605 did not touch this path or its own documented lock order (`StockunitBusinessService.java:253-254`: *"Canonical lock order is Pickingorder BEFORE Stockunit/Unitload/..."*).
- **Residual ABBA, bounded.** The order-first lock removes the SU-then-order cycle against the cron for THIS path, but the inverse direction — a cron or another mobile flow that locks a `Stockunit` first and then reaches for the same replenish order — is not eliminated by this fix (plan proposal P-S5S6, not yet implemented). Any resulting wait is bounded by `LockTimeoutHibernateJpaDialect`'s `SET LOCAL lock_timeout` (§8.2, §10 item 4) or by Postgres's own deadlock detector, whichever fires first.
  - **SBDEV-3637 (2026-10-05) narrows ONE edge of this, and the bullet above still stands.** `ReplenishmentOrderMaintenanceService.redirectSource` now acquires its **target** `Stockunit` with the new `StockunitRepository.findByIdForUpdateSkipLocked` (`jakarta.persistence.lock.timeout = -2`, which is the only value besides `0` that `PostgreSQLDialect.withTimeout` translates) whenever that acquisition would DESCEND on the recalc path, and unconditionally on the move path. It does **not** reorder: role order is retained, and the inverting edge declines to WAIT instead. A skipped target returns the new `CONTENDED` outcome — the order is deferred, nothing is written, nothing is released, nothing is cancelled, and a `SBDEV-3637 REDIRECT_CONTENDED` WARN is logged. ⚠ **"All `Stockunit` locks are id-ordered" remains NOT assertable.** The residual set is the rule *every site that takes two or more `Stockunit` row locks in one transaction without comparing their ids, plus every site that takes a `Stockunit` lock before a lock it will also need on another resource type* — which still returns `redirectSource` itself (on both paths), `StockunitBusinessService.transferStockToUnitLoad` `:277`/`:353` (refs moved from `:202`/`:277`, re-read 2026-11-28; role-ordered src-then-dst on same-itemdata rows — a LIVE ABBA against the ascending recalc edge this fix leaves waiting, closable by always-skip-locking that edge and deliberately left open), `ReplenishorderService.cancelReplenishmentOrder` (SU before order row — CLOSED: its last SU-first caller, `UtilRestController.cancelAllNotStartedReplenishmentOrders`, was deleted by SBDEV-4227 ✓ merged(SBDEV-4227: #703 650b8679, 2026-11-28); every remaining caller locks the order first, and `ReplenishmentOrderMaintenanceService.java:700-704` records the cycle as CLOSED by SBDEV-3626), `StockunitRepository.getStockUnitsByItemDataIdForUpdate` (unbounded multi-row `FOR UPDATE` ordered by `amount DESC`), and the two per-position cancel loops `CustomerorderPositionService:198` / `PickingorderBusinessService:702` (refs moved from `:148`/`:566`, re-read 2026-11-28; both now lock their picking orders first, ascending via `TreeSet` + `LockReads`, at `:149` / `:667`, but still take the per-line source `Stockunit` locks in position order).
- **Error order (R7, reverted).** A destination rejection now surfaces before any unit-load/stock error, matching `develop`'s pre-fix order — not the "UL/stock errors first" order an earlier revision of this fix introduced.
- **Failure surface splits in two, and only one half reaches §8.4's 409 handler.** `ReplenishController.multiUnitLoads` (`controller/mobile/ReplenishController.java:256-272`; moved from `:317-334`, re-read 2026-11-28) wraps the call in `try { … } catch (BusinessException e) { … } catch (FacadeException fe) { … }` and, on either, returns `ResponseEntity.ok(errorMap)` — an HTTP **200** carrying `{"errors": [...]}`, not an error status at all. Every checked refusal this fix added or touched goes through this path — `REPLENISH_ALREADY_FINISHED`, `MsgSourceStockNotFound`, `MsgUnitLoadStockAlreadyReserved`, the batch-size 422 is a *different*, earlier failure (bean validation on `@Valid`, before the method body runs). A lock-timeout instead throws the **unchecked** `PessimisticLockingFailureException` (or a subtype), which this controller does not catch, so it propagates to `RestExceptionHandler`'s handler (§8.4) and surfaces as the documented **409**. Do not assume every rejection from this endpoint is an HTTP error — most are a 200 with an `errors` array.

### 8.6 Add-to-pallet writers lock the destination pallet (SBDEV-4047) ✓ merged(SBDEV-4047: #639 0b9704dd, 2026-11-07)

**Why.** `scanGate` locks the pallet at B2 with `FOR NO KEY UPDATE` (Hibernate's `PESSIMISTIC_WRITE` on PostgreSQL). A child joining the pallet updates `unitload.carrierunitload_id`, whose FK takes only `FOR KEY SHARE` on the parent. That does not conflict with NO KEY UPDATE, so a join was never serialised against the scan, and a child committed after B3's id read went to the gate with no `billoflading_position`. Making B2 a full `FOR UPDATE` was rejected: it would block the KEY SHARE of all eight FKs to `unitload(id)` and still miss a joiner whose guard read came first.

**Rule.** A writer that adds a unit load to a pallet locks the **pallet first** (`LockReads.forUpdate`), then judges it. This is the same table order palletize, closeBOL and scanGate use (pallet, then parcels).
- **Move Unit Load, CARRIER_WHOLE arm.** `lockCarrierDestinationIfJoin` locks the destination before the source, only when the destination's type has `unitloadallowed=true` (exactly the core's refusal predicate). Every other arm stays source-first (SBDEV-3442). The carrier arm takes no Pickingorder or Location lock, so the SUBS "Pickingorder first" rule is not inverted.
- **Manual split, pallet branch (`StockunitService`).** The label is minted first (its `REQUIRES_NEW` sequence transaction holds no row lock), then the pallet is locked, then shipped → gate → eligibility, then the Case is created with `createNewUnitload(label, …)` and joined. Never the label-taking `createUnitload`: it is find-or-create and would silently return another unit load if the sequence lags the table (SBDEV-3688, pinned by `FindOrCreateUnitloadCallerArchTest`). A refused split burns one label number.

**Known bounded cycle.** Two crossed carrier moves (S→D with D→S, both carrier types) take the rows in opposite orders and resolve as a `40P01`. The core refuses a pallet-onto-pallet move anyway (`onotherunitloadallowed=false`).

**Residuals.** `ReceivingService`'s carrier join takes no destination lock (not reachable for an outbound pallet in practice). closeBOL ships a position-less child but strands its order: proposal P73.

**Pinned by.** `MoveUnitloadLockOrderProbeIT.carrierArm_holdsDestinationWhileWaitingOnSource`; `AddToGatedPalletRaceIT` (AC-6/7/9, including a deterministic two-holder test against palletize).

**Re-verified on `develop` 2026-11-28 (anchors):** `MobileMoveUnitloadService.java:429` calls `lockCarrierDestinationIfJoin` (`:852`, returns early unless `CARRIER_WHOLE` at `:853`, locks via `LockReads.forUpdate` at `:861`); `StockunitService.java:533` mints the label (`mintUnitloadLabel`) before the pallet `LockReads.forUpdate` at `:542`, and `createNewUnitload` at `:574`; both test classes and `FindOrCreateUnitloadCallerArchTest` exist (not re-run). The 40P01 crossed-move cycle and the `ReceivingService` carrier-join residual were NOT re-derived.

---


### 8.7 Receiving locks the advice first; lane assignment re-checks after its lock (SBDEV-4107) ✓ merged(SBDEV-4107: #665 fd712d7a, 2026-11-12)

**Receiving lock order:** advice → advice position → put-away location → (RETURN only) sibling positions, ascending id.
- `ReceivingService.receiveGoods` gets the advice id with a scalar `AdvicepositionRepository.findAdviceIdById` (no entity
  load), then calls `adviceRepository.findByIdForUpdate` as the advice row's first touch, then the existing
  `advicepositionRepository.findByIdForUpdate`.
- `updateAdviceWithPositions` takes the same advice lock.
- `finishReturnAdviceIfComplete` takes it, through `LockReads.forUpdate`, right after the RETURN check and before its
  first completeness read. From a receive this is a re-grant plus refresh, not a wait.
- This matches `AdviceService.close`, `acceptTransferAdvice` and `ReturnAdviceAutoReceiveService.markFinished`, which all
  go advice → positions. ⚠ Qualified 2026-11-28: those three take **no explicit pessimistic lock** — they write the advice
  (`saveAndFlush`, whose UPDATE row-locks it) and then bulk-update the positions (`AdviceService.java:326-330`,
  `ReturnAdviceAutoReceiveService.java:1012-1016`, which reads the advice with a plain `findById`). The order matches by
  write sequence, not by `findByIdForUpdate`.
- GRP adjust/delete become SU → advice → positions through the finisher. They lock no location, and a receive never
  locks an existing SU, so no cycle was found (two review lanes, 2026-11-11).

**Why the advice, not the position.** Hibernate's PESSIMISTIC_WRITE is `FOR NO KEY UPDATE`. Two receives on *different*
positions held different locks and did not conflict with the FK's `FOR KEY SHARE` on the advice row. So both created a
`goodsreceipt`, and both RETURN finishers could miss each other's line ("lost finish").

**What it costs.** Receives of one advice now serialize. A receive that holds the advice longer than the 3 s tenant
`lock_timeout` makes the next one fail with 55P03. `ReceivingController` maps that, via a
`PessimisticLockingFailureException` arm, to "Another operation is holding this receipt's data — retry." WineCo PRD over
90 days: 0 cross-operator receive pairs on one advice within 2 s.

**Fail-closed finisher.** An adjust/delete still writes its GRP *before* its own finisher takes the advice lock. But the
finisher now throws `ObjectOptimisticLockingFailureException` if the advice it locked is already FINISHED. So a correction
whose OPEN check went stale rolls back rather than committing against a FINISHED advice (`ReturnAdviceStaleCorrectionRaceIT`).
A write that bypasses the finisher (raw SQL) is not covered.

**Lane assignment: lock, then re-check in a SECOND statement.** `TransferOrderService` (assign and activate) keeps
`getAvailableTransferLanesForUpdate`.
- That lock alone never refused a concurrent loser. It locks `location` rows the write never changes, and under READ
  COMMITTED EvalPlanQual re-checks only the locked row, so the statement's `NOT EXISTS` kept its pre-wait snapshot.
- The fix re-runs `getAvailableTransferLanes` after the lock as a new statement, which takes a fresh snapshot.
- `CustomerorderBatchService.assignStagingLaneToOrderBatch` gets the same effect with `locationRepository.lockById(lane)`
  followed by the existing unlocked availability query.
- The guarantee behind both is V2.2.51's partial unique indexes. The staging one covers open **CLUB** batches only (`state < 530 AND type = 'CLUB'`), and `assignStagingLaneToOrderBatch` refuses non-CLUB batches, so it is a full backstop (plan decision 14). `saveAndFlush` makes a violation surface inside the
  method, where `UniqueViolations.isConstraint` maps the named index to the same refusal and rethrows any other violation.
- **Tests:** `TransferLaneRaceIT` and `StagingLaneRaceIT`. A captured WARN is logged only on the index path, which makes
  it attributable whether the re-check or the index refused.

**Re-verified on `develop` 2026-11-28 (anchors):** `ReceivingService.java:421` `findAdviceIdById` → `:423`
`adviceRepository.findByIdForUpdate` → `:427` `advicepositionRepository.findByIdForUpdate`; `updateAdviceWithPositions`
(`:283`) locks the advice at `:299`; `finishReturnAdviceIfComplete` (`:913`) takes `LockReads.forUpdate` on the advice at
`:921` and on sibling positions at `:948`; `ReceivingController.java:439` has the `PessimisticLockingFailureException` arm;
`TransferOrderService.java:107`/`:165` lock lanes, re-check via `getAvailableTransferLanes` at `:190`, index mapping at
`:205`; `CustomerorderBatchService.java:1304` `locationRepository.lockById`, `:1318` `UniqueViolations.isConstraint`; all
five named ITs exist (not re-run). The "put-away location" step, the V2.2.51 index predicates, the PRD 90-day figure and
the EvalPlanQual explanation were NOT re-derived.

## 9. Scheduled Jobs

> **Rewritten 2026-11-28** (verify-docs). This section used to say "only 2 `@Scheduled` methods exist" and "no business-logic scheduler runs in-process"; both were false. The authoritative inventory (jobs, crons, advisory locks, sysprops) is [wms2-scheduled-jobs-catalog.md](./wms2-scheduled-jobs-catalog.md), which deliberately states no fixed total. This section records only the transaction / tenant-context facts this doc owns.

`git grep -nE '^\s*@Scheduled\b' origin/develop -- src/main/java` @ `6f7d5f7d` → **8** methods:

| File:line | Method | Tenant context | `@Transactional` on the method/class? |
|---|---|---|---|
| `landlord/config/TenantConfigLoader.java:61` | `scheduledRefresh` | none — landlord only | No |
| `landlord/config/TenantPoolEvictor.java:30` | `evictIdlePools` | none — landlord only | No |
| `schedulejob/ClubRunJobPollerJob.java:60` | `poll` | set per tenant | No |
| `schedulejob/OutboxDispatcherJob.java:107` | `dispatch` | set per tenant | No |
| `schedulejob/OutboxDispatcherJob.java:128` | `dispatchClub` | set per tenant | No |
| `schedulejob/PendingReversalReconciliationJob.java:130` | `reconcile` | set per tenant | No |
| `schedulejob/RestIdempotencyCleanupJob.java:105` | `cleanup` | set per tenant | No |
| `schedulejob/SchedulingConfiguration.java:1838` | `reconcileSchedules` | none per tenant: sets context for ONE reachable tenant (`probeForReachableTenant`, used to derive the schedule spec), then reconciles the process-wide `CronTrigger` registrations | No |

In addition, `SchedulingConfiguration` registers the business jobs named in `CONFIGURED_JOB_NAMES` (`:68`) as `CronTrigger` tasks (`scheduler.schedule(...)`, `:1714`); each run sets `TenantContext` per tenant and calls services that carry their own `tenantTransactionManager` transactions (e.g. the replenish steps' `REQUIRES_NEW` in §7).

Instruments: the `@Scheduled` grep above, and a per-file count of `@Transactional` (0 in all seven files) plus `TenantContext.set…`/per-tenant iteration calls (0 in the two landlord classes, ≥1 in the other five). Not re-derived here: which tenants each job visits, and the advisory-lock gating — see the catalog.

---

## 10. Known Landmines

1. **Bare `@Transactional` silently uses landlord — in `net.aim_ai.wms.service`, NOT in `net.aim_ai.wms.repo.jpa`.** The `@Primary` marker on `landlordTransactionManager` means a tenant-data write without an explicit qualifier commits to the wrong DB — or throws "entity not managed" if the entity type isn't mapped on that EMF. Always qualify on tenant **service** code.

> ⚠ **QUALIFIED 2026-09-07 (SBDEV-3250).** This entry used to state the rule unconditionally, and that over-generalisation cost real time: three review passes used it to conclude that six bare-`@Transactional` bulk-DML methods in `net.aim_ai.wms.repo.jpa` were writing tenant tables under the landlord manager. **They are not.** Spring Data's `TransactionalRepositoryProxyPostProcessor` builds each repository proxy's `TransactionInterceptor` with `transactionManagerBeanName` taken from `@EnableJpaRepositories(transactionManagerRef = ...)`, and `determineTransactionManager` falls back to that name when the annotation names none — so a bare `@Transactional` on a **repository interface** defaults to `tenantTransactionManager`, the opposite of a `@Service`. Measured two ways: the interceptor reports `tenantTransactionManager`, and the bulk `@Modifying` update executes at all, which it could not under a landlord transaction (`executeUpdate()` needs a transaction on the tenant `EntityManager`). Pinned by `TenantRepositoryTransactionManagerContextTest`. The genuine hazard is that `transactionManagerRef` is load-bearing: delete it and all six move to landlord with no annotation changing.
2. **Scheduled methods see no tenant.** `TenantContext` is ThreadLocal; the scheduler thread never had it set. New cron jobs that need tenant data must enumerate tenants and `set` the context per iteration. Root-cause pattern of `260331-cron-job-autoflush-optimistic-lock-debug-plan.md`.
3. **`LosSequencenumber` has both `@Version` AND `PESSIMISTIC_WRITE`.** The `@Version` is defensive — the pessimistic lock is the primary mechanism. Don't remove the version field without verifying all call sites route through `findByIdForUpdate()`.
4. **Pessimistic lock waits are bounded at the transaction manager, not per query (SBDEV-3250, 2026-09-07).** This entry used to say two repositories bound to 5s and one to 1s. That was wrong in the direction that mattered: the `jakarta.persistence.lock.timeout` hints were discarded by the PostgreSQL dialect and **all 15 sites (24 `@Lock` methods at the 2026-11-28 recount, §8.2) waited forever**, holding a Hikari connection for the whole wait — the pool-exhaustion mechanism this entry describes was therefore worse, not better, than recorded. `LockTimeoutHibernateJpaDialect` now issues `SET LOCAL lock_timeout` at tenant-transaction begin. Do not re-add a per-query hint: on PostgreSQL only `0` and `-2` mean anything, so a hint is either a no-op or a `NOWAIT`/`SKIP LOCKED` you did not intend.
5. **`REQUIRES_NEW` ×39 (37 annotations + 2 programmatic, §7, recounted 2026-11-28) — each opens a second connection while the caller's is suspended.** Under the current per-tenant pool sizing this is a dominant factor in pool pressure during replenish bursts. See `260405-PgBouncer_Connection_Pool_Strategy_2026-04-05.md`.
6. **`TenantDynamicRoutingDataSource` falls back to landlord when no context is set** (lines 127-130). A bug that clears the ThreadLocal mid-request would route subsequent writes to landlord without an error until a schema mismatch surfaces downstream.
7. **Post-commit hooks can silently no-op.** If `TransactionSynchronizationManager.isSynchronizationActive()` is `false` at the call site, the sync is never registered. When a service method that uses `registerSynchronization` is invoked outside a transaction (e.g. from a test or an unusual caller), the side-effect simply drops.

---

## 11. Related ADRs

None recorded yet. Candidates that should be written up:

- **ADR — Why landlord is `@Primary` and the mitigation via `@TenantTransactional`** (the current convention is code-enforced only).
- **ADR — Prefer a pessimistic row lock to optimistic retry on a write path** (SBDEV-3398 deleted `OptimisticLockRetry`; Spring Retry was never adopted either — see §8.3 for why retry is unsafe inside a transaction).
- **ADR — Post-commit side-effects only via `TransactionSynchronizationManager`** (ban direct external calls inside `@Transactional`).

---

## 12. Verification Log

| Date | What was checked | Result | Checked by |
|---|---|---|---|
| 2026-04-19 | OSIV value, both TM beans, routing DS, `@Transactional` / `@Version` / `@Lock` inventories, scheduled methods, retry utility | All counts and file:line refs confirmed against `src/main/java` | Code read (grep-based) |
| 2026-05-12 | §8.2 pessimistic count updated 11→12: added `CustomerorderPositionRepository.findByOrderIdForUpdate` (SBDEV-2223 — sibling-read lock for `confirmPick`/`finishPickingOrder` last-pick detection race) | Count confirmed by grep; `@RestResource(exported=false)` guard added | SBDEV-2223 fix review |
| 2026-05-15 | SBDEV-2234: `ReplenishmentOrderMaintenanceService.recalculateForItem(Long)` now `@Transactional(tenantTransactionManager)` (previously non-transactional). `SyspropService.setSysvalue(String,String)` added as `@Transactional(tenantTransactionManager)` + `@CacheEvict`. `recalculateOpenOrders(boolean)` intentionally remains NON-transactional (260331 decision). `ReplenishorderRepository.findByIdForUpdate` (§8.2 — already counted) is now actively called by `recalculateOrder`. | All annotations confirmed by grep | SBDEV-2234 fix review |
| 2026-05-15 | SBDEV-2235: New `SkuBatchCreateUpdateService.upsertAll(...)` added as `@Transactional(value="tenantTransactionManager", rollbackFor={WebserviceBusinessExceptionClientSide.class, BusinessException.class})`. `SkuRestController.create()` and `.update()` refactored to two-phase: Phase 1 validates all inputs + resolves all lookups (no writes), Phase 2 delegates to `upsertAll`. Self-recursion `this.create(createList)` inside `update()` DELETED (bypassed CGLIB proxy). `/create` and `/update` validation-failure status changed 400 → 422; `/delete` unchanged at 400. `@CacheEvict(value="itemdata", allEntries=true)` retained on both controller methods. No new lock sites. | All annotations confirmed by grep + verify script 23/24 pass (AC21 = pre-existing SBDEV-2230 incomplete) | SBDEV-2235 fix review |
| 2026-05-15 | SBDEV-2237: `MobilePickingService.selectAndReservePickingOrder` — `@Transactional` removed; replaced with two programmatic `TransactionTemplate` TXs (Tx-1 `claimPickingOrderAtomically` acquires `SELECT FOR UPDATE` + reserves; Tx-2 `finalizePickingOrderForStart` re-reads entity + handles RAPID_PICKING/finish). New `releaseClaimQuietly` compensating method added with `PROPAGATION_REQUIRES_NEW` (§7 count 21→22). `PickingorderRepository.findByIdForUpdate` gains 1s `jakarta.persistence.lock.timeout` hint (§8.2 updated). `processPickingOrderForStart` deleted; residual subset inlined into `resumePickingOrderIfExists`. | All changes confirmed by verify script (21 pass, 1 fail = pre-existing mvn failures) | SBDEV-2237 lock-split fix review |
| 2026-05-17 | SBDEV-2221: 6 new REQUIRES_NEW sites added (§7 count 22→28): `OutboxService.reclaimStaleInFlight`, `OutboxService.claimDueBatch`, `OutboxService.markSent`, `OutboxService.markRetry`, `OutboxService.markTerminal`, `OutboxDispatchService.cleanupSent`. Pattern: claim-then-release — Phase 1 commits (releasing `FOR UPDATE SKIP LOCKED` row locks) before Phase 2 HTTP POST begins; each per-row outcome commits independently so no tenant-pool connection is held across the OMS round-trip. `BillofladingService.closeBOL` enqueue method is MANDATORY (joins caller's tx), not REQUIRES_NEW. | All 6 new sites confirmed by grep; TDD gate tests pass (5/5) | SBDEV-2221 outbox pilot implementation |
| 2026-08-10 | SBDEV-2732 (PR #139, MERGED 2026-08-11): 13 new `@Transactional` sites, all on `tenantTransactionManager`; **`REQUIRES_NEW` count unchanged at 28** (verified — zero added by the diff). Two new **MANDATORY** sites recorded in §7: `PutawayDestinationResolver.resolve` and `PutawayConfigAuditService.record`. | Confirmed by diff read at `aff434e`. **Described unmerged behaviour when written; PR #139 MERGED 2026-08-11, so this now describes shipped code** (status corrected 2026-08-25). Scoped check — the rest of the doc was NOT re-verified, and it is past its 2026-07-31 due date. | Code read (SBDEV-2732 diff) |
| 2026-05-20 | 260520 fix: New REQUIRED site — `ReplenishmentOrderMaintenanceService.recalculateOrder(Replenishorder, RecalcContext)` now `@Transactional(tenantTransactionManager, REQUIRED)`. REQUIRES_NEW count unchanged (§7 = 28). Self-injection (`@Lazy @Autowired self`) added to service so `recalculateOpenOrders(boolean)` sweep loop can route each order through the CGLIB proxy. 2026-05-15 entry note updated: "recalculateOrder itself also remains non-transactional" is now **superseded** — it IS transactional as of this fix. §5.4 WARNING: `recalculateForItem`'s inner loop deliberately remains `this.recalculateOrder` to avoid poisoning the shared REQUIRED outer tx via proxy-intercepted rollbackFor. | Annotation confirmed by grep + 44-test TDD gate pass | 260520 replenishment open-orders missing-tx fix |
| 2026-09-10 | SBDEV-3244: `ReplenishmentOrderMaintenanceService.recalculateOrder` signature changed to **`(Long, RecalcContext)`** — it now loads the order itself with `findByIdForUpdate` as its first statement **that touches the row** (a `orderId == null` guard precedes it), and both the state and `manuallyoverridepriority` guards moved under that lock. `RecalcContext` no longer carries `Stockunit`; `ensureValidSource` and `redirectSource` load stock units with `findByIdForUpdate`. Both sibling probes (`reassignOrCancelForMovedStockUnit`, `ReplenishmentOrderSourceSyncService.syncForMovedStockUnit`) read an **id** via the new `findIdByStateLessThanAndStockunitId`. **No annotation, propagation or REQUIRES_NEW count changed** — this is a persistence-context change, not a transaction-boundary change. ⚠ The 2026-05-20 row above remains accurate about *why* the inner loop keeps a plain `this.` call, but do NOT read it as the mechanism of SBDEV-3244: that `UnexpectedRollbackException` came from `findByIdForUpdate` throwing `StaleObjectStateException` on a version check (`EntityInitializerImpl.upgradeLockMode` → `checkVersion`), after which **Hibernate's own** `ExceptionConverterImpl` called `markForRollbackOnly()`. No Spring proxy participated, so no `rollbackFor` reshaping could have fixed it. ⚠ Residual, NOT fixed: the two `@Transactional` callers (`StockunitService.setLockOnHold`, `FixLocationAssignmentService.move`) pre-load the same rows in the transaction the recalc joins, so the throw relocates to `ensureValidSource` there — SBDEV-3286 owns it. | 5 new id projections all `@RestResource(exported = false)`; post-merge **surefire 6412 / 0 fail / 0 err / 1 skip, failsafe 385 / 0 / 0 / 31**, against a measured `origin/develop` @ `22d19474` baseline of 6405 and 381 — i.e. +7 and +4 tests, zero new failures, skips unchanged. ⚠ An earlier draft of this row said "4 pre-existing `OrderReleaseSectionQueryIT` errors unchanged vs baseline": both halves were wrong — SBDEV-3285 (`00337dcb`) fixed those four on develop while this was in review, so the merge target is fully green, and dropping the skip column overstated the result. AC-3′ pins mutation-checked with attributable kills | SBDEV-3244 A-narrow implementation |
| 2026-05-21 | 260521 fix: No new `@Transactional` sites added. `CustomerorderBatchService.validateClubLine` (line 606), `finalizeClubLine` (line 689), and `rollbackClubLineState` (line 709) were always correctly annotated `@Transactional(tenantTransactionManager)` but were being called via `this.*` from `runClubLine` — bypassing the CGLIB proxy so all three annotations were inert. REQUIRED count and REQUIRES_NEW count unchanged (§7 = 28). Self-injection (`@Lazy @Autowired self`) added to `CustomerorderBatchService` so `runClubLine` routes all three phase calls through `self.*`. `runClubLine` itself remains non-transactional (Rule 5 — Phase 4 OMS HTTP must run outside JPA tx). Additional bug fixed: `validateClubLine` was capturing `originalState` after `setState(IN_PROGRESS)` — always recording the mutated state; now captured before mutation so `rollbackClubLineState` correctly restores the original `ACTIVATED`/`STAGING_LANE_ASSIGNED` state on failure. | Annotation confirmed by verify script (19 pass, 0 fail, 1 skip) + 5 test suites green | 260521 runClubLine self-invocation TX fix |
| 2026-11-06 | §8.5 SBDEV-4031 FLA lock-order bullet; §8.x lock_timeout default corrected (stale 10 s / 5 s figures) → 3000 ms (read `application.properties` and `TenantDatabaseConfig`) | Updated; SBDEV-4031 text ✓ merged(SBDEV-4031: #637 65444c6b, 2026-11-07) | SBDEV-4031 docs lane |
| 2026-11-11 | §6 post-commit table rebuilt from `git grep registerSynchronization origin/develop` (df30fa62): removed `MobileReplenishService` (0 hits), added `BillofladingService` ×2, `BolOmsNotificationService.requeue`, `ClubRunJobService.kickAfterCommit`, `ReplenishmentMaintenanceTrigger.requestForItem`; `ReceivingService` row relabelled (post-commit print, not audit); connection-held-in-afterCommit caveat added (SBDEV-4108). Source: transaction audit `3-Resources/reports/261111-wms2-transaction-audit.md` | §6 only; nothing else re-derived | grep + method-body read |
| 2026-11-11 | §6 connection-held-in-afterCommit caveat changed from reasoned to MEASURED (held), SBDEV-4108 B probe `TenantConnectionReleasedBeforeAfterCommitIT`: `afterCommit[closed=false alive=true]` | §6 caveat only | Testcontainers IT, two instruments + in-tx positive control |
| 2026-11-11 | **SBDEV-4107 ✓ merged(SBDEV-4107: #665 fd712d7a, 2026-11-12):** §8.2 `AdviceRepository.findByIdForUpdate` row; new §8.7 (receiving advice-first lock order; lane lock-then-re-check plus the V2.2.51 partial unique indexes). Code read in worktree `.claude/worktrees/wms2-api/SBDEV-4107` (branch `feature/SBDEV-4107-concurrent-assignment-races`), not yet on develop | §8.2 row + §8.7 only; nothing else re-derived; `last_verified` NOT bumped | SBDEV-4107 docs pass |

| 2026-06-01 | SBDEV-2381: `CustomerorderBatchService.finalizeClubLine` gained up to 3 per-CO `outboxService.enqueue` (RELEASE/STARTED/FINISHED) inside its tenant tx; `OutboxService.enqueue` is MANDATORY propagation (joins finalize tx — failed enqueue rolls finalize back). Former non-tx Phase-4 OMS calls in `runClubLine` removed. §7 intro note added; REQUIRES_NEW count (28) unchanged. | Confirmed against `CustomerorderBatchService.finalizeClubLine` + `OutboxService.enqueue` (PR #35, commits 567fba3 + 41ad7d3) | Code read (grep-based) |
| 2026-06-10 | 260610 hardening Phase A: §8.3 consumer inventory updated — inert `OptimisticLockRetry` call sites removed from `PickingorderBusinessService.confirmPick` and `UnitloadBusinessService.transferUnitLoadToLocation` (both wrapped in-transaction mutations where the catch can never fire); dead injection removed from `MobileReplenishService`. Sole remaining consumer: `MobilePalletizingService.scanPallet` (non-tx). Scope pinned by new `OptimisticLockRetryScopeTest`. No `@Transactional` site added/removed; §7 REQUIRES_NEW count unchanged (28). NOTE: §9 "only 2 @Scheduled methods" is stale (8 business + 2 infra exist) — full-map refresh tracked by 260610 audit backlog item 7. | Verify script Phase A 9/9 + suites green | 260610 Phase A implementation |
| 2026-06-29 | Fix `260629-transfer-lane-leak-on-cancel`: new REQUIRED tenant-TM site — `TransferOrderService.unlinkTransferLaneFromTransferOrder` now `@Transactional("tenantTransactionManager", rollbackFor={BusinessException, FacadeException})` (previously **none** → ran on the `@Primary` landlord TM in auto-commit; same latent-bug class as the 2026-05-15 `ReplenishmentOrderMaintenanceService.recalculateForItem` entry). Sole caller `TransfersController.unlinkTransferLane` is non-transactional, so this opens a fresh tenant TX (REQUIRED, no propagation join) — no nested-tx hazard. `CustomerorderService.cancelOrder`/`forceCancelOrder` gained a guarded `setTransferlaneId(null)` but **no** new annotation (already tenant-TM). REQUIRES_NEW count unchanged (28; this is a REQUIRED site). | Annotation confirmed by grep + verify script (12 pass, 0 fail) + 143-test green run + code review (SHIP) | Fix `260629` implementation + code review |

| 2026-08-06 | Cadence sweep of the doc's **countable** claims (prompted by SBDEV-2731, which itself touches none of this surface — its diff contains zero `@Transactional` and zero state transitions). Three counts were stale and one was internally contradictory: §4.2 tenant-TM sites `~116` → **163**; Rule 2 `REQUIRES_NEW` `20` → **28**, which §7's own header already stated correctly, and §9 item 5 carried the same stale 20; Rule 4 `readOnly = true` `16` → **29**. | Corrected. Counts are `grep -rn` over `src/main/java` at `origin/develop` (`169065c`): `Propagation.REQUIRES_NEW` = 28, `readOnly = true` = 29, `@Transactional` lines naming `tenantTransactionManager` = 163 (221 `@Transactional` annotations total). **Counts only — the narrative sections, §7's per-site table and §8's lock analysis were NOT re-verified, so `last_verified` stays at 2026-06-01.** | Code read (grep-based, SBDEV-2731 doc sweep) |
| 2026-08-14 | SBDEV-2961 (branch `feature/SBDEV-2961-order-release-silent-section-exclusion`, **unmerged**): one new `REQUIRES_NEW` site — `ReleaseOrderJobService.markClientHasNoSection`. Counts corrected **28 → 29** in all three live places (Rule 2, §7 header, §9 item 5) and the site added to §7's table. It is the **second** inner committer under `streamOrderPositionsForEach`'s `readOnly=true` cursor tx, which is the whole reason it needs the annotation: an earlier revision of this fix used a `REQUIRED` entity `save` from inside the stream consumer, which joins the read-only tx and is **discarded unflushed with no error** — and because the job processes its last buffered group *outside* that tx, exactly one order per tick would have been written. Worth reading §7 before adding any writer on this path. | Counts + one §7 row only; **describes UNMERGED behaviour**. The narrative sections, §8's lock analysis and the rest of §7 were NOT re-verified, so `last_verified` stays at 2026-06-01 — and the doc is past its 2026-07-31 due date. | Code read of the branch diff + `mvn` verification (gate tests 5/5, verify script 44/0) |

| 2026-09-30 | SBDEV-3605: new §8.5 documenting `MobileReplenishService.fulfillMultipleUnitLoadsTx`'s lock order (template order first, then one ascending `Stockunit` lock set), the unchanged `transferStockToUnitLoad` finish-path locks, the residual order-first-vs-SU-first ABBA (bounded by `lock_timeout`, not eliminated — plan proposal P-S5S6), and the split failure surface: checked `BusinessException`/`FacadeException` refusals return HTTP 200 with an `errors` array at the controller, only an unchecked `PessimisticLockingFailureException` reaches §8.4's 409 handler. | Code read of `MobileReplenishService`, `StockunitBusinessService`, `ReplenishController`, `RestExceptionHandler` on branch SBDEV-3605 @ a1b8d5e1 | SBDEV-3605 doc-drift pass |
| 2026-09-30 | SBDEV-3605 (round 2, commit `6a4a1bd3`, Nam-approved same day): §8.5 corrected — destination assignment moved to run BEFORE the SU resolve/lock (was after), with a template re-guard added afterward and R7's error order reverted to destination-first. Added the destination-assignment lock-footprint landmine: `createFixedLocationAssignment` → `triggerReplenishmentMaintenance` → `recalculateForItem` can lock every other open replenish order of the template's item plus their source SUs, synchronously inside this transaction, while only the template lock is held. | Code read of `MobileReplenishService.fulfillMultipleUnitLoadsTx` and `ReplenishmentOrderMaintenanceService.{recalculateForItem,recalculateOrder,ensureValidSource}` on branch SBDEV-3605 @ d6fa6821 | SBDEV-3605 doc-drift pass, round 2 |
| 2026-10-01 | SBDEV-3618: `ReplenishmentOrderMaintenanceService.reassignOrCancelForMovedStockUnit` (the unit-load move path) now takes `stockunitRepository.findByIdForUpdate(movedStock.getId())` straight after the order lock and before the redirect/cancel. The caller passed a plain-finder entity, so this is a version-checked lock **upgrade**, the same one `changeReservedAmount` already performed later on that path whenever a release ran. The move path's order is now order → current → target, matching recalc. That removes the same-pair ABBA between the two paths that `redirectSource`'s comment named; the cross-order residual is unchanged. A same-row redirect candidate is now a re-point on recalc (no locks) and *no candidate* on the move path. No annotation, propagation or `REQUIRES_NEW` count changed. | Code read on branch `bugfix/SBDEV-3618-recalc-held-share`; `ReplenishmentOrderMaintenanceServiceReassignTest` U-11 pins the lock-then-release order | SBDEV-3618 |
| 2026-10-05 | SBDEV-3637: successor to the row above. `redirectSource`'s **target** acquisition becomes a hybrid — the new `StockunitRepository.findByIdForUpdateSkipLocked` (`@Lock(PESSIMISTIC_WRITE)` + `jakarta.persistence.lock.timeout = -2`, `@RestResource(exported = false)`) on the descending recalc edge and unconditionally on the move path; the ordinary waiting `findByIdForUpdate` on the ascending recalc edge and whenever no source lock is held. `redirectSource`'s private return type becomes a three-way `RedirectOutcome` (`REDIRECTED` / `NO_CANDIDATE` / `CONTENDED`), splitting a `boolean` in which `false` meant both "no candidate, cancel" and "the row is locked right now". **CONTENDED defers on BOTH callers**: no cancel, no reservation release, nothing written, and on the move path the relocation still proceeds. ⚠ The `catch (FacadeException)` arm maps to `NO_CANDIDATE`, never `CONTENDED` — by then the shared transaction is already rollback-only. No annotation, propagation or `REQUIRES_NEW` count changed, and no Flyway migration. ⚠ **This closes the target-acquisition edge only**; see the SBDEV-3637 sub-bullet in §8.5 for the residual set, which is stated as a RULE rather than a count. | Code read on branch `bugfix/SBDEV-3637-replenish-redirect-lock-order` (base `origin/develop` `ec42f43a`); graded by `StockunitSkipLockedContractTest`, `StockunitSkipLockedIT` (IT-3a/b/c), `ReplenishRedirectLockOrderIT` (IT-1/IT-2) and the U-param / U-C..U-L unit rows. `last_verified` NOT bumped; nothing else in this doc was re-derived. | SBDEV-3637 |
| 2026-10-13 | SBDEV-3755, merged to develop 2026-10-15 (#510 ebb52109, #513 3734751f): multi-holder lock order on the Move Unit Load path (`MovedStockUnitHolders.lockForMove`: projection, pre-lock refusal, holders ascending, re-check, SU once) and a replen-hold displacement guard in `transferStockToUnitLoad` that reads the holders projection under the SU lock and locks no order (rail A14). **No `REQUIRES_NEW`, propagation or `@Lock` change:** `git diff c6f0cbc0..HEAD -- src/main` (c6f0cbc0 = PR #510 tip) added or removed no `REQUIRES_NEW`, `Propagation.` or `@Lock` line, and `git grep -h REQUIRES_NEW <rev> -- src/main` filtered to `@Transactional` lines counts 35 at both revisions. ⚠ **One `@Transactional` annotation WAS added:** the new `ReplenHoldPolicy`-taking overload of `transferStockToUnitLoad` carries its own `@Transactional(tenantTransactionManager, rollbackFor={BusinessException, FacadeException})` (REQUIRED, same attributes as the two overloads that delegate to it); `git grep -h '@Transactional' <rev> -- src/main` counts 358 at c6f0cbc0 and 359 at HEAD. This doc's own site counts (29 `REQUIRES_NEW`, 132/163/221 `@Transactional`) were NOT re-derived and disagree with those raw greps; treat them as stale, not as confirmed by this row. | — (row predates the Result column convention; repaired 2026-11-28) | Writer pass (doc only; not reviewed) |
| 2026-11-28 | **verify-docs §7/§8 pass** (the full pass owed since 2026-07-31), against `origin/develop` @ `6f7d5f7d`, code read only via `git show`/`git grep`. **§7:** `REQUIRES_NEW` 29 → **39** = 37 annotations + 2 programmatic. Instrument A: balanced-paren parser over every `@Transactional(...)` in `src/main/java` (290 annotations by that parser; an independent review scanner counts 292 = 282 with arguments + 10 bare, same 37 `REQUIRES_NEW` either way) → 37 with `REQUIRES_NEW`; instrument B: `git grep "Propagation\.REQUIRES_NEW"` minus comment lines → 37; programmatic `git grep PROPAGATION_REQUIRES_NEW` → 2 (`ReplenishmentMaintenanceTrigger:81`, `MobilePickingService:160`). Table rebuilt: 7 rows naming deleted methods removed, `streamOrderPositionsForEach` removed (it is `readOnly`), `mergeOrders` → `mergePickingOrders`, 16 surviving sites re-cited, 23 sites added (39 = 16 + 23); `MessageService.createServiceLog` row rewritten (SBDEV-3674 fix is on develop: `self.` proxy calls at `:103/:107`). `isolation =`: 0 (both instruments). **§8.1** `@Version` 2 → **6** (scanner 6, `git grep` 6); "every tenant entity inherits" corrected (44 of 74 `@Entity` classes extend `AbstractBaseEntity`). **§8.2** `@Lock` 12 (13 rows) → **24**, all `PESSIMISTIC_WRITE` (scanner 24, `git grep "@Lock("` 24), 14 repos, table rebuilt with lines; 6 native locking queries + `LockReads` listed separately; the "all 15" timeout note → 24. **§8.3** confirmed deleted (2 prose mentions only), no `@Retryable`. **§8.4** refs fixed (`RestExceptionHandler:125` → `:422`/`:431`, both 409; `PickingController:72-75` → `:74-77`). **§8.5** template-first then ascending SU set confirmed (`MobileReplenishService:944-1003`); SBDEV-3622 order confirmed ON develop (was "unmerged"); SBDEV-3755 and SBDEV-4031 anchors confirmed; residual list refs moved (`StockunitBusinessService :277/:353`, `CustomerorderPositionService:198`, `PickingorderBusinessService:702`, `ReplenishController:256-272`); cancel residual narrowed to `UtilRestController:949`. **§8.6/§8.7** anchors confirmed; §8.7 "advice → positions" for `AdviceService.close`/`acceptTransferAdvice`/`markFinished` qualified (write order, no explicit lock). **Not re-derived (marked inline):** 40P01/READ COMMITTED waiter narratives in §8.5–§8.7, the PRD 90-day figure, V2.2.51 index predicates, the historical (RETIRED) landmine; no test was run. **Outside §7/§8, count restatements only:** Rule 2 (29 → 39), §10 item 4 (15 → 24 note), §10 item 5 (×29 → ×39, wording). | §7 and §8 re-verified as stated. **`last_verified` NOT bumped** — the rest of the doc carries claims known false at develop and outside this pass's edit scope: §6's last line says no `TransactionTemplate` is used (3 classes use one: `MobilePickingService`, `ReplenishmentMaintenanceTrigger`, `TenantWarehouseProvisioningService`), and §9's "only 2 `@Scheduled` methods" (already flagged stale 2026-06-10). | verify-docs §7/§8 pass (lane 4, parser + git grep) |
| 2026-11-28 | **§6 last line, §9, the §2 topology block and Rule 6 corrected** (follow-up to the §7/§8 pass above), vs `origin/develop` @ `6f7d5f7d`: `git grep -l TransactionTemplate` → 3 classes; `git grep '^\s*@Scheduled'` → 8 methods; per-file `@Transactional` = 0 in all 7 scheduler classes. §9 now defers the inventory to the scheduled-jobs catalog. §1–§5 (other than these lines) NOT re-derived, so last_verified NOT bumped. | §6 + §9 known-false claims fixed | verify-docs follow-up |
| 2026-11-28 | `application.properties:N` cites re-synced to wms2-api `origin/develop` @ `cee36b3c` (SBDEV-3172 P0-H #702 deleted the `spring.jackson` keys and shifted the file): each cite mapped by its exact line text from `6f7d5f7d`, then checked by property key; cites that were already off before #702 corrected by key. Historical log-row cites left as written. last_verified NOT bumped. | line cites only | verify-docs follow-up |
| 2026-11-28 | §8.5 cancel residual: `UtilRestController.cancelAllNotStartedReplenishmentOrders` marked deleted by SBDEV-4227 ✓ merged(SBDEV-4227: #703 650b8679, 2026-11-28). It never routed (`@Service`) and had no `src/main` caller (`git grep -e "utilRestController\." -e "UtilRestController("` → unit tests only). last_verified NOT bumped. | 1 residual annotated | SBDEV-4227 |
| 2026-11-28 | §8.5 re-synced to wms2-api `origin/develop` @ `650b8679` (SBDEV-4227 #703 merged): the `cancelReplenishmentOrder` SU-first residual is CLOSED (its last caller deleted; the rail `CancelReplenishmentOrderCallerAllowlistArchTest` pins the three order-first callers); `ReplenishorderService.java:413` → `:414`, `:484` → `:485` (one comment line added above both). last_verified NOT bumped. | §8.5 residual closed, 2 cites | SBDEV-4227 follow-up |
| 2026-11-28 | Line-cite sweep | line cites re-synced to wms2-api `origin/develop` @ `650b8679` (3 shifted, 0 gone); pass 2: 3 shifted, 0 gone/corrected (bare table/diagram cites resolved from section/row context; UI-repo cites checked against wms2-web-ui `4d1cdcec` / wms2-mobile-ui `3481672c`); historical log-row cites left as written; `last_verified` NOT bumped + review fixes / exhaustive read: 2 fixed | Claude (cite-sweep lane) |

**Re-verify every 60 days** — concurrency surface changes fast. Next due: **2027-01-27** (60 days after the 2026-11-28 §7/§8 pass). §7 and §8 are current as of that pass, and §6's `TransactionTemplate` line and §9 were corrected the same day; `last_verified` stays at 2026-09-30 because §1–§5 were not re-derived.

---

## 13. How to use this doc

| Task | Section to start in |
|---|---|
| Debug an optimistic-lock exception | §8.1–8.3, then §10 |
| Debug a pool-exhaustion incident | §7 (REQUIRES_NEW), §8.2 (lock timeouts), §10 items 4–5 |
| Debug "why did this write go to the wrong DB?" | §3 (OSIV + `@Primary`), §5 (Rule 1 & Rule 7), §10 item 1 |
| Add a new cron job | §9, §5 Rule 6, §10 item 2 |
| Add a post-commit side-effect | §6, §5 Rule 5, §10 item 7 |
| Spike PgBouncer / horizontal scaling work | §4 (2 managers × per-tenant pools), §7, §10 items 4–5 |
