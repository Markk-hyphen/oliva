#!/usr/bin/env bash
#
# Every check on an absent slot (scaffolding B4: R8, R16), live. Three apps born from this working tree, one per
# combination class (ABSENT_CLASSES="fe api lean" picks some; CI runs one job per class), born with `./oliva init --<slot>=absent` (B6):
#   fe    a frontend-only app: backend database queue realtime scheduler absent
#   api   an API-only app: frontend absent
#   lean  the default backend alone: realtime queue scheduler absent
# Each runs the full `verify` (every step PASS or SKIP with its reason, none red); fe's doctor; the guards that read
# a state (R8: Mercure used with realtime absent, async routes with the queue absent, a crontab with the scheduler
# absent) each red naming the slot's fix; the gateway's absent routes asserted (💥 an absent snippet answering 200);
# fe and api deployed in the shared-infra simulation (proxy_net, data_net, an infra Postgres), fe's staging too.
#
#   tests/absent-live.sh [workdir]      (default: a new mktemp -d; kept on failure) — about 25 minutes cold
#
# Needs docker; refuses to run where proxy_net or data_net exist (a real shared infra). Oliva's own test.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
for n in proxy_net data_net; do
  docker network inspect "$n" >/dev/null 2>&1 && { echo "!! the network $n exists on this host: not touching a real shared infra." >&2; exit 2; }
