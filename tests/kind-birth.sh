#!/usr/bin/env bash
#
# An app born with an official kind (official kinds, C2), by the real path: clones of this checkout cut like
# `release`, carrying the test kind (tests/lib/testkind.sh: Oliva ships none yet), then `./oliva init
# --backend=testkind`. What it is born with, every refusal (nothing written), its variables in every stack, the
# compose guard by kind (OS23). With --live: built, `./oliva conformance`, `./oliva verify`, doctor.
#
#   tests/kind-birth.sh [--live] [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
LIVE=0; [[ "${1:-}" == --live ]] && { LIVE=1; shift; }
source "$SRC/tests/lib/workdir.sh"; source "$SRC/tests/lib/testkind.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2
oliva_test_guard_src "$SRC"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
K=scripts/oliva/kinds/backend/testkind
# Every path below starts with ${d:?} (or a copy's own variable, checked here): an app that was not made must stop
# the test. With an empty one, `cd ""` stays in this checkout and the resets below would run on it.
cutapp() {
  local dir="$WORK/$1"
  git clone -q "$SRC" "$dir" || return 1
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm "this checkout's working tree" --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) ) >/dev/null || return 1
  if [[ "${2:-kind}" == kind ]]; then
    testkind_write "$dir/$K" || return 1
    printf 'TESTKIND_SECRET backend secret gen:hex32\nTESTKIND_API backend plain -\n' > "$dir/$K/env.manifest"
  fi
  ( cd "$dir" && git add -A && git commit -qm "cut like release" ) >/dev/null || return 1
  echo "$dir"
}
no_app() { echo "kind-birth: could not make the app's copy"; exit 2; }

echo "── born with a kind"
d="$(cutapp kind-app)" || no_app
( cd "${d:?}" && ./oliva init "Kind App" --backend=testkind > "$d.out" 2>&1 ); rc=$?
check "init rc 0 (rc $rc)" '(( rc == 0 ))'
check "everything committed" '[[ -z "$(git -C "$d" status --porcelain)" ]]'
check "the marker: the kind, and the version its files came from" 'grep -qx "backend=testkind" "$d/.oliva-app" && grep -qx "backend_from=$(cat "$SRC/OLIVA_VERSION")" "$d/.oliva-app"'
slotfiles() { ( cd "${1:?}" && git ls-files -s -- backend docs/examples compose/backend/dev.yml 'compose/backend/dev.*' .env.backend | sort -u | awk '{ print $1, $2, $4 }' ); }
want="$(cd "${d:?}" && awk '$1 ~ /^(owned|shared|app|lock)$/ { print ($3 == "755" ? "100755" : "100644"), $2 }' "$K/kind.txt" | while read -r m f; do echo "$m $(git hash-object "$K/files/$f") $f"; done | LC_ALL=C sort -k3)"
check "the slot's paths hold the kind's files, bytes and modes, and nothing of the default's" '[[ -n "$want" && "$(slotfiles "$d" | LC_ALL=C sort -k3)" == "$want" ]]'
same_levels() { local l; for l in base prod shared staging; do cmp -s "$SRC/compose/backend/$l.yml" "${d:?}/compose/backend/$l.yml" || return 1; done; }
check "base, prod, shared and staging are still Oliva's" same_levels
check "its variables: the secret generated, the default's not" 'grep -qE "^TESTKIND_SECRET=[0-9a-f]{64}$" "$d/.env" && ! grep -qE "(APP_SECRET|JWT_PASSPHRASE).*generated" "$d.out" && [[ ! -e "$d/secrets/jwt/private.pem" ]]'
check "the README shows no bin/console" '! grep -q "bin/console" "$d/README.md" && grep -q "./oliva conformance" "$d/README.md"'
check "the birth says what it is, and not that backend/ is the person's alone" 'grep -q "with the official testkind backend" "$d.out" && ! grep -q "is yours" "$d.out"'
inapp() { ( cd "${d:?}" && bash -c 'set -euo pipefail; source scripts/lib/compose-files.sh; source scripts/lib/compose-layout.sh; "$@"' _ "$@" ) > "$WORK/out" 2>&1; }
says() { grep -qF -- "$1" "$WORK/out"; }
check "the states and the compose layout: green, silent" 'inapp oliva_states_check && [[ ! -s "$WORK/out" ]] && inapp compose_layout_print && [[ ! -s "$WORK/out" ]]'
( cd "${d:?}" && ./oliva env init --staging >/dev/null 2>&1 )
for s in dev prod shared staging; do
  # shellcheck disable=SC2046  # compose-files prints arguments
  if ( cd "${d:?}" && docker compose $(./oliva compose-files "$s") --profile '*' config -q ) > "$WORK/out" 2>&1; then ok "compose resolves $s"; else bad "compose $s: $(cat "$WORK/out")"; fi
