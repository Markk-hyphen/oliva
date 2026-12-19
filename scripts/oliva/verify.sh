#!/usr/bin/env bash
#
# Smoke + tests contra el stack DEV de este checkout. Es la red de seguridad de todo
# cambio de dependencias o sync con Oliva: si pasa, el cambio no rompió nada que se vea.
#
# Uso (desde la raíz del repo):
#   scripts/oliva/verify.sh                       # todo
#   OLIVA_VERIFY_SKIP="schema prod-build" scripts/oliva/verify.sh
#   OLIVA_VERIFY_ONLY="layer" scripts/oliva/verify.sh   # only the steps named (CI: the static layer step);
#                                                       # the others are not run and not listed
#
# Pasos (nombre entre corchetes = lo que acepta OLIVA_VERIFY_SKIP):
#   [states]      static, first: the slots in .oliva-app form a combination this version of Oliva runs
#                 (scripts/lib/slot-state.sh, oliva_states_check). Red stops verify: every later step would
#                 check a stack the marker does not describe.
#   [compose]     Docker Compose is at least the minimum Oliva supports (2.26.0 since 1.14.0, OD11).
#                 Every stack verify checks comes from scripts/lib/compose-files.sh (dev: compose.yaml
#                 plus the app's compose.override.yml; prod: compose.base.yml, each present slot's and joint's files, the layer)
#   [compose-layout] static: the app is on the current compose layout (1.15.0: by slot, compose.state.yml) and keeps it (scripts/lib/compose-layout.sh):
#                 no docker-compose*.yml left, .oliva-app records the adopted layout, compose.app.yml and
#                 compose/backend/dev.yml present, Oliva's compose files as Oliva ships them, no COMPOSE_FILE
#                 in .env. Fix: what each line says, almost always ./oliva init --adopt. Red because the app has not
#                 crossed (layout line, compose.state.yml, compose.app.yml) stops verify, like states (X49)
#   [env]         el entorno que Compose resuelve es sano: ningún secreto faltante, placeholder
#                 o públicamente conocido, ninguno en un archivo trackeado ni en el frontend
#                 (scripts/lib/env-check.sh). Fix habitual: ./oliva env init
#                 Since 1.14.0 also, where .env.staging exists, the staging stack: its own secrets and
#                 key pair (not production's), every app variable set there, its own database
#   [queue]       messages routed to an asynchronous transport have a worker to consume them
#                 (profile `queues`), or OLIVA_QUEUE_CONSUMER=external says they are consumed
#                 elsewhere (scripts/lib/queue-guard.sh). Not to be confused with prod-worker.
#   [backend]     static, before `up`: every service builds a target its Dockerfile has, with the
#                 `oliva` context it needs (1.12.0). Same guard as the deploys (scripts/lib/backend-guard.sh)
#   [mounts]      static, before `up`: every bind-mount source of the dev and prod stacks exists, and
#                 none is an empty root-owned directory Docker made (since 1.13.0, scripts/lib/bind-guard.sh)
#   [up]          docker compose up -d --build --wait (respeta COMPOSE_PROFILES del .env)
#   [php-version] el PHP que CORRE coincide con el pin de backend/Dockerfile
#   [health]      GET /health on the backend, from the gateway container (since 1.13.0: no tool needed
#                 in the backend's image, the same for any backend)
#   [worker-mode] the DEV backend runs FrankenPHP workers (since 1.11.0, like production): the
#                 running config has a worker block. An empty FRANKENPHP_CONFIG in .env turns
#                 it off silently; this makes that red
#   [dev-cache]   no compiled Symfony cache older than a file it tracks within the same second
#                 (Symfony checks in whole seconds; scripts/lib/backend-guard.sh)
#   [mercure]     publish con JWT + suscriptor CON token recibe el update privado y
#                 suscriptor anónimo NO (la regresión real de FrankenPHP 1.13.1). Since 1.13.0 the
#                 publish leaves from the gateway container to the backend's MERCURE_URL, with the
#                 hub's own key: the same for any backend
#   [migrations]  no hay migraciones pendientes (default); custom: the last `migrate` run exited 0
#   [app]         the repo is an initialized app (marker .oliva-app, AGENTS.md imports the
#                 framework guide), or Oliva itself. With backend=custom (1.13.0): its contract card
#                 reads, and what it declares (scheduled tasks) matches this stack
#   [schema]      doctrine:schema:validate (CMP lo saltea: drift conocido de pgvector)
#   [tests]       `oliva-test` in the dev backend (the contract's Tests hook, since 1.13.0; the
#                 default's runs PHPUnit, preparing the test database when a test boots the kernel).
#                 Absent: WARN "no tests declared". Was `phpunit`: OLIVA_VERIFY_SKIP=phpunit still skips it
#   [names]       X35 (since 1.14.0, scripts/lib/shared-names.sh): on the shared and staging stacks, no other
#                 project's container answers a name they resolve on data_net/proxy_net. SKIP when this
#                 machine has no shared network
#   [conformance] backend=custom only (1.13.0): the ./oliva conformance verdict for the prod image just
#                 built. PASS conformant, FAIL a mandatory clause failed, WARN not tested for this image
#
# Results: PASS, FAIL, SKIP, WARN (says something, fails nothing). Under backend=custom the steps that
# read PHP say `SKIP <step> (backend=custom: outside Oliva's net)`, and a closing line names them; under an
# official kind they say whose check it is.
#   [prod-build]  buildea las imágenes de prod (composer --no-dev, dump-env, vite build)
#   [gate]        the image gate on the prod image just built (since 1.13.0, scripts/lib/image-gate.sh):
#                 every command its services run exists, no oliva-seed/probe in prod, GET /health
#                 answers with no database, SIGTERM stops it. The deploys run the same before `down`
#   [prod-worker] worker mode de FrankenPHP prendido en prod: la imagen hornea
#                 FRANKENPHP_CONFIG y el .env de este checkout no lo pisa a vacío.
#   [ci-build]    rebuildea el backend con el driver buildx del CI (docker-container). SOLO
#                 si backend/php-extensions.txt tiene extensiones: es el camino donde el
#                 driver local y el del CI se comportan distinto (ej. /tmp en 755 → exit 100,
#                 que en local pasaba verde). Sin extensiones se saltea solo, sin costo.
#

