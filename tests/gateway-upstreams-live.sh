#!/usr/bin/env bash
#
# The gateway's upstream knobs with real containers (friction X26; step 10b of
# docs/roadmap/epics/E-backend-slot-runbook-c.md). A scratch app cut like `release`, never ~/oliva:
# the deploys delete *.md and docs/ from the checkout they run in.
#
#   L1 dev and L2 standalone production route / to a probe outside the stack (and the 1.12.1 compose
#      files, as a negative control, do not) · L3 deploy.sh on shared infra routes / to another
#      project's alias on proxy_net · L4 deploy-staging.sh does not inherit it, and mirrors it when
#      told · L5 a deploy with frontend:3000 in a production .env stops before `down`, the old stack
#      serving · L6 a Mercure hub outside the stack, end to end through the app's gateway, and its
#      negative · L7 the Host header an upstream receives.
#
#   tests/gateway-upstreams-live.sh [workdir]      about 10 minutes (builds the prod and staging images)
#
# Creates the docker networks proxy_net and data_net (refuses to run if they exist: a real shared
# infra might be on this host) and removes everything it made on exit.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset GATEWAY_BACKEND_UPSTREAM GATEWAY_REALTIME_UPSTREAM GATEWAY_FRONTEND_UPSTREAM COMPOSE_PROFILES \
      STAGING_GATEWAY_BACKEND_UPSTREAM STAGING_GATEWAY_REALTIME_UPSTREAM STAGING_GATEWAY_FRONTEND_UPSTREAM
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

for n in proxy_net data_net; do
  docker network inspect "$n" >/dev/null 2>&1 && { echo "!! the network $n exists on this host: not touching a real shared infra." >&2; exit 2; }
done

