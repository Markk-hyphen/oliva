#!/usr/bin/env bash
#
# Deploy del stack de STAGING de una app Oliva sobre infra compartida.
# Análogo a deploy.sh, pero usa la imagen staging y un project
# name propio (-p <app>-staging) para no interferir con el stack de producción.
#
# Prerequisitos (primera vez, una sola vez por app):
#   1. Provisionar la DB de staging en el Postgres compartido:
#        ~/infra/scripts/provision-postgres.sh <app>_staging_db <app>_staging_user
#   2. Completar .env.staging (copiar de .env.staging.example y setear DATABASE_URL).
#
# Uso:
#   ./scripts/deploy-staging.sh            # app_name = nombre del directorio actual
#   ./scripts/deploy-staging.sh ong        # app_name explícito
#   SKIP_PULL=1 ./scripts/deploy-staging.sh   # no hace git pull
set -euo pipefail

APP_NAME="${1:-$(basename "$PWD")}"
STAGING_PROJECT="${APP_NAME}-staging"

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
assert_project_owned_here "$STAGING_PROJECT"

# The stack's command, from the one helper that builds compose file lists (scripts/lib/compose-files.sh).
# The minimum Docker Compose (OD11): checked before anything runs, so nothing is stopped on a host
# whose Compose would resolve the stack differently.
oliva_compose_version_guard || { echo "!! DEPLOY ABORTED: nothing was stopped; the current stack is still running." >&2; exit 1; }
# The stack's command is built after the slots check below: since 1.15.0 its file list comes from .oliva-app.

echo ">> Deploy de STAGING '$STAGING_PROJECT' desde $PWD"

# Antes del pull: mismo motivo que en deploy.sh (sembrar el estado de acciones de upgrade).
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

# The environment, before `down`, as deploy.sh does. Staging never ran it until 1.13.0 (E5): a
# DATABASE_URL in .env.staging that the backend cannot use failed only at `migrate`, after `down`.
# Resolved with the staging overlay, so .env.staging is what is checked.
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
!!      push), not on this host. Then: ./scripts/deploy-staging.sh
!! ================================================================

EOF
  exit 1
fi
# A failed `up` shows these services' logs: the backend's only while the slot is present (B4; an absent one
# is "no such service"). Read after the slots' check above: the marker is valid here.
UP_LOG_SERVICES=(gateway); _bp=0; slot_present backend || _bp=$?; (( _bp == 1 )) || UP_LOG_SERVICES=(migrate backend gateway)

# The stack's command (scripts/lib/compose-files.sh): its list follows the marker the check above accepted.
oliva_compose staging -p "$STAGING_PROJECT" || { echo "!! DEPLOY ABORTED: the stack's compose list cannot be built (above). Nothing was stopped." >&2; exit 1; }
COMPOSE=("${OLIVA_COMPOSE[@]}")

echo ">> compose layout"
if ! compose_layout_print; then
  cat >&2 <<EOF

!! ================================================================
!! DEPLOY ABORTED: staging '$STAGING_PROJECT' is not on the $OLIVA_COMPOSE_LAYOUT compose layout,
!! or does not keep it (see above). Nothing was stopped: the current
!! stack is still running.
!!
!! Fix: what the lines above name. ./oliva init --adopt runs in the
!!      app's repository (commit, push), not on this host; a line of
!!      this host's .env (COMPOSE_FILE) is removed here. Then:
!!      ./scripts/deploy-staging.sh
!! ================================================================

EOF
  exit 1
fi

# The backend's files against the marker (lib/backend-slot.sh, since 1.16.0), as deploy.sh: before env check, which
# reads the variables of the backend the marker names.
if ! backend_files_guard; then
  echo "!! STAGING DEPLOY ABORTED (see above). Nothing was stopped." >&2
  exit 1
fi
echo ">> env check"
if ! env_check quiet "${COMPOSE[@]}"; then
  echo "!! STAGING DEPLOY ABORTED: the configuration or the environment is not fit (above). Nothing was stopped." >&2
  echo "!! Fix: what the lines above name (a compose file, .env.staging, ./oliva env init), then: SKIP_PULL=1 ./scripts/deploy-staging.sh" >&2
  exit 1
fi

# Queues, before `down` (lib/queue-guard.sh): the same checks as production, plus the one
# only staging has. .env.staging.example separated the database and inherited production's
# broker, so the staging worker consumed production's messages (measured in the queue-slot
# epic). Production's configuration is resolved to compare: no container is touched.
echo ">> queue check"
# Fail closed (phase D step 6): until 1.14.0 a production that did not resolve skipped this comparison, and
# staging went on, possibly on production's vhost. env check already stops on it; this is the second lock.
if ! PROD_CONFIG="$(oliva_compose shared -p "$APP_NAME" && "${OLIVA_COMPOSE[@]}" config 2>/dev/null)" || [[ -z "$PROD_CONFIG" ]]; then
  echo "!! STAGING DEPLOY ABORTED: production's configuration (project $APP_NAME) does not resolve, so staging cannot be compared with it. Nothing was stopped." >&2
  echo "!! Fix production's first (./oliva env check), then: SKIP_PULL=1 ./scripts/deploy-staging.sh" >&2
  exit 1
