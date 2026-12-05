---
name: wms2-uat-actuator-prometheus-only
description: UAT wms2-api (v0.0.45) exposes /actuator/prometheus but NOT /actuator/metrics; read guard counters from the Prometheus scrape; wms_admin comes from the uat-api client
metadata:
  node_type: memory
  type: reference
  originSessionId: 4941b7e7-52f5-4fdf-b09c-cc33f30c4183
  modified: 2026-11-19T22:51:37.551Z
---

Measured 2026-11-19 on wms-api.uat.sbo.li v0.0.45 (tag 5765708f). The `/actuator` index lists only `health health-path info prometheus self tenantpool`. `/actuator/metrics/**` returns Spring's JSON 404 (`{"status":404,"error":"Not Found"}`), even though develop's `application.properties` exposes `metrics`, so the deployed config overrides it.

- Read counters from `/actuator/prometheus` and grep for `wms2_authz_sdr_*_total`. A counter that is absent was never incremented (counters are created lazily).
- Actuator auth works with panderson once the token carries `wms_admin`. On UAT the role arrives under the **`uat-api`** client in `resource_access`, not `om1-api`; Nam fixed the `om1` client scope 2026-11-19.
- Get the deploy start from `process_uptime_seconds` in the same scrape. It tells you whether a counter covers the whole SHADOW window.
- `uat-sdr-metrics.sh` (SBDEV-4131) reads the Prometheus scrape as of owl 8e6f1c6, hardened in d343ce1 (2026-11-19). Each `--control` run sends one `GET /v3`, which can add 1 to `would_deny{none,index}`. The TSV `control` row holds the measured delta: 1, 0, or ERR (also written when the run is interrupted after `/v3`). Subtract it from the counts. A scrape that fails the whole-body grammar check is recorded as BAD, never as 0.
- Micrometer writes the scrape in metric-name order. The script relies on that to detect a cut-off body and fails closed if the order ever changes.

- UAT guard modes as of 2026-11-20 03:14Z: nywh-shipitez + nywh-hydra = ENFORCE_RULED; c1wh-shipitez + wsl-wineco = SHADOW. Table is `los_sysprop` (not `sysprop`). When the DB MCPs fail, psql with the URL from `~/.claude.json` mcpServers works (never print it). Probe hits on `{none,index}` up to then are all mine: would_deny 6, denied 4.

- PRD guard modes as of 2026-11-20 04:00Z: all 4 tenants SHADOW (were OFF). PRD DBs = SSH tunnel localhost:25061 (primary); UAT and PRD share DB names, so check which connection before a guarded UPDATE. Nam's own PRD update first landed nowhere (rows stayed OFF).

- PRD counters ARE readable (2026-11-20): `wms-api.sbo.li/actuator/prometheus` with panderson (om1-api:wms_admin on PRD; see [[wms2-dev-ui-test-credential-panderson]]). One JVM, up since 2026-11-16 15:19Z. `uat-sdr-metrics.sh` is UAT-pinned; the one-off reader is scratchpad `prd/prd-read.sh` + `prd/ctl.sh`. 13:14Z: zero SDR reads since SHADOW at 04:00Z (no counters at all), control GET /v3 → would_deny{none,index} 1 (mine). PRD app DBs = 100.92.232.69:25060, same DBs as the 25061 tunnel.

Related: [[wms2-dev-actuator-metrics-readable-counters-lazy-and-reset]], [[wms2-dev-ui-test-credential-panderson]].
