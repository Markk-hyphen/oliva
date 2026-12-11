#!/usr/bin/env bash
#
# The environment contract of this checkout (docs/roadmap/epics/E-config-contract.md).
#
#   scripts/oliva/env.sh init [--staging]  # create or repair .env: generate secrets, derive values
#   scripts/oliva/env.sh check [--prod|--staging]  # read-only: is what Compose resolves a sound environment?
#
# `check` looks at the stack `docker compose` resolves here (dev: base + override, or
# COMPOSE_FILE); --prod looks at the standalone production stack. Exits 1 on an error.
# The deploy scripts run the same check on their own stack (scripts/lib/env-check.sh).
#
# `init` replaces `cp .env.example .env`. It is safe to run again at any time:
#   - no .env        → created from .env.example, every secret generated, every derived
#                      value computed
#   - existing .env  → touches only what is missing, a placeholder or a publicly known
#                      value. A healthy value is never rewritten.
# It never prints a secret, and it keeps the previous file in .oliva/env.backup.
#
# Staging (since 1.14.0, X36): where .env.staging exists, `init` also gives staging secrets of its own
# there (APP_SECRET, JWT_PASSPHRASE, the Mercure keys, the app's generated ones) and its own JWT key pair
# in secrets/jwt-staging. A staging secret equal to production's is replaced. `init --staging` creates
# .env.staging from .env.staging.example first. Without .env.staging, staging is left alone, and said.
#
# What each variable is comes from the manifests: scripts/oliva/env.manifest (Oliva's)
# and ./env.manifest (the app's). Needs bash, awk, openssl and sha256sum; Docker only to
# reach a JWT key that the container created as root.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/slot-state.sh"   # the marker's one reader (scaffolding A1)
source "$(dirname "$0")/../lib/env-check.sh"
source "$(dirname "$0")/../lib/compose-files.sh"
require_repo_root

ENV_FILE=".env"
ENV_TEMPLATE=".env.example"
ENV_BACKUP=".oliva/env.backup"
# Tracked files that have carried secret values: their git history is where a passphrase
# that still encrypts an existing key can come from.
SECRET_HISTORY_FILES=(.env.backend .env.example backend/.env)

declare -A ENVV=()      # current values of the env file
declare -A OLDV=()      # the values it had before this run
declare -A CHANGED=()   # names this run sets
REPORT=()
WARNINGS=()

# ── Env file ─────────────────────────────────────────────────────────────────────
load_env() {
  local line name val
  ENVV=()
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]] || continue
    name="${BASH_REMATCH[1]}"; val="${BASH_REMATCH[2]}"
    if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
    ENVV[$name]="$val"
  done < "$1"
}

env_set() { ENVV[$1]="$2"; CHANGED[$1]=1; }

# Rewrites the env file with the changed values: in place where the variable exists,
# appended where it doesn't. Comments and order are kept.
write_env() {
  local kv tmp name
  kv="$(mktemp)"; tmp="$(mktemp)"
  for name in "${!CHANGED[@]}"; do printf '%s\t%s\n' "$name" "${ENVV[$name]}" >> "$kv"; done
  awk -F'\t' '
    FNR == NR { val[$1] = substr($0, length($1) + 2); pending[$1] = 1; next }
    { name = $0; sub(/=.*/, "", name) }
    $0 ~ /^[A-Za-z_][A-Za-z0-9_]*=/ && (name in val) { print name "=" val[name]; delete pending[name]; next }
    { print }
    END {
      n = 0; for (name in pending) n++
      if (n) { print ""; print "# Added by ./oliva env init"; for (name in pending) print name "=" val[name] }
    }' "$kv" "$ENV_FILE" > "$tmp"
  rm -f "$kv"
  mkdir -p .oliva
  if [[ -f "$ENV_FILE" && "${FRESH:-0}" != 1 ]]; then
    cp -p "$ENV_FILE" "$ENV_BACKUP"; chmod 600 "$ENV_BACKUP"
  fi
  cat "$tmp" > "$ENV_FILE"; rm -f "$tmp"
  chmod 600 "$ENV_FILE"
}

# ── Values ───────────────────────────────────────────────────────────────────────
unhealthy() { oliva_unhealthy "$1" was; }

