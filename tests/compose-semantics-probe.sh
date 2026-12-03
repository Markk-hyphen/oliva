#!/usr/bin/env bash
# Phase D step 0 (M2, M3, M5, M13, M17, M18, M20, M21): what a given Docker Compose resolves, statically
# (`docker compose config`, no container, nothing pulled). One line per case. Run it on
# each Compose version that matters (the runner via a throwaway workflow_dispatch branch).
# Usage: tests/compose-semantics-probe.sh   (needs docker compose and jq)
set -u
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT

echo "== versions"
docker version --format 'docker client {{.Client.Version}} / server {{.Server.Version}}' 2>&1
docker compose version 2>&1
docker buildx version 2>&1 | head -1
docker info --format 'storage driver: {{.Driver}} / containerd snapshotter: {{.DriverStatus}}' 2>/dev/null | cut -c1-200
. /etc/os-release 2>/dev/null && echo "os: $PRETTY_NAME"

echo "== COMPOSE_*/DOCKER_* exported in this environment"
env | grep -E '^(COMPOSE_|DOCKER_)' | sort || echo "(none)"

# A fresh project dir with base + override (+ layer), busybox, nothing pulled.
fresh() {
  local d="$W/$1"; rm -rf "$d"; mkdir -p "$d"; cd "$d" || exit 1
  cat > docker-compose.yml <<'Y'
services:
  backend:
    image: busybox
    environment: { APP_ENV: prod, KEEP: base }
    ports: ["80:80"]
    volumes: ["./a:/a"]
  gateway:
    image: busybox
    profiles: [edge]
Y
  cat > docker-compose.override.yml <<'Y'
services:
  backend:
    environment: { OVERRIDE: dev }
Y
  cat > app.yml <<'Y'
services:
  pdf:
    image: busybox
  backend:
    environment: { MAILER_DSN: smtp://mailpit:1025 }
Y
}
# Run compose config (unsetting the runner's own COMPOSE_* so every case starts clean),
# then print: project name | services | backend env keys.
cfg() {
  env -u COMPOSE_PROJECT_NAME -u COMPOSE_FILE -u COMPOSE_PROFILES "$@" \
    docker compose config --format json 2>"$W/err" >"$W/out"
  local rc=$?
  if [ $rc -ne 0 ]; then echo "ERROR: $(tr '\n' ' ' <"$W/err" | cut -c1-160)"; return; fi
  local warn=""; grep -qi warn "$W/err" && warn=" [warns: $(grep -ci warn "$W/err")x: $(grep -i warn "$W/err" | head -1 | cut -c1-90)]"
  jq -r '[.name, (.services|keys|join(",")), ((.services.backend.environment // {})|keys|join(","))] | join(" | ")' "$W/out" | tr -d '\n'
  echo "$warn"
}
row() { printf '%-58s %s\n' "$1" "$2"; }

echo "== M13 precedence (project | services | backend env keys)"
fresh p1; row "defaults (dir name, base+override)"              "$(cfg)"
fresh p2; echo COMPOSE_PROJECT_NAME=fromenv > .env
          row ".env COMPOSE_PROJECT_NAME"                         "$(cfg)"
          row ".env + shell COMPOSE_PROJECT_NAME=fromshell"        "$(cfg COMPOSE_PROJECT_NAME=fromshell)"
          row ".env + shell + -p"                                  "$(cfg COMPOSE_PROJECT_NAME=fromshell docker compose -p fromflag config --format json >/dev/null 2>&1; env -u COMPOSE_FILE COMPOSE_PROJECT_NAME=fromshell docker compose -p fromflag config --format json 2>/dev/null | jq -r .name)"
fresh p3; echo COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:app.yml > .env
          row ".env COMPOSE_FILE with layer"                       "$(cfg)"
          row ".env COMPOSE_FILE + shell COMPOSE_FILE (no layer)"  "$(cfg COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml)"
          row ".env COMPOSE_FILE + explicit -f base"               "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose -f docker-compose.yml config --format json 2>/dev/null | jq -r '.services|keys|join(",")')"
fresh p4; echo COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:missing.yml > .env
          row ".env COMPOSE_FILE naming a missing layer"           "$(cfg)"
fresh p5; echo COMPOSE_PROFILES=edge > .env
          row ".env COMPOSE_PROFILES=edge"                         "$(cfg)"
          row ".env edge + shell COMPOSE_PROFILES=other"           "$(cfg COMPOSE_PROFILES=other)"
          row ".env edge + --profile other (replace or add?)"      "$(env -u COMPOSE_PROFILES -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose --profile other config --services 2>&1 | sort | tr '\n' ',')"
fresh p6; mkdir sub; cd sub
          row "bare call from a subdirectory (discovery upward?)"  "$(cfg)"
fresh p7; echo 'COMPOSE_FILE=docker-compose.yml;app.yml' > .env; echo 'COMPOSE_PATH_SEPARATOR=;' >> .env
          row "COMPOSE_PATH_SEPARATOR from .env"                   "$(cfg)"

echo "== M2 on this Compose"
fresh i1; cat > docker-compose.override.yml <<'Y'
include:
  - app.yml
services:
  backend:
    environment: { OVERRIDE: dev }
Y
          row "(b) include in override, layer modifies backend"     "$(cfg)"
fresh i2; printf 'services:\n  pdf:\n    image: busybox\n' > app.yml
          cat > docker-compose.override.yml <<'Y'
include:
  - app.yml
services:
  backend:
    environment: { OVERRIDE: dev }
Y
          row "(b) include in override, layer only adds"            "$(cfg)"
fresh i3; cat > docker-compose.override.yml <<'Y'
include:
  - path: missing.yml
    required: false
services:
  backend:
    environment: { OVERRIDE: dev }
Y
          row "(b) include of a missing file, required: false"      "$(cfg)"
fresh i4; cat > compose.yaml <<'Y'
include:
  - path: [docker-compose.yml, docker-compose.override.yml, app.yml]
Y
          row "(b') compose.yaml include-list, base still present"  "$(cfg)"
fresh i5; mv docker-compose.yml base.yml; mv docker-compose.override.yml dev.yml
          cat > compose.yaml <<'Y'
include:
  - path: [base.yml, dev.yml, app.yml]
Y
          row "(b') compose.yaml include-list, base renamed"        "$(cfg)"
          row "(b') same, explicit -f base.yml (the tools' path)"   "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose -f base.yml config --services 2>&1 | sort | tr '\n' ',')"


echo "== M2b include semantics (who wins on the same key; tags across include)"
fresh j1; cat > docker-compose.yml <<'Y'
services:
  backend:
    image: busybox
    environment: { X: base, ONLYBASE: "1" }
    ports: ["80:80"]
Y
cat > docker-compose.override.yml <<'Y'
include:
  - app.yml
services:
  backend:
    environment: { X: override }
Y
printf 'services:\n  backend:\n    environment: { X: layer }\n' > app.yml
row "same key X in base, override and included layer" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -c .services.backend.environment 2>/dev/null || echo ERROR)"
printf 'services:\n  backend:\n    ports: !reset []\n' > app.yml
row "!reset ports from the included layer" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -c .services.backend.ports 2>/dev/null || echo ERROR)"
printf 'services:\n  backend:\n    image: alpine\n' > app.yml
row "image replaced from the included layer" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -c .services.backend.image 2>/dev/null || echo ERROR)"
printf 'services:\n  pdf:\n    build: ./pdf\n' > app.yml; mkdir -p pdf
row "relative build context in included layer" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -c .services.pdf.build.context 2>/dev/null || echo ERROR)"


