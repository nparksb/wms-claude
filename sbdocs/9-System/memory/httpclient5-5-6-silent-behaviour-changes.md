---
name: httpclient5-5-6-silent-behaviour-changes
description: "httpclient5 5.5→5.6 silently changes the wms2-api restClient: hostname checks on, gzip String bodies truncated, extra decoders offered. Measured SBDEV-3172 2026-11-26"
metadata:
  node_type: memory
  type: project
  originSessionId: fb0cce36-2705-4fd8-9ec7-cf76e3a0286f
  modified: 2026-11-26T16:57:00.537Z
---

Moving wms2-api from httpclient5 5.5.2 to 5.6.x (SBDEV-3172, branch `chore/SBDEV-3172-httpclient5`) changed the shared `restClient` bean three ways. All three were **measured**, none showed in the full suite, and two were missed by my own source reading and by first-round review:

1. **Hostname checks switch on.** 5.5.2's two-argument `DefaultClientTlsStrategy(ctx, verifier)` hard-coded `CLIENT`; 5.6 passes no policy, which resolves to `BOTH` when a verifier is given, and `BOTH` sets JSSE endpoint identification. A wrong-host cert went from accepted to rejected. Pinned back with an explicit `HostnameVerificationPolicy.CLIENT` (Nam's call: leave it to SBDEV-4223). On 5.6, `CLIENT` with a **null** verifier checks nothing at all.
2. **gzip bodies read as `String` are truncated** to their compressed length (56 of 2036 chars): 5.6 no longer strips `Content-Length`/`Content-Encoding` after decompressing, so Spring stops reading early. Fixed with `disableContentCompression()`.
3. **Extra decoders are offered** (lz4, bzip2, pack200, deflate64) whenever commons-compress is on the classpath (it is, via POI).

**Why:** no test ran the production bean until `SharedRestClientTlsCharacterizationTest`. All three test configs replace it, so a green suite proved nothing about it.

**How to apply:** the Boot 4 migration will pull in httpclient5 5.6+ via the parent. Keep the explicit policy and `disableContentCompression()`, and keep the characterization test. For any HTTP-client upgrade, measure the real bean against a local HTTPS server (keytool fixture), not the release notes. Also: `SecurityConfiguration` has line-pinned rules (`SecurityConfigurationLinePinContractTest`), so never add an import there; fully qualify instead. Related: [[hub-code-traps]], [[hub-evidence-discipline]].
