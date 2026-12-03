---
title: "SBDEV-3172 step 2 — wms2-api Spring Boot 3.5.16 → 4.1.3 (Java 21)"
ticket: "SBDEV-3172"
ticket_url: "https://app.clickup.com/t/868kyqajp"
type: "refactor / platform upgrade"
priority: ""
status: "Phase 1 on dev — #706 d218ea61 (2026-11-30; Boot 4.1.3 + includeOptional fix). #704 49344c51 failed DEV startup (jar lacked optional deps), reverted by #705 521976d3; Phase 0 on dev 2026-11-27/28 (#695-#702). Open before UAT/PRD: §5.1 #3 UAT/PRD config + devops spring.jackson* deletion, #8 Grafana, #9b 5xx snapshot (baseline confounded by the 2026-11-30 outage), #11 probe kit, #12"
tier: T3
project: [wms2]
version: "v2"
requester: "Nam Park"
created: "2026-11-26"
updated: "2026-11-26"
revision: r3 (round-1 + round-2 Architect/Critic findings applied; r3 is a targeted delta, see §18)
db_verified: true
ralplan_mode: DELIBERATE
related:
  - ".omc/research/SBDEV-3172-boot4-analysis.md"
  - ".omc/research/SBDEV-3172-review-architect-r1.md"
  - ".omc/research/SBDEV-3172-review-critic-r1.md"
  - "sbdocs/3-Resources/architecture/wms2-tenant-routing-datasource-topology.md"
  - "sbdocs/3-Resources/architecture/wms2-scheduled-jobs-catalog.md"
  - "sbdocs/3-Resources/design/wms2-rest-api-reference.md"
  - "sbdocs/3-Resources/architecture/wms-exception-taxonomy.md"
tags:
  - plan
  - spring-boot-4
  - dependency-upgrade
---

# SBDEV-3172 step 2 — wms2-api Spring Boot 3.5.16 → 4.1.3

