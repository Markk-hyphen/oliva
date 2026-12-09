#!/usr/bin/env bash
#
# The gateway's upstream knobs (friction X26; docs/roadmap/epics/E-backend-slot-runbook-c.md, step
# 10b), static: what Compose resolves for the gateway in dev, prod, shared infra and staging, what
# `env check` says about it, the realtime guards with a hub outside the stack, and the upgrade
# action. No container is started. Apps born in clones of this checkout cut like `release`.
#
#   tests/gateway-upstreams.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset GATEWAY_BACKEND_UPSTREAM GATEWAY_REALTIME_UPSTREAM GATEWAY_FRONTEND_UPSTREAM \
      STAGING_GATEWAY_BACKEND_UPSTREAM STAGING_GATEWAY_REALTIME_UPSTREAM STAGING_GATEWAY_FRONTEND_UPSTREAM
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# Not named `cut`: the libraries sourced by run() call coreutils cut.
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
# knob <dir> <NAME> [value]: sets NAME in the app's .env (no value: removes the line)
knob() { sed -i "/^$2=/d" "$1/.env"; [[ $# -lt 3 ]] || echo "$2=$3" >> "$1/.env"; }
profiles() { knob "$1" COMPOSE_PROFILES ${2:+"$2"}; }
# gw <dir> <stack> <slot>: what the gateway of that stack resolves for the slot's upstream
gw() { ( cd "$1" && source scripts/lib/env-check.sh && eval "$(stack "$2")" config 2>/dev/null | _ec_service_env gateway | awk -F'\t' -v n="GATEWAY_${3^^}_UPSTREAM" '$1 == n { print $2 }' ); }
stack() {
  case "$1" in
    dev) echo "docker compose" ;;
    prod) echo "docker compose \$(./oliva compose-files prod)" ;;          # evaluated in the app, by eval
    shared) echo "docker compose \$(./oliva compose-files shared)" ;;
    staging) echo "docker compose -p gwapp-staging \$(./oliva compose-files staging)" ;;
  esac
}
ec() { run "$1" "$2" "env_check full $(stack "$3")"; }

d="$(cutapp default)"; ( cd "$d" && ./oliva init "Gw App" >/dev/null 2>&1 )
c="$(cutapp custom)";  ( cd "$c" && ./oliva init "Gw Custom" --backend=custom >/dev/null 2>&1 )
for a in "$d" "$c"; do ( cd "$a" && ./oliva env init --staging >/dev/null 2>&1 ); profiles "$a" ""; cp "$a/.env" "$a/.env.orig"; done
reset_env() { cp "$1/.env.orig" "$1/.env"; }
# Shared infra and staging have no local database: point it outside, as their runbooks say.
EXTDB='postgresql://app_user:s3cr3t-not-public@postgres:5432/app_db'
sed -i "s|^DATABASE_URL=.*|DATABASE_URL=$EXTDB|" "$d/.env.staging"

echo "── S1–S3 what each stack resolves"
check "S2 no knob: dev backend:80, realtime:80, frontend:3000" '[[ "$(gw "$d" dev backend) $(gw "$d" dev realtime) $(gw "$d" dev frontend)" == "backend:80 realtime:80 frontend:3000" ]]'
for s in prod shared staging; do
  check "S2 no knob: $s backend:80, realtime:80, frontend:80" '[[ "$(gw "$d" $s backend) $(gw "$d" $s realtime) $(gw "$d" $s frontend)" == "backend:80 realtime:80 frontend:80" ]]'
done
knob "$d" GATEWAY_BACKEND_UPSTREAM kb.example:80; knob "$d" GATEWAY_REALTIME_UPSTREAM kr.example:80; knob "$d" GATEWAY_FRONTEND_UPSTREAM kf.example:80
for s in dev prod shared; do
  check "S1 💥(X26) every knob in .env reaches the $s gateway" '[[ "$(gw "$d" $s backend) $(gw "$d" $s realtime) $(gw "$d" $s frontend)" == "kb.example:80 kr.example:80 kf.example:80" ]]'
