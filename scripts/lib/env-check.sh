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
# The flattener and the service → slot map (phase D): the app's services, and every value of a service.
source "$(dirname "${BASH_SOURCE[0]}")/layer-guard.sh"
OLIVA_MANIFESTS=(scripts/oliva/env.manifest env.manifest)
OLIVA_PUBLIC_LIST="scripts/oliva/known-public-secrets.sha256"
# Where the JWT private key can be. Since 1.11.0: ./secrets/jwt in every environment, made
# by `./oliva env init`. backend/config/jwt is where dev kept it before; `env init` moves it.
OLIVA_JWT_KEYS=(secrets/jwt/private.pem backend/config/jwt/private.pem)

# oliva_kind_manifest → the variables file of the official kind that fills the backend slot; nothing when no kind
# does, or when it declares none.
oliva_kind_manifest() {
  local k; k="$(oliva_kind backend)" || return 1
  [[ -n "$k" ]] || return 0
  k="$(oliva_data_file "${OLIVA_KINDS_DIR#./}")/backend/$k/env.manifest"; k="${k#./}"
  [[ ! -f "$k" ]] || echo "$k"
}
# oliva_var_is_set_per_env <name> → 0 for a variable of the app's env.manifest or of its backend kind's: staging sets
# its own value (Oliva's other variables have a rule each).
oliva_var_is_set_per_env() {
  local k; k="$(oliva_kind_manifest)" || return 1
  local -a fs=(); [[ -f env.manifest ]] && fs+=(env.manifest); [[ -z "$k" ]] || fs+=("$k")
  (( ${#fs[@]} )) || return 1
  awk -v n="$1" '!/^[[:space:]]*#/ && $1 == n && $3 != "share" { f = 1 } END { exit !f }' "${fs[@]}"
}

# ── Manifests ────────────────────────────────────────────────────────────────────
# Prints NAME<TAB>SLOT<TAB>KIND<TAB>VALUE for every variable; 1 (with the errors on
# stderr) on a malformed line.
# OLIVA_MANIFEST_SKIP_SLOTS="backend …": rows of OLIVA'S manifest in those slots are left out (a
# replaced slot: the default's variables are not the replacement's). The app's own manifest is
# always read whole: its variables are its replacement's.
oliva_manifest_rows() {
  local f rc=0 skip kf
  local -a files=()
  for f in "${OLIVA_MANIFESTS[@]}"; do
    # An official backend's variables are read just before the app's, wherever the app's are.
    if [[ "$f" == env.manifest ]]; then kf="$(oliva_kind_manifest)" || return 1; [[ -z "$kf" ]] || files+=("$kf"); fi
    files+=("$f")
  done
  for f in "${files[@]}"; do
    [[ -f "$f" ]] || continue
    skip=" "; [[ "$f" == "${OLIVA_MANIFESTS[0]}" ]] && skip=" ${OLIVA_MANIFEST_SKIP_SLOTS:-} "
    awk -v f="$f" -v oliva="${OLIVA_MANIFESTS[0]}" -v skip="$skip" '
      /^[[:space:]]*(#|$)/ { next }
      { sub(/[[:space:]]+#.*$/, "") }
      NF < 4 { printf "ERROR: %s:%d: expected NAME SLOT KIND VALUE\n", f, NR > "/dev/stderr"; bad = 1; next }
      $3 == "share" && f == oliva { printf "ERROR: %s:%d: kind share is the app'"'"'s (its own env.manifest), never Oliva'"'"'s\n", f, NR > "/dev/stderr"; bad = 1; next }
      $3 == "share" && $1 !~ /^[A-Za-z_][A-Za-z0-9_]*$/ && ($1 !~ /^secrets\/[A-Za-z0-9._-]+(\/[A-Za-z0-9._-]+)*$/ || $1 ~ /(^|\/)\.\.?(\/|$)/) {
        printf "ERROR: %s:%d: a share row names a variable or a path under secrets/ (secrets/jwt), not \"%s\"\n", f, NR, $1 > "/dev/stderr"; bad = 1; next }
      $3 == "share" && $4 != "-" { printf "ERROR: %s:%d: a share row has no value rule: write - (it shares, it does not generate)\n", f, NR > "/dev/stderr"; bad = 1; next }
      $3 !~ /^(secret|stateful|derived|plain|share)$/ {
        printf "ERROR: %s:%d: unknown kind \"%s\" (secret, stateful, derived, plain, share)\n", f, NR, $3 > "/dev/stderr"; bad = 1; next }
      # The value rule (P2): a generator that is not gen:hexN with N >= 16 random bytes, or a same: that names
      # no variable, used to reach env.sh, which wrote an empty secret and said "generated".
      $4 ~ /^gen:/ && !($4 ~ /^gen:hex[0-9]+$/ && substr($4, 8) + 0 >= 16) {
        printf "ERROR: %s:%d: unknown or weak generator \"%s\": write gen:hexN, N random bytes, at least 16 (gen:hex32)\n", f, NR, $4 > "/dev/stderr"; bad = 1; next }
      $4 ~ /^same:/ && $4 !~ /^same:[A-Za-z_][A-Za-z0-9_]*$/ {
        printf "ERROR: %s:%d: \"%s\": same: names a variable (same:MERCURE_PUBLISHER_JWT_KEY)\n", f, NR, $4 > "/dev/stderr"; bad = 1; next }
      index(skip, " " $2 " ") { next }
      { print $1 "\t" $2 "\t" $3 "\t" $4 }
      END { exit bad }' "$f" || rc=1
  done
  return $rc
}

# The slots whose rows of OLIVA'S manifest are not this app's concern (scaffolding B3, N5): a backend that is not
# Oliva's default (its variables are the replacement's, from the app's env.manifest), and every absent slot, except
# realtime under Oliva's default backend: that backend signs Mercure tokens with MERCURE_JWT_SECRET whether a hub
# runs or not, and its entrypoint refuses a placeholder in production (measured in B3). Prints the list, one line.
oliva_manifest_skip_slots() {
  local line s rc bdef=0 out=()
  local states; states="$(oliva_states)" || return 1
  slot_is_oliva_default backend || bdef=$?
  (( bdef == 2 )) && return 1
  (( bdef == 1 )) && out+=(backend)
  while IFS= read -r line; do
    s="${line%%=*}"; [[ -n "$s" && "$s" != backend ]] || continue
    rc=0; slot_present "$s" || rc=$?
    (( rc == 2 )) && return 1
    (( rc == 1 )) || continue                          # present
    [[ "$s" == realtime ]] && (( bdef == 0 )) && continue
    out+=("$s")
  done <<< "$states"
  echo "${out[*]}"
}
# _ec_absent <slot> → 0 when the marker says absent. The reader's error is shown (its stderr), and counts as not absent.
_ec_absent() { local rc=0; slot_present "$1" || rc=$?; (( rc == 1 )); }
# The rows an absent slot's skip leaves out, for env check's one line per slot: NAME… (Oliva's manifest only).
oliva_manifest_skipped_names() {
  awk -v s="$1" '/^[[:space:]]*(#|$)/ { next } $2 == s { printf "%s%s", (n++ ? " " : ""), $1 }' "${OLIVA_MANIFESTS[0]}"
}

# ── What counts as "no secret at all" ────────────────────────────────────────────
oliva_is_public() {
  [[ -f "$OLIVA_PUBLIC_LIST" ]] || return 1
  local h; h="$(printf %s "$1" | sha256sum)"   # no `cut`: a caller's function of that name would run instead
  grep -q "^${h%% *} " "$OLIVA_PUBLIC_LIST"
}
oliva_is_placeholder() { [[ "$1" =~ ^(your_|generate_with_|changeme) || "$1" =~ _here$ || "$1" =~ ^\<.*\>$ ]]; }

# X40 (measured 2026-12-05): a secret shaped as a DSN (MAILER_DSN, TELEGRAM_DSN) has no value that
# satisfies both checks that touch a TRACKED file: a placeholder like "your_mailer_dsn_here" is not
# a valid DSN, and Symfony parses it when a production image warms its cache at build time, so the
# build breaks; a real DSN is a real secret, which a tracked file must never hold. Symfony's null
# transports (Mailer and Notifier both ship one) parse fine and carry no credential by construction,
# so `null://...` is accepted here as neutral — but ONLY for this one check (a tracked file's value):
# `oliva_is_placeholder` itself stays as it was, so a real `.env` secret deliberately set to
# `null://...` (a person opting a DSN out, e.g. no Telegram bot in dev) is never flagged as missing.
oliva_is_neutral_dsn() { [[ "$1" =~ ^null:// ]]; }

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
# The stage named frankenphp_upstream, exactly (same rule as backend_base_image in scripts/oliva/lib.sh; this
# file stays self-contained): a line that only mentions it is not the base image (P2).
_oliva_backend_base_image() {
  awk 'toupper($1) == "FROM" && toupper($(NF-1)) == "AS" && $NF == "frankenphp_upstream" {
         i = 2; while (i < NF && $i ~ /^--/) i++; print $i; exit }' backend/Dockerfile 2>/dev/null
}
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

# _ec_scalar <scalar as `config` prints it> → REPLY = its value: YAML's double quotes (\\ and \") and single
# quotes ('') undone, `$$` → `$`, as _ec_service_env reads environment values. Plain scalars stay as they are
# (`x\y` printed plain is x\y). Into REPLY, not stdout: it runs once per scalar of a service, with no subshell.
_ec_scalar() {
  local v="$1" q="'" bs='\' dq='"'
  if (( ${#v} >= 2 )) && [[ "${v:0:1}" == "$dq" && "${v: -1}" == "$dq" ]]; then
    v="${v:1:${#v}-2}"; v="${v//"$bs$bs"/$'\x01'}"; v="${v//"$bs$dq"/$dq}"; v="${v//$'\x01'/$bs}"
  elif (( ${#v} >= 2 )) && [[ "${v:0:1}" == "$q" && "${v: -1}" == "$q" ]]; then
    v="${v:1:${#v}-2}"; v="${v//"$q$q"/$q}"
  fi
  REPLY="${v//'$$'/'$'}"
}

# _ec_carries <value> <secret> → 0 when the value IS the secret, or contains it and the secret has 16+
# characters (decision S3 of phase D step 6: a hand-built URL with the password inside is equal to nothing;
# below 16 characters a substring match would hit ordinary words). Compared in memory, never printed.
_ec_carries() { [[ "$1" == "$2" ]] || { (( ${#2} >= 16 )) && [[ "$1" == *"$2"* ]]; }; }

# _ec_url_password <url> → the password of scheme://user:password@host, when it has one.
_ec_url_password() { [[ "$1" =~ ://[^:/@]*:([^@]*)@ ]] && printf '%s' "${BASH_REMATCH[1]}"; }

# _ec_layer_service_names <file> → the services a compose file declares (its text: the keys right under
# `services:`, whatever the indent). Tells compose.app.yml's services (every stack) from compose.override.yml's
# (dev only) in the dev stack's config, where both are merged.
_ec_layer_service_names() {
  [[ -f "$1" ]] || return 0
  awk '/^[^[:space:]#]/ { ins = ($0 ~ /^services:[[:space:]]*$/); ind = -1; next }
       !ins || /^[[:space:]]*(#|$)/ { next }
       { n = match($0, /[^ ]/) - 1; if (ind < 0) ind = n
         if (n == ind) { k = substr($0, n + 1); sub(/:.*/, "", k); gsub(/["'"'"']/, "", k); print k } }' "$1"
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

# ── Staging against production (phase D step 6: OD8-C, OD8-D/X36, C2–C6) ─────────────
# Called by env_check on the staging stack; reads env_check's locals (RES, AENV, APPSVC, STGV, rows, services,
# jdir, bslot, bphp, global_err, errors). Production's configuration is resolved to compare (no container is
# touched): on the shared stack, project NAME without "-staging". FAIL CLOSED: a production that does not
# resolve stops staging, since nothing below could be compared (until 1.14.0 deploy-staging.sh skipped the
# vhost check in that case).
#   C2  each secret staging runs on (Oliva's backend/realtime rows, the app's generated ones) set in
#       .env.staging and different from production's: else staging signs what production accepts (X36)
#   C6  every other variable of the app (its manifest, what compose.app.yml interpolates) set in .env.staging:
#       nothing of production's is inherited unseen (production's mail, payment, third-party keys)
#   C5  staging's DATABASE_URL not on production's database
#   C3/C4 every mount of /app/config/jwt on secrets/jwt-staging, and a key pair that is not production's
_ec_staging_checks() {
  local a p="" pproj="" pcfg name slot kind rule svc pv sv
  for a in "$@"; do [[ "$p" == -p ]] && pproj="$a"; p="$a"; done
  pproj="${pproj%-staging}"
  if ! pcfg="$(oliva_compose shared ${pproj:+-p "$pproj"} && "${OLIVA_COMPOSE[@]}" config 2>/dev/null)"; then
    global_err+=("staging: production's configuration (the shared stack${pproj:+ of project $pproj}) does not resolve, so staging cannot be compared with it (its secrets, its database, its vhost) → fix production's first: ./oliva env check, or a deploy's own message")
    errors=1; return 0
  fi
  local -A PRES=() PAENV=()
  while IFS=$'\t' read -r name pv; do [[ -n "$name" ]] && PRES[$name]="$pv"; done < <(_ec_service_env backend <<< "$pcfg")
  for svc in "${!APPSVC[@]}"; do
    while IFS=$'\t' read -r name pv; do [[ -n "$name" ]] && PAENV[$svc|$name]="$pv"; done < <(_ec_service_env "$svc" <<< "$pcfg")
  done

  local -A done_=()
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$kind" == share || -n "${done_[$name]:-}" ]] && continue
    done_[$name]=1
    svc="$(_ec_slot_service "$slot")"
    [[ "$services" == *" $svc "* ]] || continue
    local app=0; [[ -n "${APPSVC[$svc]:-}" ]] && app=1
    local in_app_manifest=0
    oliva_var_is_set_per_env "$name" && in_app_manifest=1
    if (( app )); then sv="${AENV[$svc|$name]:-}"; pv="${PAENV[$svc|$name]:-}"; else sv="${RES[$name]:-}"; pv="${PRES[$name]:-}"; fi
    case "$kind" in
      secret)
        # Oliva's (backend, realtime) and the app's generated ones: staging's own (C2). The app's secrets a
        # person provides: set in .env.staging, production's value allowed there on purpose (C6).
        if [[ "$rule" == "-" ]] && (( in_app_manifest )); then
          [[ -n "${STGV[$name]+x}" ]] || { global_err+=("staging: $name is not in .env.staging, so staging would use production's → set it there (production's value too, if staging should share it: then it is a decision, not an accident)"); errors=1; }
        elif [[ -z "${STGV[$name]+x}" ]]; then
          global_err+=("staging: $name is not in .env.staging, so staging runs on production's: a token or signature made by staging would be valid in production → ./oliva env init (it gives staging its own)")
          errors=1
        elif [[ -n "$sv" && "$sv" == "$pv" ]]; then
          global_err+=("staging: $name in .env.staging is production's value: a token or signature made by staging would be valid in production → ./oliva env init (it replaces it with staging's own)")
          errors=1
        fi ;;
      stateful|derived)
        # Oliva's database and broker rows: staging has its own through DATABASE_URL (C5) and RABBITMQ_DSN (the
        # vhost check). The app's: like any app variable (C6).
        if (( in_app_manifest )) && [[ -z "${STGV[$name]+x}" ]]; then
          global_err+=("staging: $name is not in .env.staging, so staging would use production's → set staging's own there"); errors=1
        fi ;;
      plain)
        if (( in_app_manifest )) && [[ -z "${STGV[$name]+x}" ]]; then
          global_err+=("staging: $name is not in .env.staging, so staging would use production's value unseen → set it there (production's value too, if that is right: then it is a decision)"); errors=1
        fi ;;
    esac
  done <<< "$rows"

  # C6: what compose.app.yml interpolates, beyond the manifest (Oliva's variables are Oliva's to check).
  local v ov
  ov=" $(_lg_oliva_vars | tr '\n' ' ') "
  while IFS= read -r v; do
    [[ -z "$v" || -n "${done_[$v]:-}" || "$ov" == *" $v "* ]] && continue
    case "$v" in COMPOSE_PROJECT_NAME|OLIVA_STACK) continue ;; esac
    done_[$v]=1
    [[ -n "${STGV[$v]+x}" ]] && continue
    global_err+=("staging: compose.app.yml interpolates \${$v}, which .env.staging does not set: staging would take production's value from .env → set it in .env.staging (production's value too, if that is right)")
    errors=1
  done < <(grep -vE '^[[:space:]]*#' compose.app.yml 2>/dev/null | grep -oE '\$\{[A-Za-z_][A-Za-z0-9_]*' | sed 's/^\${//' | sort -u)

  # C5: the database.
  local sdb pdb
  _ec_db_id() { [[ "$1" =~ ://([^@/]*@)?([^:/?]+)(:([0-9]+))?/([^?]*) ]] && printf '%s:%s/%s' "${BASH_REMATCH[2]}" "${BASH_REMATCH[4]:-5432}" "${BASH_REMATCH[5]}"; }
  sdb="$(_ec_db_id "${RES[DATABASE_URL]:-}")"; pdb="$(_ec_db_id "${PRES[DATABASE_URL]:-}")"
  if [[ "$services" == *" backend "* && -n "$sdb" && "$sdb" == "$pdb" ]]; then
    global_err+=("staging: DATABASE_URL points at production's database ($sdb): staging's seed replaces the data it finds → provision staging's own (~/infra/scripts/provision-postgres.sh <app>_staging_db <app>_staging_user) and set it in .env.staging")
    errors=1
  fi

  # C4: every service that mounts the key pair mounts staging's (a compose file could still put production's).
  local n s
  for n in "${!VT[@]}"; do
    [[ "${VT[$n]}" == /app/config/jwt ]] || continue
    s="${n%%|*}"
    [[ "${VS[$n]}" == "$PWD/secrets/jwt-staging" ]] && continue
    global_err+=("staging: $s mounts ${VS[$n]#"$PWD"/} on /app/config/jwt, not staging's own pair (secrets/jwt-staging): its tokens would be production's → remove the mount that replaces compose.staging.yml's (compose.app.yml?)")
    errors=1
  done
  # C3: staging's pair is not production's (public keys compared: they are not secret, and never printed).
  if [[ "$bphp" == yes && -f secrets/jwt-staging/public.pem && -f secrets/jwt/public.pem ]] \
     && cmp -s secrets/jwt-staging/public.pem secrets/jwt/public.pem; then
    global_err+=("staging: secrets/jwt-staging holds production's key pair (a copy of secrets/jwt): staging's tokens would be valid in production → delete secrets/jwt-staging and run ./oliva env init --staging (staging's users log in again)")
    errors=1
  fi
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
  # The staging stack interpolates from .env THEN .env.staging (compose-files.sh). Without the second file
  # Compose says only "file not found"; staging is set up on this host by one command (C1 of step 6).
  local _a _prev=""
  for _a in "$@"; do
    if [[ "$_prev" == --env-file && ! -f "$_a" ]]; then
      if [[ "$_a" == .env.staging ]]; then
        echo "!! env: there is no .env.staging here: staging is not set up on this checkout → ./oliva env init --staging (it creates it with staging's own secrets), then set DATABASE_URL in it" >&2
      else
        echo "!! env: $_a does not exist (this stack interpolates from it)" >&2
      fi
      return 1
    fi
    _prev="$_a"
  done
  # A custom backend (phase C): Oliva's `backend` rows (APP_SECRET, JWT_PASSPHRASE,
  # SYMFONY_TRUSTED_HOSTS) are the default backend's, not the replacement's. The app's own
  # env.manifest is read whole: its backend variables are its replacement's.
  bslot="$(oliva_state backend)" || { echo "!! env: fix .oliva-app first." >&2; return 1; }
  # Whether the backend is Oliva's PHP (its variables, JWT keys, Symfony's rules apply): a capability of
  # the state, read once (scaffolding A2), never a comparison with a state's name.
  local bphp=no; slot_is_oliva_default backend && bphp=yes
  local skipset; skipset="$(oliva_manifest_skip_slots)" || { echo "!! env: fix .oliva-app first." >&2; return 1; }
  rows="$(OLIVA_MANIFEST_SKIP_SLOTS="$skipset" oliva_manifest_rows)" || { echo "!! env: fix the manifest errors above and run again." >&2; return 1; }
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

  # Staging interpolates .env, then .env.staging (which also loads last as an env_file): what is "in the
  # file" for a message is in either, the later one winning. STGV holds .env.staging alone (C2, C6).
  local -A STGV=()
  if [[ "$stackenv" == staging && -f .env.staging ]]; then
    while IFS= read -r line; do
      [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
      name="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
      if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
      STGV[$name]="$val"; FILEV[$name]="$val"
    done < .env.staging
  fi

  # ── The app's services (phase D, OD10-5) ──
  # Every service of this stack that no slot of Oliva's owns (scripts/oliva/slot-services.txt, the map as
  # data). compose.app.yml's are held to every rule; in dev, a service only compose.override.yml declares is
  # dev-only, where an Oliva secret reaching it is announced, not refused (decision S4).
  if [[ ! -f scripts/oliva/slot-services.txt ]]; then
    echo "!! env: scripts/oliva/slot-services.txt is missing: it is Oliva's (it says which services are Oliva's). Restore it: git checkout -- scripts/oliva/slot-services.txt" >&2
    return 1
  fi
  local -A APPSVC=() STRICT=() AENV=()
  local layer_names; layer_names=" $(_ec_layer_service_names compose.app.yml | tr '\n' ' ')"
  for svc in $services; do
    oliva_service_slot "$svc" >/dev/null && continue
    APPSVC[$svc]=1
    if [[ "$stackenv" != dev || "$layer_names" == *" $svc "* ]]; then STRICT[$svc]=1; fi
    while IFS=$'\t' read -r name val; do [[ -n "$name" ]] && AENV[$svc|$name]="$val"; done < <(_ec_service_env "$svc" <<< "$cfg")
  done
  local flat; flat="$(_lg_flatten raw <<< "$cfg")"

  # Oliva's secrets, with the values this stack resolves (the backend's environment holds .env whole, and
  # .env.staging in staging). Only values that ARE secrets: missing, a placeholder or publicly known are not,
  # and a URL counts through its password. On a custom backend the default backend's rows are not Oliva's
  # concern (OLIVA_MANIFEST_SKIP_SLOTS, above).
  local -a SEC_N=() SEC_V=()
  local -A OLIVA_SECRET=()
  local orows
  local okf; okf="$(oliva_kind_manifest)"   # a kind's secrets are Oliva's backend's: they leak the same way
  orows="$(OLIVA_MANIFESTS=("${OLIVA_MANIFESTS[0]}" ${okf:+"$okf"}); export OLIVA_MANIFEST_SKIP_SLOTS="$skipset"; oliva_manifest_rows 2>/dev/null)"
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    case "$kind" in secret|stateful|derived) ;; *) continue ;; esac
    OLIVA_SECRET[$name]=1
    val="${RES[$name]:-}"
    if [[ "$kind" == derived ]]; then
      t="$(_ec_url_password "$val")" || continue
      oliva_unhealthy "$t" >/dev/null && continue
    else
      oliva_unhealthy "$val" >/dev/null && continue
    fi
    SEC_N+=("$name"); SEC_V+=("$val")
  done <<< "$orows"

  # `share` rows of the app's manifest: SERVICE receives NAME (one of Oliva's secrets, or a directory under
  # secrets/) on purpose. Announced on every run; a row naming something that is not Oliva's secret, or a
  # service of Oliva's, is an error. A row for a service not in this stack is silent (absent = silent).
  local -A SHARE=()
  local -a share_lines=()
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$kind" == share ]] || continue
    if [[ "$name" != secrets/* && -z "${OLIVA_SECRET[$name]:-}" ]]; then
      global_err+=("env.manifest: \"$name $slot share\" names $name, which is not one of Oliva's secrets ($(printf '%s ' "${!OLIVA_SECRET[@]}" | tr ' ' '\n' | sort | paste -sd, - | sed 's/,/, /g')): a share row is for those, or a directory under secrets/ → fix the row, or declare the app's own variable with its kind")
      errors=1; continue
    fi
    if oliva_service_slot "$slot" >/dev/null; then
      global_err+=("env.manifest: \"$name $slot share\" names $slot, one of Oliva's services: share lets a service of the app receive one of Oliva's secrets → name the app's service")
      errors=1; continue
    fi
    [[ -n "${APPSVC[$slot]:-}" ]] && SHARE[$slot]+=" $name"
  done <<< "$rows"
  for slot in backend realtime frontend; do
    up="${GW[GATEWAY_${slot^^}_UPSTREAM]:-}"
    if up="$(_ec_upstream_replaced "$slot" "$up")"; then REPLACED[$slot]="$up"; fi
  done

  # The hybrid (E-backend-slot QC1): the gateway sends the backend's traffic elsewhere, while
  # this stack still runs Oliva's own backend. It starts, and its one-shot `migrate` still applies
  # migrations to DATABASE_URL, which nothing announces. No profile can switch it off yet (that is
  # the `absent` state, later work), so a warning on every run, never an error.
  if [[ -n "${REPLACED[backend]:-}" && "$services" == *" backend "* && "$bphp" == yes ]]; then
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

    # Staging never inherits production's knobs (compose/gateway/staging.yml). Say what that means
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
  if [[ "$bphp" == no && "${RES[DATABASE_URL]:-}" =~ [?\&](serverVersion|charset)= ]]; then
    global_err+=("DATABASE_URL carries Doctrine's ?${BASH_REMATCH[1]}=… parameter, which libpq and most non-PHP drivers refuse (your migrate would fail) → drop everything after the database name (postgresql://user:pass@host:5432/db)")
    errors=1
  fi

  # _fix <name> <fix> → the fix to print. When the resolved value isn't the one in .env,
  # fixing .env can't help: something overrides it, and that is the trap this file exists for.
  # Compared with the value the row's own service resolves ($val, set by the loop below).
  local envfiles=.env; [[ "$stackenv" == staging ]] && envfiles=".env or .env.staging"
  # Where a fix goes: staging's values live in .env.staging (X36); a fix in .env would change production.
  local envfix=.env; [[ "$stackenv" == staging ]] && envfix=.env.staging
  _fix() {
    if [[ "${FILEV[$1]:-}" == "$val" ]]; then echo "$2"; return 0; fi
    echo "this value does not come from $envfiles: another env file (.env.backend?) or an \`environment:\` entry (compose.app.yml?) overrides it. Remove it there; secrets live in $envfiles only"
  }

  # _ec_row_val <service> <name>: NAME as that service resolves it (one of the app's, or the backend).
  _ec_row_val() { if [[ -n "${APPSVC[$1]:-}" ]]; then printf '%s' "${AENV[$1|$2]:-}"; else printf '%s' "${RES[$2]:-}"; fi; }

  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$kind" == share ]] && continue
    svc="$(_ec_slot_service "$slot")"
    # Absent: the slot's service isn't in this stack and nothing points elsewhere. Silent.
    if [[ "$services" != *" $svc "* && -z "${REPLACED[$slot]:-}" ]]; then continue; fi
    [[ -n "${SLOT_SEEN[$slot]:-}" ]] || { SLOT_SEEN[$slot]=1; slot_order+=("$slot"); }
    # A row of the app's manifest whose SLOT names one of the app's services is read on THAT service (M16:
    # read on the backend, a service running with a placeholder passed, and a backend without the value
    # failed a service that had it). Everything else, on the backend, which holds .env whole.
    if [[ -n "${APPSVC[$svc]:-}" ]]; then val="${AENV[$svc|$name]:-}"; else val="${RES[$name]:-}"; fi

    if [[ -n "${REPLACED[$slot]:-}" ]]; then
      # Replaced: only what Oliva still depends on, the connection value itself.
      if [[ "$kind" == derived ]] && { [[ -z "$val" ]] || [[ "$val" =~ (your_|PROVISIONED|\<[a-z_]+\>|changeme) ]]; }; then
        _err "$slot" "$name still has a placeholder in it → $(_fix "$name" "set the real connection value in $envfix")"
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
            _err "$slot" "$name $why → $(_fix "$name" "set its real value in $envfix (a person provides this one)")"
          else
            _err "$slot" "$name $why → $(_fix "$name" "./oliva env init")"
          fi
        fi
        if [[ "$rule" == same:* && -n "$val" && "$val" != "$(_ec_row_val "$svc" "${rule#same:}")" ]]; then
          _err "$slot" "$name differs from ${rule#same:}: they must be the same value → set both to the same in $envfix"
        fi ;;
      stateful)
        if why="$(oliva_unhealthy "$val" is)"; then
          _warn "$slot" "$name $why. It is bound to the $slot data volume: ./oliva env init says how to rotate it."
        fi ;;
      derived)
        t="$rule"
        while [[ "$t" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]]; do
          src="${BASH_REMATCH[1]}"; t="${BASH_REMATCH[2]}"
          if [[ -n "$(_ec_row_val "$svc" "$src")" && "$val" != *"$(_ec_row_val "$svc" "$src")"* ]]; then
            _err "$slot" "$name does not carry the value of $src: the service and the app would disagree → fix $name in $envfix (or delete the line and run ./oliva env init)"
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

  # ── Oliva's secrets reaching a service that does not own them, BY VALUE (OD10-5, S3, S4) ──
  # The check above goes by name, on three of Oliva's services. A value carries a secret under any name
  # (PDF_KEY: "${JWT_PASSPHRASE}"), and anywhere in the service: a command, a label, a healthcheck, a build
  # argument. So every scalar of the service's resolved block is compared with every secret, in memory.
  # Covered (not reported): what the service owns (the hub, its key) or what the app shares with it. A cover
  # covers EVERY secret its value equals or contains: MERCURE_JWT_SECRET is MERCURE_PUBLISHER_JWT_KEY by
  # design (same:), and DATABASE_URL holds POSTGRES_PASSWORD; sharing one gives the other, and is said.
  # _ec_svc_covers <service> <names…> → COVER (values) for _ec_leaks
  _ec_svc_covers() {
    local i n; COVER=()
    shift
    for n in "$@"; do
      for i in "${!SEC_N[@]}"; do [[ "${SEC_N[$i]}" == "$n" ]] && COVER+=("${SEC_V[$i]}"); done
    done
    # The loop's status is its last [[ ]]'s: 1 whenever the last secret is not a cover. Under a caller's set -e
    # that killed ./oliva env check with no output (step 9; tests/env-secrets.sh X).
    return 0
  }
  # _ec_leaks <service> <strict 0|1>: one line per scalar carrying an uncovered secret, naming them all.
  _ec_leaks() {
    local T="$1" strict="$2" path raw i c hit covered where msg
    local -a hits
    while IFS=$'\t' read -r path raw; do
      [[ "$path" == "services.$T."* ]] || continue
      _ec_scalar "$raw"
      hits=()
      for i in "${!SEC_N[@]}"; do
        _ec_carries "$REPLY" "${SEC_V[$i]}" || continue
        covered=0
        for c in "${COVER[@]}"; do _ec_carries "$c" "${SEC_V[$i]}" && { covered=1; break; }; done
        (( covered )) || hits+=("${SEC_N[$i]}")
      done
      (( ${#hits[@]} )) || continue
      where="${path#services."$T".}"
      if [[ -n "${APPSVC[$T]:-}" ]]; then
        # One share row per distinct value: secrets with the same value (same:) are covered by either row.
        local -a rows_s=(); local -A seenv=(); local same="" k
        for c in "${hits[@]}"; do
          for k in "${!SEC_N[@]}"; do [[ "${SEC_N[$k]}" == "$c" ]] && break; done
          if [[ -n "${seenv[${SEC_V[$k]}]+x}" ]]; then same+="${same:+, }$c = ${seenv[${SEC_V[$k]}]}"; continue; fi
          seenv[${SEC_V[$k]}]="$c"; rows_s+=("$c  $T  share  -")
        done
        msg="$T: $where carries $(IFS=,; echo "${hits[*]}" | sed 's/,/, /g') (Oliva's secret$( (( ${#hits[@]} > 1 )) && echo s)$([[ -n "$same" ]] && echo "; same value: $same")): whoever runs $T can do what it signs or opens → if $T needs it, declare it in env.manifest: $(printf '%s; ' "${rows_s[@]}" | sed 's/; $//'); otherwise take it out of the compose file"
        unset seenv
        if (( strict )); then global_err+=("$msg"); errors=1
        else global_warn+=("$msg (dev only: compose.override.yml, announced, not refused)"); fi
      else
        global_err+=("$T: $where carries $(IFS=,; echo "${hits[*]}" | sed 's/,/, /g'), one of Oliva's secrets, which $T has no use for → take it out (an \`environment:\` entry in compose.app.yml or compose.override.yml?)")
        errors=1
      fi
    done <<< "$flat"
  }
  local -a COVER=()
  local path raw msg
  for svc in "${!APPSVC[@]}"; do
    # shellcheck disable=SC2086  # SHARE holds names separated by spaces
    _ec_svc_covers "$svc" ${SHARE[$svc]:-}
    _ec_leaks "$svc" "${STRICT[$svc]:-0}"
  done
  for svc in frontend gateway realtime; do
    [[ "$services" == *" $svc "* ]] || continue
    if [[ "$svc" == realtime ]]; then _ec_svc_covers "$svc" MERCURE_PUBLISHER_JWT_KEY; else COVER=(); fi
    _ec_leaks "$svc" 0
  done

  # What each share row gives (announced on every run, like a replaced slot): the variable itself and every
  # other secret its value equals or contains. A row whose service does not receive it is dead: said.
  local sn i j got also
  for svc in $(printf '%s\n' "${!SHARE[@]}" | sort); do
    for sn in ${SHARE[$svc]}; do
      [[ "$sn" == secrets/* ]] && continue   # the binds, below
      got=0; also=""
      for i in "${!SEC_N[@]}"; do
        [[ "${SEC_N[$i]}" == "$sn" ]] || continue
        while IFS=$'\t' read -r path raw; do
          [[ "$path" == "services.$svc."* ]] || continue
          _ec_scalar "$raw"; _ec_carries "$REPLY" "${SEC_V[$i]}" && { got=1; break; }
        done <<< "$flat"
        for j in "${!SEC_N[@]}"; do
          (( i == j )) && continue
          if [[ "${SEC_V[$j]}" == "${SEC_V[$i]}" ]]; then also+="${also:+, }${SEC_N[$j]} (same value)"
          elif _ec_carries "${SEC_V[$i]}" "${SEC_V[$j]}"; then also+="${also:+, }${SEC_N[$j]} (inside it)"; fi
        done
      done
      if (( got )); then
        share_lines+=("$svc receives $sn (share, env.manifest)${also:+; that also gives it $also}")
      else
        global_warn+=("env.manifest shares $sn with $svc, but $svc does not receive it in this stack → remove the row if it is no longer needed")
      fi
    done
  done

  # A bind of ./secrets (or of anything holding it: the checkout itself holds .env too) into a service that
  # does not own it is the same leak, as a file. Declared with a share row naming the directory
  # (secrets/jwt  pdf  share  -); the public key alone, read-only, is announced, never refused.
  local -A VT=() VS=() VR=() VY=()
  local n src tgt
  while IFS=$'\t' read -r path raw; do
    [[ "$path" =~ ^services\.([^.]+)\.volumes\.\[([0-9]+)\]\.(type|source|target|read_only)$ ]] || continue
    _ec_scalar "$raw"
    case "${BASH_REMATCH[3]}" in
      type) VY[${BASH_REMATCH[1]}|${BASH_REMATCH[2]}]="$REPLY" ;; source) VS[${BASH_REMATCH[1]}|${BASH_REMATCH[2]}]="$REPLY" ;;
      target) VT[${BASH_REMATCH[1]}|${BASH_REMATCH[2]}]="$REPLY" ;; read_only) VR[${BASH_REMATCH[1]}|${BASH_REMATCH[2]}]="$REPLY" ;;
    esac
  done <<< "$flat"
  for n in "${!VS[@]}"; do
    svc="${n%%|*}"; src="${VS[$n]}"; tgt="${VT[$n]:-}"
    [[ "${VY[$n]:-}" == bind ]] || continue
    # Holds secrets/: the source is secrets/ itself, inside it, or a directory above it.
    [[ "$src" == "$PWD/secrets" || "$src" == "$PWD/secrets/"* || "$PWD/secrets" == "$src/"* || "$src" == / ]] || continue
    if [[ -n "${APPSVC[$svc]:-}" ]]; then
      local cov=0 sp
      for sp in ${SHARE[$svc]:-}; do
        [[ "$sp" == secrets/* ]] || continue
        [[ "$src" == "$PWD/$sp" || "$src" == "$PWD/$sp/"* ]] && cov=1
      done
      if (( cov )); then
        share_lines+=("$svc mounts ${src#"$PWD"/} on $tgt (share, env.manifest)")
      elif [[ "$src" == "$PWD"/secrets/*/public.pem && "${VR[$n]:-}" == true ]]; then
        share_lines+=("$svc mounts ${src#"$PWD"/} read-only on $tgt (a public key: announced, not refused)")
      else
        msg="$svc: mounts ${src#"$PWD"/} on $tgt, which holds Oliva's secrets$([[ "$PWD/secrets" == "$src/"* || "$src" == / ]] && echo " (secrets/ and .env are inside it)") → if $svc needs a key, mount only its directory and declare it in env.manifest (secrets/jwt  $svc  share  -), or only public.pem read-only; otherwise remove the mount"
        if [[ -n "${STRICT[$svc]:-}" ]]; then global_err+=("$msg"); errors=1
        else global_warn+=("$msg (dev only: compose.override.yml, announced, not refused)"); fi
      fi
    elif [[ "$svc" == frontend || "$svc" == gateway || "$svc" == realtime ]]; then
      global_err+=("$svc: mounts ${src#"$PWD"/} on $tgt, which holds Oliva's secrets, and $svc has no use for them → remove that mount (compose.app.yml or compose.override.yml?)")
      errors=1
    fi
  done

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
    if [[ "$bphp" == yes && "$services" == *" backend "* ]]; then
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
  if [[ "$bphp" == yes && -n "${RES[SYMFONY_TRUSTED_HEADERS]+x}" && -z "${RES[SYMFONY_TRUSTED_HEADERS]:-}" ]]; then
    global_err+=("SYMFONY_TRUSTED_HEADERS is set to an empty value: Symfony throws at boot → remove the line (unset = the default: for, port, proto)")
    errors=1
  fi

  # Trusted hosts (since 1.12.0, decision QB2 of E-backend-slot): empty means any Host header
  # is accepted, Symfony's default and Oliva's (it cannot know the app's domain). In
  # production absolute URLs (password-reset links, redirects) are built from that header, so
  # a forged Host ends up in them. A warning, never an error: setting it wrong answers 400 to
  # every request, and only the app knows its domain.
  if [[ "$bphp" == yes && "${RES[APP_ENV]:-}" == prod && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" \
        && -z "${RES[SYMFONY_TRUSTED_HOSTS]:-}" ]]; then
    global_warn+=("SYMFONY_TRUSTED_HOSTS is empty in production: any Host header is accepted, and absolute URLs are built from it → set it in .env to your domain as a regex that also accepts localhost, e.g. SYMFONY_TRUSTED_HOSTS='^(localhost|example\\.org)\$'")
  fi
  # When set, it must accept "localhost": the backend's healthcheck is `curl http://localhost/health`
  # (Host: localhost). Without it every healthcheck gets 400, the backend never becomes
  # healthy, and a deploy (`up --wait`) fails AFTER `down`. An error, so the deploys stop first.
  # Bash ERE, case-insensitive, per comma-separated pattern (Symfony anchors each as {…}i);
  # a pattern bash cannot parse (PCRE-only syntax) is reported, not guessed.
  if [[ "$bphp" == yes && -n "${RES[SYMFONY_TRUSTED_HOSTS]:-}" && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" ]]; then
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
        [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
        [[ "$kind" == secret || "$kind" == stateful ]] || continue
        val="$(sed -nE "s/^$name=//p" "$f" | tail -1)"
        if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
        [[ -z "$val" ]] && continue
        oliva_is_placeholder "$val" && continue
        oliva_is_public "$val" && continue
        oliva_is_neutral_dsn "$val" && continue
        global_err+=("$name has a real value in $f, which is tracked by git → move it to .env (gitignored), leave a placeholder there, and rotate it if it was ever pushed")
        errors=1
      done <<< "$rows"
    done < <(git ls-files 2>/dev/null | grep -E '(^|/)\.env[^/]*$')
  fi

  # Where this stack's backend reads the JWT key pair: the source of its mount on /app/config/jwt
  # (secrets/jwt; secrets/jwt-staging in staging since 1.14.0, X36). Read from the resolved config, never
  # assumed: a fixed path tested staging's passphrase against production's key. -e/-r on a name that is
  # not a path (no mount found) fall back to Oliva's default location.
  local -a jkeys=("${OLIVA_JWT_KEYS[0]}") ; local jdir="${OLIVA_JWT_KEYS[0]%/*}" jenv=.env
  for n in "${!VT[@]}"; do
    [[ "${n%%|*}" == backend && "${VT[$n]}" == /app/config/jwt && "${VY[$n]:-}" == bind ]] || continue
    jdir="${VS[$n]#"$PWD"/}"; jkeys=("$jdir/private.pem")
  done
  [[ "$stackenv" == staging ]] && jenv=".env.staging"
  local jk="${jkeys[0]}" jinit="./oliva env init"
  [[ "$jdir" == secrets/jwt-staging ]] && jinit="./oliva env init --staging"
  # The pre-1.11.0 dev location only matters for the default directory.
  [[ "$jdir" == "${OLIVA_JWT_KEYS[0]%/*}" ]] && jkeys+=("${OLIVA_JWT_KEYS[1]}")

  # The key pair must exist: since 1.11.0 nothing generates it at boot, and without it the
  # backend starts fine and every login fails. Only where the default backend runs.
  if [[ "$bphp" == yes && -n "${RES[JWT_PASSPHRASE]:-}" && "$services" == *" backend "* && -z "${REPLACED[backend]:-}" \
        && ! -e "$jk" ]]; then
    if [[ ${#jkeys[@]} -gt 1 && -e "${jkeys[1]}" ]]; then
      global_err+=("the JWT key pair is still in ${jkeys[1]%/*}, where the backend no longer reads it (since Oliva 1.11.0) → ./oliva env init (it moves it, same keys)")
    else
      global_err+=("there is no JWT key pair in $jdir: every login would fail → $jinit (it generates it)")
    fi
    errors=1
  fi

  # The key must be readable by the user the backend runs as. In dev that is the host user
  # (`user:` in the override), and a root-owned 0600 key, left by a production stack before
  # 1.11.0, cannot be read: the backend starts and every login fails. The passphrase check
  # below would still pass, since it reaches a root-owned key through a root container.
  if [[ "$bphp" == yes && -e "$jk" && ! -r "$jk" && "$services" == *" backend "* ]]; then
    if grep -qE '^    user: "?[1-9]' <<< "$(_ec_service_block backend <<< "$cfg")"; then
      global_err+=("$jk is not readable by you, and this stack's backend runs as you: every login would fail → $jinit (it gives the directory back to you)")
      errors=1
    else
      global_warn+=("$jk is owned by root → $jinit gives it back to you (the backend here runs as root and can read it)")
    fi
  fi
  # A pair left in the pre-1.11.0 dev location next to the real one is no longer read.
  if [[ ${#jkeys[@]} -gt 1 && -e "$jk" && -e "${jkeys[1]}" ]]; then
    global_warn+=("${jkeys[1]%/*} still holds a key pair the backend no longer reads (it reads $jdir) → delete it: rm -r ${jkeys[1]%/*}")
  fi

  # The JWT private key must open with the passphrase the backend will get (staging's own, in staging).
  if [[ "$bphp" == yes && -n "${RES[JWT_PASSPHRASE]:-}" ]]; then
    for f in "${jkeys[@]}"; do
      [[ -e "$f" ]] || continue
      if [[ ! -r "$f" ]] && ! docker version >/dev/null 2>&1; then
        global_warn+=("$f is owned by root and Docker isn't reachable: could not check that JWT_PASSPHRASE opens it")
      elif ! oliva_key_opens "$f" "${RES[JWT_PASSPHRASE]}"; then
        global_err+=("JWT_PASSPHRASE (in $jenv) does not open $f: every login would fail → $jinit (it re-encrypts the key, same key pair)")
        errors=1
      fi
    done
  fi

  [[ "$stackenv" == staging ]] && _ec_staging_checks "$@"

  # Every manifest variable needs its placeholder in .env.example (what `env init` copies).
  if [[ -f .env.example ]]; then
    while IFS=$'\t' read -r name slot kind rule; do
      [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
      [[ "$kind" == share ]] && continue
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
  if [[ "$bphp" == no && "$services" == *" backend "* && -z "${SLOT_SEEN[backend]:-}" ]]; then
    SLOT_SEEN[backend]=1; slot_order=(backend "${slot_order[@]}")
  fi

  # ── Output ──
  local printed=0 state
  for slot in "${slot_order[@]}"; do
    if [[ -n "${APPSVC[$slot]:-}" ]]; then
      # A row whose SLOT is one of the app's services (M16): read on that service.
      if [[ -n "${SLOT_ERR[$slot]:-}${SLOT_WARN[$slot]:-}" ]]; then state="the app's service"
      else [[ "$mode" == full ]] || continue; state="the app's service  ok"; fi
    elif [[ "$slot" == backend && "$bphp" == no ]]; then
      if slot_owned_by_app backend; then state="your own backend"; else state="an official backend of Oliva's"; fi
      state="$bslot ($state): Oliva's backend variables (APP_SECRET, JWT_PASSPHRASE, SYMFONY_TRUSTED_HOSTS) and JWT keys are the default backend's, not checked; $(if slot_owned_by_app backend; then echo "your backend's own come from env.manifest"; else echo "its own come from $(okf="$(oliva_kind_manifest)"; echo "${okf:-its kind, which declares none}"), yours from env.manifest"; fi)"
    elif _ec_absent "$slot"; then
      # Realtime under Oliva's default backend (B3): absent, its rows still read.
      state="absent, its keys still checked: Oliva's default backend signs Mercure tokens with MERCURE_JWT_SECRET"
      [[ -n "${SLOT_ERR[$slot]:-}${SLOT_WARN[$slot]:-}" || "$mode" == full ]] || continue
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
  # Absent slots (B3): said once, in the full report only (a deploy's quiet run has nothing to act on).
  if [[ "$mode" == full ]]; then
    local sk names
    for sk in $skipset; do
      _ec_absent "$sk" || continue
      names="$(oliva_manifest_skipped_names "$sk")"
      if [[ -n "$names" ]]; then state="absent: its variables are not read nor generated ($names)"
      else state="absent: nothing to check"; fi
      printf '   %-9s %s\n' "$sk" "$state"; printed=1
    done
  fi
  for line in "${share_lines[@]}"; do printf '   %-9s %s\n' share "$line"; printed=1; done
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