# Corre sobre la DB de dev (es la de siempre); no crea ni borra stacks.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/slot-state.sh"   # the marker's one reader (scaffolding A1)
source "$(dirname "$0")/../lib/upgrade-guards.sh"
source "$(dirname "$0")/../lib/env-check.sh"
source "$(dirname "$0")/../lib/queue-guard.sh"
source "$(dirname "$0")/../lib/backend-guard.sh"
source "$(dirname "$0")/../lib/bind-guard.sh"
source "$(dirname "$0")/../lib/compose-files.sh"
source "$(dirname "$0")/../lib/layer-guard.sh"
source "$(dirname "$0")/../lib/compose-layout.sh"
source "$(dirname "$0")/../lib/shared-names.sh"
require_repo_root
# The two stacks verify checks, from the one helper (scripts/lib/compose-files.sh): dev as a bare
# `docker compose up` resolves it (the app's dev-only file included), and production standalone.
oliva_compose dev || die "cannot build the dev stack's command"; DEV=("${OLIVA_COMPOSE[@]}")
# Production's list comes from .oliva-app (1.15.0): built after the states step, which names a broken marker.
PROD=()
[[ -f .env ]] || die "falta .env → ./oliva env init"

SKIP=" ${OLIVA_VERIFY_SKIP:-} "
[[ "$SKIP" == *" phpunit "* ]] && SKIP+="tests "     # the step's name before 1.13.0
ONLY="${OLIVA_VERIFY_ONLY:-}"; ONLY=" ${ONLY//,/ } "
# only_off <name>: OLIVA_VERIFY_ONLY is set and does not name this step (it is then neither run nor listed).
only_off() { [[ "$ONLY" != "  " && "$ONLY" != *" $1 "* ]]; }
RESULTS=()
FAILED=0
# BACKEND_STATE, BACKEND_PHP, BACKEND_OUTSIDE: read once the `states` step has passed (below).
CUSTOM_OWN=()

