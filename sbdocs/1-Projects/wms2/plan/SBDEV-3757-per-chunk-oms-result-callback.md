---
title: "SBDEV-3757 Phase 2/3 — per-chunk OMS finishedShipping result on the WMS BOL"
ticket: "SBDEV-3757"
ticket_url: "https://app.clickup.com/t/868mh0k4d"
type: feature
priority: high
status: in-progress   # P1 on dev — wms2-api#685 84201b75; P2 on dev — oms-laravel-api#1032 119fbdfc (callback flag off); P3 on dev — wms2-web-ui#213 bffafabf; manual DEV tests 2026-11-25: M1–M3, M6, M7 pass (ticket comment 90110290850108); M4, M5, M8, M9 open
tier: T3
project: [wms2, oms2]
version: v2
requester: nam.park@siteboss.net
created: 2026-11-19
updated: 2026-11-25
db_verified: true   # §2.4: DEV/UAT/PRD read-only psql 2026-11-19/20; landlord-dev/prd 2026-11-20
review_state: "r2 final — ralplan converged in 2 rounds: Architect SOUND, Critic APPROVE; r2 Lows applied"
related:
  - "../../../../.omc/research/SBDEV-4194-analysis.md"
  - "../../../../.omc/research/SBDEV-4194-architect.md"
  - "../../../4-Archieves/wms2/plan/SBDEV-3672-chunk-bol-shipped-notification.md"
  - "../../../4-Archieves/wms2/plan/SBDEV-2736-outbox-dispatcher-status-blind-rejection.md"
  - "[[wms2-bol-truck-loading-workflow]]"
tags: [plan, feature, wms2, oms, bol, outbox, callback]
---

# SBDEV-3757 Phase 2/3 — per-chunk OMS finishedShipping result on the WMS BOL

**Bases** (each after `git fetch -q origin`): wms2-api `origin/develop 4d29e576`, oms-laravel-api `origin/develop 7286a720`, wms2-web-ui `origin/develop c80fc8f`.
**Covers SBDEV-3757 AC:** "The WMS shows the final OMS outcome on the BOL, including which parcels failed and why."
**Revises** the OMS design `oms-laravel-api: docs/plans/2026-10-13-async-finished-shipping-large-bol.md` §4.4, §5.5, §5.7, §6.3, §6.4, §6.7, §7 from *one result per BOL* to *one result per chunk receipt*. That doc's §9 explains why: "chunks share `shared_unique_bol_id` … each callback would overwrite the last". Reused from it: the §4.4 body fields, 404-terminal, the job name `NotifyWmsBolResultJob`, and the endpoint path. **Not reused as-is:** `result_version` monotonicity. The OMS never increments `result_version` (`git grep result_version -- app` hits only `WmsBolReceipt.php` fillable and cast; the migration has `->default(1)`), so it is always 1 today. Ordering uses a source rank plus receipt identity instead (§3.1).

## 0. Affected sites

Enumerated by: `git grep '@RequestMapping("/rest'` (8 classes, none `/rest/bol`); `git grep -n 'new BolOmsNotificationStatusDto('` (3 main sites `BolOmsNotificationService:129,135,166`, 1 test site); `git grep -n 'callback_status\|CALLBACK_NOT_REQUESTED'` on OMS develop (sole writer `BolReceiptService::receive`); `git grep -n 'oms_rejected'`; `git grep -l 'omsNotificationStatus\|getBolOmsStatus'` on wms2-web-ui; Flyway `git ls-tree` over every remote ref + local `.claude/worktrees/wms2-api/*` (re-run 2026-11-20: highest V2.2.53, nothing at V2.2.54+).

| # | Repo · file | Construct | In scope | Phase |
|---|---|---|---|---|
| 1 | wms2 · new `V2.2.54__billoflading_oms_chunk_result.sql` | table, partial index, sysprop seed | yes | P1 |
| 2 | wms2 · new `V2.2.55__billoflading_shared_unique_bol_id_unique.sql` | guarded UNIQUE index | yes | P1 |
| 3 | wms2 · new `model/BillofladingOmsChunkResult.java`, `repo/jpa/BillofladingOmsChunkResultRepository.java` | entity, insert/lock/update queries | yes | P1 |
| 4 | wms2 · new `service/BolOmsChunkResultService.java` | sync writer, callback writer, BOL lookup | yes | P1 |
| 5 | wms2 · `service/job/OutboxDispatchService.java` `dispatchOne` | call the sync writer after `markSent` (both 2xx paths) | yes | P1 |
| 6 | wms2 · new `controller/rest/BolRestController.java`, `json/BolShippingResultDto.java` | `POST /rest/bol/finishedShippingResult` | yes | P1 |
| 7 | wms2 · `repo/jpa/BillofladingRepository.java` | `findBySharedUniqueBolId` | yes | P1 |
| 8 | wms2 · `service/WmsConstants.java` | `ORDER_BATCH_SHIPPED_RESULT`, key `WMS_OMS_RESULT_OVERDUE_MINUTES` | yes | P1 |
| 9 | wms2 · `service/BolOmsNotificationService.java` `status()` + `json/BolOmsNotificationStatusDto.java` | `omsResult` rollup; purged-rows case | yes | P1 |
| 10 | wms2 · `schedulejob/OutboxDispatcherJob.java` `runLane` | overdue MultiGauge (sample + clear) | yes | P1 |
| 11 | wms2 · `unit/config/IndexMigrationLockTimeoutUnitTest.java` | pin the `lock_timeout` of BOTH V2.2.54 (partial index) and V2.2.55 | yes | P1 |
| 12 | wms2 · `unit/controller/BillOfLadingControllerUnitTest.java:1227` | positional DTO ctor gains one arg | yes | P1 |
| 13 | wms2 · `OmsResponseClassifier` | unchanged; test that the marked interim is ACCEPTED | test | P1 |
| 14 | wms2 · `RestIdempotencyCleanupJob` | no purge added (retention = keep, §3.1) | no | — |
| 15 | oms · `app/Services/Legacy/FinishedShipping/BolReceiptService.php` `answer()`, `receive()`, `finalize()`, `watchdog()` | marker, header chunk fields, dispatch, re-queue | yes | P2 |
| 16 | oms · `app/Models/WmsBolReceipt.php` | `CALLBACK_PENDING/SENT/FAILED/NOT_CONFIGURED` | yes | P2 |
| 17 | oms · new `app/Jobs/Wms/NotifyWmsBolResultJob.php` | callback job | yes | P2 |
| 18 | oms · `app/Services/WmsApiService.php` | `notifyBolShippingResult()` | yes | P2 |
| 19 | oms · `config/wms.php` | endpoint key + `callback_*` | yes | P2 |
| 20 | oms · `app/Console/Commands/WmsBolReceiptsWatchdogCommand.php` | summary gains the re-queue count | yes | P2 |
| 21 | oms · `docs/plans/2026-10-13-async-finished-shipping-large-bol.md` | mark the revised sections superseded | yes | P2 |
| 22 | oms · `docker-compose*.yml`, `LegacyWmsController::finishedShipping` | unchanged (§3.5 queue; `answer()` builds the body) | no | — |
| 23 | web-ui · `components/outbound/bol/outboundBolDetails.vue` + `test/components/outbound/outboundBolOmsStatus.spec.js` | "OMS result" block | yes | P3 |
| 24 | web-ui · `store/outbound/outboundBols.js`, `closedOutboundBol.vue` | store unchanged (`$axios.$get` passes the payload through); list chip out (§9) | no | — |
| 25 | sbdocs · `wms2-bol-truck-loading-workflow.md` §6.5, `design/wms2-rest-api-reference.md`, `architecture/wms2-oms-integration-map.md`, `wms2-function-to-docs-map.md` §9, `wms2-scheduled-jobs-catalog.md` §4.8, sysprop catalog | doc drift | yes | each phase |

## 1. Problem

For a chunk receipt above the OMS async threshold (50; every PRD tenant runs chunk size 60), the OMS answers the WMS with the interim `Status: Success, "Received N parcels; processing"` (`BolReceiptService::answer`). The WMS classifies it ACCEPTED, the same as a final success (`OmsResponseClassifier`), marks the row SENT, and purges it after 7 days. The final verdict, which parcels were not shipped and why, never reaches the WMS. The BOL screen says "N/N delivered" for a BOL where the OMS failed to ship parcels. Sync-answered chunks have the same gap: a body-level `Status: Error` is counted by `recordOmsVerdict` but stored nowhere the BOL screen reads.

## 2. Current architecture

Full map: analysis §2. The facts this design depends on:

