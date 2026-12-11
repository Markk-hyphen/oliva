#!/usr/bin/env bash
#
# `./oliva init --backend=custom`, the card and its parser (docs/roadmap/epics/E-backend-slot.md,
# phase C, step 1), by the real path: apps born in throwaway clones of THIS checkout, cut like
# release.sh cuts `release` (Oliva's project paths removed), then `./oliva init`.
#
#   tests/init-custom.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# cut <name>: a clone of this checkout's working tree (committed), cut like `release`.
# Not named `cut`: the libraries sourced in subshells call coreutils cut.
cutapp() {
  local dir="$WORK/$1"
  git clone -q "$SRC" "$dir" || return 1
  # carry this checkout's uncommitted changes, so the test runs what is on disk
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm "this checkout's working tree" --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
    && git commit -qm "cut like release" ) >/dev/null || return 1
  echo "$dir"
}

echo "── B1 birth with --backend=custom"
d="$(cutapp b1)"; ( cd "$d" && ./oliva init "Custom App" --backend=custom > "$d.out" 2>&1 ); rc=$?
check "init rc 0" '(( rc == 0 ))'
check "backend=custom in .oliva-app" 'grep -qx "backend=custom" "$d/.oliva-app"'
check "backend/ holds only the scaffold (Dockerfile, CONTRACT.md)" '[[ "$(cd "$d/backend" && ls -A | sort | tr "\n" " ")" == "CONTRACT.md Dockerfile " ]]'
check "no PHP or composer file outside scripts/" '[[ -z "$(cd "$d" && git ls-files | grep -vE "^scripts/" | grep -E "\.php$|\.php\.example$|composer\.(json|lock)$|symfony\.lock$")" ]]'
check "docs/examples/ gone" '[[ ! -e "$d/docs/examples" ]]'
check ".env.backend without FrankenPHP/Caddy variables, with MERCURE_URL" '! grep -qE "^(SERVER_NAME|CADDY_|WORKER_CONSUME_ARGS)" "$d/.env.backend" && grep -q "^MERCURE_URL=" "$d/.env.backend"'
check "env init: secrets/jwt/ exists and is empty (PF2)" '[[ -d "$d/secrets/jwt" && -z "$(ls -A "$d/secrets/jwt")" ]]'
check "env init: no JWT key pair, APP_SECRET/JWT_PASSPHRASE not generated" '[[ ! -e "$d/secrets/jwt/private.pem" ]] && ! grep -q "APP_SECRET.*generated\|JWT_PASSPHRASE.*generated" "$d.out"'
check "env init: the realtime and database secrets still generated" 'grep -q "MERCURE_PUBLISHER_JWT_KEY.*generated" "$d.out" && grep -q "POSTGRES_PASSWORD.*generated" "$d.out"'
check "the birth output states the price" 'grep -q "backend/ is yours" "$d.out" && grep -q "Yours from now on" "$d.out" && grep -q "Still Oliva" "$d.out" && grep -q "SKIP (backend=custom" "$d.out"'
check "the birth output says it is a birth choice" 'grep -q "This is a birth choice" "$d.out"'
check "the card says it too" 'grep -q "A birth choice" "$d/backend/CONTRACT.md"'
check "the birth output names the next steps" 'grep -q "Fill the .app. stage" "$d.out" && grep -q "./oliva conformance" "$d.out"'
check "the README shows this backend's commands, not bin/console" '! grep -q "bin/console" "$d/README.md" && grep -q "./oliva conformance" "$d/README.md"'
check "everything committed" '[[ -z "$(git -C "$d" status --porcelain)" ]]'
check "the card parses: 14 clauses pending, 3 declarations pending" '( cd "$d" && source scripts/lib/backend-slot.sh && oliva_card_read ) > "$d.card" && [[ $(grep -c "^clause.*pending$" "$d.card") == 14 && $(grep -c "^decl.*pending$" "$d.card") == 3 ]]'
( cd "$d" && docker build -q --target prod backend > "$d.build" 2>&1 ); brc=$?
check "the unfilled scaffold fails the build, pointing to the file" '(( brc != 0 )) && grep -q "backend/Dockerfile is not filled yet" "$d.build"'

