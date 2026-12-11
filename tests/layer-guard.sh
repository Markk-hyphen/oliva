#!/usr/bin/env bash
#
# The layer guard (scripts/lib/layer-guard.sh; E-backend-slot runbook D, step 3), static: every rule of
# OD3, OD4, OD7, OD8 on compose.app.yml and on compose.override.yml, each 💥 alone and restored after,
# each checked for its reason (not just a red exit); an empty layer silent; the M14 clean layer reported;
# the flattener on what Compose prints; layer-data.txt complete; X31's invariant (every long-running
# service of Oliva's has a healthcheck). Apps born in clones of this checkout cut like `release`.
# No container is started (images are built or pulled only when a case needs one on the host).
#
#   tests/layer-guard.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
# A COMPOSE_* exported by the caller (CI's workflow exports COMPOSE_PROJECT_NAME for every job) changes what the
# stacks resolve: on 2.26.0 it wins over -p when interpolating ${COMPOSE_PROJECT_NAME} (measured in step 7's
# first branch run). This suite's apps are named by their -p only.
unset COMPOSE_PROJECT_NAME COMPOSE_FILE COMPOSE_PROFILES OLIVA_STACK
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; sed 's/^/         | /' "$OUT" 2>/dev/null | sed -n '1,12p'; fi; }

# Not named `cut`: the libraries sourced below call coreutils cut.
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