echo "== M2c (b') include-list semantics vs -f; (a) from a subdirectory"
fresh k1; rm -f docker-compose.yml docker-compose.override.yml
printf 'services:\n  backend:\n    image: busybox\n    environment: { X: base }\n    ports: ["80:80"]\n' > base.yml
printf 'services:\n  backend:\n    environment: { X: override }\n' > dev.yml
printf 'services:\n  backend:\n    environment: { X: layer }\n    ports: !reset []\n' > app.yml
printf 'include:\n  - path: [base.yml, dev.yml, app.yml]\n' > compose.yaml
q='{env:.services.backend.environment, ports:.services.backend.ports}'
row "(b') include-list: X and !reset ports" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -c "$q" 2>/dev/null || echo ERROR)"
row "-f base -f dev -f app: X and !reset ports" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose -f base.yml -f dev.yml -f app.yml config --format json 2>&1 | jq -c "$q" 2>/dev/null || echo ERROR)"
fresh k2; mkdir backend; echo COMPOSE_FILE=docker-compose.yml:docker-compose.override.yml:app.yml > .env
row "(a) relative COMPOSE_FILE, call from backend/" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --services 2>&1 | tr '\n' ',' | cut -c1-110)"
echo "COMPOSE_FILE=$PWD/docker-compose.yml:$PWD/docker-compose.override.yml:$PWD/app.yml" > .env
row "(a) absolute COMPOSE_FILE, call from backend/" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --services 2>&1 | sort | tr '\n' ',' | cut -c1-110)"
rm .env
row "no COMPOSE_FILE, call from backend/ (today)" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --services 2>&1 | sort | tr '\n' ',' | cut -c1-110)"