done
check "S3 staging does not inherit production's knobs" '[[ "$(gw "$d" staging backend) $(gw "$d" staging realtime) $(gw "$d" staging frontend)" == "backend:80 realtime:80 frontend:80" ]]'
knob "$d" STAGING_GATEWAY_FRONTEND_UPSTREAM sf.example:80
check "S3 staging takes STAGING_GATEWAY_FRONTEND_UPSTREAM" '[[ "$(gw "$d" staging frontend)" == sf.example:80 ]]'
check "S3 ...and production does not" '[[ "$(gw "$d" prod frontend)" == kf.example:80 ]]'
knob "$d" GATEWAY_FRONTEND_UPSTREAM ""
check "S2 an empty value is the default (dev frontend:3000, prod frontend:80)" '[[ "$(gw "$d" dev frontend) $(gw "$d" prod frontend)" == "frontend:3000 frontend:80" ]]'
check "S1 custom app: the knob reaches its dev gateway too (the copied gateway block)" 'knob "$c" GATEWAY_FRONTEND_UPSTREAM kf.example:80; [[ "$(gw "$c" dev frontend)" == kf.example:80 ]]'
knob "$c" GATEWAY_FRONTEND_UPSTREAM
for n in BACKEND REALTIME FRONTEND; do knob "$d" GATEWAY_${n}_UPSTREAM; knob "$d" STAGING_GATEWAY_${n}_UPSTREAM; done

echo "── S4 the parser"
run "$d" "$WORK/p" '
  for v in "https://api.example.com" "api.example.com:8443" "10.0.0.5" "[fd00::1]:8080" "http://x.internal:8080/" "a:80 b:81"; do
    printf "%s|" "$v"; _ec_upstreams "$v" | tr "\t\n" ",;"; echo
  done'
check "S4 💥 https://host → that host, :443, not a host named \"https\"" 'grep -qxF "https://api.example.com|api.example.com,443,https;" "$WORK/p"'
check "S4 host:port, a bare IP (:80), [v6]:port, a trailing path" 'grep -qxF "api.example.com:8443|api.example.com,8443,;" "$WORK/p" && grep -qxF "10.0.0.5|10.0.0.5,80,;" "$WORK/p" && grep -qxF "[fd00::1]:8080|fd00::1,8080,;" "$WORK/p" && grep -qxF "http://x.internal:8080/|x.internal,8080,http;" "$WORK/p"'
check "S4 several upstreams in one value: every one" 'grep -qxF "a:80 b:81|a,80,;b,81,;" "$WORK/p"'
run "$d" "$WORK/p2" '_ec_upstream_replaced backend "backend:80" && echo R1; _ec_upstream_replaced backend "backend:80 api.example.com" >/dev/null && echo "R2 $(_ec_upstream_replaced backend "backend:80 api.example.com")"; _ec_upstream_replaced realtime "backend:80" || echo NR3'
check "S4 REPLACED when any upstream is not Oliva's; realtime still accepts 1.9.0's backend" '! grep -q R1 "$WORK/p2" && grep -qx "R2 backend api.example.com" "$WORK/p2" && grep -qx NR3 "$WORK/p2"'

