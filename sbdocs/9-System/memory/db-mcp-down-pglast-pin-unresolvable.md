---
name: db-mcp-down-pglast-pin-unresolvable
description: "All 15 postgres-mcp DB MCPs fail CONNECTION_CLOSED because postgres-mcp pins pglast==7.2.0, gone from PyPI; fix is uvx --overrides pglast==7.23"
metadata:
  node_type: memory
  type: reference
  originSessionId: 1dc8a8fc-82cf-48e1-a524-aebf170d7e78
  modified: 2026-11-24T02:32:27.870Z
---

2026-11-23: every DB MCP in ~/.claude.json (wsl-wineco-prd, landlord-*, *-shipitez-*, wms*-wineco*) showed CONNECTION_CLOSED. Not the tunnels (ports 25060-25062 up, psql to PRD worked). Cause: `uvx postgres-mcp` cannot resolve — every postgres-mcp release (latest 0.3.0) pins `pglast==7.2.0`, and PyPI now lists only pglast 7.20+ (0.1.0 also needs Python 3.13, and the config forces 3.12).

Verified fix: add `--overrides <file containing "pglast==7.23">` to the uvx args (before `postgres-mcp`). With it, the server started, connected to wh01_om1_v2 on PRD and answered execute_sql.

Applied 2026-11-23 to all 15 entries: override file `~/.config/uv/postgres-mcp-overrides.txt`, backup `~/.claude.json.bak-20261123-pglast`. Takes effect on session restart.

Trap when querying a tenant DB by hand (psql or MCP): the session defaults to UTC, but the app sets `SET timezone = <'System Time Zone' sysprop>` per connection (TenantDynamicRoutingDataSource, Phase 2.6; wsl = America/Los_Angeles). Any `'now'::date` / CURRENT_DATE query reads tomorrow after ~16:00 PT. Pass `PGOPTIONS='-c TimeZone=America/Los_Angeles'` to see what the app sees.

Diagnose next time by launching the configured command with an MCP `initialize` on stdin and reading stderr — never print the args (they carry the DB password; see [[never-print-process-command-lines]]).
