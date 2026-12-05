---
title: "WMS v2 DEV — roll back / pin wms-api to an immutable :develop-<sha> image"
type: runbook
status: active
scope: wms2-api v2 / DEV
severity: SEV3
ticket: SBDEV-4081
related: [SBDEV-3188, SBDEV-3194]
updated: 2026-11-24
tags: [runbook, wms2, dev, deploy, rollback, portainer]
---

# WMS v2 DEV — roll back / pin wms-api to an immutable `:develop-<sha>` image

> First exercised 2026-11-24 (UTC) for SBDEV-4081: dev was pinned to `732fad13` at 01:29:54Z and restored to `6e26eb79` at 01:31:56Z. In that one run, each redeploy returned 502 for about 15–20 s, and the timing has not been measured since.

## When to use

- A develop merge broke DEV, and you want the previous build back before a revert gets through CI.
- You want DEV to run one exact commit for a while, for example to bisect or reproduce a bug.

## Prerequisites

- Edit access to Portainer on dev (`https://portainer.dev.sbo.li`).
- `curl` and `jq`. You also need `docker login hub.impactathleticsny.com` for the tag check. The registry credential is the one tracked under SBDEV-3194. Get it from whoever owns the rotation, not from the workflow file.
- Run the commands from the monorepo root, with a fresh `git -C v2/wms2-api fetch origin`.

## What exists (checked against `origin/develop`, 2026-11-24)

- `.github/workflows/docker-image-develop.yml`: the `build` job has `needs: test` and only runs on a push to `develop`. **It builds only when the test suite is green.** A commit whose suite failed gets no image, no tag and no deploy. When the suite passes, step "Build and push Docker image" publishes two tags:
  - `hub.impactathleticsny.com/wms2-api:develop`: mutable, and the tag the stack normally runs.
  - `hub.impactathleticsny.com/wms2-api:develop-<full 40-char sha>`: immutable. Only the **full** sha is a tag. `develop-732fad13` is shorthand, not a pullable tag.
- The same workflow's step "Update Dev WMSv2 wms-api and cron service via portainer" fires **two** Portainer webhooks, one per service. The URLs are in that step.
- Portainer stack **`omsv2-wms`** holds both services, **`wms-api`** and **`wms-cron`**, which run the same `wms2-api` image. **Pin both.** If you pin only one, the API and the scheduled jobs run different code against the same DB.
- The commit `wms-api` is running is reported by:
  - `GET https://wms-api.dev.sbo.li/actuator/info`: `image.commit`, `image.buildDate`
  - `GET https://wms-api.dev.sbo.li/api/public/version`: `self.version` = `develop-<sha>`

## Before you pin

1. **Record the starting point** so you can prove the restore later:
   ```bash
   curl -s https://wms-api.dev.sbo.li/actuator/info | jq -c .image   # note commit + buildDate
   ```
   Also note the current image reference of both services in `omsv2-wms`. It should be `…/wms2-api:develop`.
2. **The tag exists.** Use the full sha:
   ```bash
   docker manifest inspect hub.impactathleticsny.com/wms2-api:develop-<full sha> >/dev/null && echo present
   ```
   A missing tag usually means that commit's suite failed. Pick the nearest older commit that does have a tag.
3. **Schema and data delta.** The older image runs against a DB that has already applied the newer migrations. At startup, `StartupFlywayMigrator` treats those newer versions as `*:future` (Flyway's default `ignoreMigrationPatterns`), so the old app still **starts**. What can break is old **code** reading a changed schema or changed data. Check both migration trees:
   ```bash
   git -C v2/wms2-api diff --name-only <target-sha> origin/develop -- \
     src/main/resources/db/migration src/main/resources/db/landlord-migration
   ```
   - An empty result means no migration delta.
   - Otherwise read each file. Watch for dropped or renamed columns, new NOT NULL or UNIQUE constraints, and **data changes such as deleted sysprops**, which the old code may still expect.
   - Prefer the most recent sha that predates the bad change.
4. **Peers.** DEV is shared. While pinned, develop merges do not deploy (see Traps), and other people's dev probes test the pinned code. Announce the pin and keep the window short.
5. **Quiet moment.** Redeploying `wms-cron` interrupts any scheduled job in flight, such as a BOL close or the outbox. Prefer a moment when nobody is driving DEV workflows.

## Steps

1. Portainer (dev) → Stacks → **`omsv2-wms`**. For **both** services `wms-api` and `wms-cron`, change the image from `hub.impactathleticsny.com/wms2-api:develop` to `hub.impactathleticsny.com/wms2-api:develop-<full sha>`. Make both changes in one stack update, so the two services do not spend a full redeploy cycle on different code. Redeploy with "re-pull image" on.
2. Verify. Retry for up to a minute or so through the 502 window:
   ```bash
   curl -s https://wms-api.dev.sbo.li/actuator/info      | jq -r .image.commit   # == <full sha>
   curl -s https://wms-api.dev.sbo.li/api/public/version | jq -r .self.version  # == develop-<full sha>
   ```
   `wms-cron` has no public endpoint. In Portainer, check that its running container's image is `…:develop-<full sha>`. On 2026-11-24 it was reported as `develop-732fad13…`.

## Restore (do not skip)

1. Set both services back to `…/wms2-api:develop` in one stack update. Redeploy with re-pull.
2. Verify, retrying through the 502 window, that `image.commit` equals the **newest develop commit that has an image**:
   - Usually that is `git -C v2/wms2-api rev-parse origin/develop`.
   - If they differ, check the Actions run for that commit. It may still be building, or its suite may have failed, in which case it never built. Neither case means the restore failed.
   - Confirm `wms-cron` in Portainer is back on `:develop`.
3. If a develop merge landed while the pin was in place, it did **not** deploy. Redeploy the stack again, or re-run the merge's workflow, then repeat step 2.

## Traps

- **A pinned stack swallows deploys.** The webhooks are expected to redeploy whatever image the service names, so a merge pushes `:develop` and DEV keeps running the pin. This is inferred from how Portainer webhooks work, not observed: the 2026-11-24 pin had no merge during it. Nothing errors. Compare `image.commit` with `origin/develop` yourself.
- **The `drift` flag does not see a pin.** On 2026-11-24, with dev pinned to `732fad13` and `origin/develop` at `6e26eb79`, `/api/public/version` still returned `"drift":false`. It compares against the OMS release registry, not against develop.
- **Retention.** Every image-producing develop push keeps one `develop-<sha>` image. No retention policy has been checked or set (follow-up on SBDEV-3188), so do not assume an old tag will still be there. Always run the `manifest inspect` check first.
