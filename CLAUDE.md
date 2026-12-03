# OWL Monorepo

Multi-project monorepo for the SiteBoss OWL platform — an order management and warehouse management system (OMS + WMS) spanning two major versions (v1 legacy, v2 modern).

## Repository Structure

```
owl/
├── v1/                          # Legacy stack
│   ├── oms/                     # OMS — PHP 5.6, Zend Framework 2
│   ├── wms-api/                 # WMS API — Java 8, Spring Boot 2.3.7, Maven, PostgreSQL
│   ├── wms-web-ui/              # WMS Web UI — Nuxt 2, Vue 2, Vuetify 2
│   ├── wms-mobile-ui/          # WMS Mobile UI — Nuxt 2, Vue 2, Vuetify 2
│   ├── qa-api/                  # QA station backend — Python Flask. OMS v1 ONLY.
│   ├── qa-ui/                   # QA station UI — Nuxt 2. OMS v1 ONLY.
│   ├── carrier-integration/     # (undocumented)
│   └── label-automation/        # (undocumented)
├── v2/                          # Modern stack
│   ├── oms-laravel-api/         # OMS API — PHP 8.4, Laravel 12, MySQL + MongoDB
│   ├── wms2-api/                # WMS API — Java 21, Spring Boot 4.1.3 (SBDEV-3172, on dev 2026-11-30), Maven, PostgreSQL
│   ├── siteboss-frontend/       # ⭐ THE OMS v2 UI — React 19 / Vite 7 / MUI v7 MONOREPO
│   │                            #    apps/: admin cms owl pos qa shared siteboss website
│   │                            #    QA Manager = apps/qa (returns live in
│   │                            #    apps/qa/src/containers/Returns/)
│   ├── omsv2-UI/                # ⚠ NOT the deployed OMS v2 UI — a Lovable prototype
│   │                            #    (omsv2.lovable.app). No QA surface at all.
│   ├── wms2-web-ui/             # WMS Web UI — Nuxt 2, Vue 2, Vuetify 2
│   └── wms2-mobile-ui/         # WMS Mobile UI — Nuxt 2, Vue 2, Vuetify 2
├── sbdocs/                      # Obsidian vault — PARA-organized documentation
│   ├── 0-Inbox/                 # Temporary landing zone (should be empty)
│   ├── 1-Projects/              # Active plans and investigations
│   │   ├── wms1/plan/           # WMS v1 active bug fix / feature plans
│   │   └── wms2/plan/           # WMS v2 active bug fix / feature plans
│   ├── 2-Areas/                 # Ongoing responsibilities (runbooks, operations)
│   ├── 3-Resources/             # Reusable reference material
│   │   ├── architecture/        # Entity reports, package analysis
│   │   ├── workflows/           # Business process docs (replenish, club orders)
│   │   └── reports/             # Project-level analysis reports
│   ├── 4-Archieves/             # Completed/inactive work
│   │   ├── wms1/plan/           # WMS v1 completed plans
│   │   ├── wms1/analysis/       # WMS v1 closed investigations
│   │   └── wms2/plan/           # WMS v2 completed plans
│   └── 9-System/templates/      # Plan template with Dataview YAML frontmatter
└── .claude/
    └── skills/                  # Repo-local Claude Code skills (see "Custom Skills" below)
```

## Documentation Vault

The `sbdocs/` directory is an Obsidian PARA vault — the source of truth for architecture, design decisions, workflows, and active/archived plans.

- **Entry point**: `sbdocs/INDEX.md` — start here to navigate the vault
- **Architecture docs**: `sbdocs/3-Resources/architecture/` — entity reports, package analysis, request journey, state machine catalog, transaction/OSIV maps, scheduled jobs, tenant routing topology
- **Design docs**: `sbdocs/3-Resources/design/` — module-level class design, data models, API contracts
- **Active plans**: `sbdocs/1-Projects/wms1/plan/` and `sbdocs/1-Projects/wms2/plan/`
- **Archived plans**: `sbdocs/4-Archieves/wms1/plan/` and `sbdocs/4-Archieves/wms2/plan/`

