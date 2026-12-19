#!/usr/bin/env bash
#
# Deploy de una app Oliva sobre infra compartida (down + build + up).
# Reemplaza la tira de comandos manuales del runbook de docs/oliva/agent-guide.md.
#
# Uso:
#   ./scripts/deploy.sh            # app_name = nombre del directorio actual (ej. en ~/ong → "ong")
#   ./scripts/deploy.sh ong        # app_name explícito
#   SKIP_PULL=1 ./scripts/deploy.sh   # no hace git pull (deploy de cambios ya presentes)
#
# Corre desde la raíz del repo de la app en el VPS (ahí viven los 3 compose files).
set -euo pipefail

APP_NAME="${1:-$(basename "$PWD")}"

source "$(dirname "$0")/lib/project-guard.sh"
source "$(dirname "$0")/lib/slot-state.sh"   # the marker's one reader (scaffolding A1)
source "$(dirname "$0")/lib/compose-files.sh"
source "$(dirname "$0")/lib/docker-prune.sh"
source "$(dirname "$0")/lib/upgrade-guards.sh"
source "$(dirname "$0")/lib/env-check.sh"
source "$(dirname "$0")/lib/queue-guard.sh"
source "$(dirname "$0")/lib/backend-guard.sh"
source "$(dirname "$0")/lib/bind-guard.sh"
source "$(dirname "$0")/lib/layer-guard.sh"
source "$(dirname "$0")/lib/compose-layout.sh"
source "$(dirname "$0")/lib/shared-names.sh"
assert_not_staging_name "$APP_NAME"
assert_project_owned_here "$APP_NAME"

# The stack's command, from the one helper that builds compose file lists (scripts/lib/compose-files.sh).
# The minimum Docker Compose (OD11): checked before anything runs, so nothing is stopped on a host
# whose Compose would resolve the stack differently.
oliva_compose_version_guard || { echo "!! DEPLOY ABORTED: nothing was stopped; the current stack is still running." >&2; exit 1; }
# The stack's command is built after the slots check below: since 1.15.0 its file list comes from .oliva-app.

echo ">> Deploy de '$APP_NAME' desde $PWD"

# Antes del pull: si este host no tiene estado de acciones de upgrade, se siembra con la
# versión que corre ahora, así las acciones [host] de lo que traiga el pull quedan pendientes.
seed_acked_version

PRE_PULL_HEAD="$(git rev-parse HEAD)"
if [[ "${SKIP_PULL:-0}" != "1" ]]; then
  echo ">> git pull"
  git pull
fi

# The pull may have brought a new version of this script and of the libraries sourced above, but bash
# goes on running the copy it already read: the previous version would deploy the new tree (N1 of
# E-backend-slot phase D: 1.13.x's deploy.sh building a stack from compose files 1.14.0 renamed). When
# the pull moved HEAD, start again from the new files, once, without pulling.
if [[ "${SKIP_PULL:-0}" != "1" && "$(git rev-parse HEAD)" != "$PRE_PULL_HEAD" && -z "${OLIVA_DEPLOY_REEXEC:-}" ]]; then
  echo ">> the pull brought $(git rev-parse --short "$PRE_PULL_HEAD")..$(git rev-parse --short HEAD): running the new $0"
  exec env SKIP_PULL=1 OLIVA_DEPLOY_REEXEC=1 "$0" "$@"
fi

# The guards that ABORT a deploy, both before `down` (every other guard only warns, see
# upgrade-guards.sh). A production stack on a secret that is missing, a placeholder or publicly known has no
# secret at all: going on IS the damage. It runs before `down`, so the stack that is
# serving now keeps serving. Checked on what Compose resolves for THIS stack.
# The compose layout (lib/compose-layout.sh, phase D): first, because every check after it reads the compose
# files. An app that merged 1.14.0 without ./oliva init --adopt runs without the dev edits it had (and a
# leftover docker-compose.override.yml would be loaded by a bare `docker compose` on this host, never by
# this script); an Oliva compose file edited here deploys an edit no tool sees.
# The slots (scaffolding A3): .oliva-app must describe a combination this version runs. First of all: the
# compose files and every check after them follow the marker. A refusal stops here, before `down`.
echo ">> slots"
if ! oliva_states_check; then
  cat >&2 <<EOF

!! ================================================================
!! DEPLOY ABORTED: the slots in .oliva-app of '$APP_NAME' are not a
!! combination this version of Oliva runs (see above). Nothing was
!! stopped: the current stack is still running.
!!
!! Fix: what the lines above name, in the app's repository (commit,
!!      push), not on this host. Then: ./scripts/deploy.sh
!! ================================================================

