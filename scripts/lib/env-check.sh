# shellcheck shell=bash
#
# The environment contract, checked on what Compose RESOLVES (not on what a file says).
# Sourced: `source "$(dirname "$0")/lib/env-check.sh"`.
#
# Why resolved: until 1.6.0 `.env.backend` (tracked, loaded after `.env`) overrode the
# secrets of `.env` with values that are public in git. `.env` looked right and every check
# that read it would have passed. Only `docker compose config` shows what a service gets.
#
#   env_check <full|quiet> COMPOSE...   → 0 = no errors, 1 = at least one error
#       full   one line per active slot (./oliva env check, doctor)
#       quiet  only problems and replaced slots (guards: verify, deploy)
#   guard_env COMPOSE...                → env_check quiet, for run_upgrade_guards
#
# Per slot (docs/roadmap.md): the default asks for nothing, a replaced slot is announced,
# an absent slot prints nothing. Errors: a secret that is missing, a placeholder or
# publicly known; a secret in a tracked file; a secret reaching a service that doesn't own
# it; a value that contradicts the ones it is derived from; a JWT key that the resolved
# passphrase doesn't open. With CI=true, a secret that a person provides (value `-` in the
# manifest) is not required: CI has no real value for it. Stateful secrets (bound to a data volume) only warn: rotating
# them isn't one command, and the service isn't reachable from outside the app's network.
#
# What each variable is comes from the manifests: scripts/oliva/env.manifest (Oliva's) and
# ./env.manifest (the app's). Needs bash, awk, sha256sum and docker compose: it runs on
# the host, where there is no jq.

source "$(dirname "${BASH_SOURCE[0]}")/backend-slot.sh"
OLIVA_MANIFESTS=(scripts/oliva/env.manifest env.manifest)
OLIVA_PUBLIC_LIST="scripts/oliva/known-public-secrets.sha256"
# Where the JWT private key can be. Since 1.11.0: ./secrets/jwt in every environment, made
# by `./oliva env init`. backend/config/jwt is where dev kept it before; `env init` moves it.
OLIVA_JWT_KEYS=(secrets/jwt/private.pem backend/config/jwt/private.pem)

