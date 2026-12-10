#!/usr/bin/env bash
#
# The gateway by slot (scaffolding B2: OM7 with R3), live. An app born from this working tree, its slots
# made absent through .oliva-app (phase B simulated: the `pending` lines removed), the gateway's environment
# read from each stack's real compose list (`config`), then the real gateway image (built from the app's
# gateway/, no mounts: what production runs) started with it in front of stub upstreams that always run.
# So the chain marker → compose files → OLIVA_GATEWAY_* → gateway/slots/*.caddy is tested whole.
#
#   tests/gateway-slots.sh [workdir]      (default: a new mktemp -d; kept on failure) — about 4 minutes
#
# Every combination of backend, realtime, frontend absent on dev, prod, shared and staging; the knobs
# (present and absent, production's and staging's); 💥 R3 (the presence in the gateway's staging file), a typo
# and an empty state, an absent slot with its container still running, a layer setting a state; the dev stack
# with its bind mount. Needs docker. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
NET="gwslots-$$"; IMG="gwslots-$$:test"; A="$WORK/app"
cleanup() {
  docker rm -f $(docker ps -aq --filter "label=gwslots=$NET") >/dev/null 2>&1
  # The dev stack, by its project's label: never through "$A" (on success $WORK is removed before this trap runs, and
  # a `cd "$A" && compose down` then did nothing: every green run left its dev gateway up, on its host port).
  docker rm -f $(docker ps -aq --filter "label=com.docker.compose.project=$NET-dev") >/dev/null 2>&1
  docker network rm $(docker network ls -q --filter "label=com.docker.compose.project=$NET-dev") >/dev/null 2>&1
  docker network rm "$NET" >/dev/null 2>&1; docker image rm -f "$IMG" >/dev/null 2>&1
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

echo "── setup: an app born from this working tree, its gateway image, stub upstreams"
git clone -q "$SRC" "$A" || { echo "!! clone failed"; exit 2; }
wtdiff="$(cd "$SRC" && git diff HEAD --binary)"   # empty on a clean tree (CI): nothing to apply
[[ -z "$wtdiff" ]] || ( cd "$A" && git apply --whitespace=nowarn <<< "$wtdiff" ) || { echo "!! the working tree's diff does not apply"; exit 2; }
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$A" )
( cd "$A" && git add -A && git commit -qm wt --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm "cut like release" \
  && ./oliva init "Gateway Slots" >/dev/null 2>&1 \
  && ./oliva env init >/dev/null 2>&1 && ./oliva env init --staging >/dev/null 2>&1 ) || { echo "!! birth failed"; exit 2; }
sed -i '/^pending /d' "$A/scripts/oliva/slot-states.txt"   # phase B simulated: absent is a state the reader accepts
cp "$A/.oliva-app" "$WORK/marker"
docker build -q -t "$IMG" "$A/gateway" >/dev/null || { echo "!! the gateway image does not build"; exit 2; }
docker network create --label "gwslots=$NET" "$NET" >/dev/null
# A stub answers its own name on :80 and :3000 (Vite's port, the dev frontend's upstream).
stub() { docker run -d --rm --label "gwslots=$NET" --name "$NET-$1" --network "$NET" --network-alias "$1" caddy:2.11.9 \
  sh -c "printf ':80, :3000 {\n\trespond \"$1\"\n}\n' > /tmp/C && caddy run --config /tmp/C --adapter caddyfile" >/dev/null; }
for s in backend realtime frontend ext; do stub "$s"; done
docker run -d --rm --label "gwslots=$NET" --name "$NET-curl" --network "$NET" --entrypoint sleep curlimages/curl:latest infinity >/dev/null
cx() { docker exec "$NET-curl" curl -s --max-time 5 "$@"; }   # busybox wget prints no body on a 404: curl does

# marker <absent slot>…: .oliva-app with those slots absent, compose.state.yml rendered from it.
marker() { local s; cp "$WORK/marker" "$A/.oliva-app"; for s in "$@"; do echo "$s=absent" >> "$A/.oliva-app"; done
  ( cd "$A" && source scripts/lib/compose-files.sh && oliva_render_state ); }
# gwenv <dir> <stack> [VAR=value…]: the gateway's environment in that stack, as `-e` arguments, one per line.
gwenv() { local d="$1" st="$2"; shift 2
  ( cd "$d" && source scripts/lib/compose-files.sh && oliva_compose "$st" && env "$@" "${OLIVA_COMPOSE[@]}" -p gw config --format json ) 2>"$WORK/config.err" \
    | python3 -c 'import json,sys; [print(f"{k}={v}") for k,v in json.load(sys.stdin)["services"]["gateway"].get("environment",{}).items()]'; }
# probe <env file>: starts the image with that environment, prints the codes of /api/x /health / /.well-known/mercure
# /gateway-health and the bodies of /api/x and /, or DOWN.
probe() { local e=() l c p
  while IFS= read -r l; do [[ -n "$l" ]] && e+=(-e "$l"); done < "$1"
  docker rm -f "$NET-gw" >/dev/null 2>&1
  docker run -d --label "gwslots=$NET" --name "$NET-gw" --network "$NET" "${e[@]}" "$IMG" >/dev/null || { echo DOWN; return; }
  for _ in $(seq 20); do docker exec "$NET-gw" wget -q -O- http://localhost/gateway-health >/dev/null 2>&1 && break; sleep 0.25
    [[ "$(docker inspect -f '{{.State.Running}}' "$NET-gw" 2>/dev/null)" == true ]] || { echo DOWN; return; }; done
  c=""; for p in /api/x /health / /.well-known/mercure /gateway-health; do c+="$(cx -o /dev/null -w '%{http_code}' "http://$NET-gw$p") "; done
  echo "${c% } | $(cx "http://$NET-gw/api/x") | $(cx "http://$NET-gw/")"
}
# want <absent…>: the codes that state must give (stubs always running, no knob).
want() { local be=200 rt=200 fe=200 s
  for s in "$@"; do case $s in backend) be=404;; realtime) rt=404;; frontend) fe=404;; esac; done
  echo "$be $be $fe $rt 200"; }

