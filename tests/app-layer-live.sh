#!/usr/bin/env bash
#
# The app's compose layer, live (docs/roadmap/epics/E-backend-slot.md, phase D). By the real path: an app
# born from this checkout (cut like `release`), a service of its own in compose.app.yml that its backend
# calls, the shared-infra simulation, the real deploy scripts.
#
#   step 2:  L1 dev: a bare `docker compose up` starts the layer service, the backend reaches it, also run
#            from a subdirectory · L2 deploy.sh (shared infra): the layer service runs in production, the
#            backend reaches it · L3 deploy-staging.sh: staging's own service, interpolated from .env THEN
#            .env.staging (M20) · L4 a service removed from the layer is gone after the next deploy
#            (orphans) · L5 a profile-gated layer service is gone after down.sh · L6 💥 an unresolvable
#            layer: the deploy stops at env check, before `down`, the stack serving · L7 💥 an image that
#            cannot be pulled: the deploy stops before `down` (X34) · L8 the deploy re-executes itself
#            after a pull that moved HEAD (N1), once
#   step 3:  L2/L3 the layer block before `down` and the status line after `up` · L9 💥 one of Oliva's
#            variables on the backend: stopped at the layer check, after build and pull, before `down`, the
#            stack serving · L10 💥 a restart policy with no healthcheck: same · L11 💥 a writable bind of the
#            checkout: the staging deploy stops before `down` · L12 an empty layer: nothing about it printed
#   step 9:  L13 standalone production by the README's commands (no deploy script): the layer service runs
#
#   tests/app-layer-live.sh [workdir]      about 15 minutes (builds the prod and staging images)
#
# Creates the docker networks proxy_net and data_net (refuses to run if they exist: a real shared infra
# might be on this host) and removes everything it made on exit.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

for n in proxy_net data_net; do
  docker network inspect "$n" >/dev/null 2>&1 && { echo "!! the network $n exists on this host: not touching a real shared infra." >&2; exit 2; }
done