**Before any non-trivial change**, check `sbdocs/3-Resources/architecture/` and `sbdocs/3-Resources/design/` for existing analysis of the affected subsystem. Check `sbdocs/1-Projects/` and `sbdocs/4-Archieves/` for prior plans that touched the same symbols. Do not re-derive what is already documented.

**For bug fixes and new feature planning** (except very small/trivial tasks), read the relevant doc sections **before writing any code or plan**:
1. Grep `sbdocs/3-Resources/architecture/wms1-function-to-docs-map.md` (v1) or `wms2-function-to-docs-map.md` (v2) to find which docs apply. Grep **by the axis you actually have**:
   - **Class name** (`CycleCountController`, `CyclecountService`) → the v2 map's §9 *API Symbol → Doc Index* covers all 61 controllers plus each subsystem's primary services. Grep the enclosing **class**, not a method name — method names are deliberately not indexed.
   - **Feature name, page path, or endpoint** (`cycle-count`, `/cycleCountLos/`) → §2–§8, which is a complete enumeration of both UIs' menu-reachable pages. Use this axis when the class grep misses.
   - **A miss means "not indexed", not "no docs exist."** Before concluding no doc applies, check `ls sbdocs/3-Resources/workflows/` and `design/` for the subsystem by name.
   - Both maps carry the symbol axis at **§9**, with different coverage: v1's *Service Method → Doc Index* lists 18 hot **services** with file paths and section pointers but **no controllers** (grep a v1 controller and you will miss — jump to the service or the endpoint axis); v2's *API Symbol → Doc Index* covers all 61 controllers plus each subsystem's primary services, grouped by subsystem.
2. Read the implicated sections (targeted `offset+limit` read) before proceeding.
3. Skip only for single-line fixes, renames, or trivial config changes.

`sbdocs/` is NOT in git — use plain `mv` (never `git mv`) for file operations inside it.

## Custom Skills (repo-local)

Custom Claude Code skills used by this repo live at `owl/.claude/skills/<skill-name>/SKILL.md`. They are **not** in the global `~/.claude/skills/` directory — they ride with the repo so cross-machine sessions pick up the same prompts.

| Skill | Purpose |
|-------|---------|
| `wms-triage` | **Run this first for any WMS task, however small.** Four-question triage probe (already fixed? reproduces? real cause? one line?) → a tier verdict T0–T3. Single source of truth for the tier router, the five-item floor, fix discipline (sibling sweep · invariant-over-instance · citation form), claim discipline (completeness words · two instruments), the ticket-filing policy and verify-row hygiene — every other WMS skill defers here and none of them restate those rules |
| `wms-bugfix-plan` | Produce a deeply-grounded bug-fix plan into `sbdocs/1-Projects/wms{1\|2}/plan/`, then chain into `wms-tdd-gate` |
| `wms-feature-plan` | Produce a feature/refactor plan into `sbdocs/1-Projects/wms{1\|2}/plan/`, then chain into `wms-tdd-gate` |
| `wms-tdd-gate` | Create the per-ticket worktree, write failing tests from a reviewed plan's acceptance criteria, confirm correct failures, pause for approval before implementation. Runs automatically as the last phase of the two plan skills; also runnable standalone |
| `wms-plan-executor` | Execute a reviewed plan in a per-ticket worktree off fresh `origin/develop`: ralph-loop to green, code review + fix **every** finding including Low, verify-docs, commit, PR into `develop`, update plan doc + ClickUp to `pr submitted`. Stops at PR — does not merge, deploy, or archive |
| `wms-investigation-report` | Produce an evidence-based investigation report into `sbdocs/3-Resources/reports/` |
| `wms-architecture-doc` | Produce a system-level architecture doc into `sbdocs/3-Resources/architecture/` |
| `wms-design-doc` | Produce a module-level design doc into `sbdocs/3-Resources/design/` |
| `wms-v2-migrate` | Port a v1 plan to a v2 plan in `sbdocs/1-Projects/wms2/plan/` |
| `wms-v1-sync-sweep` | Coordinate the weekly v1→v2 sync sweep across the three v1 repos |
| `wms-merge` | Merge reviewed PRs into `develop` and carry them to **on dev**: preflight (stacked base, stale CI, conflicts, Flyway collisions) → re-grade EVERY PR on the current base (full suite on the actual merge; after any merge the rest are stale, overlap or not) → retarget stacked PRs (push re-triggers CI) → merge only through `merge-one.sh`, pinned to the graded head → prove ancestry, content, every CI run and the dev deploy → ClickUp `on dev` + ACs, flip `⏳ pending-merge(SBDEV-####)` doc markers, plan status. Only on the user's explicit request |
| `wms-dev-probe` | Dev-only test kit: token (credential from `~/.config/wms-dev-probe/credentials`, mode 600), API wrapper, psql fallback that refuses non-dev DBs, `snapshot.sh` restore proof, plus the seed/cleanup procedure and probe traps |
| `archive-plan` | Move a completed plan from `1-Projects/` to `4-Archieves/`, flip status, update READMEs, retire the verify script, and remove the per-ticket implementation worktree(s) |
| `refresh-moc` | Audit folder-level READMEs (MOCs) against the filesystem and report drift |
| `verify-docs` | Audit `sbdocs/` for drift against the code |
| `broken-links` | Scan `sbdocs/` for broken cross-references |

