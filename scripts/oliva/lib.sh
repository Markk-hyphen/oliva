# shellcheck shell=bash
#
# Helpers compartidos por scripts/oliva/*.sh. Se sourcea, no se ejecuta.
# Todos los scripts corren desde la raíz del repo (Oliva o un fork).

OLIVA_REMOTE="${OLIVA_REMOTE:-oliva-upstream}"
OLIVA_REMOTE_URL="${OLIVA_REMOTE_URL:-https://github.com/Markk-hyphen/oliva.git}"

# The branch an app clones and syncs from: `main` minus Oliva's own project files, cut by
# release.sh at each version (docs/roadmap/epics/E-app-birth.md). `main` is where Oliva is
# developed; it carries Oliva's README, log and roadmap, which are not an app's.
OLIVA_BRANCH="${OLIVA_BRANCH:-release}"

# Where Oliva's own data files (project-paths.txt, owned-paths.txt, slot-paths.txt …) are read from:
# this checkout for every tool; sync.sh sets it to the tree it runs from, which under a hand-off is the
# destination's, not the app's previous version (1.14.2, runbook N1). App state (OLIVA_VERSION,
# .oliva-app, .oliva/) is always the checkout's.
OLIVA_DATA_ROOT="${OLIVA_DATA_ROOT:-.}"

die()  { echo "ERROR: $*" >&2; exit 1; }
info() { echo ">> $*"; }
warn() { echo "!! $*" >&2; }

require_repo_root() {
  # The project's root, in either compose layout: sync.sh runs on a pre-1.14.0 tree too (it is what brings
  # 1.14.0). Whatever runs compose refuses the old layout itself (scripts/lib/compose-files.sh), naming
  # `./oliva init --adopt`. Not backend/ nor frontend/: either can be an absent slot since 1.15.0 (scaffolding B4);
  # scripts/oliva/ is in every Oliva tree.
  [[ ( -f compose.base.yml || -f docker-compose.yml ) && -d scripts/oliva ]] \
    || die "run this from the project's root (where compose.base.yml is)."
}

require_clean_tree() {
  git diff --quiet && git diff --cached --quiet \
    || die "hay cambios sin commitear en archivos versionados. Commitealos o stasheálos antes."
}

