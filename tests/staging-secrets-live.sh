#!/usr/bin/env bash
#
# Phase D step 6 of E-backend-slot, live, in the shared-infra simulation (gotcha 35): production and staging
# of one app deployed by the real scripts (deploy.sh, deploy-staging.sh), then
#   K  a JWT signed by staging's backend (its mounted private key, its passphrase) is REJECTED by production's
#      public key, and accepted by staging's; a production token is accepted by production (positive control)
#   H  a Mercure publish signed with staging's key is refused by production's hub, and the reverse
#   X  X35 with the real stacks up: production and its staging side by side are green; another project's
#      container answering a layer service's name on data_net stops deploy.sh before `down`
#   L  💥 before `down`, the running stack still serving: staging on production's APP_SECRET; staging's pair a
#      copy of production's
# Infra's postgres runs as the Compose project `infra` (decision S5). Everything is removed at the end.
#
#   tests/staging-secrets-live.sh [workdir]     (~10 min: two builds)
#
# ⚠ deploy.sh deletes *.md and docs/ of the checkout it runs in: it runs in a clone, never in ~/oliva.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset CI COMPOSE_PROFILES COMPOSE_FILE COMPOSE_PROJECT_NAME
APP=stgsec
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
OUT="$WORK/out"
check() { if eval "$2"; then ok "$1"; else bad "$1"; sed 's/^/         | /' "$OUT" 2>/dev/null | sed -n '1,16p'; fi; }
has() { grep -qF -- "$1" "$OUT"; }
getv() { sed -nE "s/^$2=//p" "$1" | tail -1; }
setv() { # awk, not sed: a value may hold the delimiter (a regex with |)
  local t; t="$(mktemp)"; awk -v n="$2" -v v="$3" 'index($0, n "=") == 1 { if (!d) print n "=" v; d = 1; next } { print } END { if (!d) print n "=" v }' "$1" > "$t" && cat "$t" > "$1"; rm -f "$t"; }

d="$WORK/$APP"
created_nets=""
cleanup() {
  cd "$WORK" || return
  for p in "$APP" "$APP-staging"; do
    [[ -d "$d" ]] && ( cd "$d" && source scripts/lib/compose-files.sh 2>/dev/null \
      && { [[ "$p" == *-staging ]] && oliva_compose staging -p "$p" || oliva_compose shared -p "$p"; } \
      && "${OLIVA_COMPOSE[@]}" --profile '*' down -v -t 3 --remove-orphans ) >/dev/null 2>&1
  done
  for p in infra intruder; do docker compose -p "$p" -f "$WORK/$p.yml" down -v -t 0 >/dev/null 2>&1; done
  for n in $created_nets; do docker network rm "$n" >/dev/null 2>&1; done
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "^$APP(-staging)?-" | xargs -r docker rmi -f >/dev/null 2>&1
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

git clone -q "$SRC" "$d"
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$d" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$d" )
( cd "$d" && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm cut \
  && ./oliva init "Stg Sec" >/dev/null 2>&1 ) || { echo "cannot birth the app"; exit 1; }

echo "── the simulation: proxy_net, data_net, infra's postgres (project infra)"
for n in proxy_net data_net; do docker network inspect "$n" >/dev/null 2>&1 || { docker network create "$n" >/dev/null; created_nets+=" $n"; }; done
PGV="$(getv "$d/.env.example" POSTGRES_VERSION)"
cat > "$WORK/infra.yml" <<Y
services:
  postgres:
    image: pgvector/pgvector:pg${PGV:-15}
    environment: { POSTGRES_USER: infra, POSTGRES_PASSWORD: Infra-Super-Pass-5e1d, POSTGRES_DB: postgres }
    networks: [data_net]
    healthcheck: { test: ["CMD", "pg_isready", "-U", "infra"], interval: 2s, retries: 30 }
networks:
  data_net: { external: true }