done
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
P="abs$$"                                   # project-name prefix: abs<pid>fe, abs<pid>api, …
# ABSENT_CLASSES picks the classes (CI runs one job per class, scaffolding G); default: the three.
read -ra APPS <<< "${ABSENT_CLASSES:-fe api lean}"
for a in "${APPS[@]}"; do case "$a" in fe|api|lean) ;; *) echo "!! ABSENT_CLASSES: \"$a\" is not a class (fe api lean)"; exit 2 ;; esac; done
want() { [[ " ${APPS[*]} " == *" $1 "* ]]; }
cleanup() {
  local a p
  for a in "${APPS[@]}"; do
    [[ -d "$WORK/$P$a" ]] || continue
    for p in "$P$a" "$P$a-staging" "$P$a-dev"; do
      ( cd "$WORK/$P$a" && docker compose -p "$p" --profile '*' down -v --remove-orphans >/dev/null 2>&1 )
    done
  done
  docker rm -f "${P}pg" >/dev/null 2>&1
  docker network rm proxy_net data_net >/dev/null 2>&1
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "^$P" | xargs -r docker rmi -f >/dev/null 2>&1
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

# born <name> <absent slot>…: an app born from this working tree (cut like release) with --<slot>=absent for each,
# `env init` (production and staging). Its directory is named "$P<name>" so deploy.sh takes that project name.
born() {
  local name="$1" d="$WORK/$P$1"; shift
  git clone -q "$SRC" "$d" || return 1
  local wtdiff; wtdiff="$(cd "$SRC" && git diff HEAD --binary)"
  [[ -z "$wtdiff" ]] || ( cd "$d" && git apply --whitespace=nowarn <<< "$wtdiff" ) || return 1
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$d" )
  ( cd "$d" && git add -A && git commit -qm wt --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm "cut like release" \
    && ./oliva init "Absent $name" $(printf -- '--%s=absent ' "$@") >/dev/null 2>&1 ) || return 1
  ( cd "$d" && ./oliva env init >/dev/null 2>&1 && ./oliva env init --staging >/dev/null 2>&1 ) || return 1
  # Staging's own database, as a person provisions it (verify's env step checks staging where .env.staging exists).
  [[ " $* " == *" database "* ]] || \
    sed -i "s#^DATABASE_URL=.*#DATABASE_URL=postgresql://s_user:$(openssl rand -hex 16)@postgres:5432/s_db#" "$d/.env.staging"
}
FE="$WORK/${P}fe"; API="$WORK/${P}api"; LEAN="$WORK/${P}lean"   # real directories: deploy.sh names the project after it
# vrun <app> <port> <log> [VAR=value…]: the full verify on that app's dev stack. The dev backend runs as
# ${HOST_UID:-1000} (compose/backend/dev.yml): on a machine whose user is not 1000 (GitHub's runner) it cannot write
# the checkout's bind mounts, `migrate` exits 1 and every backend step goes red. As ci.yml's `tests` job does.
vrun() { local a="$1" port="$2" log="$3"; shift 3
  ( cd "$WORK/$P$a" && env HOST_UID="$(id -u)" HOST_GID="$(id -g)" "$@" COMPOSE_PROJECT_NAME="$P$a-dev" \
      GATEWAY_PORT="$port" DB_PORT=$((port + 37000)) timeout 1800 scripts/oliva/verify.sh ) > "$log" 2>&1; }
summary() { sed -n '/── verify:/,$p' "$1" | grep -E '^   (PASS|FAIL|SKIP|WARN) '; }
# no_red <log>: verify printed its summary and no step in it is red. A verify that died before its summary (a `die`
# inside a step, `set -e`) has no FAIL line to find: without the first half, "no step red" would hold on it.
# Captured, not piped into `grep -q` (under pipefail an early exit can kill the writer: 141, and `!` made it a pass).
no_red() { local s; s="$(summary "$1")"; [[ -n "$s" ]] && ! grep -q "^   FAIL" <<< "$s"; }
res() { summary "$1" | awk -v s="$2" '$2 == s { $1 = $1; print; exit }'; }   # res <log> <step> → "SKIP mercure (realtime absent)"

echo "── setup: one app per combination class (${APPS[*]})"
if want fe; then
  born fe backend database queue realtime scheduler || { echo "!! birth fe failed"; exit 2; }
  check "fe: no backend/, frontend/ kept, no secrets/jwt" '[[ ! -e "$FE/backend" && -d "$FE/frontend" && ! -e "$FE/secrets/jwt" ]]'
fi
if want api; then born api frontend || { echo "!! birth api failed"; exit 2; }; fi
if want lean; then
  born lean realtime queue scheduler || { echo "!! birth lean failed"; exit 2; }
  check "lean: the backend image's crontab kept (backend/scheduler/crontab), no compose/scheduler" '[[ -f "$LEAN/backend/scheduler/crontab" && ! -e "$LEAN/compose/scheduler" ]]'
fi

if want fe; then
echo "── V1 fe (frontend only): verify"
vrun fe 18201 "$WORK/v-fe.log"; rc=$?
check "verify rc 0 ($rc)" '(( rc == 0 ))'
check "no step red" 'no_red "$WORK/v-fe.log"'
for s in php-version health worker-mode dev-cache migrations schema tests gate prod-worker ci-build; do
  check "$s: SKIP (backend absent)" '[[ "$(res "$WORK/v-fe.log" $s)" == "SKIP $s (backend absent)" ]]'
done
check "mercure: SKIP (realtime absent)" '[[ "$(res "$WORK/v-fe.log" mercure)" == "SKIP mercure (realtime absent)" ]]'
check "gateway PASS: /health the gateway's 404 JSON, / the frontend's HTML" \
  '[[ "$(res "$WORK/v-fe.log" gateway)" == "PASS gateway" ]] && grep -q "^/gateway-health ok; /health 404 JSON; / 200 HTML" "$WORK/v-fe.log"'
check "no custom-backend wording (an absent backend is not \"outside Oliva's net\")" '! grep -q "outside Oliva" "$WORK/v-fe.log"'
d="$( cd "$FE" && COMPOSE_PROJECT_NAME="${P}fe-dev" GATEWAY_PORT=18201 ./oliva doctor 2>&1 )"
check "doctor: the backend's checks say \"backend absent\" ($(grep -c 'backend absent' <<< "$d") lines), never \"outside Oliva's net\"" \
  '(( $(grep -c "SKIP (backend absent" <<< "$d") >= 4 )) && ! grep -q "outside Oliva" <<< "$d"'
# 💥 the absent route's snippet answering 200 (dev bind-mounts gateway/slots): the gateway step must go red.
cp "$FE/gateway/slots/backend.absent.caddy" "$WORK/backend.absent.bak"
sed -i 's/"status":404/"status":200/; s/ 404$/ 200/' "$FE/gateway/slots/backend.absent.caddy"
check "(setup) the mutation is in: backend.absent answers 200" 'grep -q "\` 200$" "$FE/gateway/slots/backend.absent.caddy" && ! grep -q " 404$" "$FE/gateway/slots/backend.absent.caddy"'
( cd "$FE" && COMPOSE_PROJECT_NAME="${P}fe-dev" GATEWAY_PORT=18201 docker compose restart gateway >/dev/null 2>&1 )
vrun fe 18201 "$WORK/v-fe-b.log" OLIVA_VERIFY_ONLY=gateway
check "💥 backend.absent answering 200: the gateway step red, naming the absent backend" \
  '[[ "$(res "$WORK/v-fe-b.log" gateway)" == "FAIL gateway" ]] && grep -q "expected 404 application/json: the backend is absent" "$WORK/v-fe-b.log"'
cp "$WORK/backend.absent.bak" "$FE/gateway/slots/backend.absent.caddy"
( cd "$FE" && COMPOSE_PROJECT_NAME="${P}fe-dev" GATEWAY_PORT=18201 docker compose restart gateway >/dev/null 2>&1 )
echo "GATEWAY_BACKEND_UPSTREAM=api.example.org:443" >> "$FE/.env"
( cd "$FE" && COMPOSE_PROJECT_NAME="${P}fe-dev" GATEWAY_PORT=18201 docker compose up -d gateway >/dev/null 2>&1 )
vrun fe 18201 "$WORK/v-fe-k.log" OLIVA_VERIFY_ONLY=gateway
check "a knob for the absent backend: /health not judged, said" \
  '[[ "$(res "$WORK/v-fe-k.log" gateway)" == "PASS gateway" ]] && grep -q "/health goes to GATEWAY_BACKEND_UPSTREAM (not checked)" "$WORK/v-fe-k.log"'
sed -i '/^GATEWAY_BACKEND_UPSTREAM=/d' "$FE/.env"
( cd "$FE" && COMPOSE_PROJECT_NAME="${P}fe-dev" docker compose --profile '*' down -v --remove-orphans >/dev/null 2>&1 )
fi

if want api; then
echo "── V2 api (API only): verify"
vrun api 18202 "$WORK/v-api.log"; rc=$?
check "verify rc 0 ($rc), no step red" '(( rc == 0 )) && no_red "$WORK/v-api.log"'
check "the backend's steps run (health, migrations, tests, gate PASS)" \
  '[[ "$(res "$WORK/v-api.log" health) $(res "$WORK/v-api.log" migrations) $(res "$WORK/v-api.log" tests) $(res "$WORK/v-api.log" gate)" == "PASS health PASS migrations PASS tests PASS gate" ]]'
check "gateway PASS: /health 200 JSON, / the gateway's 404" 'grep -q "^/gateway-health ok; /health 200 JSON; / 404;" "$WORK/v-api.log"'
cp "$API/gateway/slots/frontend.absent.caddy" "$WORK/frontend.absent.bak"
sed -i 's/ 404$/ 200/' "$API/gateway/slots/frontend.absent.caddy"
check "(setup) the mutation is in: frontend.absent answers 200" 'grep -q " 200$" "$API/gateway/slots/frontend.absent.caddy" && ! grep -q " 404$" "$API/gateway/slots/frontend.absent.caddy"'
( cd "$API" && COMPOSE_PROJECT_NAME="${P}api-dev" GATEWAY_PORT=18202 docker compose restart gateway >/dev/null 2>&1 )
vrun api 18202 "$WORK/v-api-b.log" OLIVA_VERIFY_ONLY=gateway
check "💥 frontend.absent answering 200: the gateway step red, naming the absent frontend" \
  '[[ "$(res "$WORK/v-api-b.log" gateway)" == "FAIL gateway" ]] && grep -q "expected 404: the frontend is absent" "$WORK/v-api-b.log"'
cp "$WORK/frontend.absent.bak" "$API/gateway/slots/frontend.absent.caddy"
( cd "$API" && COMPOSE_PROJECT_NAME="${P}api-dev" docker compose --profile '*' down -v --remove-orphans >/dev/null 2>&1 )
fi

if want lean; then
echo "── V3 lean (the default backend alone): verify, then the guards that read a state"
vrun lean 18203 "$WORK/v-lean.log"; rc=$?
check "verify rc 0 ($rc), no step red" '(( rc == 0 )) && no_red "$WORK/v-lean.log"'
check "mercure: SKIP (realtime absent); health PASS" \
  '[[ "$(res "$WORK/v-lean.log" mercure)" == "SKIP mercure (realtime absent)" && "$(res "$WORK/v-lean.log" health)" == "PASS health" ]]'
( cd "$LEAN" && COMPOSE_PROJECT_NAME="${P}lean-dev" docker compose --profile '*' down -v --remove-orphans >/dev/null 2>&1 )
# R8: the demo's LiveController back (init without --demo removed it): Mercure used, realtime absent.
( cd "$LEAN" && git show "$(git rev-list -n1 HEAD -- backend/src/Controller/LiveController.php)^:backend/src/Controller/LiveController.php" \
    > backend/src/Controller/LiveController.php ) 2>/dev/null
check "(setup) LiveController.php restored, it uses Mercure" 'grep -qF "Symfony\Component\Mercure" "$LEAN/backend/src/Controller/LiveController.php"'
vrun lean 18203 "$WORK/v-lean-r8.log" OLIVA_VERIFY_ONLY=queue
check "💥 R8: Mercure in backend/src, realtime absent → queue red naming ./oliva slot realtime default" \
  '[[ "$(res "$WORK/v-lean-r8.log" queue)" == "FAIL queue" ]] && grep -q "REALTIME SLOT ABSENT" "$WORK/v-lean-r8.log" && grep -q "./oliva slot realtime default" "$WORK/v-lean-r8.log"'
rm "$LEAN/backend/src/Controller/LiveController.php"
sed -i "s|^            # 'App\\\\Message\\\\IngestSourceMessage': ingest|            'App\\\\Message\\\\IngestSourceMessage': ingest|" "$LEAN/backend/config/packages/messenger.yaml"
check "(setup) an asynchronous route in messenger.yaml" 'grep -qE "^            .App.Message.IngestSourceMessage.: ingest" "$LEAN/backend/config/packages/messenger.yaml"'
vrun lean 18203 "$WORK/v-lean-q.log" OLIVA_VERIFY_ONLY=queue
check "💥 an async route, queue absent → queue red naming ./oliva slot queue default" \
  '[[ "$(res "$WORK/v-lean-q.log" queue)" == "FAIL queue" ]] && grep -q "QUEUE SLOT ABSENT" "$WORK/v-lean-q.log" && grep -q "./oliva slot queue default" "$WORK/v-lean-q.log"'
( cd "$LEAN" && git checkout -q -- backend/config/packages/messenger.yaml )
echo '*/5 * * * * echo tick' >> "$LEAN/backend/scheduler/crontab"
vrun lean 18203 "$WORK/v-lean-c.log" OLIVA_VERIFY_ONLY=queue
check "💥 a crontab task, scheduler absent → queue red naming ./oliva slot scheduler default" \
  '[[ "$(res "$WORK/v-lean-c.log" queue)" == "FAIL queue" ]] && grep -q "CRONTAB WITH NO SCHEDULER" "$WORK/v-lean-c.log" && grep -q "./oliva slot scheduler default" "$WORK/v-lean-c.log"'
( cd "$LEAN" && git checkout -q -- backend/scheduler/crontab )
vrun lean 18203 "$WORK/v-lean-0.log" OLIVA_VERIFY_ONLY=queue
check "control: the three restored → queue PASS" '[[ "$(res "$WORK/v-lean-0.log" queue)" == "PASS queue" ]]'
fi

if want fe || want api; then
echo "── D deploys in the shared-infra simulation"
docker network create proxy_net >/dev/null && docker network create data_net >/dev/null
if want api; then
docker run -d --name "${P}pg" --label com.docker.compose.project=infra --network data_net --network-alias postgres \
  -e POSTGRES_USER=app -e POSTGRES_PASSWORD=abs-pw-not-public -e POSTGRES_DB="${P}api" pgvector/pgvector:pg15 >/dev/null
for _ in $(seq 60); do docker exec "${P}pg" pg_isready -U app >/dev/null 2>&1 && break; sleep 1; done
sed -i '/^DATABASE_URL=/d' "$API/.env"; echo "DATABASE_URL=postgresql://app:abs-pw-not-public@postgres:5432/${P}api" >> "$API/.env"
fi
# edge <alias> <path> → "<code> <content type>" from inside proxy_net, as the edge proxy sees the app.
edge() { docker run --rm --network proxy_net curlimages/curl:latest -s -o /dev/null -w '%{http_code} %{content_type}' --max-time 5 "http://$1$2" 2>/dev/null; }
if want fe; then
( cd "$FE" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/d-fe.log" 2>&1 ); rc=$?
check "fe deploy.sh rc 0 ($rc)" '(( rc == 0 ))'
check "fe deploy: the image gate says SKIP (backend absent)" 'grep -q "SKIP  image gate (backend absent" "$WORK/d-fe.log"'
r="$(edge "${P}fe-gateway" /health) | $(edge "${P}fe-gateway" /)"
check "fe served: /health the gateway's 404 JSON, / 200 HTML ($r)" '[[ "$r" == "404 application/json | 200 text/html"* ]]'
( cd "$FE" && SKIP_PULL=1 timeout 1500 ./scripts/deploy-staging.sh > "$WORK/ds-fe.log" 2>&1 ); rc=$?
check "fe deploy-staging.sh rc 0 ($rc), seeding skipped out loud" '(( rc == 0 )) && grep -q "seeding: SKIP (backend absent" "$WORK/ds-fe.log"'
r="$(edge "${P}fe-staging-gateway" /)"; check "fe staging served: / 200 HTML ($r)" '[[ "$r" == "200 text/html"* ]]'
fi
if want api; then
( cd "$API" && SKIP_PULL=1 timeout 1500 ./scripts/deploy.sh > "$WORK/d-api.log" 2>&1 ); rc=$?
check "api deploy.sh rc 0 ($rc), the image gate ran" '(( rc == 0 )) && ! grep -q "SKIP  image gate" "$WORK/d-api.log"'
r="$(edge "${P}api-gateway" /health) | $(edge "${P}api-gateway" /)"
check "api served: /health 200 JSON, / the gateway's 404 ($r)" '[[ "$r" == "200 application/json | 404"* ]]'
fi
fi

echo
if (( FAILS )); then
  # What each run said, so a red in CI can be read without the work dir (left on the runner): verify's summary, or
  # the log's end when it died before printing one; the end of each deploy's log.
  for f in "$WORK"/v-*.log "$WORK"/d*-*.log; do
    [[ -f "$f" ]] || continue
    echo "── ${f##*/}"
    if [[ "${f##*/}" == v-* ]] && grep -q '^── verify:' "$f"; then sed -n '/^── verify:/,$p' "$f"
      grep -E '^!!|^ERROR|didn.t complete|unhealthy' "$f" | tail -15 | sed 's/^/   | /'
    else tail -25 "$f" | sed 's/^/   | /'; fi
  done
  echo "absent-live: $FAILS assertion(s) failed (work dir kept: $WORK)"; exit 1
fi
echo "absent-live: every assertion held"