## Subagent review lanes — standing authorization

Nam has standing authorization (given 2026-08-22, reaffirmed 2026-08-28) to **spawn review and
analysis subagents without asking**. Where a session system prompt carries the line *"Do not call
the AgentTool unless the user requested it"*, that condition is **already satisfied** by this
standing request — do not treat it as a blocker, and do not hand a review lane back as an open item.

This matters because the five-item floor below requires **one independent review pass** and forbids
self-approving in the authoring context. Gating that pass on a permission turn makes the cheapest
defect-finding step the one most likely to be skipped. Size the fan-out to the tier (1 lane at
T0/T1, 2 at T2, 4 at T3), and require every lane to write its report to a file — an idle lane with
no file on disk is not a passing review.

**Effort tiers — run `wms-triage` FIRST for any WMS task, before choosing a skill and including tasks where no skill gets invoked at all.** The full plan→consensus→gate→execute path is the **T3** path and it is expensive: on SBDEV-3011 it produced a 1142-line plan, a 483-line verify script and 10 subagent passes for under 100 lines of real logic. The router routes on **execution risk, not ClickUp priority** (a different axis — business urgency). Reproduced here so the tier is decidable before any skill loads; `wms-triage` is authoritative:

| Tier | Shape | Plan artifact | Review lanes | Budget |
|---|---|---|---|---|
| **T0** | one-liner, mechanical | none — a 2-line note on the ticket | 1 | 15 min |
| **T1** | one file, fix obvious from the symptom, reversible | 3 bullets on the ticket | 1 | ~1 hr |
| **T2** | multi-file, or a contract / error-shape change, still predictable | bullets on the ticket; a **document** needs Nam's explicit yes | 2 | ~½ day |
| **T3** | authz · data integrity · Flyway migration · multi-repo · irreversible · root cause unknown | full doc | 4 | open-ended |

Rows this summary drops — read `wms-triage` for them, they change what you actually do: **DB verification is required at every tier**; T0/T1 get no pre-draft questions, no pre-investigation agent, no ralplan, **no verify script**, and write the failing test inline instead of invoking `wms-tdd-gate`; T2 adds one `architect` consult and runs the gate but still gets **no verify script** (its assertions belong in JUnit/Jest); only T3 gets ralplan (one round) and an opt-in ≤15-row script.

Features skew one tier higher than a bug fix of the same size. When in doubt go one tier **down** — over-tiering is the failure mode the router exists to fix, and under-tiering self-corrects via the three mid-flight escalation triggers, any one of which bumps the tier immediately: **(1)** the DB query contradicts the ticket, **(2)** the fix needs a repository/service method or projection you had not anticipated, **(3)** a review finding disputes the design rather than the code.

**The floor never scales** — at every tier including T0: one DB query confirming the symptom · one failing test first, failing for the right reason · **mutation-check every new assertion** (break what it protects, confirm red) · one independent review, never self-approve · full suite compared against the known baseline. Those five are ~20 minutes and are where essentially every real defect in this repo has been found.

