---
title: OWL Development sheet — ClickUp status sync and ticket priorities (2026-12-01)
created: 2026-12-01
last_verified: 2026-12-01
type: report
status: reference
version: both
scope: both
tags: [report, clickup, tracking, priorities, triage]
---

# OWL Development sheet: ClickUp status sync and ticket priorities

> **Snapshot, 2026-12-01.** On this date the *Develop* tab of the Google Sheet **"OWL Development"** was brought in line with ClickUp, and each open ticket was given a priority.
> Statuses move every day, so read this as what was true on that date. The **Priority** column (J) in the sheet is plain text and does **not** follow later ClickUp changes.

- **Sheet:** OWL Development, tab *Develop* (`gid=528515007`), spreadsheet id `1Qn0hgrcGGumXSj1yvZf4z-OvunInoZoBfIVyJ_ID9Oo`
- **Columns:** C Date · D Branch (used in practice for blockers / notes) · E Task · F Status · G Title · H Note · **J Priority (new)**

> **Re-sorted 2026-12-06.** Data rows 2–580 of the *Develop* tab were sorted by Status (F) A→Z, then Date (C) ascending. Whole rows moved together, all columns included, and no cell values changed. No formulas were present. The 5 rows with a blank status are now at the bottom. Row numbers in this report refer to the order **before** the sort, unless a line says otherwise.

---

## 1. What was changed in the sheet

| Change | Cells | Detail |
|---|---|---|
| **Status (F)** set to the ClickUp status | 509 | Every row whose Task is a ticket id. Written in upper case: `OPEN`, `IN DEVELOPMENT`, `PR SUBMITTED`, `PENDING`, `BLOCKED`, `ON DEV`, `ON QA`, `ON PROD`, `CLOSED`. Replaced the old free-text values (`DEPLOYED`, `WIP`, `DONE`, `Ready to Deploy`, `ON DEV ---`, `Ask Reo for this`, …) |
| **Title (G)** filled where it was empty | 27 | Taken from the ClickUp task name |
| **Priority (J)** added | 54 values + header | Only tickets that still need action carry a value; ON DEV / ON PROD / CLOSED rows are blank |
| Not touched | — | Date, Branch, Note, rows with no ticket, and column I (one old note, "Pull from RC": row 19 at sync time, row 22 after the 2026-12-06 sort) |

**Coverage:** 579 data rows. 563 distinct tickets (561 well-formed plus 2 typos). All 563 were found in ClickUp, and none were missing.

The two typo ids, **`SEDEV- 3730`** and **`SBDEV4110`**, were matched to SBDEV-3730 and SBDEV-4110 for their status. The id cells themselves were left as typed, so they still need fixing by hand.

**Method:** the ids were read from column E and looked up in bulk through the ClickUp API (`task.get_many` accepts `SBDEV-####` custom ids). Only the changed cells were written; the other cells in the range were left untouched. Before the write, rows 2–3 and 576–580 were re-read to confirm the rows hadn't shifted, and the result was spot-checked afterwards.

## 2. What the sync showed

The sheet was badly out of date. The biggest gaps:

| Sheet said | ClickUp says | Rows |
|---|---|---|
| ON DEV | **CLOSED** | 187 |
| ON DEV | **ON PROD** | 157 |
| ON QA | CLOSED | 36 |
| DEPLOYED | CLOSED | 24 |
| (blank) | OPEN | 14 |
| On DEV | CLOSED | 11 |
| WIP | OPEN | 10 |

Status counts **after** the sync (563 distinct tickets): CLOSED 298, ON PROD 169, ON DEV 43, OPEN 33, PR SUBMITTED 6, IN DEVELOPMENT 5, PENDING 5, BLOCKED 3, ON QA 1.

**Fixed later the same day:** **SBDEV-3172** (Spring Boot 4.1.3) was still `in development` in ClickUp, although it was relanded and verified on DEV on 2026-11-30. On 2026-12-01 it was moved to `on dev` in ClickUp, and the sheet row (199) was set to ON DEV with no priority.

Two of its open acceptance criteria were checked later the same day (read-only, on develop e8e66a84 / DEV):
- **AC 2:** every advisory in the ticket table is closed on 4.1.3. Six residual advisories outside the Spring stack remain; two HIGH ones come from checkstyle at compile scope.
- **AC 5:** the actuator health-group paths don't bypass authentication.

