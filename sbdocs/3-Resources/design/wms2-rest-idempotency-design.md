---
type: design
status: active
system: wms2
last_verified: 2026-11-28
verified_by: Claude (full re-verification against wms2-api origin/develop @ 650b8679 — IdempotencyFilter, RestIdempotencyService, RestIdempotencyCleanupJob, SecurityConfiguration, application.properties, V2.2.00 base schema; covers SBDEV-3003 Slice 2, SBDEV-3729, SBDEV-4114)
tags: [wms2, idempotency, rest, oms-integration, deduplication, sbdev-2222, sbdev-3003]
related:
  - ../architecture/wms2-oms-integration-map.md
  - ../architecture/wms2-end-to-end-request-journey.md
  - ../architecture/wms2-scheduled-jobs-catalog.md
---

## TL;DR
- `IdempotencyFilter` guards every non-GET `/rest/**` write (POST/PUT/DELETE — e.g. `DELETE /rest/sku/delete`) except the skips listed below, against OMS duplicate delivery (OMS retries on network timeout).
- **SBDEV-3003 Slice 2** additionally enrols a **one-path allow-list under `/v3`** — `POST /v3/stockUnit/transferStock` (mobile Move Stock) — under **client-nonce-only** rules. The allow-list is exact-match and never a `/v3` prefix: `AdminController` is mapped at `/v3` with 43 subclasses (`git grep -l "extends AdminController" 650b8679 -- src/main`; direct subclasses only, indirect ones not counted), so a prefix would silently enrol ~215 non-GET endpoints (user and sysprop writes included) that no mapping grep reveals.
- Key is **auto-derived** from `SHA-256(method + "|" + path + "|" + rawBodyBytes)` — no header coordination required. An explicit `Idempotency-Key` header overrides the auto-key (back-compat for legacy OMS callers). **Auto-derive is DISABLED on the `/v3` allow-list**: a deliberate repeat Move Stock sends a byte-identical body, so a content-derived key would silently replay — and therefore drop — the real second move for the 7-day retention window. A caller sending no nonce there falls through **undeduped** (fail open), keeping older handheld builds working.
- A true duplicate (same method + path + body) gets its **cached 2xx response replayed** — the handler never runs a second time. A 2xx that *reports a business failure* is never cached: on the `/v3` path a body carrying `"errors"`, and (**SBDEV-3729**) on `POST /rest/order/cancelPositions` a top-level `"status":"failure"` — see the SBDEV-3729 section below.
- Controlled by `app.idempotency.enforce=true/false`. When `false`, the filter is **completely bypassed** — every request reaches the handler with no dedup. (`app.idempotency.require-auth` only toggles the 401 gate for `/rest/**`; see Operational Notes.)
- Observable via `rest_idempotency` table (tenant DB) + `RestIdempotencyCleanupJob` (7-day retention) + the `wms.idempotency.duplicate_transfer` counter.

---

# WMS2 REST Inbound Idempotency Design

## Key Files

| File | Role |
|---|---|
| `landlord/config/IdempotencyFilter.java` | Servlet filter — key derivation, claim/replay/conflict routing, response capture |
| `service/RestIdempotencyService.java` | DB operations — `tryClaim`, `persistResponse`, `getCachedResponse` |
| `schedulejob/RestIdempotencyCleanupJob.java` | Nightly cleanup — deletes `rest_idempotency` rows (any status) older than 7 days; the same job also sweeps SENT `outbox_message` rows (retention `app.outbox.dispatcher.retention-days`, default 7, floored at 1) |
| `db/migration/V2.2.00__base_v2_schema.sql` | `rest_idempotency` table DDL in the active Flyway baseline (tenant DB; `created_at`/`updated_at` are `timestamp with time zone`). The original `db/v1-to-v2-onboarding/schema/V2.1.10__add_rest_idempotency.sql` (`timestamp without time zone`) is now only part of the v1→v2 onboarding scripts |
| `SecurityConfiguration.java` | Instantiates the filter with `new IdempotencyFilter(...)` (not a Spring bean) via `addFilterAfter(..., BearerTokenAuthenticationFilter.class)` |

---

## `app.idempotency.enforce=false` — Filter Completely Bypassed

`IdempotencyFilter` extends `OncePerRequestFilter`. `shouldNotFilter()` is checked before the filter body runs:

```java
protected boolean shouldNotFilter(HttpServletRequest request) {
    if (!enforce) {
        return true;   // Spring skips doFilterInternal() entirely
    }
    ...
}
```