echo "== M2d (b') from a subdirectory, with .env interpolation"
fresh k3; rm -f docker-compose.yml docker-compose.override.yml; mkdir backend
printf 'services:\n  backend:\n    image: busybox\n    environment: { V: "${FROMENV:-unset}" }\n' > base.yml
printf 'services:\n  backend:\n    environment: { O: dev }\n' > dev.yml
printf 'services:\n  pdf:\n    image: busybox\n' > app.yml
printf 'include:\n  - path: [base.yml, dev.yml, app.yml]\n' > compose.yaml
echo FROMENV=yes > .env
row "(b') from root: name | services | V" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -r '.name+" | "+(.services|keys|join(","))+" | "+.services.backend.environment.V' 2>/dev/null || echo ERROR)"
row "(b') from backend/: name | services | V" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -r '.name+" | "+(.services|keys|join(","))+" | "+.services.backend.environment.V' 2>/dev/null || echo ERROR)"
echo COMPOSE_PROJECT_NAME=named >> .env
row "(b') from backend/, .env names project" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -r .name 2>/dev/null || echo ERROR)"
fresh k4; mkdir backend; echo COMPOSE_PROJECT_NAME=named > .env
row "today (no layer): from backend/, .env names project" "$(cd backend && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker compose config --format json 2>&1 | jq -r .name 2>/dev/null || echo ERROR)"


echo "== M17 discovery next to compose.yaml (overrides Compose loads by itself)"
b2p() { # an Oliva compose.yaml with an include list; base renamed
  fresh "$1"; mv docker-compose.yml base.yml; mv docker-compose.override.yml dev.yml
  printf 'services:\n  pdf:\n    image: busybox\n  backend:\n    environment: { X: layer }\n' > app.yml
  printf 'include:\n  - path: [base.yml, dev.yml, app.yml]\n' > compose.yaml; }
q2='(.services|keys|join(","))+" | X="+(.services.backend.environment.X // "-")+" | ports="+((.services.backend.ports // [])|length|tostring)'
dc() { env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose "$@" config --format json 2>"$W/e2" | jq -r "$q2" 2>/dev/null || echo "ERROR $(head -c 120 "$W/e2")"; }
wn() { grep -ci 'override files\|Using ' "$W/e2"; }
b2p d1; printf 'services:\n  stale:\n    image: busybox\n' > docker-compose.override.yml
row "leftover docker-compose.override.yml next to compose.yaml" "$(dc) [warn lines: $(wn)]"
b2p d2; printf 'services:\n  mailpit:\n    image: busybox\n  backend:\n    environment: { X: appdev }\n    ports: !reset []\n' > compose.override.yaml
row "compose.override.yaml (app dev): wins over include? !reset?" "$(dc) [warn lines: $(wn)]"
mkdir backend; row "same, from backend/" "$(cd backend && dc)"
row "same, explicit -f compose.yaml (no discovery)" "$(dc -f compose.yaml)"
printf 'services:\n  stale:\n    image: busybox\n' > docker-compose.override.yml
row "both override names present" "$(dc) [warn lines: $(wn)]"