# step <name> <function>: PASS, FAIL, or WARN when the function set STEP_WARN (an exit code cannot
# say it: PHPUnit exits 2 on errors, which must stay a FAIL).
STEP_WARN=0
step() {
  local name="$1"; shift
  only_off "$name" && return 0
  if [[ "$SKIP" == *" $name "* ]]; then RESULTS+=("SKIP  $name"); return 0; fi
  info "[$name]"
  STEP_WARN=0
  if "$@"; then
    if (( STEP_WARN )); then RESULTS+=("WARN  $name"); else RESULTS+=("PASS  $name"); fi
  else RESULTS+=("FAIL  $name"); FAILED=1; fi
}
# slot_absent <slot> → 0 when the marker says absent (the reader's error is shown, and counts as present).
slot_absent() { local rc=0; slot_present "$1" || rc=$?; (( rc == 1 )); }
# step_present <slot> <name> <function>: a step that needs the slot's services, skipped out loud when the slot is
# absent (scaffolding B4, R16). A present slot runs the step as before.
step_present() {
  local slot="$1"; shift
  only_off "$1" && return 0
  if slot_absent "$slot"; then RESULTS+=("SKIP  $1 ($slot absent)"); return 0; fi
  step "$@"
}
# A step that reads the default backend (PHP, Symfony, FrankenPHP): skipped, out loud, under a custom one, and
# with no backend at all.
step_default() {
  only_off "$1" && return 0
  if slot_absent backend; then RESULTS+=("SKIP  $1 (backend absent)"); return 0; fi
  if (( ! BACKEND_PHP )); then
    RESULTS+=("SKIP  $1 ($(backend_skip_reason))"); CUSTOM_OWN+=("$1"); return 0
  fi
  step "$@"
}

be() { "${DEV[@]}" exec -T backend "$@"; }

# Staging too where it is set up here (.env.staging): until 1.14.0 only deploy-staging.sh checked it, on the
# host, so a staging on production's secrets (X36) or an app variable it lacked was found at deploy time.
do_env() {
  local rc=0
  env_check full "${DEV[@]}" || rc=1
  if [[ -f .env.staging ]]; then
    local -a stg=()
    echo "staging (.env.staging):"
    oliva_compose staging -p "$(basename "$PWD")-staging" && stg=("${OLIVA_COMPOSE[@]}")
    env_check full "${stg[@]}" || rc=1
  fi
  return $rc
}
# Static, before `up`: an app that routes messages and runs no worker fails every dispatch
# in dev too (no broker either). Same check the deploys abort on.
do_queue() {
  queue_guard "${DEV[@]}" || return 1
  realtime_guard "${DEV[@]}" || return 1
  cron_absent_guard || return 1
  echo "queues: nothing routed asynchronously without a consumer (worker or realtime relay)"
}
# An app carries the marker written by `./oliva init`. A repo that received Oliva 1.7.0 and
# has none is still wearing Oliva's identity: say how to fix it. Oliva's own repository is
# told apart by its project files, which never reach an app. Costs nothing otherwise.
do_compose_layout() {
  if compose_layout_guard; then
    if _cl_is_oliva; then echo "Oliva itself: its compose files are the reference"
    else echo "on the $OLIVA_COMPOSE_LAYOUT compose layout; Oliva's compose files as Oliva $(cat OLIVA_VERSION) ships them"; fi
    return 0
  fi
  local e; for e in "${CL_ERR[@]}"; do warn "$e"; done
  return 1
}

