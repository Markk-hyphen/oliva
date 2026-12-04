#!/usr/bin/env bash
#
# The app's layer in CI (OD9-5, job `app-layer`, phase D step 7 of E-backend-slot): an app born from this checkout,
# with a service of its own in compose.app.yml (`pdf`: built from its own Dockerfile, a healthcheck, the backend
# calls it), built the way CI builds (bake, files and targets from `./oliva compose-files --github-output`,
# OLIVA_STACK passed per step), started by a bare `up --wait`, then the 💥.
#
#   tests/app-layer/ci.sh prepare    <dir>   birth + the layer, committed (CI then builds prod, then dev)
#   tests/app-layer/ci.sh check-prod <dir>   after the prod build: the layer's image is tagged :prod, and no :dev
#                                            was made by it (N4: a build without OLIVA_STACK tags :dev)
#   tests/app-layer/ci.sh check      <dir>   after the dev build: up --wait, verify's layer step (rules + status),
#                                            the backend reaches pdf, hadolint's list, then the 💥
#   tests/app-layer/ci.sh all        <dir>   the four, building with `docker buildx bake` from the same outputs
#                                            (a person's run; also the N4 control: a prod build with no
#                                            OLIVA_STACK does tag :dev)
#
# Images are named from COMPOSE_PROJECT_NAME (CI sets oliva-ci). Exit 0 everything held. Oliva's own test.
set -euo pipefail
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
mode="${1:?usage: tests/app-layer/ci.sh <prepare|check-prod|check|all> <dir>}"
APP="${2:?usage: tests/app-layer/ci.sh <mode> <dir>}"
export COMPOSE_PROJECT_NAME="${COMPOSE_PROJECT_NAME:-oliva-ci}"
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-oliva-ci}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-ci@oliva.invalid}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
P="$COMPOSE_PROJECT_NAME"
step() { echo; echo "== app-layer: $*"; }
fail() { echo "::error::app-layer: $*"; exit 1; }
img() { docker image inspect "$1" >/dev/null 2>&1; }

prepare() {
  step "an app born from this checkout, cut like release"
  git clone -q "$SRC" "$APP"
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$APP" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$APP" )
  cd "$APP"
  git add -A && git commit -qm "this checkout" --allow-empty
  git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt)
  git commit -qm "cut like release"
  ./oliva init "Layer App"

  step "a service of the app's own: pdf (its Dockerfile, a healthcheck, the backend calls it)"
  mkdir -p pdf
  cat > pdf/Dockerfile <<'D'
FROM busybox:1.36
RUN mkdir -p /w && echo pdf-ok > /w/index.html
EXPOSE 80
CMD ["httpd", "-f", "-p", "80", "-h", "/w"]
D
  cat > compose.app.yml <<'Y'
services:
  pdf:
    build: { context: ./pdf }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    restart: unless-stopped
    networks: [app_network]
    healthcheck:
      test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://localhost/"]
      interval: 2s
      retries: 15
Y
  git add -A && git commit -qm "the app's pdf service"
}

check_prod() {
  cd "$APP"
  step "N4: the prod build tagged the layer's image :prod, and made no :dev"
  img "$P-pdf:prod" || fail "no $P-pdf:prod after the prod build: OLIVA_STACK did not reach the build (N4)"
  ! img "$P-pdf:dev" || fail "$P-pdf:dev exists after the prod build alone: the build ran without OLIVA_STACK=prod (N4, the M6 collision)"
  img "$P-backend:prod" || fail "no $P-backend:prod: the prod targets did not include Oliva's backend"
  echo "   $P-pdf:prod present, no $P-pdf:dev"
}