### 2.1 WMS
- Chunk rows: `.aggregateType(BOL_SHIPPED_CHUNK_AGGREGATE_TYPE) .aggregateId(billOfLading.getId() * …SPAN + i) .idempotencyKey("BOL-SHIPPED-" + billOfLading.getId() + "-C" + i + "of" + n)`, on the CLUB lane. Single rows: aggregate `BILL_OF_LADING` with a random UUID key. The payload carries `shared_unique_bol_id`, `chunk_index`, `chunk_count`, and `source_warehouse` (= `MULTIWAREHOUSE_IDENTIFIER`).
- `dispatchOne`, 2xx branch: `recordOmsVerdict(...)`, then `markSent` in its own try. The SENT_UNRECORDED path `return`s inside that catch; bookkeeping is isolated from the outer `catch` → `markRetry`. `recordOmsVerdict` increments `wms2.outbox.oms_rejected` with tags `tenant`, `facility`, `TAG_PROCESS_TYPE = "processType"`.
- `status()`: "Rows leave the table only as SENT (retention purge), so every missing row was delivered"; with no rows it returns `NO_RECORD`. `spring.jackson.default-property-inclusion=NON_NULL` (`application.properties:20`), so a null component is absent on the wire.
- `IdempotencyFilter`: non-GET `/rest/**`, key `sha256(method|path|body)` when no header, 2xx-only cache, a concurrent duplicate gets 409. `app.idempotency.require-auth=false` in the jar (`application.properties:322`); the code fallback is `true` (`SecurityConfiguration`), so a deployed override could 401 the OMS (M9 probes it).
- Flyway runs per tenant at startup. "One tenant's failure never blocks the app or the other tenants" (`StartupFlywayMigrator`). A failed transactional file rolls back whole, the **tenant stays at the previous version** and is reported by `wms2.flyway.tenant.stale`, and the boot stays green (`db/migration/README.md`). The index rule (README, V2.2.49/V2.2.51): `SET LOCAL lock_timeout` below the app's `wms.tenant.lock-timeout-ms=3000`, `DROP INDEX IF EXISTS`, `CREATE INDEX` without `IF NOT EXISTS`, never `CONCURRENTLY`.

### 2.2 OMS (develop)
- `receive()` stores `idempotency_key` only on create. The header (`array_filter` with `fn ($v) => $v !== null && $v !== ''`) has no chunk fields. Each later receipt for the same `bol_key` gets `supersedes_receipt_id` and waits for its predecessor.
- `finalize()`: a conditional `whereNull('completed_at')->update(...)`, then `if ($closed !== 1) return;`, so the side effects run once. No WMS callback today. `WmsBolReceipt::STATUS_FAILED` has **no writer** (git grep: only the read in `answer()`), so an OMS `Failure` is unreachable today.
- Existing columns: `result_version` (default 1, never incremented), `callback_status` (default `not_requested`), `callback_attempts`, `callback_last_at`, `callback_last_error`. `source_warehouse` is nullable. **No OMS migration is needed.**
- `buildWmsUrl($facility, $endpoint)` = `resolveWmsUrl(getWmsBaseUrl($facility), $endpoint)`. It strips a `/v3` base for `rest/` endpoints; without that, the call hits Keycloak-gated `/v3/rest/*` → 401. `makeWmsRequest(..., $wrapInArray = true, $options)` retries in-process with `usleep` unless `$options['attempts']` is set, lowercases only the `facility_code` header, and skips auth on `#/rest/#`.
- `ShouldBeUnique` precedent puts the tenant in the id: `GenerateShippingLabelJob` `"generate-label:{$tenant}:{$this->parcelId}"`.

### 2.3 OMS test path
No CI runs OMS tests. `.github/workflows/` on develop has `db-mcp.yml` plus three `docker-*-image.yml`, and a grep for `artisan test|phpunit` returns 0. Tests run locally in a throwaway MySQL + Mongo container pair (memory `oms-laravel-api-has-no-runnable-test-env`), compared per test with `--log-junit` against a develop baseline taken in the same environment. Lint: `vendor/bin/pint --test`. PIT is wms2-only, so OMS mutation checks are hand-rolled: every O-AC names what to break.

### 2.4 DB evidence (read-only, `BEGIN READ ONLY … ROLLBACK`)

| Query | Result |
|---|---|
| DEV `select state, count(*) from billoflading` | CLOSED 2555, OPEN 343, TRUCK_LOADING 3 |
| DEV TRUCK_LOADING BOLs with parcel counts | `31197482` 5, `31197475` 3, `31159288` 16 (all REGULAR); 0 open BOLs with >50 parcels |
| `count(*) = count(shared_unique_bol_id) = count(distinct …)` on 9 DBs (2026-11-20) | equal everywhere: DEV 2901; UAT c1wh 1124, nywh-shipitez 69, nywh-hydra 1013, wsl 2907; PRD c1wh 1180, nywh-shipitez 70, nywh-hydra 81, wsl 2997 → the UNIQUE index builds on every existing DB |
| `pg_indexes` on `billoflading` (DEV + 4 PRD) | no `shared_unique_bol_id` index anywhere |
| DEV sysprops | `WMS_BOL_SHIPPED_OMS_CHUNK_SIZE=40` (chunker: <1 → default, >60 → 60, so 1 is the minimum), `MULTIWAREHOUSE_IDENTIFIER=WSL`, `OUTBOX_STUCK_AGGREGATE_METRIC_ACTIVATED=true` |
| DEV `outbox_message` `ORDER_BATCH_SHIPPED` | 4 rows, 0 chunk rows; Flyway head 2.2.53 |
| landlord-dev / -uat / -prd: `select t.name, c.warehouse from tenant t join tenant_db_configuration c on c.tenant_id = t.id` with `lower()` checks (2026-11-20) | every name and warehouse is lowercase: DEV 6 pairs and UAT 6 pairs (incl. meridiandemo mdle/mdlw); PRD 4 pairs: hydra:nywh, shipitez:c1wh, shipitez:nywh, wineco:wsl. This is the evidence that callback metric tags (`TenantFilter`, lowercased) match the dispatcher's (landlord row), per the A-L3 fix in §3.3 |

`NYWH` is shared by two tenants (hydra, shipitez), so `X-Tenant-ID` is what tells them apart. The OMS MySQL is not reachable; its queries are listed as "to run" in §5.1.

## 3. Design

```
WMS dispatchOne ──POST chunk──▶ OMS finishedShipping
     │ 2xx answer                    │ interim {Status:Success, receipt_id, Processing:true}
     ▼                               ▼ ProcessWmsBolReceiptJob … finalize() (once)
 BolOmsChunkResultService             │ enabled for tenant → callback_status=pending
  .recordSyncAnswer() (ACK/SYNC)      ▼ NotifyWmsBolResultJob (queue wms_notifications)
     │              ◀──POST /rest/bol/finishedShippingResult──┘  BolRestController → .recordCallback()
     ▼
 billoflading_oms_chunk_result (1 row per BOL × chunk) ─▶ status() omsResult ─▶ outboundBolDetails.vue
```

### 3.1 Storage and the replacement rule

**V2.2.54** (transactional; header block per V2.2.47; no GRANT/OWNER): `CREATE TABLE IF NOT EXISTS public.billoflading_oms_chunk_result`. Columns: `id` identity PK; `billoflading_id` bigint NOT NULL (manual FK); `chunk_index` int NOT NULL (0 for a single row), `chunk_count` int NOT NULL; `source` varchar(16) NOT NULL (ACK|SYNC|CALLBACK), `oms_state` varchar(16) NOT NULL (AWAITING|CONFIRMED|ERRORS|FAILURE); `result_version` int NOT NULL DEFAULT 0; `idempotency_key` varchar(64), `oms_receipt_uuid` varchar(36), `oms_receipt_seq` bigint (nullable; OMS `wms_bol_receipt_id`), `message` varchar(500); `totals` text, `errors` text (JSON); `oms_completed_at`, `received_at` NOT NULL, `updated_at` NOT NULL (timestamptz); `CONSTRAINT uk_bol_oms_chunk_result UNIQUE (billoflading_id, chunk_index)`.

It also builds the partial index `ix_bol_oms_chunk_result_awaiting (received_at) WHERE oms_state='AWAITING'` under the README index rule: `SET LOCAL lock_timeout = '2s'`, `DROP INDEX IF EXISTS`, `CREATE INDEX` without `IF NOT EXISTS`. That rule is required because `IndexMigrationLockTimeoutUnitTest` discovers every `CREATE INDEX` from V2.2.49 on, and it is harmless on a brand-new table. It also seeds the sysprop `WMS_OMS_RESULT_OVERDUE_MINUTES='0'` with the V2.2.29 `WHERE NOT EXISTS` guard.

**V2.2.55** follows the V2.2.51 pattern and is added to `IndexMigrationLockTimeoutUnitTest`:
1. `SET LOCAL lock_timeout = '2s'`;
2. a `DO` block that `RAISE EXCEPTION`s listing the duplicate `shared_unique_bol_id` values and their BOL ids;
3. `DROP INDEX IF EXISTS uk_billoflading_shared_unique_bol_id`;
4. `CREATE UNIQUE INDEX uk_billoflading_shared_unique_bol_id ON public.billoflading (shared_unique_bol_id)` (no `IF NOT EXISTS`, no `CONCURRENTLY`).