# generate <rule> → a fresh value. Called inside $(…): a die here only ends that subshell, so every caller
# writes `v="$(generate …)" || exit 1` (P2: `env_set NAME "$(generate bad)"` wrote an empty secret and
# reported it "generated", rc 0). The manifest reader refuses a bad rule first (oliva_manifest_rows).
generate() {   # gen:hexN
  [[ "$1" =~ ^gen:hex([0-9]+)$ ]] || die "manifest: unknown generator '$1' (use gen:hexN)"
  openssl rand -hex "${BASH_REMATCH[1]}"
}

# expand <template> [array] → replaces ${VAR} with the values of ENVV (or of <array>).
expand() {
  local t="$1" out=""
  local -n _vals="${2:-ENVV}"
  while [[ "$t" =~ ^([^$]*)\$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]]; do
    out+="${BASH_REMATCH[1]}${_vals[${BASH_REMATCH[2]}]:-}"; t="${BASH_REMATCH[3]}"
  done
  printf '%s' "$out$t"
}

note() { REPORT+=("$(printf '   %-28s %s' "$1" "$2")"); }
warn_later() { WARNINGS+=("$1"); }

# ── JWT key pair ─────────────────────────────────────────────────────────────────
# The private key is encrypted with JWT_PASSPHRASE. Changing the variable without
# re-encrypting the key breaks every login with no error at boot. So whenever the
# passphrase in .env doesn't open an existing key, the key is re-encrypted with it: same
# key pair, nobody is logged out.
#
# shellcheck disable=SC2016  # the snippet is expanded by the inner shell
key_reencrypt() {
  OLIVA_PIN="$2" OLIVA_POUT="$3" oliva_in_keydir "$1" '
    openssl rsa -in private.pem -passin env:OLIVA_PIN -aes256 -passout env:OLIVA_POUT -out private.pem.oliva-new \
      && cat private.pem.oliva-new > private.pem; rc=$?; rm -f private.pem.oliva-new; exit $rc'
}

# Passphrases that may still encrypt a key: the value .env had, and every value the
# variable ever had in a tracked file (before 1.6.0 the committed one was the effective one).
passphrase_candidates() {
  [[ -n "${1:-}" ]] && printf '%s\n' "$1"
  # Staging's pair never had a passphrase in a tracked file (it exists since 1.14.0).
  [[ "$ENV_FILE" == .env ]] || return 0
  git log --all -p --format= -- "${SECRET_HISTORY_FILES[@]}" 2>/dev/null \
    | sed -nE 's/^[+-]JWT_PASSPHRASE=//p' | sed -E 's/^"(.*)"$/\1/' | awk 'NF && !seen[$0]++'
}