ORIGIN="$WORK/origin.git"
A="$WORK/lylive"            # the app; its directory name is its project name for the deploys
DEVP=lylivedev              # project name of the dev runs
cleanup() {
  ( cd "$A" 2>/dev/null || exit 0
    for p in "$DEVP" lylive lylive-staging; do docker compose -p "$p" --profile '*' down -v --remove-orphans >/dev/null 2>&1; done )
  for p in "$DEVP" lylive lylive-staging; do
    docker ps -aq --filter "label=com.docker.compose.project=$p" | xargs -r docker rm -f >/dev/null 2>&1
  done
  docker rm -f lypg >/dev/null 2>&1
  docker network rm proxy_net data_net >/dev/null 2>&1
  [[ -d "$A" ]] && docker run --rm -v "$A:/x" alpine sh -c 'rm -rf /x/secrets /x/.oliva /x/backend/var/cache' >/dev/null 2>&1
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "^($DEVP|lylive|lylive-staging)-" | xargs -r docker rmi -f >/dev/null 2>&1
  local left
  left="$(docker ps -a --format '{{.Names}}' | grep -E "^($DEVP|lylive|lypg)" | tr '\n' ' ')"
  docker network inspect proxy_net >/dev/null 2>&1 && left+="network:proxy_net "
  [[ -z "$left" ]] || echo "!! cleanup left behind: $left" >&2
  true
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

knob() { sed -i "/^$1=/d" "$A/.env"; [[ $# -lt 2 ]] || echo "$1=$2" >> "$A/.env"; }
health() { docker run --rm --network proxy_net --entrypoint curl lylive-backend:prod -s --max-time 5 "http://$1-gateway/health" 2>/dev/null || echo "NO ANSWER"; }
# The layer service: busybox httpd answering "<who> greeting=<GREETING>", with a healthcheck.
layer() {   # layer [extra yaml appended under services:]
  cat > "$A/compose.app.yml" <<YAML
# The test's layer: a renderer-like service the backend calls at http://pdf/.
services:
  pdf:
    image: busybox:1.36
    command: ["sh", "-c", "mkdir -p /w && echo \"pdf greeting=\$\$GREETING\" > /w/index.html && exec httpd -f -p 80 -h /w"]
    environment:
      GREETING: "\${GREETING:-unset}"
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://127.0.0.1/"]
      interval: 2s
      retries: 10
    restart: unless-stopped
    networks: [app_network]
${1:-}
YAML
}
from_backend() {   # from_backend <compose…> → what the backend gets from http://pdf/
  "$@" exec -T backend curl -s --max-time 5 http://pdf/ 2>/dev/null || echo "NO ANSWER"
}

# ── The app: born from this checkout's working tree, cut like `release`, served by a bare origin ──
git clone -q "$SRC" "$A" || exit 1
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$A" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$A" )
( cd "$SRC" && git ls-files --deleted -z ) | ( cd "$A" && xargs -0 -r rm -f )
( cd "$A" && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "cut like release" && ./oliva init "Ly Live" --demo >/dev/null 2>&1 ) || { echo "!! could not make the app" >&2; exit 1; }
layer
( cd "$A" && git add -A && git commit -qm "born, with a layer service" )
git clone -q --bare "$A" "$ORIGIN" && git -C "$A" remote remove origin 2>/dev/null; git -C "$A" remote add origin "$ORIGIN" \
  && git -C "$A" fetch -q origin && git -C "$A" branch -q -u origin/main 2>/dev/null || git -C "$A" branch -q -u "origin/$(git -C "$A" branch --show-current)"
knob GATEWAY_PORT 18081
knob GREETING from-prod-env

echo "── L1 dev: a bare docker compose starts the layer service; the backend reaches it"
( cd "$A" && docker compose -p "$DEVP" up -d --build --wait ) > "$WORK/l1.log" 2>&1; rc=$?
check "L1 up --wait succeeds (rc $rc)" '(( rc == 0 ))'
r="$(cd "$A" && from_backend docker compose -p "$DEVP")"
check "L1 the backend reaches pdf (\"$r\")" '[[ "$r" == "pdf greeting=from-prod-env" ]]'
r="$(cd "$A/backend/src" && docker compose -p "$DEVP" ps --services 2>/dev/null | tr '\n' ' ')"
check "L1 from backend/src, a bare docker compose sees the layer service (M13)" '[[ " $r " == *" pdf "* ]]'
( cd "$A" && docker compose -p "$DEVP" --profile '*' down -v >/dev/null 2>&1 )

# ── Shared infra ──
docker network create proxy_net >/dev/null && docker network create data_net >/dev/null
# Infra's postgres carries infra's project label, as a real one does (Compose project `infra`, decision S5):
# since phase D step 6 a container answering `postgres` on data_net under any other owner stops the deploy (X35).
docker run -d --name lypg --label com.docker.compose.project=infra --network data_net --network-alias postgres -e POSTGRES_USER=app -e POSTGRES_PASSWORD=ly-pw-not-public \
  -e POSTGRES_DB=lylive pgvector/pgvector:pg15 >/dev/null
for _ in $(seq 30); do docker exec lypg pg_isready -U app >/dev/null 2>&1 && break; sleep 1; done
docker exec lypg createdb -U app lylive_staging
knob DATABASE_URL postgresql://app:ly-pw-not-public@postgres:5432/lylive
# Staging gets its own secrets and key pair (the runbook's step 2; X36, required since phase D step 6).
( cd "$A" && ./oliva env init --staging >/dev/null 2>&1 ) || { echo "!! env init --staging failed" >&2; exit 1; }
sed -i '/^DATABASE_URL=/d' "$A/.env.staging"; echo 'DATABASE_URL=postgresql://app:ly-pw-not-public@postgres:5432/lylive_staging' >> "$A/.env.staging"
echo "GREETING=from-staging-env" >> "$A/.env.staging"

echo "── L2 deploy.sh: the layer service runs in production; the backend reaches it"
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l2.log" 2>&1 ); rc=$?
check "L2 the deploy succeeds (rc $rc)" '(( rc == 0 ))'
PRODC=(docker compose -p lylive $(cd "$A" && ./oliva compose-files shared))
r="$(cd "$A" && from_backend "${PRODC[@]}")"
check "L2 production's backend reaches pdf (\"$r\")" '[[ "$r" == "pdf greeting=from-prod-env" ]]'
check "L2 health through the app's gateway" '[[ "$(health lylive)" == *"\"status\":\"ok\""* ]]'
check "L2 the layer block, before down: 1 added, the pdf line" 'grep -q "^>> layer (compose.app.yml, shared): 1 service(s) added, 0 of Oliva" "$WORK/l2.log" && grep -q "^   + pdf  busybox:1.36  networks: app_network  healthcheck$" "$WORK/l2.log" && (( $(grep -n "^>> layer (" "$WORK/l2.log" | cut -d: -f1) < $(grep -n "^>> down" "$WORK/l2.log" | cut -d: -f1) ))'
check "L2 after up: layer: pdf healthy" 'grep -qx "   layer: pdf healthy" "$WORK/l2.log"'
check "L2 the deploy pulled before down (X34: the pull line comes before the down)" '(( $(grep -n "^>> pull" "$WORK/l2.log" | cut -d: -f1) < $(grep -n "^>> down" "$WORK/l2.log" | cut -d: -f1) ))'

echo "── L3 deploy-staging.sh: staging's own pdf, staging's value (M20)"
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy-staging.sh > "$WORK/l3.log" 2>&1 ); rc=$?
check "L3 the staging deploy succeeds (rc $rc)" '(( rc == 0 ))'
STGC=(docker compose -p lylive-staging $(cd "$A" && ./oliva compose-files staging))
r="$(cd "$A" && from_backend "${STGC[@]}")"
check "L3 staging's backend reaches staging's pdf, with staging's value (\"$r\")" '[[ "$r" == "pdf greeting=from-staging-env" ]]'
r="$(cd "$A" && from_backend "${PRODC[@]}")"
check "L3 production's pdf untouched (\"$r\")" '[[ "$r" == "pdf greeting=from-prod-env" ]]'
check "L3 the staging layer block and status line" 'grep -q "^>> layer (compose.app.yml, staging): 1 service(s) added" "$WORK/l3.log" && grep -qx "   layer: pdf healthy" "$WORK/l3.log"'

echo "── L4 a service removed from the layer is gone after the next deploy (orphans)"
layer '  extra:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    healthcheck: {test: ["CMD", "true"], interval: 2s}
    networks: [app_network]'
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l4a.log" 2>&1 ); rc=$?
check "L4 deploy with extra (rc $rc): extra runs" '(( rc == 0 )) && [[ -n "$(docker ps -q --filter name=^lylive-extra-1$)" ]]'
layer
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l4b.log" 2>&1 ); rc=$?
check "L4 deploy without it (rc $rc): extra gone" '(( rc == 0 )) && [[ -z "$(docker ps -aq --filter name=^lylive-extra-1$)" ]]'

echo "── L5 a profile-gated layer service is gone after down.sh"
layer '  tools:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    healthcheck: {test: ["CMD", "true"], interval: 2s}
    profiles: [tools]
    networks: [app_network]'
knob COMPOSE_PROFILES realtime,realtime-relay,tools
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l5a.log" 2>&1 ); rc=$?
check "L5 deploy with the profile on (rc $rc): tools runs" '(( rc == 0 )) && [[ -n "$(docker ps -q --filter name=^lylive-tools-1$)" ]]'
knob COMPOSE_PROFILES realtime,realtime-relay
( cd "$A" && timeout 600 ./scripts/down.sh > "$WORK/l5b.log" 2>&1 ); rc=$?
check "L5 down.sh with the profile off in .env (rc $rc): tools gone too" '[[ -z "$(docker ps -aq --filter name=^lylive-tools-1$)" ]]'
layer
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l5c.log" 2>&1 ) || bad "L5 could not bring production back"

echo "── L6 💥 an unresolvable layer: stopped at env check, before down, the stack serving"
cp "$A/compose.app.yml" "$WORK/layer.good"
printf 'services:\n  pdf:\n    image: [this is not\n' > "$A/compose.app.yml"
( cd "$A" && SKIP_PULL=1 timeout 600 ./scripts/deploy.sh > "$WORK/l6.log" 2>&1 ); rc=$?
check "L6 the deploy aborts (rc $rc)" '(( rc != 0 ))'
check "L6 at env check, naming the file" 'grep -q "Compose cannot resolve this stack" "$WORK/l6.log" && grep -q "The YAML that does not parse: compose.app.yml" "$WORK/l6.log"'
check "L6 no build, no down ran" '! grep -q "^>> build" "$WORK/l6.log" && ! grep -q "^>> down" "$WORK/l6.log"'
check "L6 the stack still serves" '[[ "$(health lylive)" == *"\"status\":\"ok\""* ]]'
cp "$WORK/layer.good" "$A/compose.app.yml"

echo "── L7 💥 an image that cannot be pulled: stopped before down (X34)"
sed -i 's|    image: busybox:1.36|    image: busybox:does-not-exist-oliva-x34|' "$A/compose.app.yml"
( cd "$A" && SKIP_PULL=1 timeout 600 ./scripts/deploy.sh > "$WORK/l7.log" 2>&1 ); rc=$?
check "L7 the deploy aborts at the pull (rc $rc)" '(( rc != 0 )) && grep -q "an image could not be pulled" "$WORK/l7.log"'
check "L7 no down ran; the stack still serves" '! grep -q "^>> down" "$WORK/l7.log" && [[ "$(health lylive)" == *"\"status\":\"ok\""* ]]'
cp "$WORK/layer.good" "$A/compose.app.yml"

echo "── L8 the deploy re-executes itself after a pull that moved HEAD (N1), once"
( cd "$A" && git add -A && git commit -qm "local state" --allow-empty && git push -q origin HEAD 2>/dev/null )
W2="$WORK/pusher"; git clone -q "$ORIGIN" "$W2"
( cd "$W2" && sed -i 's|^echo ">> env check"$|echo ">> env check"; echo ">> MARKER: the new deploy.sh is running"|' scripts/deploy.sh \
  && git commit -qam "a new deploy.sh" && git push -q origin HEAD )
( cd "$A" && timeout 1500 ./scripts/deploy.sh > "$WORK/l8.log" 2>&1 ); rc=$?
check "L8 the deploy succeeds (rc $rc)" '(( rc == 0 ))'
check "L8 it says it runs the new script, once" '[[ "$(grep -c "running the new" "$WORK/l8.log")" == 1 ]]'
check "L8 the new script's code ran (its marker)" 'grep -q "MARKER: the new deploy.sh is running" "$WORK/l8.log"'
check "L8 one git pull only" '[[ "$(grep -c "^>> git pull" "$WORK/l8.log")" == 1 ]]'

# refused <id> <log> <reason needle>: aborted at the layer check, after build and pull, before down, serving
refused() {
  local log="$2" needle="$3"
  check "$1 the deploy aborts at the layer check (rc $rc)" '(( rc != 0 )) && grep -q "DEPLOY ABORTED: compose.app.yml asks for something a layer may not do" "$WORK/$log"'
  check "$1 for its reason" 'grep -qF -- "$needle" "$WORK/$log"'
  check "$1 after build and pull, before down" 'grep -q "^>> pull" "$WORK/$log" && ! grep -q "^>> down" "$WORK/$log"'
}
echo "── L9 💥 one of Oliva's variables on the backend: stopped before down, the stack serving"
( cd "$A" && git checkout -q -- compose.app.yml 2>/dev/null; true )
cp "$WORK/layer.good" "$A/compose.app.yml"
layer '  backend:
    environment:
      APP_ENV: dev'
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l9.log" 2>&1 ); rc=$?
refused L9 l9.log "backend: compose.app.yml sets APP_ENV, one of Oliva's variables"
check "L9 the stack still serves" '[[ "$(health lylive)" == *"\"status\":\"ok\""* ]]'

echo "── L10 💥 a restart policy with no healthcheck: stopped before down"
layer '  loop:
    image: busybox:1.36
    command: ["sh", "-c", "exit 1"]
    restart: unless-stopped
    networks: [app_network]'
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l10.log" 2>&1 ); rc=$?
refused L10 l10.log "loop: restart: unless-stopped with no healthcheck in compose.app.yml"
check "L10 the stack still serves" '[[ "$(health lylive)" == *"\"status\":\"ok\""* ]]'

echo "── L11 💥 a writable bind of the checkout: the staging deploy stops before down"
mkdir -p "$A/pdf-data"
layer '  writer:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    healthcheck: {test: ["CMD", "true"], interval: 2s}
    restart: unless-stopped
    volumes: ["./pdf-data:/data"]
    networks: [app_network]'
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy-staging.sh > "$WORK/l11.log" 2>&1 ); rc=$?
refused L11 l11.log "writer: a writable bind of the checkout (pdf-data → /data) in compose.app.yml"
r="$(cd "$A" && from_backend "${STGC[@]}")"
check "L11 staging still serves (\"$r\")" '[[ "$r" == "pdf greeting=from-staging-env" ]]'

echo "── L12 an empty layer: the deploy says nothing about it"
printf 'services: {}\n' > "$A/compose.app.yml"
( cd "$A" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/l12.log" 2>&1 ); rc=$?
check "L12 the deploy succeeds (rc $rc), no layer line before or after up" '(( rc == 0 )) && ! grep -qE "^>> layer|^   layer:" "$WORK/l12.log"'

echo "── L13 standalone production (the README's commands, no deploy script): the layer service runs"
( cd "$A" && ./scripts/down.sh > "$WORK/l13-down.log" 2>&1; ./scripts/down-staging.sh >> "$WORK/l13-down.log" 2>&1 )
layer
knob DATABASE_URL                                  # standalone: derived from POSTGRES_* by env init, like a new app
( cd "$A" && ./oliva env init > "$WORK/l13-env.log" 2>&1 \
  && OLIVA_STACK=prod docker compose $(./oliva compose-files prod) build > "$WORK/l13.log" 2>&1 \
  && OLIVA_STACK=prod docker compose $(./oliva compose-files prod) up -d --wait --wait-timeout 300 >> "$WORK/l13.log" 2>&1 ); rc=$?
STDC=(docker compose $(cd "$A" && ./oliva compose-files prod))   # project: the directory's name
r="$(cd "$A" && from_backend "${STDC[@]}")"
check "L13 up --wait (rc $rc); the backend reaches the layer service (\"$r\")" '(( rc == 0 )) && [[ "$r" == "pdf greeting=from-prod-env" ]]'
check "L13 no data_net, no proxy_net: the standalone topology" '[[ -z "$(cd "$A" && "${STDC[@]}" ps -q | xargs -r docker inspect --format "{{range \$k, \$v := .NetworkSettings.Networks}}{{\$k}} {{end}}" | tr " " "\n" | grep -E "^(data_net|proxy_net)$")" ]]'
st="$(cd "$A" && source scripts/lib/compose-files.sh && source scripts/lib/layer-guard.sh && layer_guard verify prod >/dev/null 2>&1; oliva_compose prod && layer_status "${OLIVA_COMPOSE[@]}" 2>&1)"
check "L13 the layer's status line: \"$st\"" '[[ "$st" == *"layer: pdf healthy"* ]]'

echo
if (( FAILS )); then echo "app-layer-live: $FAILS FAILED (logs in $WORK)"; exit 1; fi
echo "app-layer-live: all passed"
