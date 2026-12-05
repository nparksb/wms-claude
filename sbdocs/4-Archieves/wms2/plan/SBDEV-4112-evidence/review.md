# Code Review — SBDEV-4112, commit c803aa3c (wms2-api)

Reviewer lane: independent, read-only. No mvn run (suite running in the worktree); no git state changes.
Evidence base: commit diff, full `AdvisoryLockService.java` at HEAD, HikariCP **6.3.3** sources
(`~/.m2/.../HikariCP-6.3.3-sources.jar`, the version Spring Boot 3.5.9 resolves), `LandlordDatabaseConfig`,
`application.properties` landlord pool block, both sbdocs architecture docs.

## Verdict: **APPROVE (with comments)** — no Critical/High at high confidence

The core fix is correct against HikariCP 6.3.3 source. Findings are 2 Medium, 6 Low.

## Stage 1 — spec compliance

| Ticket ask | Met? | Evidence |
|---|---|---|
| unlock (both forms) must not return a possibly-lock-holding connection to the pool | Yes | `AdvisoryLockService.java:173-180`, `:296-303` → `discard()` `:316-331` |
| also covered: tryLock failure after the lock query (lock may be granted) | Yes (beyond ask, correct) | `:134-136`, `:254-256` |
| pool-starved acquisition distinguishable in logs/metrics | Yes, partially — see M-1 | `:101-107`, `:227-233`, `recordStarved` `:338-342` |

## HikariCP semantics — verified, not assumed

- `HikariDataSource.evictConnection` (6.3.3 `HikariDataSource.java:328-334`) forwards to the pool only if the
  connection's class name starts with `com.zaxxer.hikari` (true for `HikariProxyConnection`).
- `HikariPool.evictConnection` (`HikariPool.java:262-273`) calls `softEvictConnection(entry, …, owner = !connection.isClosed())`.
  The pinned proxy is open, so `owner == true` → `closeConnection` (`:457-468`) → `connectionBag.remove` (IN_USE→REMOVED,
  so the entry can never be borrowed again) and the **physical** close runs on `closeConnectionExecutor`. Closing the
  physical PG connection ends the backend session, which releases every session-level advisory lock. **Correct.**
  Note the physical close is *asynchronous* (milliseconds), not synchronous; that does not matter here.
- If the unlock failure was a broken-connection SQLState (08xxx etc.), `ProxyConnection.checkException` (`:151-186`) has
  already evicted the entry and set `delegate = CLOSED`; then `isClosed()` is true, `owner=false`, reserve fails, no-op —
  also fine, Hikari already disposed of it.
- Not calling `conn.close()` after eviction is **correct and should stay that way**: in 6.3.3 `recycle()` on an evicted
  entry calls `closeConnection` again, whose `remove()` fails on a REMOVED entry and logs
  "Attempt to remove an object from the bag that was not borrowed or reserved" (`ConcurrentBag.java:237-242`).
- Old bug confirmed real: landlord pool is `auto-commit=false` (`application.properties:87`), so the old `close()` did a
  `rollback()` (`ProxyConnection.java:249-251`) and requited the entry. A rollback does not release a session-level lock.
- `SQLTransientConnectionException` **is** what Hikari throws on acquisition timeout (`HikariPool.createTimeoutException`,
  `:700-721`). Interrupt during acquisition is a plain `SQLException` (`:188`) and a closed DS is a plain `SQLException`
  (`HikariDataSource.java:95`) — both correctly NOT counted as starvation.
- No datasource proxy (datasource-micrometer / p6spy / ttddyy) is on the classpath (`pom.xml` artifact list), and
  `landlordDataSource` is a bare `HikariDataSource` bean (`LandlordDatabaseConfig.java:35-40`), so the Hikari branch is
  the one production takes.

## Issues

