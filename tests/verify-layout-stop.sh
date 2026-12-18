#!/usr/bin/env bash
#
# X49: verify stops after `compose-layout` when the app has not crossed to the current compose layout (the
# layout line in .oliva-app, compose.state.yml, compose.app.yml), instead of a cascade of red steps that each
# fail on a stack the crossing changes. An app born in a clone of this checkout cut like `release`, then one
# break at a time. Nothing is started: verify stops (or is limited to static steps) before `up`.
#
#   tests/verify-layout-stop.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK OLIVA_VERIFY_SKIP OLIVA_VERIFY_ONLY
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# The app, born once; each case starts from a copy of it.
BASE="$WORK/base"
git clone -q "$SRC" "$BASE" || exit 2
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$BASE" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$BASE" )
( cd "$BASE" && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "cut like release" && ./oliva init "Layout Stop" >/dev/null 2>&1 ) || { echo "!! could not cut and birth the app" >&2; exit 2; }
[[ -f "$BASE/.oliva-app" && -n "$BASE" ]] || exit 2

# case <name> <break shell> [OLIVA_VERIFY_ONLY]: a copy of the app, broken, then verify. Sets D and LOG.
case_() {
  D="$WORK/$1"; LOG="$WORK/$1.verify"
  cp -a "$BASE" "$D" || exit 2
  ( cd "$D" && eval "$2" ) || { echo "!! the break of $1 did not apply" >&2; exit 2; }
  ( cd "$D" && OLIVA_VERIFY_ONLY="${3:-}" timeout 600 scripts/oliva/verify.sh ) > "$LOG" 2>&1; RC=$?
  clean "$1"
}
# Nothing should start; a verify that does not stop (a regression) starts the stack: never on the host's usual
# ports (another app's dev stack holds them), and removed by its project label, even when Compose cannot resolve it.
# Host ports under 32768: above it the kernel lends them to outgoing connections, and the bind fails now and then (CI, 2026-12-18).
export GATEWAY_PORT=18091 DB_PORT=25491 RABBITMQ_PORT=25691 RABBITMQ_MANAGEMENT_PORT=25692
clean() {
  docker ps -aq --filter "label=com.docker.compose.project=$1" | xargs -r docker rm -f >/dev/null 2>&1
  docker volume ls -q --filter "label=com.docker.compose.project=$1" | xargs -r docker volume rm >/dev/null 2>&1
  docker network ls -q --filter "label=com.docker.compose.project=$1" | xargs -r docker network rm >/dev/null 2>&1
  docker images -q --filter "label=com.docker.compose.project=$1" | xargs -r docker rmi -f >/dev/null 2>&1
  docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "^$1-" | xargs -r docker rmi -f >/dev/null 2>&1
  return 0
}
stopped()  { grep -q "stopped: this app has not crossed to the" "$LOG"; }
ran()      { grep -q "^>> \[$1\]" "$LOG"; }               # the step's header: it ran
listed()   { sed -n '/── verify:/,$p' "$LOG" | grep -qE "^   [A-Z]+  $1( |\$)"; }   # listed <step>
STATIC="states compose compose-layout env app"

echo "── L1 💥 the 1.14.0 layout line, no compose.state.yml (an app synced straight from 1.14.x): stops"
case_ l1 'sed -i "s/^compose_layout=.*/compose_layout=1.14.0/" .oliva-app && git rm -q compose.state.yml && git commit -qam "as the old engine leaves it"'
check "rc 1, compose-layout FAIL naming ./oliva init --adopt" '[[ $RC == 1 ]] && sed -n "/── verify:/,\$p" "$LOG" | grep -q "FAIL  compose-layout" && grep -q "init --adopt" "$LOG"'
check "stopped, saying why" 'stopped'
check "no later step ran nor is listed (env, up, php-version)" '! ran env && ! ran up && ! ran php-version && ! listed env && ! listed php-version'
check "the summary lists only states, compose, compose-layout" '[[ "$(sed -n "/── verify:/,\$p" "$LOG" | grep -cE "^   (PASS|FAIL|SKIP|WARN) ")" == 3 ]]'

echo "── L2 💥 only compose.state.yml missing (the layout line current): stops"
case_ l2 'git rm -q compose.state.yml && git commit -qm "no state file"'
check "stopped, env never ran" '[[ $RC == 1 ]] && stopped && ! ran env'

echo "── L3 💥 only the layout line old (the state file there): stops"
case_ l3 'sed -i "s/^compose_layout=.*/compose_layout=1.14.0/" .oliva-app && git commit -qam "old line"'
check "stopped, env never ran" '[[ $RC == 1 ]] && stopped && ! ran env'

echo "── L4 💥 compose.app.yml missing: stops"
case_ l4 'git rm -q compose.app.yml && git commit -qm "no layer file"'
check "stopped, env never ran" '[[ $RC == 1 ]] && stopped && ! ran env'

echo "── L5 an edited Oliva compose file (the app crossed; its stack resolves): red, and verify goes on"
case_ l5 'echo "# an app edit" >> compose/backend/base.yml && git commit -qam "edit"' "$STATIC"
check "compose-layout FAIL naming the file, not stopped, env and app ran" '[[ $RC == 1 ]] && grep -q "compose/backend/base.yml differs" "$LOG" && ! stopped && ran env && ran app'

echo "── L6 control: the app as born, the static steps"
case_ l6 'true' "$STATIC"
check "compose-layout PASS, not stopped, env and app ran" 'sed -n "/── verify:/,\$p" "$LOG" | grep -q "PASS  compose-layout" && ! stopped && ran env && ran app'

echo "── L7 OLIVA_VERIFY_ONLY without compose-layout: the step does not run, so nothing stops on it"
case_ l7 'sed -i "s/^compose_layout=.*/compose_layout=1.14.0/" .oliva-app && git commit -qam "old line"' "states app"
check "not stopped; app ran" '! stopped && ran app'

echo
if (( FAILS == 0 )); then echo "verify-layout-stop: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "verify-layout-stop: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
