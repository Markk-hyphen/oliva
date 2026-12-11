#!/usr/bin/env bash
#
# The guards under a custom backend (docs/roadmap/epics/E-backend-slot.md, phase C, step 5):
# env check, the hybrid warning, the card's declarations in the queue/realtime/cron guards, the
# card's severities, and the deploy stopping before anything. Apps born in clones of this
# checkout cut like `release`.
#
#   tests/custom-guards.sh [workdir]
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

# Not named `cut`: the libraries sourced in subshells call coreutils cut.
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
# run <dir> <out> <bash snippet>: the snippet in the app, with Oliva's guard libraries sourced
run() { ( cd "$1" && source scripts/lib/env-check.sh && source scripts/lib/queue-guard.sh && source scripts/lib/backend-slot.sh && eval "$3" ) > "$2" 2>&1; }
decl() { sed -i "s/^$2: .*/$2: $3/" "$1/backend/CONTRACT.md"; }
profiles() { sed -i '/^COMPOSE_PROFILES=/d' "$1/.env"; [[ -n "$2" ]] && echo "COMPOSE_PROFILES=$2" >> "$1/.env"; true; }

c="$(cutapp custom)"; ( cd "$c" && ./oliva init "Custom App" --backend=custom >/dev/null 2>&1 )
d="$(cutapp default)"; ( cd "$d" && ./oliva init "Default App" >/dev/null 2>&1 )

echo "── env check"
run "$c" "$WORK/e1" 'env_check full docker compose'; rc=$?
check "custom: passes with Oliva's backend placeholders left in .env (rc $rc)" '(( rc == 0 ))'
check "custom: the backend announced as custom, saying what is not checked" 'grep -q "backend   custom (your own backend)" "$WORK/e1" && grep -q "APP_SECRET, JWT_PASSPHRASE, SYMFONY_TRUSTED_HOSTS" "$WORK/e1"'
check "custom: no JWT error although secrets/jwt is empty" '! grep -qi "JWT key pair" "$WORK/e1"'
run "$c" "$WORK/e1q" 'env_check quiet docker compose'
check "custom: announced in quiet mode too (replaced must be loud)" 'grep -q "backend   custom" "$WORK/e1q"'
printf 'MY_API_KEY  backend  secret  gen:hex32\n' > "$c/env.manifest"
printf '\nMY_API_KEY=your_api_key_here\n' >> "$c/.env.example"; printf '\nMY_API_KEY=your_api_key_here\n' >> "$c/.env"
run "$c" "$WORK/e2" 'env_check full docker compose'; rc=$?
check "💥 custom: a placeholder in the app's OWN backend secret is still an error (rc $rc)" '(( rc != 0 )) && grep -q "MY_API_KEY" "$WORK/e2"'
( cd "$c" && scripts/oliva/env.sh init >/dev/null 2>&1 ); run "$c" "$WORK/e2b" 'env_check full docker compose'; rc=$?
check "custom: env init generates it, then passes" '(( rc == 0 )) && ! grep -q "your_api_key_here" "$c/.env"'
run "$d" "$WORK/e3" 'env_check full docker compose'; rc=$?
check "default: unchanged, passes (rc $rc)" '(( rc == 0 )) && grep -q "backend   default  ok" "$WORK/e3"'
mv "$d/secrets/jwt" "$d/secrets/jwt.off"
run "$d" "$WORK/e3b" 'env_check full docker compose'; rc=$?
check "💥 default: still errors without the JWT pair" '(( rc != 0 )) && grep -q "no JWT key pair" "$WORK/e3b"'
mv "$d/secrets/jwt.off" "$d/secrets/jwt"

echo "── the hybrid (QC1)"
printf 'services:\n  gateway:\n    environment:\n      GATEWAY_BACKEND_UPSTREAM: api.elsewhere.example:80\n' > "$d/dc.hybrid.yml"
run "$d" "$WORK/h1" 'env_check full docker compose -f compose.yaml -f dc.hybrid.yml'; rc=$?
check "default backend still in the stack, gateway upstream elsewhere: warned, not an error (rc $rc)" '(( rc == 0 )) && grep -q "still runs Oliva.s default backend" "$WORK/h1" && grep -q "migrations to DATABASE_URL" "$WORK/h1"'
printf 'services:\n  gateway:\n    environment:\n      GATEWAY_BACKEND_UPSTREAM: backend:80\n' > "$d/dc.hybrid.yml"
run "$d" "$WORK/h2" 'env_check full docker compose -f compose.yaml -f dc.hybrid.yml'
check "upstream backend:80: no hybrid warning" '! grep -q "still runs Oliva.s default backend" "$WORK/h2"'
rm -f "$d/dc.hybrid.yml"