do_app() {
  local f
  if is_app; then
    oliva_marker_get name
    for f in AGENTS.pre-oliva-1.7.md README.pre-oliva-1.7.md; do
      [[ -f "$f" ]] && warn "$f is still here: move what is yours into ${f%.pre-oliva-1.7.md}.md, then delete it"
    done
    [[ "$(head -1 AGENTS.md 2>/dev/null)" == "@docs/oliva/agent-guide.md" ]] \
      || { warn "AGENTS.md does not import the framework guide: its first line must be @docs/oliva/agent-guide.md"; return 1; }
    backend_files_guard || return 1
    if (( BACKEND_OUTSIDE )); then
      echo "backend=$BACKEND_STATE (backend/CONTRACT.md)"
      backend_card_guard "${DEV[@]}" || return 1
    fi
  elif [[ -e docs/roadmap.md ]]; then
    echo "Oliva itself"
  else
    warn "not initialized: no $OLIVA_APP_MARKER. Run: ./oliva init \"<name>\" (a new app) or ./oliva init --adopt (one that already exists)"
    return 1
  fi
}
# Plus the builds of the dev and prod stacks: every target exists, every `oliva` context is
# passed (build_guard). The deploys run the same checks before `down`.
do_backend() {
  build_guard "${DEV[@]}" || return 1
  build_guard "${PROD[@]}" || return 1
  echo "every build target and build context resolves (dev, prod)"
}
do_mounts() {
  bind_guard "${DEV[@]}" || return 1
  bind_guard "${PROD[@]}" || return 1
  echo "every bind-mount source exists (dev, prod)"
}
do_up()         { "${DEV[@]}" up -d --build --wait; }
# From the gateway container (busybox wget in Oliva's own image): no curl, no shell needed in the
# backend's image, the same for any backend. Host: localhost, as the healthcheck sends it.
do_health() {
  local tmp body code ct
  tmp="$(mktemp)"
  body="$("${DEV[@]}" exec -T gateway wget -S -q -O - -T 5 --header 'Host: localhost' http://backend/health 2>"$tmp")" || true
  code="$(sed -n 's/^ *HTTP\/[0-9.]* \([0-9][0-9][0-9]\).*/\1/p' "$tmp" | sed -n '$p')"
  ct="$(sed -n 's/^ *[Cc]ontent-[Tt]ype: *//p' "$tmp" | sed -n '$p' | tr -d '\r')"
  rm -f "$tmp"
  if [[ "$code" == 200 && "$ct" == application/json* ]]; then echo "$body"; return 0; fi
  warn "GET /health on the backend (from the gateway) = ${code:-no answer} ${ct} (expected 200 application/json)"
  return 1
}
# From the host, through the gateway: proves the three routes the gateway owns
# end up at the right place with the right content type. /gateway-health is
# answered locally (the healthcheck relies on it); /health comes back as JSON
# (frontend answering HTML there was the bug 1.9.0 fixes); the CSP header must
# be present so a missing policy in prod is loud. The port is the one THIS stack's gateway
# publishes, asked to Compose (friction X23: `${GATEWAY_PORT:-80}` of the calling shell ignored a
# GATEWAY_PORT set in .env, so a second app's verify tested the first app's gateway on :80).
gw_base() {
  local hp
  hp="$("${DEV[@]}" port gateway 80 2>/dev/null | sed -n 1p)"
  [[ -n "$hp" ]] || { warn "this stack's gateway publishes no port for 80 (is it up?)"; return 1; }
  echo "http://localhost:${hp##*:}"
}
# gw_knob <SLOT> → "-external" when the dev stack's gateway sends that slot's route to its knob (the suffix the
# gateway itself reads, B2); empty otherwise. Not GATEWAY_<SLOT>_UPSTREAM: it always resolves (to Oliva's default).
gw_knob() { "${DEV[@]}" config 2>/dev/null | _ec_service_env gateway | awk -F'\t' -v n="OLIVA_GATEWAY_$1_EXTERNAL" '$1 == n { print $2 }'; }
do_gateway() {
  local base code ct body hdr
  base="$(gw_base)" || return 1
  # /gateway-health
  read -r code ct < <(curl -s -o /tmp/v-gw.out -w '%{http_code} %{content_type}' "$base/gateway-health")
  body="$(cat /tmp/v-gw.out)"
  [[ "$code" == 200 && "$body" == "ok" ]] || { warn "/gateway-health = $code $body"; return 1; }
  # /health, must be JSON (the regression step 1 of the phase fixes). The backend absent (B4): the gateway's own
  # 404, JSON too, unless a knob sends the route elsewhere (then not Oliva's to judge: said).
  local want_be=200 want_fe=200 said=""
  if slot_absent backend; then
    if [[ -n "$(gw_knob BACKEND)" ]]; then want_be=""; said+="; /health goes to GATEWAY_BACKEND_UPSTREAM (not checked)"
    else want_be=404; fi
  fi
  if slot_absent frontend; then
    if [[ -n "$(gw_knob FRONTEND)" ]]; then want_fe=""; said+="; / goes to GATEWAY_FRONTEND_UPSTREAM (not checked)"
    else want_fe=404; fi
  fi
  read -r code ct < <(curl -s -o /tmp/v-gw.out -w '%{http_code} %{content_type}' "$base/health")
  [[ -z "$want_be" || ( "$code" == "$want_be" && "$ct" == application/json* ) ]] \
    || { warn "/health through the gateway = $code $ct (expected $want_be application/json$([[ $want_be == 404 ]] && echo ": the backend is absent, the gateway answers"))"; return 1; }
  # /, must be HTML (frontend upstream reachable); the frontend absent: the gateway's 404.
  read -r code ct < <(curl -s -o /dev/null -w '%{http_code} %{content_type}' "$base/")
  if [[ "$want_fe" == 200 ]]; then
    [[ "$code" == 200 && "$ct" == text/html* ]] \
      || { warn "/ through the gateway = $code $ct (expected 200 text/html; is the frontend upstream reachable?)"; return 1; }
  elif [[ -n "$want_fe" ]]; then
    [[ "$code" == 404 ]] || { warn "/ through the gateway = $code (expected 404: the frontend is absent, the gateway answers)"; return 1; }
  fi
  # CSP header present (missing = the gateway stopped owning the policy).
  hdr="$(curl -sI "$base/" | tr -d '\r' | grep -i '^content-security-policy:' | sed -n 1p)"
  [[ -n "$hdr" ]] || { warn "no Content-Security-Policy header through the gateway"; return 1; }
  echo "/gateway-health ok; /health ${want_be:-elsewhere}$([[ $want_be ]] && echo " JSON"); / ${want_fe:-elsewhere}$([[ $want_fe == 200 ]] && echo " HTML"); CSP present (this stack's gateway, $base)$said"
}
# The app's compose layer (scripts/lib/layer-guard.sh), dev and production: PASS with what it adds, FAIL on
# anything a layer may not do, SKIP (set below) when compose.app.yml and compose.override.yml add nothing.
LAYER_EMPTY=0
do_layer() {
  local rc=0 dev prod
  layer_guard verify dev || rc=1
  dev="$LG_SUMMARY"; (( LG_WARN )) && STEP_WARN=1
  # With the dev stack up (after [up], or in CI after its `up --wait`): how the layer's services are doing (OD9-2).
  [[ -n "$("${DEV[@]}" ps -q 2>/dev/null)" ]] && layer_status "${DEV[@]}"
  layer_guard verify prod || rc=1
  prod="$LG_SUMMARY"; (( LG_WARN )) && STEP_WARN=1
  if (( rc == 0 )) && [[ -z "$dev$prod" ]]; then LAYER_EMPTY=1; return 0; fi
  (( rc == 0 )) && echo "layer: dev ${dev:-nothing}; prod ${prod:-nothing}"
  return $rc
}
# X35 (lib/shared-names.sh): the shared and staging stacks, where the shared networks exist on this machine
# (a host, or a dev machine running the simulation); SKIP otherwise, said.
do_names() {
  local rc=0 any=0
  docker network inspect data_net >/dev/null 2>&1 || docker network inspect proxy_net >/dev/null 2>&1 \
    || { echo "names: no shared network (data_net, proxy_net) on this machine: nothing to collide with"; NAMES_SKIP=1; return 0; }
  oliva_compose shared -p "$(basename "$PWD")" && { any=1; shared_names_guard verify "${OLIVA_COMPOSE[@]}" || rc=1; }
  if [[ -f .env.staging ]]; then
    oliva_compose staging -p "$(basename "$PWD")-staging" && { shared_names_guard verify "${OLIVA_COMPOSE[@]}" || rc=1; }
  fi
  (( any )) || rc=1
  return $rc
}
do_worker_mode() {
  local fcfg
  fcfg="$(be curl -fsS http://localhost:2019/config/apps/frankenphp)" || fcfg=""
  [[ "$fcfg" == *'"workers":[{'* ]] \
    || { warn "the dev backend runs no FrankenPHP worker (classic mode): is FRANKENPHP_CONFIG set, maybe empty, in .env? Remove it"; return 1; }
  echo "FrankenPHP worker mode on (dev, like production)"
}
do_dev_cache() { dev_cache_stale_check || return 1; echo "Symfony caches fresh"; }
do_migrations() {
  if (( BACKEND_PHP )); then be bin/console doctrine:migrations:up-to-date; return; fi
  # A custom backend: Oliva cannot read its migrations; the contract's proof is migrate's exit.
  local cid code
  cid="$("${DEV[@]}" ps -aq migrate 2>/dev/null)"
  [[ -n "$cid" ]] || { warn "migrate has not run in this stack"; return 1; }
  code="$(docker inspect -f '{{.State.ExitCode}}' "$cid")"
  [[ "$code" == 0 ]] || { warn "the last migrate run exited $code: docker compose logs migrate"; return 1; }
  echo "the last migrate run exited 0 (whether migrations are pending is the backend's own to check)"
}
do_schema() { be bin/console doctrine:schema:validate; }
# The contract's Tests hook. Whether it exists is told by the runtime's own message, not by the exit
# code: an oliva-test that exists and fails with 127 inside is a failure, not "no tests declared".
do_tests() {
  local tmp rc=0
  tmp="$(mktemp)"
  be oliva-test 2>&1 | tee "$tmp" || rc=${PIPESTATUS[0]}
  if (( rc != 0 )) && grep -qF "executable file not found in \$PATH" "$tmp"; then
    rm -f "$tmp"
    echo "no tests declared: the dev image has no oliva-test (recommended clause, docs/oliva/backend-contract.md)"
    STEP_WARN=1; return 0
  fi
  rm -f "$tmp"
  return $rc
}
# Under a custom or an official backend: the ./oliva conformance verdict for the prod image just built.
do_conformance() {
  local img out rc=0
  img="$("${PROD[@]}" config --images 2>/dev/null | grep -E -- '-backend:prod$' | sed -n 1p)"
  [[ -n "$img" ]] || { warn "cannot tell which image is the prod backend's"; return 1; }
  out="$(oliva_conformance_status "$img")" || rc=$?
  echo "$out"
  case $rc in 0) return 0 ;; 2) STEP_WARN=1; return 0 ;; *) return 1 ;; esac
}
# The images this production stack builds, of the present slots: naming an absent slot's service fails
# ("no such service"), and the app's layer builds its own in the deploys.
do_prod_build() {
  local svc=() s
  for s in backend frontend; do slot_absent "$s" || svc+=("$s"); done
  "${PROD[@]}" build "${svc[@]}" gateway
}
# The default: every profile, since its image carries every command a backend-image service can
# run. A custom backend: the profiles this checkout turns on, like the deploys, since its image only
# needs the commands of the services it uses (what the card declares; the guards check they match).
do_gate() {
  local prof=(--profile '*')
  (( BACKEND_OUTSIDE )) && prof=()
  "$(dirname "$0")/../lib/image-gate.sh" "${PROD[@]}" "${prof[@]}"
}