# ── Manifests ────────────────────────────────────────────────────────────────────
# Prints NAME<TAB>SLOT<TAB>KIND<TAB>VALUE for every variable; 1 (with the errors on
# stderr) on a malformed line.
# OLIVA_MANIFEST_SKIP_SLOTS="backend …": rows of OLIVA'S manifest in those slots are left out (a
# replaced slot: the default's variables are not the replacement's). The app's own manifest is
# always read whole: its variables are its replacement's.
oliva_manifest_rows() {
  local f rc=0 skip
  for f in "${OLIVA_MANIFESTS[@]}"; do
    [[ -f "$f" ]] || continue
    skip=" "; [[ "$f" == "${OLIVA_MANIFESTS[0]}" ]] && skip=" ${OLIVA_MANIFEST_SKIP_SLOTS:-} "
    awk -v f="$f" -v skip="$skip" '
      /^[[:space:]]*(#|$)/ { next }
      { sub(/[[:space:]]+#.*$/, "") }
      NF < 4 { printf "ERROR: %s:%d: expected NAME SLOT KIND VALUE\n", f, NR > "/dev/stderr"; bad = 1; next }
      $3 !~ /^(secret|stateful|derived|plain)$/ {
        printf "ERROR: %s:%d: unknown kind \"%s\" (secret, stateful, derived, plain)\n", f, NR, $3 > "/dev/stderr"; bad = 1; next }
      index(skip, " " $2 " ") { next }
      { print $1 "\t" $2 "\t" $3 "\t" $4 }
      END { exit bad }' "$f" || rc=1
  done
  return $rc
}

# ── What counts as "no secret at all" ────────────────────────────────────────────
oliva_is_public() {
  [[ -f "$OLIVA_PUBLIC_LIST" ]] || return 1
  local h; h="$(printf %s "$1" | sha256sum)"   # no `cut`: a caller's function of that name would run instead
  grep -q "^${h%% *} " "$OLIVA_PUBLIC_LIST"
}
oliva_is_placeholder() { [[ "$1" =~ ^(your_|generate_with_|changeme) || "$1" =~ _here$ || "$1" =~ ^\<.*\>$ ]]; }

# oliva_unhealthy <value> <was|is> → prints why and returns 0 if it can't stand as a secret.
oliva_unhealthy() {
  local verb="${2:-is}"
  if [[ -z "$1" ]]; then echo "$verb missing"
  elif oliva_is_placeholder "$1"; then echo "$verb a placeholder"
  elif oliva_is_public "$1"; then echo "$verb a publicly known value"
  else return 1; fi
}

# ── JWT key ──────────────────────────────────────────────────────────────────────
# Runs a shell snippet in the key's directory: directly when the files are ours, in a
# container (as root) when the backend created them. Passphrases travel in the
# environment (OLIVA_PIN / OLIVA_POUT), never on a command line.
_oliva_backend_base_image() { awk '/^FROM / && /frankenphp_upstream/ {print $2; exit}' backend/Dockerfile 2>/dev/null; }
oliva_in_keydir() {
  local key="$1" script="$2" dir
  dir="$(dirname "$key")"
  export OLIVA_PIN OLIVA_POUT
  if [[ -r "$key" && -w "$key" && -w "$dir" ]]; then
    (cd "$dir" && sh -c "$script") </dev/null 2>/dev/null
  else
    docker run --rm -u 0 -e OLIVA_PIN -e OLIVA_POUT -v "$(realpath "$dir"):/k" -w /k \
      --entrypoint sh "$(_oliva_backend_base_image)" -c "$script" </dev/null 2>/dev/null
  fi
}
# shellcheck disable=SC2016  # the snippet is expanded by the inner shell
oliva_key_opens() { OLIVA_PIN="$2" oliva_in_keydir "$1" 'openssl rsa -in private.pem -passin env:OLIVA_PIN -noout'; }

# ── Resolved configuration ───────────────────────────────────────────────────────
# Reads `docker compose config` (YAML) on stdin.
_ec_services() { awk '/^[^ ]/ { top = $0 } top == "services:" && /^  [^ ]/ { s = $1; sub(/:$/, "", s); print s }'; }

# _ec_service_env <service> → NAME<TAB>VALUE of its resolved environment.
_ec_service_env() {
  awk -v s="  $1:" -v q="'" '
    /^[^ ]/ { top = $0; insvc = 0; inenv = 0; next }
    top != "services:" { next }
    /^  [^ ]/ { insvc = ($0 == s); inenv = 0; next }
    !insvc { next }
    /^    [^ ]/ { inenv = ($0 == "    environment:"); next }
    inenv && /^      [^ ]/ {
      line = substr($0, 7); i = index(line, ":")
      name = substr(line, 1, i - 1); val = substr(line, i + 1); sub(/^ /, "", val)
      if (val == "null") val = ""
      else if (val ~ /^".*"$/) { val = substr(val, 2, length(val) - 2); gsub(/\\"/, "\"", val); gsub(/\\\\/, "\\", val) }
      else if (substr(val, 1, 1) == q && substr(val, length(val)) == q) { val = substr(val, 2, length(val) - 2); gsub(q q, q, val) }
      gsub(/\$\$/, "$", val)
      print name "\t" val
    }'
}

# _ec_service_block <service> → the lines of that service in a `config` output.
_ec_service_block() {
  awk -v s="  $1:" '/^[^ ]/ { top = $0; ins = 0; next } top == "services:" && /^  [^ ]/ { ins = ($0 == s); next } ins'
}

# _ec_matches_localhost <ERE> → 0 matches "localhost", 1 does not, 2 the pattern does not parse.
_ec_matches_localhost() { [[ localhost =~ $1 ]]; }

# Host of a URL-shaped value: scheme://user:pass@HOST:port/…
_ec_url_host() { [[ "$1" =~ @([^@/:?]+)(:[0-9]+)?(/|\?|$) ]] && printf '%s' "${BASH_REMATCH[1]}"; }

# The compose service that fills each slot by default, and the service a value points at.
_ec_slot_service() {
  case "$1" in
    backend|realtime) echo backend ;; database) echo database ;; queue) echo rabbitmq ;;
    scheduler) echo scheduler ;; gateway) echo gateway ;; frontend) echo frontend ;; *) echo "$1" ;;
  esac
}

# ── The gateway's upstreams (X26, E-backend-slot step 10b) ───────────────────────
# _ec_upstreams <value> → one `host<TAB>port<TAB>scheme` per upstream of a GATEWAY_*_UPSTREAM value.
# Caddy takes `host`, `host:port`, `scheme://host[:port]`, `[v6]:port`, and several of them separated
# by spaces (load-balanced): measured with `caddy adapt`. Reading `${v%%:*}` took `https://x` for a
# host named "https". A missing port is Caddy's: 443 for https, 80 otherwise.
_ec_upstreams() {
  local tok scheme host port
  local -a toks=()
  read -ra toks <<< "$1"
  for tok in "${toks[@]}"; do
    scheme=""; [[ "$tok" == *://* ]] && { scheme="${tok%%://*}"; tok="${tok#*://}"; }
    tok="${tok%%/*}"
    if [[ "$tok" =~ ^\[([^]]+)\](:([0-9]+))?$ ]]; then host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[3]}"
    elif [[ "$tok" == *:* ]]; then host="${tok%:*}"; port="${tok##*:}"
    else host="$tok"; port=""; fi
    [[ -n "$port" ]] || { [[ "$scheme" == https ]] && port=443 || port=80; }
    printf '%s\t%s\t%s\n' "$host" "$port" "$scheme"
  done
}

# _ec_upstream_replaced <slot> <value> → prints the value's hosts and returns 0 when any of them is not
# Oliva's service for that slot (the slot is REPLACED). Realtime still accepts `backend`: 1.9.0's default.
_ec_upstream_replaced() {
  local d h hosts="" any=1
  case "$1" in backend) d=" backend " ;; realtime) d=" backend realtime " ;; *) d=" $1 " ;; esac
  while IFS=$'\t' read -r h _; do
    [[ -n "$h" ]] || continue
    hosts+="${hosts:+ }$h"
    [[ "$d" == *" $h "* ]] || any=0
  done < <(_ec_upstreams "$2")
  (( any == 0 )) && printf '%s' "$hosts"
  return $any
}