echo "== M18 N1: relative paths from compose/<slot>/dev.yml (two levels down), include vs -f vs bake"
# The layout OD1/OD5 decided: compose.base.yml at the root, one dev file per slot under compose/<slot>/,
# the app's layer at the root, compose.yaml including them. Every relative path below is written as the
# real files will write it: relative to the PROJECT (the root), never to the file's own directory.
slotlayout() {
  local d="$W/$1"; rm -rf "$d"; mkdir -p "$d"; cd "$d" || exit 1
  mkdir -p compose/backend compose/gateway backend/src gateway scripts/oliva pdf
  printf 'FROM busybox\n' > gateway/Dockerfile; printf 'FROM busybox\n' > pdf/Dockerfile
  echo ROOTENV=root > backend.env; echo OPTENV=root > opt.env
  # Decoys: same names next to the slot file. A path resolved against the FILE's directory would find
  # these and report "slotdir" instead of "root"; a missing optional file would vanish silently.
  echo ROOTENV=slotdir > compose/backend/backend.env
  printf 'services:\n  backend:\n    image: busybox\n  gateway:\n    image: busybox\n' > compose.base.yml
  cat > compose/backend/dev.yml <<'Y'
services:
  backend:
    env_file:
      - backend.env
      - path: ./opt.env
        required: false
    volumes:
      - type: bind
        source: ./backend/src
        target: /app/src
        bind: { create_host_path: false }
Y
  cat > compose/gateway/dev.yml <<'Y'
services:
  gateway:
    build:
      context: ./gateway
      dockerfile: Dockerfile
      additional_contexts:
        oliva: ./scripts/oliva
Y
  printf 'services:\n  pdf:\n    build: ./pdf\n' > compose.app.yml
  printf 'include:\n  - path: [compose.base.yml, compose/backend/dev.yml, compose/gateway/dev.yml, compose.app.yml]\n' > compose.yaml
}
# root / slotdir / missing per path; the project dir is $PWD.
qp='[(.services.backend.volumes[0].source // "-"), (.services.backend.environment.ROOTENV // "-"), (.services.backend.environment.OPTENV // "MISSING"), (.services.gateway.build.context // "-"), (.services.gateway.build.additional_contexts.oliva // "-"), (.services.pdf.build.context // "-")] | join(" ")'
norm() { sed "s#$PWD/compose/backend#<slotdir>#g; s#$PWD/compose/gateway#<slotdir>#g; s#$PWD#<root>#g"; }
hdr="bind | env_file ROOTENV | optional env_file | gw context | gw oliva ctx | layer build"
row "(columns)" "$hdr"
slotlayout n1a
row "include list, bare call" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose config --format json 2>"$W/e3" | jq -r "$qp" 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"
row "-f list (the helper's)" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -f compose.base.yml -f compose/backend/dev.yml -f compose/gateway/dev.yml -f compose.app.yml config --format json 2>"$W/e3" | jq -r "$qp" 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"
mkdir -p compose/backend/deeper
row "include list, called from compose/backend/deeper" "$(cd compose/backend/deeper && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose config --format json 2>"$W/e3" | jq -r "$qp" 2>/dev/null | (cd "$W/n1a" && norm) || echo "ERROR $(head -c 150 "$W/e3")")"
row "💥 -f with a slot file FIRST (no base first)" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -f compose/gateway/dev.yml -f compose.base.yml config --format json 2>"$W/e3" | jq -r '.services.gateway.build.context // "-"' 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"
bq='[.target.gateway.context, (.target.gateway.contexts.oliva // "-"), .target.pdf.context] | join(" ")'
row "bake --print -f list: gw ctx | oliva ctx | pdf ctx" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker buildx bake -f compose.base.yml -f compose/backend/dev.yml -f compose/gateway/dev.yml -f compose.app.yml --print gateway pdf 2>"$W/e3" | jq -r "$bq" 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"
row "bake --print -f compose.yaml: same" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker buildx bake -f compose.yaml --print gateway pdf 2>"$W/e3" | jq -r "$bq" 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"
row "bake --print, own discovery: same" "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME docker buildx bake --print gateway pdf 2>"$W/e3" | jq -r "$bq" 2>/dev/null | norm || echo "ERROR $(head -c 150 "$W/e3")")"

echo "== M18 N2: which entry and override names Compose discovers (services listed = what loaded)"
# Each file defines a marker service named after itself; the services listed say which files loaded.
disc() { # $1 label; the files to create follow, each one a name
  local label="$1"; shift
  local d="$W/n2$RANDOM"; mkdir -p "$d/sub"; cd "$d" || exit 1
  printf 'services:\n  base:\n    image: busybox\n' > compose.base.yml
  local f m
  for f in "$@"; do
    m=$(echo "$f" | tr '.-' '__')
    case "$f" in
      compose.yaml|compose.yml) printf 'include:\n  - path: [compose.base.yml]\nservices:\n  %s:\n    image: busybox\n' "$m" > "$f" ;;
      *) printf 'services:\n  %s:\n    image: busybox\n' "$m" > "$f" ;;
    esac
  done
  local r; r=$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose config --services 2>"$W/e4" | sort | tr '\n' ',')
  local rs; rs=$(cd sub && env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose config --services 2>/dev/null | sort | tr '\n' ',')
  local w; w=$(grep -ci 'warn\|multiple\|found' "$W/e4")
  [ -z "$r" ] && r="ERROR $(head -c 100 "$W/e4")"
  row "$label" "root: $r sub/: $rs [warn lines: $w]"
}
disc "compose.yaml + compose.override.yaml"                compose.yaml compose.override.yaml
disc "compose.yaml + compose.override.yml"                 compose.yaml compose.override.yml
disc "compose.yml + compose.override.yml"                  compose.yml compose.override.yml
disc "compose.yml + compose.override.yaml"                 compose.yml compose.override.yaml
disc "compose.yaml + both override extensions"             compose.yaml compose.override.yaml compose.override.yml
disc "compose.yml + both override extensions"              compose.yml compose.override.yml compose.override.yaml
disc "compose.yaml + a stray compose.yml"                  compose.yaml compose.yml
disc "compose.yml + a stray compose.yaml"                  compose.yml compose.yaml
disc "compose.yml + leftover docker-compose.override.yml"  compose.yml docker-compose.override.yml
disc "compose.yml + stray docker-compose.yml"              compose.yml docker-compose.yml