echo "── B2 the scaffold, filled with only the app stage"
sed -i 's#^FROM busybox:1.36 AS app$#FROM busybox:1.36 AS app\nRUN printf "\#!/bin/sh\\necho migrate\\n" > /bin/oliva-migrate \&\& chmod +x /bin/oliva-migrate#; /not filled yet/d' "$d/backend/Dockerfile"
sed -i 's|^#   COPY oliva-seed /usr/local/bin/oliva-seed$|RUN printf "\#!/bin/sh\\necho nothing to seed\\n" > /bin/oliva-seed \&\& chmod +x /bin/oliva-seed|' "$d/backend/Dockerfile"
for t in prod staging dev; do docker build -q --target "$t" -t "init-test-$t" "$d/backend" >/dev/null 2>&1 || bad "build $t"; done
has() { docker run --rm --entrypoint sh "init-test-$1" -c "command -v $2" >/dev/null 2>&1; }
check "prod: oliva-migrate, no oliva-seed" 'has prod oliva-migrate && ! has prod oliva-seed'
check "staging and dev: oliva-migrate and oliva-seed" 'has staging oliva-migrate && has staging oliva-seed && has dev oliva-seed'
docker rmi -f init-test-prod init-test-staging init-test-dev >/dev/null 2>&1

echo "── B3 💥 the card"
card="$d/backend/CONTRACT.md"; cp "$card" "$card.orig"
rd() { ( cd "$d" && source scripts/lib/backend-slot.sh && oliva_card_read ) >/dev/null 2> "$d.err"; }
sed -i '0,/^Status: pending$/s//Status: finished/' "$card"
rd; check "Status: finished → error naming the line and the value" '[[ $? -ne 0 ]] || true; grep -qE "CONTRACT.md:[0-9]+: clause \"Image\": \"Status: finished\"" "$d.err"'
cp "$card.orig" "$card"; sed -i 's/^### Seed$/### Seeding/' "$card"
rd; check "a clause heading renamed → \"Seed\" missing" 'grep -q "clause \"Seed\" (mandatory) is missing" "$d.err"'
cp "$card.orig" "$card"; sed -i 's/^Uses queues: pending$/Uses queues: maybe/' "$card"
rd; check "a declaration with another value → error" 'grep -q "\"Uses queues: maybe\"" "$d.err"'
cp "$card.orig" "$card"; sed -i '/^Runs scheduled tasks:/d' "$card"
rd; check "a declaration line deleted → error" 'grep -q "\"Runs scheduled tasks: pending|yes|no\" is missing" "$d.err"'
cp "$card.orig" "$card"; sed -i 's/$/\r/' "$card"
( cd "$d" && source scripts/lib/backend-slot.sh && oliva_card_read ) > "$d.crlf" 2>/dev/null; crc=$?
check "CRLF line endings tolerated" '(( crc == 0 )) && [[ $(grep -c "^clause" "$d.crlf") == 14 ]]'
cp "$card.orig" "$card"; sed -i '0,/^Status: pending$/s//Status: done/' "$card"
check "a clause marked done is read as done" 'grep -qx "clause	mandatory	Image	done" <<< "$( cd "$d" && source scripts/lib/backend-slot.sh && oliva_card_read )"'
rm -f "$card"
rd; rc=$?
check "the card deleted → error that says how to restore it" '(( rc != 0 )) && grep -q "is missing" "$d.err" && grep -q "init --adopt --backend=custom" "$d.err"'
cp "$card.orig" "$card"; rm -f "$card.orig"