done

echo "── its variables in env check"
envcheck() { ( cd "${d:?}" && ./oliva env check "$@" ) > "$WORK/out" 2>&1; }
envcheck; rc=$?
check "dev: green, naming where they come from" '(( rc == 0 )) && says "an official backend of Oliva" && says "its own come from $K/env.manifest"'
envcheck --staging
check "staging: TESTKIND_API asked for, not inherited unseen" 'says "TESTKIND_API is not in .env.staging"'
val() { sed -n "s/^$2=//p" "${d:?}/$1"; }
check "staging has a secret of its own" '[[ "$(val .env.staging TESTKIND_SECRET)" =~ ^[0-9a-f]{64}$ && "$(val .env.staging TESTKIND_SECRET)" != "$(val .env TESTKIND_SECRET)" ]]'
cp "${d:?}/.env" "$WORK/env"; sed -i 's/^TESTKIND_SECRET=.*/TESTKIND_SECRET=changeme/' "${d:?}/.env"; envcheck; rc=$?
check "💥 a placeholder in the kind's secret: red" '(( rc != 0 )) && says TESTKIND_SECRET'; cp "$WORK/env" "${d:?}/.env"
cp "${d:?}/compose.app.yml" "$WORK/app.yml"
printf 'services:\n  spy:\n    image: busybox:1.36\n    networks: [app_network]\n    environment: { X: "${TESTKIND_SECRET}" }\n' > "${d:?}/compose.app.yml"; envcheck; rc=$?
check "💥 the kind's secret reaching a service of the app: red" '(( rc != 0 )) && says "spy" && says "TESTKIND_SECRET"'
printf 'services:\n  backend:\n    environment: { TESTKIND_API: x }\n' > "${d:?}/compose.app.yml"
# Declared by the app too: without the kind's variables counted as Oliva's, the layer would let it through.
echo 'TESTKIND_API backend plain -' >> "${d:?}/env.manifest"
( cd "${d:?}" && OLIVA_VERIFY_ONLY=layer ./oliva verify ) > "$WORK/out" 2>&1; rc=$?
check "💥 the app's layer setting a variable of the kind's: red" '(( rc != 0 )) && says "sets TESTKIND_API, one of Oliva"'; git -C "${d:?}" reset -q --hard

echo "── 💥 the compose guard by kind (OS23)"
red() {   # red <name> <message> [<lines>]: the layout is red, for that reason only; then the copy is put back
  if inapp compose_layout_print; then bad "$1: green"
  elif says "$2" && [[ "$(grep -c '^!!' "$WORK/out")" == "${3:-1}" ]]; then ok "$1: red, the fix named"
  else bad "$1: $(cat "$WORK/out")"; fi
  git -C "${d:?}" reset -q --hard && git -C "${d:?}" clean -fdq compose
}
render() { ( cd "${d:?}" && bash -c 'source scripts/lib/compose-files.sh; oliva_render_state' ); }
echo '# x' >> "${d:?}/compose/backend/dev.yml";              red "an edited dev.yml" "restore it: cp $K/files/compose/backend/dev.yml compose/backend/dev.yml"
git -C "${d:?}" rm -q compose/backend/dev.queue.yml; render; red "a missing dev.queue.yml" "compose/backend/dev.queue.yml is missing: the testkind backend ships it"
cp "$SRC/compose/backend/dev.queue.yml" "${d:?}/compose/backend/"; red "the default's dev.queue.yml in its place" "compose/backend/dev.queue.yml differs from the testkind backend's"
cp "$SRC/compose/backend/dev.scheduler+database.yml" "${d:?}/compose/backend/"; render; red "a file the kind does not ship" "compose/backend/dev.scheduler+database.yml is not one of the testkind backend's"
echo '# x' >> "${d:?}/compose/backend/prod.yml";             red "an edited prod.yml" "compose/backend/prod.yml differs from Oliva"
git -C "${d:?}" rm -q "$K/files/backend/probe.py";           red "a kind that cannot be read" "the testkind kind cannot be read" 2

echo "── with slots left out"
first="$d"; a="$(cutapp kind-lean)" || no_app; d="$a"
( cd "${d:?}" && ./oliva init "Lean" --backend=testkind --queue=absent --scheduler=absent --realtime=default > "$a.out" 2>&1 ); rc=$?
check "born (rc $rc), without the kind's dev files for them" '(( rc == 0 )) && [[ ! -e "$a/compose/backend/dev.queue.yml" && ! -e "$a/compose/backend/dev.scheduler.yml" && -e "$a/compose/backend/dev.yml" ]]'
check "the layout green" 'inapp oliva_states_check && inapp compose_layout_print && [[ ! -s "$WORK/out" ]]'
check "realtime asked for: the hub, and no relay (the kind posts to the hub itself)" '[[ "$(val .env COMPOSE_PROFILES | tail -1)" == realtime ]]'
cp "$first/compose/backend/dev.queue.yml" "${d:?}/compose/backend/"; red "💥 the absent queue's dev file back" "is a file of a slot this app left out (backend queue)"
d="$first"