# X43 (measured 2026-12-05): a tree with root-owned files (dev ran as root before 1.8.0) aborts
# `git merge` HALFWAY through, with "Permission denied" writing one of them — leaving dozens of
# untracked files in the working tree but NO MERGE_HEAD (git never recorded the merge as in
# progress), a confusing state for anyone who doesn't already know the cause. Catching it before
# the merge starts means the merge never gets to abort this way. `node_modules` is pruned: npm
# routinely leaves root-owned files there too, but it is never part of a merge (gitignored).
require_writable_tree() {
  local -a offenders
  mapfile -t offenders < <(find backend frontend -path '*/node_modules' -prune -o ! -writable -print 2>/dev/null)
  (( ${#offenders[@]} == 0 )) && return 0
  die "$(printf '%s\n' \
    "${#offenders[@]} archivo(s) no son escribibles (root-owned, de cuando dev corría como root antes de Oliva 1.8.0):" \
    "  ${offenders[0]}$( (( ${#offenders[@]} > 1 )) && echo " (y $(( ${#offenders[@]} - 1 )) más)" )" \
    "Un merge con esto en el medio aborta a mitad de camino (deja archivos sin trackear, sin MERGE_HEAD)." \
    "Fix antes de syncear:" \
    "  docker run --rm -v \"\$PWD/backend:/b\" alpine chown -R $(id -u):$(id -g) /b/config /b/migrations /b/src /b/tests /b/var")"
}

# Oliva's own project files: never reach an app (release.sh removes them from `release`).
project_paths() { grep -vE '^[[:space:]]*(#|$)' "$OLIVA_DATA_ROOT/scripts/oliva/project-paths.txt" 2>/dev/null || true; }

# The paths that are an app's IDENTITY: written by the app, never by Oliva. A sync keeps
# the app's version of each, whatever the merge did (see apply_identity_rule in sync.sh).
# compose.app.yml since 1.14.0: Oliva ships it empty and says it never changes it; should a later Oliva touch
# the template's comment, the app's layer still wins (runbook N13).
identity_paths() { printf '%s\n' README.md AGENTS.md agent-commits.md commits.md docs/concepts.md compose.app.yml; }

# An initialized app carries this tracked marker (written by `./oliva init`).
OLIVA_APP_MARKER=".oliva-app"
is_app() { [[ -f "$OLIVA_APP_MARKER" ]]; }

# Versión de Oliva sobre la que está este checkout (archivo OLIVA_VERSION, desde 1.1.0).
local_oliva_version() { cat OLIVA_VERSION 2>/dev/null || echo "0.0.0"; }

# version_lt A B → true si A < B (semver simple, sin pre-releases).
version_lt() { [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | sed -n 1p)" == "$1" ]]; }

# Imagen base del backend tal como la fija backend/Dockerfile (PHP exacto del proyecto).
# The stage NAMED frankenphp_upstream (`FROM <image> AS frankenphp_upstream`), never a line that only mentions
# it: `FROM frankenphp_upstream AS frankenphp_base` used to be taken when the stage was renamed, and its first
# word ("frankenphp_upstream") became an image to build from (P2, measured). Flags (--platform) are skipped.
backend_base_image() {
  awk 'toupper($1) == "FROM" && toupper($(NF-1)) == "AS" && $NF == "frankenphp_upstream" {
         i = 2; while (i < NF && $i ~ /^--/) i++; print $i; exit }' backend/Dockerfile 2>/dev/null
}
frontend_base_image() { awk '/^FROM / {print $2; exit}' frontend/Dockerfile; }

# Imagen de herramientas: el PHP EXACTO del proyecto + composer. Se usa para tocar
# composer.lock sin depender de que la imagen dev del proyecto exista o buildee
# (en medio de un merge con conflictos, no buildea). Las extensiones PHP no están
# en esta imagen: se ignoran solo los requisitos ext-* al resolver, nunca la
# versión de PHP (resolver con otro PHP podría elegir paquetes incompatibles).
composer_tool_image() {
  local base tag
  base="$(backend_base_image)"
  [[ -n "$base" ]] || die "no encuentro el FROM ... AS frankenphp_upstream en backend/Dockerfile"
  tag="oliva-tools/composer:${base##*:}"
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    info "construyendo imagen de herramientas $tag (una sola vez)" >&2
    printf 'FROM %s\nCOPY --from=composer/composer:2-bin /composer /usr/bin/composer\n' "$base" \
      | docker build -q -t "$tag" - >/dev/null \
      || die "could not build the tools image $tag from $base (docker's error above)"
  fi
  echo "$tag"
}

# composer <args...> sobre ./backend, como el usuario del host (los archivos no quedan de root).
# `|| return 1` / `|| exit 1` after composer_tool_image: it dies inside $(…), which ends only that subshell,
# and under a `… || warn` caller set -e is off, so `docker run ""` used to follow ("invalid reference
# format"), reported as a composer failure (P2, measured in a custom app's `deps.sh audit`).
run_composer() {
  local img
  img="$(composer_tool_image)" || return 1
  docker run --rm -u "$(id -u):$(id -g)" -e COMPOSER_HOME=/tmp/composer \
    -v "$PWD/backend:/app" -w /app --entrypoint composer "$img" \
    --no-interaction "$@"
}

# Para comandos que resuelven (update/outdated): ignorar solo extensiones, nunca PHP.
# shellcheck disable=SC2034  # lo usan los scripts que sourcean este archivo
IGNORE_EXT="--ignore-platform-req=ext-*"

# yarn <args...> sobre ./frontend con la imagen de node del propio Dockerfile.
# node_modules va a /tmp del container: el host solo ve package.json / yarn.lock.
# The image is read first: with frontend/Dockerfile missing (the frontend absent) `docker run ""` followed, reported
# as a yarn failure ("yarn audit reporta CVEs"). Same class as run_composer's (P2, B5).
run_yarn() {
  local img
  img="$(frontend_base_image 2>/dev/null || true)"
  [[ -n "$img" ]] || { warn "no FROM in frontend/Dockerfile: yarn not run"; return 1; }
  docker run --rm -u "$(id -u):$(id -g)" -e HOME=/tmp \
    -v "$PWD/frontend:/w" -w /w "$img" \
    yarn --non-interactive --ignore-scripts --modules-folder /tmp/node_modules "$@"
}

# Paquetes de composer.lock como "nombre version" (prod + dev), desde un ref de git.
composer_lock_versions() {
  git show "$1:backend/composer.lock" 2>/dev/null \
    | jq -r '(.packages + ."packages-dev")[] | "\(.name) \(.version)"' | sort
}

# Aborta si backend/composer.json tiene constraints sin techo (ver unbound-constraints.php).
# Va ANTES de cada `composer update` que corren los scripts: después, el major ya entró.
require_bounded_constraints() {
  local img out
  img="$(composer_tool_image)" || exit 1
  out="$(docker run --rm \
    -v "$PWD/backend/composer.json:/c/composer.json:ro" \
    -v "$(cd "$OLIVA_DATA_ROOT" && pwd)/scripts/oliva/unbound-constraints.php:/c/check.php:ro" \
    --entrypoint php "$img" /c/check.php /c/composer.json)" && return 0
  warn "backend/composer.json tiene constraints sin techo: composer podría instalar un major sin aviso."
  echo "$out" | sed 's/^/     /' >&2
  die "ponele techo a cada uno (ej. \">=3.7.1\" → \"^3.7.1\") y volvé a correr."
}