echo "── declarations: queues"
profiles "$c" ""
run "$c" "$WORK/q1" 'queue_guard docker compose'; rc=$?
check "pending: warned, not an error (rc $rc)" '(( rc == 0 )) && grep -q "Uses queues: pending" "$WORK/q1"'
decl "$c" "Uses queues" yes
run "$c" "$WORK/q2" 'queue_guard docker compose'; rc=$?
check "💥 yes, queues profile off: QUEUES WITH NO CONSUMER, naming the card (rc $rc)" '(( rc != 0 )) && grep -q "QUEUES WITH NO CONSUMER" "$WORK/q2" && grep -q "Uses queues: yes" "$WORK/q2"'
profiles "$c" queues
run "$c" "$WORK/q3" 'queue_guard docker compose'; rc=$?
check "yes, queues profile on: passes (rc $rc)" '(( rc == 0 ))'
echo 'RABBITMQ_DSN=amqp://u:p@rabbit-ext:5672/%2f' >> "$c/.env"
run "$c" "$WORK/q5" 'queue_guard docker compose $(./oliva compose-files shared)'; rc=$?
check "💥 yes, shared infra on the external broker's default vhost: SHARED VHOST (rc $rc)" '(( rc != 0 )) && grep -q "SHARED VHOST" "$WORK/q5"'
sed -i '/^RABBITMQ_DSN=amqp:\/\/u:p@rabbit-ext/d' "$c/.env"
decl "$c" "Uses queues" no
run "$c" "$WORK/q4" 'queue_guard docker compose'; rc=$?
check "no, queues profile on: inconsistency warned, not an error (rc $rc)" '(( rc == 0 )) && grep -q "Uses queues: no" "$WORK/q4"'
profiles "$c" ""

echo "── declarations: realtime"
run "$c" "$WORK/r1" 'realtime_guard docker compose'; rc=$?
check "pending: warned, not an error" '(( rc == 0 )) && grep -q "Publishes realtime: pending" "$WORK/r1"'
decl "$c" "Publishes realtime" yes
run "$c" "$WORK/r2" 'realtime_guard docker compose'; rc=$?
check "💥 yes, realtime profile off: REALTIME DECLARED WITH NO HUB (rc $rc)" '(( rc != 0 )) && grep -q "REALTIME DECLARED WITH NO HUB" "$WORK/r2"'
profiles "$c" realtime
run "$c" "$WORK/r3" 'realtime_guard docker compose'; rc=$?
check "yes, realtime profile on: passes" '(( rc == 0 ))'
decl "$c" "Publishes realtime" no
run "$c" "$WORK/r4" 'realtime_guard docker compose'; rc=$?
check "no, realtime profile on: inconsistency warned" '(( rc == 0 )) && grep -q "Publishes realtime: no" "$WORK/r4"'
decl "$c" "Publishes realtime" yes
run "$c" "$WORK/r5" 'realtime_guard docker compose'; rc=$?
check "yes with the hub only (publishing straight to MERCURE_URL): passes, no relay asked (QC10) (rc $rc)" '(( rc == 0 )) && ! grep -q "RELAY" "$WORK/r5" && [[ "$(cd "$c" && docker compose config --services | grep -c realtime-relay)" == 0 ]]'
profiles "$c" "realtime-relay"
run "$c" "$WORK/r6" 'realtime_guard docker compose'; rc=$?
check "💥 custom: the relay without the hub → RELAY WITH NO HUB (rc $rc)" '(( rc != 0 )) && grep -q "RELAY WITH NO HUB" "$WORK/r6"'
profiles "$c" ""

