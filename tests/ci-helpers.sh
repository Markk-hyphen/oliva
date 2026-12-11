#!/usr/bin/env bash
#
# Phase D step 7 of E-backend-slot, static (nothing built or started): what CI is fed by.
#   F  `./oliva compose-files`: --files exits 0 (it exited 1 on every stack until step 7); --github-output
#      writes files, targets (one service per image with build:, profiles included, the layer's and the dev-only
#      file's), and the OLIVA_STACK of the stack (N4)
#   V  OLIVA_VERIFY_ONLY: only the steps named run and are listed; a name verify does not have is an error
#   H  layer_dockerfiles (hadolint's list, OD9-7): every form of build:, the layer's services only
#   D  deps.sh layer_images / layer_scan_list (OD4-C): pulled by reference, built by name when present, a
#      moving reference announced, the layer unreadable → said and failed
# Each 💥 alone and restored after.
#
#   tests/ci-helpers.sh [workdir]
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset CI COMPOSE_PROFILES COMPOSE_FILE COMPOSE_PROJECT_NAME OLIVA_STACK GITHUB_OUTPUT
FAILS=0
OUT="$WORK/out"
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; sed 's/^/         | /' "$OUT" 2>/dev/null | sed -n '1,14p'; fi; }
has()  { grep -qF -- "$1" "$OUT"; }
hasn() { ! grep -qF -- "$1" "$OUT"; }

cutapp() {
  local dir="$WORK/$1"
  git clone -q "$SRC" "$dir" || return 1
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm "working tree" --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
    && git commit -qm "cut like release" ) >/dev/null || return 1
  echo "$dir"
}
# The app's name (and so its images') from the workdir: two runs at once never share an image.
APPN="ciapp-$(basename "$WORK" | tr 'A-Z' 'a-z' | tr -cd 'a-z0-9-')"
d="$(cutapp "$APPN")"; ( cd "$d" && ./oliva init "Ci App" >/dev/null 2>&1 && ./oliva env init --staging >/dev/null 2>&1 \
  && sed -i 's|^DATABASE_URL=.*|DATABASE_URL=postgresql://s:ci-helpers-stg@postgres:5432/s_db|' .env.staging )
# A broken OLIVA_VERIFY_ONLY runs the whole verify, `up` included (a mutant did, and left a stack on :80 and :5432
# after its directory was gone): whatever this suite starts goes down with it, by project label.
trap 'r=$?; ids="$(docker ps -aq --filter "label=com.docker.compose.project=$APPN")"; [[ -n "$ids" ]] && docker rm -f $ids >/dev/null
      docker volume ls -q --filter "label=com.docker.compose.project=$APPN" | xargs -r docker volume rm >/dev/null 2>&1
      docker network ls -q --filter "label=com.docker.compose.project=$APPN" | xargs -r docker network rm >/dev/null 2>&1
      oliva_test_src_check "$r"' EXIT
layer()    { printf '%s\n' "$2" > "$1/compose.app.yml"; }
override() { printf '%s\n' "$2" > "$1/compose.override.yml"; }
restore()  { ( cd "$1" && git checkout -q compose.app.yml ); rm -f "$1/compose.override.yml"; }
gho() { # <stack>: --github-output into a fresh file; RC, and the file in $GO
  GO="$WORK/gho.$1"; : > "$GO"
  ( cd "$d" && GITHUB_OUTPUT="$GO" ./oliva compose-files "$1" --github-output ) > "$OUT" 2>&1; RC=$?
}
block() { awk -v k="$1" '$0 == k "<<OLIVA_EOF" { f = 1; next } $0 == "OLIVA_EOF" { f = 0 } f' "$GO" | tr '\n' ' '; }

echo "── F: ./oliva compose-files"
for st in dev prod shared staging; do
  ( cd "$d" && ./oliva compose-files "$st" --files ) > "$OUT" 2>&1; RC=$?
  check "F1 --files on $st exits 0 (it exited 1 on every stack: a loop ending on a false [[ ]])" '(( RC == 0 )) && has "compose.app.yml" || { [[ $st == dev ]] && (( RC == 0 )) && has compose.yaml; }'