echo "── every combination of absent gateway slots, every stack (stubs of all three always running)"
for combo in "" backend realtime frontend "backend realtime" "backend frontend" "realtime frontend" "backend realtime frontend"; do
  # shellcheck disable=SC2086 # $combo is a word list on purpose
  marker $combo || { bad "absent=[$combo]: render failed"; continue; }
  for st in dev prod shared staging; do
    gwenv "$A" "$st" > "$WORK/env" || { bad "absent=[$combo] $st: config failed: $(head -c 160 "$WORK/config.err")"; continue; }
    # shellcheck disable=SC2086
    got="$(probe "$WORK/env")"; w="$(want $combo)"
    if [[ "${got%% |*}" == "$w" ]]; then ok "absent=[${combo:-none}] $st: $w"
    else bad "absent=[${combo:-none}] $st: want $w, got $got ($(grep OLIVA_GATEWAY "$WORK/env" | tr '\n' ' '))"; fi
  done
done
marker backend; gwenv "$A" prod > "$WORK/env"; got="$(probe "$WORK/env")"
[[ "$got" == *'{"error":"no backend in this app","status":404}'* ]] && ok "backend absent, its container still running: /api/x a 404 JSON naming it" || bad "absent backend body: $got"
cx -D - -o /dev/null "http://$NET-gw/api/x" | grep -qi '^Content-Type: application/json' && ok "… with Content-Type: application/json" || bad "absent backend: no JSON content type"

echo "── the knobs: -external, present and absent; staging reads its own"
kn() {   # kn <label> <stack> <absent slot or -> <want /api/x body> <VAR=value…>
  local label="$1" st="$2" ab="$3" wb="$4"; shift 4
  if [[ "$ab" == - ]]; then marker; else marker "$ab"; fi
  gwenv "$A" "$st" "$@" > "$WORK/env" || { bad "$label: config failed"; return; }
  got="$(probe "$WORK/env")"; body="$(cut -d'|' -f2 <<< "$got" | sed 's/^ *//; s/ *$//')"
  [[ "$body" == "$wb" ]] && ok "$label: /api/x answered by $wb" || bad "$label: want $wb, got $got ($(grep OLIVA_GATEWAY_BACKEND "$WORK/env" | tr '\n' ' '))"
}
for st in dev prod shared; do
  kn "$st, backend absent, GATEWAY_BACKEND_UPSTREAM=ext:80 (absent-external)" "$st" backend ext GATEWAY_BACKEND_UPSTREAM=ext:80
  kn "$st, backend present, GATEWAY_BACKEND_UPSTREAM=ext:80 (present-external)" "$st" - ext GATEWAY_BACKEND_UPSTREAM=ext:80
