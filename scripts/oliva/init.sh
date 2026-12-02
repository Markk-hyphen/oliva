#!/usr/bin/env bash
#
# The birth of an app. Run once, in a fresh clone of Oliva's `release` branch:
#
#   git clone -b release https://github.com/Markk-hyphen/oliva.git my-app
#   cd my-app
#   ./oliva init "My App" [--origin <url>] [--demo] [--backend=default|custom]
#
# It gives the app its identity and nothing else: remotes, its own README.md,
# AGENTS.md, agent-commits.md and docs/concepts.md (from scripts/oliva/templates/),
# the live demo out (kept with --demo), the tracked marker .oliva-app, a .env,
# and a first commit. It asks for one thing, the name.
#
#   --backend=custom   the app brings its own backend (docs/oliva/backend-contract.md). The
#                      default backend (Symfony on FrankenPHP) is left out: backend/ starts with a
#                      one-stage Dockerfile to fill and the contract card, backend/CONTRACT.md.
#                      backend/ is the app's from then on; no sync writes there. Not with --demo
#                      (the demo publishes from the default backend). --backend=default is a no-op.
#
#   ./oliva init --adopt ["Name"] [--backend=custom]
#
# The same step for an app that already exists (born before 1.7.0). It never
# overwrites or deletes anything of the app's: it creates what is missing, sets
# aside an AGENTS.md / README.md that is still Oliva's, and leaves the demo alone.
#
# With --backend=custom it only DECLARES a backend the app already replaced by hand: the marker
# line and the card if missing, nothing deleted. It refuses when backend/ is still Oliva's default:
# turning an app with data into another backend is not a declaration (the schema and the data
# belong to the backend: E-backend-slot Q1); that path is a new app born with --backend=custom.
#
# Why: until 1.7.0 an app was born as a clone of Oliva, with Oliva's name, log,
# roadmap and demo, and paid for it in conflicts on every sync
# (docs/friction-log.md S3, T2, T3, S1).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/backend-slot.sh"
require_repo_root

TPL="scripts/oliva/templates"
GUIDE_IMPORT="@docs/oliva/agent-guide.md"
name="" origin="" demo=0 adopt=0 backend=default
while (( $# )); do
  case "$1" in
    --backend=*) backend="${1#--backend=}"; shift ;;
    --backend)   backend="${2:-}"; shift 2 ;;
    --origin) origin="${2:-}"; [[ -n "$origin" ]] || die "--origin needs a URL"; shift 2 ;;
    --demo)   demo=1; shift ;;
    --adopt)  adopt=1; shift ;;
    -h|--help) sed -n '3,35p' "$0"; exit 0 ;;
    -*)       die "unknown option: $1 (see ./oliva init --help)" ;;
    *)        [[ -z "$name" ]] || die "one name only (quote it if it has spaces)"; name="$1"; shift ;;
  esac
done

case "$backend" in
  default|custom) ;;
  *) die "--backend=$backend: Oliva knows --backend=default (the default backend, Symfony on FrankenPHP) and --backend=custom (your own, honouring docs/oliva/backend-contract.md)." ;;
esac
if [[ "$backend" == custom ]] && (( demo )); then
  die "--demo and --backend=custom do not go together: the demo publishes its live canvas from the default backend's PHP (LiveController), which a custom backend does not have. Leave out --demo."
fi
[[ -d "$TPL" ]] || die "$TPL is missing: this checkout is older than Oliva 1.7.0. Sync first."