Postgres UNIQUE admits many NULLs, so the column's nullability is unchanged. **Why two files:** if V2.2.55 fails (duplicate, or lock wait > 2 s behind a closeBOL/truck-loading writer), that tenant goes stale at V2.2.54: the boot stays green, `wms2.flyway.tenant.stale` fires, and the feature still works. `findBySharedUniqueBolId` is correct without the index; it is only slower, at ≤3k rows. If the table and index were one file, a failure would leave the table absent while the new code runs. Then `status()` would throw on every CLOSED BOL detail (the OMS panel breaks), the callback would answer 500 (24 h of OMS retries), and the sync writer would fail silently.

**Entity:** explicit snake_case `@Column` names (`EntityColumnNameResolutionArchTest`). `totals`/`errors` use `@Column(columnDefinition = "text")`, because the Postgres IT profile runs `ddl-auto=validate`; `text`, not jsonb, keeps H2 entity DDL valid. `@GeneratedValue(IDENTITY)`. The repository is in `repo/jpa/` and has no `@RepositoryRestResource` (SDR detection is `ANNOTATED`).

**Write algorithm** (one `tenantTransactionManager` transaction, READ COMMITTED, exact under concurrency). The implementer writes the SQL; these are the contract:
1. `INSERT … ON CONFLICT (billoflading_id, chunk_index) DO NOTHING RETURNING id`. A row back → it was new, `prev = null`, done.
2. Otherwise `SELECT oms_state, source, result_version, oms_receipt_uuid, oms_receipt_seq, oms_completed_at … FOR UPDATE`, which gives `prev` and locks the row.
3. Evaluate the rule below in Java. If it replaces, run `UPDATE … WHERE id = ?` (`received_at` untouched). `written` = rowcount 1.

**Replacement rule.** Rank: ACK 0 < SYNC 1 < CALLBACK 2. Incoming `I` replaces existing `E` iff:
- (a) `E` is AWAITING and `I` is final (SYNC or CALLBACK); or
- (b) both are final, and they are the same receipt (uuids equal, or either null), and either `rank(I) > rank(E)`, or both are CALLBACK with `I.result_version > E.result_version`; or
- (c) both are final, `I` is CALLBACK, the uuids are distinct and non-null, and `I` is the newer receipt: `I.oms_receipt_seq > E.oms_receipt_seq` when both are non-null (a per-tenant auto-increment that follows the supersede chain, so equal-second completion times still order correctly). Otherwise `I.oms_completed_at > E.oms_completed_at`, strictly, with a null `E` value counting as older. **Defensive:** the OMS dedupes on `bol_key + payload_hash` and v2 has no BOL reopen, so (c) can fire only when the chunk size changes between a terminal-row requeue and its resend.

An ACK never writes over an existing row. Consequences: a final verdict is never downgraded; a newer OMS receipt for the same chunk wins by completion time, so a late callback for a superseded receipt cannot overwrite a newer one; the overdue clock (`received_at`) is the first write. Accepted edge, rare (needs a chunk revision plus a lost callback): under (a), an older receipt's late final verdict can replace a newer receipt's ACK, which ends that newer receipt's overdue clock. If the newer callback is then lost, the WMS shows the older verdict with no overdue signal. Today `result_version` is always 1, so (b)'s version clause is future-proofing and "first final callback wins" is the operative rule within a receipt.

**Retention: keep (no purge).** Rows are BOL history, like `billoflading`. Volume is about 40 rows/week on WineCo PRD, `errors` is bounded by chunk size (≤60), and a purge would bring back the "verdict vanished → NO_RECORD" read this table fixes. Revisit at 1M rows per tenant.

### 3.2 Sync verdict writer (WMS)

`BolOmsChunkResultService.recordSyncAnswer(OutboxMessage msg, String answer)`, `@Transactional(value = "tenantTransactionManager", propagation = REQUIRES_NEW, rollbackFor = Exception.class)`, on a separate bean (no self-invocation). It is called in `dispatchOne`'s 2xx branch after the `markSent` attempt: in the SENT path, and in the SENT_UNRECORDED path before its `return`. Each call is in its own `try { … } catch (RuntimeException e) { LOG.warn }`, so it can never reach the outer catch, which would `markRetry` a delivered message.

- Scope: only `process_type = ORDER_BATCH_SHIPPED`. `BILL_OF_LADING`: bol = aggregateId, 0/1. `BILL_OF_LADING_CHUNK`: bol = aggregateId / SPAN, i = aggregateId % SPAN, N from the key's `-C(\d+)of(\d+)$`.

| Answer (`OmsResponseClassifier` unchanged) | `oms_state` / `source` |
|---|---|
| root `Processing: true`, or (fallback until the OMS marker ships) `Status: Success` + `Message` `^Received \d+ parcels; processing$` | AWAITING / ACK; `oms_receipt_uuid` = root `receipt_id` if present |
| `Status: Success` otherwise | CONFIRMED / SYNC |
| `Status: Error` | ERRORS / SYNC; `errors` = `Result` ids as `{unique_id, reason: null, message: null}` |
| `Status: Failure` | FAILURE / SYNC |
| unrecognized | no write |

**No metric here:** `recordOmsVerdict` already counts a sync `Error`/`Failure`.

### 3.3 Callback endpoint (WMS)

`BolRestController extends AbstractRestController`, `@RequestMapping("/rest/bol")`, with no `@RequiresFunction` and no public-handler annotation (FunctionGuardArchTest G-1/G-2, PublicHandlerContractArchTest). `SecurityConfiguration` is untouched: `/rest/**` is already permitAll, internal-only, JWT deferred.

`POST /rest/bol/finishedShippingResult` takes **one JSON object**; the OMS sends it with `wrapInArray: false`. DTO `BolShippingResultDto extends AbstractWebServiceDto`. **Contract fixture.** The WMS DTO test deserializes it verbatim and the OMS job test asserts the request body equals it, which replaces a verify script:

```json
{"facility_code":"WSL","receipt_id":"6f1c…","receipt_seq":48213,"result_version":1,"bol_id":"101226(5)",
 "shared_unique_bol_id":"dc34317a-…","chunk_index":0,"chunk_count":1,
 "idempotency_key":"9b2e…-uuid","event_version":11135,
 "Status":"Error","Message":"2 of 55 parcels were not shipped","Result":["128499","128500"],
 "errors":[{"unique_id":"128499","reason":"NO_LABEL","message":"…"},{"unique_id":"128500","reason":"NOT_FOUND","message":"…"}],
 "totals":{"total":55,"shipped":53,"already_shipped":0,"not_found":1,"no_label":1,"error":0},
 "started_at":"2026-11-19T18:01:02Z","completed_at":"2026-11-19T18:02:11Z"}
```

| Case | Answer | Side effects |
|---|---|---|
| `validateWarehouse` fails | 400 + `e.getErrorMap()` | FAILED service-log row |
| `chunk_index`/`chunk_count` null | parse the echoed `idempotency_key` `-C(\d+)of(\d+)$`; else 0/1 | — |
| `count < 1`, `index ∉ [0,count)`, or `Status` ∉ {Success, Error, Failure} | 400 | FAILED log row |
| no BOL for the uuid | **404 `{"status":"unknown_bol"}`** (terminal for the OMS) | FAILED log row, nothing stored |
| written or no-op (duplicate/stale) | **bare 204, no body** (`ResponseEntity.noContent().build()`; a 204 carries no body on the wire, and the OMS reads any 2xx as sent) | RECEIVED log row `ORDER_BATCH_SHIPPED_RESULT`, in a log-only try/catch |
| escaped runtime exception | `logEscapedFailure(...)`, rethrow → 5xx (the OMS retries) | — |

The UNIQUE index makes a second BOL for one uuid impossible, so there is no ambiguous-match branch. The BOL lookup, chunk resolution and write all run inside `recordCallback`'s `tenantTransactionManager` transaction (`rollbackFor = {BusinessException.class, FacadeException.class}`); the controller holds no transaction (OSIV off).

- **Truncation:** `idempotency_key` → 64, `message` → 500, each `errors[].message` → 500. An over-length echo is stored truncated and never 500s.
- **Count check:** a WARN, not a rejection, when the body's `chunk_count` differs from the existing row's or the outbox count.
- **Metric:** when `written` and the new state ∈ {ERRORS, FAILURE} and `prev` ∉ {ERRORS, FAILURE}, `oms_rejected` +1 with `tenant`, `facility`, `processType=ORDER_BATCH_SHIPPED_RESULT`, plus one WARN naming the BOL id, chunk `i/N`, receipt and error count. Tag values come from `TenantContext`, set by `TenantFilter` (lowercased). The dispatcher uses the landlord row, which is lowercase on landlord-dev and landlord-prd (§2.4), so the series match. The three tag keys equal the existing meter's.

### 3.4 Status rollup + overdue (WMS)

The DTO gains one component at the end, `OmsResult omsResult`. It is null when the BOL has no result rows, and null is absent on the wire (NON_NULL).