Y
docker compose -p infra -f "$WORK/infra.yml" up -d --wait >/dev/null 2>&1 || { echo "infra did not start"; exit 1; }
for db in prod stg; do
  # One statement per call: CREATE DATABASE cannot run inside the transaction a multi-statement -c opens.
  for sql in "CREATE USER ${db}_user PASSWORD '${db^}-Db-Pass-0a1b2c3d4e'" "CREATE DATABASE ${db}_db OWNER ${db}_user"; do
    docker compose -p infra -f "$WORK/infra.yml" exec -T postgres psql -U infra -d postgres -qc "$sql" >/dev/null || { echo "infra: $sql failed"; exit 1; }
  done
  docker compose -p infra -f "$WORK/infra.yml" exec -T postgres psql -U infra -d ${db}_db -qc "CREATE EXTENSION IF NOT EXISTS vector" >/dev/null || { echo "infra: vector failed"; exit 1; }
done

setv "$d/.env" DATABASE_URL "postgresql://prod_user:Prod-Db-Pass-0a1b2c3d4e@postgres:5432/prod_db"
setv "$d/.env" COMPOSE_PROFILES "realtime,realtime-relay"
setv "$d/.env" SYMFONY_TRUSTED_HOSTS "'^(localhost|stgsec\\.test)\$'"
# A service of the app's own (the layer), for X35's layer-named case.
cat > "$d/compose.app.yml" <<'Y'
services:
  pdf:
    image: busybox:1.36
    command: ["sh", "-c", "mkdir -p /w && echo pdf > /w/index.html && exec httpd -f -p 80 -h /w"]
    restart: unless-stopped
    networks: [app_network]
    healthcheck: { test: ["CMD", "wget", "-q", "-O", "/dev/null", "http://localhost/"], interval: 5s }
Y
( cd "$d" && ./oliva env init --staging ) > "$OUT" 2>&1
setv "$d/.env.staging" DATABASE_URL "postgresql://stg_user:Stg-Db-Pass-0a1b2c3d4e@postgres:5432/stg_db"
( cd "$d" && git add compose.app.yml && git commit -qm "the app's layer" )