# Tras el prod-build: worker mode tiene que quedar prendido en prod. Dos mitades, las dos
# guards de lib/upgrade-guards.sh (deploy*.sh corre las mismas en el host):
#   worker-image: la imagen hornea el valor (si alguien lo saca del Dockerfile, arranca apagado).
#   worker-env:   el .env de ESTE checkout no lo pisa a vacío (el CI no ve el .env real).
do_prod_worker() {
  local prod=("${PROD[@]}") rc=0
  guard_worker_image "${prod[@]}" || rc=1
  guard_worker_env "${prod[@]}" || rc=1
  (( rc == 0 )) && echo "worker mode: horneado en la imagen y sin pisar en el env"
  return $rc
}

# Builder `oliva-ci` (driver docker-container, como setup-buildx-action en el CI). Se crea
# la primera vez; guarda su propia caché, así que solo el primer build es lento.
# Sin --load: alcanza con que buildee, no hace falta pasar la imagen al daemon.
fork_has_extensions() { grep -qvE '^[[:space:]]*(#|$)' backend/php-extensions.txt 2>/dev/null; }
do_ci_build() {
  docker buildx inspect oliva-ci >/dev/null 2>&1 \
    || docker buildx create --name oliva-ci --driver docker-container >/dev/null
  docker buildx build --builder oliva-ci --build-context oliva=scripts/oliva --target dev -q backend >/dev/null
}

