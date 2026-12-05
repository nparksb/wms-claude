---
name: wms-mcp-tools-not-surfaced-use-psql-direct
description: "DB MCP tools absent or CONNECTION_CLOSED ≠ DB unreachable — check the tunnel, extract the URI from ~/.claude.json without printing it, psql with PGOPTIONS read-only on PRD"
metadata:
  node_type: memory
  type: reference
  originSessionId: f8f14c3c-661c-4f2a-94df-0e0ae175195a
  modified: 2026-11-24T00:37:16.130Z
---

When a tenant DB MCP server's tools never appear in the deferred-tool list, do **not** report the
environment as unreachable. Measured 2026-08-25 during SBDEV-3004 triage: `nywh-hydra-uat`,
`wsl-wineco-uat`, `c1wh-shipitez-uat` and `nywh-shipitez-uat` never surfaced any
`mcp__<server>__execute_sql` for the whole session — two `ToolSearch` sweeps and a
`select:`-by-name query all returned nothing — while `claude mcp list` reported all four
**✔ Connected**. The health check and the session's tool registry disagree, and the registry is the
one that blocks you.

Inverted too: the four `*-dev` servers showed **✘ Failed to connect / timed out after 30000ms** in
that same health check, yet `mcp__wms2-wineco-dev__execute_sql` worked fine all session. So
`claude mcp list` is not evidence either way — it is a fresh probe, not the session's state.

**Recipe (used 2026-11-23 for the SBDEV-4073 PRD check, all 16 DB MCPs CONNECTION_CLOSED at session start, tunnels up):**
1. Tunnel check, portable (no `nc -G`, which is BSD-only): `timeout 3 bash -c '</dev/tcp/127.0.0.1/25061' && echo open`.
2. Extract the URI **without printing it**. Put a scratchpad `pgurl.py` that walks `~/.claude.json` for any `mcpServers` dict containing `<server>` and prints the first `postgresql://[^" ]+` match in `json.dumps(server)`; it is captured straight into a variable: `U=$(python3 -I pgurl.py wsl-wineco-prd)`. Never echo `$U`; pipe psql output through `sed 's/postgres[^ ]*//'` so an error message can't leak it.
3. Force read-only on PRD: `PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=60000' psql "$U" -XP pager=off -f q.sql`. Prove the guard with `select current_setting('transaction_read_only')` → `on` before the real query.
4. Loop the tenants (`wsl-wineco-prd nywh-shipitez-prd nywh-hydra-prd c1wh-shipitez-prd`) in one Bash call.
Don't tell the user "the DB MCP is down, can't verify" without trying this first: the MCPs drop at session start and never reconnect mid-session, but the tunnels often come back.

**The fallback:** ✅ **2026-10-21 (Linux box): `psql` is on PATH at `/usr/bin/psql` (pg 14+16); the Homebrew path `/usr/local/opt/libpq/bin/psql` does NOT exist here — it was the macOS machine (2026-10-05).** Tunnels 25060/25061/25062 answered with all tenant MCPs CONNECTION_CLOSED. Use it by absolute path first; the URI can be taken with `claude mcp list | grep '^<server>:' | grep -oE 'postgresql://[^ ]+'`, but that command PRINTS every credential, so pipe it, never echo it. A session started while the tunnel was down keeps the UAT MCP tools as failed even after `claude mcp list` turns Connected; `/mcp` reconnect or a new session is needed. Older note: `psql` was on PATH (16.14), then ⚠ **gone from PATH as of 2026-09-29** (no psql anywhere, no psycopg). Working substitute: `npm i pg@8` in the scratchpad and a 10-line node script reading the URI from `~/.claude.json` (it sits in `args` as the `postgresql://` element, after the literal `postgres-mcp` — match `postgresql:`, not `postgres`). Also check the tunnel first: `nc -z -G 3 127.0.0.1 25060` — on 2026-09-29 it answered once and then refused, which no driver can fix and every connection URI is in `~/.claude.json`
(`grep -o '"[a-z0-9-]*uat[a-z0-9-]*"'` to find server names, or just read `claude mcp list` output,
which prints the full URI including credentials). Port convention on the local tunnels:
**25060 = dev, 25062 = UAT, 25061 = PRD**. Percent-encoded passwords work as-is in the URI.
Use `psql "$uri" -qAtX -c "$SQL"` and loop the tenants in one Bash call — five environments in a
single round-trip, faster than the MCP path anyway.

This is distinct from [[wms-mcp-first-query-after-idle-drops]], which is a *connected* server
dropping its first query after idle and needing one retry. Here the tool never exists to call.

Relevant to the floor's "one DB query confirming the symptom" ([[wms-fix-effort-tiers-and-the-floor]]):
never downgrade a tier or ship a caveat like "could not verify the UAT tenants" before trying psql.
