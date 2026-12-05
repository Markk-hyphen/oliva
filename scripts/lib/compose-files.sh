# shellcheck shell=bash
# The ONE place that builds a compose file list (phase D of E-backend-slot, QD5). Every Oliva tool
# that runs `docker compose` on a stack gets its arguments from here; tests/compose-layout.sh fails
# on a file list written anywhere else. Self-contained on purpose: the deploy scripts source the
# libraries of scripts/lib without scripts/oliva/lib.sh (gotcha 33).
#
#   oliva_compose <stack> [-p NAME]  fills the array OLIVA_COMPOSE with the whole command:
#                                    env OLIVA_STACK=<stack> docker compose [-p NAME] <arguments>
#   oliva_compose_args <stack>       fills OLIVA_COMPOSE_ARGS with the arguments only
#   oliva_compose_files <stack>      prints the arguments, one per line (`./oliva compose-files`)
#   oliva_build_targets <stack>      the services a build must name, one per image (CI's bake, OD9-1)
#
# OLIVA_STACK names the images the app's layer builds (`${COMPOSE_PROJECT_NAME}-<svc>:${OLIVA_STACK:-dev}`,
# OD4-A). It travels INSIDE each command, never exported: a script that builds two stacks (verify: dev and
# prod; deploy-staging.sh: staging and production's config) would otherwise tag one stack's images with the
# other's name. `shared` builds production images, so its OLIVA_STACK is `prod`.
#
# Stacks:
#   dev      compose.yaml (base, every slot's dev file, the app's layer) + compose.override.yml when it
#            exists. Compose discovers that override only when no -f is given (N2, measured): a tool
#            passing -f must name it, or its view of dev differs from a bare `docker compose up`.
#   prod     base + compose.prod.yml + the layer                     (a standalone production stack)
#   shared   base + compose.prod.yml + compose.shared-infra.yml + the layer         (deploy.sh)
#   staging  shared + compose.staging.yml + the layer, interpolating from .env THEN .env.staging
#            (M20: a single --env-file replaces .env, so both, always, in this order)
#
# The base is always FIRST: Compose resolves every relative path against the directory of the first
# file (M18), so a list starting with a slot file would resolve against compose/<slot>/, silently.
# The app's layer is always LAST. Paths are relative: run from the project's root (checked).

OLIVA_COMPOSE_STACKS="dev prod shared staging"

oliva_compose_args() {
  local stack="${1:-}"
  OLIVA_COMPOSE_ARGS=()
  if [[ ! -f compose.base.yml ]]; then
    echo "!! compose: no compose.base.yml in $PWD: run from the project's root." >&2
    [[ -f docker-compose.yml ]] && echo "!! compose: this checkout still has the pre-1.14.0 layout (docker-compose.yml, no compose.base.yml): Oliva's tools are newer than its compose files. Merge Oliva first (scripts/oliva/sync.sh start), then ./oliva init --adopt" >&2
    return 1
  fi
  case "$stack" in
    dev)
      OLIVA_COMPOSE_ARGS=(-f compose.yaml)
      [[ -f compose.override.yml ]] && OLIVA_COMPOSE_ARGS+=(-f compose.override.yml)
      ;;
    prod)    OLIVA_COMPOSE_ARGS=(-f compose.base.yml -f compose.prod.yml -f compose.app.yml) ;;
    shared)  OLIVA_COMPOSE_ARGS=(-f compose.base.yml -f compose.prod.yml -f compose.shared-infra.yml -f compose.app.yml) ;;
    staging) OLIVA_COMPOSE_ARGS=(--env-file .env --env-file .env.staging
               -f compose.base.yml -f compose.prod.yml -f compose.shared-infra.yml -f compose.staging.yml -f compose.app.yml) ;;
    *) echo "!! compose: unknown stack '$stack' (one of: $OLIVA_COMPOSE_STACKS)" >&2; return 1 ;;
  esac
  return 0
}

oliva_stack_tag() { [[ "$1" == shared ]] && echo prod || echo "$1"; }

oliva_compose() {
  local stack="${1:-}"; shift || true
  oliva_compose_args "$stack" || return 1
  OLIVA_COMPOSE=(env "OLIVA_STACK=$(oliva_stack_tag "$stack")" docker compose "$@" "${OLIVA_COMPOSE_ARGS[@]}")
}

# oliva_build_targets <stack>: the services a build of this stack must name, one per line: every service with
# `build:` (profiles included: a profile decides what starts, not what an image must exist for), ONE per image
# name (bake builds a target per service, and five of Oliva's share the backend's image). Nothing fixed: a
# service the app's layer builds is listed by the same rule (OD9-1). → 1 when the stack does not resolve.
oliva_build_targets() {
  local cfg
  oliva_compose "$1" || return 1
  cfg="$("${OLIVA_COMPOSE[@]}" --profile '*' config 2>/dev/null)" || { echo "!! compose: the $1 stack does not resolve (./oliva env check names why)" >&2; return 1; }
  awk '/^[^ ]/ { top = $0; next } top != "services:" { next }
    /^  [^ ]/ { flush(); s = $1; sub(/:$/, "", s); b = 0; img = ""; next }
    /^    build:/ { b = 1 } /^    image: / { img = $2 }
    function flush() { if (s != "" && b && !((img == "" ? s : img) in seen)) { seen[img == "" ? s : img] = 1; print s } }
    END { flush() }' <<< "$cfg"
}