# Versión de PHP que CORRE en el backend vs. el pin de backend/Dockerfile.
# Un build verde NO prueba que estés parcheado: si el `up` reusó un container vivo, sus
# workers siguen sirviendo el PHP anterior. Es exactamente el modo de falla de un CVE como
# PHP2Shell, donde el fix solo toma efecto al recrear el proceso — el paso que más fácil se
# saltea en un apuro, y el que no deja rastro. Este step cierra ese loop.
# También falla si el tag no pinea un patch exacto: un tag flotante es la regresión que ya
# rompió Mercure una vez (ver comentario del FROM en backend/Dockerfile).
do_php_version() {
  local pin running
  pin="$(backend_base_image | grep -oE 'php[0-9]+\.[0-9]+\.[0-9]+$' | sed 's/^php//')"
  if [[ -z "$pin" ]]; then
    warn "backend/Dockerfile no pinea un PHP exacto (x.y.z) en el FROM ... AS frankenphp_upstream"
    warn "un tag flotante hace que un rebuild cualquiera cambie el runtime sin aviso: pinealo"
    return 1
  fi
  running="$(be php -r 'echo PHP_VERSION;' | tr -d '\r')"
  if [[ "$running" != "$pin" ]]; then
    warn "el backend corre PHP $running pero backend/Dockerfile pinea $pin"
    warn "si venís de bumpear la imagen base, el container es viejo:"
    warn "  docker compose up -d --force-recreate backend"
    return 1
  fi
  echo "PHP $running (coincide con el pin de backend/Dockerfile)"
}

