#!/usr/bin/env bash
#
# The compose layout of 1.14.0 (docs/roadmap/epics/E-backend-slot.md, phase D, step 1): the one helper
# that builds every compose file list, the files it names, and the invariants of the slot files.
# Static: `docker compose config` only, nothing started.
#
#   tests/compose-layout.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# A copy of this checkout's working tree (tracked + untracked, not ignored), with a .env.
copytree() {
  local d="$WORK/$1"; rm -rf "$d"; mkdir -p "$d"
  ( cd "$SRC" && git ls-files -z --cached --others --exclude-standard | xargs -0 cp --parents -t "$d" 2>/dev/null )
  ( cd "$SRC" && git ls-files -z --deleted | while IFS= read -r -d '' f; do rm -f "$d/$f"; done )
  cp "$SRC/.env.example" "$d/.env"; : > "$d/.env.staging"; mkdir -p "$d/secrets/jwt"
  echo "$d"
}
services_of() { "$@" config --services 2>/dev/null | sort | tr '\n' ' '; }
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK

# ── The drift test (QD5): no compose file list outside the helper ───────────────────────────────
# A list is `-f <compose file>` in a script, or a compose file alone on a YAML line (bake's `files:`).
# Allowed: scripts/lib/compose-files.sh, and a line carrying `oliva-compose-list: <reason>` (the
# hermetic conformance harness). Returns the offending lines.
drift() {   # drift <root>
  local root="$1"
  ( cd "$root" && {
      # `[[ -f file ]]` is bash's file test, not a list: those brackets are blanked before matching.
      grep -rnE -- '-f[[:space:]]+"?(\./)?(docker-)?compose[A-Za-z0-9._/-]*\.ya?ml' scripts oliva .github/workflows 2>/dev/null \
        | sed -E 's/\[\[[^]]*\]\]//g' | grep -E -- '-f[[:space:]]+"?(\./)?(docker-)?compose[A-Za-z0-9._/-]*\.ya?ml'
      grep -nE '^[[:space:]]+(-[[:space:]]+)?(docker-)?compose[A-Za-z0-9._/-]*\.ya?ml[[:space:]]*$' .github/workflows/*.yml 2>/dev/null
    } | grep -v '^scripts/lib/compose-files.sh:' | grep -v 'oliva-compose-list:' )
}
echo "── drift: every compose file list comes from scripts/lib/compose-files.sh"
out="$(drift "$SRC")"
check "no hand-written list in scripts/, oliva, the workflows" '[[ -z "$out" ]]' ; [[ -n "$out" ]] && sed 's/^/        /' <<< "$out"
d="$(copytree drift)"
printf '\n# a hand-written list\nfoo() { docker compose -f compose.base.yml -f compose.prod.yml config; }\n' >> "$d/scripts/down.sh"
check "💥 a -f list added to scripts/down.sh: caught" '[[ -n "$(drift "$d")" ]]'
d="$(copytree drift2)"
sed -i 's|          files: \${{ steps.files.outputs.files }}|          files: \|\n            compose.base.yml|' "$d/.github/workflows/ci.yml"
# The mutation must have happened, or this case proves nothing (it silently stopped applying once, in step 7).
check "💥 a bake files: list written by hand in ci.yml: caught" 'grep -q "^            compose.base.yml$" "$d/.github/workflows/ci.yml" && [[ -n "$(drift "$d")" ]]'

# ── What people read (step 8): no old file name and no hand-written list ─────────────────────────
# docs/oliva (UPGRADING.md and its archive: older sections describe their own versions, left out), the README, the
# init templates and the app's files Oliva ships. An old name is allowed only on a line that says it is
# the pre-1.14.0 layout. A compose file list there is a command a person copies: `$(./oliva compose-files
# <stack>)` instead.
readers() {   # readers <root>: the offending lines
  local root="$1"
  ( cd "$root" && {
      grep -rnE '(docker-)compose[A-Za-z0-9._-]*\.ya?ml' docs/oliva README.md scripts/oliva/templates compose.app.yml env.manifest .env.example 2>/dev/null \
        | grep -vE '^docs/oliva/UPGRADING(-archive)?.md:' | grep -vE '1\.14\.0'
      # The 1.14 overlays, gone in 1.15.0 (split by slot and level): allowed on a line naming the version.
      grep -rnE 'compose\.(prod|staging|shared-infra)\.yml' docs/oliva README.md scripts/oliva/templates compose.app.yml env.manifest .env.example backend/docs 2>/dev/null \
        | grep -vE '^docs/oliva/UPGRADING(-archive)?.md:' | grep -vE '(before|until) 1\.15\.0|1\.14\.[0-9]'
      grep -rnE -- '-f[[:space:]]+"?(\./)?(docker-)?compose[A-Za-z0-9._/-]*\.ya?ml' docs/oliva README.md scripts/oliva/templates 2>/dev/null \
        | grep -vE '^docs/oliva/UPGRADING(-archive)?.md:'
    } )
}
echo "── what people read: the current file names, commands from the helper"
out="$(readers "$SRC")"
check "no old file name, no hand-written list in docs/oliva, README.md, the templates" '[[ -z "$out" ]]' ; [[ -n "$out" ]] && sed 's/^/        /' <<< "$out"
d="$(copytree readers)"
printf '\n```bash\ndocker compose -f compose.base.yml -f compose.prod.yml up -d\n```\n' >> "$d/docs/oliva/qa-y-staging.md"
check "💥 a hand-written production command added to qa-y-staging.md: caught" '[[ -n "$(readers "$d")" ]]'
d="$(copytree readers2)"
sed -i 's|^- `compose.base.yml`, `compose.yaml`, `compose/<slot>/<level>.yml`|- `docker-compose.yml`, `compose.yaml`, `compose/<slot>/<level>.yml`|' "$d/docs/oliva/agent-guide.md"
check "💥 an old file name back in the guide's structure list: caught" 'grep -q "^- \`docker-compose.yml\`, \`compose.yaml\`" "$d/docs/oliva/agent-guide.md" && [[ -n "$(readers "$d")" ]]'
d="$(copytree readers3)"
sed -i 's|^- `compose.base.yml`, `compose.yaml`, `compose/<slot>/<level>.yml`|- `compose.base.yml`, `compose.prod.yml`, `compose.yaml`, `compose/<slot>/<level>.yml`|' "$d/docs/oliva/agent-guide.md"
check "💥 a 1.14 overlay name (compose.prod.yml) back in the guide's structure list: caught" 'grep -q "^- \`compose.base.yml\`, \`compose.prod.yml\`" "$d/docs/oliva/agent-guide.md" && [[ -n "$(readers "$d")" ]]'

# ── init --adopt's second job, stated in the six places (OD6) ────────────────────────────────────
# Each place must name `init --adopt` together with the compose layout (within a few lines).
adopt_places() {   # adopt_places <root>: the places that do not state it
  local root="$1" f ctx
  for f in scripts/oliva/init.sh oliva docs/oliva/agent-guide.md docs/oliva/actualizaciones.md \
           docs/oliva/UPGRADING.md scripts/lib/compose-layout.sh scripts/oliva/sync.sh; do
    if [[ "$f" == docs/oliva/UPGRADING.md ]]; then
      ctx="$(awk '/^## 1\.14\.0/ { f = 1; next } f && /^## / { exit } f' "$root/$f" | grep -A4 -e 'init --adopt')"
    elif [[ "$f" == docs/oliva/agent-guide.md ]]; then   # the place is the sync flow, not any mention
      ctx="$(awk '/^## Versiones, actualizaciones y forks/ { f = 1; next } f && /^## / { exit } f' "$root/$f" | grep -A4 -e 'init --adopt')"
    elif [[ "$f" == oliva ]]; then
      ctx="$( cd "$root" && ./oliva help 2>&1 | grep -A2 -e 'init --adopt')"
    else
      ctx="$(grep -B4 -A4 -e 'init --adopt' "$root/$f")"
    fi
    ctx="$(tr -s '[:space:]' ' ' <<< "$ctx")"   # a sentence wrapped across lines still reads as one
    [[ "$ctx" =~ compose\ layout|compose-layout|compose\.override\.yml ]] || echo "$f"
  done
}
echo "── init --adopt's second job, in the six places"
out="$(adopt_places "$SRC")"
check "init.sh's header, ./oliva help, the guide's sync flow, actualizaciones.md, ## 1.14.0, the guard's message, sync.sh start" '[[ -z "$out" ]]' ; [[ -n "$out" ]] && sed 's/^/        /' <<< "$out"
d="$(copytree adopt6)"
python3 - "$d/docs/oliva/agent-guide.md" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
a = s.index("- **After a sync that changes the compose layout**"); b = s.index("both deploys) stops until it is done.", a) + len("both deploys) stops until it is done.")
open(p, "w").write(s[:a] + "- Then `./oliva init --adopt` if doctor asks." + s[b:])
PY
check "💥 the guide's sync-flow paragraph cut down to a bare mention: caught (names the guide)" '[[ "$(adopt_places "$d")" == docs/oliva/agent-guide.md ]]'
d="$(copytree adopt6b)"
sed -i 's|it also carries the app.s compose edits there, proven|it also writes the identity files|; s|after a sync that brings a new compose|plus|; s|layout (1.14.0), ||' "$d/oliva"
check "💥 ./oliva help without the second job: caught (names oliva)" '[[ "$(adopt_places "$d")" == oliva ]]'

# ── The helper ───────────────────────────────────────────────────────────────────────────────────
echo "── the helper"
# shellcheck source=/dev/null
source "$SRC/scripts/lib/compose-files.sh"
cd "$SRC" || exit 1
for st in dev prod shared staging; do
  oliva_compose_args "$st"
  files=(); for ((i = 0; i < ${#OLIVA_COMPOSE_ARGS[@]}; i++)); do [[ "${OLIVA_COMPOSE_ARGS[i]}" == -f ]] && files+=("${OLIVA_COMPOSE_ARGS[i+1]}"); done
  first="${files[0]}"; last="${files[${#files[@]}-1]}"
  if [[ "$st" == dev ]]; then
    check "dev: compose.yaml first (it includes the base first)" '[[ "$first" == compose.yaml ]]'
  else
    check "$st: compose.base.yml first (M18: paths resolve against the first file)" '[[ "$first" == compose.base.yml ]]'
    check "$st: the app's layer last" '[[ "$last" == compose.app.yml ]]'
  fi
  for f in "${files[@]}"; do check "$st: $f exists" '[[ -f "$f" ]]'; done
done
check "compose.yaml includes compose.state.yml, and nothing else (scaffolding B1)" '[[ "$(grep -E "^[[:space:]]+- " compose.yaml | tr -d " -")" == compose.state.yml ]]'
check "compose.state.yml: the base is the include list's first path" '[[ "$(grep -m1 -E "^[[:space:]]+- compose" compose.state.yml | tr -d " -")" == compose.base.yml ]]'
check "compose.state.yml: the app's layer is the include list's last path" '[[ "$(grep -E "^[[:space:]]+- compose" compose.state.yml | tail -n1 | tr -d " -")" == compose.app.yml ]]'
check "compose.state.yml is its rendering (Oliva's own: every slot default)" '[[ "$(cat compose.state.yml)" == "$(oliva_render_state --print)" ]]'
for f in compose/*/dev.yml compose/backend/dev.*.yml compose/joints/*/dev.yml; do
  [[ -e "$f" ]] || continue   # a glob with no match (no joint has a dev file today)
  check "compose.state.yml includes $f" 'grep -qE "^[[:space:]]+- ${f//+/\\+}\$" compose.state.yml'
done
oliva_compose_args staging
check "staging: --env-file .env THEN --env-file .env.staging, nothing else (M20)" '[[ "${OLIVA_COMPOSE_ARGS[*]:0:4}" == "--env-file .env --env-file .env.staging" && "$(grep -o -- --env-file <<< "${OLIVA_COMPOSE_ARGS[*]}" | wc -l)" == 2 ]]'
oliva_compose staging -p x; stg=("${OLIVA_COMPOSE[@]}")
oliva_compose shared -p y
check "OLIVA_STACK travels inside each command: staging's stays staging after shared is built" '[[ "${stg[1]}" == OLIVA_STACK=staging && "${OLIVA_COMPOSE[1]}" == OLIVA_STACK=prod ]]'
check "nothing exported: OLIVA_STACK unset in this shell" '[[ -z "${OLIVA_STACK:-}" ]]'
check "💥 an unknown stack: refused" '! oliva_compose_args bogus 2>/dev/null'
d="$(copytree old)"; ( cd "$d" && git -C "$SRC" show v1.13.2:docker-compose.yml > docker-compose.yml && rm -f compose.base.yml )
check "💥 a pre-1.14.0 checkout: refused, naming init --adopt" '( cd "$d" && ! oliva_compose_args dev 2>"$WORK/old.err" ) && grep -q "init --adopt" "$WORK/old.err"'

# ── Dev: the app's dev-only file in every view (N2) ─────────────────────────────────────────────
echo "── dev: compose.override.yml is seen by a bare docker compose AND by the tools (N2)"
d="$(copytree n2)"
printf 'services:\n  devonly:\n    image: busybox:1.36\n' > "$d/compose.override.yml"
printf 'services:\n  inlayer:\n    image: busybox:1.36\n    networks: [app_network]\n' > "$d/compose.app.yml"
( cd "$d" && oliva_compose dev -p n2 && services_of "${OLIVA_COMPOSE[@]}" ) > "$WORK/n2.helper"
( cd "$d" && services_of docker compose -p n2 ) > "$WORK/n2.bare"
( cd "$d" && services_of docker compose -p n2 -f compose.yaml ) > "$WORK/n2.f"
( cd "$d" && oliva_compose prod -p n2 && services_of "${OLIVA_COMPOSE[@]}" ) > "$WORK/n2.prod"
check "the helper's dev view has devonly and inlayer" 'grep -qw devonly "$WORK/n2.helper" && grep -qw inlayer "$WORK/n2.helper"'
check "a bare docker compose: the same services as the helper's dev" 'cmp -s "$WORK/n2.helper" "$WORK/n2.bare"'
check "control: -f compose.yaml alone drops devonly (why the helper names the file)" '! grep -qw devonly "$WORK/n2.f" && grep -qw inlayer "$WORK/n2.f"'
check "production: inlayer yes, devonly never" 'grep -qw inlayer "$WORK/n2.prod" && ! grep -qw devonly "$WORK/n2.prod"'
mkdir -p "$d/backend/sub"
check "from a subdirectory (backend/sub): a bare docker compose still loads the layer" '( cd "$d/backend/sub" && services_of docker compose -p n2 ) | grep -qw inlayer'

# ── R2: a slot's files hold only its own services ──────────────────────────────────────────────
echo "── R2: each compose/<slot>/dev.yml holds only its slot's services (scripts/oliva/slot-services.txt)"
r2() {   # r2 <root> → the offending "file: service" lines
  local root="$1" f slot svc own
  for f in "$root"/compose/*/dev.yml; do
    slot="$(basename "$(dirname "$f")")"
    own=" $(awk -v s="$slot" '!/^#/ && $1 == s { $1 = ""; print }' "$root/scripts/oliva/slot-services.txt") "
    [[ "$own" == "  " ]] && { echo "${f#"$root"/}: slot '$slot' has no line in slot-services.txt"; continue; }
    # A slot file never resolves alone (its services join networks the base defines): read its text.
    while read -r svc; do if [[ -n "$svc" && "$own" != *" $svc "* ]]; then echo "${f#"$root"/}: $svc"; fi; done \
      < <(awk '/^[^ #]/ { s = ($0 ~ /^services:/); next } s && /^  [a-z][a-z0-9_-]*:[[:space:]]*$/ { sub(/:.*/, ""); sub(/^  /, ""); print }' "$f")
  done
  return 0
}
out="$(r2 "$SRC")"
check "every slot file holds only its own services" '[[ -z "$out" ]]'; [[ -n "$out" ]] && sed 's/^/        /' <<< "$out"
check "every service of Oliva's dev stack is in exactly one slot" '[[ "$(awk "!/^#/ { for (i = 2; i <= NF; i++) print \$i }" scripts/oliva/slot-services.txt | sort | uniq -d)" == "" ]] && [[ "$(docker compose -p r2 --profile "*" config --services 2>/dev/null | sort)" == "$(awk "!/^#/ && NF { for (i = 2; i <= NF; i++) print \$i }" scripts/oliva/slot-services.txt | sort)" ]]'
d="$(copytree r2)"
printf '\n  gateway:\n    environment:\n      SNEAKY: "1"\n' >> "$d/compose/backend/dev.yml"
out="$(r2 "$d")"   # captured, not piped into grep -q: pipefail + an early-closing grep (gotcha 39)
check "💥 a gateway block in compose/backend/dev.yml: caught" 'grep -q "compose/backend/dev.yml: gateway" <<< "$out"'

check "💥 backend-slot.sh sourced under set -e with no slot-services.txt: no silent death, the known list" '[[ "$(cd "$WORK" && bash -c "set -euo pipefail; source \"$SRC/scripts/lib/backend-slot.sh\"; echo \"[\$OLIVA_BACKEND_IMAGE_SERVICES]\"")" == "[ migrate backend worker realtime-relay scheduler ]" ]]'

# ── The minimum Compose (OD11) ──────────────────────────────────────────────────────────────────
echo "── the minimum Compose (OD11)"
check "this machine's Compose passes" 'oliva_compose_version_guard 2>/dev/null'
out="$( docker() { echo 2.25.9; }; oliva_compose_version_guard 2>&1; echo "rc=$?" )"
check "💥 2.25.9: refused, naming the minimum" 'grep -q "older than 2.26.0" <<< "$out" && grep -qx "rc=1" <<< "$out"'
check "v5.8.1 (a leading v): accepted" '( docker() { echo v5.8.1; }; oliva_compose_version_guard 2>/dev/null )'
check "💥 unreadable output: refused (never taken as good)" '( docker() { echo; }; ! oliva_compose_version_guard 2>/dev/null )'

# ── Build contexts (N3) ─────────────────────────────────────────────────────────────────────────
echo "── the root build context keeps secrets and the stack's files out (N3)"
for p in .env '.env.*' secrets/ compose.yaml 'compose.*.yml' compose/; do
  check ".dockerignore has the line $p" 'grep -qxF -- "$p" .dockerignore'
done
check ".env.example still enters it (not a secret)" 'grep -qxF "!.env.example" .dockerignore'

# ── The checksums of Oliva's compose files (scripts/oliva/compose-layout.sha256, phase D step 5) ────
# The guard in an app compares its compose files with this data file: one Oliva forgot to regenerate
# would turn every app red after a sync, or let an edit through.
echo "── the data file lists Oliva's compose files as they are in this checkout"
d="$(copytree sums)"
sums_body() { grep -v '^#' "$1"; }
check "every compose file, and only them, with its checksum (regenerate: bash scripts/lib/compose-layout.sh --write-sums)" \
  '[[ "$(sums_body "$d/scripts/oliva/compose-layout.sha256")" == "$( cd "$d" && source scripts/lib/compose-layout.sh && compose_layout_sums )" ]]'
check "it names compose.yaml, compose.base.yml and every file under compose/ (slots, joints, the backend's dev extras)" \
  '[[ "$(sums_body "$d/scripts/oliva/compose-layout.sha256" | wc -l)" -eq $(( 2 + $(find "$d/compose" -name "*.yml" | wc -l) )) ]]'
check "and no file of the layout before 1.15.0 (the stack overlays)" \
  '! grep -qE "compose\.(prod|staging|shared-infra)\.yml" "$d/scripts/oliva/compose-layout.sha256"'
printf '\n# an edit\n' >> "$d/compose/gateway/dev.yml"
check "💥 a compose file edited after the data file was written: the comparison above fails" \
  '[[ "$(sums_body "$d/scripts/oliva/compose-layout.sha256")" != "$( cd "$d" && source scripts/lib/compose-layout.sh && compose_layout_sums )" ]]'
check "Oliva's own repository: the guard is green (no .oliva-app expected, its files are the reference)" \
  '( cd "$SRC" && source scripts/lib/compose-layout.sh && compose_layout_guard )'

echo
if (( FAILS )); then echo "compose-layout: $FAILS FAILED"; exit 1; fi
echo "compose-layout: all passed"