```java
record OmsResult(OmsState state, int chunkCount, int confirmed, int errors, int failure,
                 int awaiting, int overdue, int unreported, List<ChunkResult> chunks)
record ChunkResult(int chunkIndex, int chunkCount, OmsState state, String source, int resultVersion,
                   String message, List<ChunkError> errors, Map<String,Number> totals,
                   Instant omsCompletedAt, Instant receivedAt, Instant updatedAt)
record ChunkError(String uniqueId, String reason, String message)
enum OmsState { FAILURE, ERRORS, OVERDUE, AWAITING, UNREPORTED, CONFIRMED }
```
- **chunkCount:** `chunkCountOf(outbox rows)` when outbox rows exist, else the maximum `chunk_count` of the result rows.
- **Callbacks expected** for the tenant ⇔ `WMS_OMS_RESULT_OVERDUE_MINUTES > 0`. The sysprop is set when the tenant's OMS callback is enabled (§5.1). If expected: an AWAITING row whose `received_at < now − minutes` is OVERDUE; otherwise it is AWAITING. If not expected: AWAITING rows count as UNREPORTED (UI: neutral "Not reported"), so tenants without callbacks never show an endless "Awaiting".
- The rollup is evaluated **per chunk index 0..chunkCount−1**. A row with `chunk_index ≥ chunkCount` (stale, from an earlier partition) is ignored and logged at WARN. `unreported` = the number of indexes with no counted row, clamped ≥ 0. A chunk with no row (delivered before P1, or its writer failed) is unreported.
- **Rollup, worst first:** FAILURE › ERRORS › OVERDUE › AWAITING › UNREPORTED › CONFIRMED. A BOL is CONFIRMED only when every chunk has a CONFIRMED row.
- **Purged outbox rows** with result rows present: transport `state = CONFIRMED`, `chunkCount` per the rule above, and `confirmed = chunkCount` (the existing rule: rows leave only as SENT). Previously this was `NO_RECORD/PURGED`.
- The transport fields (`state`, `confirmed`, `pending`, `failed`, `failedChunks`) are unchanged. "Delivered" and "OMS result" are separate axes.
- `status()` stays `readOnly` on `tenantTransactionManager`; the gate `WEB_UI_VIEW_BILL_OF_LADING` is unchanged.

**Overdue gauge:** `MultiGauge wms2.bol.oms_result.overdue{tenant,facility}`, in `OutboxDispatcherJob.runLane`'s housekeeping (DEFAULT lane, advisory lock 100008 holder).
- It is sampled per tenant next to `sampleStuckAggregates()`, in its own try/catch.
- The query counts AWAITING rows older than the threshold, using the partial index; it is skipped when minutes = 0.
- All rows are re-registered with `overwrite=true` each tick, and **cleared with `register(List.of(), true)` in the lock-not-acquired and no-tenants branches**, like the stuck gauges.
- Alert: `max by (tenant,facility) (wms2_bol_oms_result_overdue) > 0 for 15m`.
- Alert (P1 review r3 R3-2): `sum by (tenant,facility) (increase(wms2_bol_oms_result_overdue_sample_failed_total[15m])) > 0`. On a sample failure the job re-exports the tenant's last good value for up to 15 min, then drops the row, so the overdue alert resolves; this counter alert is what keeps a persistent sampling failure visible. Both rules ship together.
- Horizon (as built): AWAITING rows older than max(48 h, 2 × the threshold) count as UNREPORTED and leave the gauge; the threshold is capped (P1 review r3 R3-5).

### 3.5 OMS changes (P2, rebased onto SBDEV-4073 P103)

- **`answer()` interim** adds `'receipt_id' => $receipt->receipt_uuid, 'Processing' => true`. The final answers are unchanged. The envelope stays 200 `Status: Success`: no X-OMS-Async, no 202, transfers unchanged.
- **`receive()`** adds `chunk_index` and `chunk_count` from `$params` to `header`. The existing `array_filter` callback keeps an int 0. The header is not part of identity.
- **Config** (`config/wms.php`): `endpoints.bol_shipping_result`, env `WMS_BOL_SHIPPING_RESULT_ENDPOINT`, default `rest/bol/finishedShippingResult`; `finished_shipping.callback_enabled`, `WMS_FINISHED_SHIPPING_CALLBACK_ENABLED`, default false; `finished_shipping.callback_tenants`, `WMS_FINISHED_SHIPPING_CALLBACK_TENANTS`: comma list of `tenant:facility` (case-insensitive, whitespace-tolerant, e.g. `shipitez:c1wh`; `tenant:*` = every facility of that tenant; malformed entries WARN and are skipped); `*` = all, empty = none (P2 review sec L4). It is keyed on the tenant because `NYWH` is shared by hydra and shipitez; `finished_shipping.callback_queue`, default `wms_notifications`. "Enabled for receipt" = flag on AND (list is `*` OR `"{tenant}:{source_warehouse}"` or `"{tenant}:*"` listed). A blank tenant fails closed.
- **`finalize()`**: a separate block after the `$closed === 1` guard and **before P103's closing `if (! $complete) { $this->reportIncomplete(...); }`**. P103 keeps `reportIncomplete()` as the last statement on purpose: `report()` can throw if Laravel's handler cannot build or write its logger, and nothing that must happen after the receipt closes may sit behind it (P103 review L-2). The signature `finalize(int $receiptId, array $counts)` stays unchanged, because P103's test helper `finalizeAgain()` calls it by reflection. The cases: not enabled → leave `not_requested`; empty endpoint or null `source_warehouse` → `not_configured`; otherwise a conditional `callback_status = pending WHERE callback_status = not_requested`, and dispatch only if that hit one row. The block is wrapped in `try { … } catch (\Throwable $e) { Log::error(...) }`. It logs only and calls **no `report()`**, so a throwing reporter in this block cannot skip `reportIncomplete()`.
- **`NotifyWmsBolResultJob`** (`ShouldQueue, ShouldBeUnique`, `RunsInDispatchingTenant`): `uniqueId = "bol-result:{$tenantName}:{$receiptId}:{$resultVersion}"`, `uniqueFor` 7200 s, renewed at every attempt so a live job keeps its lock and a lost job's lock lapses within 2 h (P2 review L-1); `retryUntil() = now()+24h`, which takes precedence over the worker's `--tries=3`; queue = `callback_queue`. `handle()`: 1. Return without release if the receipt is not enabled (the flag was turned off) or `callback_status ≠ pending`. The receipt stays `pending`, and the watchdog resumes it when the flag is back. 2. Build the §3.3 body (`receipt_seq` = `wms_bol_receipt_id`). `Result`/`errors` are the `UNPROCESSED_STATUSES` positions ordered by `seq`; totals come from the receipt counters as built (P2 review conformance L2: shipped positions are pruned after 90 days, counters are not, so the body stays byte-stable on a late retry). `Status`: completed → Success; completed_with_errors → Error; failed → Failure (unreachable today, §2.2). No per-attempt fields, so the body is byte-stable. 3. Call `WmsApiService::notifyBolShippingResult($facility, $body)`: `buildWmsUrl()` (→ `resolveWmsUrl`, strips `/v3`), then `makeWmsRequest($url, $body, 'POST', $facility, false, ['attempts' => 1, 'timeout' => 30])`, then `logWmsRequest`. 4. Map the outcome:

  | WMS answer | callback_status | Next |
  |---|---|---|
  | 2xx | `sent` | done |
  | 404 with body `"status":"unknown_bol"`, or 400/422 | `failed` | terminal + `report()` |
  | bare 404 (deploy skew), 401/403, 409, 5xx, connection error | `pending` | `$this->release([60, 300, 900, 3600][min($this->attempts() - 1, 3)])`. **An explicit delay:** a manual `release()` ignores `backoff()` and defaults to 0 |

  Every attempt increments `callback_attempts` and sets `callback_last_at` and `callback_last_error`. `failed()` (retryUntil exhausted) sets `failed` + `report()`.
- **`watchdog()`**: a **separate** query from the existing `whereNull('completed_at')` one. It selects `callback_status = pending AND COALESCE(callback_last_at, completed_at) < now() − 75 min AND enabled`, oldest first, limit 100, and re-dispatches; only real dispatches are counted (P2 review M-1). `ShouldBeUnique` keeps the lock through `release()`, so this is a no-op while a job is backing off. The summary line gains `callback_requeued=N`.
- **Queue: `wms_notifications`.** Evidence: it is in the general worker's `--queue=` list in `docker-compose.yml:165`, `.dev.yml:66` and `.staging.yml:78`, and `wms-outbound` appears in no compose file or code. **Assumptions** (from the compose grep only, so §10 Q2 gates the flag): prod Portainer's worker also drains `wms_notifications` (the QA-complete job `ProcessWmsNotificationJob` queues there), and prod has no `wms-outbound` worker. Trade-off: this lane is shared with QA notifications, which go to the same WMS. `callback_queue` lets ops move it later.

### 3.6 Web UI (P3) — `outboundBolDetails.vue`