# JWT HS256 firmado con la clave del hub (la misma que usa MercureBundle).
jwt() {
  local key="$1" payload="$2" h p s
  b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
  h="$(printf '{"alg":"HS256","typ":"JWT"}' | b64)"
  p="$(printf '%s' "$payload" | b64)"
  s="$(printf '%s.%s' "$h" "$p" | openssl dgst -sha256 -hmac "$key" -binary | b64)"
  printf '%s.%s.%s' "$h" "$p" "$s"
}

do_mercure() {
  local key pub sub marker gw url
  gw="$(gw_base)/.well-known/mercure" || return 1
  # The hub's own key (it signs and checks), and the URL the backend publishes to, as Compose resolves it.
  key="$("${DEV[@]}" exec -T realtime printenv MERCURE_PUBLISHER_JWT_KEY | tr -d '\r')"
  [[ -n "$key" ]] || { warn "MERCURE_PUBLISHER_JWT_KEY is empty in the realtime hub"; return 1; }
  url="$("${DEV[@]}" config 2>/dev/null | _ec_service_env backend | awk -F'\t' '$1 == "MERCURE_URL" { print $2 }')"
  url="${url:-http://realtime/.well-known/mercure}"
  pub="$(jwt "$key" '{"mercure":{"publish":["*"]}}')"
  sub="$(jwt "$key" '{"mercure":{"subscribe":["*"]}}')"
  marker="oliva-verify-$RANDOM$RANDOM"
  # Subscribe THROUGH THE GATEWAY from the host (browser → gateway → hub). Publish from the gateway
  # container to the backend's MERCURE_URL (the same URL, from the same network, as the backend's
  # own publish; since 1.13.0 not from inside the backend, whose image may have no curl or shell).
  # Two subscribers (token / anonymous); a PRIVATE update must reach only the token holder.
  curl -sN --max-time 5 -H "Authorization: Bearer $sub" "$gw?topic=oliva/verify" > /tmp/v-auth.out &
  curl -sN --max-time 5 "$gw?topic=oliva/verify" > /tmp/v-anon.out &
  sleep 1
  "${DEV[@]}" exec -T gateway wget -q -O /dev/null -T 5 --header "Authorization: Bearer $pub" \
    --post-data "topic=oliva/verify&data=$marker&private=on" "$url" \
    || { wait; warn "the hub refused the publish, or $url did not answer (MERCURE_URL / the hub's key)"; return 1; }
  wait
  if ! grep -q "$marker" /tmp/v-auth.out; then warn "el suscriptor con token NO recibió el update privado (por el gateway)"; return 1; fi
  if grep -q "$marker" /tmp/v-anon.out; then warn "un suscriptor ANÓNIMO recibió un update privado"; return 1; fi
  echo "publish al hub OK; privado entregado solo al suscriptor con token, por el gateway"
}

