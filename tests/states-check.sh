#!/usr/bin/env bash
#
# The slots' combination where the agent acts (scaffolding A3): doctor says it, verify stops on it as its
# first step, both deploys stop on it before `down` (the running stack keeps serving), on apps born in
# clones of this checkout cut like `release`. Each broken marker alone. The rules themselves (every state,
# every capability): tests/slot-state.sh. Needs docker (doctor, the sentinel); ~1 min.
#
#   tests/states-check.sh [workdir]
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
SENTINEL=""
# Whatever a run leaves with its names (a deploy that went on when a check was mutated away builds and starts the
# stack): containers, networks, volumes and images of this run's projects, production's and staging's.
cleanup() {
  local p ids
  [[ -n "$SENTINEL" ]] && docker rm -f "$SENTINEL" >/dev/null 2>&1
  [[ -n "${RUN:-}" ]] || return 0
  for p in "states-d$RUN" "states-c$RUN" "states-d$RUN-staging" "states-c$RUN-staging"; do
    ids="$(docker ps -aq --filter "label=com.docker.compose.project=$p")"; [[ -n "$ids" ]] && docker rm -f $ids >/dev/null 2>&1
    ids="$(docker network ls -q --filter "label=com.docker.compose.project=$p")"; [[ -n "$ids" ]] && docker network rm $ids >/dev/null 2>&1
    ids="$(docker volume ls -q --filter "label=com.docker.compose.project=$p")"; [[ -n "$ids" ]] && docker volume rm $ids >/dev/null 2>&1
  done
  ids="$(docker images --format '{{.Repository}}:{{.Tag}}' | grep -E "^states-[dc]$RUN(-staging)?-")"; [[ -n "$ids" ]] && docker rmi $ids >/dev/null 2>&1
  return 0
}
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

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
# Names unique to this run: a project of another run's checkout would be refused by the project guard first.
RUN="$$"
d="$(cutapp "states-d$RUN")" && ( cd "$d" && ./oliva init "States Default" >/dev/null 2>&1 ) || { echo "birth failed"; exit 1; }
c="$(cutapp "states-c$RUN")" && ( cd "$c" && ./oliva init "States Custom" --backend=custom >/dev/null 2>&1 ) || { echo "birth failed"; exit 1; }
cp "$d/.oliva-app" "$WORK/dflt.marker"; cp "$c/.oliva-app" "$WORK/cust.marker"

# tools <app> <tag>: doctor, verify and a real deploy.sh / deploy-staging.sh on the app as it stands.
tools() {
  ( cd "$1" && ./oliva doctor ) > "$WORK/$2.doctor" 2>&1
  ( cd "$1" && scripts/oliva/verify.sh ) > "$WORK/$2.verify" 2>&1; VRC=$?
  ( cd "$1" && SKIP_PULL=1 timeout 120 ./scripts/deploy.sh ) > "$WORK/$2.deploy" 2>&1; DRC=$?
  ( cd "$1" && SKIP_PULL=1 timeout 120 ./scripts/deploy-staging.sh ) > "$WORK/$2.staging" 2>&1; SRC_RC=$?
}
# refused <app> <tag> <message>: every tool red with that message, the deploys before anything else.
refused() {
  # shellcheck disable=SC2034  # msg is read by the check strings (eval)
  local app="$1" tag="$2" msg="$3"
  tools "$app" "$tag"
  check "$tag: doctor shows it" 'grep -qF -- "$msg" "$WORK/$tag.doctor"'
  check "$tag: verify red at its first step, and stops (rc $VRC)" '(( VRC != 0 )) && grep -qF -- "$msg" "$WORK/$tag.verify" && grep -q "FAIL  states" "$WORK/$tag.verify" && grep -q "stopped: fix .oliva-app first" "$WORK/$tag.verify" && ! grep -q "\[compose\]" "$WORK/$tag.verify"'
  check "$tag: deploy.sh aborted before the compose layout, the build and down (rc $DRC)" '(( DRC != 0 )) && grep -qF -- "$msg" "$WORK/$tag.deploy" && grep -q "DEPLOY ABORTED: the slots" "$WORK/$tag.deploy" && ! grep -q "^>> compose layout" "$WORK/$tag.deploy" && ! grep -q "^>> build" "$WORK/$tag.deploy"'
  check "$tag: deploy-staging.sh aborted the same way (rc $SRC_RC)" '(( SRC_RC != 0 )) && grep -qF -- "$msg" "$WORK/$tag.staging" && grep -q "DEPLOY ABORTED: the slots" "$WORK/$tag.staging" && ! grep -q "^>> compose layout" "$WORK/$tag.staging"'
}
marker() { local app="$1" base="$2"; shift 2; cp "$base" "$app/.oliva-app"; printf '%s\n' "$@" >> "$app/.oliva-app"; }

echo "── valid apps: nothing changes but the new line"
( cd "$d" && ./oliva doctor ) > "$WORK/ok.doctor" 2>&1
( cd "$d" && OLIVA_VERIFY_ONLY=states scripts/oliva/verify.sh ) > "$WORK/ok.verify" 2>&1; rc=$?
check "default: doctor lists the slots, no refusal" 'grep -q "slots: backend=default frontend=default database=default queue=default realtime=default scheduler=default gateway=default" "$WORK/ok.doctor" && ! grep -q "does not run it yet" "$WORK/ok.doctor"'
check "default: verify states PASS (rc $rc)" '(( rc == 0 )) && grep -q "PASS  states" "$WORK/ok.verify"'
( cd "$c" && OLIVA_VERIFY_ONLY=states scripts/oliva/verify.sh ) > "$WORK/okc.verify" 2>&1; rc=$?
check "custom, card pending: verify states PASS (rc $rc)" '(( rc == 0 )) && grep -q "PASS  states" "$WORK/okc.verify"'