A="$WORK/gwlive"          # the app (its directory name is its project name for the deploys)
SA=gwlivesa               # project name for the standalone runs (L1, L2)
cleanup() {
  ( cd "$A" 2>/dev/null || exit 0
    for p in "$SA" gwlive gwlive-staging; do docker compose -p "$p" --profile '*' down -v --remove-orphans >/dev/null 2>&1; done )
  docker rm -f gwprobe gwother gwpg gwhub >/dev/null 2>&1
  docker network rm proxy_net data_net >/dev/null 2>&1
  [[ -d "$A" ]] && docker run --rm -v "$A:/x" alpine rm -rf /x/secrets /x/.oliva >/dev/null 2>&1
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(gwlive|gwlivesa|gwlive-staging)-|^gwhub-' | xargs -r docker rmi -f >/dev/null 2>&1
  # Say it when something survived: a cleanup that fails quietly leaves networks that make the
  # next run refuse to start, and containers holding ports.
  local left
  left="$(docker ps -a --format '{{.Names}}' | grep -E '^(gwlive|gwlivesa|gwprobe|gwother|gwpg|gwhub)' | tr '\n' ' ')"
  docker network inspect proxy_net >/dev/null 2>&1 && left+="network:proxy_net "
  [[ -z "$left" ]] || echo "!! cleanup left behind: $left" >&2
  true
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

knob() { sed -i "/^$1=/d" "$A/.env"; [[ $# -lt 2 ]] || echo "$1=$2" >> "$A/.env"; }
# get <network> <url> [curl args…]: a request from a container on that network (the backend image has curl)
get() { local net="$1" url="$2"; shift 2; docker run --rm --network "$net" --entrypoint curl gwlive-backend:prod -s --max-time 10 "$@" "$url"; }
GWIMG=gwlive-probe:test   # a tag of its own: never re-tag an image of ~/oliva or of an app
PROBE_CADDY='{
	admin off
}
:80 {
	respond "probe host={http.request.hostport}" 200
}'

# ── The app ──
git clone -q "$SRC" "$A" || exit 1
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$A" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$A" )
( cd "$A" && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "cut like release" && ./oliva init "Gw Live" --demo >/dev/null 2>&1 \
  && git add -A && git commit -qm "born" --allow-empty ) || { echo "!! could not make the app" >&2; exit 1; }
knob GATEWAY_PORT 18080
printf '%s\n' "$PROBE_CADDY" > "$WORK/probe.Caddyfile"
docker build -q -t "$GWIMG" "$A/gateway" >/dev/null || { echo "!! could not build the probe image" >&2; exit 1; }

echo "── L1 dev: the frontend knob reaches a probe outside the stack (and the gateway's Host passes through, L7)"
SAC=(docker compose -p "$SA")
( cd "$A" && "${SAC[@]}" up -d --no-deps gateway >/dev/null 2>&1 )
docker run -d --name gwprobe --network "${SA}_app_network" --network-alias probe.gwtest.internal \
  -v "$WORK/probe.Caddyfile:/etc/caddy/Caddyfile:ro" "$GWIMG" >/dev/null
knob GATEWAY_FRONTEND_UPSTREAM probe.gwtest.internal:80
( cd "$A" && "${SAC[@]}" up -d --no-deps gateway >/dev/null 2>&1 ); sleep 2
r="$(curl -s --max-time 5 http://localhost:18080/)"
check "L1 dev: / answered by the probe (\"$r\")" '[[ "$r" == "probe host="* ]]'
check "L7 the upstream receives the client's Host (localhost:18080), not its own name" '[[ "$r" == "probe host=localhost:18080" ]]'
r="$(curl -s --max-time 5 -H "Host: real.gwtest.internal" http://localhost:18080/)"
check "L7 ...whatever the client sent (\"$r\")" '[[ "$r" == "probe host=real.gwtest.internal" ]]'
git -C "$A" show v1.12.1:docker-compose.yml > "$A/dc.old.yml"; git -C "$A" show v1.12.1:docker-compose.override.yml > "$A/dco.old.yml"
( cd "$A" && "${SAC[@]}" -f dc.old.yml -f dco.old.yml up -d --no-deps gateway >/dev/null 2>&1 ); sleep 2
r="$(curl -s --max-time 5 http://localhost:18080/)"
check "L1 negative control: the 1.12.1 compose files ignore the same .env line (X26 as it was)" '[[ "$r" != "probe host="* ]]'
( cd "$A" && "${SAC[@]}" -f dc.old.yml -f dco.old.yml down >/dev/null 2>&1; rm -f dc.old.yml dco.old.yml )

echo "── L2 standalone production: the same knob, the prod overlay"
SAP=(docker compose -p "$SA" $(cd "$A" && ./oliva compose-files prod))
( cd "$A" && "${SAP[@]}" up -d --no-deps gateway >/dev/null 2>&1 )
docker network connect --alias probe.gwtest.internal "${SA}_app_network" gwprobe 2>/dev/null || true
sleep 2
r="$(curl -s --max-time 5 http://localhost:80/)"
check "L2 prod: / answered by the probe (\"$r\")" '[[ "$r" == "probe host="* ]]'
( cd "$A" && "${SAP[@]}" down -v >/dev/null 2>&1 ); docker rm -f gwprobe >/dev/null
knob GATEWAY_FRONTEND_UPSTREAM; knob GATEWAY_PORT

echo "── shared infra: networks, a Postgres, another project's gateway on proxy_net"
docker network create proxy_net >/dev/null && docker network create data_net >/dev/null
# Infra's postgres carries infra's project label, as a real one does (Compose project `infra`, decision S5):
# since phase D step 6 a container answering `postgres` on data_net under any other owner stops the deploy (X35).
docker run -d --name gwpg --label com.docker.compose.project=infra --network data_net --network-alias postgres -e POSTGRES_USER=app -e POSTGRES_PASSWORD=gw-pw-not-public \
  -e POSTGRES_DB=gwlive pgvector/pgvector:pg15 >/dev/null
docker run -d --name gwother --network proxy_net --network-alias gwother-gateway \
  -v "$WORK/probe.Caddyfile:/etc/caddy/Caddyfile:ro" "$GWIMG" >/dev/null
for _ in $(seq 30); do docker exec gwpg pg_isready -U app >/dev/null 2>&1 && break; sleep 1; done
docker exec gwpg createdb -U app gwlive_staging
sed -i 's|^DATABASE_URL=.*|DATABASE_URL=postgresql://app:gw-pw-not-public@postgres:5432/gwlive|' "$A/.env"
# Staging gets its own secrets and key pair (the runbook's step 2; X36, required since phase D step 6).
( cd "$A" && ./oliva env init --staging >/dev/null 2>&1 ) || { echo "!! env init --staging failed" >&2; exit 1; }
sed -i '/^DATABASE_URL=/d' "$A/.env.staging"; echo 'DATABASE_URL=postgresql://app:gw-pw-not-public@postgres:5432/gwlive_staging' >> "$A/.env.staging"
knob COMPOSE_PROFILES realtime,realtime-relay

echo "── L3 deploy.sh routes / to another project's alias on proxy_net"
knob GATEWAY_FRONTEND_UPSTREAM gwother-gateway:80
( cd "$A" && SKIP_PULL=1 timeout 900 ./scripts/deploy.sh > "$WORK/l3.log" 2>&1 ); rc=$?
check "L3 the deploy succeeds (rc $rc)" '(( rc == 0 ))'
check "L3 it announces the frontend REPLACED and the unchecked alias" 'grep -q "frontend  REPLACED" "$WORK/l3.log" && grep -q "may be another project.s alias on proxy_net" "$WORK/l3.log"'
r="$(get proxy_net http://gwlive-gateway/)"
check "L3 / through the app's gateway is the other project's (\"$r\")" '[[ "$r" == "probe host=gwlive-gateway" ]]'
r="$(get proxy_net http://gwlive-gateway/health)"
check "L3 /health is still the app's own backend (\"$r\")" '[[ "$r" == *"\"status\":\"ok\""* || "$r" == *"\"status\": \"ok\""* ]]'

echo "── L4 deploy-staging.sh: production's knob is not inherited; STAGING_ mirrors it"
( cd "$A" && SKIP_PULL=1 timeout 900 ./scripts/deploy-staging.sh > "$WORK/l4.log" 2>&1 ); rc=$?
check "L4 the staging deploy succeeds (rc $rc)" '(( rc == 0 ))'
check "L4 it announces that staging does not mirror production's frontend" 'grep -q "production routes / to \"gwother-gateway:80\" (GATEWAY_FRONTEND_UPSTREAM); staging never inherits it" "$WORK/l4.log"'
r="$(get proxy_net http://gwlive-staging-gateway/)"
check "L4 staging's / is its own frontend, not the probe" '[[ -n "$r" && "$r" != "probe host="* ]]'
knob STAGING_GATEWAY_FRONTEND_UPSTREAM gwother-gateway:80
( cd "$A" && docker compose -p gwlive-staging $(./oliva compose-files staging) up -d --no-deps --no-build gateway >/dev/null 2>&1 ); sleep 2
r="$(get proxy_net http://gwlive-staging-gateway/)"
check "L4 with STAGING_GATEWAY_FRONTEND_UPSTREAM set, staging mirrors it (\"$r\")" '[[ "$r" == "probe host=gwlive-staging-gateway" ]]'
knob STAGING_GATEWAY_FRONTEND_UPSTREAM
( cd "$A" && docker compose -p gwlive-staging --profile '*' down -v --remove-orphans >/dev/null 2>&1 )

echo "── L5 💥 frontend:3000 in a production .env: the deploy stops before down"
before="$(docker ps -q --filter label=com.docker.compose.project=gwlive | sort | xargs -r docker inspect -f '{{.Id}} {{.State.StartedAt}}' | sort)"
knob GATEWAY_FRONTEND_UPSTREAM frontend:3000
( cd "$A" && SKIP_PULL=1 timeout 900 ./scripts/deploy.sh > "$WORK/l5.log" 2>&1 ); rc=$?
after="$(docker ps -q --filter label=com.docker.compose.project=gwlive | sort | xargs -r docker inspect -f '{{.Id}} {{.State.StartedAt}}' | sort)"
check "L5 the deploy aborts (rc $rc), naming Vite's dev port" '(( rc != 0 )) && grep -q "Vite.s dev port" "$WORK/l5.log"'
check "L5 nothing was stopped or restarted: same containers, same start times" '[[ -n "$before" && "$before" == "$after" ]]'
r="$(get proxy_net http://gwlive-gateway/)"
check "L5 the old stack keeps serving (\"$r\")" '[[ "$r" == "probe host=gwlive-gateway" ]]'
knob GATEWAY_FRONTEND_UPSTREAM

echo "── L6 a Mercure hub outside the stack, end to end"
key="$(sed -n 's/^MERCURE_PUBLISHER_JWT_KEY=//p' "$A/.env")"
docker build -q -t gwhub-realtime:test --build-context oliva="$A/scripts/oliva" "$A/realtime" >/dev/null || bad "L6 could not build the hub image"
docker run -d --name gwhub --network proxy_net --network-alias hub.gwtest.internal -e MERCURE_PUBLISHER_JWT_KEY="$key" gwhub-realtime:test >/dev/null
docker network connect --alias hub.gwtest.internal data_net gwhub
sed -i 's|^MERCURE_URL=.*|MERCURE_URL=http://hub.gwtest.internal/.well-known/mercure|' "$A/.env.backend"
knob COMPOSE_PROFILES realtime-relay
( cd "$A" && SKIP_PULL=1 timeout 900 ./scripts/deploy.sh > "$WORK/l6n.log" 2>&1 ); rc=$?
check "L6 💥 relay without a local hub and no knob: the deploy aborts, RELAY WITH NO HUB (rc $rc)" '(( rc != 0 )) && grep -q "RELAY WITH NO HUB" "$WORK/l6n.log"'
knob GATEWAY_REALTIME_UPSTREAM hub.gwtest.internal:80
( cd "$A" && SKIP_PULL=1 timeout 900 ./scripts/deploy.sh > "$WORK/l6.log" 2>&1 ); rc=$?
check "L6 with the knob: the deploy succeeds (rc $rc), announcing the hub outside the stack" '(( rc == 0 )) && grep -q "served outside this stack by \"hub.gwtest.internal\"" "$WORK/l6.log" && grep -q "realtime  REPLACED" "$WORK/l6.log"'
check "L6 no local hub runs" '[[ -z "$(docker ps -q --filter label=com.docker.compose.project=gwlive --filter label=com.docker.compose.service=realtime)" ]]'
docker run --rm --network proxy_net --entrypoint curl gwlive-backend:prod -sN --max-time 12 \
  "http://gwlive-gateway/.well-known/mercure?topic=https://oliva.dev/live" > "$WORK/l6.sub" 2>&1 &
sub=$!; sleep 3
r="$(get proxy_net http://gwlive-gateway/api/live -X POST -H 'Content-Type: application/json' -d '{"type":"reaction","payload":"gw-l6-marker"}')"
wait "$sub"
check "L6 the publish is accepted by the app (\"$r\")" '[[ "$r" == *"\"ok\":true"* ]]'
check "L6 the update reaches a subscriber connected through the app's gateway (relay → external hub)" 'grep -q "gw-l6-marker" "$WORK/l6.sub"'

echo
if (( FAILS == 0 )); then echo "gateway-upstreams-live: every assertion held"; else echo "gateway-upstreams-live: $FAILS FAILED (logs in $WORK)"; fi
exit $(( FAILS > 0 ))
