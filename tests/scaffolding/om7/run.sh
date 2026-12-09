#!/usr/bin/env bash
#
# OM7 probe (scaffolding runbook, step 0): how the gateway learns which slots are present. Caddy 2.11.9, live.
#   A  an `import` whose path takes {$OLIVA_GATEWAY_<SLOT>} (slots/<slot>.<state>.caddy)       ← chosen
#   B  an absent snippet dropped in app.d/ (imported after @backend)
#   C  one Caddyfile, a runtime `expression` on {env.OLIVA_GATEWAY_BACKEND}
# Containers: a throwaway network, two stub upstreams, the gateway, curl. Everything removed at the end.
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; GW="$(cd "$H/../../.." && pwd)/gateway/Caddyfile"
W="$(mktemp -d)"; NET="om7probe-$$"; FAILS=0
cleanup() { docker rm -f "$NET-gw" "$NET-be" "$NET-fe" "$NET-ext" >/dev/null 2>&1; docker network rm "$NET" >/dev/null 2>&1; rm -rf "$W"; }
trap cleanup EXIT
mkdir -p "$W/empty" "$W/appd"; cp "$H/app.d-backend-absent.caddy" "$W/appd/"
docker network create "$NET" >/dev/null
stub() { docker run -d --rm --name "$NET-$1" --network "$NET" ${2:+--network-alias $2} caddy:2.11.9 caddy respond --listen :80 --body "$1" >/dev/null; }
stub fe frontend; stub ext
gw() { local cf=$1 appd=$2; shift 2; docker rm -f "$NET-gw" >/dev/null 2>&1
  docker run -d --name "$NET-gw" --network "$NET" -v "$cf:/etc/caddy/Caddyfile:ro" -v "$H/slots:/etc/caddy/slots:ro" -v "$appd:/etc/caddy/app.d:ro" "$@" caddy:2.11.9 >/dev/null; sleep 1.5
  [[ "$(docker inspect -f '{{.State.Running}}' "$NET-gw")" == true ]] || { echo DOWN; return; }
  for p in /api/x /health / /.well-known/mercure; do printf '%s ' "$(docker run --rm --network "$NET" curlimages/curl:latest -s -o /dev/null -w '%{http_code}' "http://$NET-gw$p")"; done; }
check() { local want=$1 name=$2; shift 2; local got; got="$(gw "$@")"; got="${got% }"
  [[ "$got" == "$want" ]] && echo "   PASS  $name ($got)" || { echo "   FAIL  $name: want '$want', got '$got'"; FAILS=$((FAILS+1)); }; }
P=(-e OLIVA_GATEWAY_FRONTEND=present)
echo "── A (backend container running)"; stub be backend
check "200 200 200 502" "all present (hub not running: 502 as today)" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND=present "${P[@]}" -e OLIVA_GATEWAY_REALTIME=present
check "404 404 200 404" "backend and realtime absent: 404 even with a backend container up" "$H/Caddyfile.A" "$W/empty" "${P[@]}"
check "200 200 404 404" "frontend absent" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND=present
check "DOWN" "💥 a typo in the state (presnt): the gateway refuses to start" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND=presnt "${P[@]}"
docker logs "$NET-gw" 2>&1 | grep -q 'File to import not found: /etc/caddy/slots/backend.presnt.caddy' && echo "   PASS  … and names the file" || { echo "   FAIL  no clear error"; FAILS=$((FAILS+1)); }
check "DOWN" "💥 an empty state: refuses to start (Caddy's default applies to unset only)" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND= "${P[@]}"
echo "── B and C (rejected)"
check "200 200 200 502" "B: the app.d snippet never matches, @backend wins (no container: 502)" "$GW" "$W/appd"
check "404 404 200 502" "C: 💥 a typo (presnt) is silently 'absent'" "$H/Caddyfile.C" "$W/empty" -e OLIVA_GATEWAY_BACKEND=presnt
echo "── A, backend absent"; docker rm -f "$NET-be" >/dev/null
check "404 404 200 404" "no container, no knob: 404, not 502" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND=absent "${P[@]}"
check "200 200 200 404" "a knob pointing out (absent-external): proxied there" "$H/Caddyfile.A" "$W/empty" -e OLIVA_GATEWAY_BACKEND=absent-external -e GATEWAY_BACKEND_UPSTREAM="$NET-ext:80" "${P[@]}"
echo; (( FAILS == 0 )) && echo "om7: every assertion held" || echo "om7: $FAILS failed"; exit $(( FAILS > 0 ))