# The stack a `config` output describes, from its gateway image tag: dev, prod or staging.
_ec_stack_env() { _ec_service_block gateway | awk '!f && /^    image:/ { n = split($2, a, ":"); print a[n]; f = 1 }'; }

# What each slot's route is, for messages.
_ec_route() { case "$1" in backend) echo "/api and /health" ;; realtime) echo "/.well-known/mercure" ;; *) echo "/" ;; esac; }

# _ec_realtime_hub CONFIG → prints where realtime subscribers go when it is not Oliva's hub (the
# gateway's realtime upstream points elsewhere: an external hub, inferred like a backend outside the
# stack). Empty and 1 otherwise. For the realtime guards (lib/queue-guard.sh).
_ec_realtime_hub() {
  local name val up=""
  while IFS=$'\t' read -r name val; do
    [[ "$name" == GATEWAY_REALTIME_UPSTREAM ]] && up="$val"
  done < <(_ec_service_env gateway <<< "$1")
  [[ -n "$up" ]] && _ec_upstream_replaced realtime "$up"
}

# ── The check ────────────────────────────────────────────────────────────────────
env_check() {
  local mode="$1"; shift
  local cfg rows services name slot kind rule val why src t host svc line f up
  local -A RES=() FE=() GW=() RT=() FILEV=() SLOT_ERR=() SLOT_WARN=() SLOT_SEEN=()
  local -a slot_order=() global_err=() global_warn=()
  local errors=0 leaked="" bslot

  _err()  { SLOT_ERR[$1]+="$2"$'\n'; errors=1; }
  _warn() { SLOT_WARN[$1]+="$2"$'\n'; }

  if [[ ! -f .env ]]; then
    echo "!! env: there is no .env in $(basename "$PWD") → ./oliva env init" >&2
    return 1
  fi
  # A custom backend (phase C): Oliva's `backend` rows (APP_SECRET, JWT_PASSPHRASE,
  # SYMFONY_TRUSTED_HOSTS) are the default backend's, not the replacement's. The app's own
  # env.manifest is read whole: its backend variables are its replacement's.
  bslot="$(oliva_slot backend)" || { echo "!! env: fix .oliva-app first." >&2; return 1; }
  if [[ "$bslot" == custom ]]; then
    rows="$(OLIVA_MANIFEST_SKIP_SLOTS=backend oliva_manifest_rows)" || { echo "!! env: fix the manifest errors above and run again." >&2; return 1; }
  else
    rows="$(oliva_manifest_rows)" || { echo "!! env: fix the manifest errors above and run again." >&2; return 1; }
  fi
  # A configuration Compose cannot resolve is an ERROR, never "not checked": until 1.14.0 this returned 0
  # and every guard after it did the same, so a deploy reached its build with nothing checked (N1 of
  # E-backend-slot phase D: the previous deploy.sh crossing to a renamed layout). The first guard of
  # every deploy and of verify is this one: it stops there, naming Compose's own error.
  local cerr; cerr="$(mktemp)"
  if ! cfg="$("$@" config 2>"$cerr")"; then
    echo "!! env: Compose cannot resolve this stack's configuration, so nothing can be checked:" >&2
    grep -v '^[[:space:]]*$' "$cerr" | sed -n '1,3s/^/!!   /p' >&2
    # Compose's YAML errors name a line, not the file ("yaml: line 2: …"): find it by loading each file
    # of the list alone. A file alone may fail for other reasons (a network the base defines): only a
    # YAML error counts.
    # Captured, never piped into grep -q: under pipefail Compose's own non-zero exit would win (gotcha 39).
    local a prev="" bad="" one
    for a in "$@"; do
      if [[ "$prev" == -f && -f "$a" ]]; then
        # compose.yaml includes the others: test each file it lists, not the entry point.
        local -a cand=("$a")
        [[ "$a" == compose.yaml ]] && mapfile -t cand < <(sed -nE 's/^[[:space:]]+-[[:space:]]+(compose[A-Za-z0-9._/-]*\.ya?ml)[[:space:]]*$/\1/p' "$a")
        local c
        for c in "${cand[@]}"; do
          [[ -f "$c" ]] || continue
          one="$(docker compose --project-directory "$PWD" -f "$c" config --no-interpolate -q 2>&1 || true)"
          [[ "$one" == yaml:* || "$one" == *$'\n'yaml:* ]] && bad+=" $c"
        done
      fi
      prev="$a"
    done
    [[ -n "$bad" ]] && echo "!! The YAML that does not parse:$bad" >&2
    echo "!! Fix the file it names (a compose file, .env, .env.staging), then run this again." >&2
    rm -f "$cerr"; return 1
  fi
  rm -f "$cerr"
  services=" $(_ec_services <<< "$cfg" | tr '\n' ' ')"

  while IFS=$'\t' read -r name val; do [[ -n "$name" ]] && RES[$name]="$val"; done < <(_ec_service_env backend <<< "$cfg")
  while IFS=$'\t' read -r name val; do [[ -n "$name" ]] && FE[$name]="$val"; done < <(_ec_service_env frontend <<< "$cfg")
  while IFS=$'\t' read -r name val; do [[ -n "$name" ]] && GW[$name]="$val"; done < <(_ec_service_env gateway <<< "$cfg")
  while IFS=$'\t' read -r name val; do [[ -n "$name" ]] && RT[$name]="$val"; done < <(_ec_service_env realtime <<< "$cfg")
  while IFS= read -r line; do
    [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    name="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
    if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
    FILEV[$name]="$val"
  done < .env

  # Which slots are replaced: their URL points at something that isn't the default service.
  local -A REPLACED=()
  host="$(_ec_url_host "${RES[DATABASE_URL]:-}")"
  [[ -n "$host" && "$host" != database ]] && REPLACED[database]="$host"
  host="$(_ec_url_host "${RES[RABBITMQ_DSN]:-}")"
  [[ -n "$host" && "$host" != rabbitmq ]] && REPLACED[queue]="$host"
  # The gateway's "URL" per slot is GATEWAY_*_UPSTREAM resolved on the gateway
  # service itself (not on the backend). A value with a host that is not Oliva's
  # default for that slot = REPLACED (the probe of E-unbundle-roles phase 3).
  # Staging fills those three from STAGING_GATEWAY_* (never production's knobs): every message
  # names the variable this stack reads.
  local stackenv knob_prefix="" gw_edge=standalone
  stackenv="$(_ec_stack_env <<< "$cfg")"
  [[ "$stackenv" == staging ]] && knob_prefix=STAGING_
  grep -qE '^      proxy_net:' <<< "$(_ec_service_block gateway <<< "$cfg")" && gw_edge=shared
  for slot in backend realtime frontend; do
    up="${GW[GATEWAY_${slot^^}_UPSTREAM]:-}"
    if up="$(_ec_upstream_replaced "$slot" "$up")"; then REPLACED[$slot]="$up"; fi
  done

  # The hybrid (E-backend-slot QC1): the gateway sends the backend's traffic elsewhere, while
  # this stack still runs Oliva's own backend. It starts, and its one-shot `migrate` still applies
  # migrations to DATABASE_URL, which nothing announces. No profile can switch it off yet (that is
  # the `absent` state, later work), so a warning on every run, never an error.
  if [[ -n "${REPLACED[backend]:-}" && "$services" == *" backend "* && "$bslot" == default ]]; then
    global_warn+=("the gateway routes the backend to \"${REPLACED[backend]}\", but this stack still runs Oliva's default backend: it starts, and its migrate still applies migrations to DATABASE_URL → intended only during a move; otherwise set ${knob_prefix}GATEWAY_BACKEND_UPSTREAM back to backend:80 (or remove it)")
  fi

  # Where the gateway's routes go (X26, E-backend-slot step 10b). Since 1.13.0 a knob in .env reaches
  # the gateway, so one that sat ignored for years, or a typo, now routes traffic. And no deploy tests
  # a route through the gateway (`up --wait` waits for the backend's own healthcheck): a broken
  # upstream would surface as 502s after `down`. So an upstream that goes nowhere is an error (the
  # deploys stop first), and a knob that loses to something else is a warning.
  if [[ "$services" == *" gateway "* ]]; then
    local knob fval gval dflt where h p pv sv
    for slot in backend realtime frontend; do
      knob="${knob_prefix}GATEWAY_${slot^^}_UPSTREAM"
      gval="${GW[GATEWAY_${slot^^}_UPSTREAM]:-}"
      fval="${FILEV[$knob]:-}"
      # The .env line lost: a literal in a compose file of this stack, or the shell.
      if [[ -n "$fval" && "$fval" != "$gval" ]]; then
        if [[ -n "$gval" && "$(printenv "$knob" 2>/dev/null)" == "$gval" ]]; then
          global_warn+=("$knob=$fval in .env does not reach the gateway (it resolves \"$gval\"): your shell exports $knob, which wins over .env → unset it")
        else
          global_warn+=("$knob=$fval in .env does not reach the gateway (it resolves \"$gval\"): an \`environment:\` entry in a compose file sets it (compose/gateway/dev.yml, compose.app.yml or compose.override.yml?) → remove that entry, or the .env line")
        fi
      fi
      # Oliva's own default for this stack: nothing to judge (a missing service is other guards' call).
      case "$slot" in
        frontend) if [[ "$stackenv" == dev ]]; then dflt=frontend:3000; else dflt=frontend:80; fi ;;
        *) dflt="$slot:80" ;;
      esac
      [[ -z "$gval" || "$gval" == "$dflt" ]] && continue
      if [[ "$fval" == "$gval" ]]; then where="in .env"; else where="(set by a compose file)"; fi
      while IFS=$'\t' read -r h p _; do
        [[ -n "$h" ]] || continue
        if [[ "$services" == *" $h "* ]]; then
          # The one port Oliva knows changes per stack: Vite's :3000 is dev only.
          if [[ "$h" == frontend && "$stackenv" == dev && "$p" != 3000 ]]; then
            global_err+=("$knob $where sends / to frontend:$p, but in dev the frontend is Vite on :3000: every page would answer 502 → remove the line (the default is right)")
            errors=1
          elif [[ "$h" == frontend && "$stackenv" != dev && "$p" == 3000 ]]; then
            global_err+=("$knob $where sends / to frontend:3000, Vite's dev port, but this ${stackenv:-production} frontend listens on :80: every page would answer 502 → remove the line (the default is right)")
            errors=1
          fi
        elif [[ "$h" == *.* || "$h" == *:* ]]; then
          :   # an external host or an IP: announced as REPLACED; Oliva cannot reach it from here
        elif [[ "$gw_edge" == shared ]]; then
          global_warn+=("$knob $where sends $(_ec_route "$slot") to \"$h\", which is not a service of this stack: on shared infra it may be another project's alias on proxy_net, which cannot be checked before the stack is up → make sure that name exists there")
        else
          global_err+=("$knob $where sends $(_ec_route "$slot") to \"$h\", which goes nowhere: it is not a service of this stack, and a standalone gateway reaches only this stack's network (a typo, or a test left behind?) → fix it or remove it")
          errors=1
        fi
      done < <(_ec_upstreams "$gval")
    done

    # Staging never inherits production's knobs (compose.staging.yml). Say what that means
    # whenever production replaces a slot, and say it every run when staging shares production's
    # backend or hub on purpose: staging's traffic then reaches production's data or subscribers.
    if [[ "$stackenv" == staging ]]; then
      for slot in backend realtime frontend; do
        pv="${FILEV[GATEWAY_${slot^^}_UPSTREAM]:-}"; sv="${FILEV[STAGING_GATEWAY_${slot^^}_UPSTREAM]:-}"
        [[ -n "$pv" ]] || continue
        _ec_upstream_replaced "$slot" "$pv" >/dev/null || continue
        if [[ -z "$sv" ]]; then
          global_warn+=("production routes $(_ec_route "$slot") to \"$pv\" (GATEWAY_${slot^^}_UPSTREAM); staging never inherits it and uses Oliva's $slot → to mirror production on purpose, set STAGING_GATEWAY_${slot^^}_UPSTREAM in .env")
        elif [[ "$sv" == "$pv" && "$slot" != frontend ]]; then
          global_warn+=("staging shares production's $slot \"$pv\" (STAGING_GATEWAY_${slot^^}_UPSTREAM = GATEWAY_${slot^^}_UPSTREAM): staging's $(_ec_route "$slot") traffic reaches that service → right only if it is not production's own")
        fi
      done
    fi
  fi

  # A URL that points at Oliva's own service while that service isn't in this stack goes
  # nowhere (shared infra with the standalone DATABASE_URL still in .env). The backend
  # would only find out at boot, after the old stack is down.
  if [[ "$(_ec_url_host "${RES[DATABASE_URL]:-}")" == database && "$services" != *" database "* ]]; then
    global_err+=("DATABASE_URL points at the local \"database\" service, but this stack doesn't run it (shared infra?) → set DATABASE_URL in .env to the external database")
    errors=1
  fi

  # Doctrine's URL parameters under a custom backend (E5, 1.13.0): libpq and most non-PHP drivers
  # refuse `?serverVersion=…`/`charset=…`, so `migrate` fails, and in a deploy that is after
  # `down`. ~/infra's provision-postgres.sh still prints that form, so it is easy to paste.
  if [[ "$bslot" == custom && "${RES[DATABASE_URL]:-}" =~ [?\&](serverVersion|charset)= ]]; then
    global_err+=("DATABASE_URL carries Doctrine's ?${BASH_REMATCH[1]}=… parameter, which libpq and most non-PHP drivers refuse (your migrate would fail) → drop everything after the database name (postgresql://user:pass@host:5432/db)")
    errors=1
  fi

  # _fix <name> <fix> → the fix to print. When the resolved value isn't the one in .env,
  # fixing .env can't help: something overrides it, and that is the trap this file exists for.
  _fix() {
    if [[ "${FILEV[$1]:-}" == "${RES[$1]:-}" ]]; then echo "$2"; return 0; fi
    echo "this value does not come from .env: another env file (.env.backend?) or an \`environment:\` entry overrides it. Remove it there; secrets live in .env only"
  }

  while IFS=$'\t' read -r name slot kind rule; do
    svc="$(_ec_slot_service "$slot")"
    # Absent: the slot's service isn't in this stack and nothing points elsewhere. Silent.
    if [[ "$services" != *" $svc "* && -z "${REPLACED[$slot]:-}" ]]; then continue; fi
    [[ -n "${SLOT_SEEN[$slot]:-}" ]] || { SLOT_SEEN[$slot]=1; slot_order+=("$slot"); }
    val="${RES[$name]:-}"

    if [[ -n "${REPLACED[$slot]:-}" ]]; then
      # Replaced: only what Oliva still depends on, the connection value itself.
      if [[ "$kind" == derived ]] && { [[ -z "$val" ]] || [[ "$val" =~ (your_|PROVISIONED|\<[a-z_]+\>|changeme) ]]; }; then
        _err "$slot" "$name still has a placeholder in it → $(_fix "$name" "set the real connection value in .env")"
      fi
      continue
    fi

    case "$kind" in
      secret)
        if why="$(oliva_unhealthy "$val" is)"; then
          if [[ "$rule" == "-" && "${CI:-}" == true ]]; then
            # CI has no real value for a secret a person provides; everything else still applies.
            _warn "$slot" "$name $why (a person provides it; not required in CI)"
          elif [[ "$rule" == "-" ]]; then
            _err "$slot" "$name $why → $(_fix "$name" "set its real value in .env (a person provides this one)")"
          else
            _err "$slot" "$name $why → $(_fix "$name" "./oliva env init")"
          fi
        fi
        if [[ "$rule" == same:* && -n "$val" && "$val" != "${RES[${rule#same:}]:-}" ]]; then
          _err "$slot" "$name differs from ${rule#same:}: they must be the same value → set both to the same in .env"
        fi ;;
      stateful)
        if why="$(oliva_unhealthy "$val" is)"; then
          _warn "$slot" "$name $why. It is bound to the $slot data volume: ./oliva env init says how to rotate it."
        fi ;;
      derived)
        t="$rule"
        while [[ "$t" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]]; do
          src="${BASH_REMATCH[1]}"; t="${BASH_REMATCH[2]}"
          if [[ -n "${RES[$src]:-}" && "$val" != *"${RES[$src]}"* ]]; then
            _err "$slot" "$name does not carry the value of $src: the service and the app would disagree → fix $name in .env (or delete the line and run ./oliva env init)"
            break
          fi
        done ;;
    esac

    # A secret has one owner. The frontend serves files, the gateway only routes, and the
    # realtime hub owns only its Mercure key: none should receive another slot's secret.
    if [[ "$kind" != plain && "$slot" != frontend && "$slot" != gateway ]]; then
      [[ -n "${FE[$name]+x}" ]] && leaked+="frontend:$name "
      [[ -n "${GW[$name]+x}" ]] && leaked+="gateway:$name "
      [[ "$slot" != realtime && -n "${RT[$name]+x}" ]] && leaked+="realtime:$name "
    fi
  done <<< "$rows"

  # The backend/relay POST updates to MERCURE_URL. With a `realtime` hub in the stack, a
  # MERCURE_URL still pointing at the backend itself (the pre-1.10.0 default) makes the
  # backend publish to a path it no longer serves: updates go nowhere, silently. MERCURE_URL
  # has no credentials (scheme://host/path), so parse the host by expansion, not _ec_url_host.
  local murl="${RES[MERCURE_URL]:-}"
  murl="${murl#*://}"; murl="${murl%%/*}"; murl="${murl##*@}"; murl="${murl%%:*}"
  if [[ -n "${REPLACED[realtime]:-}" ]]; then
    # An external hub (step 10b): the gateway sends subscribers there, so the backend and the relay
    # must publish there too. Left at Oliva's hub (or the backend itself), every update goes to a
    # hub nobody listens to, with nothing failing. Only the default backend: a custom one names its
    # own publish URL.
    if [[ "$bslot" == default && "$services" == *" backend "* ]]; then
      case "$murl" in
        realtime|localhost|127.0.0.1|backend)
          global_err+=("the gateway sends /.well-known/mercure to \"${REPLACED[realtime]}\", but MERCURE_URL still points at \"$murl\": subscribers would listen to one hub while the backend publishes to another → set MERCURE_URL to that hub's publish URL in .env.backend$([[ "$stackenv" == staging ]] && echo " (or .env.staging, which loads last)")")
          errors=1 ;;
      esac
    fi
  elif [[ "$services" == *" realtime "* ]]; then
    case "$murl" in
      localhost|127.0.0.1|backend)
        global_err+=("MERCURE_URL resolves to \"$murl\", but the hub is the \"realtime\" service → set MERCURE_URL to http://realtime/.well-known/mercure in .env.backend")
        errors=1 ;;
    esac
  fi

  # SYMFONY_TRUSTED_PROXIES=PRIVATE_SUBNETS is baked into the backend image.
  # SYMFONY_TRUSTED_HEADERS is left unset on purpose (= `for, port, proto`); an
  # EMPTY value makes Symfony throw at boot with no useful message. Flag it.
  if [[ "$bslot" == default && -n "${RES[SYMFONY_TRUSTED_HEADERS]+x}" && -z "${RES[SYMFONY_TRUSTED_HEADERS]:-}" ]]; then
    global_err+=("SYMFONY_TRUSTED_HEADERS is set to an empty value: Symfony throws at boot → remove the line (unset = the default: for, port, proto)")
    errors=1
  fi

  # Trusted hosts (since 1.12.0, decision QB2 of E-backend-slot): empty means any Host header
  # is accepted, Symfony's default and Oliva's (it cannot know the app's domain). In
  # production absolute URLs (password-reset links, redirects) are built from that header, so
  # a forged Host ends up in them. A warning, never an error: setting it wrong answers 400 to
  # every request, and only the app knows its domain.
  if [[ "$bslot" == default && "${RES[APP_ENV]:-}" == prod && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" \
        && -z "${RES[SYMFONY_TRUSTED_HOSTS]:-}" ]]; then
    global_warn+=("SYMFONY_TRUSTED_HOSTS is empty in production: any Host header is accepted, and absolute URLs are built from it → set it in .env to your domain as a regex that also accepts localhost, e.g. SYMFONY_TRUSTED_HOSTS='^(localhost|example\\.org)\$'")
  fi
  # When set, it must accept "localhost": the backend's healthcheck is `curl http://localhost/health`
  # (Host: localhost). Without it every healthcheck gets 400, the backend never becomes
  # healthy, and a deploy (`up --wait`) fails AFTER `down`. An error, so the deploys stop first.
  # Bash ERE, case-insensitive, per comma-separated pattern (Symfony anchors each as {…}i);
  # a pattern bash cannot parse (PCRE-only syntax) is reported, not guessed.
  if [[ "$bslot" == default && -n "${RES[SYMFONY_TRUSTED_HOSTS]:-}" && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" ]]; then
    local th_ok=0 th_unparsed=0 th_pat th_rc
    local -a th_pats=()
    IFS=',' read -ra th_pats <<< "${RES[SYMFONY_TRUSTED_HOSTS]}"
    shopt -s nocasematch
    for th_pat in "${th_pats[@]}"; do
      th_pat="${th_pat## }"; th_pat="${th_pat%% }"
      # `|| th_rc=$?`, not a bare test: callers run under set -e. 2 = the pattern does not parse.
      th_rc=0; _ec_matches_localhost "$th_pat" || th_rc=$?
      if (( th_rc == 0 )); then th_ok=1; elif (( th_rc == 2 )); then th_unparsed=1; fi
    done
    shopt -u nocasematch
    if (( ! th_ok && th_unparsed )); then
      global_warn+=("SYMFONY_TRUSTED_HOSTS: could not check whether it accepts localhost (a pattern this check cannot parse). It must, or the backend's healthcheck fails: include localhost")
    elif (( ! th_ok )); then
      global_err+=("SYMFONY_TRUSTED_HOSTS does not accept \"localhost\": the backend's healthcheck (Host: localhost) would get 400, the backend would never be healthy and a deploy would fail after stopping the stack → add it, e.g. '^(localhost|example\\.org)\$'")
      errors=1
    fi
  fi

  # The gateway's proxy trust follows the topology (since 1.12.0, decision QB4): a standalone
  # production stack trusts no proxy (prod.yml: loopback only), shared infra trusts the
  # private ranges (its edge proxy). A standalone production gateway trusting more lets a
  # client from those ranges forge its IP, unless a real proxy is in front: say so, every run.
  if [[ "${RES[APP_ENV]:-}" == prod && "$services" == *" gateway "* ]] \
     && ! grep -qE '^      proxy_net:' <<< "$(_ec_service_block gateway <<< "$cfg")"; then
    case "${GW[GATEWAY_TRUSTED_PROXIES]:-}" in
      127.0.0.1/32|"127.0.0.1/32 ::1/128"|::1/128) ;;
      *) global_warn+=("the gateway of this standalone production stack trusts X-Forwarded-For from \"${GW[GATEWAY_TRUSTED_PROXIES]:-private_ranges}\": a client coming from there can forge its IP (login throttling). Right only if a real proxy sits in front of this host → otherwise remove GATEWAY_TRUSTED_PROXIES from .env") ;;
    esac
  fi

  if [[ -n "$leaked" ]]; then
    global_err+=("a service receives a secret it has no use for (${leaked% }) → the frontend's env_file is .env.frontend only and the gateway has none: take .env out of either")
    errors=1
  fi

  # Secrets in tracked files: public the moment they are pushed, and they override .env.
  if git rev-parse --git-dir >/dev/null 2>&1; then
    while IFS= read -r f; do
      [[ -f "$f" ]] || continue
      while IFS=$'\t' read -r name slot kind rule; do
        [[ "$kind" == secret || "$kind" == stateful ]] || continue
        val="$(sed -nE "s/^$name=//p" "$f" | tail -1)"
        if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
        [[ -z "$val" ]] && continue
        oliva_is_placeholder "$val" && continue
        oliva_is_public "$val" && continue
        global_err+=("$name has a real value in $f, which is tracked by git → move it to .env (gitignored), leave a placeholder there, and rotate it if it was ever pushed")
        errors=1
      done <<< "$rows"
    done < <(git ls-files 2>/dev/null | grep -E '(^|/)\.env[^/]*$')
  fi

  # The key pair must exist: since 1.11.0 nothing generates it at boot, and without it the
  # backend starts fine and every login fails. Only where the default backend runs.
  if [[ "$bslot" == default && -n "${RES[JWT_PASSPHRASE]:-}" && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" \
        && ! -e "${OLIVA_JWT_KEYS[0]}" ]]; then
    if [[ -e "${OLIVA_JWT_KEYS[1]}" ]]; then
      global_err+=("the JWT key pair is still in ${OLIVA_JWT_KEYS[1]%/*}, where the backend no longer reads it (since Oliva 1.11.0) → ./oliva env init (it moves it, same keys)")
    else
      global_err+=("there is no JWT key pair in ${OLIVA_JWT_KEYS[0]%/*}: every login would fail → ./oliva env init (it generates it)")
    fi
    errors=1
  fi

  # The key must be readable by the user the backend runs as. In dev that is the host user
  # (`user:` in the override), and a root-owned 0600 key, left by a production stack before
  # 1.11.0, cannot be read: the backend starts and every login fails. The passphrase check
  # below would still pass, since it reaches a root-owned key through a root container.
  if [[ "$bslot" == default && -e "${OLIVA_JWT_KEYS[0]}" && ! -r "${OLIVA_JWT_KEYS[0]}" && "$services" == *" backend "* ]]; then
    if grep -qE '^    user: "?[1-9]' <<< "$(_ec_service_block backend <<< "$cfg")"; then
      global_err+=("${OLIVA_JWT_KEYS[0]} is not readable by you, and this stack's backend runs as you: every login would fail → ./oliva env init (it gives the directory back to you)")
      errors=1
    else
      global_warn+=("${OLIVA_JWT_KEYS[0]} is owned by root → ./oliva env init gives it back to you (the backend here runs as root and can read it)")
    fi
  fi
  # A pair left in the pre-1.11.0 dev location next to the real one is no longer read.
  if [[ -e "${OLIVA_JWT_KEYS[0]}" && -e "${OLIVA_JWT_KEYS[1]}" ]]; then
    global_warn+=("${OLIVA_JWT_KEYS[1]%/*} still holds a key pair the backend no longer reads (it reads ${OLIVA_JWT_KEYS[0]%/*}) → delete it: rm -r ${OLIVA_JWT_KEYS[1]%/*}")
  fi

  # The JWT private key must open with the passphrase the backend will get.
  if [[ "$bslot" == default && -n "${RES[JWT_PASSPHRASE]:-}" ]]; then
    for f in "${OLIVA_JWT_KEYS[@]}"; do
      [[ -e "$f" ]] || continue
      if [[ ! -r "$f" ]] && ! docker version >/dev/null 2>&1; then
        global_warn+=("$f is owned by root and Docker isn't reachable: could not check that JWT_PASSPHRASE opens it")
      elif ! oliva_key_opens "$f" "${RES[JWT_PASSPHRASE]}"; then
        global_err+=("JWT_PASSPHRASE does not open $f: every login would fail → ./oliva env init (it re-encrypts the key, same key pair)")
        errors=1
      fi
    done
  fi

  # Every manifest variable needs its placeholder in .env.example (what `env init` copies).
  if [[ -f .env.example ]]; then
    while IFS=$'\t' read -r name slot kind rule; do
      grep -qE "^$name=" .env.example || global_warn+=("$name is in a manifest but not in .env.example → add it there with a placeholder")
    done <<< "$rows"
  fi

  # A replaced slot must surface even with no manifest variables of its own (frontend and
  # gateway have none): otherwise REPLACED is computed and never shown. Append any replaced
  # slot not already in the manifest-driven order.
  for slot in "${!REPLACED[@]}"; do
    [[ -n "${SLOT_SEEN[$slot]:-}" ]] || { SLOT_SEEN[$slot]=1; slot_order+=("$slot"); }
  done
  # A custom backend is announced even with no variables of its own: replaced must be loud.
  if [[ "$bslot" == custom && "$services" == *" backend "* && -z "${SLOT_SEEN[backend]:-}" ]]; then
    SLOT_SEEN[backend]=1; slot_order=(backend "${slot_order[@]}")
  fi

  # ── Output ──
  local printed=0 state
  for slot in "${slot_order[@]}"; do
    if [[ "$slot" == backend && "$bslot" == custom ]]; then
      state="custom (your own backend): Oliva's backend variables (APP_SECRET, JWT_PASSPHRASE, SYMFONY_TRUSTED_HOSTS) and JWT keys are the default backend's, not checked; your backend's own come from env.manifest"
    elif [[ -n "${REPLACED[$slot]:-}" ]]; then
      state="REPLACED (points at \"${REPLACED[$slot]}\", not Oliva's $(_ec_slot_service "$slot") service): its credentials and data are not checked by Oliva"
    elif [[ -n "${SLOT_ERR[$slot]:-}${SLOT_WARN[$slot]:-}" ]]; then state="default"
    else
      [[ "$mode" == full ]] || continue
      state="default  ok"
    fi
    printf '   %-9s %s\n' "$slot" "$state"; printed=1
    [[ -n "${SLOT_ERR[$slot]:-}" ]]  && printf '%s' "${SLOT_ERR[$slot]}"  | sed 's/^/      !! /' >&2
    [[ -n "${SLOT_WARN[$slot]:-}" ]] && printf '%s' "${SLOT_WARN[$slot]}" | sed 's/^/      !  /' >&2
  done
  for line in "${global_err[@]}";  do echo "   !! $line" >&2; printed=1; done
  for line in "${global_warn[@]}"; do echo "   !  $line" >&2; printed=1; done
  [[ "$printed" == 0 && "$mode" == full ]] && echo "   nothing to check: no slot is active."
  return $errors
}

# For run_upgrade_guards (lib/upgrade-guards.sh): warns, never aborts.
guard_env() {
  local out rc=0
  out="$(env_check quiet "$@" 2>&1)" || rc=1
  [[ -n "$out" ]] || return $rc
  {
    echo
    echo "!! ================================================================"
    echo "!! ENV: the resolved environment of this stack"
    echo "$out"
    echo "!! ================================================================"
    echo
  } >&2
  return $rc
}