echo "── deploys (the real scripts)"
( cd "$d" && SKIP_PULL=1 ./scripts/deploy.sh "$APP" ) > "$WORK/deploy.log" 2>&1; rc=$?
OUT="$WORK/deploy.log"; check "production deployed (rc $rc)" '(( rc == 0 ))'
( cd "$d" && git checkout -q -- . 2>/dev/null; SKIP_PULL=1 ./scripts/deploy-staging.sh "$APP" ) > "$WORK/deploy-staging.log" 2>&1; rc=$?
OUT="$WORK/deploy-staging.log"; check "staging deployed (rc $rc), its env check green" '(( rc == 0 )) && grep -q ">> env check" "$OUT" && ! grep -q "^   !! " "$OUT"'
health() { docker exec "$1-backend-1" curl -fsS http://localhost/health 2>/dev/null; }
check "both serve /health" '[[ "$(health "$APP")" == *ok* && "$(health "$APP-staging")" == *ok* ]]'
mnt() { docker inspect -f '{{range .Mounts}}{{if eq .Destination "/app/config/jwt"}}{{.Source}}{{end}}{{end}}' "$1"; }
check "staging's backend, worker-less relay and scheduler mount secrets/jwt-staging; production's secrets/jwt" \
  '[[ "$(mnt "$APP-staging-backend-1")" == "$d/secrets/jwt-staging" && "$(mnt "$APP-staging-realtime-relay-1")" == "$d/secrets/jwt-staging" && "$(mnt "$APP-backend-1")" == "$d/secrets/jwt" ]]'

echo "── K: a token signed by staging is rejected by production"
SIGN='$k = openssl_pkey_get_private(file_get_contents("/app/config/jwt/private.pem"), getenv("JWT_PASSPHRASE"));
if (!$k) { fwrite(STDERR, "the key does not open\n"); exit(2); }
$b = fn($s) => rtrim(strtr(base64_encode($s), "+/", "-_"), "=");
$h = $b(json_encode(["alg" => "RS256", "typ" => "JWT"])); $p = $b(json_encode(["username" => "probe", "exp" => time() + 300]));
openssl_sign("$h.$p", $sig, $k, OPENSSL_ALGO_SHA256); echo "$h.$p." . $b($sig);'
VERIFY='[$h, $p, $s] = explode(".", $argv[1]);
$r = openssl_verify("$h.$p", base64_decode(strtr($s, "-_", "+/")), openssl_pkey_get_public(file_get_contents("/app/config/jwt/public.pem")), OPENSSL_ALGO_SHA256);
echo $r === 1 ? "VALID" : "INVALID";'
tok_s="$(docker exec "$APP-staging-backend-1" php -r "$SIGN" 2>"$WORK/sign.err")"
tok_p="$(docker exec "$APP-backend-1" php -r "$SIGN" 2>>"$WORK/sign.err")"
OUT="$WORK/sign.err"; check "each backend signs with its own mounted key and passphrase" '[[ -n "$tok_s" && -n "$tok_p" && ! -s "$WORK/sign.err" ]]'
check "K1 💥 staging's token in production: INVALID" '[[ "$(docker exec "$APP-backend-1" php -r "$VERIFY" "$tok_s")" == INVALID ]]'
check "K2 staging's token in staging: VALID (control)" '[[ "$(docker exec "$APP-staging-backend-1" php -r "$VERIFY" "$tok_s")" == VALID ]]'
check "K3 production's token in production: VALID (positive control)" '[[ "$(docker exec "$APP-backend-1" php -r "$VERIFY" "$tok_p")" == VALID ]]'
check "K4 production's token in staging: INVALID" '[[ "$(docker exec "$APP-staging-backend-1" php -r "$VERIFY" "$tok_p")" == INVALID ]]'
( docker exec "$APP-backend-1" bin/console lexik:jwt:check-config; docker exec "$APP-staging-backend-1" bin/console lexik:jwt:check-config ) > "$WORK/lexik" 2>&1
OUT="$WORK/lexik"; check "K5 lexik loads each stack's pair with its passphrase" '[[ "$(grep -c "The configuration seems correct" "$OUT")" == 2 ]]'

echo "── H: Mercure, each hub only its own key"
jwt() { local b64; b64() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }
  local h p; h="$(printf '{"alg":"HS256","typ":"JWT"}' | b64)"; p="$(printf '{"mercure":{"publish":["*"]}}' | b64)"
  printf '%s.%s.%s' "$h" "$p" "$(printf '%s.%s' "$h" "$p" | openssl dgst -sha256 -hmac "$1" -binary | b64)"; }