check() {
  cd "$APP"
  local out rc
  trap 'cd "$APP" && docker compose --profile "*" down -v -t 2 --remove-orphans >/dev/null 2>&1 || true' EXIT
  step "the dev build made the layer's image"
  img "$P-pdf:dev" || fail "no $P-pdf:dev after the dev build: the layer's service was not among the targets (OD9-1)"

  step "a bare up --wait starts the layer with the stack"
  HOST_UID="$(id -u)" HOST_GID="$(id -g)" docker compose up --wait --no-build --wait-timeout 180 \
    || { docker compose ps -a; docker compose logs --tail 40; fail "up --wait failed"; }

  step "verify's layer step: the rules, and how the layer's services are doing (OD9-2, OD9-3)"
  out="$(OLIVA_VERIFY_ONLY=layer ./oliva verify 2>&1)" || { echo "$out"; fail "verify's layer step failed on a working layer"; }
  echo "$out"
  grep -qE '^   PASS  layer' <<< "$out" || fail "verify's layer step did not PASS"
  grep -qF "layer: pdf healthy" <<< "$out" || fail "the layer's status line does not say pdf is healthy"

  step "the backend reaches the app's service by its name"
  out="$(docker compose exec -T backend curl -fsS --max-time 5 http://pdf/)" || fail "the backend cannot reach http://pdf/"
  [[ "$out" == pdf-ok ]] || fail "http://pdf/ answered '$out', not pdf-ok"
  echo "   http://pdf/ → $out"

  step "hadolint's list: the layer's Dockerfiles, not Oliva's (OD9-7)"
  out="$(bash -c 'source scripts/lib/compose-files.sh; source scripts/lib/layer-guard.sh; layer_dockerfiles')"
  [[ "$out" == pdf/Dockerfile ]] || fail "layer_dockerfiles gave '$out', expected pdf/Dockerfile"
  echo "   $out"

  step "💥 a crash-looping service with a restart policy and no healthcheck: refused by the layer step"
  # Its image on the host first, as a deploy has it (the check runs after the pull): without it the image's own
  # HEALTHCHECK cannot be known, and the rule announces instead of refusing (OD4-B, M14). Missed locally, where
  # busybox was cached; the first branch run caught it.
  docker pull -q busybox:1.36 >/dev/null
  cp compose.app.yml compose.app.yml.ok
  cat >> compose.app.yml <<'Y'
  crash:
    image: busybox:1.36
    command: ["sh", "-c", "exit 1"]
    restart: unless-stopped
    networks: [app_network]
Y
  rc=0; out="$(OLIVA_VERIFY_ONLY=layer ./oliva verify 2>&1)" || rc=$?
  (( rc != 0 )) || { echo "$out"; fail "verify's layer step passed a restart policy with no healthcheck (OD4-B)"; }
  grep -qE 'crash.*(restart|healthcheck)' <<< "$out" || { echo "$out"; fail "the refusal does not name crash and the missing healthcheck"; }
  grep -E 'crash' <<< "$out" | sed -n 1p

  step "💥 the same crash loop with a healthcheck: up --wait turns red (M11)"
  cp compose.app.yml.ok compose.app.yml
  cat >> compose.app.yml <<'Y'
  crash:
    image: busybox:1.36
    command: ["sh", "-c", "exit 1"]
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: ["CMD", "true"], interval: 1s, retries: 3 }
Y
  rc=0; out="$(HOST_UID="$(id -u)" HOST_GID="$(id -g)" docker compose up --wait --no-build --wait-timeout 60 crash 2>&1)" || rc=$?
  (( rc != 0 )) || { echo "$out"; fail "up --wait passed a crash-looping service that has a healthcheck"; }
  echo "   up --wait rc $rc: $(grep -iE 'unhealthy|exited|error' <<< "$out" | sed -n 1p)"
  cp compose.app.yml.ok compose.app.yml; rm -f compose.app.yml.ok

  step "the app's layer holds in CI"
}

# A person's run: the builds CI's bake-action steps do, from the same outputs.
bake() { # <stack>: OLIVA_STACK and the targets from --github-output, as the workflow passes them
  local st="$1" out files targets stack
  out="$(mktemp)"
  ( cd "$APP" && GITHUB_OUTPUT="$out" ./oliva compose-files "$st" --github-output )
  files="$(awk '/^files<</ { f = 1; next } /^OLIVA_EOF$/ { f = 0 } f' "$out")"
  targets="$(awk '/^targets<</ { t = 1; next } /^OLIVA_EOF$/ { t = 0 } t' "$out")"
  stack="$(sed -n 's/^stack=//p' "$out")"; rm -f "$out"
  # shellcheck disable=SC2046  # one -f per file, one argument per target
  ( cd "$APP" && OLIVA_STACK="$stack" docker buildx bake --load $(printf -- '-f %s ' $files) $targets )
}

case "$mode" in
  prepare)    prepare ;;
  check-prod) check_prod ;;
  check)      check ;;
  all)
    for t in pdf backend; do for s in dev prod; do docker image rm -f "$P-$t:$s" >/dev/null 2>&1 || true; done; done
    ( prepare )
    step "N4 control: a prod build WITHOUT OLIVA_STACK tags the layer's image :dev (what the outputs prevent)"
    ( cd "$APP" && files="$(./oliva compose-files prod --files)" \
      && docker buildx bake --load $(printf -- '-f %s ' $files) pdf >/dev/null 2>&1 )
    img "$P-pdf:dev" && ! img "$P-pdf:prod" || fail "control: a prod build without OLIVA_STACK did not tag :dev (the hazard N4 names is not reproduced, so check-prod proves nothing)"
    docker image rm -f "$P-pdf:dev" >/dev/null
    echo "   control holds: $P-pdf:dev made by a prod build without OLIVA_STACK"
    bake prod; ( check_prod )
    bake dev;  ( check )
    ;;
  *) echo "unknown mode $mode" >&2; exit 2 ;;
esac