done
# The form it had, as a control: the same loop, under set -e, returns 1.
( set -e; a=(-f x.yml); for ((i = 0; i < ${#a[@]}; i++)); do [[ "${a[i]}" == -f ]] && echo "${a[i+1]}"; done ) > "$OUT" 2>&1; RC=$?
check "F1 💥 control: the old loop exits 1 (so the fix is what makes F1 green)" '(( RC == 1 ))'
gho dev
check "F2 dev: files, one target per image, stack=dev" '(( RC == 0 )) && [[ "$(block files)" == "compose.yaml " && "$(block targets)" == "backend frontend gateway realtime " ]] && grep -qx "stack=dev" "$GO"'
check "F2 the backend's image is built once (worker, migrate, scheduler, realtime-relay share it)" '[[ "$(block targets)" != *worker* && "$(block targets)" != *migrate* ]]'
gho prod;   check "F3 prod: stack=prod" '(( RC == 0 )) && grep -qx "stack=prod" "$GO" && [[ "$(block files)" == "compose.base.yml "*" compose/backend/prod.yml "*" compose.app.yml " ]]'
gho shared; check "F3 shared: stack=prod (it builds production images)" '(( RC == 0 )) && grep -qx "stack=prod" "$GO"'
gho staging; check "F3 staging: stack=staging, the four levels' files" '(( RC == 0 )) && grep -qx "stack=staging" "$GO" && [[ "$(block files)" == "compose.base.yml "*" compose/gateway/shared.yml "*" compose/gateway/staging.yml "*" compose.app.yml " ]]'
layer "$d" 'services:
  pdf:
    build: { context: ./pdf }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    networks: [app_network]
  pdfjob:
    build: { context: ./pdf }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    profiles: [jobs]
    networks: [app_network]
  mail:
    image: busybox:1.36
    networks: [app_network]
  tool:
    build: { context: ./tool }
    image: ${COMPOSE_PROJECT_NAME}-tool:${OLIVA_STACK:-dev}
    profiles: [never-on]
    networks: [app_network]'
mkdir -p "$d/pdf" "$d/tool"; printf 'FROM busybox:1.36\n' > "$d/pdf/Dockerfile"; printf 'FROM busybox:1.36\n' > "$d/tool/Dockerfile"
gho prod
check "F4 the layer's building services are targets (behind a profile too), one per image; an image-only one is not" \
  '(( RC == 0 )) && [[ "$(block targets)" == *" pdf "* && "$(block targets)" == *" tool "* && "$(block targets)" != *pdfjob* && "$(block targets)" != *mail* ]]'
override "$d" 'services:
  devtool:
    build: { context: ./tool }
    image: ${COMPOSE_PROJECT_NAME}-devtool:${OLIVA_STACK:-dev}
    networks: [app_network]'
gho dev;  check "F5 a building service of compose.override.yml: a dev target" '[[ "$(block targets)" == *devtool* ]]'
gho prod; check "F5 … and not a prod one" '[[ "$(block targets)" != *devtool* ]]'
restore "$d"
( cd "$d" && ./oliva compose-files dev --github-output ) > "$OUT" 2>&1; RC=$?
check "F6 💥 --github-output outside GitHub Actions: refused, saying why" '(( RC == 2 )) && has "GITHUB_OUTPUT is not set"'
mv "$d/.env.staging" "$WORK/stg"; gho staging
check "F6 💥 a stack that does not resolve: rc 2, nothing written" '(( RC == 2 )) && [[ ! -s "$GO" ]] && has "the staging stack does not resolve"'
mv "$WORK/stg" "$d/.env.staging"

echo "── V: OLIVA_VERIFY_ONLY"
( cd "$d" && OLIVA_VERIFY_ONLY=layer ./oliva verify ) > "$OUT" 2>&1; RC=$?
check "V1 only layer: run, the only line listed, rc 0" '(( RC == 0 )) && [[ "$(sed -n "/── verify:/,\$p" "$OUT" | grep -cE "^   (PASS|SKIP|FAIL|WARN)")" == 1 ]] && has "SKIP  layer (compose.app.yml adds nothing)"'
( cd "$d" && OLIVA_VERIFY_ONLY="env,layer" ./oliva verify ) > "$OUT" 2>&1; RC=$?
check "V2 a comma list: both, nothing else" '(( RC == 0 )) && [[ "$(sed -n "/── verify:/,\$p" "$OUT" | grep -cE "^   (PASS|SKIP|FAIL|WARN)")" == 2 ]] && grep -qE "^   PASS  env" "$OUT"'
( cd "$d" && OLIVA_VERIFY_ONLY=layr ./oliva verify ) > "$OUT" 2>&1; RC=$?
check "V3 💥 a name verify does not have: an error, not a silent green" '(( RC != 0 )) && has "names no step of verify"'
layer "$d" 'services:
  crash:
    image: busybox:1.36
    restart: unless-stopped
    networks: [app_network]'
( cd "$d" && OLIVA_VERIFY_ONLY=layer ./oliva verify ) > "$OUT" 2>&1; RC=$?
check "V4 💥 the layer step alone still fails on a refusal (restart policy, no healthcheck)" '(( RC != 0 )) && grep -qE "^   FAIL  layer" "$OUT"'
restore "$d"

echo "── H: layer_dockerfiles"
ld() { ( cd "$d" && bash -c 'source scripts/lib/compose-files.sh; source scripts/lib/layer-guard.sh; layer_dockerfiles' ) > "$OUT" 2>&1; RC=$?; }
ld; check "H1 no layer: nothing (Oliva's own Dockerfiles are not listed)" '(( RC == 0 )) && [[ ! -s "$OUT" ]]'
mkdir -p "$d/pdf" "$d/y" "$d/tools"
layer "$d" 'services:
  pdf:
    build: { context: ./pdf, dockerfile: Dockerfile.prod }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    networks: [app_network]
  "y":
    build: ./y
    image: ${COMPOSE_PROJECT_NAME}-y:${OLIVA_STACK:-dev}
    networks: [app_network]
  z:
    build: { context: ., dockerfile: tools/Z.Dockerfile }
    image: ${COMPOSE_PROJECT_NAME}-z:${OLIVA_STACK:-dev}
    profiles: [jobs]
    networks: [app_network]
  backend:
    environment: { X: "1" }'
override "$d" 'services:
  devonly:
    build: { context: ./tools, dockerfile: Dev.Dockerfile }
    image: ${COMPOSE_PROJECT_NAME}-devonly:${OLIVA_STACK:-dev}
    networks: [app_network]'
ld
check "H2 every form, relative paths, a quoted name, a profile, the dev-only file; Oliva's backend not listed" \
  '(( RC == 0 )) && [[ "$(tr "\n" " " < "$OUT")" == "pdf/Dockerfile.prod tools/Dev.Dockerfile tools/Z.Dockerfile y/Dockerfile " ]]'
restore "$d"

echo "── D: deps.sh, the layer's images"
dl() { ( cd "$d" && bash -c "source scripts/oliva/deps.sh; $1" ) > "$OUT" 2>"$WORK/err"; RC=$?; cat "$WORK/err" >> "$OUT"; }
dl layer_images; check "D1 no layer: nothing, rc 0" '(( RC == 0 )) && [[ ! -s "$OUT" ]]'
layer "$d" 'services:
  pdf:
    build: { context: ./pdf }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    networks: [app_network]
  gotenberg:
    image: gotenberg/gotenberg:8
    networks: [app_network]
  mail:
    image: axllent/mailpit
    networks: [app_network]
  cache:
    image: "redis:latest"
    profiles: [cache]
    networks: [app_network]
  reg:
    image: registry.example.org:5000/team/tool
    networks: [app_network]'
mkdir -p "$d/pdf"; printf 'FROM busybox:1.36\n' > "$d/pdf/Dockerfile"
dl layer_images
check "D2 each image, pulled or built (the prod build's name), a profile included, Oliva's not listed" \
  '(( RC == 0 )) && has "built	$APPN-pdf:prod	pdf" && has "pulled	gotenberg/gotenberg:8	gotenberg" && has "pulled	redis:latest	cache" && hasn "backend"'
docker image rm -f $APPN-pdf:prod >/dev/null 2>&1
dl layer_scan_list
check "D3 a moving reference announced (no tag, :latest, a registry port is not a tag); a version tag (:8) is not" \
  '(( RC == 0 )) && has "mail (the app'"'"'s layer) uses axllent/mailpit: no version tag" && has "cache (the app'"'"'s layer) uses redis:latest" && has "reg (the app'"'"'s layer) uses registry.example.org:5000/team/tool: no version tag" && hasn "gotenberg (the app'"'"'s layer) uses"'
check "D3 a built image not on this machine: said, not scanned" 'has "pdf (the app'"'"'s layer) builds $APPN-pdf:prod, not built on this machine: not scanned" && ! grep -q "^built" "$OUT"'
check "D3 the pulled ones are handed to Trivy" 'grep -qx "pulled	gotenberg/gotenberg:8" "$OUT" && grep -qx "pulled	redis:latest" "$OUT"'
docker pull -q busybox:1.36 >/dev/null 2>&1; docker tag busybox:1.36 $APPN-pdf:prod
dl layer_scan_list
check "D4 built and present: handed to Trivy as built (read through the daemon)" 'grep -qx "built	$APPN-pdf:prod" "$OUT"'
docker image rm -f $APPN-pdf:prod >/dev/null 2>&1
mv "$d/.env" "$WORK/env"; dl layer_scan_list
check "D5 💥 the prod stack does not resolve: said, and rc 1 (nothing of the layer looked at is not a pass)" '(( RC == 1 )) && has "the prod stack does not resolve here, so its images were not looked at"'
mv "$WORK/env" "$d/.env"
restore "$d"

echo
if (( FAILS )); then echo "FAILED: $FAILS"; exit 1; fi
echo "ALL PASS"