echo "── B4 💥 refusals"
d4="$(cutapp b4)"
( cd "$d4" && ./oliva init x --backend=custom --demo ) > "$d4.out" 2>&1; rc=$?
check "--demo with --backend=custom refused, saying why" '(( rc != 0 )) && grep -q "do not go together" "$d4.out" && [[ ! -f "$d4/.oliva-app" ]]'
( cd "$d4" && ./oliva init x --backend=python ) > "$d4.out" 2>&1; rc=$?
check "--backend=python refused, naming the two values" '(( rc != 0 )) && grep -q "backend=default" "$d4.out" && grep -q "backend=custom" "$d4.out" && [[ ! -f "$d4/.oliva-app" ]]'
( cd "$d4" && ./oliva init x --backend=default ) > "$d4.out" 2>&1; rc=$?
check "--backend=default: an ordinary birth (no-op flag)" '(( rc == 0 )) && ! grep -q "^backend=" "$d4/.oliva-app" && [[ -f "$d4/backend/src/Kernel.php" && -f "$d4/secrets/jwt/private.pem" ]]'
( cd "$d4" && ./oliva init --adopt --backend=custom ) > "$d4.out" 2>&1; rc=$?
check "declaring custom on an app whose backend/ is still the default: refused, nothing changed" '(( rc != 0 )) && grep -q "still Oliva.s default backend" "$d4.out" && ! grep -q "^backend=" "$d4/.oliva-app" && [[ -z "$(git -C "$d4" status --porcelain)" ]]'

echo "── B5 declaring a backend already replaced by hand (--adopt --backend=custom)"
( cd "$d4" && git rm -rq backend && mkdir -p backend && printf 'FROM python:3.12-slim AS app\nFROM app AS prod\nFROM app AS staging\nFROM staging AS dev\n' > backend/Dockerfile \
  && echo 'print(1)' > backend/app.py && git add -A && git commit -qm "replaced by hand" )
( cd "$d4" && ./oliva init --adopt --backend=custom ) > "$d4.out" 2>&1; rc=$?
check "declared: marker line, card created, nothing deleted, committed" '(( rc == 0 )) && grep -qx "backend=custom" "$d4/.oliva-app" && [[ -f "$d4/backend/CONTRACT.md" && -f "$d4/backend/app.py" ]] && [[ -z "$(git -C "$d4" status --porcelain)" ]]'
check "the declaration states the price too" 'grep -q "backend/ is yours" "$d4.out"'
( cd "$d4" && ./oliva init --adopt --backend=custom ) > "$d4.out" 2>&1; rc=$?
check "declaring twice: refused, nothing to do" '(( rc != 0 )) && grep -q "already declared" "$d4.out"'

echo "── B7 --demo turns on the hub AND its relay (two profiles since 1.13.0, QC10)"
d7="$(cutapp b7)"; ( cd "$d7" && ./oliva init "Demo App" --demo > "$d7.out" 2>&1 ); rc=$?
check "rc 0, COMPOSE_PROFILES=realtime,realtime-relay in .env" '(( rc == 0 )) && grep -qx "COMPOSE_PROFILES=realtime,realtime-relay" "$d7/.env"'
check "the stack resolves both services" '[[ "$(cd "$d7" && docker compose config --services | grep -cE "^realtime(-relay)?$")" == 2 ]]'

echo "── B6 regression: a default birth is what it was"
d6="$(cutapp b6)"; ( cd "$d6" && ./oliva init "Plain App" > "$d6.out" 2>&1 ); rc=$?
check "rc 0, no backend line, the default backend, JWT pair generated" '(( rc == 0 )) && ! grep -q "^backend=" "$d6/.oliva-app" && [[ -f "$d6/backend/src/Kernel.php" && -f "$d6/secrets/jwt/private.pem" ]]'
check "APP_SECRET and JWT_PASSPHRASE generated as before" 'grep -q "APP_SECRET.*generated" "$d6.out" && grep -q "JWT_PASSPHRASE.*generated" "$d6.out"'
check "no price text in a default birth" '! grep -q "backend/ is yours" "$d6.out"'

echo
if (( FAILS == 0 )); then echo "init-custom: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "init-custom: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