# ── the price of a custom backend, said once at birth (E-backend-slot, QC1) ───────────────
custom_price() {
  cat <<'EOF'

   What a custom backend means, read it once:
   - backend/ is yours. Oliva's default backend (Symfony on FrankenPHP) was left out, and Oliva
     never writes in backend/ again: no sync brings changes into it.
   - Yours from now on: the backend's dependencies and their security updates, its tests, its
     schema and migrations, the safety of its seed. Oliva's dependency cycle and CVE audit do not
     reach inside it.
   - Still Oliva's: the gateway (routing, security headers), the database and the broker, deploys
     and staging, and testing your backend FROM OUTSIDE against the contract: on every deploy,
     before anything is stopped (the image gate), and whenever you run ./oliva conformance.
   - Checks that read PHP say "SKIP (backend=custom: outside Oliva's net)": not broken, and not
     yours to fix.
   - This is a birth choice: going back to the default backend later means a new app, since the
     schema and the data belong to the backend.

   Next:
   1. Fill the `app` stage of backend/Dockerfile (the comments in it say how).
   2. Go through backend/CONTRACT.md: what each clause asks, then mark it done.
   3. ./oliva conformance            tests your image against the contract
   4. docker compose up -d --wait, then ./oliva doctor
   The contract: docs/oliva/backend-contract.md
EOF
}
# The dev override for a custom backend (E-backend-slot, QC8): every service of Oliva's override
# that is NOT built from backend/Dockerfile is copied as it is (one source of truth: no second copy
# of the frontend, gateway or database blocks to drift); the backend-image services come from a
# template that explains itself, without the default's Symfony mounts, user and FrankenPHP options.
# The list of those services is OLIVA_BACKEND_IMAGE_SERVICES (lib/backend-slot.sh), shared with
# sync.sh's override notice.
write_custom_override() {
  local src="docker-compose.override.yml" tmp tmpl
  tmp="$(mktemp)"; tmpl="$(mktemp)"
  render "$TPL/backend-custom/override-backend.yml.tpl" "$tmpl"
  # The template goes where the services section ends (before any later top-level key).
  awk -v drop="$OLIVA_BACKEND_IMAGE_SERVICES" -v tmpl="$tmpl" '
    function print_if(l) { if (keep) print l }
    function flushbuf() { if (keep) printf "%s", buf; buf = "" }
    function add_template(  l) { while ((getline l < tmpl) > 0) print l; added = 1 }
    BEGIN { keep = 1 }
    /^services:/ { insvc = 1; print; next }
    !insvc { print; next }
    /^[^ #]/ { flushbuf(); add_template(); insvc = 0; print; next }  # another top-level key
    /^  [a-zA-Z0-9_-]+:[[:space:]]*$/ {                              # a service starts
      name = $1; sub(/:$/, "", name)
      keep = !index(drop, " " name " ")
      flushbuf(); print_if($0); next }
    /^  #/ || /^[[:space:]]*$/ { buf = buf $0 "\n"; next }          # belongs to the next service
    { flushbuf(); print_if($0) }
    END { if (insvc) { flushbuf(); add_template() } }' "$src" > "$tmp"
  mv "$tmp" "$src"; rm -f "$tmpl"
}

# backend/ still holds Oliva's default backend (its Dockerfile names the FrankenPHP stage).
default_backend_here() { grep -qs 'frankenphp_upstream' backend/Dockerfile; }
declare_custom() {   # the marker line and the card, nothing else
  if default_backend_here; then
    die "backend/ is still Oliva's default backend (backend/Dockerfile builds FrankenPHP). --backend=custom
       declares a backend you ALREADY replaced; it never deletes one. Turning an app with data into
       another backend is not a declaration: the schema and the data belong to the backend. The path
       is a new app, born with: ./oliva init \"Name\" --backend=custom, and your code moved into it."
  fi
  # The card first, the marker line last: a failure in between leaves nothing declared.
  if [[ -f backend/CONTRACT.md ]]; then echo "   kept      backend/CONTRACT.md"
  else render "$TPL/backend-custom/CONTRACT.md.tpl" backend/CONTRACT.md; echo "   created   backend/CONTRACT.md (every clause pending: go through it)"; fi
  grep -qx 'backend=custom' "$OLIVA_APP_MARKER" 2>/dev/null || echo 'backend=custom' >> "$OLIVA_APP_MARKER"
}

has_upstream() { git remote get-url "$OLIVA_REMOTE" >/dev/null 2>&1; }

render() {  # render <template> <destination>
  mkdir -p "$(dirname "$2")"
  sed -e "s|{{APP_NAME}}|${name//|/\\|}|g" \
      -e "s|{{OLIVA_VERSION}}|$(local_oliva_version)|g" \
      -e "s|{{DATE}}|$(date +%F)|g" "$1" > "$2"
}
write_marker() {  # write_marker born_on|adopted_on
  printf 'name=%s\n%s=%s\ndate=%s\n' "$name" "$1" "$(local_oliva_version)" "$(date +%F)" > "$OLIVA_APP_MARKER"
}

if is_app; then
  if (( adopt )) && [[ "$backend" == custom ]]; then
    require_clean_tree
    [[ "$(oliva_slot backend)" == custom ]] && die "already declared: $OLIVA_APP_MARKER says backend=custom. Nothing to do."
    name="$(sed -n 's/^name=//p' "$OLIVA_APP_MARKER")"
    info "declaring '$name' as an app with its own backend (nothing is deleted)"
    declare_custom
    git add -A
    git commit -q -m "init: declare backend=custom for $name"
    info "done: backend=custom declared and committed."
    custom_price
    exit 0
  fi
  die "already initialized: $OLIVA_APP_MARKER exists ($(sed -n 's/^name=//p' "$OLIVA_APP_MARKER")). Nothing to do."
fi

# ── adopt ──────────────────────────────────────────────────────────────────────────
if (( adopt )); then
  has_upstream || die "--adopt is for an existing app: no '$OLIVA_REMOTE' remote here."
  require_clean_tree
  [[ -n "$name" ]] || name="$(basename "$PWD")"
  info "adopting '$name' (nothing of yours is overwritten or deleted)"
  todo=()
  for f in AGENTS.md README.md; do
    if [[ ! -f "$f" ]]; then
      render "$TPL/$f.tpl" "$f"; echo "   created   $f"
    elif [[ "$(head -1 "$f")" == "# Oliva" ]]; then
      # Still Oliva's file, maybe with the app's own notes added to it. Set it aside
      # whole and start the app's own; a person moves across what is theirs.
      git mv "$f" "${f%.md}.pre-oliva-1.7.md"
      render "$TPL/$f.tpl" "$f"
      echo "   set aside $f → ${f%.md}.pre-oliva-1.7.md (it was still titled 'Oliva'); new $f written"
      todo+=("move what is yours from ${f%.md}.pre-oliva-1.7.md into $f, then delete it")
    else
      echo "   kept      $f"
    fi
  done
  if [[ "$(head -1 AGENTS.md)" != "$GUIDE_IMPORT" ]]; then
    printf '%s\n\n' "$GUIDE_IMPORT" | cat - AGENTS.md > AGENTS.md.tmp && mv AGENTS.md.tmp AGENTS.md
    echo "   AGENTS.md: added the import of the framework guide as its first line"
    todo+=("AGENTS.md still carries framework sections of its own: cut them, the guide is now docs/oliva/agent-guide.md")
  fi
  for pair in "agent-commits.md:agent-commits.md" "concepts.md:docs/concepts.md"; do
    f="${pair#*:}"
    if [[ "$f" == agent-commits.md && -f commits.md ]]; then echo "   kept      commits.md"; continue; fi
    if [[ -f "$f" ]]; then echo "   kept      $f"; else render "$TPL/${pair%%:*}.tpl" "$f"; echo "   created   $f"; fi
  done
  write_marker adopted_on
  if [[ "$backend" == custom ]]; then declare_custom; fi
  git add -A
  git commit -q -m "init: adopt $name as an app on Oliva $(local_oliva_version)"
  info "done: $OLIVA_APP_MARKER written and committed."
  if [[ "$backend" == custom ]]; then custom_price; fi
  if (( ${#todo[@]} )); then
    echo "   Left for you:"; printf '   - %s\n' "${todo[@]}"
  fi
  exit 0
fi

# ── birth ──────────────────────────────────────────────────────────────────────────
[[ -n "$name" ]] || die "give the app a name: ./oliva init \"My App\""
if [[ -f docs/roadmap.md || -f README.md ]] && ! has_upstream; then
  die "this is Oliva's own repository, or a clone of its main branch. An app starts from the release branch:
       git clone -b release $OLIVA_REMOTE_URL my-app && cd my-app && ./oliva init \"My App\"
       (an app that already exists: ./oliva init --adopt)"
fi
has_upstream && [[ -f README.md ]] \
  && die "this looks like an existing app (it has a README.md and the '$OLIVA_REMOTE' remote). Use: ./oliva init --adopt"
require_clean_tree

# remotes: where the clone came from is Oliva, not the app's home
if ! has_upstream; then
  git remote get-url origin >/dev/null 2>&1 || die "no 'origin' remote: clone Oliva's release branch first."
  git remote rename origin "$OLIVA_REMOTE"
fi
[[ -z "$origin" ]] || git remote add origin "$origin"
# the app's own line of history is called main; the clone left it on `release`
if [[ "$(git branch --show-current)" != main ]]; then
  git branch -m main
  git branch --unset-upstream 2>/dev/null || true
fi

info "identity"
render "$TPL/README.md.tpl" README.md
render "$TPL/AGENTS.md.tpl" AGENTS.md
render "$TPL/agent-commits.md.tpl" agent-commits.md
render "$TPL/concepts.md.tpl" docs/concepts.md
echo "   README.md  AGENTS.md  agent-commits.md  docs/concepts.md"

if (( demo )); then
  info "demo kept (--demo)"
  # The demo publishes through Mercure (LiveController dispatches an Update). That needs the
  # realtime hub and relay, which are opt-in (profiles `realtime` and `realtime-relay`). Turn them on in .env, or the
  # realtime guard aborts the first deploy and the live canvas never reaches anyone.
  demo_profiles="realtime realtime-relay"
else
  info "demo removed (keep it next time with --demo)"
  rm -f backend/src/Controller/LiveController.php frontend/src/js/live.js
  render "$TPL/frontend/index.html.tpl" frontend/index.html
  render "$TPL/frontend/main.js.tpl" frontend/src/main.js
  render "$TPL/frontend/style.css.tpl" frontend/src/style.css
fi

if [[ "$backend" == custom ]]; then
  info "backend: custom (the default backend is left out; backend/ is yours)"
  git rm -rq backend
  git ls-files 'docs/examples/*.php.example' | xargs -r git rm -q --
  mkdir -p backend
  render "$TPL/backend-custom/Dockerfile.tpl" backend/Dockerfile
  render "$TPL/backend-custom/CONTRACT.md.tpl" backend/CONTRACT.md
  render "$TPL/backend-custom/env.backend.tpl" .env.backend
  write_custom_override
  # The README's "Work on it" shows the default backend's commands (bin/console): not this app's.
  awk '
    /^docker compose exec backend bin\/console make:entity$/ { print "docker compose up -d --build backend   # your backend: build and start it (backend/Dockerfile)"; next }
    /^docker compose exec backend bin\/console make:migration$/ { print "./oliva conformance           # your backend against the contract (backend/CONTRACT.md)"; next }
    { print }' README.md > README.md.tmp && mv README.md.tmp README.md
  echo "   backend/Dockerfile (one stage to fill)  backend/CONTRACT.md (every clause pending)  .env.backend  docker-compose.override.yml"
fi

write_marker born_on
if [[ "$backend" == custom ]]; then echo 'backend=custom' >> "$OLIVA_APP_MARKER"; fi
[[ -f .env ]] || scripts/oliva/env.sh init
# With --demo, enable the realtime profiles in .env (gitignored) so the live canvas works: each one
# that is missing is added (the hub, and the relay that delivers what the demo dispatches).
if [[ -n "${demo_profiles:-}" ]] && [[ -f .env ]]; then
  for prof in $demo_profiles; do
    current="$(sed -n 's/^COMPOSE_PROFILES=//p' .env | sed -n '$p')"
    [[ ",$current," == *",$prof,"* ]] && continue
    if grep -qE '^COMPOSE_PROFILES=' .env; then
      sed -i -E "s/^(COMPOSE_PROFILES=)(.*)$/\1\2,${prof}/; s/^(COMPOSE_PROFILES=),/\1/" .env
    else
      printf 'COMPOSE_PROFILES=%s\n' "$prof" >> .env
    fi
  done
  info "realtime profiles enabled in .env: $(sed -n 's/^COMPOSE_PROFILES=//p' .env) (the demo publishes through Mercure)"
fi
git add -A
git commit -q -m "init: $name on Oliva $(local_oliva_version)"

if [[ "$backend" == custom ]]; then
  info "$name is born on Oliva $(local_oliva_version), with its own backend (backend=custom)."
  custom_price
else
  info "$name is born on Oliva $(local_oliva_version). Next:"
  echo "   docker compose up -d --wait"
  echo "   ./oliva doctor"
fi
[[ -n "$origin" ]] || echo "   (no --origin given: add one when the app has a home, or doctor keeps saying it has no CI)"