echo "── refusals: nothing written"
snap() { git -C "${1:?}" rev-parse HEAD; git -C "$1" status --porcelain --ignored; git -C "$1" remote; git -C "$1" branch; }
refuse() {   # refuse <name> <message> <dir> <init args…>
  local n="$1" m="$2" r="$3" before rc=0; shift 3
  before="$(snap "$r")"
  ( cd "${r:?}" && ./oliva init "X" "$@" ) > "$WORK/out" 2>&1 || rc=$?
  if (( rc )) && says "$m" && [[ "$(snap "$r")" == "$before" ]]; then ok "$n"; else bad "$n: rc=$rc $(cat "$WORK/out")"; fi
}
n="$(cutapp none plain)" || no_app
refuse "a kind when Oliva ships none: says so, offers custom" "There is no other official backend yet: --backend=custom is available" "$n" --backend=fastapi
r="$(cutapp ref)" || no_app
refuse "a kind that does not exist: names the ones there are" "Official backends in this version: testkind." "$r" --backend=fastapi
refuse "--demo with a kind" "--demo and --backend=testkind do not go together" "$r" --backend=testkind --demo
refuse "a kind that needs a database, without one" "database is absent, but the backend (testkind) needs one" "$r" --backend=testkind --database=absent --realtime=absent
refuse "--adopt with a kind" "is a birth flag" "$r" --adopt --backend=testkind
testkind_without "${r:?}/$K" supports-queue; git -C "$r" add -A; git -C "$r" commit -qm "no queue"
refuse "a slot the kind does not support: names the flag" "add --queue=absent" "$r" --backend=testkind
echo "owned compose/frontend/dev.yml" >> "${r:?}/$K/kind.txt"; git -C "$r" commit -qam "broken"
refuse "a kind writing outside its slot" '"compose/frontend/dev.yml" is outside the backend slot' "$r" --backend=testkind --queue=absent

if (( LIVE )); then
  echo "── live: conformance, verify, doctor"
  # Only this app's own project (kind-app) and the images it built.
  cleanup_live() {
    ( cd "${d:?}" && docker compose --profile '*' down -v ) >/dev/null 2>&1
    docker images --format '{{.Repository}}:{{.Tag}}' | grep '^kind-app-' | xargs -r docker rmi >/dev/null 2>&1
  }
  trap 'r=$?; cleanup_live; oliva_test_src_check "$r"' EXIT
  mv "${d:?}/.env.staging" "$WORK/env.staging"
  sed -i -E '/^(GATEWAY_PORT|DB_PORT)=/d' "${d:?}/.env"; printf 'GATEWAY_PORT=18111\nDB_PORT=25511\n' >> "${d:?}/.env"
  ( cd "${d:?}" && ./oliva conformance ) > "$WORK/conformance.log" 2>&1; rc=$?
  check "conformance: CONFORMANT (rc $rc)" '(( rc == 0 )) && grep -q "CONFORMANT: every mandatory clause passed" "$WORK/conformance.log"'
  ( cd "${d:?}" && ./oliva verify ) > "$WORK/verify.log" 2>&1; rc=$?
  check "verify green (rc $rc), its conformance step for this image" '(( rc == 0 )) && grep -qE "^   PASS  conformance" "$WORK/verify.log" && grep -qE "^   PASS  compose-layout" "$WORK/verify.log"'
  (( rc == 0 )) || sed -n '/── verify:/,$p' "$WORK/verify.log"
  check "the backend received its secret" '[[ "$(cd "${d:?}" && docker compose exec -T backend printenv TESTKIND_SECRET)" == "$(val .env TESTKIND_SECRET)" ]]'
  ( cd "${d:?}" && ./oliva doctor ) > "$WORK/doctor.log" 2>&1
  check "doctor: the slots, and no red about the marker, the card or the layout" 'grep -q "slots: backend=testkind" "$WORK/doctor.log" && ! grep -qE "!!.*(compose-layout|CONTRACT|oliva-app)" "$WORK/doctor.log"'
  check "verify left the tree clean" '[[ -z "$(git -C "$d" status --porcelain)" ]]'
fi
echo; (( FAILS == 0 )) && { echo "kind-birth: every assertion held"; exit 0; }; echo "kind-birth: $FAILS failed (logs in $WORK)"; exit 1