echo "== M20 the double --env-file staging relies on (OD8)"
# .env = production's values, .env.staging = staging's, one checkout. What the staging stack interpolates
# with `--env-file .env --env-file .env.staging`, and what reaches a container through env_file.
envf() {
  local d="$W/$1"; rm -rf "$d"; mkdir -p "$d"; cd "$d" || exit 1
  cat > compose.yaml <<'Y'
services:
  backend:
    image: busybox
    environment:
      BOTH: "${BOTH:-unset}"
      ONLYPROD: "${ONLYPROD:-unset}"
      ONLYSTG: "${ONLYSTG:-unset}"
    env_file: [.env]
  gateway:
    image: busybox
    profiles: [edge]
Y
  printf 'BOTH=prod\nONLYPROD=prod\nFROMFILE=prod\n' > .env
  printf 'BOTH=staging\nONLYSTG=staging\nFROMFILE=staging\n' > .env.staging
}
qe='.name+" | "+(.services|keys|join(","))+" | BOTH="+.services.backend.environment.BOTH+" ONLYPROD="+.services.backend.environment.ONLYPROD+" ONLYSTG="+.services.backend.environment.ONLYSTG+" env_file FROMFILE="+.services.backend.environment.FROMFILE'
de() { # the rc of compose decides, not jq's (jq on empty input exits 0 and prints nothing)
  if env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES "$@" config --format json >"$W/o5" 2>"$W/e5"; then
    jq -r "$qe" "$W/o5"; else echo "ERROR $(tr '\n' ' ' < "$W/e5" | cut -c1-140)"; fi; }
envf e1
row "(columns)" "project | services | interpolated values | via env_file: .env"
row "no --env-file (today's staging)"              "$(de docker compose -p stg)"
row "--env-file .env --env-file .env.staging"      "$(de docker compose -p stg --env-file .env --env-file .env.staging)"
row "--env-file .env.staging --env-file .env (reversed)" "$(de docker compose -p stg --env-file .env.staging --env-file .env)"
row "--env-file .env.staging only"                 "$(de docker compose -p stg --env-file .env.staging)"
row "shell BOTH=shell + both files"                "$(de env BOTH=shell docker compose -p stg --env-file .env --env-file .env.staging)"
echo COMPOSE_PROFILES=edge >> .env.staging
row "COMPOSE_PROFILES=edge in .env.staging only"   "$(de docker compose -p stg --env-file .env --env-file .env.staging)"
echo COMPOSE_PROJECT_NAME=fromstg >> .env.staging
row "COMPOSE_PROJECT_NAME in .env.staging, with -p" "$(de docker compose -p stg --env-file .env --env-file .env.staging)"
row "COMPOSE_PROJECT_NAME in .env.staging, no -p"   "$(de docker compose --env-file .env --env-file .env.staging)"
row "--env-file naming a missing file"             "$(de docker compose -p stg --env-file .env --env-file missing.env)"
row "--env-file in the help (wording)"             "$(docker compose --help 2>&1 | grep -i -- '--env-file' | tr -s ' ' | cut -c1-110)"