fi
queue_ok=1
queue_guard "${COMPOSE[@]}" || queue_ok=0
realtime_guard "${COMPOSE[@]}" || queue_ok=0
queue_guard_staging "$PROD_CONFIG" "${COMPOSE[@]}" || queue_ok=0
build_guard "${COMPOSE[@]}" || queue_ok=0
backend_card_guard "${COMPOSE[@]}" || queue_ok=0
bind_guard "${COMPOSE[@]}" || queue_ok=0
shared_names_guard deploy "${COMPOSE[@]}" || queue_ok=0
if (( ! queue_ok )); then
  echo "!! STAGING DEPLOY ABORTED (see above). Nothing was stopped." >&2
  exit 1
fi

# Build BEFORE `down` (friction X21): a failed build leaves the running staging stack up.
echo ">> build"
if ! "${COMPOSE[@]}" build; then
  echo "!! STAGING DEPLOY ABORTED: the build failed. Nothing was stopped." >&2
  exit 1
fi

# Pull BEFORE `down` (friction X34): what `up` would pull after `down` (missing images only).
echo ">> pull"
if ! "${COMPOSE[@]}" pull --policy missing --ignore-buildable; then
  echo "!! STAGING DEPLOY ABORTED: an image could not be pulled. Nothing was stopped." >&2
  exit 1
fi

# The image gate (lib/image-gate.sh, since 1.13.0) on the staging image just built, before `down`:
# its commands exist, oliva-seed is there (this deploy seeds with it), GET /health answers with
# no database, SIGTERM stops it. Same as deploy.sh.
# The app's compose layer (lib/layer-guard.sh, phase D): what compose.app.yml adds and changes, checked
# against what a layer may do (OD3, OD4, OD7, OD8), after build and pull (an image's own healthcheck is only
# known with the image on the host) and before `down`. Silent with no layer.
if ! layer_guard deploy staging -p "$STAGING_PROJECT"; then
  echo "!! DEPLOY ABORTED: compose.app.yml asks for something a layer may not do (above). Nothing was stopped: the current stack is still running." >&2
  echo "!! After the fix: SKIP_PULL=1 $0" >&2
  exit 1
fi

echo ">> image gate"
if ! "$(dirname "$0")/lib/image-gate.sh" "${COMPOSE[@]}"; then
  echo "!! STAGING DEPLOY ABORTED: the image fails the gate (above). Nothing was stopped." >&2
  exit 1
fi

echo ">> down"
# --profile '*': mismo motivo que en deploy.sh (bajar todos los servicios con profile).
"${COMPOSE[@]}" --profile '*' down --remove-orphans

# build-everything (no enumerar servicios): enumerar es lo frágil — es lo que
# en finanzas-ong dejó el frontend STALE (build solo listaba backend) y se
# pudre de nuevo en cuanto un fork agregue un servicio buildeable más. Alinea
# además con deploy.sh (prod), que ya usa up -d --build.
# --wait, like deploy.sh: OK only when `migrate` exited 0 (it migrates the staging database,
# .env.staging loads last) and every service is healthy. The explicit migrate that used to
# follow is gone: the one-shot `migrate` service does it before anything else starts.
echo ">> up -d --no-build --wait (target backend/scheduler/migrate: staging)"
if ! "${COMPOSE[@]}" up -d --no-build --wait --wait-timeout "${OLIVA_DEPLOY_WAIT_TIMEOUT:-300}"; then
  echo "!! up failed. Last lines of ${UP_LOG_SERVICES[*]}:" >&2
  "${COMPOSE[@]}" logs --no-color --tail 25 "${UP_LOG_SERVICES[@]}" >&2 || true
  exit 1
fi

# The backend contract's Seed hook. It exists only in the staging and dev images (the
# production image has no seed capability at all), and it replaces the staging data.
if (( _bp == 1 )); then
  echo ">> seeding: SKIP (backend absent: no backend to seed)"
else
  echo ">> seeding (oliva-seed: staging fixtures)"
  docker exec "${STAGING_PROJECT}-backend-1" oliva-seed
fi

echo ">> estado:"
"${COMPOSE[@]}" ps
layer_status "${COMPOSE[@]}"

# La imagen que se acaba de reemplazar queda sin tag: sin esto, cada deploy suma ~750 MB.
prune_build_leftovers

run_upgrade_guards "${COMPOSE[@]}"
# Staging only warns about its environment (its data is disposable); prod aborts (deploy.sh).
guard_env "${COMPOSE[@]}" || true
show_pending_upgrade_actions host || true

echo ">> OK — staging corriendo en project '${STAGING_PROJECT}'."
echo "   DB de staging es desechable. Para reiniciar con datos frescos:"
echo "   SKIP_PULL=1 ./scripts/deploy-staging.sh"