EOF
  exit 1
fi
# A failed `up` shows these services' logs: the backend's only while the slot is present (B4; an absent one
# is "no such service"). Read after the slots' check above: the marker is valid here.
UP_LOG_SERVICES=(gateway); _bp=0; slot_present backend || _bp=$?; (( _bp == 1 )) || UP_LOG_SERVICES=(migrate backend gateway)

# The stack's command (scripts/lib/compose-files.sh): its list follows the marker the check above accepted.
oliva_compose shared -p "$APP_NAME" || { echo "!! DEPLOY ABORTED: the stack's compose list cannot be built (above). Nothing was stopped." >&2; exit 1; }
COMPOSE=("${OLIVA_COMPOSE[@]}")

echo ">> compose layout"
if ! compose_layout_print; then
  cat >&2 <<EOF

!! ================================================================
!! DEPLOY ABORTED: '$APP_NAME' is not on the $OLIVA_COMPOSE_LAYOUT compose layout,
!! or does not keep it (see above). Nothing was stopped: the current
!! stack is still running.
!!
!! Fix: what the lines above name. ./oliva init --adopt runs in the
!!      app's repository (commit, push), not on this host; a line of
!!      this host's .env (COMPOSE_FILE) is removed here. Then:
!!      ./scripts/deploy.sh
!! ================================================================

EOF
  exit 1
fi

# The backend's files against the marker (lib/backend-slot.sh, since 1.16.0): another backend than the one .oliva-app
# names would be built and judged as it. Before env check, which reads the variables of the backend it names.
if ! backend_files_guard; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  exit 1
fi
echo ">> env check"
if ! env_check quiet "${COMPOSE[@]}"; then
  cat >&2 <<EOF

!! ================================================================
!! DEPLOY ABORTED: the configuration or the environment of '$APP_NAME'
!! is not fit for production (see above). Nothing was stopped: the
!! current stack is still running.
!!
!! Fix: what the lines above name (a compose file Compose cannot read;
!!      a secret: ./oliva env init generates what is missing in .env)
!!      ./oliva env check    (to see it again)
!! then: SKIP_PULL=1 ./scripts/deploy.sh
!! ================================================================

EOF
  exit 1
fi

# Queues (lib/queue-guard.sh): messages routed to an asynchronous transport with no worker
# to consume them, or a worker on the default vhost of the shared broker, where it would
# consume other apps' messages. Neither fails at boot, and a late effect is not undone by
# processing the backlog later, so it stops here too, with the old stack serving.
echo ">> queue check"
if ! queue_guard "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 ./scripts/deploy.sh" >&2
  exit 1
fi

# Realtime (lib/queue-guard.sh): the app publishes to Mercure but runs no hub. Same reason
# as the queue check — the effect (updates lost to a 502, piling up in the DB) is not undone
# later, so it stops here with the old stack serving.
if ! realtime_guard "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 ./scripts/deploy.sh" >&2
  exit 1
fi

# A custom backend's card (lib/backend-slot.sh, since 1.13.0): unreadable, Oliva cannot tell what
# the backend needs; declaring scheduled tasks with no scheduler, they would never run. What is
# still pending only warns.
if ! backend_card_guard "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  exit 1
fi
# Builds (lib/backend-guard.sh): a target the Dockerfile does not have, or a missing `oliva`
# build context, fails the `up --build` below, after `down`. Static: stop here instead.
if ! build_guard "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  exit 1
fi
# Bind mounts (lib/bind-guard.sh, since 1.13.0): a missing source fails the `up` below, after
# `down` (long syntax), or becomes a root-owned directory hiding the image's files (short syntax).
if ! bind_guard "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  exit 1
fi
# Names on the shared networks (lib/shared-names.sh, X35): another project's container answering one of the
# names this stack resolves there would take its connections, depending only on how the networks sort.
if ! shared_names_guard deploy "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED (see above). Nothing was stopped: the current stack is still running." >&2
  exit 1
fi

# Docs internos: no pertenecen al host de prod. El código de la app vive
# en los builds Docker; estos archivos no los necesita nadie en el server.
echo ">> limpieza de docs internos"
find . -maxdepth 1 -name "*.md" -delete
rm -rf docs/