done
kn "staging, backend absent, STAGING_GATEWAY_BACKEND_UPSTREAM=ext:80" staging backend ext STAGING_GATEWAY_BACKEND_UPSTREAM=ext:80
kn "staging, backend present, STAGING_GATEWAY_BACKEND_UPSTREAM=ext:80" staging - ext STAGING_GATEWAY_BACKEND_UPSTREAM=ext:80
kn "💥 staging never inherits production's knob (GATEWAY_BACKEND_UPSTREAM=ext:80 only)" staging - backend GATEWAY_BACKEND_UPSTREAM=ext:80
kn "💥 staging, backend absent, production's knob only: still 404 JSON, not production's API" staging backend '{"error":"no backend in this app","status":404}' GATEWAY_BACKEND_UPSTREAM=ext:80
marker frontend realtime; gwenv "$A" prod GATEWAY_FRONTEND_UPSTREAM=ext:80 GATEWAY_REALTIME_UPSTREAM=ext:80 > "$WORK/env"; got="$(probe "$WORK/env")"
[[ "${got%% |*}" == "200 200 200 200 200" && "$(cut -d'|' -f3 <<< "$got" | xargs)" == ext ]] && ok "frontend and realtime absent, their knobs set: proxied there" || bad "frontend/realtime absent-external: $got"

echo "── 💥 R3: staging, backend present, no staging knob: /api reaches the backend"
marker; gwenv "$A" staging > "$WORK/env"; got="$(probe "$WORK/env")"
[[ "$(cut -d'|' -f2 <<< "$got" | xargs)" == backend ]] && ok "control: staging /api/x answered by the backend" || bad "staging, backend present: $got"
R3="$WORK/r3"; cp -a "$A" "$R3"
python3 - "$R3/compose/gateway/staging.yml" <<'PY'
import sys; p=sys.argv[1]; s=open(p).read()
a="      OLIVA_GATEWAY_BACKEND_EXTERNAL: ${STAGING_GATEWAY_BACKEND_UPSTREAM:+-external}"
assert s.count(a)==1; open(p,'w').write(s.replace(a, "      OLIVA_GATEWAY_BACKEND: absent\n"+a))
PY
gwenv "$R3" staging > "$WORK/env"; got="$(probe "$WORK/env")"
[[ "${got%% *}" == 404 ]] && ok "💥 the presence set in the gateway's staging file (R3's wrong place): /api/x 404 — what the design avoids, and this test sees" || bad "💥 R3 mutation not seen: $got"

echo "── 💥 a typo or an empty state: the gateway refuses to start, naming the file"
for v in presnt '""'; do
  T="$WORK/typo"; rm -rf "$T"; cp -a "$A" "$T"; marker
  sed -i "s/^      OLIVA_GATEWAY_BACKEND: present$/      OLIVA_GATEWAY_BACKEND: $v/" "$T/compose/backend/base.yml"
  grep -q "OLIVA_GATEWAY_BACKEND: $v" "$T/compose/backend/base.yml" || { bad "typo $v: mutation not applied"; continue; }
  gwenv "$T" prod > "$WORK/env"; got="$(probe "$WORK/env")"
  nm="backend.${v//\"/}.caddy"
  [[ "$got" == DOWN ]] && docker logs "$NET-gw" 2>&1 | grep -qF "File to import not found: /etc/caddy/slots/$nm" \
    && ok "💥 OLIVA_GATEWAY_BACKEND=$v: refuses to start, naming slots/$nm" || bad "💥 state $v: $got / $(docker logs "$NET-gw" 2>&1 | tail -1 | cut -c1-140)"
done

