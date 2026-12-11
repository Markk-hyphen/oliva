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
#   oliva_slot_files <stack>         the stack's compose files, one per line, from the app's .oliva-app
#   oliva_render_state [--print]     writes compose.state.yml (dev's list, for a bare `docker compose`)
#
# Stacks (scaffolding B1: the files of the slots present in .oliva-app, and of the joints whose two slots
# are present; levels in order, each level: the gateway, the slots, the backend's dev extras, the joints):
#   dev      compose.yaml, which includes compose.state.yml (rendered from the marker by oliva_render_state:
#            the base and dev levels, the app's layer last), + compose.override.yml when it exists. Compose
#            discovers that override only when no -f is given (N2, measured): a tool passing -f must name it.
#   prod     the base and prod levels + the layer                    (a standalone production stack)
#   shared   the base, prod and shared levels + the layer                             (deploy.sh)
#   staging  the base, prod, shared and staging levels + the layer, interpolating from .env THEN .env.staging
#            (M20: a single --env-file replaces .env, so both, always, in this order)
#
# A level's file of a slot is compose/<slot>/<level>.yml (the gateway's base level is compose.base.yml), of
# a joint compose/joints/<a>+<b>/<level>.yml; a level a slot does not change has no file. In dev the backend
# also brings compose/backend/dev.<slot>[+<slot>…].yml, loaded while every slot named is present: how its image
# runs in another slot's service (worker, scheduler, the scheduler's wait for the database: R24). compose.base.yml is always FIRST: Compose resolves every relative path against the
# directory of the first file (M18). The app's layer is always LAST. Run from the project's root (checked).

OLIVA_COMPOSE_STACKS="dev prod shared staging"
OLIVA_COMPOSE_STATE="compose.state.yml"
# The marker's one reader (scaffolding A1): the lists follow the slots it says are present.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"

_cf_levels() { case "$1" in dev) echo "base dev" ;; prod) echo "base prod" ;; shared) echo "base prod shared" ;;
  staging) echo "base prod shared staging" ;; *) return 1 ;; esac; }

# oliva_slot_files <stack> → the stack's files, one per line (compose.app.yml last); 1 on an unknown stack or a
# marker the reader cannot read (message on stderr). A file Oliva ships for a present slot that is missing is
# simply not listed here: the compose-layout guard reports it (R13), with the fix.
oliva_slot_files() {
  local stack="$1" levels l line s st f j a b x
  levels="$(_cf_levels "$stack")" || { echo "!! compose: unknown stack '$stack' (one of: $OLIVA_COMPOSE_STACKS)" >&2; return 1; }
  local -A P=(); local order=() states
  # Captured whole, with its status: a reader failing halfway would leave a partial view, and a list built
  # from it would load the wrong slots with nothing said (a `< <(…)` loses the status).
  states="$(oliva_states)" || { echo "!! compose: .oliva-app cannot be read (above): no compose list without it." >&2; return 1; }
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    s="${line%%=*}"; st="${line#*=}"
    [[ "$st" == absent ]] || P[$s]=1
    [[ "$s" == gateway ]] || order+=("$s")
  done <<< "$states"
  (( ${#P[@]} )) || { echo "!! compose: .oliva-app cannot be read (above): no compose list without it." >&2; return 1; }
  for l in $levels; do
    if [[ "$l" == base ]]; then echo compose.base.yml; else [[ -f "compose/gateway/$l.yml" ]] && echo "compose/gateway/$l.yml"; fi
    for s in "${order[@]}"; do
      [[ -n "${P[$s]:-}" && -f "compose/$s/$l.yml" ]] && echo "compose/$s/$l.yml"
    done
    if [[ "$l" == dev && -n "${P[backend]:-}" ]]; then
      # compose/backend/dev.<slot>[+<slot>…].yml: loaded while every slot its name lists is present (R24).
      for f in compose/backend/dev.*.yml; do
        [[ -f "$f" ]] || continue
        x="${f#compose/backend/dev.}"; x="${x%.yml}"
        local all=1 n; IFS=+ read -ra _cf_need <<< "$x"
        for n in "${_cf_need[@]}"; do [[ -n "${P[$n]:-}" ]] || all=0; done
        (( all )) && echo "$f"
      done
    fi
    for j in compose/joints/*+*/; do
      j="${j%/}"; j="${j#compose/joints/}"; a="${j%+*}"; b="${j#*+}"
      [[ -n "${P[$a]:-}" && -n "${P[$b]:-}" && -f "compose/joints/$j/$l.yml" ]] && echo "compose/joints/$j/$l.yml"
    done
  done
  echo compose.app.yml
}

# oliva_render_state [--print]: compose.state.yml, dev's list for a bare `docker compose` (compose.yaml includes
# it). Paths relative to the root, where the file lives (R1). --print writes it to stdout instead (the
# compose-layout guard compares the file with it).
oliva_render_state() {
  local list f out
  list="$(oliva_slot_files dev)" || return 1
  out="$(
    echo "# The compose files of this app's development stack, from its .oliva-app. GENERATED by Oliva"
    echo "# (scripts/lib/compose-files.sh, oliva_render_state): never edited by hand. ./oliva init --adopt writes it"
    echo "# again; the compose-layout guard stops verify and the deploys while it differs from the marker."
    echo "include:"
    echo "  - path:"
    while IFS= read -r f; do echo "      - $f"; done <<< "$list"
  )"
  if [[ "${1:-}" == --print ]]; then printf '%s\n' "$out"; else printf '%s\n' "$out" > "$OLIVA_COMPOSE_STATE"; fi
}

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
    prod|shared|staging)
      local f
      [[ "$stack" == staging ]] && OLIVA_COMPOSE_ARGS=(--env-file .env --env-file .env.staging)
      local list; list="$(oliva_slot_files "$stack")" || { OLIVA_COMPOSE_ARGS=(); return 1; }
      while IFS= read -r f; do OLIVA_COMPOSE_ARGS+=(-f "$f"); done <<< "$list"
      # Never ${a[-1]} on an empty array: a bad subscript is an expansion error, and it ends a non-interactive
      # shell (doctor, which hides this stderr, printed nothing at all on a broken marker).
      local n=${#OLIVA_COMPOSE_ARGS[@]}
      (( n > 0 )) && [[ "${OLIVA_COMPOSE_ARGS[n-1]}" == compose.app.yml ]] || { OLIVA_COMPOSE_ARGS=(); return 1; }
      ;;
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
# Each is a whole command, like OLIVA_COMPOSE. Dev without the layer is oliva_slot_files dev minus
# compose.app.yml, the base first (the project directory stays the root, M18).
oliva_compose_views() {
  local stack="${1:-}"; shift || true
  local tag f; local -a envf=() slots=()
  OLIVA_VIEW_OLIVA=(); OLIVA_VIEW_APP=(); OLIVA_VIEW_DEV=()
  oliva_compose_args "$stack" || return 1
  tag="$(oliva_stack_tag "$stack")"
  case "$stack" in
    dev)
      # From the marker, by the function that renders compose.state.yml (R2): never parsed from compose.yaml.
      local list; list="$(oliva_slot_files dev)" || return 1
      while IFS= read -r f; do
        [[ -z "$f" || "$f" == compose.base.yml || "$f" == compose.app.yml ]] && continue
        slots+=(-f "$f")
      done <<< "$list"
      (( ${#slots[@]} )) || { echo "!! compose: no slot files for the dev stack (above)" >&2; return 1; }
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