# Build BEFORE `down` (friction X21). A build can fail for reasons no static guard sees (the
# network, a registry, a base image pulled away, a broken Dockerfile). Until 1.12.x the build
# ran inside `up --build`, after `down`: a failed build left the app down. Built first, a
# failure aborts here with the old stack still serving; the images it replaces are retagged
# only on success, and `up --no-build` below runs exactly what was built.
echo ">> build"
if ! "${COMPOSE[@]}" build; then
  echo "!! DEPLOY ABORTED: the build failed. Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 ./scripts/deploy.sh" >&2
  exit 1
fi

# Pull BEFORE `down` (friction X34): the images the stack does not build and this host does not have
# (a new database tag, an image of the app's layer) are what `up` would pull after `down`. A registry
# down or a tag gone would then leave the app down. Same policy as `up` (missing only).
echo ">> pull"
if ! "${COMPOSE[@]}" pull --policy missing --ignore-buildable; then
  echo "!! DEPLOY ABORTED: an image could not be pulled. Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix (the registry, the tag): SKIP_PULL=1 ./scripts/deploy.sh" >&2
  exit 1
fi

# The image gate (lib/image-gate.sh, since 1.13.0), on the image just built, before `down`: every
# command its services run exists, no seed in production, GET /health answers with no database,
# SIGTERM stops it. Any of them failing would surface only after `down` (a service that never
# starts, a backend never healthy) or never (a production image that can seed). Same for the
# default backend and a custom one. It replaces 1.11.0's grep for a Symfony /health route.
# The app's compose layer (lib/layer-guard.sh, phase D): what compose.app.yml adds and changes, checked
# against what a layer may do (OD3, OD4, OD7, OD8), after build and pull (an image's own healthcheck is only
# known with the image on the host) and before `down`. Silent with no layer.
if ! layer_guard deploy shared -p "$APP_NAME"; then
  echo "!! DEPLOY ABORTED: compose.app.yml asks for something a layer may not do (above). Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 $0" >&2
  exit 1
fi

echo ">> image gate"
if ! "$(dirname "$0")/lib/image-gate.sh" "${COMPOSE[@]}"; then
  echo "!! DEPLOY ABORTED: the image about to be deployed fails the gate (above). Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 ./scripts/deploy.sh" >&2
  exit 1
fi

# down borra los containers viejos antes de recrearlos.
# --profile '*' mete en scope del down a TODOS los servicios con profile (cron,
# queues, y los que agregue el fork). Sin esto, un servicio detrás de un profile
# inactivo no se baja — `down` lo saltea y --remove-orphans tampoco (sigue
# definido en el YAML, no es huérfano) → queda corriendo stale. Antes se usaba
# COMPOSE_PROFILES=cron, que REEMPLAZA los profiles del .env: dejaba afuera a
# `queues`. Los servicios desactivados en shared-infra (database/rabbitmq) entran
# en scope pero no tienen containers en este project: el down no los toca.
# El `up` de abajo usa los profiles del `.env` del host (COMPOSE_PROFILES): cada
# servicio con profile vuelve a levantar solo si la app lo declaró ahí.
echo ">> down"
"${COMPOSE[@]}" --profile '*' down --remove-orphans

# --wait: OK only when the one-shot `migrate` exited 0 and every long-running service is
# healthy (the backend's healthcheck is its own GET /health). Until 1.11.0 a plain `up -d`
# returned 0 with the backend in a restart loop on a failed migration (E-backend-slot, M1).
# The timeout bounds a service that never becomes healthy (the backend's start period is 60 s).
echo ">> up -d --no-build --wait"
if ! "${COMPOSE[@]}" up -d --no-build --wait --wait-timeout "${OLIVA_DEPLOY_WAIT_TIMEOUT:-300}"; then
  # The reason is in the containers' logs, not in the output of `up` (a failed migration,
  # the backend refusing to start on a public secret, a bad Caddyfile in the gateway, which
  # makes the whole stack look down even when the backend is fine): bring them here.
  echo "!! up failed: the stack is NOT serving. Last lines of ${UP_LOG_SERVICES[*]}:" >&2
  "${COMPOSE[@]}" logs --no-color --tail 25 "${UP_LOG_SERVICES[@]}" >&2 || true
  exit 1
fi

echo ">> estado:"
"${COMPOSE[@]}" ps
layer_status "${COMPOSE[@]}"

# La imagen que se acaba de reemplazar queda sin tag: sin esto, cada deploy suma ~750 MB.
prune_build_leftovers

# Solo avisan, no abortan (el stack ya está arriba). UPGRADING.md se lee de git: el
# working tree ya no tiene docs/.
run_upgrade_guards "${COMPOSE[@]}"
show_pending_upgrade_actions host || true

echo ">> OK. Profiles opcionales (cron, queues): se activan con COMPOSE_PROFILES en el .env del host."