echo "── 💥 the layer may not set a gateway state"
lay() { ( cd "$A" && source scripts/lib/layer-guard.sh && layer_guard verify prod 2>&1 ); }
marker
for kv in "OLIVA_GATEWAY_BACKEND: absent" "OLIVA_GATEWAY_BACKEND_EXTERNAL: -external"; do
  printf 'services:\n  gateway:\n    environment:\n      %s\n' "$kv" > "$A/compose.app.yml"
  out="$(lay)"; rc=$?
  (( rc != 0 )) && grep -q "${kv%%:*}, one of Oliva's variables" <<< "$out" && ok "💥 compose.app.yml setting ${kv}: refused" || bad "💥 layer ${kv}: rc $rc: $(head -c 200 <<< "$out")"
done
marker backend scheduler   # an absent backend takes the scheduler with it (its profile is in the guard's view)
# As phase B leaves it: an absent slot's compose files are not in the checkout (the layout guard requires it), so no
# file of Oliva's names OLIVA_GATEWAY_BACKEND and only layer-data.txt reserves it.
mkdir -p "$WORK/away"; mv "$A/compose/backend" "$A/compose/scheduler" "$WORK/away/"
for j in "$A"/compose/joints/backend+*; do mv "$j" "$WORK/away/"; done
printf 'services:\n  gateway:\n    environment:\n      OLIVA_GATEWAY_BACKEND: present\n' > "$A/compose.app.yml"
printf 'OLIVA_GATEWAY_BACKEND gateway plain -\n' >> "$A/env.manifest"
out="$(lay)"; rc=$?
(( rc != 0 )) && grep -q "OLIVA_GATEWAY_BACKEND, one of Oliva's variables" <<< "$out" && ok "💥 backend absent (no file of Oliva's names it) and the app's env.manifest declaring it: still refused" || bad "💥 layer, backend absent + manifest: rc $rc: $(head -c 200 <<< "$out")"
( cd "$A" && git checkout -q -- env.manifest compose.app.yml )
mv "$WORK/away/backend" "$WORK/away/scheduler" "$A/compose/"; mv "$WORK"/away/backend+* "$A/compose/joints/"
out="$(lay)"; rc=$?
(( rc == 0 )) && ok "control: the layer restored, the guard green" || bad "control: layer guard rc $rc: $(head -c 200 <<< "$out")"

echo "── the dev stack: the slots bind-mounted, the gateway on its host port"
marker backend
port=$(( 18090 + $$ % 500 ))
( cd "$A" && GATEWAY_PORT=$port docker compose -p "$NET-dev" up -d --no-deps gateway >"$WORK/dev.up" 2>&1 ) || bad "dev up: $(tail -2 "$WORK/dev.up")"
for _ in $(seq 40); do curl -fs "http://localhost:$port/gateway-health" >/dev/null && break; sleep 0.25; done
c="$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:$port/api/x")"
[[ "$c" == 404 ]] && ok "dev, backend absent: /api/x 404 through the host port" || bad "dev, backend absent: $c"
docker compose -p "$NET-dev" -f "$A/compose.yaml" exec -T gateway ls /etc/caddy/slots 2>/dev/null | grep -qx backend.absent.caddy \
  && [[ "$(cd "$A" && docker compose -p "$NET-dev" exec -T gateway sh -c 'mount | grep /etc/caddy/slots' 2>/dev/null)" == *ro* ]] \
  && ok "dev: gateway/slots bind-mounted read-only" || bad "dev: slots not bind-mounted"
marker; ( cd "$A" && GATEWAY_PORT=$port docker compose -p "$NET-dev" up -d --no-deps gateway >/dev/null 2>&1 )
for _ in $(seq 40); do curl -fs "http://localhost:$port/gateway-health" >/dev/null && break; sleep 0.25; done
b="$(curl -s "http://localhost:$port/api/x")"
[[ "$b" == *'"backend unavailable"'* ]] && ok "dev, backend present but not running: the gateway's own 502 JSON (handle_errors kept)" || bad "dev, backend present, nothing up: $b"

echo
if (( FAILS == 0 )); then echo "gateway-slots: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "gateway-slots: $FAILS failed (work dir: $WORK)"; exit 1
