#!/usr/bin/env bash
# api.sh METHOD PATH [JSON|-]: call the DEV WMS v2 API as the cached token's user.
# Sends X-Tenant-ID + facility_code. Prints the body, then "HTTP <code>".
# Exit: 0 = 2xx; 1 = any other HTTP status; 2 = usage/transport failure (HTTP 000).
#   ⚠ StockUnitController-style endpoints answer a business error as HTTP 200 + {"errors":[...]}, which
#     exits 0: read the body, or test it (`| grep -q '"errors"'`) before chaining.
# The token is passed as a header FILE (curl -H @file), the body on stdin: neither appears in argv.
# /api/public/* is called without a token (the dev API answers 401 to a token there).
# WMS_DEV_OUT=<file>: write the body to that file instead of stdout; only "HTTP <code>" is printed.
#   Use it for any binary response (Excel exports): stdout is captured in a shell variable below, and
#   bash drops NUL bytes there, which corrupts an .xlsx (SBDEV-3591, 2026-10-29).
set +x; set -uo pipefail
. "$(dirname "$0")/env.sh" || exit 2
M=${1:?usage: api.sh METHOD PATH [JSON]}; P=${2:?usage}; B=${3-}
# JSON '-' reads the body from stdin, so a body holding a secret (a probe user's throwaway password) never
# reaches argv (SBDEV-4148 M2).
if [ "$B" = - ]; then B=$(cat) || exit 2; [ -n "$B" ] || { echo 'api.sh: empty body on stdin' >&2; exit 2; }; fi
case "$P" in /*) ;; *) echo "PATH must start with /" >&2; exit 2;; esac
PUBLIC=0; case "$P" in /api/public/*) PUBLIC=1;; esac
call() {
  # ${auth[@]+...}: bash < 4.4 treats an empty "${auth[@]}" as unbound under set -u, which killed
  # every /api/public/* call on macOS's bash 3.2.
  local auth=(); [ $PUBLIC -eq 1 ] || auth=(-H "@$HDR_FILE")
  local out=(); [ -z "${WMS_DEV_OUT:-}" ] || out=(-o "$WMS_DEV_OUT")
  # WMS_DEV_IF_MATCH=<etag>: send If-Match (SDR optimistic lock, as the web-ui does on sysprop saves).
  # WMS_DEV_HDR_OUT=<file>: dump the RESPONSE headers there (e.g. to read an ETag); stdout is unchanged.
  # WMS_DEV_CONTENT_TYPE=<media type>: request body type (default application/json), e.g.
  #   application/json-patch+json for an SDR JSON Patch (SBDEV-3172 AC-4). Restricted to media-type characters
  #   so it cannot smuggle a second header.
  local ctype=${WMS_DEV_CONTENT_TYPE:-application/json}
  case "$ctype" in *[!a-zA-Z0-9.+/-]*) echo "WMS_DEV_CONTENT_TYPE has characters outside [a-zA-Z0-9.+/-]" >&2; return 2;; esac
  local xtra=()
  [ -z "${WMS_DEV_IF_MATCH:-}" ] || xtra+=(-H "If-Match: $WMS_DEV_IF_MATCH")
  [ -z "${WMS_DEV_HDR_OUT:-}" ] || xtra+=(-D "$WMS_DEV_HDR_OUT")
  if [ -n "$B" ]; then
    printf '%s' "$B" | curl -q --proto =https -s --max-time 60 -w '\nHTTP %{http_code}\n' -X "$M" "$WMS_DEV_HOST$P" ${auth[@]+"${auth[@]}"} \
      -H "X-Tenant-ID: $WMS_DEV_TENANT" -H "facility_code: $WMS_DEV_FACILITY" -H "Content-Type: $ctype" --data-binary @- ${out[@]+"${out[@]}"} ${xtra[@]+"${xtra[@]}"}
  else
    curl -q --proto =https -s --max-time 60 -w '\nHTTP %{http_code}\n' -X "$M" "$WMS_DEV_HOST$P" ${auth[@]+"${auth[@]}"} \
      -H "X-Tenant-ID: $WMS_DEV_TENANT" -H "facility_code: $WMS_DEV_FACILITY" ${out[@]+"${out[@]}"} ${xtra[@]+"${xtra[@]}"}
  fi
}
if [ $PUBLIC -eq 0 ] && [ ! -s "$HDR_FILE" ]; then "$(dirname "$0")/token.sh" >/dev/null || exit 2; fi
OUT=$(call); CODE=$(tail -1 <<<"$OUT" | awk '{print $2}')
if [ "$CODE" = 401 ] && [ $PUBLIC -eq 0 ]; then
  echo "(401: refreshing the token once)" >&2
  "$(dirname "$0")/token.sh" >/dev/null || exit 2
  OUT=$(call); CODE=$(tail -1 <<<"$OUT" | awk '{print $2}')
fi
printf '%s\n' "$OUT"
case "$CODE" in 2??) exit 0;; 000|"") exit 2;; *) exit 1;; esac