OUT="$WORK/out"
# lg <dir> <mode> <stack> [-p NAME]: the guard in the app; output in $OUT, exit code in RC
lg() { local d="$1"; shift; ( cd "$d" && source scripts/lib/layer-guard.sh && layer_guard "$@" ) > "$OUT" 2>&1; RC=$?; }
has() { grep -qF -- "$1" "$OUT"; }
# layer <dir> <compose.app.yml content> [compose.override.yml content]: writes the app's files (restore: reset)
layer() { printf '%s\n' "$2" > "$1/compose.app.yml"; if [[ $# -ge 3 ]]; then printf '%s\n' "$3" > "$1/compose.override.yml"; else rm -f "$1/compose.override.yml"; fi; }
reset() { cp "$1/compose.app.yml.orig" "$1/compose.app.yml"; rm -f "$1/compose.override.yml"; cp "$1/env.manifest.orig" "$1/env.manifest"; }

d="$(cutapp default)"; ( cd "$d" && ./oliva init "Layer App" >/dev/null 2>&1 )
c="$(cutapp custom)";  ( cd "$c" && ./oliva init "Layer Custom" --backend=custom >/dev/null 2>&1 )
for a in "$d" "$c"; do
  cp "$a/.env.staging.example" "$a/.env.staging"
  sed -i "s|^DATABASE_URL=.*|DATABASE_URL=postgresql://app_user:s3cr3t-not-public@postgres:5432/app_db|" "$a/.env.staging"
  mkdir -p "$a/pdf" && printf 'FROM busybox:1.36\nCMD ["sleep", "infinity"]\n' > "$a/pdf/Dockerfile"
  cp "$a/compose.app.yml" "$a/compose.app.yml.orig"; cp "$a/env.manifest" "$a/env.manifest.orig"
done
P="$(basename "$d")"   # the dev project name (the directory)
docker image inspect busybox:1.36 >/dev/null 2>&1 || docker pull -q busybox:1.36 >/dev/null

# A clean layer (M14's): a service built here, one pulled, the app's variable on the backend, a new
# volume target, depends_on, a label. busybox has no HEALTHCHECK: both declare one in compose.
CLEAN='services:
  pdf:
    build: ./pdf
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: ["CMD", "true"], interval: 10s }
  mail:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: ["CMD", "true"] }
  backend:
    environment:
      MAILER_DSN: smtp://mail:1025
    volumes:
      - pdfshare:/app/var/pdf
    depends_on:
      mail: { condition: service_started }
    labels:
      com.example.layer: "yes"
volumes:
  pdfshare: {}'

echo "── G: an empty layer, the clean layer"
for s in dev prod shared staging; do
  pp=(); [[ $s == staging ]] && pp=(-p layerapp-staging); [[ $s == shared ]] && pp=(-p layerapp)
  lg "$d" verify $s "${pp[@]}"
  check "G0 empty layer, $s: rc 0 and nothing printed" '(( RC == 0 )) && [[ ! -s "$OUT" ]]'
done
lg "$d" doctor dev; check "G0 empty layer: doctor prints nothing" '(( RC == 0 )) && [[ ! -s "$OUT" ]]'

layer "$d" "$CLEAN"; echo 'MAILER_DSN backend plain -' >> "$d/env.manifest"
lg "$d" verify prod
check "G1 clean layer, prod: rc 0" '(( RC == 0 ))'
check "G1 the header counts 2 added, 1 of Oliva's modified" 'has ">> layer (compose.app.yml, prod): 2 service(s) added, 1 of Oliva'"'"'s modified"'
check "G1 + mail  busybox:1.36  networks: app_network  healthcheck" 'has "   + mail  busybox:1.36  networks: app_network  healthcheck"'
check "G1 + pdf  built here ($P-pdf:prod)... no: -p absent, project is the dir" 'grep -qE "^   \+ pdf  built here \([a-z0-9-]+-pdf:prod\)  networks: app_network  healthcheck$" "$OUT"'
check "G1 ~ backend  depends_on, environment, labels, volumes (keys only)" 'has "   ~ backend  depends_on: mail; environment: MAILER_DSN; labels: com.example.layer; volumes: /app/var/pdf"'
check "G1 no value printed (smtp://mail:1025 absent)" '! has "smtp://"'
lg "$d" verify dev
check "G1 clean layer, dev: rc 0, image tag :dev" '(( RC == 0 )) && grep -qE "pdf  built here \([a-z0-9-]+-pdf:dev\)" "$OUT"'
lg "$d" verify staging -p layerapp-staging
check "G1 clean layer, staging: rc 0, image layerapp-staging-pdf:staging" '(( RC == 0 )) && has "built here (layerapp-staging-pdf:staging)"'
lg "$d" doctor dev
check "G1 doctor: one line, the summary" '(( RC == 0 )) && [[ "$(wc -l < "$OUT")" -eq 1 ]] && has "   layer  2 added (mail, pdf), backend modified (depends_on: mail; environment: MAILER_DSN; labels: com.example.layer; volumes: /app/var/pdf)"'
lg "$c" verify prod
check "G1 custom app: the guard works there (empty layer: silent)" '(( RC == 0 )) && [[ ! -s "$OUT" ]]'
layer "$c" "$CLEAN"; echo 'MAILER_DSN backend plain -' >> "$c/env.manifest"; lg "$c" verify prod
check "G1 custom app: the clean layer passes" '(( RC == 0 )) && has "2 service(s) added, 1 of Oliva"'
reset "$c"; reset "$d"

echo "── A: announced, not refused"
layer "$d" 'services:
  w:
    image: busybox:1.36
    networks: [app_network]
    ports: ["8089:80"]
    volumes: ["./data:/data"]'
mkdir -p "$d/data"; lg "$d" verify prod
check "A1 no restart policy and no healthcheck: announced" '(( RC == 0 )) && has "w: no restart policy and no healthcheck: a crash after it started leaves it down"'
check "A2 a published host port: announced" 'has "w: publishes host port(s) 8089"'
check "A3 a writable bind of the checkout, prod: announced (a staging deploy will refuse it)" 'has "w: writes into the checkout (data → /data): a staging deploy will refuse it"'
reset "$d"

echo "── R: refused in compose.app.yml (each alone, each for its reason)"
# refuse <id> <stack> <needle> <compose.app.yml>: rc 1 and the reason's text
refuse() {
  local id="$1" st="$2" needle="$3"; local -a pp=()
  [[ $st == staging ]] && pp=(-p layerapp-staging); [[ $st == shared ]] && pp=(-p layerapp)
  layer "$d" "$4"; lg "$d" verify "$st" "${pp[@]}"
  check "$id 💥 ($st)" '(( RC == 1 )) && has "$needle"'
  reset "$d"
}
SVC='  x:
    image: busybox:1.36
    networks: [app_network]'
refuse R1 prod "x: container_name in compose.app.yml: global to the Docker daemon" "services:
$SVC
    container_name: fixed-name"
refuse R2 prod "x: network_mode in compose.app.yml takes it out of the app's network" 'services:
  x:
    image: busybox:1.36
    network_mode: host'
# (a one-letter volume, "v:/v", is a Windows drive path to Compose: not a named volume)
refuse R3 prod 'volume "vol": name: fixedv in compose.app.yml: global to the Docker daemon' "services:
$SVC
    volumes:
      - vol:/v
volumes:
  vol: { name: fixedv }"
refuse R4 prod 'network "n": name: fixedn in compose.app.yml' 'services:
  x:
    image: busybox:1.36
    networks: [app_network, n]
networks:
  n: { name: fixedn }'
refuse R5 prod 'network "n": external in compose.app.yml' 'services:
  x:
    image: busybox:1.36
    networks: [app_network, n]
networks:
  n: { external: true, name: somebodyelse }'
refuse R6 prod "x: not on app_network in compose.app.yml" 'services:
  x:
    image: busybox:1.36'
refuse R7 shared "x: on proxy_net/data_net in compose.app.yml" 'services:
  x:
    image: busybox:1.36
    networks: [app_network, proxy_net]'
refuse R8 shared "x: on proxy_net/data_net in compose.app.yml" 'services:
  x:
    image: busybox:1.36
    networks: [app_network, data_net]'
refuse R9 prod "postgres: a reserved name" 'services:
  postgres:
    image: busybox:1.36
    networks: [app_network]'
refuse R10 prod "pdf: builds with no image: in compose.app.yml" 'services:
  pdf:
    build: ./pdf
    networks: [app_network]'
refuse R11 prod "pdf: builds with image: alpine:3.20 in compose.app.yml" 'services:
  pdf:
    build: ./pdf
    image: alpine:3.20
    networks: [app_network]'
refuse R12 prod "pdf: builds with image: " 'services:
  pdf:
    build: ./pdf
    image: ${COMPOSE_PROJECT_NAME}-pdf:prod
    networks: [app_network]'
refuse R13 prod "x: restart: unless-stopped with no healthcheck in compose.app.yml: a crash loop passes up --wait as Healthy" "services:
$SVC
    restart: unless-stopped"
refuse R14 prod "x: restart: always with healthcheck disabled" "services:
$SVC
    restart: always
    healthcheck: { disable: true }"
refuse R15 staging "compose.app.yml:5: env_file: a service of the layer would receive a whole file" "services:
$SVC
    env_file: [.env.staging]"
# Every way the file can be written: the rule reads the text (config folds env_file into environment).
refuse "R15 string form" staging "compose.app.yml:5: env_file: a service of the layer would receive a whole file" "services:
$SVC
    env_file: .env.staging"
refuse "R15 long form" staging "compose.app.yml:5: env_file: a service of the layer would receive a whole file" "services:
$SVC
    env_file:
      - path: .env.staging
        required: false"
refuse "R15 flow mapping" staging "compose.app.yml:2: env_file: a service of the layer would receive a whole file" "services:
  x: { image: busybox:1.36, networks: [app_network], env_file: .env.staging }"
refuse "R15 on one of Oliva's services" prod "compose.app.yml:3: env_file: a service of the layer would receive a whole file" "services:
  backend:
    env_file: [.env.frontend]"
refuse R16 prod "!reset/!override undo Oliva's settings" 'services:
  backend:
    ports: !reset []'
refuse R17 prod "!reset/!override undo Oliva's settings" 'services:
  backend:
    environment: !override
      MAILER_DSN: x'
refuse R18 prod "backend: compose.app.yml sets APP_ENV, one of Oliva's variables" 'services:
  backend:
    environment:
      APP_ENV: dev'
refuse R19 prod "backend: compose.app.yml sets MAILER_DSN, which the app's env.manifest does not declare" 'services:
  backend:
    environment:
      MAILER_DSN: smtp://mail:1025'
echo 'APP_ENV backend plain -' >> "$d/env.manifest"
layer "$d" 'services:
  backend:
    environment:
      APP_ENV: dev'; lg "$d" verify prod
check "R20 💥 declaring APP_ENV in the app's manifest does not widen the allowlist" '(( RC == 1 )) && has "sets APP_ENV, one of Oliva'"'"'s variables"'
reset "$d"
refuse R21 prod "backend: compose.app.yml replaces Oliva's mount on /app/config/jwt" 'services:
  backend:
    volumes:
      - ./elsewhere:/app/config/jwt:ro'
for k in "ports: [\"8081:80\"]" "image: alpine:3.20" "command: [\"sleep\", \"1\"]" "entrypoint: [\"sh\"]" "user: \"0\"" "profiles: [never]" "healthcheck: { disable: true }" "stop_signal: SIGKILL" "pids_limit: 10" "privileged: true"; do
  key="${k%%:*}"
  case "$key" in
    image) needle="backend: compose.app.yml changes image" ;;
    *) needle="backend: compose.app.yml changes $key on Oliva's service" ;;
  esac
  refuse "R22 backend $key" prod "$needle" "services:
  backend:
    $k"