pub() { docker exec "$1-gateway-1" wget -q -O /dev/null -T 5 --header "Authorization: Bearer $2" --post-data "topic=t&data=x" http://realtime/.well-known/mercure >/dev/null 2>&1; }
kp="$(getv "$d/.env" MERCURE_PUBLISHER_JWT_KEY)"; ks="$(getv "$d/.env.staging" MERCURE_PUBLISHER_JWT_KEY)"
check "H1 production's hub accepts production's key (control)" 'pub "$APP" "$(jwt "$kp")"'
check "H2 💥 production's hub refuses staging's key" '! pub "$APP" "$(jwt "$ks")"'
check "H3 staging's hub accepts staging's key, refuses production's" 'pub "$APP-staging" "$(jwt "$ks")" && ! pub "$APP-staging" "$(jwt "$kp")"'

echo "── X: X35 with the real stacks up"
names() { ( cd "$d" && source scripts/lib/compose-files.sh && source scripts/lib/shared-names.sh \
  && oliva_compose "$1" -p "$2" && shared_names_guard deploy "${OLIVA_COMPOSE[@]}" ) > "$OUT" 2>&1; }
OUT="$WORK/x"
names shared "$APP"; rc=$?; check "X1 production, with its staging up: green" '(( rc == 0 )) && has "answered by this project or infra only"'
names staging "$APP-staging"; rc=$?; check "X2 staging, with production up: green" '(( rc == 0 ))'
cat > "$WORK/intruder.yml" <<'Y'
services:
  pdf:
    image: busybox:1.36
    command: ["sleep", "600"]
    networks: [data_net]
networks:
  data_net: { external: true }
Y
docker compose -p intruder -f "$WORK/intruder.yml" up -d >/dev/null 2>&1
( cd "$d" && SKIP_PULL=1 ./scripts/deploy.sh "$APP" ) > "$WORK/x3.log" 2>&1; rc=$?
OUT="$WORK/x3.log"
check "X3 💥 another project's pdf on data_net (pdf is the layer's): deploy.sh stops before down, naming it" \
  '(( rc != 0 )) && has "\"pdf\" is a service of this stack, and on data_net it is answered by intruder" && has "DEPLOY ABORTED" && ! grep -q "^>> down" "$OUT"'
check "X3 production still serving" '[[ "$(health "$APP")" == *ok* ]]'
docker compose -p intruder -f "$WORK/intruder.yml" down -t 0 >/dev/null 2>&1

echo "── L: staging deploys stopped before down"
cp "$d/.env.staging" "$WORK/stg.good"
setv "$d/.env.staging" APP_SECRET "$(getv "$d/.env" APP_SECRET)"
( cd "$d" && SKIP_PULL=1 ./scripts/deploy-staging.sh "$APP" ) > "$WORK/l1.log" 2>&1; rc=$?
OUT="$WORK/l1.log"
check "L1 💥 staging on production's APP_SECRET: aborted at env check, before down" '(( rc != 0 )) && has "staging: APP_SECRET in .env.staging is production'"'"'s value" && has "STAGING DEPLOY ABORTED" && ! grep -q "^>> down" "$OUT"'
check "L1 staging still serving" '[[ "$(health "$APP-staging")" == *ok* ]]'
cp "$WORK/stg.good" "$d/.env.staging"
mv "$d/secrets/jwt-staging" "$WORK/jwt-staging.good"; cp -r "$d/secrets/jwt" "$d/secrets/jwt-staging"
setv "$d/.env.staging" JWT_PASSPHRASE "$(getv "$d/.env" JWT_PASSPHRASE)"
( cd "$d" && SKIP_PULL=1 ./scripts/deploy-staging.sh "$APP" ) > "$WORK/l2.log" 2>&1; rc=$?
OUT="$WORK/l2.log"
check "L2 💥 staging's pair a copy of production's (with its passphrase): aborted before down" '(( rc != 0 )) && has "secrets/jwt-staging holds production'"'"'s key pair" && ! grep -q "^>> down" "$OUT"'
check "L2 staging still serving" '[[ "$(health "$APP-staging")" == *ok* ]]'
rm -rf "$d/secrets/jwt-staging"; mv "$WORK/jwt-staging.good" "$d/secrets/jwt-staging"; cp "$WORK/stg.good" "$d/.env.staging"

echo "── O: nothing of a secret in the deploys' output"
cat "$WORK"/*.log "$WORK/x" > "$WORK/all" 2>/dev/null
{ for f in "$d/.env" "$d/.env.staging"; do for v in APP_SECRET JWT_PASSPHRASE MERCURE_PUBLISHER_JWT_KEY POSTGRES_PASSWORD; do getv "$f" "$v"; done; done
  printf '%s\n' Prod-Db-Pass-0a1b2c3d4e Stg-Db-Pass-0a1b2c3d4e; } | awk 'length($0) >= 8' > "$WORK/secrets"
leaks="$(awk 'FNR == NR { s[++n] = $0; next } { t = t $0 "\n" } END { for (i = 1; i <= n; i++) for (j = 1; j + 7 <= length(s[i]); j++) if (index(t, substr(s[i], j, 8))) { print i; break } }' "$WORK/secrets" "$WORK/all")"
OUT=/dev/null; check "O1 no secret value nor 8-character substring of one in $(wc -l < "$WORK/all") lines of deploy output" '[[ -z "$leaks" ]]'

echo
if (( FAILS )); then echo "FAILED: $FAILS (logs in $WORK)"; exit 1; fi
echo "ALL PASS"
