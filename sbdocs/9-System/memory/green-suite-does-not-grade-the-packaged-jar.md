---
name: green-suite-does-not-grade-the-packaged-jar
description: "A fully green wms2-api suite says nothing about the fat jar's contents; Boot 4 repackage drops <optional> deps (SBDEV-3172 DEV outage 2026-11-30)"
metadata:
  node_type: memory
  type: project
  originSessionId: fb0cce36-2705-4fd8-9ec7-cf76e3a0286f
  modified: 2026-11-30T05:31:18.870Z
---

On 2026-11-30, #704 (Boot 3.5.16 to 4.1.3) merged with 11097/1395 tests green. DEV then failed to start with "spring-aspects.jar is not on the classpath". Boot 4's `spring-boot-maven-plugin` repackage defaults `includeOptional=false` (3.5.16 defaulted to true). So the pom's `<optional>true</optional>` deps, and everything only they pull in (spring-aspects, aspectjrt, aspectjweaver, HikariCP via the optional data-jpa starter, spring-boot-hateoas), were missing from BOOT-INF/lib. Surefire and failsafe run on the Maven classpath, so no test could see it.

Fixed by #706 (`d218ea61`): `includeOptional=true`, plus `PackagedJarLibrariesIT`, which compares BOOT-INF/lib against `dependency:list` runtime output.

**Why:** the suite grades the classpath, not the artifact that ships. Any build-plugin or packaging change (a Boot major, repackage config, layers, excludes) can break the deployed jar while every test stays green.

**How to apply:**
- After any Boot or packaging change, diff `unzip -Z1 target/*.jar | grep BOOT-INF/lib` against the previous release's jar.
- Run `java -jar target/wms-api-0.1.0.jar` with `LANDLORD_DATASOURCE_JDBC_URL` pointed at a dead port. It must reach "Started StartApplication".
- Do both before calling a merge safe. A merge to develop IS the DEV deploy.
- Related: [[hub-maven-false-verdicts]], [[hub-envs-deploys]].