When `omsStatus.omsResult` is present, an "OMS result" row appears below "OMS notification":
- **Chip:** Failure red, Errors orange, OMS overdue deep-orange, Awaiting grey, Not reported grey-outline, Confirmed green.
- **Coverage:** "x of N chunks reported" when `unreported > 0`. "Reported" means a counted row; an ACK row older than the AWAITING horizon counts as unreported, as in the §3.4 rollup (P3 review L6). Summed totals ("53 shipped · 2 not shipped"), plus "(totals from k of N chunks)" when sync rows (totals=null) are among them (P3 review M1).
- **Failed chunks:** for each ERRORS/FAILURE chunk, "Chunk i+1 of N", its message, and a list of `unique_id — reason — message`. More than 20 rows collapse behind "show all".

The "Delivered (HTTP 2xx)" caption and the transport requeue button are unchanged; no resend control is added. With no `omsResult`, the page renders exactly as today.

## 4. File change summary

| Repo | File | Type |
|---|---|---|
| wms2-api | `V2.2.54__billoflading_oms_chunk_result.sql`, `V2.2.55__billoflading_shared_unique_bol_id_unique.sql`, `model/BillofladingOmsChunkResult.java`, `repo/jpa/BillofladingOmsChunkResultRepository.java`, `service/BolOmsChunkResultService.java`, `controller/rest/BolRestController.java`, `json/BolShippingResultDto.java` | Add |
| wms2-api | `OutboxDispatchService.java`, `BolOmsNotificationService.java`, `BolOmsNotificationStatusDto.java`, `OutboxDispatcherJob.java`, `repo/jpa/BillofladingRepository.java`, `WmsConstants.java`, `IndexMigrationLockTimeoutUnitTest.java` | Modify |
| oms-laravel-api | `app/Jobs/Wms/NotifyWmsBolResultJob.php` | Add |
| oms-laravel-api | `BolReceiptService.php`, `WmsBolReceipt.php`, `WmsApiService.php`, `config/wms.php`, `WmsBolReceiptsWatchdogCommand.php`, design doc | Modify |
| wms2-web-ui | `outboundBolDetails.vue`, `outboundBolOmsStatus.spec.js` | Modify |

## 5. Phased implementation

### 5.1 Prerequisites

| Item | Detail |
|---|---|
| Flyway | V2.2.54 and V2.2.55 were free on every remote ref and local worktree on 2026-11-20; re-sweep right before the P1 PR (memory `flyway-version-pick-sweep-all-remote-branches`) |
| UNIQUE index | for any tenant DB onboarded after 2026-11-20, re-run `select count(*), count(shared_unique_bol_id), count(distinct shared_unique_bol_id) from billoflading` before deploying P1; all three must be equal. A duplicate makes V2.2.55 fail: the tenant goes **stale** at V2.2.54 (boot green, `wms2.flyway.tenant.stale` fires, every later V2.2.x waits behind it) until the duplicate is fixed and the app restarts. The feature works meanwhile |
| Sysprop | `WMS_OMS_RESULT_OVERDUE_MINUTES` is seeded 0. Set it per tenant (proposed 180) in the same change that adds that tenant to `CALLBACK_TENANTS` |
| OMS env | `WMS_FINISHED_SHIPPING_CALLBACK_ENABLED` (false), `WMS_FINISHED_SHIPPING_CALLBACK_TENANTS`, optional `WMS_BOL_SHIPPING_RESULT_ENDPOINT` |
| OMS data (to run; MySQL not reachable) | per tenant: `SELECT facility_code, wms_url FROM wms_url_lut`. `facility_code` must equal the WMS identifier, and `wms_url` resolves via `resolveWmsUrl`. Also analysis §5.4 (NULL-key receipts, `callback_status`, `source_warehouse` case and nulls) |
| Deploy order | P1 WMS on every target env → P2 OMS with the flag off (the marker and header are harmless alone) → **UAT c1wh end-to-end gate** (§8) → PRD flag on for `shipitez:c1wh`, then widen → P3 any time after P1 (null-safe) |
| Workers | confirm with devops that prod Portainer drains `wms_notifications` (§3.5 assumption) |
| Peer work | **SBDEV-4073 P103 merges first** (`feature/SBDEV-4073-bol-receipt-incomplete-report`). **Open gate:** as of 2026-11-20 that branch is local-only, not on origin (`git ls-remote --heads origin` has no 4073 head). Before the P2 PR, re-check `finalize()` against what actually merged. P2 rebases onto it, which is mechanical: the callback block is separate, after the `$closed === 1` guard and **before** P103's final `if (! $complete) { $this->reportIncomplete(...); }` (§3.5). Keep `finalize(int $receiptId, array $counts)`, or update P103's reflection helper `finalizeAgain()`. P103 quotes BOL ids as `(BOL "%s")` in `WmsBolReceiptIncompleteException` and the watchdog's "has stalled" exception, so any 3757 test or log assertion on those messages must match the quotes. 3757's tests are **appended at the end** of `LegacyWmsFinishedShippingAsyncTest.php`, after P103's tests and its `finishLogLevels`/`finalizeAgain` helpers |
| Leases | `.claude/scripts/ticket-lease.sh claim SBDEV-3757` before each worktree |

### 5.2 P1 — WMS API (`v2/wms2-api`, `feature/SBDEV-3757-oms-chunk-result`, risk Medium, ~1.5 d)