### [MEDIUM] M-1 "Starved" also fires on a landlord DB outage / auth failure, and the WARN says the opposite
File: `AdvisoryLockService.java:103-106`, `:229-232`, `:338-342`; test `AdvisoryLockServiceConnectionHygieneUnitTest.java` `otherFailureIsNotStarved`
Confidence: HIGH
Issue: Hikari's timeout exception wraps `getLastConnectionFailure()` as its cause and copies its SQLState
(`HikariPool.java:705-718`). When the landlord DB is unreachable, or the password is wrong, `getConnection()` waits the
full `connection-timeout` (20 s) and then throws **`SQLTransientConnectionException`** — not the plain
`SQLException("password authentication failed", "28P01")` the test stubs. So in production a DB outage increments
`wms2.advisory_lock.acquire_starved` and logs "landlord connection pool exhausted … this is pool starvation, not another
instance holding the lock". The test `otherFailureIsNotStarved` proves a distinction Hikari never produces in a
pooled setup. `e.getMessage()` is logged but the cause (the real SQLState) is dropped.
Failure scenario: landlord Postgres restart → every job on every pod logs "pool exhausted" each tick; an operator raises
`maximum-pool-size` instead of looking at the DB.
Fix: classify by cause: `e.getCause() == null` (or `e.getSQLState() == null`) → pool timeout; otherwise
connect-failure. Add a tag, e.g. `cause=pool_timeout|connect_failure`, log `e.getCause()`, and reword the WARN so it
does not assert starvation. Replace the test's stub with `new SQLTransientConnectionException("…timed out…", "28P01", 0, new SQLException("password authentication failed","28P01"))`.