**Ticket:** [SBDEV-3172](https://app.clickup.com/t/868kyqajp)
**Project:** wms2 | **Version:** v2/wms2-api | **Type:** platform upgrade
**Status:** pending approval (r2) | **Tier:** T3. Reasons: platform major; touches the authz chain, tenant routing and the wire format; the IT lane is unproved.
**Date:** 2026-11-26

**Conventions**
- Paths are relative to `v2/wms2-api/` unless absolute. Line numbers are from `origin/develop` = `1b275fa6` (fetched 2026-11-26), which is also the trial's base. The main checkout is 1,129 commits behind, so never cite from it.
- "Analysis §N" means `.omc/research/SBDEV-3172-boot4-analysis.md`. "AR-x" / "CR-x" mean finding x of the round-1 Architect / Critic review.
- "Trial" means the throwaway worktree `.claude/worktrees/wms2-api/SBDEV-3172-boot4-trial` (evidence only, never merged).
- **"Jar-verified"** means checked with `javap` (JDK 21.0.11) against the jar in `~/.m2`. Anything not confirmed from a jar, a run, a doc or a query is marked **UNVERIFIED**.

**What changed in r2** (full list in §16, the dispositions table)
- The MVC and RestClient JSON converters are pinned to Jackson 2 **in code**, not by property. This lands in Phase 0.
- `preferred-json-mapper` is dropped: it is inert under `@EnableWebMvc` and crashes 3.5.
- SDR secret masking is ported (a sixth class; **needs Nam's OK**, RD-NEW).
- Phase 1 needs no `/config/` key, and rollback is rehearsed.
- The goldens are deterministic and cover every ported serializer.
- `ServletWebSecurityAutoConfiguration` is excluded.
- Every AC has a mutation that can fire on a real branch.
- The probe pack is fitted to the `wms-dev-probe` kit.
- An IT-lane spike runs first.
- Three Phase 0 slices are merged into one PR.

**What changed in r3** (a targeted delta; dispositions in §18)
- **One Jackson config-truth rule (§3.12).**
  - Devops' `/config/` value capture on DEV, UAT and PRD is now a prerequisite of **P0-A**.
  - If the stacks disagree, the plan **stops for Nam (D-1)**.
  - Each captured key either equals the 3.5 default and is deleted in Phase 0, or is moved into code by a new PR **P0-H** and then deleted. No key is ever deleted at Phase 1 deploy time.
  - The test profile is aligned with production before any golden is recorded.
  - A startup guard WARNs on any leftover `spring.jackson.*` key.
- **AC-0.2 has mutations that fire.** It uses `ConditionEvaluationReport` exclusions plus the absence of the `PathPatternRequestMatcher.Builder` bean, and the test-profile mutation now targets the `ServletWebSecurityAutoConfiguration` entry.
- **Golden seeding.**
  - `new JdbcTemplate(tenantDynamicRoutingDataSource)`, with a check that it joins the transaction.
  - A dedicated context, so the rows are clean.
  - `@WithMockUser` plus a real `WEB_UI_VIEW_CLIENT` grant.
  - The empty-table count is taken before seeding.
  - The sysprop search path is `findByGroupname`.
- **Probes.**
  - P14 uses a new kit extension **K6**, which builds the form body from the credentials file with nothing in argv.
  - P3(a) edits the cached header file in place, with no new kit feature.
  - P9 is no longer claimed to exercise the RestClient read.
  - **K5 is dropped.** P11 is covered by the existing real-Tomcat `RequestHeaderSizeTest`.
  - K2 uses a read-only DB **role** and needs Nam's approval.
- **SDR mapper config.**
  - Scoped through `RepositoryRestConfigurer.configureJacksonObjectMapper`, so it no longer touches Boot's global `JsonMapper`.
  - Parameter-name detection is re-enabled.
  - The pin takes the `ApplicationContext`.
- **Spike additions.** A Flyway 12 → 11 `validate` check, and a list of the reds already expected.
- **Smaller fixes.** P13 records `installed_rank` before and after. The UTC zone flag is added to PIT's `jvmArgs`. The browser-Accept outcome is decided in advance.

---

## RALPLAN-DR summary (compact)

**Mode:** DELIBERATE. Reasons: authz chain, tenant routing, wire format, and the deploy of a new platform major.

**Principles**
1. **Wire is the contract.** Every REST, SDR, RestClient-read and error body keeps its 3.5.16 bytes. Any difference must be recorded deliberately as a golden-file diff with a reason.
2. **Measure before you move.** Phase 0 lands the instruments first: the IT spike, goldens, floors and exclusion pins. Phase 1 is then graded against recorded truth, not memory.
3. **Behaviour lives in the image, not in `/config/`.** Deployed stacks replace the jar's `application.properties` (`RequestHeaderSizeFloor.java:20`). Anything Boot 4 needs is therefore in code, and `/config/` need lose nothing before Phase 1: the three captured keys are tolerated on Boot 4 (r3.4, §3.13); devops delete them on their own schedule.
4. **Fail closed, never silently.** Unknown version lines, unexcluded auto-configs, Jackson-2-only annotations on SDR types, and missing tenant headers must go red or 401, never quietly change behaviour.
5. **Rollback is an image, and it is rehearsed.** The previous immutable `develop-<sha>` image is the rollback. P13 proves it boots against post-Phase-1 state.

**Decision drivers (top 3)**
1. **Two serialization worlds on Boot 4.** SDR/HATEOAS are Jackson-3-only (analysis TL;DR 1). Framework 7's default JSON converter is Jackson 3 for both MVC and `RestClient`, because `@EnableWebMvc` (`WebConfigurer.java:41`) means Boot's property routing never applies (AR-H1/CR-H1). Every Jackson-2-only construct silently stops applying on whichever side moved. Examples: the `jsonCustomizer`, `Sysprop`'s `@JsonSerialize` mask (AR-H2), and the `JsonNode` reads in `TokenController`/`PlatformVersionCacheService` (CR-H2).
2. **Silent-wrong-behaviour traps found only by running or javap.**
   - The test-profile security exclusions list 3.5 FQNs only (T14).
   - `ProblemDetail` loses `type` (M23).
   - `ServletWebSecurityAutoConfiguration` is unexcluded in production (CR-M3).
   - `preferred-json-mapper=jackson2` throws in 3.5's condition (AR-H3).
3. **The integration lane has never run on 4.1.3.** Tenant routing, Flyway 12, RESTEasy, Hibernate 7 and the masking ITs run only there. That is why the spike runs first and the full `-Pci` lane gates the merge.

**Viable options**

| Option | Pros (bounded) | Cons (bounded) |
|---|---|---|
| **A. Phase 0 on 3.5.16 (instruments + both-lines code pins), then a minimal 4.1.3 bump; MVC + RestClient pinned to Jackson 2 in code, SDR on a Jackson-3 port (CHOSEN)** | Each risk is isolated and CI-graded alone. The MVC/RestClient pin lands on 3.5 as a measured no-op, so the bump PR does not change which converter writes MVC JSON. Rollback is a pure image. | Two Jackson stacks until Phase 2. Framework 7 already marks `extendMessageConverters` and `RestClient.Builder.messageConverters(Consumer)` deprecated (jar-verified), and plans to drop Jackson-2 auto-detection in 7.1 and remove it in 7.2 (analysis §3), so this debt has a date. Six ported classes, not five (RD-NEW). |
| **B. Same Phase 0, but bump to Boot 4.2.0** | Longer support runway. Spring Cloud 2026.0.x aligns. springdoc 3.2.1 line. | Not trial-built; every count, javap result and floor is for 4.1.3. Reopens owner decision 4. Jackson-2 removal pressure is higher on newer lines (UNVERIFIED for 4.2). |

**Invalidated options (owner-rejected 2026-11-26; reasons in §9)**
- **Jackson 3 everywhere now.** It ports every MVC DTO path, the RestClient reads and `ObjectMapper` users in the same PR as the platform major. The hybrid keeps Jackson-3 code to six SDR classes.
- **Pause on 3.5.16.** It is the last OSS 3.5 release, and the `spring-webmvc` 6.2.19 CRITICAL residuals close only on 7.0 (analysis §7).
- **One long-lived migration branch.** Nothing is graded until the end. `develop` merges 10 PRs per week and 18 per two weeks (first-parent counts on `origin/develop`, 2026-11-26), and each one is a re-grade trigger under `wms-merge`.

---

## 0. Affected sites (enumeration before drafting)

**Method**
- Rows come from the trial build and run (analysis §5) and were re-grepped on `origin/develop` with `git grep`. Text sources only, so the ugrep binary-skip trap does not apply.
- r2 adds rows from the two reviews (verified by me, cited) and from a **Jackson-boundary sweep**:
  - `git grep 'import com.fasterxml.jackson.databind.annotation.'` on `src/main` → 1 hit, `Sysprop.java:7`. Positive control: the same sweep for `com.fasterxml.jackson.annotation.` hits 35 files.
  - `git grep -E '\.(body|toEntity)\(.*JsonNode'` → 2 RestClient reads.
  - `git grep -E 'RestClient\.builder\('` → 4 sites.

**Blind spots**
- Annotation-only and module-registration constructs are visible only to the boundary sweep and to the new ArchTest (§3.11). Programmatic mixins are not swept.
- Deployed `/config/` is not in the repo (C1).
- Behaviour-only Hibernate 7 changes are risks, not rows (R4).

### 0.1 Build / config

| # | File:line | Construct | In scope? | Phase |
|---|---|---|---|---|
| B1 | `pom.xml:16` | parent `3.5.16` | yes | P1 |
| B2 | `pom.xml:57`, `:912-918` | `spring-cloud-dependencies` 2025.0.1 BOM import. 0 Spring Cloud artifacts used (analysis TL;DR 3) | yes, delete | P0-C |
| B3 | `pom.xml:92-97` | six upward overrides | yes:<br>• keep `postgresql.version` 42.7.15<br>• `jackson-bom.version` → `jackson-2-bom.version` 2.21.9<br>• delete tomcat, netty, httpclient5, httpcore5 | P1 |
| B4 | `pom.xml:250` | springdoc 2.8.15 | → 3.2.0 | P1 |
| B5 | `pom.xml:288` | keycloak-admin-client 26.0.6 (RESTEasy 6.2, JAX-RS 3.1) | pin `jakarta-ws-rs.version` 3.1.0 | P1 |
| B6 | `pom.xml:341` | json-smart 2.5.2 explicit. It becomes a downward pin vs the managed 2.6.1 | drop the version | P1 |
| B7 | `pom.xml:409,414` | `org.testcontainers:junit-jupiter` / `:postgresql` | rename | P0-G (optional) else P1 |
| B8 | `pom.xml:425` | `mockito-inline` 5.2.0 (empty relocation) | no, harmless | — |
| B9 | `pom.xml:591` | `pitest-junit5-plugin` 1.2.3 ("coupled to the JUnit platform version") | verify on JUnit 6 | spike / P1 |
| B10 | `pom.xml:610-611`, `:727-728` | surefire 3.2.5 / failsafe 3.1.2 pinned | verify non-zero counts per lane | spike / P1 |
| B11 | new deps | `spring-boot-jackson2`, plus test modules `spring-boot-webmvc-test`, `-jdbc-test`, `-data-jpa-test`, `-security-test` | yes. **Not** `spring-boot-flyway` | P1 |
| B12 | surefire/failsafe `argLine` | JVM zone not pinned. The test `application.properties:124-128` comment says "Nothing pins the test JVM's zone … CI runs in UTC" | add `-Duser.timezone=UTC` (CR-M1) to surefire, to failsafe, **and to PIT's own `<jvmArgs>`** (`pom.xml:599-605`; PIT runs with `parseSurefireConfig=false`, so it does not inherit argLine; CR2-L-2) | P0-A |
| C1 | deployed `/config/*.properties` (not in repo; `RequestHeaderSizeFloor.java:20`) | may hold:<br>• the poison key<br>• `spring.jackson.*` values that shape today's SDR wire<br>• `rest.security.enabled`<br>• a servlet path | devops captures **values** on DEV, UAT and PRD **before P0-A** (§5.1 #3); the per-key rule is in §3.12 | prereq of P0-A |
| P1r | `src/main/resources/application.properties:190` | `spring.jackson.deserialization.adjust-dates-to-context-time-zone=true`, a startup failure on Boot 4 | **delete** (§3.6). The same key left in a deployed `/config/` is tolerated on 4.x by §3.13 (r3.4) | P0-F; §3.13 in P1 |
| P2r | `src/test/resources/application.properties:122` | same key | delete | P0-F |
| P3r | `application.properties:20,191`; test `:28,123` | `spring.jackson.default-property-inclusion`, `spring.jackson.time-zone` | §3.12. The test profile is aligned with the production capture in **P0-A** (before recording). **P0-H** moves every non-default value into `jsonCustomizer` code and deletes the keys from the jar and test files. **As implemented (r3.3):** only `default-property-inclusion=NON_NULL` was a true move; `time-zone=UTC` was in the delete row, because UTC is Jackson's default and `jsonCustomizer` already set `timeZone(UTC)`. Devops deletes `default-property-inclusion` from `/config/` once the stack runs a P0-H image; `time-zone` (and `adjust-dates`) may go any time (r3.3, §5.1 #4) | P0-A / P0-H |
| P4r | `application.properties:157` | `management.tracing.enabled=false` | delete in P1. Boot 4 has no tracing auto-config module on this classpath (analysis M13), so absence is the guard (AC-1.6b) | P1 |
| P5r | `application.properties:288`; test `:47` | `spring.flyway.enabled=false` | keep (an unknown key on 4.x, harmless) | — |
| P6r | `application.properties:21` | `spring.mvc.problemdetails.enabled=true`. **Inert under `@EnableWebMvc` on both lines** (`ProblemDetailsErrorHandlingConfiguration` is nested in the backed-off `WebMvcAutoConfiguration`; AR-L4/CR-M7) | no change. Noted only | — |
| P7r | `application-integration.properties:65-70`, `application-postgres-integration.properties:198-203` | test-profile security exclusions use 3.5 FQNs only (T14) | append the 4.x FQNs | P0-B |

### 0.2 Main code

| # | File:line | Construct | In scope? | Phase |
|---|---|---|---|---|
| M1 | `StartApplication.java:42-45` | `exclude = {7 classes}` | → `excludeName`: the 3.5 set (7) + the 4.x set (8, incl. `ServletWebSecurityAutoConfiguration`) = 15 names | P0-B |
| M1b | (new, CR-M3) 4.x `org.springframework.boot.security.autoconfigure.web.servlet.ServletWebSecurityAutoConfiguration` (in `spring-boot-security-4.1.3.jar`, jar-verified; nested `EnableWebSecurityConfiguration`, `SecurityFilterChainConfiguration`, `PathPatternRequestMatcherBuilderConfiguration`) | On 3.5 this content came via the excluded `SecurityAutoConfiguration`. The app declares `@EnableWebSecurity` itself (`SecurityConfiguration.java:41`) | **exclude** in main. **Not** `SecurityFilterAutoConfiguration` (it registers the filter; 3.5 does not exclude it either) | P0-B |
| M2 | `config/RedisConfig.java:3,16` | `@Import(RedisAutoConfiguration.class)` | import move | P1 |
| M3 | `config/RequestHeaderSizeFloor.java:4,30,36` | `ConfigurableTomcatWebServerFactory` | import move | P1 |
| M4 | `EndpointHealthCheck.java` imports `org.springframework.boot.actuate.health.*` | → `org.springframework.boot.health.contributor.*` | | P1 |
| M5 | `landlord/config/LandlordDatabaseConfig.java:8,45` | `EntityManagerFactoryBuilder` | import move | P1 |
| M6 | `landlord/config/TenantDatabaseConfig.java:7-11,87,101,117` | Hibernate/JPA properties + builder | import move; behaviour risk R4 | P1 |
| M7 | `WebConfigurer.java:22,98` | `Jackson2ObjectMapperBuilderCustomizer` import | → `org.springframework.boot.jackson2.autoconfigure.*` | P1 |
| M8 | `WebConfigurer.java:98-117` `jsonCustomizer()`; `:109` "SBDEV-2578: this builder also configures the Spring Data REST mapper" | does not reach SDR on Boot 4 | Jackson-3 port (§3.7) | P1 |
| M8b | `WebConfigurer.java:100` `LocalDateSerializer(DateTimeFormatter.ofPattern(dateFormat))`, `dateFormat = "yyyy-MM-dd"` (`:46`) | builder configuration handed to SDR | carried as configuration (RD-1a) | P1 |
| **M9** | `WebConfigurer.java:41` `@EnableWebMvc`; `:89-95` app `MappingJackson2HttpMessageConverter` bean; `:119-133` `extendMessageConverters` **appends** that bean, then mutates the first `MappingJackson2HttpMessageConverter` in the list | **r2 correction (AR-H1/CR-H1, verified):**<br>• **On 3.5** the MVC JSON writer is Framework's *default* `MappingJackson2HttpMessageConverter`. Its no-arg constructor builds its mapper through `Jackson2ObjectMapperBuilder.json().build()` (javap, 6.2.19 and 7.0.11). The loop mutates it. It is **not** the `@Primary` mapper.<br>• **On 7.0.11** `DefaultHttpMessageConverters$DefaultBuilder` checks `JACKSON_PRESENT` before `JACKSON_2_PRESENT` (javap offsets 110/130), so a raw Jackson-3 `JacksonJsonHttpMessageConverter` takes that slot.<br>• `preferred-json-mapper` is never consulted because `WebMvcAutoConfiguration` backs off under `@EnableWebMvc` | **Pin in code, both lines** (§3.5) | **P0-E** |
| **M9b** | (new, CR-H2) the RestClient builders:<br>• `SecurityConfiguration` `restClient()` bean, `RestClient.builder()…build()` (shared)<br>• `SecurityConfiguration` `fallbackRestClient()` (extracted by P0-E review fix L3)<br>• `service/HttpRestService` constructor's `RestClient.builder()`<br>• `service/KeycloakPasswordVerifier` verifier client `RestClient.builder()` | On 7.0.11 the client default converters are also Jackson-3-first | pin via `messageConverters(Consumer)`, which exists on 6.2.19 **and** 7.0.11 (deprecated on 7, jar-verified) | **P0-E** |
| **M9c** | (new, CR-H2) Jackson-2 reads through a RestClient:<br>• `controller/TokenController.java:106` `.toEntity(JsonNode.class)` (`/token`)<br>• `service/PlatformVersionCacheService.java:131` `.body(JsonNode.class)` (feeds `/api/public/version`) | Jackson 3 cannot build a Jackson-2 `JsonNode` | fixed by M9b. Tests AC-0.9 | P0-E |
| M9d | other RestClient reads:<br>• `KeycloakPasswordVerifier` discovery and token reads, `.body(Map.class)`<br>• `EndpointHealthCheck.java:60` and `TokenController.java:179` `String`<br>• `HttpRestService` sends a pre-serialized `String` (`:95-121`) | unaffected in type, but now read through the pinned converter (identical to 3.5) | covered by M9b | P0-E |
| M10 | `controller/UserController.java:826` `new ResponseEntity<>(null, HttpStatus.OK)` | ambiguous on Framework 7 | → `new ResponseEntity<>(HttpStatus.OK)` | P0-C |
| M11 | = P1r | | | |
| M12 | = P3r | | | |
| M13 | = P4r | | | |
| M14 | `config/CacheConfig.java:80-81` `GenericJackson2JsonRedisSerializer` | redis profile only | no, later | — |
| M15 | `SecurityConfiguration.java:146-190` `requestMatchers(String…)` | `PathPatternRequestMatcher` on Security 7. No servlet path in repo props (grep `servlet.path` = 0) | verify (context tests + P9). §5.1 #3 greps `/config/` for a servlet path | P1 |
| M16 | `SecurityConfiguration.java:42,109` `@ConditionalOnProperty(rest.security.enabled)`, "`rest.security.enabled=false` does NOT disable security. It swaps this chain for Boot's `jwtSecurityFilterChain`" | that Boot fallback is absent on 4.x (and on 3.5 production it most likely failed startup instead, §3.14) | §3.14 startup guard (AC-1.20) + comment fix; §5.1 #3 capture | P1 |
| M17 | `landlord/config/MultiTenantJwtDecoder.java:115` | `JwtValidators.createDefaultWithIssuer` adds `JwtTypeValidator.jwt()` on 7.1.3: `validTypes=[JWT]`, **`setAllowEmpty(true)`** (jar-verified), plus `X509CertificateThumbprintValidator` | AC-1.7 | P1 |
| M17b | `landlord/config/LandlordAdminSecurityConfiguration.java:99` | same call | AC-1.7 | P1 |
| M18 | `service/KeycloakPasswordVerifier.java:326` `new RestTemplate(...)` | deprecation in 7.1 | no, later | — |
| M19 | `landlord/config/TenantIdentifierResolver.java:8` raw type | generic in Hibernate 7.4 | `<String>` | P1 |
| M20 | `TenantDatabaseConfig.java:121` `hibernate.multiTenancy` | inert since Hibernate 6 | no | — |
| M21 | `RestConfiguration.java` SDR 4.5 line citations | stale | refresh | P1 |
| M22 | `security/SdrFunctionGuard.java` mapping counts | may shift | AC-1.9 | P1 |
| M23 | `ProblemDetail.forStatusAndDetail` sites: **19** (git grep; 11 in `RestExceptionHandler`):<br>• `RestExceptionHandler.java:154-434`<br>• `MobileEndpointExceptionHandler.java:95,150,174`<br>• `RestEndpointExceptionHandler.java:122`<br>• `RestEndpointFallbackExceptionHandler.java:67,105`<br>• `BillOfLadingController.java:658`<br>• `controller/mobile/ReplenishController.java:250` | Framework 7 no longer defaults `type`. **r2:** there are *no* framework-generated ProblemDetail bodies (P6r inert; no handler extends `ResponseEntityExceptionHandler`) | central advice (§3.2) | P0-D |
| M23b | `security/AuthzDenialWriter.java:57` `problem.put("type", "about:blank");` | writes a `Map` | no change; it is a golden row | P0-A |
| **M23c** | (new, AR-H2) `model/Sysprop.java:7,25` `@com.fasterxml.jackson.databind.annotation.JsonSerialize(using = SysvalueMaskingSerializer.class)`; `model/SysvalueMaskingSerializer.java:7,26` extends Jackson-2 `StdSerializer`. `SyspropRepository.java:15` is exported at `path = "sysprop"` | Jackson 3's introspector does not see the Jackson-2 databind annotation, so **SDR would emit secrets in clear** | Jackson-3 twin + both annotations + ArchTest (§3.11). **RD-NEW** | P1 (golden P0-A) |
| M24 | `TenantDatabaseConfig.java:86-106` naming strategy default → `PhysicalNamingStrategySnakeCaseImpl` | 0/822 identifiers differ (analysis M24) | accept; T5 asserts names | P1 |
| M25 | `security/FunctionGuardInterceptor.java:77`; `WebConfig.java:90-104` ("Keep this bean declared AFTER `functionGuardMappedInterceptor`… declaration order here is the chain order") | `detectMappedInterceptors` present on 7.0.11 (AR, javap); order invariant pinned by `ReplenishorderSdrTripwireContextTest` | verify both (AC-1.9b) | P1 |

### 0.3 Test code (all trial-hit unless noted; analysis §5.2)

| # | File:line | Construct | In scope? | Phase |
|---|---|---|---|---|
| T1 | 12 files importing `org.springframework.boot.test.autoconfigure.web.servlet.*` (incl. `common/base/BaseControllerIntegrationTest.java:5,20`) | package move | yes | P1 |
| T2 | `integration/controller/ClientControllerIntegrationTest.java:8,22` | `AutoConfigureTestDatabase` move | yes | P1 |
| T3 | `unit/config/DefaultServletWriteDisabledTest.java:9` | tomcat move | yes | P1 |
| T4 | `unit/config/RequestHeaderSizeTest.java:12-15,103,119,134` | ctor change | yes | P1 |
| T5 | `unit/config/JpaPropertiesReachPersistenceUnitsTest.java:14,15,101,136,143,180` | `:180` pins the naming-strategy class | assert names | P1 |
| T6 | `unit/config/StartApplicationAutoConfigurationExclusionUnitTest.java:16-18,59,71` | reads `exclude()` | read `excludeName()` | P0-B |
| T7 | `unit/config/DependencyCveFloorTest.java:16,25,93-157` | probes + 24 rows | P0-C (4.x entries, probe swap); P1 (drop spring-retry, add `tools.jackson`) | P0-C/P1 |
| T7b | `unit/config/EmbeddedTomcatVersionFloorTest.java:64-67` has `"11.0", "11.0.25"` | — | no change | — |
| T8 | `unit/config/LandlordLookupUniquenessArchTest.java:18` | package move | yes | P1 |
| T9 | `landlord/config/TenantPoolMetricsContextTest.java:8,110` | moves | yes | P1 |
| T10 | `unit/model/BoxtypeSdrPutUnitTest.java` | Jackson 3 port | yes | P1 |
| T11 | `unit/repo/PagedNativeQuerySortAliasUnitTest.java:153-155` | `detectAlias` package-private | real fix §3.9 | P1 |
| T13 | `src/test/resources/META-INF/spring.factories` | honoured | no | — |
| T15 | `@WithMockUser` users | `spring-boot-security-test` | yes | P1 |
| T16 | `service/KeycloakServiceIntegrationTest.java:29` `@Disabled` | no real RESTEasy client test | new smoke (AC-1.10) | P1 |
| T17 | (new) `unit/controller/TokenControllerUnitTest.java`, `unit/service/PlatformVersionCacheServiceUnitTest.java` | do not drive a real `RestClient` (trial unit lane passed, CR-H2) | add real-client tests (AC-0.9) | P0-E |

---

## 1. Problem Statement

`wms2-api` runs Boot **3.5.16**, the last OSS 3.5 release. Its CVE posture rests on six upward overrides (`pom.xml:92-97`), and two CRITICAL `spring-webmvc` 6.2.19 residuals close only on Framework 7.0 (analysis §7). A trial on 4.1.3 compiles with **35 changed paths** (`git status --porcelain` in the trial = 35: pom, 8 main Java files, `application.properties`, 22 test Java files, 3 test property files). Its unit lane ran 10,854 tests with 21 failures, all explained (analysis §4.4). That trial did **not** see the following:

1. **Startup failure on Boot 4**: the `spring.jackson.deserialization.adjust-dates-*` key at `application.properties:190`, and possibly in `/config/`.
2. **MVC JSON switches to raw Jackson 3** (AR-H1/CR-H1). Because of `@EnableWebMvc`, it loses per-tenant timestamp formats, `NON_NULL`, the `ProblemDetail` mixin and every app mutation. The unit lane has no full-context MVC date assertion, so it stayed green.
3. **Two RestClient paths break**: `/token` and `/api/public/version` read a Jackson-2 `JsonNode` through Jackson-3 converters (CR-H2).
4. **SDR loses its date (de)serializers** (analysis M8) **and the `Sysprop` secret mask** (AR-H2). The second is a fail-open disclosure; the masking ITs are failsafe-only and never ran in the trial.
5. **Silent security-chain substitution**: the test profiles' T14 exclusions, plus an unexcluded `ServletWebSecurityAutoConfiguration` in production (CR-M3).
6. **Error bodies lose `"type":"about:blank"`** (M23).
7. **The IT lane is unproved**: Hibernate 7 tenancy, Flyway 12, RESTEasy vs JAX-RS 4, Hikari 7.

---

## 2. Current Architecture (the "is", corrected in r2)

### 2.1 JSON stack on 3.5.16

```
 @RestController ─▶ HttpMessageConverters list built by WebMvcConfigurationSupport (@EnableWebMvc, WebConfigurer:41)
                    ├─ … [index 6] Framework DEFAULT MappingJackson2HttpMessageConverter  ◀── WINS for application/json
                    │      mapper = Jackson2ObjectMapperBuilder.json().build()  (ProblemDetailJacksonMixin, Jdk8/ParameterNames
                    │      modules, DEFAULT_VIEW_INCLUSION off), then MUTATED by extendMessageConverters (:119-133):
                    │      WRITE_DATES_AS_TIMESTAMPS off, StdDateFormat, FAIL_ON_UNKNOWN off, NON_NULL, JavaTimeModule,
                    │      WmsTimestampFormatModule (4 Utc*Serializer + LegacyTimestampDeserializer.all())
                    └─ [last] app bean mappingJackson2HttpMessageConverter() (@Primary mapper)  ── appended, never wins
 SDR / HATEOAS ─▶ Boot Jackson2ObjectMapperBuilder ◀── jsonCustomizer (:98-117) + spring.jackson.* (jar :20,:190,:191 —
                    but DEPLOYED stacks read /config/ only, so the real values are unknown → §5.1 #3)
 RestClient (4 sites) ─▶ Framework default client converters (Jackson-2 MappingJackson2HttpMessageConverter, default mapper)
 @Primary ObjectMapper (new ObjectMapper(), :76-87) ─▶ injected users: outbox payloads (OutboxDispatchService:98,123),
                    TokenController.detrack readTree, JwtAccessTokenCustomizer, etc.
```

The converter order and the winner were measured by the Architect on both resolved classpaths (AR-H1). The 3.5 winner is at index 6; on the trial classpath, index 5 is Jackson 3. I did not re-run that probe. I did confirm its mechanism by javap (`DefaultBuilder` branch order; `MappingJackson2HttpMessageConverter()` → `Jackson2ObjectMapperBuilder.json()`).

The per-tenant format (`LEGACY` = `yyyy-MM-dd HH:mm:ss`, `ISO8601_UTC` = `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`) comes from sysprop `API_TIMESTAMP_FORMAT` (`WmsConstants.java:1209`) via `ApiTimestampFormatResolver`. That sysprop is cached in `sysprops`, a 2-minute per-replica Caffeine cache (`CacheConfig.java:36`).

### 2.2 Boot auto-config exclusions
- App: `StartApplication.java:42-45`, 7 classes. The Flyway exclusion is the SBDEV-2801 production guard.
- Tests: the two profile files, with 5 security auto-configs by 3.5 FQN. The `integration` profile also sets `rest.security.enabled=false` (`application-integration.properties:60`).

### 2.3 Auth / tenancy (unchanged code; risks in §10)
`TenantFilter` (`X-Tenant-ID`) → `MultiTenantJwtDecoder` (`:115`) and `LandlordAdminSecurityConfiguration` (`@Order(1)`, `:99`) → `SecurityConfiguration` chain (`@EnableWebSecurity :41`) → `FunctionGuardInterceptor` as a `MappedInterceptor` bean (`WebConfig.java:90-92`), with the SDR tripwire declared after it (`:103-104`) → `TenantDynamicRoutingDataSource` (`AbstractRoutingDataSource`) + two TMs.

### 2.4 Current state on DEV (read-only, `dev_wh01_om1` via `wms-dev-probe/scripts/q.sh`, 2026-11-26; the Critic re-ran the first six and got the same results)

| Query | Result |
|---|---|
| `SELECT syskey, sysvalue, client_id, workstation FROM los_sysprop WHERE syskey='API_TIMESTAMP_FORMAT'` | 1 row: `ISO8601_UTC`, 0, `DEFAULT`. **No LEGACY on DEV** |
| `SELECT count(*), count(*) FILTER (WHERE created IS NOT NULL) FROM boxtype` | 157 / 156 |
| `SELECT id, modified::date, version FROM boxtype WHERE modified < now()-interval '30 days' ORDER BY modified LIMIT 1` | `52000`, 2019-02-07, version 0. 157 rows older than 30 days |
| `SELECT count(*) FROM client` / with `modified` > 30 days old | 170 / 160 |
| `SELECT process_type, status, count(*) FROM outbox_message GROUP BY 1,2` | SENT 3, FAILED_TERMINAL 5 (last organic SENT 2026-11-21) |
| `SELECT count(*), max(installed_rank), count(*) FILTER (WHERE NOT success) FROM flyway_schema_history` | 56 / 56 / 0; newest `2.2.55` |
| `SELECT count(*) FROM mywms_user` / `WHERE name='panderson'` / `WHERE name LIKE 'sbdev3172%'` | 98 / 1 / 0 |
| `SELECT syskey FROM los_sysprop WHERE syskey ~* '(pass|secret|token|apikey|api_key|oms_api_user)'` | 1: `OMS_API_USER` (values not read) |
| landlord tenant list (`mcp__landlord-dev__execute_sql`) | **not obtained**: MCP "server closed the connection" (known outage). Implementer runs it (§7.3 P1) |

---

## 3. Design (the "will be")

**Phase layout (r2)**
- **P-1 spike** (no merge).
- **Phase 0**: seven PRs on 3.5.16, each CI-graded alone and each correct on 4.1.3: **P0-A** goldens (on config aligned with production) · **P0-B** exclusions · **P0-C** the inert-on-3.5 bundle · **P0-D** ProblemDetail · **P0-E** Jackson-2 converter pins · **P0-F** adjust-dates key · **P0-H** Jackson config into code, plus the startup key guard (§3.12, r3). Plus optional **P0-G** (Testcontainers 2).
- **Phase 1**: one PR, the bump.

### 3.0 P-1 — IT-lane spike on 4.1.3 (CR-M6)

**Goal.** Learn the failsafe failure classes *before* shaping Phase 0. A fifth failure class would change the plan.

**How**
1. Create a fresh scratch worktree off `1b275fa6`.
2. Apply the trial's diff, read-only from the trial: `git -C <trial> diff | git -C <scratch> apply`. The trial itself is untouched.
3. Run `mvn clean verify -Pci` with Docker and JDK 21.
4. Record:
   - per-lane run, fail and error counts (proves B10 non-zero);
   - each failing IT class with its root cause;
   - one PIT smoke on one class (B9, `killed > 0`).

5. **Cross-version Flyway check** (AR2-N-L4):
   - migrate a fresh Testcontainers PostgreSQL with Flyway **12.4.0** (trial classpath);
   - run `Flyway.validate()` against it with **11.7.2** (develop classpath, `ignoreMigrationPatterns=*:future` as in `StartupFlywayMigrator.java:38-40`);
   - record pass or fail.

   This is the only instrument for "11 re-reads 12-written history". On DEV, P13 writes no new rows (§7.3).
6. **Isolation.** The spike uses its own Docker daemon or project name and an isolated IT DB (memory hub: IT DB cross-talk).

**Reds already expected (pre-classified, AR2-N-L5).** The applied trial diff has none of the r2/r3 fixes: no P0-E pin, no masking twin, no the SDR override (`RestConfiguration.configureJacksonObjectMapper`), and it still has the inert `preferred-json-mapper=jackson2`. These reds therefore **do not** trigger a revision. They are recorded as full-context runtime confirmation of AR-H1/CR-H2/AR-H2:
- (i) MVC JSON shape and date ITs (`ClientControllerLegacyIntegrationTest`, `SyspropLegacyTimestampRoundTripIntegrationTest`): Jackson 3 writes MVC (AR-H1).

**P-1 result (2026-11-26, analysis §4.5): no NEW failure classes. No plan revision needed.**
- Unit lane: 10,854 run / 21 failed, all (iv). IT lane: 1,389 run / 8 failed / 22 skipped, equal to the develop baseline in size.
- The 8 IT reds are 3 classes: `SyspropSecretMaskingIntegrationTest` 6/25 ((iii) on SDR routes, (i) on 2 MVC `SystemPropertyController` routes: runtime proof of AR-H1), `SysvalueMaskingCurrentValueIT` 1/1 (iii), `SyspropLegacyTimestampRoundTripIntegrationTest` 1/1.
- **Label correction:** the timestamp IT fails on the **SDR** route `/v3/sysprop/{id}`, so it is fixed by the Jackson-3 `LegacyTimestampDeserializer`/`Utc*` port (Phase 1), not by the P0-E MVC pin.
- `ClientControllerLegacyIntegrationTest` stayed green: it asserts no date or JSON shape, so it is blind here; the P0-A goldens are what cover it. Group (ii) (CR-H2) produced no red: unconfirmed, not disproven; keep its test.
- `PagedNativeQuerySortAliasUnitTest` without the shim does not compile (blocks the whole run); §3.9 remains mandatory for Phase 1.
- PIT smoke `SyspropSecrets` 10/10 killed on JUnit 6 with pitest-junit5-plugin 1.2.3. Flyway 12.4.0-written landlord (3) + tenant (56) history validates under 11.7.2, including a `*:future` extra migration; control (pattern cleared) failed as expected.
- (ii) Any IT reading a Jackson-2 `JsonNode` through a RestClient (CR-H2).
- (iii) `SyspropSecretMaskingIntegrationTest` and `SysvalueMaskingCurrentValueIT`: SDR masking lost (AR-H2).
- (iv) The 4 unit classes from analysis §4.4.

**Output.** Appended to the analysis as §4.5. Any failure class **not** in (i)–(iv) and not in §10's risk table triggers a plan revision before P0-A is opened.

**Size.** About 1 day: a ~1–2 h run, about 1 h for the Flyway cross-check, plus triage. Throwaway; it never merges.

### 3.1 P0-B — Auto-config exclusions by name, main and test (M1, M1b, T6, T14/P7r)

**Solution**
- `StartApplication`: `@SpringBootApplication(excludeName = {15 strings})`, with the 3.5 seven and the 4.x eight:
  - `org.springframework.boot.security.autoconfigure.{SecurityAutoConfiguration,UserDetailsServiceAutoConfiguration}`
  - `…security.autoconfigure.web.servlet.ServletWebSecurityAutoConfiguration` (**new in r2**)
  - `…jdbc.autoconfigure.DataSourceAutoConfiguration`
  - `…hibernate.autoconfigure.HibernateJpaAutoConfiguration`
  - `…data.redis.autoconfigure.{DataRedisAutoConfiguration,DataRedisRepositoriesAutoConfiguration}`
  - `…flyway.autoconfigure.FlywayAutoConfiguration`

  Safe on both lines: `checkExcludedClasses` rejects only a name that is present **and** not a candidate (analysis M1, javap).
- `SecurityFilterAutoConfiguration` is **not** excluded in main, on either line (CR-M3). It registers the `springSecurityFilterChain` filter.
- Test profiles: append the **seven** 4.x security FQNs, including `ServletWebSecurityAutoConfiguration`, and keep the 3.5 set. (Seven, not five: two 3.5 auto-configs each split in two on 4.x. Corrected by the P0-B review, 2026-11-27; the P0-B commit is right.)
- Phase 2 removes the 3.5 halves.

**Why `ServletWebSecurityAutoConfiguration` is excluded.** On 3.5 its content (`SpringBootWebSecurityConfiguration`, the `@EnableWebSecurity` enabler) arrived via the excluded `SecurityAutoConfiguration` (CR-M3, javap). The app declares `@EnableWebSecurity` itself (`SecurityConfiguration.java:41`), so excluding it reproduces 3.5.

**Residual risk (UNVERIFIED).** Its nested `PathPatternRequestMatcherBuilderConfiguration` matters only with a servlet path. None is set in the repo (grep 0), and `/config/` is checked in §5.1 #3. The trial ran with it **included**, so this exclusion is new and is proven by AC-0.2(c) plus the unit lane in the spike/P1.

### 3.2 P0-D — `ProblemDetail.type` defaulted centrally (M23)

- New `@ControllerAdvice` `ProblemDetailTypeDefaultAdvice implements ResponseBodyAdvice<Object>`. In `beforeBodyWrite`, a `ProblemDetail` body with `getType()==null` gets `setType(URI.create("about:blank"))`.
- No-op on 3.5. On 4.x it covers all 18 app build sites (10 in `RestExceptionHandler`), the two pass-throughs below, and any future one: invariant over instance. (Count corrected by the P0-D review, 2026-11-27.)
- Scope is corrected in r2 (AR-L4/CR-M7). **Correction (P0-D review, 2026-11-27):** two handlers do pass Spring's own ProblemDetail through, via `errorResponse.getBody()`: `MobileEndpointExceptionHandler` and `RestEndpointFallbackExceptionHandler`. The advice covers both, and the P0-A error goldens need one row on that path (e.g. a mobile 405). Otherwise there are no framework-generated ProblemDetails in this app: `spring.mvc.problemdetails.enabled` is inert under `@EnableWebMvc`, and `RestExceptionHandler` (`:48-49`) does not extend `ResponseEntityExceptionHandler`. Framework 405 / 400 type-mismatch outside `controller.mobile` go through `DefaultHandlerExceptionResolver.sendError`.
- The error goldens therefore record whatever actually renders. In MockMvc that is status plus an empty body; it is not a ProblemDetail.

### 3.3 P0-C — Inert-on-3.5 bundle: floors + Spring Cloud BOM + `ResponseEntity` (merges r1 P0-3/P0-5/P0-7; AR-T-B)

**Decision: one PR with three commits.**
- Each item keeps its own instrument: floor tests, a `dependency:list` diff, and the existing `UserController` tests.
- Each is mechanical and is a measured no-op on 3.5.
- Merging saves two full `-Pci` plus review-lane cycles.
- Rollback stays per-commit (`git revert <sha>`).

**The three commits**
- **(a) Floors.**
  - Add the 4.x-line entry to each `DependencyCveFloorTest.floors()` row (analysis §7). Examples: spring-core/-expression/-web `7.0.8`, spring-webmvc `7.0.9`, netty-handler `4.2.17`.
  - Lines with no OSV fix get an explicit policy `.0` entry with a comment saying so.
  - Swap the actuator probe to `org.springframework.boot.actuate.endpoint.annotation.Endpoint` (in `spring-boot-actuator` 3.5.16 and 4.1.3, jar-verified).
  - Add `everyRowCarriesBothLines()`: asserts every row's map has a 3.x/2.x line key **and** the 4.x line key from a literal table in the test. This makes the commit mutation-checkable on 3.5.
  - Tomcat already has `11.0 → 11.0.25`.
- **(b) Spring Cloud BOM.** Delete `pom.xml:57` and `:912-918`. `mvn dependency:list -Dsort` must be byte-identical; positive control: the BOM vanishes from `help:effective-pom`.
- **(c) `ResponseEntity`.** `UserController.java:826` → `return new ResponseEntity<>(HttpStatus.OK);`.

### 3.4 P0-A — Golden wire-contract tests (lands FIRST after the spike)

**Determinism rules (CR-M1, AR-M1)**
0. **Config aligned before recording (r3, §3.12).** The test profile's `spring.jackson.*` (`src/test/resources/application.properties:28,123`) is set to the production capture from §5.1 #3 before the first `-Dgolden.record=true` run. The recorded SDR goldens are therefore production truth on 3.5. Gate: no capture means no recording. If the stacks disagree, the gate is D-1. **Step 0b (r3.1, S-4):** after aligning and before the first recording run, run the full suite (`mvn clean verify -Pci`) and compare it with the §5.1 #9a baseline. A new red goes to Nam under D-1 and is not fixed by editing tests (AC-0.12).
1. **Seeding by native SQL INSERT inside the test transaction (r3, CR2-N-2).**
   - Rows use out-of-band ids `9172001…`, fixed `created`/`modified` = `2026-01-02 03:04:05.678` and `version=0`.
   - The `JdbcTemplate` is **`new JdbcTemplate(tenantDynamicRoutingDataSource)`**. Note: the only `JdbcTemplate` bean in this context is the *landlord* one (`TestDatabaseConfig.java:46-47`), and the test `tenantDynamicRoutingDataSource` is a Mockito mock that answers with landlord connections (`:50-69`).
   - Before inserting, the class asserts `TransactionSynchronizationManager.hasResource(seedTemplate.getDataSource())` (r3.1, S-2), where `seedTemplate` is the template that actually does the inserts. This checks that the seed joins `BaseIntegrationTest`'s `@Transactional("tenantTransactionManager")` (`BaseIntegrationTest.java:32`) and rolls back with it, rather than assuming so. Because the assertion reads the seeding template's own data source, seeding through the landlord `JdbcTemplate` bean makes it go red: no transaction resource is bound under the landlord `DataSource`.
   - **Never** use the existing fixture pattern of a raw `getConnection()` + MERGE + `commit()` (`ClientControllerLegacyIntegrationTest`). It commits on its own connection and leaks.
   - Raw SQL bypasses `AuditingEntityListener` (`AbstractBaseEntity.java:17,34,37`; `@EnableJpaAuditing` at `StartApplication.java:29`). A JPA `save()` would stamp `now()`.
1a. **Dedicated context.** All golden classes share one `@TestPropertySource(properties = "sbdev3172.golden=true")`. That gives them their own cached context and therefore their own per-context H2 DB: `jdbc:h2:mem:wms_integration_<per-context id>`, per SBDEV-3843, as cited in `StockrecordViewHalContextTest`'s javadoc. Other classes' auto-committed MERGE rows (e.g. the `System` client) cannot appear there.
1b. **Caller for function-gated MVC routes.** `GET /v3/client/allClients` carries an any-of `@RequiresFunction` (`ClientController.java:313-325`). `FunctionGuardInterceptor` gates MVC whatever `rest.security.enabled` says (`:279-289`, `accessService.checkAnyAccess(username, …)`), and in this lane a plain MockMvc call has a null `Authentication`, as that class's comment records. So:
   - the method is `@WithMockUser` (username `user`);
   - the fixture grants `WEB_UI_VIEW_CLIENT` through the real `User → UserGroup → UserRole → UserFunction` chain, following `ClientControllerLegacyIntegrationTest`'s grant block, but with every row, including the `los_sequencenumber` and the `System` client id 0, inserted **inside** the transaction by rule 1;
   - the golden then includes the `System` client row, with fixed timestamps.
2. **JVM zone.** `-Duser.timezone=UTC` is added to both the surefire and failsafe `argLine` (B12). This aligns dev hosts with CI, which the test properties comment says runs in UTC. Each golden class also asserts `TimeZone.getDefault().getID()=="UTC"` in `@BeforeAll` as a hard failure, not an assumption.
3. **Ids / ETag / links.** Ids are fixed (rule 1). `ETag` is asserted separately (`"0"`). HAL links keep MockMvc's `http://localhost` literal.
4. **Ordering and pre-count.** Single-item GETs where possible. Collection goldens take the pre-count with `clientRepository.count()` **before seeding**, and it must equal 0. The endpoint is never called with zero rows: `allClients` does `PageRequest.of(0, count.intValue(), …)` (`ClientController.java:328-329`), which throws at size 0 (CR2-L-5). After seeding, the rows are exactly the seeded ones. `allClients` sorts by `name` (`:329`), so the seeded names are chosen with a fixed order.
5. **Format choice.** A `@MockitoBean ApiTimestampFormatResolver` is set per case (LEGACY / ISO8601_UTC).
6. **Error goldens** name, for each case:
   - the trigger (verb, URL, body);
   - the expected handler, asserted via `MvcResult.getResolvedException()` class, or "none" for `sendError`;
   - normalization: `instance` is deterministic in MockMvc; a `timestamp` key, where present, is replaced by `"<ts>"` and the replacement is documented in the golden header.
7. **Workflow.** Golden files live in `src/test/resources/golden/sbdev3172/`. Record with `-Dgolden.record=true`; otherwise compare exactly. A changed golden needs a `golden:` commit message and a §15 entry.

**Classes and files**

| Class (lane) | Renders | Golden files |
|---|---|---|
| `WireContractMvcGoldenTest` (surefire, `BaseControllerIntegrationTest` context) | (a) **actual winning converter**: from `RequestMappingHandlerAdapter.getMessageConverters()`, the first that `canWrite(Fixture, APPLICATION_JSON)`. Fixture fields: `Date`, `Instant`, `OffsetDateTime`, `LocalDate`, `LocalDateTime`, `BigDecimal("1.10E+3")`, a null field, a `ProblemDetail` with `setProperty("retryable", true)` (mixin flattening, AR-H1). (b) `GET /v3/client/allClients` (`ClientController.java:326`; the handler is asserted as `ClientController`, AR-L5/CR-M1). (c) a browser-style `Accept: text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8`, recording content-type and body (AR-L6). **r3:** `allClients` declares `produces = "application/json"` (`ClientController.java:326`), which forces JSON. Case (c) therefore uses a `/v3` MVC GET whose mapping has **no** `produces`, chosen at implementation; the test asserts that the handler's `produces()` is empty. **Decided in advance (CR2-L-4): any P1 diff in (c) is a defect, fixed in `Jackson2JsonConverterPin`, and is NOT a §15.2 register entry.** The Architect's r2 run showed the converter order unchanged after the pin. Each case in LEGACY and ISO | `mvc-fixture-{legacy,iso}.json`, `mvc-allclients-{legacy,iso}.json`, `mvc-allclients-browser-accept.txt` |
| `WireContractSdrGoldenTest` (surefire) | (a) **SDR-mapper fixture** (CR-M2): the same fixture written through SDR's mapper bean (`RepositoryRestMvcConfiguration.objectMapper()`), in both formats, plus a LEGACY and ISO **read** round-trip for every `LegacyTimestampDeserializer.all()` type. (b) SDR item GET (HAL) `/v3/boxtype/9172001`, `/v3/client/9172002`. (c) **masking** (AR-H2): SDR GET of seeded `los_sysprop` `OMS_API_USER` (value `golden-secret`) via the item and `search/findByGroupname?groupName=<seeded group>` (`SyspropRepository.java:22-23`; CR2-L-1). The body must show `SyspropSecrets.MASK` | `sdr-fixture-{legacy,iso}.json`, `sdr-read-roundtrip.json`, `sdr-boxtype-*.json`, `sdr-client-*.json`, `sdr-sysprop-masked-*.json` |
| `WireContractSdrBareBuilderGoldenTest` (surefire, unit) | **config-independence** (AR-M1/CR-M-A): the SDR fixture through a mapper built from a bare `Jackson2ObjectMapperBuilder` + `jsonCustomizer` only, with no `spring.jackson.*`. **At P0-A** the diff against `sdr-fixture-*` documents what the `@Primary` copy (`NON_NULL`, `WmsTimestampFormatModule`), SDR's own `INDENT_OUTPUT` and the captured properties contribute together (r3.2, P0-A review R2-L1). ~~From P0-H on the bare result must be byte-equal to `sdr-fixture-*`, and the `-bare` files are deleted in P0-H~~ **r3.2 (P0-A review M1):** the `-bare` goldens are **kept permanently**: they are the only killer of AC-0.5 (ii)/(iii-a..c), because SDR's mapper is a copy of the `@Primary` mapper, which already carries those serializers (§3.7 step 5). P0-H re-records them (a `golden:` commit) once the moved values make them closer to `sdr-fixture-*` | `sdr-fixture-{legacy,iso}-bare.json` (permanent) |
| `SyspropLegacyTimestampRoundTripIntegrationTest` (failsafe, extended) | SDR PUT echo of a LEGACY timestamp (SBDEV-2578) | `sdr-sysprop-put-echo-legacy.json` |
| `WireContractErrorBodyGoldenTest` (surefire) | `RestExceptionHandler` 422 business, 422 typed (`RequestRefusedException.TYPE`), 404, 409 optimistic-lock; `MobileEndpointExceptionHandler` 409/400 with `retryable`; `RestEndpointFallbackExceptionHandler` 400; `AuthzDenialWriter` 403; framework 405 and 400 type-mismatch on a `/v3` MVC route, recorded **as rendered** (status + body, expected empty, CR-M7) | `error-*.json` |
| `SdrExportedSurfaceCountContextTest` (surefire) | exported resource and search counts as **literals**, measured on 3.5 when written (CR-M4 for AC-1.9) | — |

**Blind spots.** These goldens pin the listed shapes only. An SDR entity or MVC DTO outside the set can still drift; P4/P12 on DEV is the second instrument. The bare-builder golden does not know deployed `/config/` values; §5.1 #3 does.

### 3.5 P0-E — Jackson-2 converter pins for MVC and RestClient, both lines (AR-H1, CR-H1, CR-H2)

New `config/Jackson2JsonConverterPin` with one static `pin(List<HttpMessageConverter<?>> list)`. It finds the **first converter that `canWrite(Map.class, APPLICATION_JSON)`** (the converter that wins today). If that winner is not a `MappingJackson2HttpMessageConverter`, it replaces it **at the same index** with `new MappingJackson2HttpMessageConverter()`.
- **Gate correction (2026-11-26, `.omc/research/SBDEV-3172-gate-p0e.md`).** The r3 wording ("not a Jackson-2 converter and precedes every `MappingJackson2HttpMessageConverter`") is wrong. Index 0 of the 3.5 MVC list is Spring Data's `ProjectingJackson2HttpMessageConverter`, a Jackson-2 subclass that cannot write `Map`. Under the old wording a foreign JSON writer behind it would never be replaced. The 3.5 winner is at **index 7**, not 6. On 3.5 the ProblemDetail mixin applied is `ProblemDetailJacksonXmlMixin` (Jackson's XML module is on the classpath), not `ProblemDetailJacksonMixin`. AC-0.8 asserts the behaviour (`retryable` flattened), not the mixin class.
- It never names a Jackson-3 class, so it compiles on 3.5.
- On 3.5 it is a no-op: the winner is already Jackson 2.
- On 7.x it reproduces 3.5's mapper construction (`Jackson2ObjectMapperBuilder.json()`, javap).
- It touches JSON only. XML/YAML/CBOR order is covered by the browser-Accept golden (AR-L6).

**Two overloads (r3, AR2-N-L1).**
- `pin(list)` replaces with `new MappingJackson2HttpMessageConverter()`. Used by the RestClients, because 3.5's client default has no context either.
- `pin(list, ApplicationContext ctx)` replaces with `new MappingJackson2HttpMessageConverter(Jackson2ObjectMapperBuilder.json().applicationContext(ctx).build())`. This matches 6.2.19's `WebMvcConfigurationSupport.addDefaultHttpMessageConverters` (javap offsets 237–258 per AR2), which installs a `SpringHandlerInstantiator`, so a future `@JsonSerialize(using=X)` with injected dependencies behaves the same on both lines. Used by MVC.

**MVC.** The first statement of `WebConfigurer.extendMessageConverters` (`:119`) calls `Jackson2JsonConverterPin.pin(converters, applicationContext)`. `WebConfigurer` gets the context by constructor injection. The existing loop then finds and mutates that converter exactly as on 3.5.
- `configureMessageConverters(ServerBuilder)` was considered and **not used**: that API does not exist on 6.2, so it cannot ship in P0.
- `extendMessageConverters` is deprecated on 7.0.11 (javap) but present. Phase 2 moves to `ServerBuilder.withJsonConverter` (`HttpMessageConverters$Builder.withJsonConverter`, javap).

**RestClient.** Each of the four builders (M9b) gets `.messageConverters(net.aim_ai.wms.config.Jackson2JsonConverterPin::pin)`. `RestClient.Builder.messageConverters(Consumer<List>)` is present in 6.2.19 and 7.0.11 (deprecated on 7, javap).
- In `SecurityConfiguration` the call goes on the builder chains of `restClient()` and `fallbackRestClient()` with a **fully-qualified name and no new import**. Every registered line pin (max `:178`, `SecurityConfigurationLinePinContractTest:84-96`) therefore stays put. TLS settings are untouched (owner decision 6).
- The default-built converter is deliberate (reject part of CR-H2's fix). On 3.5 the clients used Framework's default converter, not the `@Primary` mapper, so parity means a default-built one.

### 3.6 P0-F — `adjust-dates-to-context-time-zone`: delete the key; pin the behaviour on the real writers

**Fact (jar-verified, confirmed by AR §7).** The feature defaults to `true` on both lines:
- Jackson 2.21.9 `DeserializationFeature`: `bipush 29; iconst_1`.
- Jackson 3.1.8 `DateTimeFeature`: `iconst_0; iconst_1`.

So deleting the key from both repo files is valid on both lines, and so is deleting it from `/config/` (§5.1 #3).

**r2 changes**
- The `spring.jackson2.*` twins are **dropped** (AR-M3/CR-L4). Nothing consumes them on either line: the MVC writer is Framework-built, SDR is Jackson 3 on 4.x, there are no `Jackson2ObjectMapperBuilder` injection points (git grep), and deployed stacks do not read the jar's file.
- AC-0.6 now targets the real writers (§7.1).

### 3.7 Phase 1 — SDR Jackson-3 port, configured entirely in code

1. **New package `util/json/jackson3/`** with `UtcDateSerializer3`, `UtcLocalDateTimeSerializer3`, `UtcInstantSerializer3`, `UtcOffsetDateTimeSerializer3`, `LegacyTimestampDeserializer3` (+ `all()`), and **`model/SysvalueMaskingSerializer3`** (AR-H2; **RD-NEW: six classes**). They carry the same logic against `tools.jackson.databind.{ValueSerializer,ValueDeserializer,ser.std.StdSerializer}`.
2. **SDR-scoped, not a global bean (r3, AR2-N-L3).** `RestConfiguration` (already a `RepositoryRestConfigurer`, `RestConfiguration.java:23`) overrides `configureJacksonObjectMapper(tools.jackson.databind.cfg.MapperBuilder<…>)`. That default method exists on SDR 5.1.3's `RepositoryRestConfigurer` (javap, 2026-11-26).
   - **Why not a `JsonMapperBuilderCustomizer` bean (the r2 design):** Boot's `JacksonAutoConfiguration.jsonMapperBuilder` applies every such bean to the **global** Jackson-3 `JsonMapper` too (AR2, javap). That would push WMS serializers onto any other Jackson-3 consumer.
   - **Order:** configurers are applied via `orderedStream()`. Boot's `SpringBootRepositoryRestConfigurer` is order 0, and it is the one that applies `spring.jackson.*` through `StandardJsonMapperBuilderCustomizer`. `RestConfiguration` carries no `@Order`, so it is applied after it and code wins over any `/config/` key. AC-1.3 proves this with a conflicting property.

   The override applies, in order:
   - `builder.configureForJackson2()`. This disables `SORT_PROPERTIES_ALPHABETICALLY` (javap offset 176, AR-L2) and the other Jackson-2-era defaults (16 changes, AR2).
   - then **re-disable** `DateTimeFeature.WRITE_DATES_AS_TIMESTAMPS` and `WRITE_DURATIONS_AS_TIMESTAMPS` (Boot 3.5 `featureDefaults`: `iconst_0` ×2, javap).
   - then **re-enable `MapperFeature.DETECT_PARAMETER_NAMES`** (r3, AR2-N-L2). `configureForJackson2()` disables it, while 3.5's SDR mapper had `ParameterNamesModule` via `Jackson2ObjectMapperBuilder.registerWellKnownModulesIfAvailable`.
   - then **every value §3.12 moved into `jsonCustomizer` in P0-H**, mirrored one-for-one. That covers inclusion, time zone and any other non-default captured key. These are applied **after** `configureForJackson2()`, so none can be overridden by it.
   - then the five date ports, the `LocalDate` `yyyy-MM-dd` serializer (M8b), `WRITE_BIGDECIMAL_AS_PLAIN` and `FAIL_ON_UNKNOWN_PROPERTIES=false`.
   - then **`ProblemDetailJacksonMixin`** on `ProblemDetail` (r3.5, P1 verify L1). `Jackson2ObjectMapperBuilder` added it implicitly on 3.5; Boot 4's Jackson-3 builder does not, and the SDR golden needs it. spring-web 7 uses the same mixin for both Jackson majors.
3. **No properties for Boot 4.**
   - `preferred-json-mapper` is not used at all (inert, AR-H1; crashes 3.5 via `JsonMapper.valueOf` at offset 24 of 3.5.16 `OnPreferredJsonMapperCondition`, AR-H3).
   - `use-jackson2-defaults` is not used; step 2 does its job in code.
4. **Masking on SDR.** `Sysprop.sysvalue` carries **both** `@com.fasterxml…JsonSerialize(using=SysvalueMaskingSerializer.class)` and `@tools.jackson.databind.annotation.JsonSerialize(using=SysvalueMaskingSerializer3.class)`. They are distinct types, so the dual annotation is chosen over a mixin to keep the mask visible at the field (AR §9).
5. **`jsonCustomizer` (Jackson 2) is kept** until Phase 2. On 4.x it is dead for SDR, and AC-0.6 no longer measures it. ~~After P0-H it is the 3.5 single source of the SDR config.~~ **r3.2 (P0-A review M1, 2026-11-27): false.** SDR 4.5.7 `RepositoryRestMvcConfiguration.basicObjectMapper()` (javap) first **copies WebConfigurer's `@Primary` mapper** (`objectMapper.getIfAvailable().copy()`: `WmsTimestampFormatModule`, `JavaTimeModule`, `NON_NULL`, `StdDateFormat`, `WRITE_DATES_AS_TIMESTAMPS=false`), then sets `INDENT_OUTPUT=true` itself, and only then applies Boot's builder with `jsonCustomizer`. So the 3.5 SDR wire has three sources: the `@Primary` copy, SDR's own `INDENT_OUTPUT`, and `jsonCustomizer`. The P1 Jackson-3 override must reproduce **all three** (on 4.x SDR copies a Jackson-3 primary, not ours; whether SDR 5.1.3 still sets `INDENT_OUTPUT` is UNVERIFIED, check by javap in P1), and AC-1.3b's mirror list includes the `@Primary` contributions. The `LocalDate` `yyyy-MM-dd` output on 3.5 SDR is a coincidence of `JavaTimeModule`'s ISO default plus the copy's `WRITE_DATES_AS_TIMESTAMPS=false`, not a duplicate registration (review L6). The P1 override mirrors these, and `JacksonConfigMirrorUnitTest` (AC-1.3b) fails if the two lists of applied settings diverge.

### 3.8 Phase 1 — The bump PR

- **pom:** parent 4.1.3.
  - Remove the tomcat, netty, httpclient5 and httpcore5 overrides.
  - `jackson-2-bom.version` 2.21.9. Keep `postgresql.version` 42.7.15.
  - springdoc 3.2.0. `jakarta-ws-rs.version` 3.1.0 (commented). Drop the json-smart version.
  - Testcontainers renames (unless P0-G landed).
  - B11 dependencies. **No** `spring-boot-flyway`.
- **Moves:** M2–M7, T1–T5, T8–T10. M19 generic. Comments M16, M21, M25 (the `FunctionGuardInterceptor.java:77` citation refreshed to spring-webmvc 7.0.11 `AbstractHandlerMapping.initApplicationContext`).
- **Properties:** delete `management.tracing.enabled` (P4r). Nothing is added.
- **Code:** §3.7, and §3.13 (the leftover-key tolerance, r3.4).
- **Tests:**
  - T11 real fix (§3.9).
  - T5 asserts names.
  - `DependencyCveFloorTest`: drop spring-retry, add `tools.jackson` databind/core `"3.1"→"3.1.7"`, drop the 3.5-line entries. The P0-C literal table then lists 4.x only.
  - The exclusion name sets keep both halves.
  - The §7.1 Phase-1 ACs.

### 3.9 T11 — real fix for `PagedNativeQuerySortAliasUnitTest` (replaces the reflection shim)

Jar-verified on spring-data-jpa 4.1.3:
- `DeclaredQuery.nativeQuery(String)`, `QueryEnhancerSelector.DEFAULT_SELECTOR.select(DeclaredQuery)` and `QueryEnhancerFactory.create(QueryProvider)` are public.
- `DefaultQueryEnhancer.rewrite` reads only `getQueryString()`/`getSort()` and calls `QueryUtils.applySorting(String, Sort, String)` with its own `detectAlias()`.

```java
DeclaredQuery q = DeclaredQuery.nativeQuery(sql);
QueryEnhancer enhancer = QueryEnhancerSelector.DEFAULT_SELECTOR.select(q).create(q);
return enhancer.rewrite(new QueryRewriteInformation() {
    public Sort getSort() { return sort; }
    public ReturnedType getReturnedType() { return null; } // not read by DefaultQueryEnhancer (javap)
});
```

- Add `assertThat(enhancer.getClass().getSimpleName()).isEqualTo("DefaultQueryEnhancer")` next to the existing JSqlParser-absence check, so two instruments pin the same fact.
- Rewrite the "`DeclaredQuery` is package-private" javadoc.
- No reflection may remain: `git grep -n setAccessible -- '*PagedNativeQuerySortAliasUnitTest*'` = 0.

### 3.10 P0-G (optional)
`testcontainers.version` 2.0.5 + renames on 3.5.16 (UNVERIFIED, analysis §11 #8). If it is not green alone, fold it into P1. Not a blocker.

### 3.11 Phase 1 — Jackson-boundary ArchTest rail (AR-H2, AR steelman)

New `Jackson2OnlyDatabindAnnotationArchTest`. Every annotation whose type name starts with `com.fasterxml.jackson.databind.annotation.` must have a twin with the same simple name under `tools.jackson.databind.annotation.` on the same element. Scope: classes, fields and methods in `net.aim_ai.wms.model..`, `net.aim_ai.wms.landlord.model..` and `net.aim_ai.wms.repo..` (SDR domain types and projections).
- Matching is **by type name**, so the rule compiles anywhere.
- Non-vacuity guard on the **scanned** set (> 100 classes).
- Positive control: a test-only fixture class with only the Jackson-2 annotation must be reported.
- Blind spot: mixins and modules registered programmatically. `jackson-annotations` (`com.fasterxml.jackson.annotation.*`) is shared by Jackson 3 and is out of scope.

### 3.12 Jackson config-truth rule (r3; CR2-N-3, AR2-N-M1, AR2-N-M2), one rule set

**Why.** Deployed stacks read `/config/` only (`RequestHeaderSizeFloor.java:20`), so today's SDR wire on each stack is shaped by values the repo cannot see. Meanwhile the goldens are recorded under the test profile, and Phase 1 code overrides properties. Three sources of truth can disagree, and Phase 1 then cannot satisfy AC-1.2 and AC-1.3 at once. This rule collapses them into one: **code**.

**Steps**
1. **Capture (prerequisite of P0-A, §5.1 #3).** Devops pastes `key=value` for every non-secret `spring.jackson.*` key (plus the other prefixes in §5.1 #3) from **DEV, UAT and PRD** `/config/`.
2. **Stack agreement check: ⚠ STOP POINT D-1.** One image serves all three stacks. If any `spring.jackson.*` key or value differs between stacks:
   - the plan **stops**, and Nam decides which stack's behaviour the image reproduces;
   - the decision and the affected stacks' resulting wire change are recorded in the §15.2 register before P0-A records anything.
   - If all agree, that common set is "production truth".
3. **Align the test profile (in P0-A, before recording).** `src/test/resources/application.properties` gets exactly the production `spring.jackson.*` set. Keys production lacks are deleted; values production has are written. **Then, before any golden is recorded (r3.1, S-4), the full suite runs (`mvn clean verify -Pci`) on the aligned profile and is compared with the §5.1 #9a baseline.** Any new red means the old test profile was masking a production difference. It goes to Nam as part of **D-1**, with the failing tests and the key responsible. It is **not** "fixed" by editing tests or reverting the alignment. Recording waits for that answer (AC-0.12). The goldens then record production truth on 3.5. This names the oracle: **`sdr-fixture-{legacy,iso}.json` and `sdr-*.json` are the deployed-truth goldens**, and AC-1.3 uses them. There is no separate deployed-truth file.
4. **Per-key rule** for each captured key K with value V, judged against 3.5's *effective* default for the mapper K feeds. That default is Jackson's own default, adjusted by Boot 3.5 `featureDefaults` (`WRITE_DATES_AS_TIMESTAMPS`/`WRITE_DURATIONS_AS_TIMESTAMPS` = false, javap) and by `jsonCustomizer`:

   | Case | Action | When | Proof |
   |---|---|---|---|
   | V == effective 3.5 default (incl. `adjust-dates-to-context-time-zone=true`, §3.6) | delete K from `/config/` | Phase 0, any time | goldens unchanged (the key was a no-op) |
   | V ≠ default | **P0-H** writes the value into `jsonCustomizer` (Jackson 2 builder, 3.5), and deletes K from `src/main` and `src/test` property files. Devops then deletes K from each stack's `/config/` **once that stack runs an image containing P0-H** | Phase 0 | goldens unchanged + `WireContractSdrBareBuilderGoldenTest` · `sdrShapedEqualsFull` (AC-0.11, redefined r3.2) |
   | any K | **never** deleted at Phase 1 deploy time, and Phase 1 adds no key | — | P13 rehearses rollback with `/config/` untouched |

   A stack must hold **no** `spring.jackson.*` key before it receives a Phase 1 image. For this plan that means DEV; UAT and PRD are recorded for devops. A Jackson-3 enum move (e.g. `serialization.write-dates-as-timestamps` → `DateTimeFeature`) would otherwise fail binding (AR2-N-M2). **r3.4 (Nam, 2026-11-29): relaxed to "no key whose value differs from the code".** The three captured key/value pairs are tolerated on 4.x: `adjust-dates-to-context-time-zone=true` is hidden by §3.13, and `default-property-inclusion=NON_NULL` / `time-zone=UTC` bind with the values the code already sets. Any **other** `spring.jackson*` key, or any of the three with a different value, still blocks the stack's Phase 1 image. Devops still delete all three; the deadline is no longer tied to the Boot 4 deploy.
5. **Keys `configureForJackson2()` would override.** None can be lost. On 4.x every surviving value lives in code and is applied **after** `configureForJackson2()` in the SDR override (§3.7 step 2). On 3.5, `jsonCustomizer` runs after Boot's standard customizer. ~~Because `/config/` is empty of `spring.jackson.*` by Phase 1, there is nothing left for `configureForJackson2()` to silently override.~~ **r3.4:** `/config/` may still hold the two tolerated keys at Phase 1 (step 4). Their values equal the code, and the code is applied after both Boot's property customizer and `configureForJackson2()`, so nothing is silently overridden either way.
6. **Startup guard (P0-H, both lines).** New `JacksonConfigKeyGuard`, an `ApplicationListener<ApplicationReadyEvent>` using only Spring core `ConfigurableEnvironment` APIs. It walks the `EnumerablePropertySource`s and logs one **WARN** per `spring.jackson.` or `spring.jackson2.` key, naming the property source (expected: none after P0-H). It is a WARN, not a failure, because failing startup on 3.5 would turn a cosmetic leftover into an outage. The P1 DEV boot log is checked for it (§7.6). **r3.4:** on 4.x the guard cannot see `adjust-dates-to-context-time-zone` once §3.13 hides it; §3.13 logs its own WARN for that key, so the leftover stays visible.

### 3.13 Phase 1 — Boot 4 tolerates the leftover `adjust-dates-to-context-time-zone` key (r3.4, Nam 2026-11-29)

**Why.** All three stacks' `/config/application-v2.properties` hold `spring.jackson.deserialization.adjust-dates-to-context-time-zone=true` (§5.1 #3). Jackson 3 moved the feature from `DeserializationFeature` to `DateTimeFeature` (§3.6), so Boot 4 cannot bind the key into `JacksonProperties.deserialization` (a `Map<tools.jackson.databind.DeserializationFeature, Boolean>`) and startup fails with `Failed to bind … No enum constant tools.jackson.databind.DeserializationFeature.adjust-dates-to-context-time-zone`. **Executed, not inferred** (r3.4 review, 2026-11-29): Boot 4.1.3's own `Binder` over `JacksonProperties` with the three captured keys, on the 4.1.3 / Jackson 3.1.8 jars. The same probe shows `default-property-inclusion=NON_NULL` and `time-zone=UTC` bind, and that Jackson auto-config is not excluded by `StartApplication`, so the failing bind really runs at startup. Boot 4's replacement key is `spring.jackson.datatype.datetime.*` (`Map<DateTimeFeature, Boolean>`). Devops promote UAT and PRD on their own schedule, so a cleanup missed on one stack would become an outage the moment a Boot 4 image reaches it. This section makes that one leftover harmless, so the `/config/` cleanup is no longer a hard deploy blocker. The cleanup itself stays on devops' list (§5.1 #3).

**Scope: this one key only.** The other two captured keys do not fail binding on 4.x: `default-property-inclusion` binds to `JsonInclude.Include` (the annotations package is unchanged in Jackson 3) and `time-zone` to a `TimeZone`. Their values equal the code, and the SDR override applies after Boot's property customizer, so code wins (§3.7 step 2, AC-1.3). They stay visible through the `JacksonConfigKeyGuard` WARN. A blanket filter on every `spring.jackson*` key was rejected: it would make that config silently do nothing forever.

**Design** (r3.4 review fixes M1, M2, L1, L2, L6, n1–n3, and re-review N1–N4 + nits, folded in)
1. **New `config/LegacyJacksonKeyEnvironmentPostProcessor`**, implementing `org.springframework.boot.EnvironmentPostProcessor` (Boot 4's interface, javap; the old `org.springframework.boot.env.EnvironmentPostProcessor` is `@Deprecated(forRemoval = true)`) and registered under that key in `META-INF/spring.factories`. **Order: `ConfigDataEnvironmentPostProcessor.ORDER + 1`**, so `/config/` is already loaded, and still before any `@ConfigurationProperties` binding. It takes a `DeferredLogFactory` constructor argument; Boot replays deferred logs on both `ApplicationPreparedEvent` and `ApplicationFailedEvent`, so the WARN prints even if startup later fails.
2. **Finding the holders.** Iterate `ConfigurationPropertySources.get(env)` and, for each, take `getUnderlyingSource()`. **Skip Boot's attached source** (`ConfigurationPropertySources.isAttachedConfigurationPropertySource(ps)`, named `configurationProperties`, non-enumerable, and it reports holding every key because it resolves through all sources) and any `StubPropertySource`. A source holds the key when any of **Boot's normalised property names** from its adapted `ConfigurationPropertySource` (not the raw names; this is also what makes the env-var form visible) has parent `spring.jackson.deserialization` and a **last element** that, lower-cased with every non-alphanumeric stripped, equals `adjustdatestocontexttimezone` (r3.4 re-review N2/N4: `JacksonConfigKeyGuard.isJacksonKey`'s normaliser misses `UPPER_SNAKE` and the bracket forms, so it is **not** reused). That covers dashed, camelCase, `UPPER_SNAKE`, `lower_snake` and the bracket forms `deserialization[adjust-dates-to-context-time-zone]` / `[ADJUST_DATES_TO_CONTEXT_TIME_ZONE]`, all of which fail binding.
3. **Value exactly `true`** (raw value, trimmed, case-insensitive; `on`/`yes`/`1` and any unresolved `${…}` placeholder are **not** `true` and fall to step 4, fail-closed): replace the holder via `MutablePropertySources.replace(name, wrapper)` with a wrapper of the **same name** that hides **every raw name** in that source that matched (a source may hold two spellings): a raw name is hidden when `ConfigurationPropertyName.adapt(raw, '.')` passes the step-2 test. The wrapper is an `EnumerablePropertySource` that also implements `OriginLookup<String>` **and `org.springframework.boot.env.PropertySourceInfo`** (on Boot 4.1.3 `OriginLookup` has only `getOrigin`; `isImmutable()` and `getPrefix()` moved to `PropertySourceInfo`, javap, gate finding 2026-11-29): it delegates `getOrigin` when the wrapped source is an `OriginLookup` (else null), and `isImmutable()` / `getPrefix()` when it is a `PropertySourceInfo` (else false / null), and computes its filtered name array once, so other `/config/` keys keep their file-and-line origin in bind errors. It then logs one WARN naming the key and the **actual source name** (not a hard-coded "/config/"), and saying to remove it from that source. Nothing is lost: `true` is Jackson 3's `DateTimeFeature` default (§3.6, jar-verified `iconst_1`).
4. **Any other value:** throw `IllegalStateException` naming the key and the source, with the remediation text "delete it, or move the value to code (SBDEV-3172 §3.12)". A `false` cannot be dropped silently, because it would change how dates are read.
5. **A holder it cannot wrap faithfully:** `SystemEnvironmentPropertySource` (a plain wrapper would lose its env-var mapper) and `CommandLinePropertySource` (it would lose `nonOptionArgs`; the Dockerfile `ENTRYPOINT` passes no arguments, so this is theoretical). Startup stops with the same `IllegalStateException`. Fail closed, never half-hide. Everything else that is an `EnumerablePropertySource` (config-data `OriginTrackedMapPropertySource`, `systemProperties` map source, …) is wrapped; a non-enumerable holder other than the skipped ones also refuses.
6. **The repo rule is unchanged.** `noRepoPropertyCarriesTheKey` (AC-0.6) still forbids the key in any `src/**/application*` file. The tolerance exists for deployed `/config/` only, and AC-1.19's fixture is generated at runtime, never a file under `src/` (r3.4 review M4).
7. **Removal.** Gated by §5.1 #12: once all three stacks' re-captured `/config/` show zero `spring.jackson*` keys, the class, its registration and AC-1.19 are deleted as a one-commit follow-up on SBDEV-3172 (no new ticket), and `archive-plan` does not archive this plan before that.

**Global mapper (r3.4 review open question 1, closed by re-review N3):** with the two tolerated keys left in place, Boot 4's **global** Jackson-3 `JsonMapper` gets `NON_NULL` + UTC, and on a cleaned stack it does not. Nothing writes the wire through it: MVC and RestClients are pinned to Jackson 2, SDR is overridden in code, and Boot 4.1.3's actuator metadata defaults `management.endpoints.jackson.isolated-json-mapper` to `true`. If a later change makes anything consume the global mapper, the two keys become a blocker again for that stack.

**Declined (r3.4 review open question 2):** a generic fail-fast for every other `serialization`/`deserialization` map key that no longer exists in Jackson 3. Boot's own `Failed to bind … No enum constant …` already names the key, and the P0-H guard WARN lists any such key on the 3.5 image before Phase 1 arrives.

**Why not `spring-boot-properties-migrator`.** It acts only on metadata entries, and Boot 4.1.3's `spring-configuration-metadata.json` (in `spring-boot-jackson-4.1.3.jar`) has no entry or `deprecation.replacement` for this map key: only `spring.jackson.deserialization` (the map) and `spring.jackson.datatype.datetime` exist. The migrator has nothing to act on, so no P1 experiment is needed (r3.4 review L3).

---

### 3.14 Phase 1 — Refuse to start unless `rest.security.enabled=true` (r3.5, Nam 2026-11-29)
**Why.** What a non-`true` value does depends on which auto-configs happen to be present, not on code (r3.5 re-review M1):
- **3.5 production shape (measured 2026-11-29 on a develop 650b8679 worktree with `rest.security.enabled=false`: `jwtSecurityFilterChain` → `UnsatisfiedDependencyException`, root cause `NoSuchBeanDefinitionException` for `HttpSecurity`):** the only `@EnableWebSecurity` in `src/main` is on `SecurityConfiguration` (conditional on the key), and `StartApplication` excludes `SecurityAutoConfiguration`, so no `HttpSecurity` bean exists; Boot's `jwtSecurityFilterChain(HttpSecurity)` cannot be built and startup fails. Fail-closed, but by accident.
- **4.1.3 production shape (measured, P1 fix batch 1):** startup fails in `ManagementWebSecurityAutoConfiguration` for want of `HttpSecurity`.
- **4.1.3 integration profile:** no chain at all (AC-0.2(a)).
- Deployed stacks read `/config/`, not the jar's `application.properties:175`, so the value comes from a hand-maintained file.

The guard makes the outcome deterministic, names the fix, and stops depending on the auto-config set (P1 reviews: security M-1, code M1). It is hardening, not the closing of a live fail-open.

**Design.**
1. A custom `Condition` active when the value, read through the `Environment` (so env-var and relaxed spellings resolve exactly as they do for the chain), is not `true` ignoring case: the exact complement of `SecurityConfiguration`'s `@ConditionalOnProperty(havingValue = "true")`. Missing, `false`, `ture`, `yes`, `1` all activate it. **Not** `@ConditionalOnBooleanProperty(havingValue=false, matchIfMissing=true)`: on 4.1.3 that matches only `"false"` (`OnPropertyCondition$Spec.isMatch`, `equalsIgnoreCase`), so a misspelt value would get neither guard nor chain (re-review M2). The guard throws `IllegalStateException` naming the key, the cause (Boot 4 has no fallback chain) and the fix (set it `true` in the stack's `/config/` or environment).
2. Opt-out `rest.security.allow-disabled-for-tests=true`, set **only** in the test profiles that run with security off (`application-integration.properties`, `application-postgres-integration.properties`). When honoured, the guard logs a WARN naming the property's `Origin`, so a stack that sets it is visible. A rail test pins its absence from `src/main/resources` in every relaxed spelling (dashed, camelCase, no-separator, underscore, YAML-nested) and from the repo's `Dockerfile*`, `scripts/` and `components/` (re-review L2).
3. The `SecurityConfiguration.java:109-112` comment states what is proven and names the guard; line count kept (line pins).

**Declined:** a deny-all fallback chain; it hides the misconfiguration behind 401s instead of a failed deploy. **Deploy consequence:** a stack whose `/config/` lacks `rest.security.enabled=true` fails its P1 deploy at startup with the guard's message. Per the measurement above, every stack running a 3.5 image today must already resolve `true` (else it would not start), so this is expected to be a no-op; the §5.1 #3 capture confirms it. AC-1.20.

## 4. File Change Summary

| File | Change | Phase |
|---|---|---|
| `pom.xml` (`-Duser.timezone=UTC` in surefire/failsafe argLine **and PIT `jvmArgs`**); `src/test/resources/application.properties` (`spring.jackson.*` aligned with the production capture, §3.12 step 3) | Modify | P0-A |
| `golden/sbdev3172/*`, `WireContract{Mvc,Sdr,SdrBareBuilder,ErrorBody}GoldenTest.java`, `GoldenJson.java`, `SdrExportedSurfaceCountContextTest.java` | Add | P0-A |
| `integration/controller/SyspropLegacyTimestampRoundTripIntegrationTest.java` | Modify | P0-A |
| `StartApplication.java`; `application-{integration,postgres-integration}.properties`; `StartApplicationAutoConfigurationExclusionUnitTest.java`; `security/SecurityChainSetContextTest.java` | Modify / Add | P0-B |
| `DependencyCveFloorTest.java`; `pom.xml` (Cloud BOM); `UserController.java` | Modify | P0-C |
| `exceptions/ProblemDetailTypeDefaultAdvice.java` + unit test | Add | P0-D |
| `config/Jackson2JsonConverterPin.java` + `unit/config/Jackson2JsonConverterPinUnitTest.java`; `WebConfigurer.java` (1 call); `SecurityConfiguration.java` (2 builder calls, no import); `HttpRestService.java`, `KeycloakPasswordVerifier.java` (1 call each); `unit/config/MvcJsonConverterIdentityContextTest.java`; `unit/config/SharedRestClientJsonReadTest.java`; `unit/controller/TokenControllerRealRestClientTest.java`; `unit/service/PlatformVersionCacheServiceRealRestClientTest.java` | Add / Modify | P0-E |
| `src/{main,test}/resources/application.properties` (delete adjust-dates); `unit/config/JacksonContextTimeZoneDefaultContextTest.java` | Modify / Add | P0-F |
| `WebConfigurer.java` (`jsonCustomizer` carries the one non-default captured value, `NON_NULL`; r3.3); `src/{main,test}/resources/application.properties` (delete all `spring.jackson.*`); `util/json/WmsSdrJacksonSettings.java` (the shared **scalar** value list, AC-1.3b); tests `WebConfigurerJsonCustomizerUnitTest`, `common/RepoConfigKeyScan` + `RepoConfigKeyScanUnitTest`, `unit/config/JacksonConfigKeyAbsenceContextTest`, AC-0.11 in `WireContractSdrBareBuilderGoldenTest`; `golden/sbdev3172/sdr-fixture-*-bare.json` (**re-record** in a `golden:` commit, never delete: r3.2, P0-A review M1/R2-L1). (The `JacksonConfigKeyGuard` + its unit test shipped separately in #700.) | Modify / Add | P0-H |
| `.claude/skills/wms-dev-probe/scripts/{env.sh,api.sh,q.sh}`, new `form-from-cred.sh`, `SKILL.md` (kit extensions **K1, K2, K3, K4, K6, K7**; K5 dropped) | Modify / Add (monorepo tooling, not `wms2-api`) | before the P1 probe run |
| `pom.xml` (parent, overrides, deps) | Modify | P1 |
| M2–M7, M19 main; T1–T5, T8–T11, T15 tests | Modify | P1 |
| `RestConfiguration.java` (+`configureJacksonObjectMapper` SDR override); `util/json/jackson3/*` (5); `model/SysvalueMaskingSerializer3.java`; `model/Sysprop.java` (2nd annotation) | Add / Modify | P1 |
| `config/LegacyJacksonKeyEnvironmentPostProcessor.java`; `META-INF/spring.factories` (its registration); `unit/config/LegacyJacksonKeyEnvironmentPostProcessorUnitTest.java`; `unit/config/LegacyJacksonKeyBootContextTest.java` (§3.13, AC-1.19; r3.4) | Add | P1 |
| `SecurityEnabledStartupGuard.java` (name per implementation); its context tests; a rail for the opt-out key; `rest.security.allow-disabled-for-tests=true` in the two security-off test profiles; `SecurityConfiguration.java:109-112` comment (§3.14, AC-1.20; r3.5) | Add / Modify | P1 |
| `config/JacksonConfigKeyGuard.java`: WARN text and Javadoc drop "before a Spring Boot 4 image" → "…remove it from external config; move any non-default value into code (SBDEV-3172 §3.12)"; any test pinning the exact text moves with it (r3.4 review L5) | Modify | P1 |
| `unit/config/{UpwardOverridePinsUnitTest,FlywayAutoConfigAbsentUnitTest,TracingAutoConfigAbsentUnitTest,JaxRsApiPinUnitTest,JwtTypeHeaderDecoderUnitTest,Jackson2OnlyDatabindAnnotationArchTest}.java`; `unit/service/KeycloakAdminClientRuntimeSmokeTest.java`; `integration/landlord/TenantRoutingTwoTenantIT.java` | Add | P1 |
| `integration/StartupFlywayMigratorIntegrationTest.java` | Modify | P1 |
| `RestConfiguration.java`, `SecurityConfiguration.java` (the M16 comment at `:109` sits **above** the registered pins `:131-178`, so it is reworded in place with an unchanged line count), `FunctionGuardInterceptor.java` | Modify (comments) | P1 |

---

## 5. Phased Implementation Plan

### 5.1 Prerequisites

| # | Prerequisite | Required value / action | Owner | Verification |
|---|---|---|---|---|
| 1 | **Database state** | No schema change. Flyway history must validate on 12, and 11 must re-read 12-written history on rollback | Implementer | DEV today: 56 rows, 0 failed. AC-1.5 + P7 + P13 |
| 2 | **Sysprops** | None added. LEGACY probing on DEV would mean a tenant-wide flip (§7.3 P4-L, opt-in) | Nam (opt-in) | — |
| 3 | **Deployed `/config/`, DEV + UAT + PRD — a prerequisite of P0-A** (r3; AR-T-A, AR-H3, CR-M-A, CR2-N-3, AR2-N-M1/M2) | Devops pastes, per stack, **key=value for every non-secret** key under `spring.jackson.*`, `spring.jackson2.*`, `spring.mvc.*`, `server.servlet.*`, `spring.mvc.servlet.path`, `management.tracing.*`, `rest.security.enabled`, `management.server.port`, `management.endpoints.web.exposure.include` (r3.5, P1 security L-2), `spring.jpa.*` (r3.5, P1 re-review CS n-5: the naming rail grades the jar's JPA properties only, so a `/config/`-supplied `spring.jpa.hibernate.naming.*` would be invisible to it), `spring.autoconfigure.exclude`, `spring.profiles.active`. Secret keys: names only. Then apply the **§3.12 rule**: stack agreement (else **STOP → D-1**); test profile aligned in P0-A; default-valued keys deleted in Phase 0 (incl. `adjust-dates-to-context-time-zone`) **or, r3.4, left until devops get to them, tolerated on Boot 4 by §3.13**; non-default keys moved to code by P0-H, then deleted while the stack runs a P0-H image (r3.4: whenever devops get to it, on a 3.5 or a Boot 4 image, but not as a step of the P1 deploy itself); **never** deleted at P1 deploy time; **no key added for Phase 1** (r3.5: except `rest.security.enabled=true` wherever it is not already present, expected nowhere, §3.14) | **devops** + Nam (D-1 if stacks differ) | Capture on the ticket **before P0-A records any golden**. ~~Before the P1 DEV deploy, `/config/` on DEV holds no `spring.jackson*` key, and the P0-H guard WARN is absent from the DEV log.~~ **r3.4:** before the P1 DEV deploy, `/config/` on DEV holds no `spring.jackson*` key other than the three captured pairs at their captured values (§3.12 step 4; the P0-H guard WARN lists exactly what is there). The P1 DEV boot log shows no `Failed to bind`. **r3.5 capture of `rest.security.enabled`: NOT YET RECORDED** for any stack (it was on the r3 list, but only the `spring.jackson*` result was written down). **DEV measured `true` (2026-11-29, `wms-dev-probe`):** with the same valid tenant token, an unknown path returns 404 (authenticated through the app chain) while `GET /landlord/tenants/sbdev3172probe/warehouses/none` returns 401. The landlord chain and `TenantProvisioningController` exist only when the key is `true` (`LandlordAdminSecurityConfiguration.java:59`, `TenantProvisioningController.java:39`); under Boot's single fallback chain a valid token would get 404 there. The same probe works for UAT/PRD, but the probe kit is DEV-only, so devops records those. Devops records DEV/UAT/PRD (value, or env-supplied with the name only) before the P1 DEV deploy. **r3.5:** every stack's `/config/` (or env) holds `rest.security.enabled=true` before its P1 deploy; on Boot 4 anything else stops startup (§3.14). Devops' deletion of the three keys remains open until done, on its own schedule. R1 |
| 4 | **Deploy order** | P-1 spike → #3 capture (+ D-1 if needed) → P0-A → P0-B/C/D/E/F (any order, each re-graded on the current develop) → P0-H (after P0-A) → devops deletes the remaining DEV `/config/` `spring.jackson*` keys (**r3.4: no longer a P1 blocker** for the three captured pairs, §3.13) → P1, which waits for #3 done on DEV, #6 and #10. **Phase 0 rollback** = `git revert` of that PR (each is self-contained and a no-op on the wire, proven by unchanged goldens). Exception: P0-H must not be reverted on a stack whose `/config/` keys were already deleted, unless those keys are restored first (they hold the values P0-H moved into code). **r3.3 (P0-H review L7):** of the three DEV/UAT/PRD `/config/` keys, `adjust-dates-to-context-time-zone=true` and `time-zone=UTC` never depended on P0-H (both are no-ops today: Jackson defaults, and `jsonCustomizer` already sets UTC), so devops may delete them at any time. Only `default-property-inclusion=NON_NULL` waits for a P0-H image, and on 3.5 even that one reaches only Boot's builder consumers (SDR, which also gets NON_NULL from the `@Primary` copy, and Boot's unused XML converter) | Implementer | `git merge-base --is-ancestor` per P0 merge on the P1 base |
| 5 | **Data migration** | N/A. No data or schema change | — | — |
| 6 | **External systems** | Keycloak `kc2.dev.sbo.li`. Decode one DEV access-token **header only** (`typ`, `alg`, `kid`) for wsl, without printing the token. 7.1.3 accepts `typ` = `JWT` or absent (jar-verified), so only a different non-empty `typ` blocks | Implementer | recorded on the ticket |
| 7 | **Access** | No new functions. Probe identities: `panderson` (kit default). The others need kit extensions K1/K4 (#11). **No master-realm or Keycloak-wide admin credential enters the kit** (AR2-N-M3) | Implementer / Nam | `token.sh` per identity |
| 8 | **Monitoring** | Devops lists the Grafana panels and alerts on `hikaricp_*`, `http_server_requests_*`, `jvm_*`. The Hikari 7 / Micrometer 1.17 name diff comes from P8 | devops | panel list before the P1 merge. R5 |
| 9 | **Baselines** | (a) per-lane test counts from the latest green develop `-Pci` run; (b) 24 h of DEV `http_server_requests_seconds_count{status=~"5.."}` and `invalid_token` log count on the 3.5 image (CR-L5) | Implementer | on the ticket |
| 10 | **DEV captures on the 3.5 image** | On the 3.5 image, `api.sh` GET bodies + `ETag` for P4 rows (`boxtype` 52000, a `client` with `modified` > 30 d), P9, P12; plus `/actuator/prometheus` metric **names** (needs K4) | Implementer | files in the scratchpad, non-empty |
| 11 | **`wms-dev-probe` kit extensions** (CR-M5; r3 revised). Editable monorepo tooling. Each change runs `/bin/bash .claude/scripts/portability-check.sh` and gets 1 review lane, and none may put a credential, token or form body in argv | **K1** `WMS_DEV_CRED=<path>`: select an alternate credentials file with the same mode-600/owner checks (second tenant key/tenant/facility/user, or a low-privilege user). **K2** an allow-list entry for the second tenant's DEV DB in `q.sh`, connecting as a **dedicated read-only DB role** (DBA-created, `SELECT` only), not a session `SET` that SQL could undo (AR2-N-L6). ⚠ **K2 widens the kit's DB allow-list, which `SKILL.md` lists as not overridable → requires Nam's approval (D-2).** **K3** `WMS_DEV_NO_TENANT_HEADER=1` in `api.sh`. **K4** a DEV `wms_admin` probe user (Nam supplies it, D-5). **K6** (new, CR2-N-4) `api.sh` reads the body from **stdin** when `$3` is `-`, plus `form-from-cred.sh`, which writes `username=…&password=…` (URL-encoded) to stdout from the credentials file using only bash builtins (`printf`), so the password appears in no process's argv. This is the same guarantee as `token.sh`. Use: `form-from-cred.sh \| WMS_DEV_CONTENT_TYPE=application/x-www-form-urlencoded api.sh POST /token -`. **K7** (r3.1, S-1) `WMS_DEV_NO_REFRESH=1` in `api.sh`: skip the one-shot token refresh and retry after a 401 (`api.sh:41-45`), so a probe that expects 401 sees exit 1 and `HTTP 401`. This is a 2-line guard on the existing `if`. ~~K5 master-realm credential~~ **dropped (AR2-N-M3)**. Any extension not delivered makes its probe row **dev-infeasible** with that reason | Implementer; Nam approves K2 (D-2) and supplies K4's user (D-5) | kit tests + portability check green; each row in §7.3 names its K |
| 12 | **`/config/` re-capture, removal trigger for §3.13** (r3.4, review L7) | Devops pastes, per stack (DEV, UAT, PRD), every `spring.jackson*` key=value in `/config/`, after their cleanup | devops + implementer | Three captures on the ticket showing **zero** `spring.jackson*` keys → delete `LegacyJacksonKeyEnvironmentPostProcessor`, its registration and AC-1.19 (one commit). `archive-plan` must not archive this plan while this row is open |

### 5.2 Phases

| Phase | Goal | Changes | Testing | Risk | Branch | Effort |
|---|---|---|---|---|---|---|
| **P-1** | Know the IT-lane failure classes on 4.1.3 | scratch apply of the trial diff | `mvn clean verify -Pci` | none (no merge) | scratch, never pushed | ~1 d |
| **P0-A** | Record wire truth on 3.5 | §3.4 + argLine | the goldens themselves, plus the mutations in §7.1 | Low (test-only; argLine affects non-UTC dev hosts only) | `chore/SBDEV-3172-p0-golden` | ~1.5 d |
| **P0-B** | Exclusions by name | §3.1 | AC-0.1, AC-0.2 | Med (SBDEV-2801 guard) | `…-p0-autoconfig-exclude` | ~0.5 d |
| **P0-C** | Inert-on-3.5 bundle | §3.3 | AC-0.4, AC-0.7, existing `UserController` tests | Low | `…-p0-inert-bundle` | ~0.5 d |
| **P0-D** | ProblemDetail `type` | §3.2 | AC-0.3, error goldens | Low | `…-p0-problemdetail-type` | ~0.5 d |
| **P0-E** | Jackson-2 converter pins | §3.5 | AC-0.8, AC-0.9, MVC goldens unchanged | Med (touches every JSON path; proven a no-op by unchanged goldens) | `…-p0-jackson2-pin` | ~1 d |
| **P0-F** | Delete the adjust-dates key | §3.6 | AC-0.6 | Low | `…-p0-jackson-keys` | ~0.25 d |
| **P0-H** | Jackson config into code (the key guard shipped separately, #700 `…-p0-jackson-config-in-code`) | §3.12 | AC-0.10, AC-0.11, all goldens unchanged | Low–Med (moves SDR config; goldens prove no-op) | `chore/SBDEV-3172-p0h-jackson-values-in-code` | ~0.5 d |
| **Kit K1–K4, K6, K7** | Make the probe pack runnable | §5.1 #11 | per-script tests + `portability-check.sh`; K6 test: run against a local stub with a sentinel password. A shell `PATH` shim for `curl` records only a **count** of argv elements containing the sentinel, never the argv itself (memory: never print process command lines). The count must be 0. This works on both bash 3.2 and 5 | Low (DEV tooling); K2 needs D-2 | monorepo, `chore/SBDEV-3172-probe-kit` | ~0.5–1 d |
| P0-G (opt.) | Testcontainers 2 | §3.10 | full lane | Low | `…-p0-testcontainers2` | ~0.5 d |
| **P1** | Boot 4.1.3 | §3.7–3.9, 3.11, 3.13, 3.14 | §7.1 P1 ACs, full `-Pci`, DEV probe pack | **High** | `chore/SBDEV-3172-boot4` | ~3–4 d |

Each P0 PR needs: full `mvn clean verify -Pci` green **alone**, mutation evidence in the PR body, and one review lane writing its report to a file. P1 needs 4 review lanes, a `verifier` lane, `git-master` commits, `wms-merge`, then the DEV probe pack.

---

## 6. Backward Compatibility

| Aspect | Before (3.5.16) | After (4.1.3) | Instrument |
|---|---|---|---|
| MVC JSON | Framework default Jackson-2 converter, app-mutated | same construction, pinned by P0-E | `WireContractMvcGoldenTest`, `MvcJsonConverterIdentityContextTest` |
| RestClient reads (`/token`, `/api/public/version`, Keycloak, OMS) | Framework default Jackson-2 converter | same, pinned | AC-0.9, P9, P14 |
| SDR HAL JSON | Jackson 2 + `jsonCustomizer` + `/config/` props | Jackson 3 + the SDR override (`RestConfiguration.configureJacksonObjectMapper`), values in code | SDR goldens, bare-builder golden, P4 |
| Secret masking on SDR | Jackson-2 annotation | dual annotation | masking golden, `SyspropSecretMaskingIntegrationTest`, ArchTest, P12 |
| Error bodies | `type: about:blank` implicit | explicit via advice | error goldens |
| Auth | 6.5 validators | 7.1: `typ` ∈ {JWT, absent} accepted; x5t validator (bites only `cnf` tokens) | AC-1.7, P2/P3 |
| Security auto-config | Boot web security excluded | same (incl. `ServletWebSecurityAutoConfiguration`) | AC-0.2 **r3.5:** on 4.x the two resource-server names in both profiles' `spring.autoconfigure.exclude` have no module on the classpath (AC-0.1 note) |
| DB schema / Flyway | v11-written | 12 reads it; 11 re-reads 12-written on rollback | AC-1.5, P7, P13 |
| Column naming | `CamelCaseToUnderscores…` | `PhysicalNamingStrategySnakeCaseImpl` | AC-1.13 |
| Default converter order (non-JSON) | XML before JSON | unchanged once pinned (AR2 run: order unchanged after the pin; 4.x non-JSON converters are still Jackson-2 Yaml/Xml) | browser-Accept golden (on a route with no `produces`). **Any diff = defect, fixed in the pin** (decided in advance, CR2-L-4) |
| Metric names | Hikari 6 / Micrometer 1.15 | Hikari 7 / Micrometer 1.17 | P8 (R5) |
| Rollback | — | redeploy the previous image; no `/config/` edit | P13 |

**What does NOT change:**
- URLs and verbs; the UI `{errors:[…]}` shape where used; the tenant routing key; the transaction managers; the Flyway migrations.
- The `restClient` TLS bean: `HostnameVerificationPolicy.CLIENT` + `NoopHostnameVerifier` + `disableContentCompression()`.
- Java 21; job cadence.
- Outbox request bodies: they are pre-serialized `String`s from the `@Primary` mapper (`OutboxDispatchService.java:98,123`; `HttpRestService.java:95-121`; AR-L7).

---

## 7. Testing Strategy

### 7.1 Acceptance criteria encoded as JUnit (for `wms-tdd-gate`)

**Mutation rule (CR-M4).** Every new assertion gets a mutation that runs on a **real branch**: the P0 PR's own branch, or, for things inert on 3.5, the **P1 branch, recorded in the P1 PR body**. Never the trial. PIT is used where it reaches; config and property files are mutated by hand. The kill must name the mutant.

**Phase 0**

| AC | Test · method | Assertion | Mutation → expected red (branch) |
|---|---|---|---|
| AC-0.1 | `StartApplicationAutoConfigurationExclusionUnitTest` · `excludesBothFqnSetsByName` | `excludeName()` equals the 15-name literal set (incl. `…web.servlet.ServletWebSecurityAutoConfiguration`). `exclude()` is empty. **`SecurityFilterAutoConfiguration` (both FQNs) is absent** | drop `…flyway.autoconfigure.FlywayAutoConfiguration` → red naming it (P0-B). Add `SecurityFilterAutoConfiguration` → red (P0-B). **r3.5 (P1 D2, owner OK 2026-11-29):** on 4.x three excluded names have no module on the classpath by design: `…flyway.autoconfigure.FlywayAutoConfiguration` (AC-1.6) and `…security.oauth2.server.resource.autoconfigure.{OAuth2ResourceServerAutoConfiguration, web.OAuth2ResourceServerWebSecurityAutoConfiguration}` (the app uses the Spring Security library with its own decoders, not Boot's auto-config). Flyway stays in `StartApplication.excludeName`; the two resource-server names stay in both test profiles' `spring.autoconfigure.exclude`. None resolves. `absentModuleNamesAreNotCandidates` asserts each is neither an auto-config candidate nor loadable (add spring-boot-flyway → red) |
| AC-0.2 | `SecurityChainSetContextTest` · (a) `integrationProfile` (as-is: `rest.security.enabled=false`, so **neither** the app chain nor the landlord chain exists; both are `@ConditionalOnProperty(rest.security.enabled=true)`: `SecurityConfiguration.java:42`, `LandlordAdminSecurityConfiguration` class header); (b) `appChainEnabled` (`rest.security.enabled=true`); (c) `onlyMainExclusionsApply` (`spring.autoconfigure.exclude=` emptied, `rest.security.enabled=true`) | **r3 (CR2-N-1).** Boot's default chain backs off whenever any `SecurityFilterChain` exists (`@ConditionalOnDefaultServletWebSecurity` on 4.1.3 `ServletWebSecurityAutoConfiguration$SecurityFilterChainConfiguration`, `@ConditionalOnDefaultWebSecurity` on 3.5.16, both javap). A chain-set assertion therefore cannot see the exclusion in (b)/(c). So:<br>**(a)** the `SecurityFilterChain` bean set (names + defining class) equals the literal recorded on 3.5, expected **empty**. No bean defined in `org.springframework.boot..`.<br>**(b)** the chain set = {app chain, landlord chain}.<br>**(c)** `ConditionEvaluationReport.get(beanFactory).getExclusions()` contains the 4.x `…web.servlet.ServletWebSecurityAutoConfiguration` FQN **and** the 3.5 `…autoconfigure.security.servlet.SecurityAutoConfiguration` FQN. On 4.x, **no** `PathPatternRequestMatcher.Builder` bean is defined by a class in `org.springframework.boot..` (that bean comes only from `ServletWebSecurityAutoConfiguration$PathPatternRequestMatcherBuilderConfiguration`, javap). Whether names absent from the classpath are recorded in `getExclusions()` on 3.5 is UNVERIFIED. If they are not, the 3.5 half of (c) asserts only the 3.5 FQN, and AC-0.1 carries the name set statically.<br>Blind spot: chains or matchers built outside the context | (a) on **P0-B**: drop the 3.5 `org.springframework.boot.autoconfigure.security.servlet.SecurityAutoConfiguration` from `application-integration.properties` **and** from `StartApplication` (the profile alone leaves (a) green, because `StartApplication` excludes the same class; measured at the gate, 2026-11-26) → Boot 3.5's `defaultSecurityFilterChain` appears → red naming it. (b) on P0-B: remove the landlord chain `@Bean` → red.<br>(a) on the **P1 branch**: drop the 4.x **`ServletWebSecurityAutoConfiguration`** FQN from the test profile **and** from `StartApplication.excludeName` (the profile alone leaves (a) green, since P0-B excludes it in `StartApplication` too; P0-B review M2, 2026-11-27) → Boot 4's default chain appears (no app chain in this profile) → red.<br>(c) on the **P1 branch**: remove `ServletWebSecurityAutoConfiguration` from `excludeName` → both the exclusion-report and the `PathPatternRequestMatcher.Builder` assertions go red.<br>(c) on P0-B: remove the 3.5 `SecurityAutoConfiguration` from `excludeName` → the exclusion-report assertion goes red |
| AC-0.3 | `ProblemDetailTypeDefaultAdviceUnitTest` · `nullTypeBecomesAboutBlank`, `explicitTypeKept`, `nonProblemBodyUntouched` | a mocked `ProblemDetail` with `getType()==null` → `setType(about:blank)` once. `RequestRefusedException.TYPE` is kept. A `String` body is identity | PIT on the advice: negate the null check → killed (P0-D) |
| AC-0.4 | `DependencyCveFloorTest` · `everyRowCarriesBothLines` + the existing parameterized test | every row has its 3.5-era line and the 4.x line from the literal table | delete spring-webmvc's `"7.0"` entry → red naming spring-webmvc (P0-C). Raise the 7.0 floor to `7.0.12` → red (**P1 branch**) |
| AC-0.5 | P0-A golden classes, one method per golden file | exact string equality | (i) `UtcDateSerializer` removed from `wmsTimestampModule()` → `mvc-fixture-*` red (P0-A). (ii) `UtcLocalDateTimeSerializer` removed from `jsonCustomizer` → **`sdr-fixture-*-bare` red only** (r3.2, measured in P0-A: the SDR mapper also gets it from the `@Primary` copy; removing it from both the module and `jsonCustomizer` turns 17 goldens red incl. `sdr-boxtype-*`). (iii) `UtcInstantSerializer`/`UtcOffsetDateTimeSerializer`/`LocalDateSerializer` each removed from `jsonCustomizer` → **`sdr-fixture-*-bare` red only** (same reason; `LocalDate` via `JavaTimeModule`'s ISO default); `WRITE_BIGDECIMAL_AS_PLAIN` removed → `sdr-fixture-*` and `-bare` red (P0-A; CR-M2). (iv) `@JsonSerialize` removed from `Sysprop.sysvalue` → `sdr-sysprop-masked-*` red (P0-A). (v) advice removed → `error-*` red (**P1 branch**). (vi) **seed isolation (r3, CR2-N-2; r3.1, S-2)**: seed through the landlord `JdbcTemplate` bean (`TestDatabaseConfig.java:46-47`) → `hasResource(seedTemplate.getDataSource())` red, naming the landlord `DataSource`. Without that assertion, a second test method or a rerun in the same context would fail the pre-count = 0 check (P0-A) |
| AC-0.6 | `JacksonContextTimeZoneDefaultContextTest` · `mvcWriterAdjustsDates`, `sdrMapperAdjustsDates`, `noRepoPropertyCarriesTheKey` | the `ObjectMapper` of the **winning MVC JSON converter** (same pick as golden (a)) and SDR's mapper both have adjust-dates enabled (Jackson 2 `DeserializationFeature` on 3.5; Jackson 3 `DateTimeFeature` on 4.x). No `src/**/application*.{properties,yml,yaml}` contains `adjust-dates-to-context-time-zone` in any relaxed-binding spelling | add `objectMapper.disable(ADJUST_DATES_TO_CONTEXT_TIME_ZONE)` in the `extendMessageConverters` loop → `mvcWriter…` red. Add `spring.jackson.deserialization.adjust-dates-to-context-time-zone=false` to test props → `sdrMapper…` red (both P0-F, AR-M3/CR-M4) |
| AC-0.7 | P0-C PR body | `dependency:list` diff empty | — |
| AC-0.8 | `Jackson2JsonConverterPinUnitTest` · `replacesLeadingNonJackson2JsonConverterInPlace`, `noOpWhenJackson2Leads`, `leavesNonJsonConvertersAlone`; `MvcJsonConverterIdentityContextTest` · `winnerIsJackson2WithAppMutations` | the stub JSON-capable converter at index 2 is replaced at index 2. No-op list stays identical. XML stub untouched. In context: the first `canWrite(Map, JSON)` converter is a `MappingJackson2HttpMessageConverter`, its mapper has `WmsTimestampFormatModule` registered and `ProblemDetailJacksonMixin` applied (flattened `retryable`), `NON_NULL` is set, and its `HandlerInstantiator` is a `SpringHandlerInstantiator` (r3, AR2-N-L1; true on 3.5 via `addDefaultHttpMessageConverters`, and on 4.x only through `pin(list, ctx)`). The last check's mutation (call `pin(list)` without the context) fires on the **P1 branch**. **Not** `isSameAs(@Primary)`: that is false on 3.5 too (AR-H1); this rejects part of CR-H1's fix | PIT: remove the index-preserving `set` → killed (P0-E). Remove the `pin(...)` call from `extendMessageConverters` → identity red naming `JacksonJsonHttpMessageConverter` and `mvc-fixture-*` red (**P1 branch**; AR-H1, the r2 AC-1.2 mutation) |
| AC-0.9 | `SharedRestClientJsonReadTest` (reuses the `SharedRestClientTlsCharacterizationTest` `HttpsServer` pattern: production bean via `new SecurityConfiguration(null,…).restClient()`, a **separate class**, so the TLS test file stays 0-diff); `TokenControllerRealRestClientTest`; `PlatformVersionCacheServiceRealRestClientTest` (JDK `HttpServer` stub) | `.body(com.fasterxml.jackson.databind.JsonNode.class)` returns an `ObjectNode` with the canned field. `TokenController.token(...)` returns `ResponseEntity<JsonNode>` with `access_token` length > 0. The version payload parses | remove the `messageConverters(…pin)` call from `SecurityConfiguration:286` → red with a conversion exception (**P1 branch**). On P0-E, PIT on `pin` is covered by AC-0.8 |
| AC-0.10 | `JacksonConfigKeyGuardUnitTest` · `warnsPerJacksonKeyNamingItsSource`, `silentWhenNone` (P0-H) | with a `MockEnvironment` carrying `spring.jackson.default-property-inclusion` in a named source, exactly one WARN naming the key and the source (`OutputCaptureExtension`). An environment with none → no WARN. Control: a non-Jackson key → no WARN | PIT on the guard's prefix check → killed (P0-H) |
| AC-0.12 | P0-A gate, before recording (r3.1, S-4): CI `mvn clean verify -Pci` on the branch with **only** the test-profile alignment committed (no golden files yet) | failures and errors equal the §5.1 #9a baseline set (same failing tests, none new); tests-run per lane ≥ baseline. The P0-A PR body records the run and states "no new red", or links the D-1 escalation. Golden files are committed only after this | — (a measurement gate, like AC-0.7; the gate itself is checked by the PR reviewer lane: golden commits must come after the alignment-only run in the PR's history) |
| AC-0.11 | `WireContractSdrBareBuilderGoldenTest` · `sdrShapedEqualsFull` (P0-H; **redefined r3.2, P0-A review M1**) | a mapper built **the way SDR 4.5.7 builds it, with no properties**: `webConfigurer.objectMapper().copy()`, then `INDENT_OUTPUT=true`, `WRITE_DATES_AS_TIMESTAMPS=false` and `FAIL_ON_UNKNOWN_PROPERTIES=false` (SDR 4.5.7 `basicObjectMapper` offsets 41-58, javap; r3.3), then a bare `Jackson2ObjectMapperBuilder` + `jsonCustomizer` `configure(copy)`, writes the SDR fixture **byte-equal** to `sdr-fixture-{legacy,iso}.json`. This proves the captured values now live in code. (The r3 wording, bare builder alone, cannot hold: indentation comes from SDR itself and `NON_NULL` from the `@Primary` copy.) The `-bare` goldens stay as the `jsonCustomizer`-only killer | remove `WRITE_BIGDECIMAL_AS_PLAIN` from `jsonCustomizer` → `sdrShapedEqualsFull` red (the `@Primary` copy lacks it; P0-A mutation iii-d). Removing a moved value the `@Primary` copy already carries (e.g. `serializationInclusion`, NON_NULL at `WebConfigurer.java:89`) is killed **only by the permanent `-bare` golden**, not by this test (r3.2, P0-A review R2-L2) (P0-H) |

**Phase 1**

| AC | Test · method | Assertion | Mutation → expected red (P1 branch) |
|---|---|---|---|
| AC-1.1 | CI `mvn clean verify -Pci` | 0 failures and 0 errors; **surefire and failsafe each report tests-run ≥ the §5.1 #9a baseline** (hard blocker: masking ITs are failsafe-only, AR-H2) | — |
| AC-1.2 | all P0-A goldens | byte-equal, except deliberate §15 entries | remove the SDR override (`RestConfiguration.configureJacksonObjectMapper`) → SDR goldens red. Remove the P0-E pin (= AC-0.8 P1 mutation) |
| AC-1.3 | `JacksonContextTimeZoneDefaultContextTest` · `sdrMapperIsJackson3WithPorts` + `SdrMapperConfigIndependenceTest` | SDR mapper is `tools.jackson.databind.json.JsonMapper`; SORT disabled; `DETECT_PARAMETER_NAMES` enabled (AR2-N-L2). A mapper from a **bare** `JsonMapper.builder()` with only the SDR override applied writes the SDR fixture byte-equal to **`sdr-fixture-{legacy,iso}.json`**, the named deployed-truth oracle (§3.12 step 3; CR2-N-3). This holds only if the override itself sets `INDENT_OUTPUT` and every `@Primary`-mapper contribution (`NON_NULL`, the `WmsTimestampFormatModule` serializers, `WRITE_DATES_AS_TIMESTAMPS=false`), since on 3.5 those reach SDR through the `@Primary` copy, not `jsonCustomizer` (§3.7 step 5; r3.2, P0-A review R2-L2). A context test with a conflicting property (`spring.jackson.default-property-inclusion=ALWAYS`) still matches the goldens, so code wins. **Scope (AR2-N-L3):** Boot's global `JsonMapper` bean, if present, does **not** carry the WMS serializers (a fixture `Date` serializes in Jackson's default form there) | drop `configureForJackson2()` → red (property order). Drop the timestamp re-disable → red (numeric dates). Drop the parameter-names re-enable → red. Register the override as a global `JsonMapperBuilderCustomizer` bean instead → scope assertion red. **r3.2 (P0-A review round 3):** drop `INDENT_OUTPUT`, or `NON_NULL`, from the SDR override → `SdrMapperConfigIndependenceTest` red (**P1 branch**) |
| AC-1.3b | `JacksonConfigMirrorUnitTest` | the **scalar** settings applied by the P1 SDR override and by `jsonCustomizer` (P0-H) are the same list. Both read one shared `WmsSdrJacksonSettings` value object; the test compares that object against what each builder ends up with. **Scope (r3.3, P0-H review M1):** the record holds only the scalar settings `jsonCustomizer` applies (inclusion, time zone, feature toggles), not the serializers/deserializers and not the `@Primary`-copy / SDR-own contributions (§3.7 step 5: `StdDateFormat`, `JavaTimeModule`, `WRITE_DATES_AS_TIMESTAMPS=false`, `INDENT_OUTPUT`). P1 **extends** the record with those scalar ones (e.g. `indentOutput`, `writeDatesAsTimestamps`) so this test compares the whole scalar set; the serializer ports and module contributions are graded by the AC-1.3 goldens, not by this test | change one value in only one builder → red. Drop `indentOutput` from the P1 override only → red (P1 branch) |
| AC-1.4 | `TenantRoutingTwoTenantIT` (failsafe; 2 Testcontainers DBs) · `sameThreadSwitchReadsEachTenant`, `schedulerThreadSwitch`, `sessionTenantIdMatchesRoutingKey` | tenant A then B on one thread: distinct seeded rows. Hibernate session tenant id = `TenantKeyBuilder` key. A same-thread switch inside one tx behaves as recorded (pinned; `validateExistingCurrentSessions`, R4) | `TenantDynamicRoutingDataSource.determineCurrentLookupKey` → constant → row assertion red (CR-M4). Resolver → constant → `sessionTenantId…` red |
| AC-1.5 | `StartupFlywayMigratorIntegrationTest` · `secondBootMigratesZero` (new) | landlord + 2 tenants: second run `migrationsExecuted == 0`. A DB without history is skipped with the existing log | a test-scope repeatable migration whose checksum differs between the two boots without a sleep (P1 b16: a Java repeatable with a `nanoTime` checksum) → red (>0) (r3.5, P1 test review L3: a plain repeatable applies once and stays green, and a sleep-based timestamp is timing-dependent). CI runs one Flyway version, so this AC proves "a second boot on 4.x migrates zero", not the 3.5→4.x history crossing; that is P13 (rollback) and the DEV deploy |
| AC-1.6 | `FlywayAutoConfigAbsentUnitTest` | `ClassUtils.isPresent("org.springframework.boot.flyway.autoconfigure.FlywayAutoConfiguration")` false. Control: `org.flywaydb.core.Flyway` present | add the `spring-boot-flyway` test dependency → red |
| AC-1.6b | `TracingAutoConfigAbsentUnitTest` (P4r) | no `org.springframework.boot.micrometer.tracing..` auto-config class present. Control: `io.micrometer.tracing.Tracer` present | add `spring-boot-micrometer-tracing-brave` → red |
| AC-1.7 | `JwtTypeHeaderDecoderUnitTest` | the **production** decoders, `LandlordAdminSecurityConfiguration`'s decoder bean method and `MultiTenantJwtDecoder` (with a stubbed tenant-auth lookup), against a local JWKS `HttpServer`, with tokens signed by a test RSA key: `typ=JWT` → ok; `typ` absent → ok (pinned: 7.1.3 `setAllowEmpty(true)`, AR-L1/CR-L1); `typ=at+jwt` → rejected; wrong `iss` → rejected; a `cnf.x5t#S256` claim without a client cert → rejected (pinned); **signature altered → rejected** (r3b A-1: the CI instrument for probe P3(a) when K7 is absent): a token signed by a second RSA key that is NOT in the JWKS must be rejected, and the control (identical claims signed with the JWKS key) must be accepted. This pair is its mutation check: the rejection is proven to come from the signature alone, because nothing else differs | remove `setJwtValidator(...)` at `MultiTenantJwtDecoder.java:115` → wrong-issuer case red (the default validator has no issuer). Same at `LandlordAdminSecurityConfiguration.java:99` |
| AC-1.8 | `SharedRestClientTlsCharacterizationTest`, `SecurityConfigurationLinePinContractTest` | green, `git diff --stat` of both files = 0 | — (existing) |
| AC-1.9 | `SdrExportedSurfaceCountContextTest` (P0-A literals), `SdrSurfaceInventoryContextTest`, `SdrRuleInventoryContextTest` | counts equal the 3.5 literals | — (literal oracle; any drift is red by construction) |
| AC-1.9b | `SdrReadGateEnforcementContextTest` + `ReplenishorderSdrTripwireContextTest` + new `SdrInterceptorOrderContextTest` | SDR route denied at ENFORCE (the interceptor reaches `RepositoryRestHandlerMapping`). `RepositoryRestHandlerMapping`'s adapted interceptors list the function guard **before** the tripwire (AR-L8) | swap the two `@Bean` methods in `WebConfig` → order red. Remove `functionGuardMappedInterceptor` → deny red |
| AC-1.10 | `JaxRsApiPinUnitTest` + `KeycloakAdminClientRuntimeSmokeTest` | `jakarta.ws.rs.core.Response` package version starts with `3.1`. A real `KeycloakBuilder…build()` against a JDK `HttpServer` stub (token + `GET /admin/realms/x/users`) returns 1 user; r3.5 (P1 test review M3): the smoke also covers create → `Location` → `CreatedResponseUtil.getCreatedId` → delete | remove `jakarta-ws-rs.version` → pin red. **r3.5:** the extended smoke **stays green on JAX-RS 4.0.0**, so the pin is **precautionary** (RESTEasy 6.2.9 declares 3.1.0), guarded by `JaxRsApiPinUnitTest` only; pom and test comments say so |
| AC-1.11 | `UpwardOverridePinsUnitTest` | postgresql ≥ 42.7.15; jackson-databind **2.x** ≥ 2.21.9 | delete `postgresql.version` → red naming 42.7.14 |
| AC-1.12 | `PagedNativeQuerySortAliasUnitTest` (§3.9) | all green via `DEFAULT_SELECTOR`; the enhancer is `DefaultQueryEnhancer`; no reflection | revert the SBDEV-3616 alias fix → red naming `a.qtyRequired` |
| AC-1.13 | `JpaPropertiesReachPersistenceUnitsTest` (T5) | produced physical names (`qtyRequired`→`qty_required`) on both units; **r3.5 (P1 code review L3):** plus a rail that takes every mapped identifier of both units through Hibernate `Metadata` (562 distinct at P1: tenant 521 from 1166 strategy calls, landlord 41 from 64; the M24 figure of 822 came from a different instrument and is not this rail's floor), compared against each unit's **configured** strategy on text and quoting, and asserts each equals the Hibernate 6.6 `CamelCaseToUnderscoresNamingStrategy` rule (pinned by a 13-row table captured from the real 6.6.53 class), with a positive control. **Finding (fix batch 2):** Hibernate 7 leaves a quoted identifier exactly as written, where 6.6 lower-cased and split it; no mapped identifier is quoted today, and a quoted positive control keeps the rail able to see one (in Hibernate 7.4 that class is a deprecated empty subclass of the snake-case strategy, which treats a digit as an underscore neighbour, so pinning it in code would not restore 3.5 naming) | switch to `PhysicalNamingStrategyStandardImpl` → red; rail mutant b09 (a digit-adjacent identifier) → red |
| AC-1.14 | `TenantPoolMetricsContextTest`, `TenantPoolMetricsTest` | `hikaricp.*` meters per pool, removed on evict | existing |
| AC-1.15 | `RequestHeaderSizeTest` (a real Tomcat through Boot's `TomcatServletWebServerFactory`; `floorAcceptsAFortyRealmToken` sends a synthetic ~40-realm master-admin-sized token) | header floor applied on 4.1.3. This is the P11 instrument once K5 is dropped (AR2-N-M3): the floor is Tomcat-wide and independent of path, so `/landlord/**` needs no separate case | remove `RequestHeaderSizeFloor`'s customizer → `floorAcceptsAFortyRealmToken` red (existing `defaultLimitRefusesAFortyRealmToken` is the control) |
| AC-1.16 | `ApiDocsAccessContextTest` | `/api-docs` 401 anonymous, 200 for `wms_user` (springdoc 3.2.0) | existing |
| AC-1.17 | `Jackson2OnlyDatabindAnnotationArchTest` (§3.11) | 0 violations. Scanned set > 100. The fixture positive control is reported | remove the `tools.jackson` annotation from `Sysprop.sysvalue` → red naming `Sysprop.sysvalue`. Also `SyspropSecretMaskingIntegrationTest` red (failsafe) |
| AC-1.18 | `SysvalueMaskingSerializer3UnitTest` | the same cases as the existing `SysvalueMaskingSerializerUnitTest`, via Jackson 3 | PIT on `SysvalueMaskingSerializer3` |
| AC-1.19 | `LegacyJacksonKeyBootContextTest` · `bootsWithLeftoverTrueKey`, `refusesNonTrueValue`, `leftoverKeysKeepSdrWire` + `LegacyJacksonKeyEnvironmentPostProcessorUnitTest` (§3.13; r3.4, review M1–M4) | **Fixture:** written at runtime into a JUnit `@TempDir` as **`application.properties`** (no profile needed; r3.4 re-review N1) and loaded **through config data**, passing `--spring.config.additional-location=file:<dir>/` as a **command-line argument** to `SpringApplicationBuilder.run(…)`, the way `/config/` is on a stack. **Every case** (including the full context) is booted through the builder this way, never `@SpringBootTest` / `@DynamicPropertySource` (applied too late for config data). **Every case first asserts the fixture loaded:** a config-data source for that file is present, and `spring.jackson.time-zone` resolves with an `Origin` pointing at that file. Never `@TestPropertySource` / `properties=` (those enter the environment before any post-processor and would hide an ordering bug), and never a file under `src/` (it would turn AC-0.6 and `JacksonConfigKeyAbsenceContextTest` red). **Boot harness:** each case its own `SpringApplicationBuilder`, closed after, never the cached test context. `bootsWithLeftoverTrueKey` and `refusesNonTrueValue` boot a minimal `@Configuration` importing `JacksonAutoConfiguration` with `web(NONE)`. `leftoverKeysKeepSdrWire` boots `StartApplication.class` with `web(SERVLET)` and `--server.port=0 --management.server.port=0` (the jar sets the management port to 8088), so the SDR mapper and the MVC writer exist (r3.4 round 3 L). **`bootsWithLeftoverTrueKey`:** all three captured keys → the context starts, the bound `JacksonProperties.deserialization` lacks the key, and one WARN names the key and the source (`OutputCaptureExtension`). **`refusesNonTrueValue`:** value `false` → `assertThatThrownBy`; the root cause **is the post-processor's `IllegalStateException`**, its message carries the source name and "delete it, or move the value to code", and **no `BindException`** is in the cause chain. **`leftoverKeysKeepSdrWire`:** a full context booted through the builder with the same config-data fixture writes the SDR fixture byte-equal to `sdr-fixture-{legacy,iso}.json`, and the SDR mapper and the winning MVC JSON writer still have adjust-dates enabled (AC-0.6 assertions). **Unit:** `TRUE` / ` true ` hidden; `on`, `1`, `${x}` refused; dashed, camelCase, `UPPER_SNAKE`, `lower_snake` and both bracket forms found; the attached `configurationProperties` source and `StubPropertySource`s are never a refusal cause; a `SystemEnvironmentPropertySource` **named `systemEnvironment`** (Boot applies its env-var mapping only under that name) or a `CommandLinePropertySource` holding the key → refusal; other keys in the wrapped source still readable, with their `Origin` delegated; no key → sources untouched (same instances) | unregister the post-processor → `bootsWithLeftoverTrueKey` red with `Failed to bind` (**the control proving the class is what makes Boot 4 start**) **and** `refusesNonTrueValue` red (wrong exception type). Order `Ordered.HIGHEST_PRECEDENCE` → `bootsWithLeftoverTrueKey` red. Hide every value, not only `true` → `refusesNonTrueValue` red. Treat the attached source as a holder → `bootsWithLeftoverTrueKey` red (**r3.5: equivalent mutant**, m25 on the P1 branch: `ConfigurationPropertySources.get` already drops that source, `SpringConfigurationPropertySources$SourcesIterator.isIgnored`, 4.1.3 javap; the explicit skip is kept as belt-and-braces). Unregister → `leftoverKeysKeepSdrWire` red (context fails). Point the location at a missing dir → every case's fixture-loaded assertion red (**r3.5:** on 4.1.3 Boot refuses first, "Config data location … cannot be found", so the killer is Boot, not the fixture-loaded assertion; an `optional:file:` case would make the assertion the killer). Wrapper that drops all keys → the "other keys readable" unit assertion red. Drop origin delegation → its unit assertion red. PIT on the value check, the normaliser and the source-type check |
| AC-1.20 | `SecurityEnabledStartupGuard*Test` (§3.14; r3.5, re-review M2/M3/L4) + a resource rail for the opt-out key | **Harness:** each case boots `StartApplication` through its own `SpringApplicationBuilder` with `--spring.config.location=file:<@TempDir>/`, which **replaces** the classpath config the way `SPRING_CONFIG_LOCATION=/config/` does on a stack (the test `application.properties` sets `true`, and additive sources cannot remove it). The fixture is a copy of `src/test/resources/application.properties` with `rest.security.enabled` edited or removed, so the full-context pass cases still get their datasource and issuer settings. The integration-profile control boots normally (`@ActiveProfiles("integration")` or an equivalent builder), not through the replacement. Production exclusion shape (`StartApplication` exclusions only). **Refusal cases** (key absent; `false`; `ture`; a `systemEnvironment`-named source with `REST_SECURITY_ENABLED=false` over a file `true`): the root cause **is** the guard's `IllegalStateException` naming `rest.security.enabled`, and the cause chain holds no `UnsatisfiedDependencyException` / `NoSuchBeanDefinitionException` (Boot's own `HttpSecurity` failure). **Pass cases** (`true`, `TRUE`): no guard bean; app chain **and** landlord chain present; `TenantProvisioningController` bean present. **Control:** integration profile with the opt-out → zero chains (AC-0.2(a) unchanged) and one WARN naming the opt-out's origin. **Rail:** the opt-out in no file under `src/main/resources`, `Dockerfile*`, `scripts/` or `components/`, in any relaxed spelling (§3.14 step 2) | guard removed → refusal cases red, **because the root cause becomes Boot's `HttpSecurity` failure, not the guard's ISE**. Condition replaced by `@ConditionalOnBooleanProperty(havingValue=false, matchIfMissing=true)` → the `ture` case red. Opt-out key put in `src/main/resources/application.properties` (and, separately, in camelCase) → rail red |

**Totals (r3.5):** Phase 0 has 12 ACs (AC-0.1–0.12), Phase 1 has 23 (AC-1.1–1.20, plus AC-1.3b, AC-1.6b and AC-1.9b).

### 7.2 Integration (failsafe, `mvn clean verify -Pci`, Docker)

The full lane must run (owner decision 3). Known-flaky ITs (`TenantWarehouseProvisioning*` busyLock) are rerun first; a second red counts as real. Local partial runs include `*ArchTest`, `TenantCacheKeyUnitTest` and `*Contract*` (memory: targeted runs must include the rails).

Key classes:
- `TenantRoutingTwoTenantIT` (new)
- `StartupFlywayMigratorIntegrationTest`
- `AdviceServiceRollbackIntegrationTest`
- `SyspropLegacyTimestampRoundTripIntegrationTest`
- `SyspropSecretMaskingIntegrationTest`, `SysvalueMaskingCurrentValueIT` (masking, AR-H2)
- `ClientControllerIntegrationTest`, `UserRoleRenameUniqueRaceIntegrationTest`

### 7.3 Manual Test Plan — DEV probe pack (after the P1 DEV deploy, via `wms-dev-probe`)

**Gate:** §5.1 #3 done on DEV, plus #6, #9b and #10. Every write saves a `snapshot.sh` first and diffs after. Tokens and secrets are never printed; responses that carry tokens are piped through `jq` length checks. Counts come from 2026-11-26 queries against `dev_wh01_om1` (read-only).

| # | Scenario | Precondition → dev count | Kit | Steps | Expected | Status |
|---|---|---|---|---|---|---|
| P1 | Routing + cache isolation | wsl `SELECT count(*) FROM client` → **170**. 2nd tenant: landlord query **not run** (MCP down) | K1 + K2 for the 2-tenant half | (wsl) `GET /v3/client/allClients` twice (cache warm), compare to `q.sh` count. (2nd) same with the K1 creds, compare via K2 | each matches its own DB. Nothing leaks after warm | wsl half runnable. **2-tenant half dev-infeasible without K1+K2**; AC-1.4 carries it |
| P2 | JWT accept | `…mywms_user WHERE name='panderson'` → **1** | — | `token.sh`, `api.sh GET /v3/client/allClients` | 200 | runnable |
| P3 | JWT negatives | same → **1** | K3 for (b); K1 for (c) | (a) **tampered signature, with kit extension K7** (r3.1, S-1). `api.sh` refreshes the token once after a 401 and retries (`api.sh:41-45`), so without K7 the probe would end at HTTP 200, exit 0. `api.sh` always reads `$HDR_FILE` (`api.sh:20`; `env.sh:56`), so tamper **in place**:<br>1. `token.sh`;<br>2. inside `$HDR_FILE`, replace one character in the **middle** of the JWS signature segment (the third `.`-separated part) with a different base64url character, using a bash-builtin rewrite (no copy elsewhere, nothing printed). The last character of an RS256 signature can carry only padding bits, so changing it may not change the signature;<br>3. `WMS_DEV_NO_REFRESH=1 api.sh GET /v3/client/allClients` → expect **exit 1 and `HTTP 401`**, with the `invalid_token` error;<br>4. `rm "$TOKEN_FILE" "$HDR_FILE"`, `token.sh`, then the same GET → 200, exit 0 (control).<br>This replaces "expired", which needs ≥ 7200 s (CR-M5).<br>(b) no `X-Tenant-ID` (K3) → 401.<br>(c) wsl token with the second tenant's headers (K1). Valid only if that tenant has a different realm (UNVERIFIED; memory says per-tenant realms) → 401 | 401 each, never 500 | (a) runnable **once K7 lands**; else dev-infeasible, with AC-1.7 (`JwtTypeHeaderDecoderUnitTest`, production decoders) as its instrument. (b)/(c) dev-infeasible without K3/K1 |
| P4 | SDR read, ISO8601_UTC | `boxtype` id **52000** (modified 2019-02-07, version 0); client rows with `modified` > 30 d → **160** | — | `api.sh GET /v3/boxtype/52000` and one old client; compare with the §5.1 #10 capture and its `ETag`/`version` | byte-equal | runnable |
| P4-L | SDR read, LEGACY | `…los_sysprop WHERE syskey='API_TIMESTAMP_FORMAT' AND sysvalue='LEGACY'` → **0** | — | opt-in only: a **tenant-wide** flip on shared DEV, 2-min per-replica cache (`CacheConfig.java:36`). Snapshot, UPDATE, wait ≥ 2 min × each replica, capture, restore, wait 2 min, diff | LEGACY form | **dev-infeasible by default** (shared-tenant side effect); the LEGACY goldens carry it. Runs only with Nam's explicit OK |
| P5 | SDR write + gate + fence | `boxtype` id 52000 → **1** | K1 (low-privilege user, Nam names one) for the 403 half | snapshot `boxtype` 52000. PATCH an allowed field as `panderson` → 200 + DB changed. PATCH a fenced field → refusal whose **message names the fence** (kit rule: read the message) and DB unchanged. The 403 half uses the K1 user. Restore, diff empty | as 3.5 | 200/fence runnable. 403 half dev-infeasible without K1; `SdrReadGateEnforcementContextTest` carries it |
| P6 | Outbox → OMS | `outbox_message` SENT **3** / FAILED_TERMINAL **5** | — | **no trigger** (CR-M5: no safe notification exists; 2026-11-13 incident). Passive only: `q.sh` read of new `SENT`/`FAILED_*` rows from organic traffic over 24 h, compared with the prior week | no new FAILED class | **active half dev-infeasible**; passive runnable |
| P7 | Flyway on boot | `flyway_schema_history` → **56 / 0 failed** | — | boot log + query | "all N tenant database(s) are at the newest available migration"; 56, 0 | runnable (log via devops) |
| P8 | Actuator + metric names | N/A | K4 | `/actuator/health` (anon 200), `/actuator/info`; `/actuator/prometheus` + `/actuator/tenantpool` anonymous → 401; with K4 `wms_admin` → 200 and metric-name diff vs #10 | names diff listed for devops | anon half runnable. Admin half dev-infeasible without K4 |
| P9 | Version / api-docs / swagger | N/A | — | `/api/public/version`, `/api-docs` (401 anon / 200 `panderson`), `/swagger-ui.html`. **r3 (CR2-N-4):** this row does **not** exercise `PlatformVersionCacheService`'s RestClient `JsonNode` read. With `app.platform.registry-url` empty, `refreshIfDue()` returns before the read (`PlatformVersionCacheService.java:57,114`), and a failed read is caught and logged anyway (`:137`). That half is **dev-infeasible**, and **AC-0.9** (`PlatformVersionCacheServiceRealRestClientTest`) is its instrument | version JSON parses and shows the P1 sha; others as 3.5 | runnable (excluding the RestClient half) |
| P10 | Keycloak admin via RESTEasy | `mywms_user` → **98**; `name LIKE 'sbdev3172%'` → **0** | — | `snapshot.sh save sbdev3172-users "select id,name,email,locale from mywms_user"`. List users. Create `sbdev3172probe` with a temp password. Confirm it in Keycloak via the app's user-admin GET. Delete it. Confirm the GET → 404. `snapshot.sh diff` must be empty. Precondition: `panderson` holds user-admin (UNVERIFIED; check a 200 on the list first, else dev-infeasible) | 200s; diff empty; Keycloak shows no user | runnable if the precondition holds |
| P11 | Large header on `/landlord/**` | N/A | — (**K5 dropped**, AR2-N-M3) | **Active probe: dev-infeasible by design.** A user that produces the large header is effectively Keycloak-wide admin, and no such credential enters the kit; a minimal `create-realm` user would not produce the header. **Instrument:** AC-1.15 `RequestHeaderSizeTest`, a real Tomcat through Boot's factory with a synthetic ~40-realm token, run on 4.1.3. **Optional passive DEV check:** after the P1 deploy, devops or Nam watches the DEV access log for the next real OMS reseed call (`GET /landlord/tenants/…`) and confirms it is not a Tomcat 400 | not a Tomcat 400 | dev-infeasible (active); passive optional |
| P12 | **SDR secret masking** (AR-H2) | `los_sysprop` `OMS_API_USER` → **1**; its group `Backend` holds **46** rows (2026-11-26) | — | `api.sh GET '/v3/sysprop/search/findByGroupname?groupName=Backend' \| sed '$d' \| jq …` (`SyspropRepository.java:22-23`; CR2-L-1), read-only. `sed '$d'` strips `api.sh`'s trailing `HTTP <code>` line, which would otherwise make `jq` fail (r3.1, S-3); the code is checked separately from `api.sh`'s exit status (0 = 2xx). `jq` only **counts** `OMS_API_USER` entries whose `sysvalue` equals the mask (`SyspropSecrets.MASK`) and entries whose `sysvalue` is non-null and not the mask; no values are printed. The body is masked by design, so the pipe is acceptable here | count(masked `OMS_API_USER`) = 1; no secret-classified key unmasked | runnable |
| P13 | **Rollback rehearsal** (AR-M2; r3 AR2-N-L4) | P7 counts, plus `SELECT max(installed_rank), count(*) FROM flyway_schema_history` recorded **before** the P1 deploy (today 56 / 56) | devops | after P1–P12: record `max(installed_rank)` again. Devops redeploys the previous `develop-<sha>` image **without any `/config/` change**. Check `/api/public/version`, boot log, the P7 query and P2. Then redeploy P1. **If `max(installed_rank)` did not change during P1's life, the report says plainly that the "11 re-reads 12-written rows" half was NOT exercised on DEV** (expected: DEV is at 56/56 with no pending migration). That half is carried by the P-1 spike's 12 → 11 `validate` check (§3.0 step 5) | 3.5 image boots after Flyway 12 opened the table; P2 200; the `installed_rank` delta is stated | runnable with devops |
| P14 | **`/token`** (CR-H2) | `panderson` → **1** | **K6** (stdin body + `form-from-cred.sh`, no argv; CR2-N-4) and `WMS_DEV_CONTENT_TYPE` (exists, commit b17d374) | **File route, because the body holds a live token (r3.1, S-3):**<br>1. Create the output file in the kit's mode-700 state dir: `F=$(umask 077; mktemp "$STATE/p14.XXXXXX")`.<br>2. `form-from-cred.sh \| WMS_DEV_OUT="$F" WMS_DEV_CONTENT_TYPE=application/x-www-form-urlencoded api.sh POST /token -`. stdout then carries only `HTTP <code>`, and the exit status must be 0.<br>3. `jq -e '.access_token\|length>0' "$F" >/dev/null`.<br>4. `rm -f "$F"`, via a `trap` that runs on every exit path.<br>Never put the password in the URL (`TokenController.java:82` accepts query params too).<br>Control: `printf 'username=panderson&password=sbdev3172-wrong' \| WMS_DEV_NO_REFRESH=1 WMS_DEV_OUT="$F" … api.sh POST /token -` → non-200 with a JSON body, then the file is deleted. The fake password is not a secret | `true`; control as on 3.5 | runnable **once K6 lands**; else dev-infeasible, with AC-0.9 `TokenControllerRealRestClientTest` carrying it |

### 7.4 Test execution (fill in after running)

| Command | Result | Counts |
|---|---|---|
| P-1 `mvn clean verify -Pci` (scratch) | | |
| each P0 PR `mvn clean verify -Pci` | | |
| P1 `mvn clean verify -Pci` | | |
| PIT per new class | | |

### 7.5 Deliberately-skipped coverage

| What | Why |
|---|---|
| Jackson 3 for MVC/RestClient | owner decision 1; Phase 2 |
| `GenericJackson2JsonRedisSerializer` | redis profile only. §5.1 #3 reports `spring.profiles.active` |
| UAT/PRD | merge only to develop |
| Probe rows marked dev-infeasible | reason stated per row; each has a CI instrument named |

### 7.6 Expanded test plan (deliberate mode)

- **Unit:** §7.1 Phase 0 (12 ACs) and Phase 1 (23 ACs; r3.5 adds AC-1.20), plus about 10,854 existing surefire tests at 0 failures.
- **Integration:** §7.2. The full failsafe lane, the two-tenant IT, the Flyway idempotency extension, the masking ITs and the SDR PUT echo. The P-1 spike runs it first.
- **E2E:** §7.3 P1–P14 on DEV via the kit; each row is runnable, needs a named kit extension, or is dev-infeasible with its reason.
- **Observability (first 24 h on DEV, vs §5.1 #9b baselines):**
  - startup log: no `Failed to bind`; the `StartupFlywayMigrator` summary line is present. **r3.4:** `JacksonConfigKeyGuard` WARNs (P0-H, §3.12 step 6) are allowed only for `default-property-inclusion` and `time-zone`, and the §3.13 WARN only for `adjust-dates-to-context-time-zone`; any other `spring.jackson*` key named in the log is a finding. If DEV's `/config/` was already cleaned, expect none of them.
  - `/actuator/prometheus` (K4): metric-name diff; the 5xx rate is not above the 3.5 baseline. Pool pressure is read by whatever name P8 shows Hikari 7 uses, not a hard-coded `hikaricp_connections_pending` (CR-L5).
  - logs: `invalid_token` rate vs baseline; `HttpMessageNotReadableException`, `LazyInitializationException`, `EntityExistsException`, `NonUniqueResultException`, `RestClientException`.
  - Grafana: the §5.1 #8 panels render.

---

## 8. Rollout Plan

| Phase | Branch | Target | Release |
|---|---|---|---|
| P-1 | scratch | none | — |
| P0-A…F (+G) | `chore/SBDEV-3172-p0-<slug>` | `develop` | normal DEV deploy; wire unchanged (goldens) |
| P1 | `chore/SBDEV-3172-boot4` | `develop` | DEV deploy → §7.3 (incl. P13). UAT/PRD is devops' process, out of scope |

**Rollback**
- **P0:** `git revert` of that PR. Exception (§5.1 #4): P0-H is reverted only on a stack whose deleted `/config/` keys are restored first.
- **P1:** redeploy the previous immutable `develop-<sha>` image. No `/config/` edit is needed:
  - Phase 1 adds no key. r3.5: it requires `rest.security.enabled=true`, which is harmless on 3.5. The §3.14 guard and its opt-out key do not exist in a 3.5 image, so rolling back changes nothing there.
  - ~~Every `/config/` deletion happened in Phase 0, …~~ **r3.4:** deletions may now happen before or after the P1 deploy. Either way the previous (3.5) image binds all three captured keys, present or deleted, and carries P0-H's values in code, so it serves the same wire (§3.12).
  - Rehearsed in P13.

---

## 9. Alternatives Considered

| Option | Why rejected |
|---|---|
| Jackson 3 everywhere now | **Owner-rejected.** It would port every MVC DTO path, the RestClient reads and every `ObjectMapper` user in the platform-major PR. The hybrid needs code pins (P0-E) but keeps Jackson-3 code to six classes |
| Pause on 3.5.16 | **Owner-rejected.** Last OSS 3.5; the 6.2.19 webmvc CRITICAL residuals have no 6.2 fix |
| One long-lived branch | **Owner-rejected.** Nothing is graded until the end. `develop` merges ~10 PRs per week (first-parent, 2026-11-26: 7 d → 10, 14 d → 18), and each is a re-grade trigger. The often-quoted "1,129 commits" is 184 PR merges over 6.7 weeks (AR-L3) |
| Boot 4.2.0 | not trial-built; owner decision 4; a later minor bump on a proven 4.x base is cheaper |
| Route MVC with `spring.http.converters.preferred-json-mapper=jackson2` (r1 design) | inert under `@EnableWebMvc` (AR-H1/CR-H1, javap + Architect run) and crashes 3.5 at condition evaluation (AR-H3, javap) |
| Pin MVC via `configureMessageConverters(ServerBuilder)` | 7.x-only API, so P1-only. The in-place replacement works on both lines and lands in P0 |
| Read `String` and parse with the app mapper in `TokenController`/`PlatformVersionCacheService` (CR-H2 alt.) | fixes 2 sites rather than the rule. The pin fixes all four clients, including future reads |
| Mixin for masking in the SDR override (`RestConfiguration.configureJacksonObjectMapper`) | hides the masking from a reader of `Sysprop` (AR §9) |
| `spring.jackson.use-jackson2-defaults=true` | a property, so not read in deployment (`/config/`); code does the same job (§3.7) |
| Per-site `setType` for ProblemDetail | misses future sites |
| Keep `spring.jackson2.*` twins | no consumer on either line (AR-M3) |
| Separate P0-3/P0-5/P0-7 PRs (r1) | two extra gate cycles for three mechanical no-ops (AR-T-B) |

---

## 10. Open Questions / Resolved Decisions

**Resolved (owner, Nam, 2026-11-26; binding)**
- **RD-1 Jackson.** MVC on Jackson 2. SDR is a hybrid on a Jackson-3 `JsonMapperBuilderCustomizer`; full Jackson 3 comes later.
  - *r2 mechanism change, within the decision:* MVC (and the RestClients) are pinned in code by P0-E, not by `preferred-json-mapper` plus `spring-boot-jackson2` routing. The property cannot route MVC under `@EnableWebMvc` and crashes 3.5. `spring-boot-jackson2` is still added; it carries `Jackson2ObjectMapperBuilderCustomizer` for the `jsonCustomizer` import (M7).
- **RD-1a (clarification).** The 3.5 customizer's builder settings (the `LocalDate` `yyyy-MM-dd` serializer, UTC, `WRITE_BIGDECIMAL_AS_PLAIN`, `FAIL_ON_UNKNOWN_PROPERTIES=false`) are carried as configuration. The SORT/timestamp defaults are reproduced in code (§3.7).
- **RD-2 Delivery:** Phase 0 small PRs, then a minimal bump. r2 adds the P-1 spike and merges three slices into P0-C.
- **RD-3 Merge gate:** full `-Pci` incl. failsafe, plus the scripted DEV probe pack. Rollback = image.
- **RD-4 Versions:** keep postgresql 42.7.15 and Jackson 2 2.21.9 (`jackson-2-bom.version`). Remove tomcat, netty, httpclient5, httpcore5 and jackson-bom. Spring Cloud import deleted (P0-C). springdoc 3.2.0.
- **RD-5:** Java 21.
- **RD-6:** `restClient` TLS unchanged (`CLIENT` + `NoopHostnameVerifier` + `disableContentCompression()`). SBDEV-4223 owns TLS. The P0-E converter pin is not TLS.

**Decisions that need Nam (r3: the complete list; none is reopened by this plan)**

| # | Decision | When it blocks | Default if no answer |
|---|---|---|---|
| **RD-NEW** | **Six ported classes, not five** (AR-H2): the five date (de)serializers plus `SysvalueMaskingSerializer3`, with a dual annotation on `Sysprop.sysvalue` and the AC-1.17 ArchTest. Without it, SDR returns `los_sysprop` secrets in clear on Boot 4 (a fail-open disclosure). The alternative is a mixin in the SDR override, which is still six behaviours | final plan approval | plan assumes **yes** |
| **D-1** | **Stack disagreement (§3.12 step 2).** If the DEV/UAT/PRD `/config/` `spring.jackson.*` captures differ, which stack's behaviour does the single image reproduce? The others' wire change is recorded in §15.2 | **stops P0-A** (no golden recording) until answered | none: the plan waits | **Resolved 2026-11-27: not needed. DEV, UAT and PRD `/config/` hold the same `spring.jackson.*` keys and values (NON_NULL, adjust-dates true, time-zone UTC).**
| **D-2** | **K2 approval.** K2 widens the `wms-dev-probe` DB allow-list ("not overridable" in `SKILL.md`) to the second tenant's DEV DB, via a dedicated read-only DB role | P1's two-tenant half of the probe | not built; the P1 two-tenant half is dev-infeasible, and AC-1.4 carries it |
| **D-3** | **P4-L opt-in.** A tenant-wide LEGACY flip of `API_TIMESTAMP_FORMAT` on shared DEV, with a 2-min per-replica cache | — | not run; the LEGACY goldens carry it |
| **D-5** | **K4 probe user.** A DEV user holding `wms_admin`, for actuator probes (P8 admin half, metric-name diff) | §5.1 #10 metric-name capture, P8 | P8 admin half dev-infeasible; R5 then relies on devops' panel list only |
| **D-6** | **Does `/token` have external callers** (OMS, integrations)? This sets CR-H2's real-world severity | none (the fix ships either way) | treat it as live |

(D-4, the master-realm K5 credential, is **withdrawn** in r3, per AR2-N-M3.)

**Nam's answers (2026-11-26, at final approval):**
- **Plan approved.** Next: `wms-tdd-gate` for the first actionable criteria.
- **RD-NEW: yes, six ported classes.** This includes `SysvalueMaskingSerializer3`, together with the masking golden, the DEV probe and the ArchTest.
- **D-2: K2 approved.** It uses a dedicated read-only role and is DEV-only.
- **D-3: P4-L is not run.** The LEGACY path is covered by the LEGACY goldens in CI.
- **Nam's answers (2026-11-27):**
  - **D-2: approved** (reconfirmed; K2 stays a dedicated read-only role, DEV-only).
  - **D-5: use `panderson`.** K4 needs no new user. Verified 2026-11-27: `panderson`'s DEV token carries `om1-api:wms_admin`, and `api.sh GET /actuator/metrics` returns 200 with the metric-name list. So the P8 admin half and the §5.1 #10 metric-name capture are **runnable** as `panderson`. K4 reduces to "no kit change".
  - **D-6: no external callers of `/token`.** CR-H2's real-world severity is internal only. The fix (P0-E RestClient pin, AC-0.9) ships unchanged.
- **Still open:**
  - **D-1** blocks P0-A golden recording, and only if the DEV/UAT/PRD captures differ. It is decided after devops supplies the §5.1 #3 capture.

**Open risks**

| # | Risk | Verification | Where |
|---|---|---|---|
| R1 | `/config/` holds keys that fail Boot 4 binding, or values that shape today's SDR wire | §5.1 #3 value capture + poison-key deletion; **r3.4: §3.13 tolerates the captured `adjust-dates…=true` leftover on any stack and fails fast with a named key for any other value** (AC-1.19); P1 DEV boot log; P4 | C1 |
| R2 | RESTEasy 6.2 vs JAX-RS 4.0 | pin 3.1.0; AC-1.10; P10; P-1 | B5 |
| R3 | `typ` other than JWT/absent, or `cnf`-bearing tokens | §5.1 #6; AC-1.7; P2/P3/P11 | M17/b. **Resolved from the jar:** absent is accepted |
| R4 | Hibernate 7: resolver without `MultiTenantConnectionProvider`, `validateExistingCurrentSessions`, `getSingleResult` duplicates, detached cascade, no shared `EntityManager` in JPA 4 | AC-1.4; P-1 + the full IT lane; log grep | §3 / analysis §6.1–6.2 |
| R5 | Hikari 7 / Micrometer 1.17 metric names | §5.1 #8; P8 (K4); AC-1.14 | — |
| R6 | interceptor detection and **order** on Spring 7 | AC-1.9b | M25 |
| R7 | failsafe 3.1.2 / pitest-junit5 1.2.3 under JUnit 6 run zero tests | P-1 + AC-1.1 per lane; PIT smoke | B9/B10 |
| R8 | Flyway 12 reads v11 history; 11 reads 12-written history | AC-1.5; P7; **P-1 spike 12 → 11 `validate` (the only instrument for written rows)**; P13 with its `installed_rank` delta stated | — |
| R9 | ~~OMS outbound mapper~~ **closed** (AR-L7): outbox bodies are `String`s from the `@Primary` Jackson-2 mapper; response reads now go through the P0-E pin | P6 passive | — |
| R10 | Testcontainers 2.0.5 on 3.5 | P0-G alone, else fold | B7 |
| R11 | Jackson-3 defaults beyond SORT/timestamps leak into SDR | `configureForJackson2()` + goldens incl. bare-builder; P4 | §3.7 |
| R12 | `rest.security.enabled` not `true` on a stack | §3.14 startup guard (AC-1.20): the deploy fails loudly instead of depending on the auto-config set; §5.1 #3 capture makes that a no-op | M16 |
| R13 | Boot 4.1.x support window | Nam checks before UAT | analysis §11 #12 |
| R14 | (new) a Jackson-2-only construct appears in an SDR type after this plan | AC-1.17 ArchTest (by name); blind spot: programmatic mixins | §3.11 |
| R15 | (new) excluding `ServletWebSecurityAutoConfiguration` drops `PathPatternRequestMatcher.Builder` customisation | no servlet path in repo; §5.1 #3 checks `/config/`; unit lane + P9 | M1b |

`.omc/plans/open-questions.md` is updated by the orchestrator, not by this planner pass.

---

## 11. Horizontal Scalability Validation

| # | Concern | Verdict | Mitigation / rationale |
|---|---|---|---|
| 1 | In-JVM state | **No** | New beans (advice, customizer, serializers, pin helper) are stateless. Caffeine is unchanged |
| 2 | Connection pool math | **Yes (library)** | Hikari 6.3.3 → 7.0.2 with the same `HikariConfig` values (`TenantDynamicRoutingDataSource.java:192-240`), so `replicas × tenants × maxPoolSize` is unchanged. AC-1.14, P8 |
| 3 | Scheduled jobs | **No (re-verified)** | none added; Spring 7 scheduling API unchanged. `OutboxDispatcherJobUnitTest`, P6 passive, P7 |
| 4 | Long transactions | **No** | no tx boundary change |
| 5 | Request affinity | **No** | stateless JWT |
| 6 | Retry / idempotency | **No** | outbox `FOR UPDATE SKIP LOCKED` unchanged (`OutboxMessageRepository.java:18,56`); the IT lane proves Hibernate 7 mapping |
| 7 | Tenant context | **Yes (re-verify)** | the Hibernate 7 resolver under a tenant switch. AC-1.4 (request + scheduler thread), P1 |
| 8 | Distributed lock correctness | **No (re-verify)** | `LockTimeoutHibernateJpaDialect` and the lock rails are unchanged; IT lane |
| 9 | Cache invalidation | **No** | no write-path change. The `sysprops` 2-min per-replica TTL only matters for opt-in P4-L |
| 10 | External notifications | **No (re-verify)** | after-commit outbox unchanged. Request bodies are `String`; response reads use the P0-E pin (R9 closed) |

**Evidence for the Yes rows:** #2 → `TenantPoolMetricsContextTest`, `TenantPoolMetricsTest`, P8. #7 → `TenantRoutingTwoTenantIT`, P1.

## 12. v2 constraint checklist

| # | Constraint | Verdict | Where |
|---|---|---|---|
| 1 | OSIV disabled | **N/A, re-verified** | no new repository calls; the IT lane exercises Hibernate 7 lazy semantics |
| 2 | Transaction manager | **N/A** | golden seeds use the tenant `JdbcTemplate` inside `tenantTransactionManager` (base class). `TransactionManagerArchTest` |
| 3 | `readOnly=true` | **N/A** | no new service methods |
| 4 | Caffeine invalidation | **N/A** | no new cached types |
| 5 | Micrometer metrics | **Yes** | names may move (R5); §5.1 #8, P8 |
| 6 | Jakarta namespace | **Yes** | EE 10 → 11, compile-proven. JAX-RS pinned down to 3.1.0 (AC-1.10) |
| 7 | H2-compatible test SQL | **Yes** | H2 2.4.240. Golden seed INSERTs use plain ANSI SQL (no `::`, `ON CONFLICT`) |
| 8 | Controller test base | **Yes** | no new endpoints. Goldens run in the `BaseControllerIntegrationTest` lane (the gate-carrying context) |

---

## 13. Layer-2 completeness checklist

| # | Concern | Considered? |
|---|---|---|
| 1 | All callsites enumerated | ✓ §0, r2 additions M1b, M9–M9d, M23c, T17. Exclusions: B8, M14, M18, M20, T7b, T13 |
| 2 | Adjacent shapes | ✓ the Jackson-boundary sweep: 1 databind annotation (control: 35 files with shared annotations), 4 RestClient builders, 2 `JsonNode` reads. M17b sibling. All 19 ProblemDetail sites + the `AuthzDenialWriter` map |
| 3 | Backward compatibility | ✓ §6 + "What does NOT change". Goldens make it a test |
| 4 | Concurrency | ✓ §11 rows 6–8 |
| 5 | Multi-tenant | ✓ AC-1.4, P1, §11 row 7 |
| 6 | Error handling | ✓ advice + error goldens recorded as rendered; no new throw paths |
| 7 | DB verified | ✓ §2.4 (2026-11-26; the Critic re-ran with the same results). Landlord query named, MCP down. `db_verified: true` |
| 7b | Observability | ✓ §5.1 #8/#9b, §7.6, P8 |
| 8 | Rollout / migration | ✓ §8. No Flyway. P13 rehearsal; image-only rollback |
| 9 | Test coverage | ✓ §7.1: 35 ACs (12 + 23; r3.5), each with a real-branch mutation except the AC-0.7 and AC-0.12 measurement gates; §7.2; §7.3 |
| 10 | Cross-version (v1↔v2) | no. v1 is reference-only (memory) and is Boot 2.3.7 |
| 11 | Alternatives | ✓ §9, 12 options |

---

## 14. Pre-mortem (deliberate mode): three failures after the P1 merge to develop/DEV

| # | Scenario | How it shows | Detection | Mitigation in plan |
|---|---|---|---|---|
| F1 | **A Jackson-3 default or path nobody pinned reaches the wire.** E.g. a fourth RestClient read, an SDR entity outside the goldens, a DTO with a Jackson-2 databind annotation added after this plan. Wrong dates, `null`s or a clear-text field; no 5xx | UI symptoms; or a disclosure with no error | P4/P12 byte and mask checks; `HttpMessageNotReadableException` log grep; AC-1.17 ArchTest in CI for annotation drift | P0-E pins every client by rule, not by site. The ArchTest. Goldens incl. the bare-builder variant. Rollback image (P13 proven) |
| F2 | **DEV does not start, or starts with the wrong security chain.** A `/config/` key the capture missed fails binding, `rest.security.enabled` is not `true` (the §3.14 guard refuses; its `IllegalStateException` names the key in the pod log), or a Boot 4 web-security auto-config the exclusions missed builds a second chain → 401/403 storm | crash-loop / 502, or mass 401/403 on DEV | deploy health; `Failed to bind` in the pod log; P2/P9; 401/403 rate vs §5.1 #9b | §5.1 #3 value capture; AC-0.2(c) proves only app chains with only main exclusions; P13 rehearsal means rollback is one image redeploy |
| F3 | **A tenant-level outage.** (a) A realm emits a non-JWT `typ` or `cnf` tokens → that tenant 401s. (b) The Hibernate 7 session caches a tenant across a switch → cross-tenant reads | (a) 401 `invalid_token` burst for one tenant; (b) wrong rows (P1) | `invalid_token` rate; P2/P3; P1 cache-warm compare; AC-1.4 in CI | §5.1 #6 header decode; AC-1.7 pins the 7.1.3 policy from the jar; AC-1.4 mutation on the routing key; rollback image |
| F4 (r3, CR2 optional) | **A Phase 0 PR itself changes a 3.5 wire on a path the goldens miss.** E.g. P0-E's pin on a RestClient read, or P0-H moving a value into `jsonCustomizer` that differs subtly from the property binding | a DEV-only symptom after a P0 merge, before any Boot 4 code exists | P4/P12 re-run after P0-E and P0-H deploy to DEV (cheap, read-only); AC-0.11 bare == full; `JacksonConfigKeyGuard` WARN absent | each P0 PR is a plain `git revert` (with the P0-H exception, §5.1 #4); goldens unchanged is the merge gate for every P0 PR |

---

## 15. Acceptance & Implementation

### 15.1 Acceptance script
**None.** Every invariant is a JUnit/IT assertion (§7.1) or a scripted probe (§7.3). The `/config/` contents are a devops capture pasted on the ticket.

### 15.2 Golden-diff register (deliberate wire changes)
Empty at r2. Any P1 golden change is added here with: file, before/after excerpt, reason, owner OK.

| # | File(s) | Change | Reason | Owner OK |
|---|---|---|---|---|
| G-1 | none re-recorded; fixture **input**: `golden/WireGoldenFixture.java` | the fixture's `ProblemDetail` sets `type=about:blank` explicitly | Framework 7 no longer defaults `ProblemDetail.type`, and the fixture builds a raw `ProblemDetail` that never passes `ProblemDetailTypeDefaultAdvice` (P0-D). Without the edit, 6 goldens (`mvc-fixture-*`, `sdr-fixture-*`, `sdr-fixture-*-bare`) differ only by the missing `type`. Real HTTP bodies keep `"type":"about:blank"` through the advice, graded by AC-0.3 `ProblemDetailTypeDefaultAdviceUnitTest#realProblemDetailWithNullTypeIsDefaulted` and the `error-*` goldens (m32 on P1: advice removed → 6 `error-*` red) | option A, 2026-11-29 (P1 D1) |

### 15.3 Recommended OMC composition

| Aspect | Value | Rationale |
|---|---|---|
| Tier | T3 | platform major; authz, tenancy, wire |
| Pre-draft | analysis + trial done; P-1 spike | — |
| Plan review | ralplan Architect + Critic (r1 done, this is r2) | T3 |
| Implementation | P0: one `executor` per PR, separate worktrees (memory: never share). P1: `ralph` to `-Pci` green | — |
| Verification | the floor: DB query (§2.4) · failing test first (`wms-tdd-gate` encodes §7.1) · mutation per §7.1 · independent review · full suite vs §5.1 #9a. `verifier` lane on P1 | always |
| Code review | 1 `code-reviewer` lane per P0 PR, 4 on P1, each writing its report to a file | memory: an idle lane is not a pass |
| Commit | `git-master` on P1 (pom · moves · Jackson-3 SDR + masking · tests · T11) | — |

---

## 16. Round-1 review dispositions

"Changed" = the plan text changed to adopt the finding (possibly with a sub-point rejected, noted). "Rejected" = the finding's conclusion is not adopted, with evidence.

| ID | Finding (short) | Disposition | Where |
|---|---|---|---|
| AR-H1 | `preferred-json-mapper` cannot route MVC; Jackson 3 wins; §2.1 wrong | **Changed.** Code pin, both lines, in P0-E; §2.1 corrected; property dropped; AC-1.2/AC-0.8 mutation rewritten. Verified: `@EnableWebMvc` `WebConfigurer.java:41`; `DefaultBuilder` branch order (javap); `MappingJackson2HttpMessageConverter()` → `Jackson2ObjectMapperBuilder.json()` (javap) | §0 M9, §2.1, §3.5, §7.1 AC-0.8 |
| AR-H2 | `Sysprop` mask lost on SDR | **Changed.** Twin serializer, dual annotation, golden, P12, ArchTest, RD-NEW. Verified: `Sysprop.java:7,25`, `SyspropRepository.java:15`, 1 databind-annotation import in `src/main` | §0 M23c, §3.7(4), §3.11, AC-0.5(iv), AC-1.17/18, P12, §10 |
| AR-H3 | `jackson2` crashes 3.5 at startup | **Changed.** Property removed everywhere; Phase 1 needs no `/config/` key. Verified: 3.5.16 `OnPreferredJsonMapperCondition` offset 24 `JsonMapper.valueOf` | §3.7(3), §5.1 #3, §8 |
| AR-M1 | goldens grade test-profile config | **Changed.** Bare-builder golden (P0) + config-independence test (P1); customizer values from the devops capture | §3.4, §3.7(2), AC-1.3 |
| AR-M2 | rollback never rehearsed | **Changed.** P13 | §7.3, §8 |
| AR-M3 | twins dead; AC-0.6 measures the wrong mapper | **Changed.** Twins dropped; AC-0.6 re-pointed with code mutations | §3.6, AC-0.6 |
| AR-L1 | `typ` resolved from jar | **Changed.** Pinned; x5t noted. Verified: `JwtTypeValidator.jwt()` `ldc "JWT"`, `setAllowEmpty(true)` | AC-1.7, R3 |
| AR-L2 | SORT settled via `configureForJackson2` | **Changed.** Used in code, with the timestamp re-disable. Verified: SORT at offset 176; Boot 3.5 featureDefaults `iconst_0` ×2 | §3.7(2) |
| AR-L3 | churn metric misleading | **Changed.** Restated (verified: 1,129 / 184 first-parent; 7 d 10, 14 d 18) | RALPLAN-DR, §9 |
| AR-L4 | problemdetails property inert | **Changed.** P6r + §3.2 + error goldens "as rendered" | §0 P6r, §3.2 |
| AR-L5 | `/v3/client` ambiguous | **Changed.** `/v3/client/allClients` + handler assert | §3.4 |
| AR-L6 | converter order XML/JSON | **Changed.** Browser-Accept golden | §3.4, §6 |
| AR-L7 | R9 closable | **Changed.** R9 closed | §10 |
| AR-L8 | interceptor order not asserted | **Changed.** AC-1.9b order + swap mutation (existing `ReplenishorderSdrTripwireContextTest` included) | AC-1.9b |
| AR-T-B | fold P0-3/5/7 | **Changed.** P0-C bundle | §3.3 |
| CR-H1 | = AR-H1 + identity test + TokenController golden | **Changed.** Identity test (AC-0.8). *Sub-point rejected:* "`getObjectMapper()` isSameAs `@Primary`" is false on 3.5 too (AR-H1); the test asserts module/mixin/inclusion instead. The TokenController output is covered by AC-0.9 + P14 rather than an MVC golden (its body is Keycloak's, not ours) | §3.5, AC-0.8/0.9 |
| CR-H2 | RestClient on Jackson 3; `JsonNode` reads | **Changed.** §0 rows M9b–d; P0-E pin on all 4 builders; real-client tests; P9/P14. *Sub-point rejected:* `withJsonConverter(new …(primaryMapper))`, because parity with 3.5 is the default-built converter, not `@Primary` | §0, §3.5, AC-0.9, P14 |
| CR-M-A | runtime depends on `/config/` | **Changed.** No P1 keys; values captured; tracing handled by absence (AC-1.6b) | §5.1 #3, §3.7, P4r |
| CR-M1 | goldens non-deterministic | **Changed.** SQL seeds (auditing bypass), UTC argLine, ids/ETag/links, ordering, exact URLs, error normalization | §3.4 rules 1–7 |
| CR-M2 | SDR goldens pin `LocalDateTime` only | **Changed.** SDR-mapper fixture with all types + read round-trip; per-serializer mutations | §3.4, AC-0.5(ii–iii) |
| CR-M3 | `ServletWebSecurityAutoConfiguration` unexcluded | **Changed.** Excluded in main and tests; not `SecurityFilterAutoConfiguration`; AC-0.2(c). Verified: class in `spring-boot-security-4.1.3.jar`; app `@EnableWebSecurity` | §3.1, AC-0.1/0.2 |
| CR-M4 | mutations that cannot fire | **Changed.** Every AC has a real-branch mutation; AC-1.4 routes the key; AC-1.5 dummy migration; AC-1.7 removes the validator; AC-1.9 literals; AC-0.4 on P0-C + P1 | §7.1 |
| CR-M5 | probe pack not runnable on the kit | **Changed.** Rows adapted; kit extensions K1–K5 as prereqs; dev-infeasible with reasons; P6 passive; P10 snapshot; P4-L TTL (2 min, `CacheConfig.java:36`) and opt-in. Verified: `env.sh:11`, `api.sh:34,37`, `token.sh:9-12` | §5.1 #11, §7.3 |
| CR-M6 | IT lane late | **Changed.** P-1 spike, ~1 d | §3.0 |
| CR-M7 | framework ProblemDetail mis-modelled | **Changed.** (= AR-L4) | §0 M23, §3.2 |
| CR-L1 | `typ` from jar + x5t | **Changed.** (= AR-L1) | AC-1.7 |
| CR-L2 | 3.5 "binds, does not reject" `jackson2` | **Rejected with evidence.** It binds as a String, but `OnPreferredJsonMapperCondition` then calls an unguarded `JsonMapper.valueOf("JACKSON2")` (3.5.16 javap offset 24) during condition evaluation → `IllegalArgumentException` at startup (AR-H3). Moot anyway: the key is removed | §3.7(3) |
| CR-L3 | number drift | **Changed.** AC totals restated (9 + 20). *Sub-point rejected:* "trial = 34 modified": measured `git status --porcelain` = 35 (pom, 8 main Java, main props, 22 test Java, 3 test props) | §1, §7.1 |
| CR-L4 | twins dead config | **Changed.** (= AR-M3) | §3.6 |
| CR-L5 | section order, per-phase blocks, baselines | **Changed.** Feature-plan order (1–10 then checklists); §5.2 Goal/Testing/Risk/Branch/Effort table; §5.1 #9b baselines; metric-name-agnostic watch | whole doc, §5.2, §7.6 |
| CR-L6 | AC-0.2 set unnamed; integration profile has `rest.security.enabled=false` | **Changed.** Three named cases, literal sets recorded on 3.5 | AC-0.2 **r3.5:** on 4.x the two resource-server names in both profiles' `spring.autoconfigure.exclude` have no module on the classpath; see the AC-0.1 note |
| CR "missing" | Phase-0 rollback note | **Changed.** | §5.1 #4, §8 |
| Coordinator #10 | fact fixes | **Changed.** churn, `typ`, SORT, R9, AC-1.9b, XML/JSON, counts, order | as above |

**Critic open questions (unscored):**
- Q1 (context MVC date test in the unit lane): UNVERIFIED; P0-A adds one regardless.
- Q2 (Hibernate 7 resolver without a connection provider): R4 / AC-1.4 / P-1.
- Q3 (`/token` callers): D-6 for Nam (renumbered in r3).
- Q4 (Jackson-3 XML/Smile/CBOR shadowing): the pin touches JSON only, and the browser-Accept golden pins negotiation.
- Q5 (`typ`): §5.1 #6.

**Counts:** 33 rows. They cover the 30 scored findings (Architect 14, Critic 16), the Architect's T-B trade-off, and 2 process rows (CR "missing", coordinator fact fixes). **Changed: 32 · Rejected-with-evidence: 1** (CR-L2). 3 sub-points are rejected inside changed rows (CR-H1 isSameAs, CR-H2 primaryMapper, CR-L3 count).

---

## 17. ADR

- **Decision.** Migrate `wms2-api` from Boot 3.5.16 to **4.1.3 on Java 21** in three steps:
  1. **P-1:** an IT-lane spike first.
  2. **Phase 0:** seven PRs on 3.5.16, each a measured no-op on the wire: goldens (recorded on config aligned with production), exclusions by name, the inert bundle, ProblemDetail type, **Jackson-2 converter pins for MVC and all RestClients**, adjust-dates key deletion, and **Jackson config moved into code with a leftover-key guard** (§3.12).
  3. **Phase 1:** a minimal bump with SDR on a Jackson-3 port of six classes, all configured in code.
- **Drivers.**
  - Under `@EnableWebMvc`, Framework 7 makes Jackson 3 the default writer and reader for MVC and RestClient, so Boot's property routing cannot help.
  - SDR is Jackson-3-only, and Jackson-2-only annotations (the secret mask) silently stop applying.
  - Deployed stacks never read the jar's properties.
  - The IT lane is unproved.
  - 3.5 is past OSS end-of-life with CRITICAL residuals.
- **Alternatives.** Jackson 3 now; pause; long branch; Boot 4.2; property routing (r1); `ServerBuilder`-only pin; per-site String parsing; masking mixin; `use-jackson2-defaults`; twins; finer P0 slicing (§9).
- **Why chosen.**
  - It is the only shape where every risky behaviour is measured on the old stack first.
  - The converter that writes MVC and RestClient JSON is fixed in code before the bump, so the bump PR cannot change it.
  - The image carries all its Boot 4 behaviour, so rollback is a rehearsed image redeploy.
- **Consequences.**
  - Two Jackson stacks until Phase 2, on hooks Framework 7 already deprecates: `extendMessageConverters` and `RestClient.Builder.messageConverters(Consumer)`.
  - Dual annotations on `Sysprop`, guarded by an ArchTest.
  - JAX-RS pinned below the managed version.
  - The 3.5 halves of the exclusion lists remain until Phase 2.
  - A kit extension backlog (K1–K4, K6; K5 dropped in r3) for full DEV coverage. K2 needs Nam's approval (D-2).
- **Follow-ups (Phase 2+; proposed, not filed — T3 ticket policy):**
  - Jackson 3 for MVC and RestClient via `configureMessageConverters(ServerBuilder/ClientBuilder)`, then delete `jsonCustomizer`, the pin helper and the Jackson-2 twins;
  - `UNPROCESSABLE_CONTENT` (17 sites); `GenericJacksonJsonRedisSerializer`;
  - Testcontainers `PostgreSQLContainer` (50 files); `RestTemplate` in `KeycloakPasswordVerifier:326`;
  - remove the 3.5 halves; keycloak `admin-client-jackson3` + unpin JAX-RS;
  - Boot 4.2 evaluation; TLS (SBDEV-4223).

---

## 18. Round-2 review dispositions (r3 delta)

Sources: `.omc/research/SBDEV-3172-review-critic-r2.md` (CR2) and `.omc/research/SBDEV-3172-review-architect-r2.md` (AR2). Every claim relied on was re-checked on 2026-11-26 against `origin/develop` `1b275fa6`, the jars (javap, JDK 21.0.11) or a read-only DEV query.

| ID | Finding (short) | Disposition | Evidence I checked | Where |
|---|---|---|---|---|
| CR2-N-1 | AC-0.2 mutations cannot fire (Boot's default chain backs off when any chain exists) | **Changed.** (a) is now asserted empty, and its mutations target the test-profile `SecurityAutoConfiguration` (3.5) or `ServletWebSecurityAutoConfiguration` (4.x) entry. (c) is now asserted via `ConditionEvaluationReport` exclusions plus the absence of a Boot-defined `PathPatternRequestMatcher.Builder` | `ServletWebSecurityAutoConfiguration$SecurityFilterChainConfiguration` → `@ConditionalOnDefaultServletWebSecurity`; `$PathPatternRequestMatcherBuilderConfiguration.pathPatternRequestMatcherBuilder(DispatcherServletPath)` returns `PathPatternRequestMatcher$Builder` (javap). In the integration profile both the app chain and the landlord chain are `@ConditionalOnProperty(rest.security.enabled=true)` and the profile sets `false` (`application-integration.properties:60`), so the mutation exposes Boot's chain | AC-0.2 |
| CR2-N-2 | No "tenant JdbcTemplate"; seed transaction unspecified; allClients caller unspecified | **Changed.** `new JdbcTemplate(tenantDynamicRoutingDataSource)` + `hasResource` assertion; dedicated context; `@WithMockUser` + real `WEB_UI_VIEW_CLIENT` grant inserted in-tx; seed-isolation mutation | `TestDatabaseConfig.java:46-47` (only `JdbcTemplate`, landlord), `:50-69` (mocked routing DS); `BaseIntegrationTest.java:32`; `ClientController.java:313-329`; `FunctionGuardInterceptor.java:279-289`; `ClientControllerLegacyIntegrationTest` grant block and its MERGE+commit leak | §3.4 rules 1, 1a, 1b; AC-0.5(vi) |
| CR2-N-3 | Constant selection breaks if stacks disagree; AC-1.2 and AC-1.3 can contradict; oracle unnamed; other captured keys vs `configureForJackson2()` | **Changed.** §3.12 rule set: capture is a P0-A prerequisite; **STOP → D-1** on disagreement; test profile aligned before recording; oracle named `sdr-fixture-*.json`; every captured value moved into code and applied after `configureForJackson2()` | §3.12; AC-1.3; AC-0.11 | §3.12, §5.1 #3, AC-1.3 |
| CR2-N-4 | P14 password in argv; P3(a) needs an alternate header file; P9 never reaches the RestClient read | **Changed.** P14 uses K6 (stdin body + builtin-only `form-from-cred.sh`), else dev-infeasible with AC-0.9 as the instrument. P3(a) tampers `$HDR_FILE` in place and then refreshes the token (no kit change). P9's RestClient half is dev-infeasible, with AC-0.9 as the instrument | `api.sh:14` `B=${3-}`, `:20`, `:34,37`; `env.sh:56`; `PlatformVersionCacheService.java:57,114,137` | §5.1 #11, §7.3 P3/P9/P14 |
| CR2-L-1 | `search/findByGroup` is wrong | **Changed** → `findByGroupname?groupName=` (DEV group `Backend`, 46 rows) | `SyspropRepository.java:22-23`; DEV query | §3.4, P12 |
| CR2-L-2 | UTC flag missing from PIT `jvmArgs` | **Changed** | `pom.xml:597-605` `parseSurefireConfig=false` + own `<jvmArgs>` | §0 B12, §4 |
| CR2-L-3 | K1–K5 absent from §4/§5.2; K2 needs approval | **Changed.** Kit row in §4 and §5.2; K2 = Nam approval (D-2); K5 dropped | `SKILL.md` "not overridable" (per CR2) | §4, §5.1 #11, §5.2, §10 |
| CR2-L-4 | Browser-Accept outcome undecided | **Changed.** Decided: any P1 diff is a defect fixed in the pin, not a register entry. Also moved to a route without `produces`, because `allClients` forces JSON | `ClientController.java:326` `produces = "application/json"` | §3.4, §6 |
| CR2-L-5 | `allClients` throws on zero rows | **Changed.** Pre-count via the repository before seeding; the endpoint is never called at 0 | `ClientController.java:328-329` `PageRequest.of(0, count.intValue(), …)` | §3.4 rule 4 |
| AR2-N-M1 | Two truths: test-profile goldens vs code constants from prod | **Changed** (merged into the §3.12 rule set with CR2-N-3) | as CR2-N-3 | §3.12 |
| AR2-N-M2 | Poison-key rule covers one key; image-only rollback needs a general rule; leftover keys perturb SDR | **Changed.** Per-key rule (default → delete in P0; non-default → code in P0-H, then delete; never at P1 time); a stack holds no `spring.jackson*` key before a P1 image (relaxed r3.4, §3.12 step 4: the three captured pairs are tolerated); `JacksonConfigKeyGuard` WARN; the SDR override runs after Boot's property customizer | Boot 3.5 `featureDefaults` (javap) | §3.12, §5.1 #3/#4, §8, AC-0.10 |
| AR2-N-M3 | K5 master-realm credential is a high-value secret and would not test P11 anyway | **Changed.** K5 dropped; no Keycloak-wide credential in the kit. P11 is carried by the existing real-Tomcat `RequestHeaderSizeTest` (`floorAcceptsAFortyRealmToken`), plus optional passive DEV observation. *Sub-point not adopted:* AR2 suggested a new MockMvc ~20 KB header case. MockMvc never goes through Tomcat's header limit, so it cannot test the floor. The existing real-Tomcat test is the right instrument and already sends a ~40-realm token | `RequestHeaderSizeTest` (`TomcatServletWebServerFactory`, `java.net.http.HttpClient`, tests at `:63-87`) | §5.1 #7/#11, AC-1.15, P11 |
| AR2-N-L1 | Pin's MVC mapper lacks the `ApplicationContext` (`SpringHandlerInstantiator`) | **Changed.** `pin(list, ctx)` overload for MVC + identity assertion | per AR2 javap of 6.2.19 `addDefaultHttpMessageConverters` (offsets 237–258) | §3.5, AC-0.8 |
| AR2-N-L2 | `configureForJackson2()` disables `DETECT_PARAMETER_NAMES` | **Changed.** Re-enabled for parity + asserted + mutation | AR2 javap list | §3.7 step 2, AC-1.3 |
| AR2-N-L3 | A `JsonMapperBuilderCustomizer` bean also configures Boot's global `JsonMapper` | **Changed.** Moved to `RestConfiguration.configureJacksonObjectMapper(MapperBuilder)`; scope asserted | SDR 5.1.3 `RepositoryRestConfigurer.configureJacksonObjectMapper(tools.jackson…MapperBuilder)` (javap) | §3.7 step 2, AC-1.3 |
| AR2-N-L4 | P13's Flyway half is probably empty | **Changed.** P13 records `max(installed_rank)` before and after and states when the half was not exercised; the spike adds a 12 → 11 `validate` cross-check | DEV 56/56, no pending migration (§2.4) | §3.0 step 5, P13, R8 |
| AR2-N-L5 | The spike's reds are mostly known | **Changed.** Pre-classified (i)–(iv); they do not trigger a revision; isolated IT DB | the trial diff lacks the r2/r3 fixes | §3.0 |
| AR2-N-L6 | K2 read-only via `SET` is advisory | **Changed.** A dedicated read-only DB role | — | §5.1 #11 |

**Counts:** 18 findings (CR2: 4 Medium + 5 Low; AR2: 3 Medium + 6 Low). **Changed: 18 · Rejected-with-evidence: 0.** One sub-point inside a changed row is not adopted, with evidence: AR2-N-M3's MockMvc header case, replaced by the existing real-Tomcat test. CR2's optional fourth pre-mortem scenario is also added (F4).

### 18.1 r3 scoped-check dispositions (r3.1)

Source: `.omc/research/SBDEV-3172-review-critic-r3-scoped.md`. The changes are limited to these four items.

| ID | Finding (short) | Disposition | Evidence I checked | Where |
|---|---|---|---|---|
| S-1 (Medium) | P3(a): `api.sh` auto-refreshes and retries after a 401, so the probe ends at 200 / exit 0. Flipping the last signature character may only touch padding bits | **Changed.** Tamper a character in the **middle** of the signature segment. New kit extension **K7 `WMS_DEV_NO_REFRESH=1`** (no retry after a 401), so the probe expects exit 1 + `HTTP 401`. Without K7 the row is dev-infeasible, with AC-1.7 as the instrument | `api.sh:41-45` (`if [ "$CODE" = 401 ] … token.sh … OUT=$(call)`) | §7.3 P3; §5.1 #11 (K7); §4 kit row; §5.2 kit row |
| S-2 (Low) | `hasResource(tenantDynamicRoutingDataSource)` cannot go red when the template is swapped | **Changed.** The assertion is now `hasResource(seedTemplate.getDataSource())`. Mutation: seed through the landlord `JdbcTemplate` → red | `TestDatabaseConfig.java:46-47` (landlord template) | §3.4 rule 1; AC-0.5(vi) |
| S-3 (Low) | `api.sh`'s trailing `HTTP <code>` line breaks the `\| jq` pipes in P12/P14 | **Changed.** P12 strips the line with `sed '$d'` (the body is masked). P14 uses `WMS_DEV_OUT` to a mode-600 `mktemp` file in the kit's mode-700 state dir, deleted by `trap` (the body holds a live token) | `api.sh` `-w '\nHTTP %{http_code}\n'` (`:33,36`); `WMS_DEV_OUT` → `-o` (`:21`) | §7.3 P12, P14 |
| S-4 (Low) | Aligning the test profile could turn other tests red, and those reds might get "fixed" by editing tests | **Changed.** Explicit step: after alignment and before recording, run the full suite against the baseline. Any new red → D-1 for Nam, never a test edit. Added as the AC-0.12 gate | — | §3.4 rule 0 (step 0b); §3.12 step 3; AC-0.12 |

**Counts (r3.1):** 4 findings. **Changed: 4 · Rejected-with-evidence: 0.**

## Implementation Status

**2026-11-27: Phase 0 merged into develop (`wms-merge`), in this order.** Every PR after the first was re-graded by the PR check (`mvn clean verify -Pci`) on its head with the then-current develop merged in. Each merge was pinned to its graded head with `merge-one.sh`.

| Order | PR | Graded head | Merge commit | Grading run |
|---|---|---|---|---|
| 1 | #700 P0-H | 9c6e4a84 (base 1b275fa6, unmoved) | 2236a0b7 | 46036712938 |
| 2 | #699 P0-F | cbdd2c2d (= dfebdccd + develop) | 6c831193 | 46056981493 |
| 3 | #695 P0-B | 1cbf80bd | 67c325b4 | 46060329519 |
| 4 | #697 P0-D | c26c4121 | 761f4d52 | 46063816563 |
| 5 | #696 P0-C | 390ae094 | 88f5a2d6 | 46067149339 |
| 6 | #698 P0-E | f373aabf | 9dea27a3 | 46069922789 |

- **One semantic conflict, P0-D × P0-E. Both PRs were green alone, and together they did not compile.** It was caught before either merged, by a local combined trial (all six merged, `-Pci`). P0-E changed `WebConfigurer`'s constructor to `(resolver, ApplicationContext)`. P0-D's new `ProblemDetailTypeDefaultAdviceWiringTest:59` called the 1-arg form.
  - **Resolution:** the test passes `null`, as P0-E's other test callers do, because the context is read only in `extendMessageConverters`. The fix is folded into P0-E's re-grade merge `fbe9444a`, so no commit on develop fails to compile.
  - **Review:** `.omc/research/SBDEV-3172-review-merge-p0e.md`, APPROVE (L1 + N1 closed by folding the fix in). The N2 javadoc follow-up `5f73ea48` is reviewed in `rereview-merge-p0e.md` (APPROVE, 0 findings after round 2).
  - **Targeted run:** 145/0/0 across the 5 affected classes.
- **Combined trial:** `9c733c20` (all six plus the resolution): surefire 10,912/0/1, failsafe 1,389/0/22. #698's final tree equals this trial plus 3 javadoc lines (`git diff 9c733c20 f373aabf`).
- **Dev deploy (`post-merge-verify.sh --wait-run --wait-deploy`):** #700 → `develop-2236a0b7`, #699 → `develop-6c831193`, #695 → `develop-67c325b4`, #697 → `develop-761f4d52`, #696 → `develop-88f5a2d6`, #698 → `develop-9dea27a3`. Every proof is ALL PROVEN: merge and head on develop, marker present, develop push run test+build success, and DEV serving a build that contains the merge. DEV booted with the P0-B by-name exclusions and the P0-H guard.
- **DEV probe on `develop-9dea27a3` (2026-11-27, read-only, as `panderson`):** P2, P4, P7, P8 (admin half, now runnable per D-5), P9 and P12 pass, as do the Phase 0 checks: the security chains (P0-B), MVC JSON shape (P0-E), ProblemDetail `about:blank` (P0-D) and the `bulkEditUsers` error path (P0-C). P0-H's boot-log WARN ✅ (Nam's `docker logs` grep, boot 22:15:13): one WARN per key, after Flyway (4 DBs, 0 applied, 0 failures). **DEV `/config/application-v2.properties` holds 3 keys:** `spring.jackson.default-property-inclusion`, `spring.jackson.deserialization.adjust-dates-to-context-time-zone`, `spring.jackson.time-zone`. **§5.1 #3, DEV half (values from Nam, 2026-11-27):** `default-property-inclusion=NON_NULL`, `deserialization.adjust-dates-to-context-time-zone=true`, `time-zone=UTC`. These equal the jar's own `src/main/resources/application.properties` (:20 NON_NULL, :190 UTC); adjust-dates `true` is Jackson's default (delete-only, as #700 did in the repo). `time-zone=UTC` is also set in code by `WebConfigurer`'s builder customizer (`builder.timeZone(UTC)`, :118). NON_NULL is in code for the app mapper (:89) and the MVC converter (:140) but **not** in the builder customizer, so P0-H must carry it for builder-built mappers (SDR). ⚠ **Test-profile mismatch:** `src/test/resources/application.properties:122` has `spring.jackson.time-zone=America/New_York` vs production `UTC`; P0-A's alignment changes it and the AC-0.12 full-suite gate decides whether anything was masked. **UAT and PRD hold the same three keys and values (Nam, 2026-11-27): the stacks agree, so D-1 is not needed and P0-A is unblocked.** **P0-A started 2026-11-27** on `chore/SBDEV-3172-p0-golden`: alignment-only commit `92cf4959` (test `spring.jackson.time-zone` America/New_York → UTC; `-Duser.timezone=UTC` in surefire/failsafe argLine and PIT jvmArgs). **AC-0.12 gate:** `mvn -o clean verify -Pci` on 92cf4959 alone → surefire 10912/0/0/1, failsafe 1389/0/0/22, identical to the develop 9dea27a3 baseline (run 46072458517): **no new red**, so recording may proceed. Log `.omc/logs/p0a/gate.log`. **P0-A merged 2026-11-28 as `6f7d5f7d`** (wms-merge, pinned to graded head `e5918dc6`; develop run 46158351225 test+build success; DEV serves `develop-6f7d5f7d`; post-merge-verify ALL PROVEN). PR [#701](https://github.com/SiteBossInc/wms2-api/pull/701) opened 2026-11-28; PR CI run 46153993353 on head `e5918dc6` green: surefire 10952/0/0/1 (10943 + 9 `GoldenJsonUnitTest`), failsafe 1390/0/0/22.** Implemented 2026-11-27: `92cf4959` → `224b03a2` (29 goldens) → `dacf34fa` (tests) → `378b41d7` + `e5918dc6` (review fixes). Full `-Pci` on `378b41d7`: surefire 10943/0/0/1, failsafe 1390/0/0/22; `e5918dc6` targeted 1145/0 + failsafe 2/0. Mutations i, iii-d, iv, vi and the probe/sort controls red; ii and iii-a..c red only on `-bare` (→ r3.2 plan correction, §3.7 step 5, AC-0.5, AC-0.11, AC-1.3). Reviews: round 1 APPROVE M1/L8/n5, round 2 APPROVE L2/n3, round 3 APPROVE n1, all fixed (`.omc/research/SBDEV-3172-{review,rereview,rereview2}-p0a.md`; implementation `.omc/research/SBDEV-3172-p0a-implementation.md`). 3.5 wire facts recorded: Page wrapper key order varies per JVM run; MVC BigDecimal exponent form vs SDR plain; advice bodies nest `properties`; browser Accept on a no-`produces` route → `application/xhtml+xml` XML; SDR items `Content-Type: application/json`; 35 exported resources / 141 searches. The RestClient rows are carried by AC-0.9. Results: `.omc/research/SBDEV-3172-dev-probe-p0.md`. The captures in `.omc/research/SBDEV-3172-dev-capture-p0/` **are the §5.1 #10 baseline** for Phase 1.
- **P0-H merged 2026-11-28 as `cee36b3c`** (pinned to graded head `6d6850d2`; develop run 46171915424 test+build success; DEV serves `develop-cee36b3c`; post-merge-verify ALL PROVEN). PR [#702](https://github.com/SiteBossInc/wms2-api/pull/702) opened 2026-11-28 (PR CI run 46169707874 on `6d6850d2` green: 10963/0/0/1, 1390/0/0/22), branch `chore/SBDEV-3172-p0h-jackson-values-in-code`. `ca318c97` (`golden:` NON_NULL into `jsonCustomizer`, `WmsSdrJacksonSettings`, AC-0.11 `sdrShapedEqualsFull`, `-bare` re-recorded: only `,"absent":null` removed), `13692437` (both keys deleted from main+test properties; test-lane guard WARNs 134 → 0), `6d6850d2` (review fixes). Full `-Pci` green on each commit alone (last: 10963/0/0/1, 1390/0/0/22). Only `default-property-inclusion` was a true move; `time-zone` was a redundant default. Builder consumers on 3.5: SDR mapper + Boot's unused XML converter. Reviews: round 1 APPROVE M1/L7/n6, round 2 APPROVE L1/n3, all fixed (plan r3.3: AC-1.3b scalar scope, AC-0.11 build order, P3r, §4, §5.1 #4). Reports `.omc/research/SBDEV-3172-{p0h-implementation,review-p0h,rereview-p0h}.md`.
- **Ticket:** SBDEV-3172 stays `in development` (programme ticket). Next: D-1 capture from devops; delete the adjust-dates key from each stack's `/config/` (not a P1 blocker, r3.4); probe kit K1–K3, K6, K7 (K4 = `panderson`, no change); then Phase 1.

**2026-11-27 (earlier): Phase 0, six PRs open into develop** (base `1b275fa657`; no shared files).

| PR | Branch | Head | Local evidence |
|---|---|---|---|
| #695 P0-B | chore/SBDEV-3172-p0-autoconfig-exclude | 2048f741 | unit 10,860/0/1 @c8e9e255; 4 mutants + name-typo mutants red |
| #696 P0-C | chore/SBDEV-3172-p0-inert-bundle | 3d3cb916 | unit 10,857/0/1 @98db29d1; dependency:list byte-identical |
| #697 P0-D | chore/SBDEV-3172-p0-problemdetail-type | 49566a81 | unit 10,866/0/1 @100b6fbb; PIT 5/5; wiring + registration pin |
| #698 P0-E | chore/SBDEV-3172-p0-jackson2-pin | d85b94bd | -Pci @df2c83cb surefire 10,868/0/1, failsafe 1,389/0/22; PIT 7/7; RestClient contract |
| #699 P0-F | chore/SBDEV-3172-p0-jackson-keys | dfebdccd | unit 10,858/0/1 @5e2210c3 |
| #700 P0-H | chore/SBDEV-3172-p0-jackson-config-in-code | 9c6e4a84 | unit 10,874/0/1 @6608a734; PIT 9/9 + 6 hand mutants; 28-spelling differential |

- **Owner decisions (2026-11-27).** P0-H's guard ships ahead of the config-in-code move (review M-2). On DEV it reveals the `/config/` Jackson keys. P0-E merges without the P0-A goldens (review M1).
- **Landmines found during implementation:**
  - The P0-H env-var prefix was missing its trailing `_`, so `SPRING_JACKSON2X_*` matched.
  - The excluded names are strings, so a typo fails silently. P0-B now has a test that each name resolves on the running Boot line.
  - On 3.5 the MVC loop met Spring Data's read-only projecting converter. P0-E's loop now selects only a converter that writes.
  - The AC-0.2 mutations had to drop the name from `StartApplication` too.
- **Review artefacts** are in `.omc/research/SBDEV-3172-{gate,impl,review,rereview}-p0*.md`, `review-fixbatch.md`, `review-final.md` and `review-last.md`.
- **r3.4 (2026-11-29, Nam):** Phase 1 gains §3.13, a Boot 4 `EnvironmentPostProcessor` that hides a leftover `/config/` `spring.jackson.deserialization.adjust-dates-to-context-time-zone=true` (WARN) and fails fast, naming the key, on any other value or on a source it cannot wrap. AC-1.19 added (control: unregister it → `Failed to bind`). §3.12 step 4 and §5.1 #3/#4 relaxed: the three captured `spring.jackson*` pairs at their captured values no longer block a stack's Phase 1 image; devops' deletion stays open on its own schedule. Updated: P1r, §3.8, §3.12 steps 4–6, §4, §7.1 totals (Phase 1 = 22 ACs), §7.6, R1. Pre-edit copy: scratchpad `plan-before-r34.md`. **Review (critic, `.omc/research/SBDEV-3172-review-r34.md`): REVISE, H0/M4/L7/n4, premise proven by executing Boot 4.1.3's binder on the real jars. All fixed in r3.4:** M1 skip the attached `configurationProperties` source; M2 fixture via config data + order mutant; M3 refusal asserts the class's own exception; M4 `@TempDir` fixture + own `SpringApplicationBuilder` per case; L1 FQN + order fixed; L2 bracket spellings; L3 migrator reason; L4 stale text (§0 p3, §5.1 #3, §8, AR2-N-M2, status); L5 guard WARN text in P1; L6 `OriginLookup` wrapper; L7 §5.1 #12 removal trigger; n1–n3 in §3.13 steps 3/5. Open Q1 → §3.13 P1 check; open Q2 declined with reason. **Re-review (`.omc/research/SBDEV-3172-rereview-r34.md`): REVISE, M1/L3/n3 new, all fixed:** N1 fixture as `application.properties` via a command-line `additional-location`, every case booted through the builder with a fixture-loaded assertion and an unregister control on `leftoverKeysKeepSdrWire`; N2/N4 detection on Boot's normalised names; N3 global-mapper question closed (`isolated-json-mapper` defaults true); nits: origin fallback, every matching spelling hidden, §5.1 #3 wording. **Round 3 (`.omc/research/SBDEV-3172-rereview2-r34.md`): APPROVE, L1/n3, all fixed** (SDR case boots `StartApplication` with `web(SERVLET)` and port 0 overrides; raw-name selection via `ConfigurationPropertyName.adapt`; env source named `systemEnvironment`; Design header).
- **r3.5 (2026-11-29, Nam + P1 review round 1):** Nam chose "refuse to start" for the Boot 4 loss of the fallback security chain (reframed in the re-review: hardening that makes the outcome deterministic, §3.14): new §3.14 and AC-1.20 (Phase 1 = 23 ACs). P1 deviations recorded: D1 → §15.2 G-1 (fixture input, no golden re-recorded); D2 → AC-0.1 note (3 absent-module names). §3.7 step 2 names `ProblemDetailJacksonMixin`. AC-1.19 mutation column: m25 equivalent, missing-dir killer is Boot. AC-1.5: timing-free mutant; CI does not cross Flyway versions. §5.1 #3: capture adds `management.server.port` and `management.endpoints.web.exposure.include`, and requires `rest.security.enabled=true` per stack before P1. Reviews: `.omc/research/SBDEV-3172-p1-{verify,review-code,review-security,review-tests}.md`; fix list `.omc/research/SBDEV-3172-p1-fix-batch-1.md`. Independent lead verify of `3a053c20` (separate worktree): surefire 11046/0/0/1, failsafe 1395/0/0/22. Pre-edit copy: scratchpad `plan-before-r35.md`. **Review (critic, `.omc/research/SBDEV-3172-review-r35.md`): REVISE, H0/M3/L6, all fixed:** M1 §3.14 Why (3.5 production most likely failed startup; 4.1.3 production measured to fail startup; guard = determinism, not a live fail-open; deploy consequence expected no-op); M2 condition is the exact complement, not `@ConditionalOnBooleanProperty`, with `ture`/`TRUE`/env cases and that mutant; M3 AC-1.20 harness replaces config via `spring.config.location` and asserts the guard's ISE is the root cause; L1 totals/§13/P1 row/M16/R12/§5.1 #3/§8/§14 F2; L2 opt-out WARN with origin + relaxed-spelling rail; L3 AC-0.1/0.2 placement; L4 landlord chain + controller + integration control; L5 `rest.security.enabled` capture recorded as not yet captured; L6 AC-1.5 mutant text. **Re-review (`.omc/research/SBDEV-3172-rereview-r35.md`): APPROVE, L3/n2 new, all fixed:** L-A AC-1.20 fixture contents and control harness; L-B DEV `rest.security.enabled` measured `true` by the landlord-path probe; L-C rail scope list; N1 AC-0.2 pointer; N2 history reframe.
- **Phase 1 started 2026-11-29** on `chore/SBDEV-3172-boot4` (worktree `.claude/worktrees/wms2-api/SBDEV-3172-p1`, base develop `650b8679`). Prereqs: §5.1 #6 DEV token header `typ=JWT` / `alg=RS256` ✅; #10 metric names captured (`.omc/research/SBDEV-3172-dev-capture-p0/p8-prometheus-metric-names-3.5.txt`, 181 names) ✅; #9b 5xx snapshot 1 (2026-11-29T13:16Z, 0 of 14 since JVM start) — snapshot 2 due +24 h, `invalid_token` count needs Nam's `docker logs`. #8 (devops panels) and #11 (kit) still open, gating the P1 merge / probe run, not the code. TDD gate: commit `5963801f`, 36 red for the right reason, 0 unexpected passes (`.omc/research/SBDEV-3172-p1-tdd-gate.md`). Baseline: develop 650b8679 run 46223794585, surefire 10962/0/0/1, failsafe 1390/0/0/22.
- **Phase 1 PR submitted (2026-11-29):** [#704](https://github.com/SiteBossInc/wms2-api/pull/704), branch `chore/SBDEV-3172-boot4` @ `aa7665d1`, 21 commits on develop `650b8679`. Core: `40481b94` guards, `6cb4a9a0` pom bump + moves, `3c017c47` SDR on Jackson 3, `c48922c9` §3.13 post-processor, `3a053c20` runtime pins, `db42afb2` §3.14 guard; then review fix batches 1–3 and docs (`efa360be`, `aa7665d1`). Lead's independent `mvn -o clean verify -Pci` on `efa360be` (separate worktree): surefire 11097/0/0/1, failsafe 1395/0/0/22 (baseline 10962/1390). Every P0 golden byte-equal; §15.2 G-1 is fixture input only. Reviews: round 1 verify/code/security/tests → rounds 2–4 → APPROVE; reports `.omc/research/SBDEV-3172-p1-*.md`; implementation report `.omc/research/SBDEV-3172-p1-implementation.md`. Doc drift: `v2/wms2-api/CLAUDE.md` in the PR; root CLAUDE.md + the sbdocs pages listed in `.omc/research/SBDEV-3172-p1-doc-markers.md` carry this ticket's merge-time markers (token deliberately not quoted here, so the merge-time flip leaves this history line alone). **Open before the P1 deploy:** §5.1 #3 `rest.security.enabled` + `management.*` + `spring.jpa.*` capture for UAT/PRD (DEV measured `true`); #8 Grafana panels; #9b snapshot 2 + invalid_token count; #11 probe kit; #12.
- **Post-submit tail review (2026-11-29/30):** `cddddfb8`, `efa360be`, `aa7665d1` and the sbdocs edits had no independent review at submit. Tail review 4 (`.omc/research/SBDEV-3172-p1-rereview4-tail.md`): APPROVE, 1 Medium (CLAUDE.md said 3.5 fell back to Boot's chain; §3.14 measured it fails startup) + 4 Low + 6 nits; the `pom.xml:344-350` point was disputed (correct on develop) and upheld. Fixes `b036afd2` (unwrap pinned by `containsOnlyOnce`, two mutants red), `c6117f8d` (docs). Review 5: REQUEST CHANGES, N-1 High: the `SecurityConfiguration.java` comment grew to 5 lines and shifted `SecurityConfigurationLinePinContractTest`'s pins; fixed in `339f279f` (back to 4 lines, 306 total) with nits N-2..N-6 (integration-control `containsOnlyOnce`, mutant red; `TenantProvisioningController` Javadoc). Review 6: APPROVE, 3 cosmetic nits, fixed in `973dc507` (comment and doc only). Full `-Pci` on `339f279f`: surefire 11097/0/0/1, failsafe 1395/0/0/22. Pushed to #704 at `973dc507`.
- **⚠ DEV outage and revert (2026-11-30).** #704 merged as `49344c51` (01:37Z, on Nam's explicit "merge PR" with §5.1 #3/#8/#9b/#11 waived). DEV then returned 502: the container died at startup with `Could not configure Spring Data JPA auditing-feature because spring-aspects.jar is not on the classpath` (02:11:32Z, log from Nam). **Cause:** Boot 4's `spring-boot-maven-plugin` `repackage` defaults `includeOptional=false` (3.5.16: true), so `<optional>` deps and what only they bring (`spring-aspects`, `aspectjrt`, `aspectjweaver`, `HikariCP`, `spring-boot-hateoas`) were missing from `BOOT-INF/lib`, while every test saw them on the Maven classpath. No test read the packaged jar. **Revert:** PR [#705](https://github.com/SiteBossInc/wms2-api/pull/705) (`5d0c7f66`, `git revert -m 1 49344c51`, tree byte-identical to `650b8679`), on Nam's "Revert #704 first". **Fix:** branch `fix/SBDEV-3172-boot4-include-optional`: `74704be5` (`includeOptional=true`), `63e02975`/`4e8ab978`/`a3286aa4` (`PackagedJarLibrariesIT` compares the jar with `dependency:list` runtime output; mutants red). Reviews APPROVE ×3 (`.omc/research/SBDEV-3172-hotfix-includeoptional-{review,rereview,rereview2}.md`), all findings fixed. Full `-Pci` on `63e02975`: surefire 11097/0/0/1, failsafe 1397/0/0/22. `java -jar` of the fixed jar reaches `Started StartApplication`. Boot 4 returns as a new PR reverting #705 plus those commits. **§5.1 #3, DEV:** Nam deleted the three `spring.jackson*` keys from DEV's `/config/application-v2.properties` (the file the deployed app reads) and confirmed no Jackson env vars on the Portainer stack (2026-11-30), so §3.13's path has nothing to act on there; `rest.security.enabled=true` was measured earlier. UAT/PRD unchanged.
- **Phase 1 on dev (2026-11-30).** #705 merged `521976d3` (04:14Z), develop run 46351944418 test+build success, DEV served `develop-521976d3`, authenticated `GET /v3/client/allClients` 200 (170 clients); post-merge-verify ALL PROVEN. #706 (`chore/SBDEV-3172-boot4-reland`: `f80239fd` reapply, tree = `49344c51`; `11d3d1c1`/`3bb6edbe`/`758c18aa`/`fadc1c72` fix + IT; `28287251` no-change merge of develop, tree = `fadc1c72`). Local full `-Pci` on `fadc1c72`: surefire 11097/0/0/1, failsafe 1397/0/0/22; `java -jar` → `Started StartApplication`. PR CI run 46353158471 on `28287251`: same counts, `PackagedJarLibrariesIT` 2/0. Merged pinned to `28287251` as **`d218ea61`** (04:55Z, Nam's explicit instruction), develop run 46356285825 test+build success, DEV serves `develop-d218ea61`; post-merge-verify ALL PROVEN. Dev checks: `/api/public/version` 200; authenticated `GET /v3/client/allClients` 200; SDR `GET /v3/client/0` byte-equal to the P0 3.5 capture `p4-client-0.json`; no-token `GET /v3/client/0` → 401. Doc markers flipped (20 in 15 sbdocs files via `flip-pending-markers.sh`, PRs #693-#702/#704-#706; 4 in root CLAUDE.md by hand).
- **§7.3 read-only probe run on DEV `develop-d218ea61` (2026-11-30, `wms-dev-probe`, outputs `scratchpad/p1-probe`).** P1 wsl half: `GET /v3/client/allClients` 200 twice, cold = warm byte-equal, 170 = `q.sh count(*) from client`; body is the same JSON as the 3.5 capture with Page-metadata keys reordered (`first` before `size`), semantically equal (`jq -S` diff 0). P2: 200. P4: `/v3/boxtype/52000` and `/v3/client/0` bodies byte-equal to the 3.5 captures, ETag `"0"` and Last-Modified unchanged. **Header change:** with `Accept: */*` (curl default) SDR now answers `Content-Type: application/vnd.hal+json` (3.5: `application/hal+json`); `Accept: application/json, text/plain, */*` (axios default, both UIs) → `application/json`; `Accept: application/hal+json` → `application/hal+json`. `/api-docs` mirrors it (616 media-type keys `hal+json` → `vnd.hal+json`) and adds 168 `"required": true`; paths and schema names unchanged. No consumer in the UIs or oms-laravel-api checks `hal+json`. P6 passive: outbox SENT 2 / FAILED_TERMINAL 5 total, 0 new in the last 6 h. P7: `flyway_schema_history` 56 / 56, 0 failed (unchanged, so the 12→11 rollback half stays unexercised on DEV). P8 anon: health 200, info 200, prometheus 401, tenantpool 401. P9: version shows d218ea61; `/api-docs` anon 401 / token 200; swagger-ui 200. P12: Backend group byte-equal to the 3.5 capture; 46 rows, `OMS_API_USER` = mask, 0 secret-like keys unmasked. **Not run:** P3 (needs K7/K3/K1), P5 + P10 (writes, need Nam's go-ahead), P4-L (opt-in), P8 admin half (K4), P11 (by design), P13 (devops), P14 (K6), 2-tenant half of P1 (K1+K2). Boot log (`Failed to bind`, guard WARNs) not yet read.
- **ClickUp moved to `on dev` (2026-12-01, Nam's request).** Ticket ACs: 1 ✅ (route b), 3 ✅ (suite), 2 and 5 checked below, **4 open** (P5 SDR write + gate probe, waiting on Nam's go-ahead).
- **Ticket AC 2: OSV re-sweep on the 4.1.3 tree (2026-12-01, develop `e8e66a84`, read-only).**
  - **Instrument:** `mvn dependency:list` gave 335 artifacts, which were run through an OSV `querybatch`.
  - **Positive control:** the same query on the 3.5-era coordinates returned 4 advisories for spring-data-rest-core 4.5.7, 13 for spring-webmvc 6.2.15 and 2 for postgresql 42.7.8.
  - **Result:** 0 advisories on any Spring, Jackson, PostgreSQL or logback artifact. Every row of the ticket's table now resolves above its fix version.
  - **Blind spot:** CVE-2026-22731 and CVE-2026-40973 are recorded in OSV as git ranges, not Maven versions. Each fix commit is a 3.5.x/4.0.x release-tag commit, and `compare <fix>...v4.1.3` gives `behind_by=1` (that tag commit only), so the fixes are in v4.1.3.
  - **Residual (6, all non-Spring):**

    | Library | Advisory | Severity | Pulled in by |
    |---|---|---|---|
    | guava 33.3.1-jre | CVE-2026-102554 | HIGH | checkstyle 10.21.0 |
    | plexus-utils 3.3.0 | CVE-2025-67030 | HIGH | checkstyle 10.21.0 via doxia-core |
    | commons-beanutils 1.9.4 | CVE-2025-48734 | HIGH | opencsv 5.7.1 |
    | poi-ooxml 5.3.0 | CVE-2025-31672 | MODERATE | direct; fix 5.4.0 |
    | jakarta.mail 2.0.1 | CVE-2025-7962 | MODERATE | jaxws-rt 3.0.2 |
    | commons-lang 2.6 | CVE-2025-48924 | MODERATE | cups4j; no 2.x fix |

    Taking checkstyle out of compile scope (the SBDEV-2848 finding) removes two of the three HIGH advisories. This is proposed as a follow-up, not filed.
- **Ticket AC 5: actuator health-group probe on DEV (2026-12-01, read-only).**
  - **Anonymous 401:** `/actuator/{prometheus,metrics,tenantpool,hikaricp}`, `/livez`, `/readyz`, and the case and trailing-slash variants.
  - **Anonymous 200, status only:** `/actuator/health`, `/health/liveness`, `/health/readiness`.
  - **400:** traversal from the group paths (`../`, `..%2f`, `;/../`, `%2e%2e`, `//`).
  - **Control:** with a token, prometheus returns 200 and health shows components.
  - **"Before" half:** not probeable, because 3.5 is no longer on DEV. The fix-commit ancestry above stands in for it.
- **§7.3 P5 on DEV (2026-12-01, `develop-e8e66a84`, Nam's go-ahead; ticket AC 4).**
  - **Setup:** run as `panderson` on `boxtype` 52000 under `snapshot.sh`.
  - **Allowed write:** `PUT /v3/boxtype/52000` with the full row (the web-ui packaging shape) and a changed comment returned 200, and the DB changed (version 0→1).
  - **Read-only fence (SBDEV-4039):** a PUT carrying `automationlaneId: 777` returned 200, but `automationlane_id` stayed NULL.
  - **PATCH:** returned 405. Item PATCH is withdrawn for Boxtype (`RestConfiguration`, `httpMethods.disable(HttpMethod.PATCH)`), which also closes the JSON-Patch route of CVE-2026-41728 here. *Plan note:* the P5 row said "PATCH an allowed field"; the allowed verb for Boxtype is PUT.
  - **PUT-for-creation:** `PUT /v3/boxtype/9900000051` returned 405, and no row was created.
  - **Restore:** the comment was put back through the API, then version/modified were reset with a guarded UPDATE. `snapshot.sh diff` reports `restored` for both snapshots. 0 message rows and 0 outbox rows appeared.
  - **403 half:** not applicable to Boxtype, which is deliberately ungated (`SdrFunctionRules`, SBDEV-3183). The SDR gate's 403 path is carried by `SdrReadGateEnforcementContextTest` (no K1 user). The MVC function gate was seen refusing live (`GET /v3/user/getAllRoles/x` → 403 for the probe user).
  - **Outcome:** all five ticket ACs are settled. P10 remains unrun.
