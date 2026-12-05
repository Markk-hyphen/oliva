#!/usr/bin/env bash
#
# Baja el stack de STAGING de una app Oliva sobre infra compartida.
# Análogo a down.sh, pero con los 4 overlays y project name propio
# (-p <app>-staging) para no tocar el stack de producción.
#
# Uso:
#   ./scripts/down-staging.sh         # app_name = nombre del directorio actual
#   ./scripts/down-staging.sh ong     # app_name explícito
#
# Nunca borra volúmenes (no pasa -v): la DB desechable de staging queda a
# salvo (si se quiere purgar de verdad, bajar con -v a mano).
# Corre desde la raíz del repo de la app en el VPS.
set -euo pipefail

APP_NAME="${1:-$(basename "$PWD")}"
STAGING_PROJECT="${APP_NAME}-staging"

source "$(dirname "$0")/lib/project-guard.sh"
source "$(dirname "$0")/lib/compose-files.sh"
assert_not_staging_name "$APP_NAME"
assert_project_owned_here "$STAGING_PROJECT"

# The stack's command, from the one helper that builds compose file lists (scripts/lib/compose-files.sh).
oliva_compose staging -p "$STAGING_PROJECT" || exit 1
COMPOSE=("${OLIVA_COMPOSE[@]}")

echo ">> down de '$STAGING_PROJECT' desde $PWD"
# --profile '*': mismo motivo que en deploy.sh (bajar todos los servicios con profile).
"${COMPOSE[@]}" --profile '*' down --remove-orphans

echo ">> OK, servicios de '$STAGING_PROJECT' abajo (volúmenes intactos)."