### [MEDIUM] M-2 No test touches a real Hikari pool / real PG session — the load-bearing claim is proven only by source reading
File: `AdvisoryLockServiceConnectionHygieneUnitTest.java` (whole class; `@Mock HikariDataSource hikari`)
Confidence: MEDIUM
Issue: every assertion is `verify(hikari).evictConnection(connection)` on mocks. Whether that call actually ends the
session (the ticket's whole point) depends on Hikari's `owner = !isClosed()` branch and the class-name guard — a
HikariCP upgrade that changed either would keep this suite green while the lock leaks again. Also note
`HikariDataSource.evictConnection` is **silent** when its guard fails (see L-1).
Fix: one Testcontainers IT (`AppPostgresDBContainer`): build a real `HikariDataSource` (pool size 1), `tryLock(X)`, make
the unlock fail (e.g. wrap the DS so `prepareStatement("SELECT pg_advisory_unlock…")` throws, or call `unlock` with the
pinned connection's statement path broken), then assert from a second plain JDBC connection that
`SELECT count(*) FROM pg_locks WHERE locktype='advisory' AND objid=X` becomes 0 (poll briefly — the close is async), and
that the pool can still hand out a connection.

### [LOW] L-1 `discard()` treats a silent no-op eviction as success
File: `AdvisoryLockService.java:318-321`
Confidence: MEDIUM
Issue: `HikariDataSource.evictConnection` does nothing (no exception) if the pool is closed or the connection is not a
`com.zaxxer.hikari.*` class (e.g. a future tracing proxy wrapping connections while `unwrap` still reaches Hikari).
`discard` then `return`s and skips the `abort()` fallback — the lock leaks exactly as before, with no log.
Fix: only take the evict branch when `conn.getClass().getName().startsWith("com.zaxxer.hikari")` (or
`conn.isWrapperFor(...)` check), else fall through to `abort()`; or log at DEBUG after evict. Low because the current
wiring is a bare Hikari DS (pool-closed case is shutdown, where Hikari aborts active connections anyway).

### [LOW] L-2 `abort()` on a Hikari proxy (fallback after a failed evict) permanently leaks a pool slot
File: `AdvisoryLockService.java:325-326`
Confidence: MEDIUM
Issue: if `isWrapperFor/unwrap/evictConnection` threw on a Hikari DS, `conn.abort()` kills the physical session (good —
lock released) but the `PoolEntry` stays IN_USE forever: never requited, never removed, and maxLifetime's soft-evict
can't reserve an IN_USE entry. One of 10 landlord slots is lost until restart. Practically unreachable today.
Fix: acceptable as-is; add a comment, or after `abort()` also attempt `evictConnection` again / note the slot leak in the
ERROR text.

### [LOW] L-3 Counter series is born at 1 → first starvation per (pod, lock) invisible to `increase()`/`rate()`
File: `AdvisoryLockService.java:339`
Confidence: MEDIUM
Issue: `meterRegistry.counter(...)` is created lazily on first starvation. Prometheus `increase()` over a series whose
first sample is already 1 reports 0, so a single starvation event after a pod start never alerts. Starvation tends to
come in bursts so later events show; still worth knowing.
Fix: pre-register the counter at 0 for every `JobLockId` constant in the constructor (bounded, ~12 series), or document it.

### [LOW] L-4 Metric naming/tag readability vs `JobMetrics` conventions
File: `AdvisoryLockService.java:71`, `:339`
Confidence: HIGH (that it differs) / LOW (that it matters)
Issue: `JobMetrics` uses `wms2.cron.<job_segment>.*` with human tags (`tenant`, `reason`). The new meter is
service-level `wms2.advisory_lock.acquire_starved{lock="100008"}`. The service-level namespace is justified
(`TENANT_PROVISIONING` is not a cron job) and cardinality is bounded (≤14 ids), but dashboards must map numeric ids to
jobs by hand; the two-key form tags only `classId`, which is fine. Callers still also increment
`wms2.cron.<job>.skipped_lock_busy` for a starved tick, so `skipped_lock_busy` stays inflated — documented in the commit
message, but nowhere a dashboard reader will see it.
Fix: optional — add a `lock_name` tag from a small id→name map, and note the double-count in the catalog §7 metrics item.

### [LOW] L-5 Untested branches the comments make claims about
File: `AdvisoryLockService.java:170-171`, `:292-293` (RuntimeException path), `:322-324` (evict throws → abort)
Confidence: HIGH
Issue: the comments state a `RuntimeException` from the unlock query still discards the connection (true by reading:
`unlockQueryCompleted` stays false and `finally` runs), and that an eviction failure falls back to `abort()`. Neither has
a test, so a mutation (e.g. moving `unlockQueryCompleted = true` above the try-with-resources, or deleting the fallback)
survives.
Fix: two small unit tests: stub `prepareStatement(startsWith("SELECT pg_advisory_unlock"))` to throw
`IllegalStateException` → assert it propagates AND `evictConnection` was called; stub `hikari.evictConnection` to throw →
assert `abort` was called.

### [LOW] L-6 Docs now stale (line anchors) and silent on the new behaviour
Files: `sbdocs/3-Resources/architecture/wms2-scheduled-jobs-catalog.md:66-69` (§2 method table) and §7 metrics item 6
(`:627`); `wms2-tenant-routing-datasource-topology.md:197`
Confidence: HIGH
Issue: §2 cites `tryLock :76`, `unlock :118`, `tryLock(2) :182`, `unlock(2) :221` — those were exactly right at the base
(verified with `git show c803aa3c^:…`) and this commit moves them to `:98`, `:150`, `:222`, `:268`. Neither doc mentions
that a failed unlock/acquire now evicts the connection, nor the `wms2.advisory_lock.acquire_starved` meter (the catalog's
§7 item 6 is the metrics inventory; its troubleshooting row "replica B never fires → pool starved?" at `:646` is the
natural place to point at the new meter). The topology doc `:197` describes landlord pool starvation with no pointer to
the new signal.
Fix: update the four anchors, add one sentence on eviction under §2, add the meter (and M-1's caveat) to §7 item 6 and
the `:646` symptom row, and a pointer from topology `:197`.

## Checked and clean

- **Spring wiring**: three public constructors, exactly one `@Autowired` (`:85-89`) → unambiguous; Spring picks it.
  `@Qualifier("landlordDataSource")` moved to that constructor only, which is the only one Spring uses. The
  `ObjectProvider<MeterRegistry>` + `getIfAvailable(SimpleMeterRegistry::new)` shape mirrors
  `TenantDynamicRoutingDataSource`. Other constructions: `TenantWarehouseProvisioningIntegrationTest:107`
  (`new AdvisoryLockService(landlord)` → 1-arg, SimpleMeterRegistry) and two unit tests — all compile against the kept
  1-arg constructor.
- **ThreadLocal clearing / finally ordering**: `remove()` runs before `discard()`/`close()` in all four paths; `discard`
  never throws, so the `throw e` in tryLock's inner catch and the unlock `finally` cannot be masked.
- **tryLock inner catch** evicts even when the failure was in `prepareStatement` (lock certainly not taken) — conservative,
  costs one reconnect on a rare path; fine.
- **unlock returning false** still closes normally (`unlockQueryCompleted=true`) — correct, the session holds nothing for
  that key.
- **Sibling sweep**: `grep -rn "pg_try_advisory_lock\|pg_advisory_lock(\|pg_advisory_unlock" src/main` — the only
  session-level advisory lock sites are in `AdvisoryLockService`. `ManualEntryOverrideAuditService` uses
  `pg_advisory_xact_lock` (released on tx end, no pooling hazard). Flyway's own lock is library-managed. No missed sibling.
- **Edited assertion in `AdvisoryLockServicePerTenantLockUnitTest`** (`sqlExceptionReturnsFalse`): changing
  `verify(close)` to `verify(abort)` + `never().close()` is correct — that test's mock DS answers `isWrapperFor=false`
  (Mockito default), so it exercises the abort fallback; the expectation change matches the new contract.
- Security: no secrets, no injection surface (all values bound via `setLong/setInt`).

## Positive observations

- The fix targets the invariant ("a connection that may hold a session lock is never pooled") rather than the one
  reported path — both acquire- and release-side failure paths are covered, both key forms.
- Not closing the proxy after eviction is the right call against 6.3.3 internals (avoids a spurious bag WARN).
- Starvation detection catches only the pool-acquisition call, so a later query failure is never misfiled as starvation.
- Tests use `never().description(...)` messages that explain *why* a call is forbidden — good failure diagnostics.

## Severity counts

- CRITICAL: 0
- HIGH: 0
- MEDIUM: 2 (M-1, M-2)
- LOW: 6 (L-1 … L-6)

## Recommendation

**APPROVE** — merge-safe as is. Fix M-1 before relying on the new meter for alerting (it will misfire on any landlord
outage); M-2's IT is the cheapest guard against a HikariCP upgrade silently undoing the fix. Per repo policy (fix Lows
too), L-5 and L-6 are ~15 min each.

---

## Re-review (2eca85c8)

Scope: `git show 2eca85c8` (on top of c803aa3c; worktree HEAD = 2eca85c8), HikariCP 6.3.3 sources again
(`PoolBase`, `HikariPool`, `ConcurrentBag`), and the two sbdocs files' `pending-merge(SBDEV-4112)` edits. Read-only;
no mvn, no state-changing git. I did not re-run tests. The coordinator's evidence (36/36 targeted, PIT 45/45, and the
close() mutation turning the IT red) is taken as reported.

### Verdict: **APPROVE**. All original findings are resolved. There is 1 new Medium (wrong `skipped_lock_busy` claim in the javadoc and both docs) and 2 new Lows.

### (a) Original findings — resolution

| # | Resolved? | Evidence |
|---|---|---|
| M-1 cause-less vs caused timeout | **Yes** | `recordUnavailable` (`AdvisoryLockService.java:366-377`) counts only when `e.getCause() == null`. Checked against Hikari: `createTimeoutException` attaches `getLastConnectionFailure()` as the cause (`HikariPool.java:707-715`). `newConnection` sets it on failure (`PoolBase.java:396`) and clears it on success (`:377`). Residual edge, not a finding: a failed *validation* at borrow also sets it (`PoolBase.java:184`), and only the next successful create clears it. Because a validation failure also shrinks the pool below max, a "pool full but cause set" timeout needs a narrow race. The unit stub now has the cause shape Hikari really produces (`poolTimeout(...)`), and the IT's `realConnectFailureIsNotStarvation` checks it against a real pool. |
| M-2 real-pool test | **Yes** | `AdvisoryLockServiceEvictionIntegrationTest`. Does the spy run Hikari's real evict path? **Yes.** With the inline mock maker (`mockito-inline`, `pom.xml:405`), `spy(real)` has the class `HikariProxyConnection` itself, so both the guard in `discard()` and Hikari's guard pass. Mockito copies the fields, so the spy's `poolEntry` and `delegate` are the real ones. `HikariPool.evictConnection` then reads `isClosed()` (false, so owner=true), removes the shared `PoolEntry` from the bag and closes the physical connection. **The follow-up assertion also tells eviction apart from abort:** with `pool(1)`, an `abort()` would release the lock but leave the only slot IN_USE forever, so `clean.tryLock(LOCK)` would time out after 250 ms and return false. A green therefore proves eviction ran, not just that the session ended. The `pg_locks` predicate `classid=0 AND objid=? AND objsubid=1` is the right one for a bigint key below 2^32. |
| L-1 silent no-op evict | **Yes** | `discard()` `:333-334` evicts only when the connection's class name starts with `com.zaxxer.hikari` *and* the DS wraps Hikari; everything else falls through to `abort()`. Unit test `foreignConnectionClassIsAborted`. |
| L-2 slot leak on abort fallback | **Yes (documented)** | The ERROR text says "this pool slot stays checked out until restart"; pinned by `evictFailureFallsBackToAbort`. |
| L-3 series born at 1 | **Yes** | The constructor pre-registers one series per `JobLockId` constant (`:88-91`). `Counter.builder(...).register` is idempotent, so later increments reach the same meter. Tag keys are identical on every registration, so Prometheus' one-tag-set-per-name rule holds. |
| L-4 readability | **Yes** | `lock_name` tag from the `LOCK_NAMES` reflection map. See R-1 for the part of my own L-4 text that turned out to be wrong. |
| L-5 untested branches | **Yes** | `runtimeExceptionPropagatesAndEvicts`, `evictFailureFallsBackToAbort`. |
| L-6 docs | **Mostly** | Line anchors are all correct at 2eca85c8 (`:108/:160/:232/:278`, `:446`, `:448-453`, `:454`). The eviction paragraph (catalog `:70`) is accurate. The metrics text has one factual error: R-1. |

### (b) Did the fixes introduce anything new?

**`LOCK_NAMES` static reflection initialiser: clean.**
- Static init happens before any constructor runs, so the `LOCK_NAMES.keySet()` call in the constructor is safe.
- `JobLockId`'s fields are public compile-time constants, so `getLong` cannot throw `IllegalAccessException`. Initialising `JobLockId` does not refer back to the outer class.
- A JaCoCo `$jacocoData` field is `boolean[]`, so the `long.class` filter excludes it.
- The duplicate-key merge function means the boot can never fail on an id collision. Rejecting collisions is left to `JobLockIdUniquenessUnitTest`.
- Cardinality is fixed at 14 series per pod.

**Class-name guard in `discard()`: clean.** It mirrors Hikari's own guard (`HikariDataSource.java:331`), so the two cannot disagree on the current version.

**Cause-based classification: sound** (see the M-1 row). It means a landlord outage no longer has a counter at all, only the ERROR log. That is the same as before SBDEV-4112, so it is not a regression.

**IT spy: exercises the real path** (see the M-2 row).

#### New findings

**[MEDIUM] R-1: "callers count it as `skipped_lock_busy`" is false for most callers, so the documented subtraction formula is wrong**
Files:
- `AdvisoryLockService.java:363-364` (`recordUnavailable` javadoc)
- `sbdocs/.../wms2-scheduled-jobs-catalog.md:629` (§7 item 6: "A starved tick is **also** counted in the caller's `wms2.cron.<job>.skipped_lock_busy` … so `skipped_lock_busy` minus `acquire_starved` for the same lock is the true 'another pod holds it' rate")
- `wms2-tenant-routing-datasource-topology.md:197` ("callers counted it as `skipped_lock_busy`")

Confidence: HIGH

Issue: `grep -rn skippedLockBusy src/main/java` finds call sites only in `StockSummaryExportJob:305` and `CleanUpOldMessagesJob:237`. `OrderReleaseJob` (`:68`) and `ReplenishOrderJob` (`:109-114`) say explicitly that the counter is GONE since D′. `OutboxDispatcherJob`, `RestIdempotencyCleanupJob`, `PendingReversalReconciliationJob` and `TenantWarehouseProvisioningService` have no `JobMetrics` at all. Even for the two jobs that do record it, the formula fails for three reasons:
- `skipped_lock_busy` has no `lock` tag, while both jobs hold a dual lock (one-key and two-key ids).
- It is counted per member tenant.
- It also absorbs connect failures and every other acquire `SQLException`, because `tryLock` returns false for all of them.

I share the blame: my original L-4 repeated this claim from the commit message without checking it.

Failure scenario: an operator follows the catalog for `order_release`, subtracts from a series that doesn't exist, and decides lock contention is zero, or gets a negative number.

Fix: change the javadoc and both docs to say that a starved or failed acquisition returns `false` exactly like a busy lock, so each caller treats it as its own "skip". Say that only `StockSummaryExportJob` and `CleanUpOldMessagesJob` record that skip as `skipped_lock_busy`. Delete the subtraction formula.

**[LOW] R-2: `realConnectFailureIsNotStarvation` can go falsely red on a slow runner**
File: `AdvisoryLockServiceEvictionIntegrationTest.java`, `pool(...)` (`setConnectionTimeout(250)`) and `realConnectFailureIsNotStarvation`
Confidence: MEDIUM

Issue: with `initializationFailTimeout=-1` and `minimumIdle=0`, nothing tries to connect before `getConnection()`. The test therefore needs Hikari's first background connect, the one that fails authentication, to finish inside 250 ms. If it does not, the timeout has no cause, the call is counted as starved, and the test fails. That is a false red, never a false green, but it can happen on the 2-vCPU CI runner on a cold driver or slow SCRAM.

Fix: give this test its own pool with `connectionTimeout` around 3000 ms; it does not need the minimum. Keep 250 ms for the exhaustion test, where a fast timeout is the point.

**[LOW] R-3: two permanently-zero series for ids that never pass through this service**
File: `AdvisoryLockService.java:88-91` and `LOCK_NAMES`; unit test `seriesPreRegisteredAtZero`
Confidence: HIGH

Issue: `MANUAL_ENTRY_OVERRIDE_APPROVER/PICKER` (313201/313202) are tenant-DB `pg_advisory_xact_lock` namespaces that are registered in `JobLockId` only for the uniqueness test. Every pod now exports `acquire_starved{lock_name="manual_entry_override_approver"}` and the picker equivalent, which can never move. They are harmless but misleading on a dashboard, and `seriesPreRegisteredAtZero` pins them by counting every `long` field.

Fix (optional): pre-register only the landlord ids (for example `< 300000L`, or an explicit exclusion), and match the test's expected count.

### (c) Docs accuracy

- Catalog §2 anchors `:108/:160/:232/:278` and JobLockId anchors `:446`, `:448-453`, `:454`: **correct** at 2eca85c8.
- Catalog `:70` eviction paragraph: **accurate**. It covers auto-commit=false and rollback, eviction, the abort fallback for non-Hikari connections, and the IT watching `pg_locks`.
- Catalog §7 item 6 metric description: accurate on the name, tags, pre-registration and cause-based exclusion. **Wrong** on `skipped_lock_busy` (R-1).
- Catalog `:648` troubleshooting row: accurate.
- Topology `:197` addendum: the "before, only an ERROR" part is accurate (the old outer catch logged `Failed to acquire advisory lock`). The `skipped_lock_busy` clause is wrong (R-1).

### Severity counts (re-review)

- CRITICAL: 0
- HIGH: 0
- MEDIUM: 1 (R-1: javadoc plus docs, no runtime effect)
- LOW: 2 (R-2, R-3)

### Recommendation

**APPROVE.** The code is correct and the original findings are closed with real evidence; the IT in particular proves eviction against a real pool and session. Fix R-1 before anyone builds a dashboard from the catalog. It is a three-place text edit with no runtime effect. R-2 is a one-line timeout change that heads off CI flakes; R-3 is optional.