> **Implementation status (2026-11-20):** PR [wms2-api#685](https://github.com/SiteBossInc/wms2-api/pull/685) into develop, ✓ merged(SBDEV-3757: wms2-api#685 84201b75, 2026-11-20). Commits `adbd451c` (feature), `eb449ea5`/`855eb38d`/`1519e285`/`a7cebe61` (review rounds 1–4). Full `mvn verify` on 1519e285: surefire 10673/0F, failsafe 1375/0F (develop 4d29e576 baseline 10567/0F, 1342/0F). Reports: `.omc/research/SBDEV-3757-P1-{impl-report,review-*,fix-report,docs}.md`. Deviations from this plan, all reviewed: chunk_count ceiling 99 999; AWAITING horizon max(48 h, 2×threshold), threshold capped 30 d; lockForUpdate returns a projection; totals `Map<String,Number>`; far-future completed_at clamped (not 400); receipt_id required on callbacks; SYNC may replace SYNC; second alert on `overdue_sample_failed`.
>
> **On dev (2026-11-20):** merged 15:38 UTC as `84201b75` (pinned to graded head `a7cebe61`, base `4d29e576`, no conflicts; PR CI `test` green 20m27s). develop run 44765347241 test+build success; DEV serves `develop-84201b75`; DEV tenant `dev_wh01_om1` applied V2.2.54 + V2.2.55 (`success=t`, 16:10 UTC), indexes `uk_bol_oms_chunk_result`, `ix_bol_oms_chunk_result_awaiting`, `uk_billoflading_shared_unique_bol_id` present, sysprop seeded 0. Manual DEV tests M1–M9 not yet run.

> **P2 on dev (2026-11-21):** oms-laravel-api#1032 merged 01:55 UTC as `119fbdfc`, pinned to head `ea77b2d3`, base `39042e26`. Commits: `aeb24d52` implementation; `829b650a`, `573197b4`, `f040ab85`, `4ac7fc33` review fix rounds; `52c10d75` merge of develop (#1029 SBDEV-3092, #1030 SBDEV-4180; clean auto-merge touching `WmsApiService.php` and `config/wms.php`, reviewed: no semantic conflict); `ea77b2d3` comment reserving the `bol_result` circuit name. Reviews: code, security and conformance, then re-review rounds r2–r5 and the merge review, ending APPROVE. Real bugs caught during review: a revised unchunked BOL was never sent (r2 M1); renewal force-released another job's unique lock (found by the DB-store test, fixed with a per-job `$lockOwner`); a non-UTF-8 WMS error body broke `settle()` (MySQL 1366). Suite on the merge vs develop `39042e26`, per-test junit: +46 new, all pass; 4 pass→fail, each identical to develop when rerun in isolation, none in P2 files. Pint: no new lines. Deploy: run 44853000441 built and pushed the image, and Portainer updated the DEV api, queue worker, scheduler and reverb services. **Callbacks are OFF** (`WMS_FINISHED_SHIPPING_CALLBACK_ENABLED` defaults false). The proposed overdue threshold was raised to 180 min (P2 re-review L11). Reports: `.omc/research/SBDEV-3757-P2-*`.

> **P3 on dev (2026-11-21):** wms2-web-ui#213 merged 02:08 UTC as `bffafabf`, pinned to head `18c62235` (base `52fcaa90`, an ancestor, no conflicts). PR CI `test` and `build-check` passed. develop run 44854224354: test and build success, image `sha-bffafabf` pushed, Portainer update success. Commits: `e358d5c` implementation; `6a72255` review fixes (M1 "totals from k of N chunks", AA chip contrast, paged error list, missing tests); `18c6223` empty `{}` totals treated as none. Review: r1 CHANGES → r2 APPROVE (+1 Low, fixed) → r3 APPROVE with no findings. Jest: 3349 tests, 0 failing (develop: 3326, 0 failing). Reports: `.omc/research/SBDEV-3757-P3-*`.

Test surfaces:
- `BolOmsChunkResultServiceIT extends BasePostgresIntegrationTest`: real write algorithm, `SimpleMeterRegistry`. Runs W1–W3.
- `BolRestControllerUnitTest extends BaseControllerUnitTest`: service mocked. Runs W4.
- Unit tests: W5–W8.

Every new assertion is mutation-checked (break the named line, confirm red).
- **W1** A callback Error for a single-row BOL (0/1) writes one row (ERRORS, CALLBACK, v1, errors JSON, uuid) and one RECEIVED `ORDER_BATCH_SHIPPED_RESULT` log row. *Break:* skip the write → red.
- **W2** Replacement matrix (rule §3.1): ACK→CALLBACK replaces; CALLBACK→ACK no write, `updated_at` unchanged; ACK→ACK no write, `received_at` kept; ACK→SYNC replaces; SYNC→CALLBACK (same/null uuid) replaces; CALLBACK→SYNC no write; CALLBACK v2 → CALLBACK v1 no write; CALLBACK(uuid A, t1) → CALLBACK(uuid B, t2>t1) replaces; CALLBACK(B, t2) → late CALLBACK(A, t1) no write; ACK(B) → CALLBACK(A) replaces (A final), then CALLBACK(B, later) replaces; tie: CALLBACK(A, seq 10, t) → CALLBACK(B, seq 11, same second t) replaces, and the reverse order writes nothing. *Break:* each of (a), (b) and (c) → its named cases red.
- **W3** Metric, on Postgres: AWAITING→ERRORS by callback +1 with one WARN; the same callback again +0; SYNC ERRORS then callback ERRORS +0; callback Success +0. Tag keys = {tenant, facility, processType}; tag values = the lowercase tenant/facility the dispatcher emits for the same tenant. *Break:* return `prev = null` from step 2 → "SYNC ERRORS then callback ERRORS" red, naming the counter.
- **W4** Controller: unknown uuid → 404 `unknown_bol`, no write; facility mismatch → 400 with a FAILED log row; null chunk fields → parsed from the key; invalid index or unknown Status → 400; success → 204 with an **empty body**; a 129-char key → stored truncated to 64. *Break:* return a body on 204 → red.
- **W5** Sync writer (`OutboxDispatchServiceUnitTest` + service unit): marked interim → AWAITING/ACK with the uuid; regex-only interim → AWAITING; Success/Error/Failure mapped; non-BOL process types → no call; writer throws → row still SENT, no `markRetry`, no FAILED log; SENT_UNRECORDED path also calls it. *Break:* delete the writer call's own try/catch (or rethrow from it) → the "throws" case reds.
- **W6** Classifier: the marked interim body → ACCEPTED. *Break:* make `hasPerRecordFailures` treat `Processing` as a failure → red.
- **W7** `status()`: 7 chunks {C0–C5 CONFIRMED, C6 ERRORS} → ERRORS with C6's errors listed; 3 CONFIRMED + 4 missing → UNREPORTED, `unreported=4`; chunkCount 3 with CONFIRMED rows at {0, 1, 3} → UNREPORTED, `unreported=1` (row 3 ignored); AWAITING with sysprop 120 and older → OVERDUE; younger → AWAITING; AWAITING with sysprop 0 → UNREPORTED; outbox purged + rows present → transport CONFIRMED, chunkCount from the rows; outbox present → chunkCount from the outbox; no rows → `omsResult` absent; wire names pinned (`omsNotificationStatus_wireFieldNames`). *Break:* drop the `unreported` term → the 3+4 case reds; count rows instead of indexes → the {0,1,3} case reds; ignore the sysprop gate → the sysprop-0 case reds.
- **W8** Gauge (`OutboxDispatcherJobUnitTest`): the lock holder registers per-tenant rows; sysprop 0 → no row; lock not acquired → rows cleared; no tenants → cleared; a sampler exception doesn't stop dispatch. *Break:* remove the clear → the lock-lost case reds.
- **W9** V2.2.54 and V2.2.55 apply on Testcontainers and re-run clean. V2.2.55 with a seeded duplicate raises naming the BOL ids. `IndexMigrationLockTimeoutUnitTest` pins 2 s for both V2.2.54 and V2.2.55. *Break:* remove the DO guard → the "names the ids" assertion reds (Postgres's own 23505 does not list BOL ids); remove V2.2.54's `SET LOCAL` → the pin test reds. Rails green: `FunctionGuardArchTest`, `PublicHandlerContractArchTest`, `TransactionManagerArchTest`, `HttpInTransactionArchTest`, `SelfInvokedTransactionalArchTest`, `EntityColumnNameResolutionArchTest`, `SecurityConfigurationLinePinContractTest`, `Sbdev3017TrancheGateContextTest` (234), `TenantCacheKeyUnitTest`, `*Contract*`; no SDR route for the new repository.

### 5.3 P2 — OMS (`v2/oms-laravel-api`, base `develop` after P103, `feature/SBDEV-3757-bol-result-callback`, risk Medium, ~1.5 d)

PR into `develop`; never push protected branches; merge only on owner approval. Tests: appended to `tests/Feature/Legacy/LegacyWmsFinishedShippingAsyncTest.php`, plus new `tests/Feature/Wms/NotifyWmsBolResultJobTest.php` (`Http::fake`, `Queue::fake`, `withFakeQueueInteractions`). Each AC names its hand-rolled mutation.
- **O1** The interim answer has `receipt_id` and `Processing === true`; the final answers have neither. *Break:* drop the keys.
- **O2** The header stores `chunk_index` 0 and 3 / `chunk_count` 7; a single-row payload stores neither. *Break:* switch to an `array_filter` without the callback → the chunk-0 case reds.
- **O3** Dispatch rules: flag off → `not_requested`, no job; tenant not listed → `not_requested`; `hydra:nywh` listed while the receipt is shipitez/nywh → not dispatched; empty endpoint or null `source_warehouse` → `not_configured`; enabled → `pending` + exactly one job on `wms_notifications` even if finalize runs twice. Also: with an incomplete receipt and the callback enabled, the job is dispatched even when `report()` throws inside `reportIncomplete()` (a fake reporter that throws). When the callback block throws and the reporter also throws, `reportIncomplete()` still runs. *Break:* remove the `WHERE callback_status = not_requested` condition → the "twice" case reds; move the dispatch after `reportIncomplete()` → the throwing-reporter case reds; add `report()` to the block's catch → the both-throw case reds.
- **O4** Request shape: URL is `buildWmsUrl`'s result, including a `/v3`-suffixed `wms_url` → `{host}/rest/bol/finishedShippingResult`; headers `X-Tenant-ID` and `facility_code`, no `Authorization`; the body equals the §3.3 fixture as a single object, identical across two attempts. *Break:* `wrapInArray` true → red; concatenate the URL → the `/v3` case reds.
- **O5** Outcomes: 2xx → `sent`; `unknown_bol` 404 or 400 → `failed` + one `report()`, no release; bare 404 / 503 → `pending`, `assertReleased(delay: 60)` on attempt 1 and 300 on attempt 2; `failed()` → `failed` + `report()`. *Break:* `release()` with no argument → red.
- **O6** The watchdog re-dispatches an enabled `pending` receipt older than 75 min, and ignores `sent`/`failed`/`not_requested`, as well as `pending` when the flag is off, and a `pending` receipt whose last attempt was 5 min ago. *Break:* drop the age predicate → the 5-min case reds.
- **O7** Flag turned off after dispatch → `handle()` sends no HTTP and the receipt stays `pending`. *Break:* remove the enabled re-check.
- **O8** Two tenants, same receipt id → two distinct `uniqueId`s, both dispatched. *Break:* drop the tenant from `uniqueId`.
- Gate: `vendor/bin/pint --test`; full suite per test vs the develop baseline (junit diff) on its own container pair.

### 5.4 P3 — Web UI (`v2/wms2-web-ui`, `feature/SBDEV-3757-oms-result-ui`, risk Low, ~0.5 d)

Jest, `outboundBolOmsStatus.spec.js`:
- **U1** ERRORS → "Errors" chip + chunk line with unique_id/reason/message.
- **U2** all CONFIRMED → green, no list.
- **U3** OVERDUE → "OMS overdue".
- **U4** UNREPORTED → "Not reported" + "x of N chunks reported".
- **U5** J1–J3 fixtures (no `omsResult`) unchanged, no block.
- **U6** no new resend control; requeue still tied to `failed > 0`.
- **U7** OMS-supplied text (`chunks[].errors[].uniqueId/reason/message`, `chunks[].message`) renders through `{{ }}` interpolation only, never `v-html` (P1 security review L5: the text is caller-controlled). Field names on the status API are camelCase (`uniqueId`); `unique_id` exists only on the callback wire.

*Breaks:* U1 drop the error list; U2 map CONFIRMED to grey; U3 map OVERDUE to the AWAITING label; U4 drop the "x of N" line; U5 render the block unconditionally; U6 add a resend button; each makes its own case red.

## 6. Backward compatibility

| Aspect | Before | After | Impact |
|---|---|---|---|
| OMS interim answer | `{Status, Message, Result}` | + `receipt_id`, `Processing` | classifier unaffected (W6) |
| `omsNotificationStatus` JSON | 11 fields | + `omsResult` when rows exist | additive; NON_NULL hides null |
| Purged-rows BOL with result rows | `NO_RECORD/PURGED` | `CONFIRMED` + chunkCount | intended |
| `oms_rejected` | sync Error/Failure | + callback transitions (`processType=ORDER_BATCH_SHIPPED_RESULT`) | same keys. **Known residual double count:** a finished chunk re-POSTed (SENT_UNRECORDED reclaim or requeue) is answered with the final Error, and `recordOmsVerdict` counts it again under `ORDER_BATCH_SHIPPED`; rare, accepted |
| `billoflading` | no index on `shared_unique_bol_id` | UNIQUE index | a future duplicate insert fails; the only writer sets a random UUID |

**What does NOT change:** outbox delivery semantics; `OmsResponseClassifier`; the transport `state` enum; `SecurityConfiguration`; gating; transfer BOLs; the OMS 200 envelope and finishedShipping intake; supersede chaining; OMS migrations; compose files; Service Log resend.

## 7. Testing strategy

Unit/IT tests are named in §5.2–§5.4.

### 7.1 Manual test plan (`wms-dev-probe`; snapshot/restore everything listed under Steps)

| Scenario | Env | Precondition query → dev count | Steps | Expected | Pass/Fail |
|---|---|---|---|---|---|
| M1 Callback Error | DEV | `select count(*) from billoflading where state='CLOSED' and shared_unique_bol_id is not null` → **2555** | pick a closed **single-row** BOL; POST the fixture with its uuid, 0/1, `WSL`, `X-Tenant-ID`. Restore: the result row, the `message` row, the `rest_idempotency` row | 204; row; BOL screen Errors + parcels; `oms_rejected` +1 | ✅ 2026-11-25, BOL 30224982: 204; CALLBACK/ERRORS row; rollup ERRORS with 2 parcels + reasons; RECEIVED log row; `oms_rejected{processType=ORDER_BATCH_SHIPPED_RESULT}` absent → 1. API level, UI not opened |
| M2 Duplicate + stale | DEV | same → 2555 | repeat M1; then send the same uuid with an earlier `completed_at` | 204 both; unchanged; no metric | ✅ 2026-11-25: byte-identical repeat → 204 replayed by `IdempotencyFilter` (no log row); same receipt/version as `Success` with earlier `completed_at` → 204, row unchanged, metric still 1 |
| M3 Unknown BOL / wrong facility | DEV | `… where shared_unique_bol_id='00000000-0000-0000-0000-000000000000'` → **0** | POST the zero uuid; POST `facility_code=XXX` | 404 `unknown_bol`; 400; FAILED log rows | ✅ 2026-11-25: zero uuid → 404 `unknown_bol`; `XXX` → 400 `WRONG_FACILITY_CODE`; extra `Status: Bogus` → 400 `FIELD_MALFORMED_FORMAT`; FAILED log rows, nothing stored, 4xx not cached |
| M4 End-to-end async chunks | DEV | `select count(*) from billoflading where state='TRUCK_LOADING'` → **3**, of which `31159288` has 16 parcels | **Prereqs:** M8 passes on OMS DEV (`wms_url_lut` WSL → wms-api.dev). OMS DEV env `WMS_FINISHED_SHIPPING_ASYNC_THRESHOLD=3`, `CALLBACK_ENABLED=true`, `CALLBACK_TENANTS=wineco:wsl` go in through a container env change plus `config:cache` or a restart, and a worker restart (owner: Nam or devops; this session has no OMS DEV shell). WMS sysprops `WMS_BOL_SHIPPED_OMS_CHUNK_SIZE=4` (minimum 1) and overdue 5 are set via `/v3/systemProperty/updateValue`, **never direct SQL** (Caffeine cache per replica). Check every setting, then close `31159288`. **Irreversible, with outward effects:** the BOL closes, OMS DEV ships 16 parcels, and `queueOutboundBolClose` plus the shipped-group emails fire on OMS DEV. Restore all settings the same way | 4 ACK rows AWAITING → 4 callbacks → final; UI rollup; OMS `callback_status=sent` | ⏸ not run: needs OMS DEV env change (Nam/devops) + OK to close BOL 31159288 |
| M5 Sync verdict | DEV | the other 2 TRUCK_LOADING BOLs (5, 3 parcels) | async threshold back at 50; close `31197482` (irreversible) | one CONFIRMED/SYNC row (or ERRORS) | ⏸ not run here: BOL 31197482 was already closed 2026-11-21 03:15 UTC and has a SYNC/CONFIRMED row (id 3); not re-checked |
| M6 Overdue + gate | DEV | none (seeded) | seed an AWAITING/ACK row; sysprop 1 via `/v3/systemProperty/updateValue` → wait 2 min; then sysprop 0 the same way | OVERDUE + gauge ≥1; then "Not reported", gauge cleared | ✅ 2026-11-25 (gauge clear partial), BOL 30224977: sysprop 0 → UNREPORTED; 1 → OVERDUE at once, gauge `{wineco,wsl}=1` after ~110 s (2-min `sysprops` cache); 0 → UNREPORTED, gauge absent 13 scrapes. ⚠ Clear only partly proven: via ingress the row also vanishes when the scraped pod loses lock 100008 |
| M7 Legacy render | DEV | closed BOLs with no result rows → 2555 before M1 | open one | identical to today | ✅ 2026-11-25, API level: BOLs 31646649 (PURGED) and 31646734 (EMPTY_BOL) `omsNotificationStatus` byte-identical before/after; no `omsResult`. UI not opened |
| M8 OMS facility map | OMS DEV/UAT/PRD | `SELECT facility_code, wms_url FROM wms_url_lut` → **to run** | compare with `MULTIWAREHOUSE_IDENTIFIER` | exact match per tenant before the flag | ⏸ not run: needs OMS MySQL access |
| M9 Auth probe | UAT c1wh | none | POST the fixture with an unknown uuid, body `facility_code` = `C1WH`, headers `X-Tenant-ID: shipitez`, `facility_code: c1wh`, no auth | 404 `unknown_bol`. **Any non-401 answer (e.g. a 400) proves the auth point**; only a 401 fails the probe | ⏸ not run: UAT, after release |

### 7.2 Horizontal scalability validation

| # | Concern | Verdict | Rationale / evidence |
|---|---|---|---|
| 1 | In-JVM state | No | MultiGauge rows re-registered each tick by the lock holder, cleared on lock loss (§3.4) |
| 2 | Connection pool | No | one short REQUIRES_NEW tx per BOL-shipped 2xx; `dispatchOne` holds no tx in phase 2 |
| 3 | Scheduled jobs | Yes | no new job; sampling in `OutboxDispatcherJob` housekeeping under lock 100008 |
| 4 | Long transactions | No | lookup + ≤3 statements; no HTTP in a tx (`HttpInTransactionArchTest`) |
| 5 | Request affinity | No | stateless |
| 6 | Retry / idempotency | Yes | `IdempotencyFilter` + unique `(billoflading_id, chunk_index)` + replacement rule (W2) |
| 7 | Tenant context | Yes | endpoint via `TenantFilter`; sync writer and gauge in the dispatcher's per-tenant loop; OMS job `RunsInDispatchingTenant`, tenant in `uniqueId` (O8) |
| 8 | Distributed lock | Yes | `INSERT … DO NOTHING` then `SELECT … FOR UPDATE` in one READ COMMITTED tx: a concurrent first insert waits for the inserter, then the lock reads the committed row, so `prev` is exact |
| 9 | Cache invalidation | No | no cached entity written; sysprop via `SyspropService` |
| 10 | External notifications | No | the WMS sends nothing new; the OMS dispatches after finalize's committed conditional update |

### 7.3 v2 constraint checklist

| # | Constraint | Verdict | Where |
|---|---|---|---|
| 1 | OSIV off | Yes | lookup + write in one service tx (§3.3); `status()` builds the DTO in its tx |
| 2 | Tx manager | Yes | §3.2, §3.3 |
| 3 | readOnly | Yes | `status()` and the gauge count are readOnly |
| 4 | Caffeine | No | nothing cached written |
| 5 | Micrometer | Yes | `oms_rejected` reuse (§3.3), overdue gauge (§3.4) |
| 6 | Jakarta | Yes | `jakarta.persistence` entity |
| 7 | H2 SQL | Yes | write algorithm and migrations tested on `BasePostgresIntegrationTest`; `text` columns with `columnDefinition` |
| 8 | Controller test base | Yes | `BolRestControllerUnitTest extends BaseControllerUnitTest`; `BillOfLadingControllerUnitTest` updated |

## 8. Rollout

1. P1 PR → `develop` (DEV migrates on boot) → normal release ladder (`wms-merge` stops at develop; release/main are devops).
2. P2 PR → OMS `develop` after P103 → released with the flag off.
3. **UAT gate before any PRD flag:** on UAT, set `CALLBACK_ENABLED=true`, `CALLBACK_TENANTS=shipitez:c1wh`, and — **only after callbacks have run on that tenant for at least the 48 h AWAITING horizon** — `WMS_OMS_RESULT_OVERDUE_MINUTES=180` on UAT c1wh (P1 review r2 N1: AWAITING/ACK rows are written while the sysprop is 0 and no callback will ever close the pre-callback ones, so enabling it earlier alerts for up to 48 h on that backlog); run M9, then close one >50-parcel c1wh BOL; expect ACK rows → callbacks → final rows, the UI rollup, OMS `callback_status=sent`, and no overdue.
4. Repeat step 3's settings on PRD for `shipitez:c1wh`; watch for a day (`oms_rejected{processType=ORDER_BATCH_SHIPPED_RESULT}`, the overdue gauge, the OMS Error Log); then widen the list. Set each tenant's sysprop ≥48 h after its callbacks go on, not in the same change (N1 above). The canonical `CALLBACK_TENANTS` values are the 4 PRD landlord pairs (§2.4), in this order: `shipitez:c1wh` → `shipitez:nywh` → `hydra:nywh` → `wineco:wsl`. The final value is `shipitez:c1wh,shipitez:nywh,hydra:nywh,wineco:wsl`, or `*` (= all). An empty list means NO tenant (P2 security review L4: fail closed).
5. P3 any time after P1.

**Rollback:**
- OMS flag off: queued and backing-off jobs return without sending (O7), and receipts stay `pending` until it is back on.
- WMS overdue sysprop to 0: AWAITING rows show as "Not reported".
- The endpoint and the table are inert without callers; the UI hides on null.

## 9. Alternatives considered

| Option | Why rejected |
|---|---|
| P104: the WMS re-sends the chunk to poll | A poll is not side-effect-free (`shouldReceive` false when async is disabled → a second ship pass); the outbox can't re-send a SENT row; N×CLUB-lane POSTs; no reasons in the answer |
| Verdict on `outbox_message` | purged after 7 d; `status()` reads "missing" as confirmed; the callback can precede SENT |
| Per-BOL `billoflading_oms_status` (OMS design §6.3) | chunks share `shared_unique_bol_id`, so each callback overwrites the last |
| Correlate by `Idempotency-Key` only | NULL for receipts created by a Service Log resend; a random UUID for single rows |
| `X-OMS-Async` + 202 `Pending` | Nam: keep the 200 envelope |
| Single-statement upsert with a CTE pre-image | `prev` is always NULL on PG14 (reproduced by the critic on postgres:14-alpine); `RETURNING OLD` is PG18 |
| Table and UNIQUE index in one migration | an index failure would leave the table absent under new code (§3.1) |
| New `wms-outbound` queue | no worker anywhere; needs hand-made prod Portainer work |
| Overdue as a counter | needs a write-once marker and a writer; a gauge from the existing sampling point alerts the same way |
| Facility-keyed allowlist | `NYWH` is shared by two tenants |
| Closed-BOL list chip | needs the rollup per list row; follow-up |

## 10. Open questions / resolved decisions

**Resolved by Nam (binding):** 200 Success envelope + `receipt_id`/`Processing`; no X-OMS-Async/202; transfers unchanged · OMS flag, off by default; the WMS deploys first · Correlation is `(shared_unique_bol_id, chunk_index, chunk_count)` plus the echoed key and uuid; a single row is 0/1 · New tenant table with a monotonic write · The `shared_unique_bol_id` index is UNIQUE (2026-11-20, 9-DB evidence §2.4) · Sync verdicts are recorded after `markSent`, in REQUIRES_NEW, never throwing · Overdue state + metric · Endpoint rules · Scope in/out as listed · No auto resend.

**Resolved by lead (2026-11-20, r2):** The migration is split into V2.2.54 (table) and V2.2.55 (guarded UNIQUE index, README pattern, pinned) · A receipt-aware replacement rule with source rank ACK < SYNC < CALLBACK; `result_version` is always 1 today · AWAITING/OVERDUE show only where the tenant's overdue sysprop is > 0; otherwise UNREPORTED. One precedence list · The allowlist is keyed `tenant:facility` · End-to-end on DEV via config (M4), plus a UAT c1wh gate (§8) · Open question 7: SBDEV-4073 P103 merges first.

**Planner decisions (open to review):** Retention: keep · Queue: `wms_notifications` · Overdue as a gauge · Bare 204 · Meter tag key `processType` · Chunk fallback parsed from the key on the WMS side · `text` JSON columns · Truncation instead of rejection.

**Open:**
1. OMS `wms_url_lut.facility_code` per tenant = the WMS identifier (M8; MySQL not reachable).
2. Does prod Portainer drain `wms_notifications`? (devops; §3.5 assumption)
3. ~~Per-deployment flag~~: closed by the `tenant:facility` allowlist.
4. Overdue threshold: 180 min proposed (raised from 120 by P2 re-review r2 L11: a lost OMS job is recovered by the 75-min watchdog only after its 2 h unique lock lapses, about 120 min, so 120 would flag exactly the case that self-heals). The supersede chain processes a BOL's chunks one at a time.
5. NULL-key receipt frequency (analysis §5.4): not load-bearing.
6. ~~UAT distinctness~~: **closed 2026-11-20**, the index is UNIQUE.
7. ~~Merge order with SBDEV-4073 P103~~: **closed**, P103 first.
8. **Verify during P2, not in scope:** does `PrefixCacheTask` scope the `ShouldBeUnique` lock per tenant for *existing* OMS jobs whose `uniqueId` lacks the tenant (acquired in a request or command, released in a worker)? If it is a live bug, propose it separately; this job puts the tenant in its id regardless.

**Separate proposal (out of scope):** OMS chunk-aware supersede (architect risk 3).

## Completeness checklist

| # | Concern | Considered? |
|---|---|---|
| 1 | All callsites enumerated | ✓ §0 rows 1–25 |
| 2 | Adjacent shapes | ✓ Service Log resend out (Nam); `recordOmsVerdict` counting kept, residual double count documented (§6) |
| 3 | Backward compatibility | ✓ §6 incl. "What does NOT change" |
| 4 | Concurrency | ✓ 3-step write (§3.1, §7.2 row 8), W2/W3 on Postgres; OMS unique lock with tenant (O8) |
| 5 | Multi-tenant | ✓ §7.2 row 7; NYWH → `X-Tenant-ID` and the `tenant:facility` allowlist |
| 6 | Error handling | ✓ §3.3 case table; §3.5 outcome table; sync writer never throws |
| 7 | DB verified | ✓ §2.4 |
| 7 | Observability | ✓ `oms_rejected` transitions + WARN; overdue gauge with clearing + alert; `wms2.flyway.tenant.stale`; OMS `report()` |
| 8 | Rollout / migration | ✓ V2.2.54/55, §5.1, UAT gate, rollback §8 |
| 9 | Test coverage | ✓ W1–W9, O1–O8, U1–U6, M1–M9, each with a mutation target |
| 10 | Cross-version | no — v1 is reference-only (no v1 client since 2026-10-02) |
| 11 | Alternatives | ✓ §9 (11 options) |

## ADR

- **Consensus:** ralplan, 2 rounds. r1: Architect SOUND-WITH-CHANGES, Critic ITERATE. r2: Architect SOUND, Critic APPROVE; r2 Lows applied in this final pass. Reviews: `.omc/plans/SBDEV-3757-arch-r1.md`, `-critic-r1.md`, `-arch-r2.md`, `-critic-r2.md`.
- **Decision:** the OMS posts each chunk receipt's final verdict to a new WMS endpoint, correlated by `(shared_unique_bol_id, chunk_index, chunk_count)`. The WMS also records every HTTP answer (ACK or sync final) into one per-chunk table, using a rank- and receipt-aware replacement rule; rolls it up on the BOL status API with OVERDUE/UNREPORTED states; and shows it on the BOL detail screen.
- **Drivers:** 1. Correct correlation on every send path. 2. The verdict outlives the 7-day purge and may arrive in any order relative to SENT. 3. The smallest contract change that keeps the 200 envelope and deploys WMS-first.
- **Alternatives:** §9.
- **Why chosen:** it is the only option that survives the purge, out-of-order delivery, NULL keys and single rows without changing outbox semantics or the OMS envelope. The ACK row plus OVERDUE cover the callback's blind spot (it cannot report its own absence).
- **Consequences:** Two repos and a new unauthenticated `/rest` write (accepted). The WMS cannot self-heal a lost callback. A stuck predecessor receipt shows up as overdue chunks. A future duplicate `shared_unique_bol_id` insert fails at the UNIQUE index.
- **Follow-ups:** OMS chunk-aware supersede (proposal). **A lost callback** (OMS `pending` past 24 h → `failed`) could reach the WMS as an explicit FAILURE row instead of only an overdue chunk; out of scope, since overdue covers it today. The `PrefixCacheTask` question (§10 Q8). Closed-BOL list chip. OMS `finishedShippingStatus` + WMS poller if overdue proves frequent. Move QA notifications and this job to `wms-outbound` together.