When `enforce=false`:

| What stops working | Effect |
|---|---|
| Duplicate detection | OMS retries hit the handler a second time — same state change executes twice |
| Cached response replay | No 2xx response stored or replayed |
| Hash-conflict rejection | No 409 for key+body hash mismatch |
| `rest_idempotency` table | Never written to (existing rows remain untouched) |
| `/rest/sku/**` cache eviction on replay | Skipped (irrelevant when replay itself is off) |

**When safe to use:** dev/local testing without real OMS traffic. Never in staging or production with live OMS retries — risks duplicate order releases, duplicate receiving posts, etc.

---

## `app.idempotency.enforce=true` — Full Dedup Active

### Requests excluded even with enforce=true

The filter skips itself (via `shouldNotFilter()`) for:
- All `GET` requests — including on the `/v3` allow-list
- Any URI not starting with `/rest/` **and not on the `/v3` allow-list** (SBDEV-3003 Slice 2: `V3_ALLOW_LIST`, currently the single entry `/v3/stockUnit/transferStock`)
- `/rest/stockcount/**`
- `/rest/report/**` — `TransactionReportRestController` is `@RequestMapping("/rest/report")`. SBDEV-4114 replaced the old `/rest/transactionreport/**` skip, which matched nothing. ✓ merged(SBDEV-4114: #662 494d2216, 2026-11-11). Matching is `startsWith("/rest/report/")` on the undecoded `getRequestURI()` (exact `/rest/report` without a trailing slash would not match; not checked whether a handler exists at that exact path).

### `/v3` allow-list — three rules that do NOT apply to `/rest/**` (SBDEV-3003 Slice 2)

| Rule | Why `/rest/**` differs |
|---|---|
| **Auth is required in code**, independent of `app.idempotency.require-auth` | `/rest/**` is `permitAll` and OMS may not send a JWT, so `require-auth=false` is benign there. `/v3/**` is `hasAnyAuthority("wms_user")`, but this filter runs *before* `AuthorizationFilter`, so without the in-code gate an anonymous POST reaches `tryClaim`; with no tenant header that write routes to the **landlord** DB, where `rest_idempotency` does not exist → `42P01` → **500** instead of a clean 401. The gate is two-step: unauthenticated/anonymous → **401**; authenticated but lacking the `wms_user` authority (`Authority.WMS_USER_ROLE`, same constant `SecurityConfiguration` uses for `/v3/**`) → **403** |
| **Bridge mode is suppressed per request** (`tryClaim(…, allowBridgeMode=false)`) | Bridge mode matches on `(requestHash, method, path)` and *ignores the key*, so a fresh unique nonce would still REPLAY off an unrelated row — re-introducing the silent drop the nonce exists to prevent. Suppression is code-level, not a reliance on `bridge-mode=false` |
| **A 2xx carrying an `errors` key is not cached** | `StockUnitController` answers business failures with HTTP **200** plus an `errors` body, and `persistResponse` drops only non-2xx. Caching that would replay the failure forever after the operator's blocker cleared, and a corrected input would then 409 |

The client half (nonce minting, and discriminating `idempotency-in-flight` from `idempotency-key-conflict`) lives in `wms2-mobile-ui` `store/moveStock.js`.

### `POST /rest/order/cancelPositions` — a 2xx `"status":"failure"` is not cached (SBDEV-3729)

`REST_FAILURE_STATUS_PATHS = Set.of("/rest/order/cancelPositions")` (exact `getRequestURI()` membership, like the `/v3` list). That handler answers a partial failure with HTTP **200** and a top-level `"status":"failure"` (the token OMS's `WmsApiService::isFailureResponse` reads). Without this rule OMS's identical re-send would replay the cached failure and the orders it named would never be retried. The filter parses the body (`WmsObjectMapper.shared().readTree`; top-level `status` must equal `"failure"`; non-JSON-object bodies are not failures) and, on a match, reports the outcome to `persistResponse` as a 500 so the claim row is **deleted** — the client still receives the handler's own 200 body. Every other `/rest` path signals failure with a non-2xx and keeps caching its 2xx bodies (checked by `git grep '"errors"\|"failure"' 650b8679 -- src/main/java/net/aim_ai/wms/controller/rest`: only `OrderRestController` returns a 2xx failure body, `SkuRestController` emits the `"failure"` shape but with 400; blind spot: a failure body built without those literals would not be found). `AdviceRestController` also returns a 2xx "warned" 200 that is **deliberately cached and replayed** — it is not a failure. Like the `/v3` list, the match is on the undecoded URI, so a percent-encoded spelling misses it.

### Request processing pipeline

```
1. Auth check  (only when app.idempotency.require-auth=true OR the path is on the /v3 allow-list)
   └─ unauthenticated caller? → 401 (defence-in-depth before any DB roundtrip)
   └─ /v3 allow-list, authenticated but no wms_user authority? → 403

2. Body-size cap (fast path)
   └─ Content-Length > maxBodyBytes (default 5 MB)?
      → chain.doFilter() — no dedup (DoS guard)

3. Buffer body (`request.getInputStream().readAllBytes()`; the handler gets a replaying `HttpServletRequestWrapper` over the byte array. The response side uses `ContentCachingResponseWrapper`)

4. Body-size cap (authoritative post-drain check)
   └─ actual buffered size > maxBodyBytes?
      → chain.doFilter() — no dedup (handles chunked transfer-encoding)

5. Key derivation
   ├─ Idempotency-Key header present?
   │   ├─ fails [A-Za-z0-9_-]{1,64} regex? → 400 {"error":"invalid-idempotency-key"}
   │   └─ valid → use header value as key
   ├─ no header, /v3 allow-list path → NO key: chain.doFilter() undeduped (fail open)
   └─ no header → key = SHA-256(METHOD.toUpperCase() + "|" + path + "|" + rawBodyBytes)  (64 hex chars)

6. bodyHash = SHA-256(rawBodyBytes)   [separate from composite key]

7. tryClaim(key, method, path, bodyHash)  → one of four outcomes below
   (/v3 allow-list calls the 5-arg overload with allowBridgeMode=false)
```

---

### The four outcomes of `tryClaim()`

#### CLAIMED — first time this key is seen

```
INSERT ... ON CONFLICT DO NOTHING → row created with response_status=102 ("IN_FLIGHT"; there is no status column or SENT enum — "SENT" below means a 2xx response_status)
→ handler runs
→ persistResponse():
    2xx response  → row updated with the status + body cached ("SENT")
    4xx/5xx/throw → claim row deleted (OMS can safely retry)
    2xx that reports a business failure (/v3 "errors" body; cancelPositions "status":"failure")
                  → treated as 500 → claim row deleted
→ real response returned to OMS
```

#### REPLAYED — duplicate with matching body (the happy path)

```
Existing row found: method ✓  path ✓  bodyHash ✓  response_status 2xx ("SENT")
→ handler never runs
→ cached 2xx response written directly to HttpServletResponse
→ /rest/sku/** replay: itemdata Caffeine cache cleared explicitly
  (mirrors the handler's @CacheEvict that did not fire — P2-1 fix)
→ OMS receives identical response to the original request
```

#### IN_FLIGHT — duplicate arrives while first is still processing

```
Existing row found: response_status non-2xx (102), age < stale TTL
→ HTTP 409  {"error":"idempotency-in-flight","key":"<key>"}
OMS should back off and retry after the first request completes.
```

**Stale IN_FLIGHT recovery** (crashed replica):
```
Existing row found: response_status non-2xx (102), created_at older than stale TTL (`STALE_CLAIM_TTL` = 60 s)
→ row re-claimed (DELETE + native INSERT of a new 102 row with a fresh timestamp)
→ ClaimResult.CLAIMED — handler runs again (or IN_FLIGHT if another replica won the re-claim race between the DELETE and the INSERT)
```
Prevents the key from being permanently stuck when a replica crashed mid-request.

#### CONFLICT — same key, different body (OMS bug)

```
Existing row found: key matches, but bodyHash ✗ (or method ✗ or path ✗)
→ HTTP 409  {"error":"idempotency-key-conflict","key":"<key>"}
```

Only possible when a caller (OMS, or the mobile Move Stock nonce) sends an explicit `Idempotency-Key` header and reuses the same key value with a different payload. **Mathematically impossible for auto-generated SHA-256 keys** — the composite hash embeds the body.

---

### Full state machine (summary)

```
First request ──────────────────────────────► CLAIMED → handler runs
                                                         └─ 2xx → SENT (cached)
                                                         └─ 4xx/5xx/throw → row deleted

Retry (same method+path+body) ───────────────► REPLAYED → cached response, no handler

Retry (in-flight, fresh) ────────────────────► IN_FLIGHT → 409

Retry (in-flight, stale — replica crashed) ──► CLAIMED again → handler re-runs (IN_FLIGHT if it lost the re-claim race)

Same key, different body ────────────────────► CONFLICT → 409
```

---

## Bridge Mode (`app.idempotency.bridge-mode=true`)

During the UUID→SHA-256 key transition window (260520 migration), bridge mode allows the filter to look up pre-existing UUID-keyed rows by the new SHA-256 key. When a newly-CLAIMED SHA-256 row is found to have a matching UUID-keyed predecessor, the response is replayed and `REPLAYED` is returned. Prevents duplicate handler execution during the transition. Set `false` once all OMS callers have stopped sending the old UUID header.

---

## Operational Notes

| Property | Default | Effect |
|---|---|---|
| `app.idempotency.enforce` | `true` | `false` = filter completely bypassed |
| `app.idempotency.max-body-bytes` | 5 MB | Requests above this size skip dedup |
| `app.idempotency.bridge-mode` | `false` | Enable during UUID→SHA-256 transition (suppressed per request on the `/v3` allow-list) |
| `app.idempotency.require-auth` | code default `true` (`SecurityConfiguration` `@Value`); **`application.properties` sets `false`** | `false` = skip the 401 unauthenticated-caller gate on `/rest/**` (OMS not yet sending a Keycloak JWT). Never relaxes the `/v3` allow-list gate. Per-environment overrides were not re-verified |
| `app.cron.cleanup-rest-idempotency` | `0 0 2 * * *` (`application.properties`) | Cleanup schedule; the job is not gated by `app.cron` |

- **Dedup rows** are stored in the **tenant** DB (`rest_idempotency` table), not the landlord.
- **Cleanup**: `RestIdempotencyCleanupJob` (`@Scheduled(cron="${app.cron.cleanup-rest-idempotency}")`; no code-level default — the value `0 0 2 * * *` comes only from `application.properties`, so a missing property fails placeholder resolution at startup) runs `deleteOlderThan(cutoff)` — `DELETE ... WHERE created_at < cutoff` with a 7-day `RETENTION_DAYS`, **any status** (a stale 102 claim row is removed too, not only 2xx rows) — per active tenant under advisory lock `100007L` (`JobLockId.CLEANUP_REST_IDEMPOTENCY`), then the SENT `outbox_message` sweep; a failure in one sweep or tenant does not stop the others.
- **MDC**: `idempotencyKey` is injected into the logging MDC for the duration of each request — all downstream log statements carry it for correlation.
- **Observability**: the filter itself has no metric (it is `new`-ed, not a bean). `RestIdempotencyService` increments `wms.idempotency.duplicate_transfer{path,outcome}` on `replayed`, `replayed_bridge` and `in_flight` (never on CLAIMED); `path` is bounded to `/v3/stockUnit/transferStock` else `other`. Also use `rest_idempotency` row counts. Whether Prometheus actually scrapes it was not re-verified.

---

## Related Docs
- [[wms2-oms-integration-map]] — outbound WMS→OMS path (outbox dispatcher, OMS notification service)
- [[wms2-scheduled-jobs-catalog]] — `RestIdempotencyCleanupJob` entry (advisory lock `100007L`, 7-day retention)
- [[wms2-end-to-end-request-journey]] — where `IdempotencyFilter` sits in the full request pipeline

---

## Verification Log

| Date | What was checked | Result | Checked by |
|---|---|---|---|
| 2026-11-28 | Full re-verification at wms2-api origin/develop `650b8679`: filter (shouldNotFilter, auth gate incl. 403, key policy, bridge suppression, response caching, SBDEV-3729 `REST_FAILURE_STATUS_PATHS`), `RestIdempotencyService` (tryClaim outcomes, 60 s stale TTL, status 102, metric), cleanup job (cron, 7 d, lock 100007L, outbox sweep, any-status delete), properties and `require-auth` defaults, DDL location (now in `V2.2.00` baseline), `/rest/report` skip (SBDEV-4114). | Corrected (+ review fixes: DELETE in scope, 3729 census method + Advice caveat, stale-reclaim race, CONFLICT callers, cron no code default, 43-count scope): cleanup deletes any status not only SENT; DDL now in V2.2.00 base; require-auth row; 401/403 gate conditions; body buffering mechanism; conflict also on method/path; SBDEV-3729 section; metric; stale SBDEV-4114 wording. Not re-verified: ~215 non-GET endpoint estimate (comment-sourced; the 43 AdminController subclasses was re-counted at 43), per-environment property overrides, runtime/DB facts. | Claude (lane I) |