handle_jwt_passphrase() {
  local rule="$1" current="${ENVV[JWT_PASSPHRASE]:-}" desired why="" key cand old
  local -a keys=() plan=() blocked=()

  # `|| exit 1` on every generate: this function runs under `… || failed=1`, where set -e is off, so a
  # generator that dies would leave an EMPTY passphrase to re-encrypt the key with (P2, measured shape).
  if why="$(unhealthy "$current")"; then desired="$(generate "$rule")" || exit 1; else desired="$current"; fi
  # Staging: production's passphrase is not staging's (C7), whatever the file says.
  if [[ -n "${PRODV[JWT_PASSPHRASE]:-}" && "$current" == "${PRODV[JWT_PASSPHRASE]}" ]]; then
    desired="$(generate "$rule")" || exit 1; why="was production's"
  fi
  for key in "${JWT_KEYS[@]}"; do [[ -e "$key" ]] && keys+=("$key"); done

  for key in "${keys[@]}"; do
    oliva_key_opens "$key" "$desired" && continue
    old=""
    while IFS= read -r cand; do
      if oliva_key_opens "$key" "$cand"; then old="$cand"; break; fi
    done < <(passphrase_candidates "$current")
    if [[ -n "$old" ]]; then plan+=("$key"$'\t'"$old"); else blocked+=("$key"); fi
  done

  if (( ${#blocked[@]} )); then
    # Nothing known opens the key: changing the passphrase can't help and could hide the
    # one that does. Leave everything as it is and say what to do.
    warn_later "JWT_PASSPHRASE not changed: no known passphrase opens ${blocked[*]}.
!!   If the key is owned by root, Docker must be running for this command to reach it.
!!   Otherwise the key is unusable as it is. To start over (logs every user out):
!!     delete the key pair (private.pem and public.pem) and run $INIT_CMD again;
!!     it then generates a new pair."
    note JWT_PASSPHRASE "NOT changed (see below)"
    return 1
  fi

  for cand in "${plan[@]}"; do
    key="${cand%%$'\t'*}"; old="${cand#*$'\t'}"
    # shellcheck disable=SC2015  # either step failing must stop here
    key_reencrypt "$key" "$old" "$desired" && oliva_key_opens "$key" "$desired" \
      || die "could not re-encrypt $key. Nothing was written to $ENV_FILE."
    note "$key" "re-encrypted with the passphrase of $ENV_FILE (same key pair)"
  done
  if [[ "$desired" != "$current" ]]; then
    env_set JWT_PASSPHRASE "$desired"; note JWT_PASSPHRASE "generated ($why)"
  fi
  return 0
}

# ── JWT key pair: where it lives, and its birth ──────────────────────────────────
# Since 1.11.0 the pair lives in ./secrets/jwt in every environment (gitignored, mounted
# read-only into every PHP service) and is created HERE, not by the backend at boot. At boot
# it came out root-owned in production, only the server container had it, and an app whose
# backend never started had none.
JWT_DIR="secrets/jwt"
JWT_LEGACY_DIR="backend/config/jwt"   # where dev kept it before 1.11.0
JWT_KEYS=("${OLIVA_JWT_KEYS[@]}")     # where a private key can be (staging: its own directory only)
INIT_CMD="./oliva env init"
declare -A PRODV=()                   # staging pass: production's values (.env), never written

# A directory the backend container created as root (older production stacks, or a
# `docker compose up` that ran before this): give it back to the host user, through a
# container since the host user can't. Nothing else here needs root.
reclaim_dir() {
  local dir="$1"
  # Not writable, or a key in it the host user cannot read: the dev backend runs as that
  # user, so a root-owned 0600 key there means every login fails (measured on a checkout
  # that had run the production stack before 1.11.0).
  [[ -d "$dir" ]] || return 0
  if [[ -w "$dir" ]] && { [[ ! -e "$dir/private.pem" ]] || [[ -r "$dir/private.pem" && -w "$dir/private.pem" ]]; }; then
    return 0
  fi
  docker run --rm -u 0 -v "$(realpath "$dir"):/k" --entrypoint chown "$(_oliva_backend_base_image)" \
    -R "$(id -u):$(id -g)" /k </dev/null >/dev/null 2>&1 \
    || die "$dir is owned by root and Docker could not give it back. Fix by hand: sudo chown -R $(id -u):$(id -g) $dir"
  note "$dir" "was owned by root: given back to $(id -un)"
}

provision_jwt_keys() {
  local pass="${ENVV[JWT_PASSPHRASE]:-}"
  if [[ -e "$JWT_DIR/private.pem" ]]; then reclaim_dir "$JWT_DIR"; return 0; fi
  # A dev pair from before 1.11.0: move it, same keys, nobody is logged out.
  if [[ -n "$JWT_LEGACY_DIR" && -f "$JWT_LEGACY_DIR/private.pem" ]]; then
    reclaim_dir "$JWT_LEGACY_DIR"; mkdir -p "$JWT_DIR"; reclaim_dir "$JWT_DIR"
    mv "$JWT_LEGACY_DIR/private.pem" "$JWT_DIR/private.pem"
    [[ -f "$JWT_LEGACY_DIR/public.pem" ]] && mv "$JWT_LEGACY_DIR/public.pem" "$JWT_DIR/public.pem"
    note "$JWT_DIR" "key pair moved here from $JWT_LEGACY_DIR (same keys)"
    return 0
  fi
  oliva_unhealthy "$pass" is >/dev/null && return 0   # no usable passphrase: reported above
  mkdir -p "$JWT_DIR"; reclaim_dir "$JWT_DIR"
  ( umask 077
    OLIVA_PIN="$pass" openssl genrsa -aes256 -passout env:OLIVA_PIN -out "$JWT_DIR/private.pem" 2048 2>/dev/null
    OLIVA_PIN="$pass" openssl rsa -pubout -in "$JWT_DIR/private.pem" -passin env:OLIVA_PIN -out "$JWT_DIR/public.pem" 2>/dev/null
  ) || die "could not generate the JWT key pair in $JWT_DIR"
  chmod 600 "$JWT_DIR/private.pem"; chmod 644 "$JWT_DIR/public.pem"
  note "$JWT_DIR" "key pair generated (encrypted with $ENV_FILE's JWT_PASSPHRASE)"
}

# ── Data volumes ─────────────────────────────────────────────────────────────────
# A stateful secret is only "stored" once its service has started on a data volume.
# existing_volume <volume> → 0 and its full name if it exists, 1 if it doesn't, 2 if
# Docker can't be asked (then nothing can be assumed).
existing_volume() {
  local project="${COMPOSE_PROJECT_NAME:-${ENVV[COMPOSE_PROJECT_NAME]:-}}" all
  [[ -n "$project" ]] || project="$(basename "$PWD" | tr '[:upper:]' '[:lower:]' | tr -cd 'a-z0-9_-')"
  all="$(docker volume ls -q 2>/dev/null)" || return 2
  grep -qx "${project}_$1" <<< "$all" || return 1
  echo "${project}_$1"
}
volume_of() { case "$1" in database) echo db_data ;; queue) echo rabbitmq_data ;; esac; }

# ── init ─────────────────────────────────────────────────────────────────────────
cmd_init() {
  local rows name slot kind rule why vol volrc target computed failed=0 bslot val
  command -v openssl >/dev/null || die "openssl is required."
  command -v sha256sum >/dev/null || die "sha256sum is required."
  # A custom backend (phase C): the default backend's variables (APP_SECRET, JWT_PASSPHRASE,
  # SYMFONY_TRUSTED_HOSTS) and its JWT key pair are not the replacement's. Its own variables are
  # declared in the app's env.manifest, and those are generated as usual.
  bslot="$(oliva_state backend)" || die "fix .oliva-app first."
  OLIVA_MANIFEST_SKIP_SLOTS="$(oliva_manifest_skip_slots)" || die "fix .oliva-app first."; export OLIVA_MANIFEST_SKIP_SLOTS
  rows="$(oliva_manifest_rows)" || die "fix the manifest and run again."

  FRESH=0
  if [[ ! -f "$ENV_FILE" ]]; then
    [[ -f "$ENV_TEMPLATE" ]] || die "$ENV_TEMPLATE not found: nothing to start from."
    cp "$ENV_TEMPLATE" "$ENV_FILE"; chmod 600 "$ENV_FILE"; FRESH=1
    info "$ENV_FILE created from $ENV_TEMPLATE"
  fi
  load_env "$ENV_FILE"
  # shellcheck disable=SC2034  # OLDV is read through the nameref of expand()
  for name in "${!ENVV[@]}"; do OLDV[$name]="${ENVV[$name]}"; done

  # 1. Secrets and stateful secrets.
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    case "$kind" in
      secret)
        if [[ "$name" == JWT_PASSPHRASE ]]; then handle_jwt_passphrase "$rule" || failed=1; continue; fi
        why="$(unhealthy "${ENVV[$name]:-}")" || continue
        case "$rule" in
          gen:*)  val="$(generate "$rule")" || exit 1; env_set "$name" "$val"; note "$name" "generated ($why)" ;;
          same:*) : ;;   # second pass: its source may not be set yet
          *)      note "$name" "NEEDS A VALUE from you ($why): set it in $ENV_FILE" ;;
        esac ;;
      stateful)
        why="$(unhealthy "${ENVV[$name]:-}")" || continue
        volrc=0; vol="$(existing_volume "$(volume_of "$slot")")" || volrc=$?
        if [[ "$FRESH" == 1 || -z "${ENVV[$name]:-}" || "$volrc" == 1 ]]; then
          # Nothing has stored this value yet (or there is no value to keep).
          val="$(generate "$rule")" || exit 1; env_set "$name" "$val"; note "$name" "generated ($why)"
          [[ "$volrc" == 0 ]] && warn_later "$name was generated, but the volume $vol already exists:
!!   the $slot service keeps the password it was first started with, not this one.
!!   Either set $name to that password, or (disposable data only) remove the volume:
!!     docker compose down -v"
        else
          if [[ "$volrc" == 0 ]]; then vol="the volume $vol holds it"; else vol="Docker isn't reachable to see whether a data volume holds it"; fi
          note "$name" "NOT changed ($why; $vol)"
          warn_later "$name ${why/was/is} and was left alone: the $slot service stores it the
!!   first time it starts, so changing it here alone locks the app out of its own data.
!!   To rotate: change the password inside the service first, then set the same value
!!   here and in the variables derived from it. Disposable data: docker compose down -v
!!   and run ./oliva env init again."
        fi ;;
    esac
  done <<< "$rows"

  # 2. Values that must equal another.
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$rule" == same:* ]] || continue
    target="${rule#same:}"
    if [[ -n "${CHANGED[$target]:-}" ]] || unhealthy "${ENVV[$name]:-}" >/dev/null; then
      [[ "${ENVV[$name]:-}" == "${ENVV[$target]:-}" ]] && continue
      env_set "$name" "${ENVV[$target]:-}"; note "$name" "= $target"
    fi
  done <<< "$rows"

  # 3. Derived values: computed on a new file, when they are missing, or when one of their
  #    sources changed in this run AND the value really was derived from them. A value
  #    that doesn't match its sources is left alone: that is how a slot is pointed at
  #    something external (DATABASE_URL at a shared Postgres), and it isn't ours to rewrite.
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$kind" == derived ]] || continue
    local src touched=0 t="$rule"
    while [[ "$t" =~ \$\{([A-Za-z_][A-Za-z0-9_]*)\}(.*)$ ]]; do
      src="${BASH_REMATCH[1]}"; t="${BASH_REMATCH[2]}"
      [[ -n "${CHANGED[$src]:-}" ]] && touched=1
    done
    # A `?…` tail counts as derived too: every .env written before 1.12.0 has DATABASE_URL with
    # Doctrine's `?serverVersion=15&charset=utf8` (E8: the password rotated, the URL kept the old one).
    if [[ "$touched" == 1 && "${ENVV[$name]:-}" != "$(expand "$rule" OLDV)" \
          && "${ENVV[$name]%%\?*}" != "$(expand "$rule" OLDV)" ]]; then touched=0; fi
    if [[ "$FRESH" == 1 || "$touched" == 1 || -z "${ENVV[$name]:-}" ]]; then
      computed="$(expand "$rule")"
      [[ "${ENVV[$name]:-}" == "$computed" ]] && continue
      env_set "$name" "$computed"; note "$name" "derived"
    fi
  done <<< "$rows"

  if (( ${#CHANGED[@]} )); then write_env; fi

  # 4. The JWT key pair, once the passphrase is final (it encrypts the private key). A custom
  #    backend gets the directory only, empty: the prod and staging overlays mount it read-only
  #    into every backend-image service, and a missing source makes `up` fail (E-backend-slot PF2).
  local bpres=0; slot_present backend || bpres=$?
  (( bpres == 2 )) && die "fix .oliva-app first."
  if (( bpres == 1 )); then
    :   # no backend: nothing mounts a key pair (B3, R15)
  elif ! slot_is_oliva_default backend; then
    if [[ ! -d "$JWT_DIR" ]]; then mkdir -p "$JWT_DIR"; note "$JWT_DIR" "created empty (backend=$bslot: the default's JWT keys are not yours; the overlays mount this directory)"; fi
  else
    (( failed )) || provision_jwt_keys
  fi

  if (( ${#REPORT[@]} )); then
    printf '%s\n' "${REPORT[@]}"
  else
    echo "   nothing to do: every secret in $ENV_FILE has a value of its own."
  fi
  if (( ${#WARNINGS[@]} )); then
    echo
    printf '!! %s\n' "${WARNINGS[@]}" >&2
    echo
  fi
  if [[ "$FRESH" == 1 ]]; then
    info "$ENV_FILE is ready. Next: docker compose up"
  elif (( ${#CHANGED[@]} )); then
    info "previous $ENV_FILE kept in .oliva/env.backup"
    info "$ENV_FILE updated. Containers read it when they are created: recreate them"
    info "(docker compose up -d --force-recreate) for the new values to take effect."
  fi
  return $failed
}

# ── init: staging's own secrets (since 1.14.0, X36 of the friction log) ──────────────
# Until 1.14.0 staging ran on production's APP_SECRET, JWT_PASSPHRASE, Mercure keys and key pair: a token
# staging signed (seeded users, testers) was valid in production. Staging is set up where .env.staging
# exists (decision S1 of phase D step 6); this pass never runs silently: it says what it did, or why not.
# Checks around it (C7, C8): a staging secret equal to production's counts as unhealthy and is replaced;
# a healthy value of staging's own is never rewritten; .env.staging and secrets/jwt-staging must be ignored
# by git and never tracked; a secrets/jwt-staging that is a copy of production's pair stops it.
_in_app_manifest() { awk -v n="$1" '!/^[[:space:]]*#/ && $1 == n && $3 != "share" { f = 1 } END { exit !f }' env.manifest 2>/dev/null; }

cmd_init_staging() {
  local create="${1:-0}" rows name slot kind rule why failed=0 bslot f val
  if [[ ! -f .env.staging ]]; then
    if [[ "$create" != 1 ]]; then
      echo "   staging: not set up here (.env.staging absent): left alone. To set it up: ./oliva env init --staging"
      return 0
    fi
  fi
  # C8: never committed. Checked before anything is written.
  if git rev-parse --git-dir >/dev/null 2>&1; then
    for f in .env.staging secrets/jwt-staging/private.pem; do
      if git ls-files --error-unmatch "$f" >/dev/null 2>&1; then
        die "$f is tracked by git: staging's secrets would be public from the next push. git rm --cached $f, rotate what it held, then run this again."
      fi
      git check-ignore -q "$f" || die "$f is not ignored by git: staging's secrets would be committed. Add it to .gitignore (Oliva's ignores .env.staging and secrets/), then run this again."
    done
  fi
  # A copy of production's pair is not staging's own: re-encrypting it would hide that (C3).
  if [[ -f secrets/jwt-staging/public.pem && -f secrets/jwt/public.pem ]] && cmp -s secrets/jwt-staging/public.pem secrets/jwt/public.pem; then
    die "secrets/jwt-staging holds production's key pair (a copy of secrets/jwt): staging's tokens would be valid in production. Delete it (rm -r secrets/jwt-staging; staging's users log in again) and run this again. Nothing was written."
  fi

  bslot="$(oliva_state backend)" || die "fix .oliva-app first."
  OLIVA_MANIFEST_SKIP_SLOTS="$(oliva_manifest_skip_slots)" || die "fix .oliva-app first."; export OLIVA_MANIFEST_SKIP_SLOTS
  rows="$(oliva_manifest_rows)" || die "fix the manifest and run again."

  # Production's values, to compare (never written). Then the same machinery on staging's files.
  load_env .env
  PRODV=(); for name in "${!ENVV[@]}"; do PRODV[$name]="${ENVV[$name]}"; done
  ENV_FILE=".env.staging"; ENV_TEMPLATE=".env.staging.example"; ENV_BACKUP=".oliva/env.staging.backup"
  JWT_DIR="secrets/jwt-staging"; JWT_LEGACY_DIR=""; JWT_KEYS=("secrets/jwt-staging/private.pem")
  INIT_CMD="./oliva env init --staging"
  REPORT=(); WARNINGS=(); CHANGED=(); FRESH=0
  if [[ ! -f "$ENV_FILE" ]]; then
    [[ -f "$ENV_TEMPLATE" ]] || die "$ENV_TEMPLATE not found: nothing to start staging from."
    cp "$ENV_TEMPLATE" "$ENV_FILE"; chmod 600 "$ENV_FILE"; FRESH=1
    info "$ENV_FILE created from $ENV_TEMPLATE"
  fi
  [[ -n "$(find "$ENV_FILE" -perm 600 2>/dev/null)" ]] || { chmod 600 "$ENV_FILE"; note "$ENV_FILE" "mode set to 600 (it holds secrets)"; }
  load_env "$ENV_FILE"

  # 1. Staging's own secrets: Oliva's (the backend's and the hub's) and the app's generated ones (S2).
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    case "$kind" in
      secret)
        if [[ "$rule" == "-" ]]; then
          _in_app_manifest "$name" && [[ -z "${ENVV[$name]+x}" ]] \
            && note "$name" "NEEDS A VALUE in $ENV_FILE (a person provides it; production's too, if staging should share it)"
          continue
        fi
        if [[ "$name" == JWT_PASSPHRASE ]]; then handle_jwt_passphrase "$rule" || failed=1; continue; fi
        [[ "$rule" == same:* ]] && continue
        if why="$(unhealthy "${ENVV[$name]:-}")"; then :
        elif [[ "${ENVV[$name]}" == "${PRODV[$name]:-}" ]]; then why="was production's"
        else continue; fi
        val="$(generate "$rule")" || exit 1; env_set "$name" "$val"; note "$name" "generated for staging ($why)" ;;
      plain|derived|stateful)
        # The app's other variables: staging sets its own (OD8-C); never copied from production.
        if _in_app_manifest "$name" && [[ -z "${ENVV[$name]+x}" ]]; then
          note "$name" "NEEDS A VALUE in $ENV_FILE (staging inherits nothing of production's unseen)"
        fi ;;
    esac
  done <<< "$rows"
  # 2. Values that must equal another (MERCURE_JWT_SECRET = MERCURE_PUBLISHER_JWT_KEY), staging's own.
  local target
  while IFS=$'\t' read -r name slot kind rule; do
    [[ -n "$name" ]] || continue   # no row at all reads as one empty line (B3: every slot skipped)
    [[ "$kind" == secret && "$rule" == same:* ]] || continue
    target="${rule#same:}"
    [[ "${ENVV[$name]:-}" == "${ENVV[$target]:-}" ]] && continue
    env_set "$name" "${ENVV[$target]:-}"; note "$name" "= $target"
  done <<< "$rows"
  # 3. The database: a person provisions it (provision-postgres.sh); a placeholder is said, never guessed.
  if [[ -z "${ENVV[DATABASE_URL]:-}" || "${ENVV[DATABASE_URL]}" =~ (\<[a-z_]+\>|your_|changeme) ]]; then
    note DATABASE_URL "NEEDS staging's own database in $ENV_FILE (~/infra/scripts/provision-postgres.sh <app>_staging_db <app>_staging_user)"
  fi

  if (( ${#CHANGED[@]} )); then write_env; fi

  # 4. Staging's key pair, once its passphrase is final.
  local bpres=0; slot_present backend || bpres=$?
  (( bpres == 2 )) && die "fix .oliva-app first."
  if (( bpres == 1 )); then
    :   # no backend: nothing mounts a key pair (B3, R15)
  elif ! slot_is_oliva_default backend; then
    if [[ ! -d "$JWT_DIR" ]]; then mkdir -p "$JWT_DIR"; note "$JWT_DIR" "created empty (backend=$bslot: compose/backend/staging.yml mounts this directory)"; fi
  else
    (( failed )) || provision_jwt_keys
  fi

  echo "   staging ($ENV_FILE, $JWT_DIR):"
  if (( ${#REPORT[@]} )); then printf '%s\n' "${REPORT[@]}"
  else echo "   nothing to do: staging has secrets and a key pair of its own."; fi
  if (( ${#WARNINGS[@]} )); then echo; printf '!! %s\n' "${WARNINGS[@]}" >&2; echo; fi
  if (( ${#CHANGED[@]} )) && (( ! FRESH )); then
    info "previous $ENV_FILE kept in $ENV_BACKUP. A running staging stack reads it when recreated: SKIP_PULL=1 ./scripts/deploy-staging.sh"
  fi
  return $failed
}

# ── check ────────────────────────────────────────────────────────────────────────
cmd_check() {
  local stack=dev
  local -a proj=()
  case "${1:-}" in
    --prod) stack=prod ;;
    # Staging is its own project (<app>-staging, as deploy-staging.sh runs it): its production is <app>.
    --staging) stack=staging; proj=(-p "$(basename "$PWD")-staging") ;;
    "") ;;
    *) die "usage: scripts/oliva/env.sh check [--prod|--staging]" ;;
  esac
  # The stack's command from the one helper (scripts/lib/compose-files.sh).
  oliva_compose "$stack" "${proj[@]}" || die "cannot build the $stack stack's command"
  # Called the way the deploys (if !), verify (|| rc=1) and the suites call it: out of set -e's reach. As a
  # plain command a function returning 1 halfway killed this script printing nothing (1.14.0, step 9).
  env_check full "${OLIVA_COMPOSE[@]}" || exit 1
}

case "${1:-}" in
  init)
    case "${2:-}" in
      --staging) staging_create=1 ;;
      "") staging_create=0 ;;
      *) die "usage: scripts/oliva/env.sh init [--staging]" ;;
    esac
    rc=0
    cmd_init || rc=$?
    cmd_init_staging "$staging_create" || rc=1
    exit $rc ;;
  check) shift; cmd_check "$@" ;;
  *) sed -n '3,20p' "$0"; exit 1 ;;
esac