do_states() { oliva_states_check || return 1; echo "slots: $(oliva_states | paste -sd' ')"; }
# Every run checks the slots, even when OLIVA_VERIFY_ONLY leaves the step out: each step after it depends on it.
if only_off states; then oliva_states_check || die "fix .oliva-app first (above): every step of verify depends on it."
else step states do_states; fi
if (( FAILED )); then
  echo; echo "── verify: $(basename "$PWD") ──"; printf '   %s\n' "${RESULTS[@]}"
  echo "   stopped: fix .oliva-app first (the lines above); every other step depends on it."
  exit 1
fi
# The backend's state, read once by the one reader (scaffolding A1), from a marker the step above validated.
oliva_compose prod || die "cannot build the production stack's command"; PROD=("${OLIVA_COMPOSE[@]}")
BACKEND_STATE="$(oliva_state backend)" || die "fix .oliva-app first."
slot_is_oliva_default backend && BACKEND_PHP=1 || BACKEND_PHP=0
slot_tested_from_outside backend && BACKEND_OUTSIDE=1 || BACKEND_OUTSIDE=0
step compose oliva_compose_version_guard
CL_STOP=0
step compose-layout do_compose_layout
# Not crossed to this compose layout (X49): every later step would resolve another stack, or none, and fail in a
# cascade whose advice fixes nothing. The step above names the one command.
if (( CL_STOP )); then
  echo; echo "── verify: $(basename "$PWD") ──"; printf '   %s\n' "${RESULTS[@]}"
  echo "   stopped: this app has not crossed to the $OLIVA_COMPOSE_LAYOUT compose layout: ./oliva init --adopt (the lines above), then verify again. Every other step reads the stack it renders."
  exit 1
fi
step env         do_env
step app         do_app
step queue       do_queue
step backend     do_backend
step mounts      do_mounts
step up          do_up
step_default php-version do_php_version
step_present backend health do_health
step_default worker-mode do_worker_mode
step_default dev-cache   do_dev_cache
step gateway     do_gateway
# The hub is its own service (profile `realtime`). No hub in this stack, nothing to test.
if only_off mercure; then :
elif slot_absent realtime; then RESULTS+=("SKIP  mercure (realtime absent)")
elif grep -qx realtime <<< "$("${DEV[@]}" ps --services 2>/dev/null)"; then step mercure do_mercure
else RESULTS+=("SKIP  mercure (realtime profile off)"); fi
step_present backend migrations do_migrations
step_default schema do_schema
step_present backend tests do_tests
step prod-build  do_prod_build
step_present backend gate do_gate
step layer       do_layer
(( LAYER_EMPTY )) && RESULTS[-1]="SKIP  layer (compose.app.yml adds nothing)"
NAMES_SKIP=0
step names       do_names
(( NAMES_SKIP )) && RESULTS[-1]="SKIP  names (no shared network on this machine)"
step_default prod-worker do_prod_worker
if only_off ci-build; then :
elif slot_absent backend; then RESULTS+=("SKIP  ci-build (backend absent)")
elif (( ! BACKEND_PHP )); then RESULTS+=("SKIP  ci-build ($(backend_skip_reason))"); CUSTOM_OWN+=(ci-build)
elif fork_has_extensions; then step ci-build do_ci_build
else RESULTS+=("SKIP  ci-build (php-extensions.txt vacío)"); fi
(( BACKEND_OUTSIDE )) && step conformance do_conformance
(( ${#RESULTS[@]} )) || die "OLIVA_VERIFY_ONLY=\"${OLIVA_VERIFY_ONLY:-}\" names no step of verify (the names in brackets at the top of scripts/oliva/verify.sh)"

echo
echo "── verify: $(basename "$PWD") ──"
printf '   %s\n' "${RESULTS[@]}"
if (( ${#CUSTOM_OWN[@]} )); then
  if slot_owned_by_app backend; then echo "   backend=$BACKEND_STATE: ${#CUSTOM_OWN[@]} checks are your backend's own, outside Oliva's net: ${CUSTOM_OWN[*]}"
  else echo "   backend=$BACKEND_STATE: ${#CUSTOM_OWN[@]} checks read the default backend, not this one: ${CUSTOM_OWN[*]}. This one is checked by health, migrations, tests, gate and conformance"; fi
fi
exit $FAILED