echo "── S5–S6 an upstream that goes nowhere"
ec "$d" "$WORK/n0" prod; rc=$?
check "baseline: prod without knobs passes (rc $rc)" '(( rc == 0 )) && ! grep -q "UPSTREAM" "$WORK/n0"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM frontend:3000
ec "$d" "$WORK/n1" prod; rc=$?
check "S5 💥 frontend:3000 in a production .env: error, says Vite's dev port (rc $rc)" '(( rc != 0 )) && grep -q "GATEWAY_FRONTEND_UPSTREAM in .env sends / to frontend:3000, Vite.s dev port" "$WORK/n1"'
ec "$d" "$WORK/n2" dev; rc=$?
check "S5 frontend:3000 in dev: Oliva's default, silent (rc $rc)" '(( rc == 0 )) && ! grep -q "UPSTREAM" "$WORK/n2"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM frontend:80
ec "$d" "$WORK/n3" dev; rc=$?
check "S5 💥 frontend:80 in dev: error (rc $rc)" '(( rc != 0 )) && grep -q "in dev the frontend is Vite on :3000" "$WORK/n3"'
ec "$d" "$WORK/n3p" prod; rc=$?
check "S5 frontend:80 in prod: Oliva's default, silent (rc $rc)" '(( rc == 0 )) && ! grep -q "UPSTREAM" "$WORK/n3p"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM probe-nginx:80
ec "$d" "$WORK/n4" prod; rc=$?
check "S6 💥 a bare name that is not a service of a standalone stack: error, goes nowhere (rc $rc)" '(( rc != 0 )) && grep -q "sends / to \"probe-nginx\", which goes nowhere" "$WORK/n4"'
ec "$d" "$WORK/n4d" dev; rc=$?
check "S6 the same in dev: error too (dev is standalone) (rc $rc)" '(( rc != 0 )) && grep -q "which goes nowhere" "$WORK/n4d"'
sed -i "s|^DATABASE_URL=.*|DATABASE_URL=$EXTDB|" "$d/.env"
ec "$d" "$WORK/n5" shared; rc=$?
check "S6 the same on shared infra: a warning (maybe an alias on proxy_net), not an error (rc $rc)" '(( rc == 0 )) && grep -q "may be another project.s alias on proxy_net" "$WORK/n5" && grep -q "frontend  REPLACED" "$WORK/n5"'
for v in "api.example.com:80" "https://app.example.org" "10.0.0.5:8080"; do
  knob "$d" GATEWAY_FRONTEND_UPSTREAM "$v"
  ec "$d" "$WORK/n6" prod; rc=$?
  check "S6 external \"$v\" on standalone prod: REPLACED, no error (rc $rc)" '(( rc == 0 )) && grep -q "frontend  REPLACED" "$WORK/n6" && ! grep -q "goes nowhere" "$WORK/n6" && ! grep -q "\"https\"" "$WORK/n6"'
done
knob "$d" GATEWAY_FRONTEND_UPSTREAM "app.example.org:80 typo-name:80"
ec "$d" "$WORK/n7" prod; rc=$?
check "S6 💥 two upstreams, the second goes nowhere: error naming it (rc $rc)" '(( rc != 0 )) && grep -q "\"typo-name\", which goes nowhere" "$WORK/n7"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM; knob "$d" GATEWAY_BACKEND_UPSTREAM backend:80
ec "$d" "$WORK/n8" prod; rc=$?
check "S6 a knob equal to Oliva's default: silent, not REPLACED (rc $rc)" '(( rc == 0 )) && ! grep -q "backend   REPLACED\|UPSTREAM" "$WORK/n8"'
reset_env "$d"

echo "── S7 a knob that loses"
knob "$d" GATEWAY_FRONTEND_UPSTREAM app.example.org:80
printf 'services:\n  gateway:\n    environment:\n      GATEWAY_FRONTEND_UPSTREAM: frontend:3000\n' > "$d/dc.literal.yml"
run "$d" "$WORK/l1" 'env_check full docker compose -f compose.yaml -f dc.literal.yml'; rc=$?
check "S7 a literal in a compose file wins: warned, naming the compose entry (rc $rc)" '(( rc == 0 )) && grep -q "GATEWAY_FRONTEND_UPSTREAM=app.example.org:80 in .env does not reach the gateway (it resolves \"frontend:3000\"): an .environment:. entry" "$WORK/l1"'
rm -f "$d/dc.literal.yml"
run "$d" "$WORK/l2" 'GATEWAY_FRONTEND_UPSTREAM=shell.example:80; export GATEWAY_FRONTEND_UPSTREAM; env_check full docker compose'; rc=$?
check "S7 an exported shell variable wins: warned, saying so (rc $rc)" '(( rc == 0 )) && grep -q "your shell exports GATEWAY_FRONTEND_UPSTREAM, which wins over .env" "$WORK/l2"'
ec "$d" "$WORK/l3" dev
check "S7 the knob reaches: no such warning" '! grep -q "does not reach the gateway" "$WORK/l3"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM

echo "── S8 staging"
ec "$d" "$WORK/t0" staging; rc=$?
check "baseline: staging without knobs passes, nothing announced (rc $rc)" '(( rc == 0 )) && ! grep -q "UPSTREAM\|\(backend\|realtime\|frontend\) *REPLACED" "$WORK/t0"'
knob "$d" GATEWAY_BACKEND_UPSTREAM api.example.com:80
ec "$d" "$WORK/t1" staging; rc=$?
check "S8 production replaces the backend, staging does not mirror it: announced (rc $rc)" '(( rc == 0 )) && grep -q "production routes /api and /health to \"api.example.com:80\" (GATEWAY_BACKEND_UPSTREAM); staging never inherits it" "$WORK/t1" && ! grep -q "backend   REPLACED" "$WORK/t1"'
knob "$d" STAGING_GATEWAY_BACKEND_UPSTREAM api.example.com:80
ec "$d" "$WORK/t2" staging; rc=$?
check "S8 staging shares production's backend on purpose: announced every run (rc $rc)" '(( rc == 0 )) && grep -q "staging shares production.s backend \"api.example.com:80\"" "$WORK/t2"'
check "S8 the hybrid warning on staging names STAGING_GATEWAY_BACKEND_UPSTREAM" 'grep -q "set STAGING_GATEWAY_BACKEND_UPSTREAM back to backend:80" "$WORK/t2"'
knob "$d" STAGING_GATEWAY_BACKEND_UPSTREAM staging-api.example.com:80
ec "$d" "$WORK/t3" staging
check "S8 staging with a backend of its own: neither announcement" '! grep -q "staging never inherits\|staging shares" "$WORK/t3"'
knob "$d" GATEWAY_FRONTEND_UPSTREAM cdn.example.com:443; knob "$d" STAGING_GATEWAY_FRONTEND_UPSTREAM cdn.example.com:443
ec "$d" "$WORK/t4" staging
check "S8 sharing production's external frontend is not announced as a risk" '! grep -q "shares production.s frontend" "$WORK/t4"'
knob "$d" STAGING_GATEWAY_FRONTEND_UPSTREAM nowhere-name:80
ec "$d" "$WORK/t5" staging; rc=$?
check "S8 a bare name in a staging knob (shared infra): warned with the STAGING_ name (rc $rc)" '(( rc == 0 )) && grep -q "STAGING_GATEWAY_FRONTEND_UPSTREAM in .env sends / to \"nowhere-name\"" "$WORK/t5"'
for n in BACKEND REALTIME FRONTEND; do knob "$d" GATEWAY_${n}_UPSTREAM; knob "$d" STAGING_GATEWAY_${n}_UPSTREAM; done