oliva_compose_files() {
  oliva_compose_args "$1" || return 1
  printf '%s\n' "${OLIVA_COMPOSE_ARGS[@]}"
}

# oliva_compose_views <stack> [-p NAME]: the same stack seen without the app's files and with each of
# them, for the layer guard (scripts/lib/layer-guard.sh), which compares what each file changes:
#   OLIVA_VIEW_OLIVA  Oliva's files only
#   OLIVA_VIEW_APP    + compose.app.yml (every stack)
#   OLIVA_VIEW_DEV    + compose.override.yml (dev only, when it exists; otherwise empty)
# Each is a whole command, like OLIVA_COMPOSE. Dev without the layer is the include list of
# compose.yaml minus compose.app.yml, written out with the base first (the project directory stays the
# root, M18): compose.yaml is Oliva's, so its list is the one place the slot files are named.
oliva_compose_views() {
  local stack="${1:-}"; shift || true
  local tag f; local -a envf=() slots=()
  OLIVA_VIEW_OLIVA=(); OLIVA_VIEW_APP=(); OLIVA_VIEW_DEV=()
  oliva_compose_args "$stack" || return 1
  tag="$(oliva_stack_tag "$stack")"
  case "$stack" in
    dev)
      while IFS= read -r f; do
        [[ "$f" == compose.base.yml || "$f" == compose.app.yml ]] && continue
        slots+=(-f "$f")
      done <<< "$(awk '/^include:/ { i = 1; next } i && /^[^ #]/ { i = 0 } i && /^[[:space:]]+- [^ ]+\.ya?ml[[:space:]]*$/ { print $2 }' compose.yaml)"
      (( ${#slots[@]} )) || { echo "!! compose: no slot files in compose.yaml's include list" >&2; return 1; }
      OLIVA_VIEW_OLIVA=(env "OLIVA_STACK=$tag" docker compose "$@" -f compose.base.yml "${slots[@]}")
      OLIVA_VIEW_APP=(env "OLIVA_STACK=$tag" docker compose "$@" -f compose.yaml)
      [[ -f compose.override.yml ]] && OLIVA_VIEW_DEV=(env "OLIVA_STACK=$tag" docker compose "$@" -f compose.yaml -f compose.override.yml)
      ;;
    *)
      [[ "${OLIVA_COMPOSE_ARGS[0]}" == --env-file ]] && envf=("${OLIVA_COMPOSE_ARGS[@]:0:4}")
      OLIVA_VIEW_APP=(env "OLIVA_STACK=$tag" docker compose "$@" "${OLIVA_COMPOSE_ARGS[@]}")
      for f in "${OLIVA_COMPOSE_ARGS[@]:${#envf[@]}}"; do
        [[ "$f" == compose.app.yml ]] && { unset 'slots[-1]'; continue; }   # drops the -f before it
        slots+=("$f")
      done
      OLIVA_VIEW_OLIVA=(env "OLIVA_STACK=$tag" docker compose "$@" "${envf[@]}" "${slots[@]}")
      ;;
  esac
  return 0
}

# ── The minimum Compose (OD11) ──────────────────────────────────────────────────────────────────
# 2.26.0: the lowest version on which the layout was measured identical to the latest (M13, M18, M20).
# Older versions are not promised; below it, verify is red and a deploy aborts before `down`.
OLIVA_COMPOSE_MIN="2.26.0"

# oliva_compose_version_guard → 0 when `docker compose` is at least the minimum; 1 with the fix on stderr
# when it is older or cannot be read (a version Oliva cannot read is never taken as good).
oliva_compose_version_guard() {
  local v
  v="$(docker compose version --short 2>/dev/null)"; v="${v#v}"
  if [[ ! "$v" =~ ^[0-9]+\.[0-9]+\.[0-9]+ ]]; then
    echo "!! compose: cannot read the Docker Compose version (\`docker compose version --short\` gave \"$v\")." >&2
    echo "!!          Oliva needs Docker Compose >= $OLIVA_COMPOSE_MIN (the v2 plugin): https://docs.docker.com/compose/install/" >&2
    return 1
  fi
  v="${BASH_REMATCH[0]}"
  if [[ "$(printf '%s\n%s\n' "$OLIVA_COMPOSE_MIN" "$v" | sort -V | sed -n 1p)" != "$OLIVA_COMPOSE_MIN" ]]; then
    echo "!! compose: Docker Compose $v is older than $OLIVA_COMPOSE_MIN, the minimum Oliva supports since 1.14.0." >&2
    echo "!!          Upgrade it (https://docs.docker.com/compose/install/), then run this again." >&2
    return 1
  fi
  return 0
}