echo "== M21 discovery turned off by -f or COMPOSE_FILE (N2: the helper names compose.override.yml)"
d="$W/m21"; rm -rf "$d"; mkdir -p "$d"; cd "$d" || exit 1
printf 'services:\n  base: {image: busybox}\n' > compose.base.yml
printf 'services:\n  layer: {image: busybox}\n' > compose.app.yml
printf 'include:\n  - path: [compose.base.yml, compose.app.yml]\n' > compose.yaml
printf 'services:\n  devonly: {image: busybox}\n' > compose.override.yml
sv() { env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES "$@" config --services 2>&1 | sort | tr '\n' ' '; }
row "bare (discovery)"                              "$(sv docker compose -p m21)"
row "-f compose.yaml"                               "$(sv docker compose -p m21 -f compose.yaml)"
row "-f compose.yaml -f compose.override.yml"       "$(sv docker compose -p m21 -f compose.yaml -f compose.override.yml)"
row "COMPOSE_FILE=compose.yaml"                     "$(sv env COMPOSE_FILE=compose.yaml docker compose -p m21)"
mkdir -p sub; cd sub || exit 1
row "bare, from a subdirectory"                     "$(sv docker compose -p m21)"
cd "$W" || exit 1

echo "== M3 on this Compose (layer last, one key at a time)"
m3() { # $1 label, $2 layer yaml, $3 jq on the resolved config
  fresh "m3$RANDOM"; printf '%s\n' "$2" > app.yml
  local r; r=$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -f docker-compose.yml -f app.yml config --format json 2>&1) \
    && row "$1" "$(jq -c "$3" <<<"$r")" || row "$1" "ERROR: $(echo "$r" | tr '\n' ' ' | cut -c1-120)"
}
m3 "environment APP_ENV: dev"        'services: {backend: {environment: {APP_ENV: dev}}}'           '.services.backend.environment'
m3 "ports 8080:80"                   'services: {backend: {ports: ["8080:80"]}}'                    '[.services.backend.ports[]|.published]'
m3 "volumes ./b:/b"                  'services: {backend: {volumes: ["./b:/b"]}}'                   '[.services.backend.volumes[]|.target]'
m3 "volumes same target ./c:/a"      'services: {backend: {volumes: ["./c:/a"]}}'                   '[.services.backend.volumes[]|.source|split("/")|last]'
m3 "image alpine"                    'services: {backend: {image: alpine}}'                         '.services.backend.image'
m3 "profiles [never]"                'services: {backend: {profiles: [never]}}'                     '.services|keys'
m3 "ports !reset []"                 'services: {backend: {ports: !reset []}}'                      '.services.backend.ports'
m3 "environment !override"           'services: {backend: {environment: !override {X: "1"}}}'       '.services.backend.environment'
echo "== step 3: env_file in config (layer-guard reads the layer's text for it; this shows why, per version)"
d="$W/ef"; rm -rf "$d"; mkdir -p "$d"; cd "$d" || exit 1
printf 'EFMARK=from-env-file\n' > x.env
printf 'services:\n  base: {image: busybox}\n' > compose.base.yml
printf 'include:\n  - path: [compose.base.yml, compose.app.yml]\n' > compose.yaml
ef() {  # ef <label> <compose.app.yml>: env_file key in yaml | in json | in --no-normalize | marker in environment
  printf '%s\n' "$2" > compose.app.yml
  local y j n
  y="$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -p ef config 2>"$W/eef")" || { row "$1" "ERROR $(head -c 140 "$W/eef")"; return; }
  j="$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -p ef config --format json 2>/dev/null)"
  n="$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -p ef config --no-normalize 2>/dev/null)"
  row "$1" "yaml key: $(grep -c env_file <<< "$y") | json key: $(grep -c env_file <<< "$j") | --no-normalize key: $(grep -c env_file <<< "$n") | marker in environment: $(jq -r '[.services[].environment.EFMARK // empty] | join(",")' <<< "$j")"
}
ef "list form, via include"          'services: {x: {image: busybox, env_file: [x.env]}}'
ef "string form, via include"        'services: {x: {image: busybox, env_file: x.env}}'
ef "long form, required: false"      'services: {x: {image: busybox, env_file: [{path: x.env, required: false}]}}'
ef "long form, missing, required: false" 'services: {x: {image: busybox, env_file: [{path: nope.env, required: false}]}}'
ef "on the base service (a merge)"   'services: {base: {env_file: [x.env]}}'
row "-f list instead of include"     "$(env -u COMPOSE_FILE -u COMPOSE_PROJECT_NAME -u COMPOSE_PROFILES docker compose -p ef -f compose.base.yml -f compose.app.yml config 2>&1 | grep -c env_file) env_file key(s) in yaml"
echo "== done"
