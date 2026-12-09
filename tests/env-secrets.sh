#!/usr/bin/env bash
#
# Phase D step 6 of E-backend-slot, static (no container started): `env check` per service (M16), Oliva's
# secrets reaching a service by value (S3: equal, or contained when 16+ characters; repeated values; the whole
# block of the service), `share` rows (S4 for the dev-only file), binds of ./secrets, staging's own secrets and
# key pair (X36, C1–C9, `env init --staging`), failing closed on production's config. Each 💥 alone and restored
# after, each checked for its reason. At the end every output of the suite is searched for every secret value
# and every 8-character substring of one: none may appear (the maintainer: nothing of a secret is printed).
#
#   tests/env-secrets.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset CI COMPOSE_PROFILES COMPOSE_FILE COMPOSE_PROJECT_NAME
FAILS=0; N=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
OUT="$WORK/out"; ALLOUT="$WORK/all-outputs"; : > "$ALLOUT"
check() { if eval "$2"; then ok "$1"; else bad "$1"; sed 's/^/         | /' "$OUT" 2>/dev/null | sed -n '1,14p'; fi; }
has()  { grep -qF -- "$1" "$OUT"; }
hasn() { ! grep -qF -- "$1" "$OUT"; }
keep() { N=$((N + 1)); cat "$OUT" >> "$ALLOUT"; }

# Not named `cut` (gotcha 49): the libraries sourced below call coreutils cut.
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

# ec <dir> <stack>: env check (full) on that stack; staging as deploy-staging.sh runs it (-p <dir>-staging).
ec() {
  local d="$1" st="$2"; local -a pp=()
  [[ "$st" == staging ]] && pp=(-p "$(basename "$d")-staging")
  [[ "$st" == shared ]] && pp=(-p "$(basename "$d")")
  ( cd "$d" && source scripts/lib/env-check.sh && source scripts/lib/compose-files.sh \
    && oliva_compose "$st" "${pp[@]}" && env_check full "${OLIVA_COMPOSE[@]}" ) > "$OUT" 2>&1; RC=$?; keep
}
init() { ( cd "$1" && shift && ./oliva env init "$@" ) > "$OUT" 2>&1; RC=$?; keep; }
setv() { # <file> NAME VALUE: replace or append
  if grep -qE "^$2=" "$1"; then local tmp; tmp="$(mktemp)"; awk -v n="$2" -v v="$3" 'index($0, n "=") == 1 { print n "=" v; next } { print }' "$1" > "$tmp" && cat "$tmp" > "$1" && rm -f "$tmp"
  else printf '%s=%s\n' "$2" "$3" >> "$1"; fi
}
getv() { sed -nE "s/^$2=//p" "$1" | tail -1; }
layer()    { printf '%s\n' "$2" > "$1/compose.app.yml"; }
override() { printf '%s\n' "$2" > "$1/compose.override.yml"; }
restore()  { cp "$1/.orig/compose.app.yml" "$1/compose.app.yml"; rm -f "$1/compose.override.yml"; cp "$1/.orig/env.manifest" "$1/env.manifest"
             cp "$1/.orig/.env" "$1/.env"; [[ -f "$1/.orig/.env.staging" ]] && cp "$1/.orig/.env.staging" "$1/.env.staging"; true; }
snapshot() { mkdir -p "$1/.orig"; cp "$1/compose.app.yml" "$1/env.manifest" "$1/.env" "$1/.orig/"; [[ -f "$1/.env.staging" ]] && cp "$1/.env.staging" "$1/.orig/"; true; }

d="$(cutapp envapp)"; ( cd "$d" && ./oliva init "Env App" >/dev/null 2>&1 )
c="$(cutapp envcustom)"; ( cd "$c" && ./oliva init "Env Custom" --backend=custom >/dev/null 2>&1 )
echo ".orig/" >> "$d/.git/info/exclude"; echo ".orig/" >> "$c/.git/info/exclude"
# A production .env as a shared-infra host has it (DATABASE_URL on infra's postgres).
setv "$d/.env" DATABASE_URL "postgresql://envapp_user:Prod-Db-Pass-7f3a9c1e5b@postgres:5432/envapp_db"
PDF='  pdf:
    image: busybox:1.36
    command: ["sleep", "infinity"]
    networks: [app_network]'
snapshot "$d"

echo "── P: share rows in the manifest"
printf 'APP_SECRET pdf share -\n' >> "$d/scripts/oliva/env.manifest"; ec "$d" prod
check "P1 💥 share in Oliva's own manifest: a manifest error" '(( RC == 1 )) && has "kind share is the app'"'"'s"'
( cd "$d" && git checkout -q scripts/oliva/env.manifest )
for row in 'secrets/../x pdf share -' 'secrets/jwt/.. pdf share -' '/etc/passwd pdf share -'; do
  restore "$d"; echo "$row" >> "$d/env.manifest"; ec "$d" prod
  check "P2 💥 share of a path that is not under secrets/ ($row): refused" '(( RC == 1 )) && has "a share row names a variable or a path under secrets/"'