echo "── S9 a Mercure hub outside the stack"
mkdir -p "$d/backend/src/Gw"; printf '<?php\n// uses Symfony\\Component\\Mercure\\Update\n' > "$d/backend/src/Gw/Pub.php"
P="$(stack prod)"
run "$d" "$WORK/m1" "realtime_guard $P"; rc=$?
check "baseline 💥 default: Mercure used, no hub, no knob: REALTIME USED WITH NO HUB (rc $rc)" '(( rc != 0 )) && grep -q "REALTIME USED WITH NO HUB" "$WORK/m1"'
knob "$d" GATEWAY_REALTIME_UPSTREAM hub.example.com:80
run "$d" "$WORK/m2" "realtime_guard $P"; rc=$?
check "S9 💥 default: external hub without the relay: REALTIME WITH NO RELAY (rc $rc)" '(( rc != 0 )) && grep -q "REALTIME WITH NO RELAY" "$WORK/m2" && grep -q "realtime-relay alone" "$WORK/m2"'
profiles "$d" realtime-relay
run "$d" "$WORK/m3" "realtime_guard $P"; rc=$?
check "S9 default: external hub + relay: passes, announced (rc $rc)" '(( rc == 0 )) && grep -q "served outside this stack by \"hub.example.com\"" "$WORK/m3" && ! grep -q "RELAY WITH NO HUB" "$WORK/m3"'
knob "$d" GATEWAY_REALTIME_UPSTREAM
run "$d" "$WORK/m4" "realtime_guard $P"; rc=$?
check "S9 💥 default: relay only, no knob: still RELAY WITH NO HUB, and the fix names the knob (rc $rc)" '(( rc != 0 )) && grep -q "RELAY WITH NO HUB" "$WORK/m4" && grep -q "GATEWAY_REALTIME_UPSTREAM" "$WORK/m4"'
knob "$d" GATEWAY_REALTIME_UPSTREAM hub.example.com:80
ec "$d" "$WORK/m5" prod; rc=$?
check "S9 💥 env check: external hub while MERCURE_URL still points at Oliva's hub: error (rc $rc)" '(( rc != 0 )) && grep -q "MERCURE_URL still points at \"realtime\"" "$WORK/m5" && grep -q "realtime  REPLACED" "$WORK/m5"'
sed -i 's|^MERCURE_URL=.*|MERCURE_URL=https://hub.example.com/.well-known/mercure|' "$d/.env.backend"
ec "$d" "$WORK/m6" prod; rc=$?
check "S9 env check: MERCURE_URL at the external hub: passes (rc $rc)" '(( rc == 0 )) && ! grep -q "MERCURE_URL" "$WORK/m6"'
git -C "$d" checkout -q .env.backend; knob "$d" GATEWAY_REALTIME_UPSTREAM; profiles "$d" ""; rm -r "$d/backend/src/Gw"

sed -i "s/^Publishes realtime: .*/Publishes realtime: yes/" "$c/backend/CONTRACT.md"
run "$c" "$WORK/m7" "realtime_guard $P"; rc=$?
check "baseline 💥 custom: declared yes, no hub, no knob: REALTIME DECLARED WITH NO HUB (rc $rc)" '(( rc != 0 )) && grep -q "REALTIME DECLARED WITH NO HUB" "$WORK/m7"'
knob "$c" GATEWAY_REALTIME_UPSTREAM https://hub.example.com
run "$c" "$WORK/m8" "realtime_guard $P"; rc=$?
check "S9 custom: declared yes, external hub: passes, announced (rc $rc)" '(( rc == 0 )) && grep -q "served outside this stack by \"hub.example.com\"" "$WORK/m8"'
profiles "$c" realtime-relay
run "$c" "$WORK/m9" "realtime_guard $P"; rc=$?
check "S9 custom: the relay with an external hub: passes (rc $rc)" '(( rc == 0 )) && ! grep -q "RELAY WITH NO HUB" "$WORK/m9"'
knob "$c" GATEWAY_REALTIME_UPSTREAM; profiles "$c" ""

echo "── S10 the upgrade action"
run "$d" "$WORK/u1" 'source scripts/lib/upgrade-guards.sh; lint_upgrade_actions 1.13.0 && echo LINT-OK'
check "S10 the 1.13.0 actions pass release.sh's lint" 'grep -qx LINT-OK "$WORK/u1"'
# --allow-empty: the checkout may already be at 1.13.0; a failed commit used to skip the ack below.
( cd "$d" && echo 1.13.0 > OLIVA_VERSION && git commit -qam "as 1.13.0" --allow-empty; mkdir -p .oliva && echo 1.12.1 > .oliva/acked-version )
run "$d" "$WORK/u2" 'source scripts/lib/upgrade-guards.sh; pending_upgrade_actions host'
check "S10 the [host] action about the knobs is pending on a host acked at 1.12.1" 'grep -q "\[host\] The gateway.s upstream knobs" "$WORK/u2"'

echo
if (( FAILS == 0 )); then echo "gateway-upstreams: every assertion held"; else echo "gateway-upstreams: $FAILS FAILED (outputs in $WORK)"; fi
exit $(( FAILS > 0 ))