echo "── 💥 the running stack keeps serving: a sentinel of the project survives a refused deploy"
app="$(basename "$d")"
# A real service of the project (compose's own labels, working dir the app's): what a down would remove.
mkdir -p "$WORK/sentinel"; printf 'services:\n  sentinel:\n    image: busybox:1.36\n    command: ["sleep", "600"]\n' > "$WORK/sentinel/compose.yml"
docker compose -p "$app" --project-directory "$d" -f "$WORK/sentinel/compose.yml" up -d >/dev/null 2>&1
SENTINEL="$(docker compose -p "$app" --project-directory "$d" -f "$WORK/sentinel/compose.yml" ps -q sentinel)"
check "the sentinel runs, as a service of the project" '[[ -n "$SENTINEL" && "$(docker inspect -f "{{.State.Running}}" "$SENTINEL" 2>/dev/null)" == true ]]'
marker "$d" "$WORK/dflt.marker" frontend=custom
refused "$d" "pending" "frontend=custom: this version of Oliva knows the state but does not run it yet"
check "the sentinel still runs after both refused deploys" '[[ "$(docker inspect -f "{{.State.Running}}" "$SENTINEL" 2>/dev/null)" == true ]]'
# The control: the sentinel is something a down of this project removes (else the assertion proves nothing).
printf 'services:\n  other:\n    image: busybox:1.36\n' > "$WORK/control.yml"
docker compose -p "$app" --project-directory "$d" -f "$WORK/control.yml" down --remove-orphans >/dev/null 2>&1
check "control: a down of this project removes the sentinel" '! docker inspect "$SENTINEL" >/dev/null 2>&1'
docker inspect "$SENTINEL" >/dev/null 2>&1 || SENTINEL=""   # left set when the control failed: the trap removes it

echo "── 💥 each broken marker alone"
marker "$d" "$WORK/dflt.marker" backend=fastapl;           refused "$d" "typo" "backend=fastapl is not a state of the backend slot"
marker "$d" "$WORK/dflt.marker" backend=default backend=custom; refused "$d" "duplicate" '"backend" appears twice'
marker "$d" "$WORK/dflt.marker" cache=default;             refused "$d" "unknown-slot" '"cache" is neither a slot'
marker "$d" "$WORK/dflt.marker" gateway=absent;            refused "$d" "gateway" "gateway=absent is not a state of the gateway slot"
# Phase B simulated in the app's copy (every state runs): the rules themselves.
for a in "$d" "$c"; do sed -i '/^pending /d' "$a/scripts/oliva/slot-states.txt"; done
marker "$d" "$WORK/dflt.marker" backend=absent frontend=absent database=absent queue=absent realtime=absent scheduler=absent
refused "$d" "both-absent" "backend and frontend are both absent"
marker "$d" "$WORK/dflt.marker" backend=absent;            refused "$d" "tied" "backend is absent, but database queue realtime scheduler are present"
marker "$d" "$WORK/dflt.marker" database=absent;           refused "$d" "no-database" "database is absent, but the backend (default) needs one"
source "$SRC/tests/lib/testkind.sh"; HK="$d/scripts/oliva/kinds/backend/hubkind"
testkind_write "$HK"; testkind_without "$HK" needs-database; echo publishes-through-database >> "$HK/kind.txt"
marker "$d" "$WORK/dflt.marker" backend_from=1.15.0 backend=hubkind database=absent; refused "$d" "realtime-db" "realtime is present and the backend (hubkind) sends its updates through a database table"
# A kind Oliva cannot read whole (official kinds, C1).
echo "owned compose/frontend/dev.yml" >> "$HK/kind.txt"
marker "$d" "$WORK/dflt.marker" backend_from=1.15.0 backend=hubkind; refused "$d" "kind-outside" '"compose/frontend/dev.yml" is outside the backend slot'
sed -i '$d' "$HK/kind.txt"
marker "$d" "$WORK/dflt.marker" backend=hubkind; refused "$d" "kind-no-version" "backend=hubkind without backend_from"
marker "$d" "$WORK/dflt.marker" backend_from=1.15.0; refused "$d" "version-no-kind" "but backend is default"
sed -i 's/^Uses queues: .*/Uses queues: no/' "$c/backend/CONTRACT.md"
refused "$c" "custom-queue" "queue is present, but the backend (custom) does not use it (backend/CONTRACT.md says 'Uses queues: no')"
sed -i -e 's/^Uses queues: .*/Uses queues: yes/' -e 's/^Runs scheduled tasks: .*/Runs scheduled tasks: no/' "$c/backend/CONTRACT.md"
refused "$c" "custom-cron" "scheduler is present, but the backend (custom) does not use it"

echo; (( FAILS == 0 )) && { echo "states-check: every assertion held"; exit 0; }
echo "states-check: $FAILS failed"; exit 1