done
refuse R23 prod "backend: compose.app.yml changes networks on Oliva's service" 'services:
  backend:
    networks: [app_network, extra]
networks:
  extra: {}'
refuse R24 prod "backend: compose.app.yml changes Oliva's depends_on entry migrate" 'services:
  backend:
    depends_on:
      migrate: { condition: service_started }'
mkdir -p "$d/data"
refuse R25 staging "x: a writable bind of the checkout (data → /data) in compose.app.yml: production and staging" "services:
$SVC
    volumes: [\"./data:/data\"]"
refuse R27 prod "backend: container_name on Oliva's service" 'services:
  backend:
    container_name: mybackend'
layer "$d" 'services:
  x: [broken'; lg "$d" verify prod
check "R28 💥 an unresolvable layer: rc 1, names compose.app.yml (method 5d)" '(( RC == 1 )) && has "!! layer: compose.app.yml does not resolve in the prod stack"'
reset "$d"
layer "$d" 'services:
  x:
    image: oliva-layer-test-nohere:1
    networks: [app_network]
    restart: unless-stopped'; lg "$d" deploy prod
check "R29 💥 deploy: an image not on the host after build and pull is an error (its healthcheck unknown)" '(( RC == 1 )) && has "its image oliva-layer-test-nohere:1 is not on this host after build and pull"'
lg "$d" verify prod
check "R29 verify: the same is a warning, not a failure" '(( RC == 0 )) && has "healthcheck not checked: oliva-layer-test-nohere:1 is not on this host yet"'
reset "$d"

echo "── O: compose.override.yml (dev only): relaxed, except isolation and image: on a building service"
# dev <id> <expect rc> <needle> <override content>
dev() {
  local want="$2" needle="$3"
  layer "$d" "$(cat "$d/compose.app.yml.orig")" "$4"; lg "$d" verify dev
  check "$1 (rc $want)" '(( RC == want )) && has "$needle"'
  reset "$d"
}
dev O1 0 ">> layer (compose.override.yml, dev only): 0 service(s) added, 1 of Oliva's modified" 'services:
  backend:
    ports: ["8081:80"]
    command: ["frankenphp", "run"]
    environment:
      NOT_DECLARED_ANYWHERE: "1"'
dev O2 0 "compose.override.yml:4: env_file (dev only: allowed" 'services:
  mailpit:
    image: busybox:1.36
    env_file: [.env]
    networks: [app_network]'
dev O3 0 "x: restart: unless-stopped with no healthcheck (dev only" "services:
$SVC
    restart: unless-stopped"
dev O4 1 "x: container_name in compose.override.yml" "services:
$SVC
    container_name: fixed-name"
dev O5 1 "backend: image: on Oliva's building service in compose.override.yml" 'services:
  backend:
    image: alpine:3.20'
dev O6 1 "pdf: builds with no image: in compose.override.yml" 'services:
  pdf:
    build: ./pdf
    networks: [app_network]'
dev O7 0 "x: not on app_network (dev only" 'services:
  x:
    image: busybox:1.36'
dev O8 1 "x: on proxy_net/data_net in compose.override.yml" 'services:
  x:
    image: busybox:1.36
    networks: [app_network, proxy_net]
networks:
  proxy_net: { external: true }'
dev O9 0 "compose.override.yml:3: !reset/!override (dev only: allowed)" 'services:
  backend:
    ports: !reset []'

echo "── F: the flattener and the facts"
F="$WORK/flat"
( cd "$d" && source scripts/lib/layer-guard.sh
  a=$'services:\n  backend:\n    environment:\n      MULTI: |-\n        line one\n        line two\n      PLAIN: "a: b"\n    labels:\n      a.b.c: "1"\n'
  b=$'services:\n  backend:\n    environment:\n      MULTI: |-\n        line one\n        line TWO\n      PLAIN: "a: b"\n    labels:\n      a.b.c: "1"\n'
  _lg_facts <(_lg_flatten <<< "$a") <(_lg_flatten <<< "$b") ) > "$F" 2>&1
check "F1 💥 a change inside a block scalar is a change (ENV backend MULTI changed)" 'grep -qx "ENV	backend	MULTI	changed" "$F" && ! grep -q "PLAIN" "$F"'
check "F2 no value in the facts (line TWO absent)" '! grep -q "TWO" "$F"'
( cd "$d" && source scripts/lib/layer-guard.sh && docker compose config 2>/dev/null | _lg_flatten ) > "$F.dev"
for A in mawk busybox; do
  command -v "$A" >/dev/null || { bad "F3 $A not installed here"; continue; }
  mkdir -p "$WORK/awk-$A"; if [[ $A == busybox ]]; then ln -sf "$(command -v busybox)" "$WORK/awk-$A/awk"; else ln -sf "$(command -v mawk)" "$WORK/awk-$A/awk"; fi
  ( cd "$d" && PATH="$WORK/awk-$A:$PATH" bash -c 'source scripts/lib/layer-guard.sh && docker compose config 2>/dev/null | _lg_flatten' ) > "$F.$A"
  check "F3 $A flattens the dev config exactly as the default awk" 'cmp -s "$F.dev" "$F.$A" && [[ -s "$F.dev" ]]'
done

echo "── D: layer-data.txt is complete; X31's invariant"
missing="$( cd "$SRC" && source scripts/lib/layer-guard.sh && comm -23 \
  <(grep -hoE '^[A-Z_][A-Z0-9_]*=' .env.example .env.backend .env.frontend .env.staging.example 2>/dev/null | tr -d = | sort -u) \
  <(_lg_oliva_vars) )"
OUT="$WORK/missing"; printf '%s\n' "$missing" > "$OUT"
check "D1 every variable of Oliva's tracked env files is one of Oliva's variables (layer-data.txt)" '[[ -z "$missing" ]]'
# X31: every long-running service of Oliva's, in dev and production with every profile, has a healthcheck,
# in compose or in the image it runs (the stage it builds, or the image it pulls).
hc_scan() {   # hc_scan <app dir> → the services with no healthcheck, " dev:svc prod:svc"
local d="$1" hc_missing="" s cfg svc restart hc ctx target img found base
for s in dev prod; do
  cfg="$( cd "$d" && source scripts/lib/compose-files.sh && oliva_compose_views "$s" && "${OLIVA_VIEW_OLIVA[@]}" --profile '*' config 2>/dev/null )"
  while IFS='|' read -r svc restart hc ctx target img; do
    [[ "$restart" == '"no"' || "$restart" == no ]] && continue
    [[ "$hc" == yes ]] && continue
    if [[ -n "$ctx" ]]; then
      found="$(awk -v t="$target" '
        /^FROM /{ n++; stg = ($3 == "AS" || $3 == "as") ? $4 : "#" n; par[stg] = $2; cur = stg; next }
        /^HEALTHCHECK/ && !/NONE/ { has[cur] = 1 }
        END { s = (t != "") ? t : cur; while (s != "") { if (has[s]) { print "yes"; exit } s = (s in par) ? par[s] : "" }
              print "base:" last }
        { last = "" }' "$ctx/Dockerfile")"
      if [[ "$found" != yes ]]; then
        base="$(awk -v t="$target" '/^FROM /{ n++; stg = ($3 == "AS" || $3 == "as") ? $4 : "#" n; par[stg] = $2; cur = stg } END { s = (t != "") ? t : cur; while (s in par) s = par[s]; print s }' "$ctx/Dockerfile")"
        docker image inspect "$base" >/dev/null 2>&1 || docker pull -q "$base" >/dev/null 2>&1
        [[ "$(docker image inspect -f '{{if .Config.Healthcheck}}y{{end}}' "$base" 2>/dev/null)" == y ]] || hc_missing+=" $s:$svc"
      fi
    elif [[ -n "$img" ]]; then
      docker image inspect "$img" >/dev/null 2>&1 || docker pull -q "$img" >/dev/null 2>&1
      [[ "$(docker image inspect -f '{{if .Config.Healthcheck}}y{{end}}' "$img" 2>/dev/null)" == y ]] || hc_missing+=" $s:$svc"
    else hc_missing+=" $s:$svc(?)"; fi
  done <<< "$(awk '
    /^services:/ { s = 1; next } /^[^ ]/ { s = 0 }
    s && /^  [^ ]/ { if (svc != "") print svc "|" r "|" hc "|" ctx "|" tg "|" img; svc = $1; sub(/:$/, "", svc); r = ""; hc = ""; ctx = ""; tg = ""; img = ""; b = ""; next }
    s && /^    restart:/ { r = $2 }
    s && /^    healthcheck:/ { hc = "yes"; b = "hc"; next }
    s && b == "hc" && /^      disable: true/ { hc = "" }
    s && /^    build:/ { b = "build"; next }
    s && b == "build" && /^      context:/ { ctx = $2 }
    s && b == "build" && /^      target:/ { tg = $2 }
    s && /^    image:/ { img = $2 }
    s && /^    [^ ]/ && !/^    (healthcheck|build):/ { b = "" }
    END { if (svc != "") print svc "|" r "|" hc "|" ctx "|" tg "|" img }' <<< "$cfg")"
done
echo "$hc_missing"
}
hc_missing="$(hc_scan "$d")"; OUT="$WORK/hc"; echo "$hc_missing" > "$OUT"
check "D2 X31: every long-running Oliva service has a healthcheck (dev and prod, every profile)" '[[ -z "${hc_missing// /}" ]]'
# 💥 the frontend without its HEALTHCHECK lines (1.13.2's state): the invariant names it in both stacks
sed -i '/^HEALTHCHECK/,+1d' "$d/frontend/Dockerfile"
hc_missing="$(hc_scan "$d")"; echo "$hc_missing" > "$OUT"
check "D2 💥 the frontend without HEALTHCHECK: named in dev and prod, nothing else" '[[ "$hc_missing" == " dev:frontend prod:frontend" ]]'
( cd "$d" && git checkout -q -- frontend/Dockerfile )

echo "── B8 a key on a service of an absent slot (scaffolding): refused naming the slot, never a half service"
fe="$(cutapp fe)"; ( cd "$fe" && ./oliva init "Layer FE" --backend=absent --database=absent --queue=absent --realtime=absent --scheduler=absent >/dev/null 2>&1 )
nq="$(cutapp nq)"; ( cd "$nq" && ./oliva init "Layer NQ" --queue=absent >/dev/null 2>&1 )
PDF='  pdf:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: ["CMD", "true"], interval: 10s }'
nohalf() { ! has "has neither an image" && ! has "depends on undefined service"; }   # Compose's words never reach the user
for st in dev prod; do
  layer "$fe" "services:
$PDF
  backend:
    depends_on: { pdf: { condition: service_healthy } }"
  lg "$fe" verify "$st" -p lgfe
  check "B8 💥 $st: backend: depends_on: pdf with the backend absent → refused, naming the slot and the birth" \
    '(( RC )) && has "backend: a key on it in compose.app.yml" && has "the backend is absent" && has "./oliva init --backend=" && nohalf'
  layer "$fe" "services:
$PDF
    depends_on: [backend]"
  lg "$fe" verify "$st" -p lgfe
  check "B8 💥 $st: an app service depending on the absent backend → refused, naming the slot" '(( RC )) && has "backend: named in a depends_on in compose.app.yml" && has "the backend is absent" && nohalf'
done
layer "$fe" "services:
  backend:
    image: busybox:1.36
    command: [\"sleep\", \"infinity\"]
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: [\"CMD\", \"true\"] }"
lg "$fe" verify prod -p lgfe
check "B8 💥 a whole service named backend with the backend absent (green before B8: the slot replaced through the layer) → refused" \
  '(( RC )) && has "backend: a service of that name in compose.app.yml" && has "the backend is absent"'
layer "$fe" "services:
$PDF" "services:
  backend:
    environment: { X: \"1\" }"
lg "$fe" verify dev -p lgfe
check "B8 💥 the same in compose.override.yml (dev only): refused too, naming that file" '(( RC )) && has "backend: a key on it in compose.override.yml" && nohalf'
layer "$nq" "services:
  worker:
    environment: { APP_X: \"1\" }"
lg "$nq" verify prod -p lgnq
check "B8 💥 worker with the queue absent (its own slot present): refused, naming the queue and ./oliva slot" \
  '(( RC )) && has "worker: a key on it" && has "a slot it needs is absent (absent here: queue)" && has "./oliva slot queue default" && nohalf'
layer "$nq" "services:
  rabbitmq:
    environment: { APP_X: \"1\" }"
lg "$nq" verify prod -p lgnq
check "B8 💥 rabbitmq with the queue absent: refused, the queue named" '(( RC )) && has "rabbitmq: a key on it" && has "the queue is absent" && nohalf'
layer "$fe" "services:
$PDF"
lg "$fe" verify prod -p lgfe
check "B8 control: a service of the app's own in the frontend-only app passes" '(( RC == 0 )) && has "+ pdf"'
layer "$fe" "services:
  pdf:
    image: busybox:1.36
    depends_on: [nothere]"
lg "$fe" verify prod -p lgfe
check "B8 control: a depends_on on a name that is not Oliva's keeps Compose's own error" '(( RC )) && has "depends on undefined service \"nothere\"" && ! has "one of Oliva'"'"'s services"'

echo
if (( FAILS )); then echo "layer-guard: $FAILS assertion(s) FAILED (workdir kept: $WORK)"; exit 1; fi
echo "layer-guard: every assertion held"
rm -rf "$WORK"