done
restore "$d"; echo 'APP_SECRET pdf share gen:hex32' >> "$d/env.manifest"; ec "$d" prod
check "P3 💥 a share row with a value rule: refused" '(( RC == 1 )) && has "a share row has no value rule"'
restore "$d"; layer "$d" "services:
$PDF"; echo 'MAILER_DSN pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "P4 💥 share of something that is not one of Oliva's secrets: refused, naming them" '(( RC == 1 )) && has "names MAILER_DSN, which is not one of Oliva'"'"'s secrets (APP_SECRET, DATABASE_URL,"'
restore "$d"; echo 'APP_SECRET backend share -' >> "$d/env.manifest"; ec "$d" prod
check "P5 💥 share with one of Oliva's services: refused" '(( RC == 1 )) && has "names backend, one of Oliva'"'"'s services"'
restore "$d"; layer "$d" "services:
$PDF"; echo 'APP_SECRET pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "P6 a share row whose service does not receive it: warned as dead, not an error" '(( RC == 0 )) && has "env.manifest shares APP_SECRET with pdf, but pdf does not receive it"'
restore "$d"

echo "── M: each row on the service its SLOT names (M16 flipped)"
setv "$d/.env" PDF_API_KEY "pdf-key-of-its-own-0123456789"; setv "$d/.env.example" PDF_API_KEY "changeme" 2>/dev/null
echo 'PDF_API_KEY pdf secret -' >> "$d/env.manifest"
layer "$d" "services:
$PDF
    environment:
      PDF_API_KEY: changeme"; ec "$d" prod
check "M1 💥 .env good, the layer gives pdf a placeholder: red (was green: read on the backend)" '(( RC == 1 )) && has "PDF_API_KEY is a placeholder"'
check "M1 the fix says the value does not come from .env" 'has "this value does not come from .env"'
layer "$d" "services:
$PDF
    environment:
      PDF_API_KEY: \"\${PDF_API_KEY}\""; printf 'PDF_API_KEY=\n' > "$d/.env.backend.add"; cat "$d/.env.backend.add" >> "$d/.env.backend"; ec "$d" prod
check "M2 the backend's copy blanked (.env.backend), pdf has its value: green (was a false red)" '(( RC == 0 )) && has "pdf       the app'"'"'s service  ok"'
( cd "$d" && git checkout -q .env.backend ); rm -f "$d/.env.backend.add"
layer "$d" "services:
$PDF
    profiles: [never]"; ec "$d" prod
check "M3 the row's service not in this stack: silent" '(( RC == 0 )) && hasn "pdf "'
restore "$d"; ( cd "$d" && git checkout -q .env.example )

echo "── V: by value (S3), anywhere in the service"
v1() { layer "$d" "services:
$PDF
$1"; ec "$d" prod; }
v1 '    environment:
      K: "${APP_SECRET}"'
check "V1 💥 equal, under another name: red, naming the variable path and the secret" '(( RC == 1 )) && has "pdf: environment.K carries APP_SECRET"'
v1 '    environment:
      K: "pre-${JWT_PASSPHRASE}-post"'
check "V2 💥 contained (64 characters): red" '(( RC == 1 )) && has "pdf: environment.K carries JWT_PASSPHRASE"'
layer "$d" 'services:
  pdf:
    image: busybox:1.36
    networks: [app_network]
    labels:
      l: "${APP_SECRET}"
    healthcheck: { test: ["CMD", "true", "${JWT_PASSPHRASE}"] }
    command: ["sh", "-c", "run --key ${APP_SECRET}"]'; ec "$d" prod
check "V3 💥 a label: red" '(( RC == 1 )) && has "pdf: labels.l carries APP_SECRET"'
check "V3 💥 a healthcheck: red" 'has "pdf: healthcheck.test.[3] carries JWT_PASSPHRASE"'
check "V3 💥 a command: red" 'has "pdf: command.[3] carries APP_SECRET"'
mkdir -p "$d/pdf"; printf 'FROM busybox:1.36\nARG K\n' > "$d/pdf/Dockerfile"
layer "$d" 'services:
  pdf:
    build: { context: ./pdf, args: { K: "${MERCURE_PUBLISHER_JWT_KEY}" } }
    image: ${COMPOSE_PROJECT_NAME}-pdf:${OLIVA_STACK:-dev}
    networks: [app_network]'; ec "$d" prod
check "V3 💥 a build argument: red" '(( RC == 1 )) && has "pdf: build.args.K carries MERCURE_PUBLISHER_JWT_KEY, MERCURE_JWT_SECRET"'
JP="$(getv "$d/.env" JWT_PASSPHRASE)"
v1 "    environment:
      K: \"${JP:0:20}\""
check "V4 a value contained in a secret (its first 20 characters): silent" '(( RC == 0 )) && hasn "carries"'
# A secret under 16 characters: equality only.
setv "$d/.env" APP_SECRET "Zq9xLm2Wp4rT"
v1 '    environment:
      K: "pre${APP_SECRET}post"'
check "V5 a 12-character secret contained in a longer value: silent (no substring match below 16)" 'hasn "carries APP_SECRET"'
v1 '    environment:
      K: "${APP_SECRET}"'
check "V5 💥 the same 12-character secret, equal: red" '(( RC == 1 )) && has "pdf: environment.K carries APP_SECRET"'
restore "$d"
v1 '    labels:
      m: "${MERCURE_JWT_SECRET}"'
check "V6 💥 same: pair (MERCURE_JWT_SECRET = MERCURE_PUBLISHER_JWT_KEY), no share: red, both named" '(( RC == 1 )) && has "carries MERCURE_PUBLISHER_JWT_KEY, MERCURE_JWT_SECRET"'
check "V6 the fix asks for ONE row (either covers both)" 'has "same value: MERCURE_JWT_SECRET = MERCURE_PUBLISHER_JWT_KEY" && has "declare it in env.manifest: MERCURE_PUBLISHER_JWT_KEY  pdf  share  -; otherwise"'
echo 'MERCURE_JWT_SECRET pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "V6 one share row: covered, and it says what else it gives" '(( RC == 0 )) && has "share     pdf receives MERCURE_JWT_SECRET (share, env.manifest); that also gives it MERCURE_PUBLISHER_JWT_KEY (same value)"'
restore "$d"
v1 '    environment:
      DB: "${DATABASE_URL}"'
check "V7 💥 DATABASE_URL, no share: red (the URL and the password inside it)" '(( RC == 1 )) && has "carries DATABASE_URL"'
echo 'DATABASE_URL pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "V7 DATABASE_URL shared: its password covered, and said" '(( RC == 0 )) && has "pdf receives DATABASE_URL (share, env.manifest)"'
restore "$d"
# POSTGRES_PASSWORD's value inside DATABASE_URL: shared alone, the URL itself is still a leak.
setv "$d/.env" POSTGRES_PASSWORD "Prod-Db-Pass-7f3a9c1e5b"
v1 '    environment:
      DB: "${DATABASE_URL}"'
echo 'POSTGRES_PASSWORD pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "V8 💥 only POSTGRES_PASSWORD shared, pdf gets DATABASE_URL: red, naming DATABASE_URL" '(( RC == 1 )) && has "pdf: environment.DB carries DATABASE_URL" && hasn "carries DATABASE_URL, POSTGRES_PASSWORD"'
restore "$d"
setv "$d/.env" APP_SECRET "$JP"
v1 '    environment:
      K: "${APP_SECRET}"'
check "V9 💥 two unrelated secrets set to one value by hand: both named" '(( RC == 1 )) && has "carries APP_SECRET, JWT_PASSPHRASE"'
restore "$d"
# Quotes, a backslash and a dollar inside a secret: config prints it quoted and escaped; both sides decode.
printf "APP_SECRET='Ab\"cd\\\\ef\$gh-0123456789XYZ'\n" > "$WORK/q"; grep -v '^APP_SECRET=' "$d/.env" > "$WORK/e"; cat "$WORK/e" "$WORK/q" > "$d/.env"
v1 '    environment:
      K: "${APP_SECRET}"'
check "V10 💥 a secret with \" \\ \$ in it: still matched" '(( RC == 1 )) && has "pdf: environment.K carries APP_SECRET"'
restore "$d"
for bad in changeme "" ; do
  setv "$d/.env" APP_SECRET "$bad"
  v1 '    environment:
      K: "${APP_SECRET}"'
  check "V11 a secret that is ${bad:-empty}: never matched (not a secret)" 'hasn "carries APP_SECRET"'
done
pub="$(sed -nE 's/^POSTGRES_PASSWORD=//p' "$d/.env.example")"
setv "$d/.env" POSTGRES_PASSWORD "$pub"; setv "$d/.env" DATABASE_URL "postgresql://app:$pub@database:5432/app"
v1 '    environment:
      K: "${POSTGRES_PASSWORD}"
      U: "${DATABASE_URL}"'
check "V11 a publicly known password (and a URL built on it): never matched" 'hasn "carries POSTGRES_PASSWORD" && hasn "carries DATABASE_URL"'
restore "$d"

echo "── D: the dev-only file (S4) and Oliva's own services"
layer "$d" "services:
$PDF"
override "$d" 'services:
  mailpit:
    image: busybox:1.36
    networks: [app_network]
    env_file: [.env]'
ec "$d" dev
check "D1 env_file: .env on a dev-only service: announced (!), not refused" '(( RC == 0 )) && grep -qE "^   !  mailpit: environment\.APP_SECRET carries APP_SECRET.*\(dev only: compose.override.yml, announced, not refused\)" "$OUT"'
layer "$d" "services:
$PDF
    env_file: [.env]"; rm -f "$d/compose.override.yml"; ec "$d" dev
check "D2 💥 the same in compose.app.yml, dev stack: refused" '(( RC == 1 )) && grep -qE "^   !! pdf: environment\.APP_SECRET carries APP_SECRET" "$OUT"'
restore "$d"
layer "$d" 'services:
  frontend:
    environment:
      X: "${JWT_PASSPHRASE}"'; ec "$d" prod
check "D3 💥 the frontend given a secret under another name: red" '(( RC == 1 )) && has "frontend: environment.X carries JWT_PASSPHRASE, one of Oliva'"'"'s secrets, which frontend has no use for"'
restore "$d"; setv "$d/.env" COMPOSE_PROFILES realtime; ec "$d" prod
check "D4 the hub with its own key (and MERCURE_JWT_SECRET, the same value): no false red" '(( RC == 0 )) && hasn "realtime: environment"'
layer "$d" 'services:
  realtime:
    environment:
      X: "${APP_SECRET}"'; ec "$d" prod
check "D4 💥 the hub given APP_SECRET: red" '(( RC == 1 )) && has "realtime: environment.X carries APP_SECRET"'
restore "$d"

echo "── B: binds of ./secrets"
b() { layer "$d" "services:
$PDF
    volumes:
$1"; ec "$d" prod; }
b '      - ./secrets/jwt:/keys:ro'
check "B1 💥 ./secrets/jwt into the app's service: red" '(( RC == 1 )) && has "pdf: mounts secrets/jwt on /keys, which holds Oliva'"'"'s secrets"'
echo 'secrets/jwt pdf share -' >> "$d/env.manifest"; ec "$d" prod
check "B2 declared (secrets/jwt pdf share -): announced" '(( RC == 0 )) && has "pdf mounts secrets/jwt on /keys (share, env.manifest)"'
restore "$d"
b '      - ./secrets/jwt/public.pem:/keys/public.pem:ro'
check "B3 the public key alone, read-only: announced, not refused" '(( RC == 0 )) && has "pdf mounts secrets/jwt/public.pem read-only on /keys/public.pem (a public key"'
b '      - ./secrets/jwt/public.pem:/keys/public.pem'
check "B3 💥 the public key, writable: red" '(( RC == 1 )) && has "pdf: mounts secrets/jwt/public.pem on /keys/public.pem"'
b '      - .:/src:ro'
check "B4 💥 the checkout itself (it holds secrets/ and .env): red" '(( RC == 1 )) && has "(secrets/ and .env are inside it)"'
b '      - ./secrets/jwt-staging:/k:ro'
check "B5 💥 staging's pair: red too" '(( RC == 1 )) && has "pdf: mounts secrets/jwt-staging on /k"'
layer "$d" 'services:
  gateway:
    volumes:
      - ./secrets:/s:ro'; ec "$d" prod
check "B6 💥 the gateway given ./secrets: red" '(( RC == 1 )) && has "gateway: mounts secrets on /s, which holds Oliva'"'"'s secrets, and gateway has no use for them"'
restore "$d"

echo "── I: env init and staging (S1, S2, C7, C8)"
init "$d"
check "I1 no .env.staging: staging left alone, and said" '(( RC == 0 )) && has "staging: not set up here (.env.staging absent): left alone. To set it up: ./oliva env init --staging"'
[[ ! -e "$d/.env.staging" && ! -e "$d/secrets/jwt-staging" ]]; check "I1 nothing created" '[[ ! -e "$d/.env.staging" && ! -e "$d/secrets/jwt-staging" ]]'
echo 'WEBHOOK_KEY backend secret gen:hex32' >> "$d/env.manifest"; echo 'MAILER_DSN backend secret -' >> "$d/env.manifest"; echo 'APP_PUBLIC_URL backend plain -' >> "$d/env.manifest"
for v in WEBHOOK_KEY MAILER_DSN APP_PUBLIC_URL; do echo "$v=changeme" >> "$d/.env.example"; done
setv "$d/.env" MAILER_DSN "smtp://prod-mail-relay-0123456789"; setv "$d/.env" APP_PUBLIC_URL "https://prod.example.org"
init "$d"; check "I2 env init generates the app's gen: secret in .env" '(( RC == 0 )) && has "WEBHOOK_KEY"'
init "$d" --staging
check "I3 --staging: .env.staging created, staging's own secrets, its key pair" '(( RC == 0 )) && has ".env.staging created from .env.staging.example" && has "APP_SECRET                   generated for staging" && has "WEBHOOK_KEY                  generated for staging" && has "secrets/jwt-staging          key pair generated"'
check "I3 the app's - secret and plain variable: needs a value, never copied" 'has "MAILER_DSN                   NEEDS A VALUE in .env.staging" && has "APP_PUBLIC_URL               NEEDS A VALUE in .env.staging" && ! grep -q "^MAILER_DSN=" "$d/.env.staging"'
check "I3 the database: needs staging's own" 'has "DATABASE_URL                 NEEDS staging'"'"'s own database"'
diffs=0; for v in APP_SECRET JWT_PASSPHRASE MERCURE_PUBLISHER_JWT_KEY MERCURE_JWT_SECRET WEBHOOK_KEY; do [[ "$(getv "$d/.env.staging" $v)" != "$(getv "$d/.env" $v)" && -n "$(getv "$d/.env.staging" $v)" ]] || diffs=1; done
check "I3 each staging secret set, and different from production's" '(( diffs == 0 ))'
check "I3 MERCURE_JWT_SECRET = MERCURE_PUBLISHER_JWT_KEY in staging" '[[ "$(getv "$d/.env.staging" MERCURE_JWT_SECRET)" == "$(getv "$d/.env.staging" MERCURE_PUBLISHER_JWT_KEY)" ]]'
check "I3 .env.staging is mode 600" '[[ -n "$(find "$d/.env.staging" -perm 600)" ]]'
check "I3 staging's pair is not production's" '! cmp -s "$d/secrets/jwt/public.pem" "$d/secrets/jwt-staging/public.pem"'
h1="$(sha256sum "$d/.env.staging" | awk '{print $1}')"; p1="$(sha256sum < "$d/secrets/jwt-staging/public.pem")"
init "$d"
check "I4 again: nothing rewritten (file and pair unchanged)" '(( RC == 0 )) && [[ "$(sha256sum "$d/.env.staging" | awk "{print \$1}")" == "$h1" && "$(sha256sum < "$d/secrets/jwt-staging/public.pem")" == "$p1" ]]'
setv "$d/.env.staging" DATABASE_URL "postgresql://envapp_staging_user:Stg-Db-Pass-1c9e7a3f5d@postgres:5432/envapp_staging_db"
setv "$d/.env.staging" MAILER_DSN "smtp://prod-mail-relay-0123456789"; setv "$d/.env.staging" APP_PUBLIC_URL "https://staging.example.org"
snapshot "$d"
setv "$d/.env.staging" APP_SECRET "$(getv "$d/.env" APP_SECRET)"
init "$d"
check "I5 💥→fix a staging secret equal to production's: replaced, backup kept" '(( RC == 0 )) && has "APP_SECRET                   generated for staging (was production'"'"'s)" && [[ -f "$d/.oliva/env.staging.backup" ]] && [[ "$(getv "$d/.env.staging" APP_SECRET)" != "$(getv "$d/.env" APP_SECRET)" ]]'
restore "$d"
# The host crossing: a pre-1.14.0 .env.staging (APP_ENV and DATABASE_URL only), no staging pair.
cp "$d/.env.staging" "$WORK/stg.good"; mv "$d/secrets/jwt-staging" "$WORK/jwt-staging.good"
printf 'APP_ENV=staging\nDATABASE_URL=%s\nMAILER_DSN=x\nAPP_PUBLIC_URL=y\n' "$(getv "$WORK/stg.good" DATABASE_URL)" > "$d/.env.staging"
ec "$d" staging
check "I6 💥 the crossing, before env init: staging red (each secret inherited, no pair)" '(( RC == 1 )) && has "staging: APP_SECRET is not in .env.staging, so staging runs on production'"'"'s" && has "there is no JWT key pair in secrets/jwt-staging" && has "./oliva env init --staging (it generates it)"'
init "$d"; ec "$d" staging
check "I6 after ./oliva env init: green (secrets and pair generated)" '(( RC == 0 ))'
rm -rf "$d/secrets/jwt-staging"; mv "$WORK/jwt-staging.good" "$d/secrets/jwt-staging"; cp "$WORK/stg.good" "$d/.env.staging"
# C8: never committed.
( cd "$d" && git add -f .env.staging && git commit -qm "oops" ) >/dev/null; h1="$(sha256sum < "$d/.env.staging")"
init "$d"
check "I7 💥 .env.staging tracked by git: refused, nothing written" '(( RC != 0 )) && has ".env.staging is tracked by git" && [[ "$(sha256sum < "$d/.env.staging")" == "$h1" ]]'
( cd "$d" && git rm -q --cached .env.staging && git commit -qm "undo" ) >/dev/null
cp "$d/.gitignore" "$WORK/gi"; sed -i '/^\.env\.staging$/d' "$d/.gitignore"
init "$d"
check "I8 💥 .env.staging not ignored: refused, nothing written" '(( RC != 0 )) && has ".env.staging is not ignored by git"'
cp "$WORK/gi" "$d/.gitignore"
# C3 in init: a copy of production's pair.
mv "$d/secrets/jwt-staging" "$WORK/jwt-staging.good"; cp -r "$d/secrets/jwt" "$d/secrets/jwt-staging"; h1="$(sha256sum < "$d/.env.staging")"
init "$d"
check "I9 💥 secrets/jwt-staging a copy of production's: refused, nothing written" '(( RC != 0 )) && has "secrets/jwt-staging holds production'"'"'s key pair" && [[ "$(sha256sum < "$d/.env.staging")" == "$h1" ]]'
ec "$d" staging
check "I9 💥 and env check --staging says it too (C3)" '(( RC == 1 )) && has "staging: secrets/jwt-staging holds production'"'"'s key pair"'
rm -rf "$d/secrets/jwt-staging"; mv "$WORK/jwt-staging.good" "$d/secrets/jwt-staging"
# A passphrase replaced (it was production's): the same pair, re-encrypted.
pp="$(getv "$d/.env.staging" JWT_PASSPHRASE)"; pub="$(sha256sum < "$d/secrets/jwt-staging/public.pem")"
( cd "$d/secrets/jwt-staging" && OLIVA_PIN="$pp" OLIVA_POUT="$(getv ../../.env JWT_PASSPHRASE)" openssl rsa -in private.pem -passin env:OLIVA_PIN -aes256 -passout env:OLIVA_POUT -out p2 2>/dev/null && mv p2 private.pem )
setv "$d/.env.staging" JWT_PASSPHRASE "$(getv "$d/.env" JWT_PASSPHRASE)"
init "$d"
check "I10 a staging passphrase equal to production's: replaced, the pair re-encrypted (same public key)" '(( RC == 0 )) && has "re-encrypted" && [[ "$(sha256sum < "$d/secrets/jwt-staging/public.pem")" == "$pub" && "$(getv "$d/.env.staging" JWT_PASSPHRASE)" != "$(getv "$d/.env" JWT_PASSPHRASE)" ]]'
ec "$d" staging; check "I10 then staging is green" '(( RC == 0 ))'
snapshot "$d"
cp "$c/.env.staging.example" "$c/.env.staging" 2>/dev/null; init "$c" --staging
check "I11 custom backend: secrets/jwt-staging created empty, no backend secrets generated" '(( RC == 0 )) && [[ -d "$c/secrets/jwt-staging" && -z "$(ls -A "$c/secrets/jwt-staging")" ]] && has "created empty (backend=custom" && hasn "APP_SECRET                   generated"'

echo "── S: staging against production (C1–C6, fail closed)"
ec "$d" staging; check "S0 a set-up staging: green" '(( RC == 0 ))'
mv "$d/.env.staging" "$WORK/stg"; ec "$d" staging
check "S1 💥 no .env.staging: says how to set it up (C1)" '(( RC == 1 )) && has "there is no .env.staging here: staging is not set up on this checkout → ./oliva env init --staging"'
mv "$WORK/stg" "$d/.env.staging"
grep -v '^MERCURE_PUBLISHER_JWT_KEY=' "$d/.env.staging" > "$WORK/s" && cat "$WORK/s" > "$d/.env.staging"; ec "$d" staging
check "S2 💥 a staging secret absent from .env.staging (inherited): red (C2)" '(( RC == 1 )) && has "staging: MERCURE_PUBLISHER_JWT_KEY is not in .env.staging, so staging runs on production'"'"'s"'
restore "$d"; setv "$d/.env.staging" WEBHOOK_KEY "$(getv "$d/.env" WEBHOOK_KEY)"; ec "$d" staging
check "S2 💥 the app's generated secret equal to production's: red (S2, C2)" '(( RC == 1 )) && has "staging: WEBHOOK_KEY in .env.staging is production'"'"'s value"'
restore "$d"; grep -v '^MAILER_DSN=' "$d/.env.staging" > "$WORK/s" && cat "$WORK/s" > "$d/.env.staging"; ec "$d" staging
check "S3 💥 the app's - secret absent: red; set to production's value: green (a decision) (C6)" '(( RC == 1 )) && has "staging: MAILER_DSN is not in .env.staging"'
restore "$d"; ec "$d" staging; check "S3 (MAILER_DSN equal to production's, set on purpose: green)" '(( RC == 0 ))'
grep -v '^APP_PUBLIC_URL=' "$d/.env.staging" > "$WORK/s" && cat "$WORK/s" > "$d/.env.staging"; ec "$d" staging
check "S4 💥 the app's plain variable absent: red (C6)" '(( RC == 1 )) && has "staging: APP_PUBLIC_URL is not in .env.staging"'
restore "$d"; layer "$d" "services:
$PDF
    environment:
      PDF_URL: \"\${PDF_URL:-http://pdf}\""; ec "$d" staging
check "S5 💥 a variable compose.app.yml interpolates, unset in .env.staging: red (C6)" '(( RC == 1 )) && has "staging: compose.app.yml interpolates \${PDF_URL}, which .env.staging does not set"'
restore "$d"; setv "$d/.env.staging" DATABASE_URL "$(getv "$d/.env" DATABASE_URL)"; ec "$d" staging
check "S6 💥 staging's DATABASE_URL on production's database: red (C5)" '(( RC == 1 )) && has "staging: DATABASE_URL points at production'"'"'s database (postgres:5432/envapp_db)"'
setv "$d/.env.staging" DATABASE_URL "postgresql://other_user:Another-Pass-77aa99bb@postgres:5432/envapp_db"; ec "$d" staging
check "S6 💥 another user, same database: still red" '(( RC == 1 )) && has "points at production'"'"'s database"'
restore "$d"; layer "$d" 'services:
  worker:
    volumes:
      - type: bind
        source: ./secrets/jwt
        target: /app/config/jwt
        read_only: true'; setv "$d/.env.staging" COMPOSE_PROFILES queues; ec "$d" staging
check "S7 💥 a compose file putting production's pair back on a service: red (C4)" '(( RC == 1 )) && has "staging: worker mounts secrets/jwt on /app/config/jwt, not staging'"'"'s own pair"'
restore "$d"; setv "$d/.env.staging" JWT_PASSPHRASE "$(openssl rand -hex 32)"; ec "$d" staging
check "S8 💥 staging's passphrase does not open staging's key: red, naming .env.staging and --staging" '(( RC == 1 )) && has "JWT_PASSPHRASE (in .env.staging) does not open secrets/jwt-staging/private.pem" && has "./oliva env init --staging (it re-encrypts"'
restore "$d"
( cd "$d" && source scripts/lib/env-check.sh && source scripts/lib/compose-files.sh \
  && oliva_compose staging -p envapp-staging && STG=("${OLIVA_COMPOSE[@]}") \
  && oliva_compose() { [[ "$1" == shared ]] && return 1; OLIVA_COMPOSE=(false); } && env_check full "${STG[@]}" ) > "$OUT" 2>&1; RC=$?; keep
check "S9 💥 production's config does not resolve: staging FAILS CLOSED, saying why" '(( RC == 1 )) && has "staging: production'"'"'s configuration (the shared stack of project envapp) does not resolve"'
ec "$d" prod; check "S10 production's own check does not run staging's" '(( RC == 0 )) && hasn "staging:"'
setv "$d/.env.staging" DATABASE_URL "postgresql://u:PROVISIONED@postgres:5432/x"; ec "$d" staging
check "S11 💥 a placeholder in staging's DATABASE_URL: the fix names .env.staging, not .env (production's)" '(( RC == 1 )) && has "set the real connection value in .env.staging" && hasn "set the real connection value in .env "'
restore "$d"

echo "── C9: verify and doctor check staging where it is set up"
( cd "$d" && OLIVA_VERIFY_SKIP="compose compose-layout app queue backend mounts up php-version health worker-mode dev-cache mercure gateway migrations schema tests prod-build gate layer names conformance" scripts/oliva/verify.sh ) > "$OUT" 2>&1; keep
check "C9 verify step env runs the staging stack too" 'has "staging (.env.staging):" && grep -qE "PASS +env" "$OUT"'
setv "$d/.env.staging" APP_SECRET "$(getv "$d/.env" APP_SECRET)"
( cd "$d" && OLIVA_VERIFY_SKIP="compose compose-layout app queue backend mounts up php-version health worker-mode dev-cache mercure gateway migrations schema tests prod-build gate layer names conformance" scripts/oliva/verify.sh ) > "$OUT" 2>&1; keep
check "C9 💥 verify red on staging running production's APP_SECRET" 'grep -qE "FAIL +env" "$OUT" && has "staging: APP_SECRET in .env.staging is production'"'"'s value"'
( cd "$d" && ./oliva doctor ) > "$OUT" 2>&1; keep
check "C9 💥 doctor says it too" 'has "staging (.env.staging):" && has "staging: APP_SECRET in .env.staging is production'"'"'s value"'
restore "$d"

echo "── X: the command as people run it (./oliva env check: its own process, under set -e)"
# Every case above calls env_check inside an && chain, like the deploys (if !) and verify (|| rc=1): there `set -e`
# does not apply, so a function returning 1 halfway is harmless. ./oliva env check (and doctor, through it) ran it
# as a plain command under env.sh's `set -e`: with the realtime profile on, _ec_svc_covers returned 1 and env.sh
# exited 1 printing NOTHING (found in step 9: doctor's env section was empty). A guard that says nothing is the bug.
cli() { ( cd "$d" && shift && ./oliva env check "$@" ) > "$OUT" 2>&1; RC=$?; keep; }
setv "$d/.env" COMPOSE_PROFILES "realtime,realtime-relay"
for st in "" --prod; do
  cli "$d" $st
  check "X1 realtime on, ./oliva env check ${st:-(dev)}: rc 0 and it reports, the hub included" '(( RC == 0 )) && has "realtime  default  ok" && has "backend   default  ok"'
done
[[ -f "$d/.env.staging" ]] || init "$d" --staging
setv "$d/.env.staging" COMPOSE_PROFILES "realtime,realtime-relay"
cli "$d" --staging
check "X1 realtime on, ./oliva env check --staging: it reports (whatever staging still needs is said, never silence)" '[[ -s "$OUT" ]] && has "realtime"'
layer "$d" "services:
$PDF
    labels:
      k: \"\${APP_SECRET}\""
echo 'APP_SECRET pdf share -' >> "$d/env.manifest"; cli "$d" --prod
check "X2 a share row (APP_SECRET is not the last secret): rc 0 and the share announced" '(( RC == 0 )) && has "pdf receives APP_SECRET (share, env.manifest)"'
restore "$d"; setv "$d/.env" COMPOSE_PROFILES "realtime,realtime-relay"
setv "$d/.env" APP_SECRET changeme; cli "$d" --prod
check "X3 💥 an error with realtime on: rc 1 AND the error printed" '(( RC == 1 )) && has "APP_SECRET"'
restore "$d"

echo "── O: nothing of a secret printed (every output of this suite: $N runs)"
# Every secret value of both apps' env files (and the hand-set ones above), and every 8-character substring.
{ for f in "$d/.env" "$d/.env.staging" "$c/.env" "$c/.env.staging" "$WORK/stg.good"; do
    [[ -f "$f" ]] || continue
    for v in APP_SECRET JWT_PASSPHRASE MERCURE_PUBLISHER_JWT_KEY MERCURE_JWT_SECRET POSTGRES_PASSWORD RABBITMQ_PASSWORD WEBHOOK_KEY PDF_API_KEY; do getv "$f" "$v"; done
    sed -nE 's#^DATABASE_URL=.*://[^:]*:([^@]*)@.*#\1#p' "$f"
  done
  printf '%s\n' Prod-Db-Pass-7f3a9c1e5b Stg-Db-Pass-1c9e7a3f5d pdf-key-of-its-own-0123456789 Zq9xLm2Wp4rT "$JP" 'Ab"cd\ef$gh-0123456789XYZ'
} | awk 'length($0) >= 8 && !seen[$0]++' \
  | ( cd "$d" && source scripts/lib/env-check.sh && while IFS= read -r v; do oliva_unhealthy "$v" >/dev/null || printf '%s\n' "$v"; done ) > "$WORK/secrets"
leaks="$(awk 'FNR == NR { s[++n] = $0; next } { text = text $0 "\n" } END {
  for (i = 1; i <= n; i++) for (j = 1; j + 7 <= length(s[i]); j++) { sub8 = substr(s[i], j, 8); if (index(text, sub8)) { print "secret #" i " offset " j; break } } }' "$WORK/secrets" "$ALLOUT")"
nsec="$(wc -l < "$WORK/secrets")"
OUT="$WORK/leaks"; printf '%s\n' "$leaks" > "$OUT"
check "O1 none of $nsec secret values, nor any 8-character substring of one, in $(wc -l < "$ALLOUT") lines of output" '[[ -z "$leaks" ]] && (( nsec >= 15 ))'
# The probe itself (a negative control): a secret printed on purpose must be found.
printf 'x%sy\n' "$(sed -n 1p "$WORK/secrets" | cut -c3-11)" >> "$ALLOUT"
leaks="$(awk 'FNR == NR { s[++n] = $0; next } { text = text $0 "\n" } END {
  for (i = 1; i <= n; i++) for (j = 1; j + 7 <= length(s[i]); j++) { if (index(text, substr(s[i], j, 8))) { print i; break } } }' "$WORK/secrets" "$ALLOUT")"
check "O2 💥 the search finds 9 characters of a secret planted in the output" '[[ -n "$leaks" ]]'

echo
if (( FAILS )); then echo "FAILED: $FAILS"; exit 1; fi
echo "ALL PASS"