**AC 4** (the SDR write + fences probe, P5) passed on DEV the same day with Nam's go-ahead, and the row was restored to its snapshot. All five ACs are now settled; details are in the ClickUp comments on the ticket.

## 3. Priorities

### NOW: security exposures and release blockers (11)

| Ticket | ClickUp | Why now |
|---|---|---|
| SBDEV-4131 | Open, high | The SDR read guard is **OFF on every PRD tenant**. Any `wms_user` can read `WMS_LOGIN_SECRET`, `OMS_API_USER` and `KEYCLOAK_*` through `/v3/sysprop/search` |
| SBDEV-4223 | Open, high | The shared `restClient` trusts every TLS certificate, so Keycloak credential grants can be intercepted |
| SBDEV-4130 | Open, high | The live CUPS password is committed in wms2-api git (the V2.2.00 seed) and ships in every image. Rotate it (devops) |
| SBDEV-3194 | Open | The container-registry push credential is committed in plaintext |
| SBDEV-3181 | Open | One OMS API credential is shared across all six tenant DBs |
| SBDEV-3144 | In development | `POST /v3/token` takes the username and password as query parameters, so they land in access logs |
| SBDEV-3673 | Open | On PRD, the `public` schema grants CREATE to PUBLIC on all 5 v2 DBs (a devops grant fix) |
| SBDEV-4173 | Open, high | Capture the `mywms_user` rotation list **before** the V2.2.53 PRD deploy. It gates SBDEV-4148 reaching PRD |
| SBDEV-3754 | Open | A large BOL close can never confirm: `finishedShipping` runs synchronously per chunk. Pairs with 4073 |
| SBDEV-4073 | In development → **on dev (2026-12-06)** | BOL chunks of 40 sit under the OMS async threshold of 50. The PRD fix is configuration (sysprop 60), not code. P103 (OMS Error Log report) merged to OMS `develop` 2026-11-20 (PR #1028); its DEV Error Log check is still open |
| SBDEV-3740 | In development | Close WineCo's 37 pending cancellation reversals on the floor |

### NOW: business decision needed (5)
SBDEV-3372, 3766, 1468, 3511, 3512. Each is blocked on product input, and the questions are already written: [brent-questions](../../2-Areas/brent-questions/README.md). **One meeting unblocks all five.**

### REVIEW: PR open, needs review or merge (5)
SBDEV-3118, 3132, 3873, 2992, 2993.

### WAITING on others (5)
| Ticket | Waiting on |
|---|---|
| SBDEV-4045 | Joe (ingress read-timeout measurement), BLOCKED |
| SBDEV-3522 | Michelle |
| SBDEV-2905 | Scott (PR submitted, needs his confirmation) |
| SBDEV-3988 | OMS owner (Leo; partial) |
| SBDEV-3889 | OMS owner |

### CLOSE: v1 leftovers (3)
SBDEV-1111, 3059, 2020. There have been no v1 clients since the WineCo migration (2026-10-02), so these can be closed rather than worked.

### LATER (24 rows)
SBDEV-1163, 1525, 1938, 2021, 2633, 2835, 2944, 3062, 3116, 3124, 3193, 3374, 3412, 3734, 3746, 3757, 3765, 3787, 3922, 3928, 4093, 4106, 4218. (3172 was here until it moved to on dev; see §2.)

Notes on a few of them:
- **3124** (`/rest/**` is permitAll) is intentionally deferred. `/rest/**` is internal-only WMS↔OMS traffic, and the JWT work was deferred by decision (2026-08-27).
- **2835 / 3765** (tenant-branded login URLs): 3765 depends on 2835.
- **4218**: PRD lock-contention and pool metrics, an infra follow-up to SBDEV-3253.

## 4. Refreshing this later

1. Read `Develop!E2:G<last row>`, collect the `SBDEV-####` ids, and look them up with ClickUp `task.get_many` in batches of 100. Project only the custom id and the status.
2. Write column F back sparsely, sending null for cells that don't change, so nobody's edits get overwritten.
3. Re-derive column J by hand. The categories are a judgment call, not a mapping from status.

**Caveats:**
- The status vocabulary is ClickUp's. Anyone typing free text into column F will reintroduce drift.
- Duplicate ticket rows exist (for example SBDEV-3672, 3017, 2778); each copy is updated.