echo "── declarations: scheduled tasks, and the card's severities"
run "$c" "$WORK/c1" 'backend_card_guard docker compose'; rc=$?
check "fresh card: rc 0, mandatory pending named, recommended and declared summarised" '(( rc == 0 )) && grep -q "mandatory clauses still pending: Image, Server, Migrate, Seed, Signals" "$WORK/c1" && grep -q "recommended clauses pending" "$WORK/c1" && grep -q "declared clauses not stated yet" "$WORK/c1"'
check "scheduled tasks pending: warned" 'grep -q "Runs scheduled tasks: pending" "$WORK/c1"'
decl "$c" "Runs scheduled tasks" yes
run "$c" "$WORK/c2" 'backend_card_guard docker compose'; rc=$?
check "💥 yes, cron profile off: SCHEDULED TASKS DECLARED WITH NO SCHEDULER (rc $rc)" '(( rc != 0 )) && grep -q "SCHEDULED TASKS DECLARED WITH NO SCHEDULER" "$WORK/c2"'
profiles "$c" cron
run "$c" "$WORK/c3" 'backend_card_guard docker compose'; rc=$?
check "yes, cron profile on: passes" '(( rc == 0 ))'
decl "$c" "Runs scheduled tasks" no
run "$c" "$WORK/c4" 'backend_card_guard docker compose'; rc=$?
check "no, cron profile on: inconsistency warned" '(( rc == 0 )) && grep -q "Runs scheduled tasks: no" "$WORK/c4"'
profiles "$c" ""
sed -i '1,/^## Recommended clauses/ s/^Status: pending$/Status: done/' "$c/backend/CONTRACT.md"
run "$c" "$WORK/c5" 'backend_card_guard docker compose'
check "every mandatory clause done: no mandatory warning" '! grep -q "mandatory clauses still pending" "$WORK/c5"'
mv "$c/backend/CONTRACT.md" "$WORK/card.off"
run "$c" "$WORK/c6" 'backend_card_guard docker compose'; rc1=$?
run "$c" "$WORK/c6q" 'queue_guard docker compose'; rc2=$?
run "$c" "$WORK/c6r" 'realtime_guard docker compose'; rc3=$?
check "💥 card deleted: card guard, queue guard and realtime guard all error, each saying the card is missing and how to restore it (rc $rc1 $rc2 $rc3)" '(( rc1 != 0 && rc2 != 0 && rc3 != 0 )) && grep -q "cannot be read" "$WORK/c6" && grep -q "CONTRACT.md is missing" "$WORK/c6q" && grep -q "init --adopt --backend=custom" "$WORK/c6q" && grep -q "CONTRACT.md is missing" "$WORK/c6r"'
( cd "$c" && OLIVA_VERIFY_SKIP="env queue backend mounts up php-version health worker-mode dev-cache gateway mercure migrations schema phpunit prod-build gate prod-worker" scripts/oliva/verify.sh ) > "$WORK/c6v" 2>&1; vrc=$?
check "💥 card deleted: ./oliva verify step app is red" '(( vrc != 0 )) && grep -q "FAIL  app" "$WORK/c6v"'
( cd "$c" && ./oliva doctor ) > "$WORK/c6d" 2>&1
check "💥 card deleted: doctor says so in the app section" 'grep -q "backend=custom: your own backend" "$WORK/c6d" && grep -q "CONTRACT.md is missing" "$WORK/c6d"'

echo "── 💥 a real deploy with the card deleted stops before building or stopping anything"
( cd "$c" && sed -i 's#^DATABASE_URL=.*#DATABASE_URL=postgresql://u:p@postgres:5432/db#' .env && git add -A && git commit -qm "test state" )
( cd "$c" && SKIP_PULL=1 timeout 300 ./scripts/deploy.sh ) > "$WORK/dep" 2>&1; drc=$?
check "deploy aborted (rc $drc), before '>> build', BECAUSE of the card (not another guard)" '(( drc != 0 )) && grep -q "DEPLOY ABORTED" "$WORK/dep" && ! grep -q "^>> build" "$WORK/dep" && grep -q "CONTRACT.md is missing" "$WORK/dep" && grep -q "^>> env check" "$WORK/dep" && ! grep -q "environment of .* is not fit" "$WORK/dep"'
mv "$WORK/card.off" "$c/backend/CONTRACT.md"

echo "── regressions: the default's guards"
run "$d" "$WORK/g1" 'queue_guard docker compose && realtime_guard docker compose && backend_card_guard docker compose'; rc=$?
check "a default app: queue, realtime and card guards pass silently" '(( rc == 0 )) && [[ ! -s "$WORK/g1" ]]'
run "$SRC" "$WORK/g2" 'COMPOSE_PROFILES= realtime_guard docker compose'; rc=$?
check "Oliva itself (the demo publishes to Mercure), realtime profile off: REALTIME USED WITH NO HUB, as before" '(( rc != 0 )) && grep -q "REALTIME USED WITH NO HUB" "$WORK/g2"'
echo "── the relay's own profile (QC10), on Oliva itself (the demo publishes through the bus)"
run "$SRC" "$WORK/g3" 'COMPOSE_PROFILES=realtime realtime_guard docker compose'; rc=$?
check "💥 the hub without the relay (an app as it was before 1.13.0): REALTIME WITH NO RELAY, naming the fix (rc $rc)" '(( rc != 0 )) && grep -q "REALTIME WITH NO RELAY" "$WORK/g3" && grep -q "COMPOSE_PROFILES=realtime,realtime-relay" "$WORK/g3"'
run "$SRC" "$WORK/g4" 'COMPOSE_PROFILES=realtime,realtime-relay realtime_guard docker compose'; rc=$?
check "the hub and the relay: passes" '(( rc == 0 ))'
run "$SRC" "$WORK/g5" 'COMPOSE_PROFILES=realtime-relay realtime_guard docker compose'; rc=$?
check "💥 the relay without the hub: RELAY WITH NO HUB" '(( rc != 0 )) && grep -q "RELAY WITH NO HUB" "$WORK/g5"'
check "the realtime profile alone no longer starts the relay; realtime-relay does" '[[ "$(cd "$SRC" && COMPOSE_PROFILES=realtime docker compose config --services | grep -c realtime-relay)" == 0 && "$(cd "$SRC" && COMPOSE_PROFILES=realtime,realtime-relay docker compose config --services | grep -c realtime-relay)" == 1 ]]'

echo
if (( FAILS == 0 )); then echo "custom-guards: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "custom-guards: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