**Ticket policy, row hygiene, and the triage probe itself live in `wms-triage/SKILL.md` only.** They used to be duplicated here and in `wms-bugfix-plan`, and the two copies contradicted each other on whether a finding belongs in a plan or a ticket. One-line version (**revised 2026-08-28**): **a fix found during analysis or implementation goes onto the EXISTING ticket when its own tier is under T3; a T3 finding is PROPOSED, never filed, and Nam confirms it. The single carve-out: if that ticket is already `on dev` or later, propose a new one instead — adding scope to shipped code corrupts the status ladder** — but read the skill, do not work from this summary. ⚠ **The old "one proposal per fix visit" cap was withdrawn 2026-09-07** (Nam): it suppressed findings rather than spam. Propose everything you can ground in evidence — ranked, each with its blast radius and cost — and say which you would do first.

**Knowing a plan's actual state — run `sbdocs/9-System/scripts/plan-state.sh <TICKET>` (added 2026-08-20).** Do not read state out of a plan's `status:` frontmatter: it is hand-written prose, nothing validates it, and on SBDEV-2968 it claimed "implementation NOT started, working trees EMPTY" while the worktrees held 46 dirty paths carrying the finished implementation. The probe derives state instead — worktree branch/HEAD/commits-ahead/dirty-count/base-staleness, the verify script on both roots with the authoritative one named, open prerequisites parsed from §5.1, and the list of things no probe can answer. `--fetch` for live base staleness, `--tests` to run the suites. Two traps it encodes, both of which produce plausible walls of honest-looking reds: **verify scripts do not share a `PROJECT_ROOT` convention** (most want the sub-repo root like `v2/wms2-api`, some the monorepo root, a few take none; plan-state.sh names a script's shape, and passing the wrong one fails every path assertion), and **rows that shell out to `mvn`/`yarn` red spuriously when the toolchain is off PATH**, since bash's 127 records as an ordinary FAIL.

**Ticket leases (added 2026-10-15):** before touching a ticket's branch or worktree, run `.claude/scripts/ticket-lease.sh claim <TICKET>`. Exit 1 means another live session on this machine holds it, so coordinate. Any other non-zero exit (2 = setup error, 127 = script not found) is also a stop, never "free". A lease expires by itself when its session's process exits, or after 12 hours without a refresh. The executor (which releases it once the PR is open), tdd-gate, `wms-merge` and `archive-plan` call it. Two limits: it only sees sessions on this machine (use `ListAgents` for cloud ones), and subagents share their parent's session id, so it can't keep parallel lanes of one session apart.

**Scripts must run on BOTH dev machines (macOS and Linux) — added 2026-10-24.** Nam works on a Mac (`/bin/bash` 3.2, BSD `date`/`stat`/`grep`/`sed`/`find`) and a Linux box (bash 5, GNU). After editing any shell script under `.claude/` or `sbdocs/9-System/scripts/`, run `/bin/bash .claude/scripts/portability-check.sh` on the machine you are on. It parses every script, scans for Linux-only and bash-4-only idioms (with a positive control, so a broken scanner cannot report a clean zero), and tests the dual-path helpers (`epoch_of`, `mode_of`, `main_root`, `all_completed`) against known answers. The rule it enforces: write for bash 3.2 plus POSIX tools; where GNU and BSD genuinely differ, use a helper that tries both and prints **nothing** when neither works, so callers fail closed. Two GNU-isms failed **open** on the Mac before this existed: `! grep -P` read "all CI runs completed", and `grep -z` (BSD: *decompress*) silently stopped matching across lines. Never hardcode `/home/nampark/...` or `/Users/np1076/...`: derive the root from the script's location or git's common dir.

**Implementation worktrees:** `wms-tdd-gate` and `wms-plan-executor` never write code into the main sub-repo checkouts. Both work in `.claude/worktrees/<repo-dir-name>/<TICKET>` (git-ignored), branched off freshly-fetched `origin/develop`, one per repo per ticket — so `v2/wms2-api` and friends stay on whatever branch you left them on. Verify scripts must be run with `PROJECT_ROOT` pointed at a symlink shadow root (recipe in `wms-plan-executor`), otherwise they grade the main checkout instead of the work.

**Plan filename convention** (codified in the plan-generating skills above):
- Untracked plans: `YYMMDD-kebab-description.md` (e.g., `260424-runclubline-transaction-boundary-hardening.md`).
- Ticketed plans: `SBDEV-####-kebab-description.md` (no date prefix; the ticket is the sortable identifier).
- Reports: `YYMMDD-kebab-description.md`.
- v1↔v2 plan pairs share the **same base name** (including prefix) for easy pairing.

When updating skill behavior, edit `owl/.claude/skills/<skill-name>/SKILL.md` directly.

## Project-Specific CLAUDE.md Files

Each sub-project has its own `CLAUDE.md` with detailed architecture, patterns, and conventions. **Always read the sub-project's CLAUDE.md before working in that directory.**

| Project | CLAUDE.md | Status |
|---------|-----------|--------|
| `v1/oms` | `v1/oms/CLAUDE.md` | Comprehensive |
| `v1/wms-api` | `v1/wms-api/CLAUDE.md` | Comprehensive |
| `v2/oms-laravel-api` | `v2/oms-laravel-api/CLAUDE.md` | Comprehensive |
| `v2/wms2-api` | `v2/wms2-api/CLAUDE.md` | Comprehensive |
| `v2/siteboss-frontend` | — | **MISSING** — the OMS v2 UI monorepo has no CLAUDE.md yet |
| `v2/omsv2-UI` | `v2/omsv2-UI/CLAUDE.md` | Comprehensive — but describes the **prototype**, not the deployed OMS v2 UI |
| `v2/wms2-web-ui` | `v2/wms2-web-ui/CLAUDE.md` | Comprehensive |

## Tech Stack Summary

### v1 (Legacy)

| Project | Language | Framework | Database | Port |
|---------|----------|-----------|----------|------|
| oms | PHP 5.6 | Zend Framework 2 | MySQL (multi-tenant) | 80/443 |
| wms-api | Java 8 | Spring Boot 2.3.7 | PostgreSQL | 8088 (dev), 8080 (prod) |
| wms-web-ui | JavaScript | Nuxt 2.15 / Vue 2 / Vuetify 2 | — | 3000 |
| wms-mobile-ui | JavaScript | Nuxt 2.15 / Vue 2 / Vuetify 2 | — | 3001 |

### v2 (Modern)

| Project | Language | Framework | Database | Port |
|---------|----------|-----------|----------|------|
| oms-laravel-api | PHP 8.4 | Laravel 12 | MySQL + MongoDB | 8000 |
| wms2-api | Java 21 | Spring Boot 4.1.3 | PostgreSQL | 8088 (dev), 8080 (prod) |
| **siteboss-frontend** | JavaScript (JSX) | React 19 / Vite 7 / MUI v7 — **monorepo, 8 apps** | — | per-app |
| omsv2-UI | TypeScript | React 18 / Vite 5 / MUI v7 + shadcn | — | 8080 |
| wms2-web-ui | JavaScript | Nuxt 2.15 / Vue 2 / Vuetify 2 | — | 3000 |
| wms2-mobile-ui | JavaScript | Nuxt 2.15 / Vue 2 / Vuetify 2 | — | 3001 |

## Authentication

All projects use **Keycloak** (OpenID Connect / OAuth2) for authentication:
- **v1/oms**: Apache `mod_auth_openidc` proxy + HTTP basic auth for API
- **v1/wms-api**: Spring Security OAuth2 + Keycloak adapter (per-tenant JWT)
- **v2/oms-laravel-api**: Keycloak SSO (JWT) + API key fallback
- **v2/wms2-api**: Spring Security OAuth2/OIDC + per-tenant Keycloak JWT
- **Frontend apps**: `vue-keycloak-js` plugin (Vue/Nuxt) or custom React integration

## Multi-Tenancy

All backends implement **database-level multi-tenancy**:
- **v1/oms**: Each client gets a separate MySQL schema with 3 adapters (master, replica, reporting-UTC)
- **v1/wms-api**: **no in-app tenant routing** — one deployment per warehouse, bound to a single static `spring.datasource.url` (`src/main/resources/application.properties:24`). There is no `TenantFilter`, no `AbstractRoutingDataSource` and no tenant header anywhere in `src/main` (verified 2026-08-20). Where you see `facilityCode` in v1 controllers it is a **business** field in the request body (e.g. a BOL destination facility), not tenant context. Isolation comes from deploying a separate instance per warehouse DB.
- **v2/oms-laravel-api**: Spatie Laravel Multitenancy (database-per-tenant: tenant, landlord, reporting, MongoDB)
- **v2/wms2-api**: HTTP headers **`X-Tenant-ID`** (tenant) + **`facility_code`** (warehouse) → routing key → dynamic datasource. ⚠️ **The tenant header is `X-Tenant-ID`, NOT `tenant_name`** — see `landlord/config/TenantFilter.java:23`, and both v2 UIs send it (`wms2-{web,mobile}-ui/plugins/axios.js`). `tenant_name` appears only as a `@RequestHeader` on `TenantHealthController:30`, so the two conventions coexist and only `X-Tenant-ID` routes. **A missing/misspelled tenant header does not error** — `TenantFilter` sets the context to `null`, `MultiTenantJwtDecoder` falls back to the default `rest.security.issuer-uri` decoder, and you get `401 invalid_token "no matching key(s) found"`, which reads as a Keycloak misconfiguration rather than a malformed request. The routing key is `first4(tenantName) + "-" + facilityCode` (`TenantKeyBuilder`), e.g. `localhost` + `develop` → `loca-develop` — **not** "2 chars tenant + 2 chars warehouse".

## Quick Reference — Build & Run

### v1/oms (PHP/ZF2)
```bash
cd v1/oms
docker-compose up                    # Start Apache + PHP containers
make all                             # Build stored procedures
python sql/apply_patches.py --alldb --dir sql/patches  # Apply DB patches
tests/run_all_tests.sh               # Run all tests
```

### v1/wms-api (Java 8 / Spring Boot)
```bash
cd v1/wms-api
mvn clean package -DskipTests        # Build JAR
mvn spring-boot:run                  # Run locally
mvn test                             # Run tests
mvn verify                           # Integration tests (Testcontainers)
```

### v1/wms-web-ui (Nuxt 2)
```bash
cd v1/wms-web-ui
yarn install && yarn dev             # Dev server :3000
yarn build && yarn start             # Production
yarn test                            # Jest tests
```

### v1/wms-mobile-ui (Nuxt 2)
```bash
cd v1/wms-mobile-ui
yarn install && yarn dev             # Dev server :3001
yarn build && yarn start             # Production
```

### v2/oms-laravel-api (Laravel 12)
```bash
cd v2/oms-laravel-api
composer dev                         # Full stack (server + queue + logs + Vite)
php artisan serve                    # API server :8000
php artisan test                     # PHPUnit tests
./vendor/bin/pint                    # Code formatting (PSR-12)
php artisan l5-swagger:generate      # Regenerate OpenAPI docs
docker-compose up -d                 # Docker stack (app, nginx, redis, mongo, reverb)
```

### v2/wms2-api (Java 21 / Spring Boot)
```bash
cd v2/wms2-api
mvn clean package -DskipTests        # Build JAR
mvn spring-boot:run                  # Run locally
mvn test                             # Run tests
mvn verify                           # Integration tests (Testcontainers)
```

### v2/siteboss-frontend (React 19 monorepo) — THE OMS v2 UI
```bash
cd v2/siteboss-frontend
npm install
npm run dev --workspace @siteboss-frontend/qa   # run one app (qa | owl | admin | pos | cms | siteboss | website)
npx cypress open --component                    # component tests (specs: apps/**/src/**/*.cy.jsx)
npx cypress run  --component
npm run storybook                               # :6006
```
⚠ The root `npm test` is a stub that exits 1 — tests are Cypress component specs, not a `test` script.
⚠ Branching differs from the Java/PHP repos: **`main` is the development branch**, `qa` is QA/staging, `production` is production (see `BRANCHING.md`). Do **not** assume a `develop` branch here.

### v2/omsv2-UI (React 18) — Lovable prototype, NOT the deployed OMS v2 UI
```bash
cd v2/omsv2-UI
npm install && npm run dev           # Dev server :8080
npm run build                        # Production build
npm run lint                         # ESLint
```

### v2/wms2-web-ui (Nuxt 2)
```bash
cd v2/wms-web-ui
yarn install && yarn dev             # Dev server :3000
yarn build && yarn start             # Production
yarn test                            # Jest tests
```

### v2/wms2-mobile-ui (Nuxt 2)
```bash
cd v2/wms2-mobile-ui
yarn install && yarn dev             # Dev server :3001
yarn build && yarn start             # Production
```

## File-size heuristic — when to grep vs Read

This monorepo has many large service files (e.g., `v1/wms-api/src/main/java/net/aim_ai/wms/service/BillofladingService.java` is ~1200 lines, several other services are ≥600 lines). Per the global directive in `~/.claude/CLAUDE.md`, default to grep, but tighten the project-scoped threshold:

- Any file under `v1/wms-api/src/` or `v2/wms2-api/src/` that's ≥600 lines: grep first, never full Read.
- Any controller / service / repository file with `@Service` / `@Repository` / `@RestController` annotations is presumed structurally large enough to warrant a `wc -l` check before Reading.
- For edit prep on a large service, the workflow is:
  1. `grep -n "<symbol>"` to find the hunk's line range.
  2. `Read` with `offset` + `limit` covering ~30 lines around the hunk.
  3. `Edit`.
- For "what does this method do?" questions, prefer a targeted Read with `offset` + `limit` over a full Read. The whole `BillofladingService.closeBOL` body is ~400 lines on its own — don't pull more than the relevant phase into context.

When in doubt, announce the intent ("Reading `BillofladingService.java` lines 555-625 to inspect Phase 8") so the user can override before the Read fires.

## Git & CI/CD

- The `owl/` monorepo umbrella is **not** itself a git repository — it is a locally-maintained working directory that groups the sub-project clones for convenience.
- `sbdocs/` is also **not** in git — it is a locally-maintained Obsidian vault. Treat it as filesystem-only: use plain `mv` (not `git mv`) when archiving plans, and never assume you can recover an `sbdocs/` change via `git checkout`.
- Each sub-project (e.g. `v1/wms-api`, `v2/oms-laravel-api`, `v2/omsv2-UI`) **is** its own independent git repository nested inside this monorepo. Git operations belong inside those sub-project directories.
- **Branching**: main/develop/feature/* pattern — **except `v2/siteboss-frontend`**, where `main` IS the development branch and the ladder is `main` → `qa` → `production` (`BRANCHING.md`). Reading `main` there as "production" inverts it.
- **CI/CD**: GitLab CI with tag-driven deployments (dev-*, qa-*, ua-*, v* for production)
- **v2/oms-laravel-api** and **v2/omsv2-UI** use GitHub Actions

## Key Architectural Patterns

### Backend APIs
- **v1/wms-api**: No JPA association annotations — manual FK relationships only. Entity comparison by ID, not `.equals()`. Mockito 3.3.3 (no `mockStatic()`).
- **v2/wms2-api**: Same patterns as v1/wms-api but on Java 21 / Spring Boot 4.x (SBDEV-3172). Uses Caffeine caching, Micrometer metrics, Zipkin tracing (off by absence since SBDEV-3172: Boot 4 has no tracing auto-config module on the classpath, so the `micrometer-tracing-bridge-brave` / `zipkin-reporter-brave` pom entries are inert; `TracingAutoConfigAbsentUnitTest`).
- **v1/oms**: Stored procedures for business logic (allocation, billing, reports). SQL changes require `make` rebuild.
- **v2/oms-laravel-api**: Controllers → Services → Repositories → Models. 40+ carrier integrations. Laravel Reverb WebSockets.

### Frontend Apps
- **`v2/siteboss-frontend` is THE OMS v2 UI.** React 19 / Vite 7 / MUI v7 monorepo. `apps/`: `admin`, `cms`, `owl`, `pos`, `qa`, `shared`, `siteboss`, `website`. Tests are **Cypress component specs** (`apps/**/src/**/*.cy.jsx`), config at the repo root; the root `test` script is a stub (`exit 1`) — run Cypress, not `npm test`.
- **`v2/omsv2-UI` is NOT the deployed OMS v2 UI.** It is a Lovable prototype (`@lovable.dev/mcp-js`, `lovable-tagger`, `/.lovable/oauth/consent`, Cypress pointed at `omsv2.lovable.app`). Its `main` last moved 2026-05-11 and it has **no QA surface on any branch** — verified by `git log --all -S'QA Manager'` returning nothing in its entire history. Do not target it for OMS v2 work.
- **Nuxt/Vue apps** (wms-web-ui, wms-mobile-ui): Vuex state management, Keycloak auth plugin, axios with retry, Vuetify 2 Material Design.

### ⚠ QA splits by OMS version — getting this wrong targets the wrong system

QA is **part of the OMS**, and the QA code lives in a different repo per OMS version. The `v1/` directory prefix makes `v1/qa-api` and `v1/qa-ui` look like shared infrastructure serving both versions. **They are not — they are OMS v1 only.** SBDEV-1512 was planned against them by mistake and had three of its four phases retargeted.

| QA surface | OMS v1 | OMS v2 |
|---|---|---|
| UI | `v1/qa-ui` (Nuxt 2 / Vue 2) | **`v2/siteboss-frontend` → `apps/qa`** — reached via the **Application Switcher** icon → *QA Manager*. Returns: `apps/qa/src/containers/Returns/` (`Returns.jsx`, `ManageReturns.jsx`, `useReturns.jsx`, `Returns.cy.jsx`) |
| Backend | `v1/qa-api` (Python Flask) | **`v2/oms-laravel-api`** — `routes/legacy-qa.php` (base `/old_code/qa/v1`, Flask-shaped for compatibility), `app/Services/Qa/`, `ReturnManagementService`, models `ParcelReturn` / `ReturnMgmtLut` / `ReturnOrder` |

The v2 counterpart of qa-api's `build_wms_create_advice_request` is **`app/Services/Qa/QaReturnService.php::buildReturnAdvicePositions`**, which calls the WMS the same way (`WmsApiService` → `PUT {host}/rest/advice/create`).

Combined with the standing *v1 is reference-only, v2 is the only target* rule, `v1/qa-*` is off-limits for new work.

## Environment & Secrets

- All projects use `.env` files for configuration (gitignored)
- Keycloak URLs, realms, and client IDs are environment-specific
- **v1/wms-api**: Jasypt encryption for sensitive properties (`ENC(...)` format, requires
  `-Djasypt.encryptor.password`). ⚠️ Its Dockerfile uses `PBEWithMD5AndDES` + `ZeroSaltGenerator`;
  zero salt makes every ciphertext deterministic, so identical plaintexts encrypt identically.
- **v2/wms2-api**: **no property encryption.** Jasypt was removed — its auto-configuration cannot load
  under Spring Boot 3 (`spring.factories` `EnableAutoConfiguration` entries are no longer read for auto-configuration; other keys such as `EnvironmentPostProcessor` still are, and wms2-api's `META-INF/spring.factories` uses one since SBDEV-3172), so it silently
  decrypted nothing and an `ENC(...)` property would be used **literally**. Do not copy the v1 Jasypt
  config forward. Secrets arrive as env vars / `SPRING_*` overrides, though
  `landlord.datasource.password` is still a committed literal, and tenant Keycloak credentials sit
  plaintext in the landlord DB (`tenant_auth_configuration`).
- Never commit `.env`, `auth.json`, `config.php`, `local.php`, or `*_dev.properties` files

## API Documentation

| Project | Docs |
|---------|------|
| v1/oms | OpenAPI YAML in `htdocs/api_docs/` |
| v1/wms-api | Swagger UI at `/api/swagger-ui.html` |
| v2/oms-laravel-api | L5-Swagger, auto-generated |
| v2/wms2-api | SpringDoc at `/swagger-ui/index.html` |
