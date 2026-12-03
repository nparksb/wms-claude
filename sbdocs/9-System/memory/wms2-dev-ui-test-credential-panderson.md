---
name: wms2-dev-ui-test-credential-panderson
description: "Test login for wms2-web-ui browser tests on DEV and UAT is panderson / dev@sb (Nam, 2026-10-14; UAT added 2026-10-31) — use it, don't ask; PRD only for actuator metrics reads (2026-11-20)"
metadata:
  node_type: memory
  type: reference
  originSessionId: fa0d14a5-1d4d-4d38-87b0-e6df8bc82613
  modified: 2026-11-19T21:37:03.018Z
---

For any browser/E2E testing of the v2 WMS UI on DEV (e.g. `https://wsl-wineco.wms.dev.sbo.li`), log in as
**username `panderson`, password `dev@sb`**. Nam said 2026-10-14: "Use panderson / dev@sb credential for any
further testing you need."

**UAT too (Nam, 2026-10-31: "use panderson account for UAT").** The same password works on
`https://wsl-wineco.wms.uat.sbo.li` (realm `wineco` on `kc2.uat.sbo.li`). It lands on the WSL dashboard as
"Welcome, Site". Used for SBDEV-3290's AC-4 login check.

**PRD: metrics reads only (Nam, 2026-11-20: "use panderson / dev@sb for PRd metrics").** On PRD (`wms-api.sbo.li`, key nywh-shipitez) the token DOES carry `om1-api:wms_admin`, so `/actuator/prometheus` answers 200. That approval covers reading the scrape plus the one read-only `GET /v3` control probe (SBDEV-4131), nothing else: no UI logins, no writes, no other PRD API calls without asking.

**On UAT panderson is `wms_user` only, with no `wms_admin`** (checked 2026-11-19 on all 4 realms: wineco, shipitez ×2, hydra).
So `/actuator/**` on wms-api.uat.sbo.li answers **403**, and `uat-sdr-metrics.sh` (SBDEV-4131 AC-2) can't use it.
It is stored in `~/.config/wms-dev-probe/uat-credentials` anyway (Nam, 2026-11-19), so it starts working if Keycloak grants it `wms_admin`.
2026-11-19 follow-up: after Nam added panderson to the UAT `wineco` group `/wms_admin`, the token's `groups` showed `/wms_admin`, but `resource_access.om1-api.roles` still held only `wms_user`, and the actuator still returned 403. The authority checks match the bare client role, not the group path (see [[wms2-keycloak-groups-claim-emits-full-paths]]). So on UAT the `/wms_admin` group is not mapped to the `om1-api` `wms_admin` client role, or that role does not exist there. The grant has to be the client role (or a group→client-role mapping).

Facts measured 2026-10-14: panderson HAS warehouse access on wsl-wineco dev (lands on the Pick Pack Monitor
dashboard; header shows "Welcome, Smith"), so it cannot by itself exercise a no-warehouse-access path — fake the
claim client-side instead (rewrite the token response in puppeteer), don't strip the account's Keycloak groups.

Pass it via env vars (`WMS_USER`/`WMS_PASS`) to the script, not baked into a file. Recipe:
[[wms2-web-ui-headless-browser-recipe]].
