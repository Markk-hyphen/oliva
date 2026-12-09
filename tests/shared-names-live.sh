#!/usr/bin/env bash
#
# X35's verification (phase D step 6 of E-backend-slot; the maintainer's request: every case), live: real
# Compose projects on data_net / proxy_net, and lib/shared-names.sh run on an app's shared and staging stacks,
# with the app named to sort BEFORE and AFTER data_net (M19: Docker answers from the first network in name
# order; the check must not depend on it). Containers are busybox; nothing of the app is built or started.
#   green: nothing there; infra's postgres (project infra); another app's backend; production and its staging
#          side by side; infra under another project name declared with OLIVA_INFRA_PROJECT
#   red:   a `docker run` container answering postgres; a second project answering postgres; another
#          project's realtime on data_net (MERCURE_URL's host, profile off here); a pre-1.9.0 frontend on
#          proxy_net (the gateway's upstream); another project answering the layer's service name; a shared
#          network missing on the host (deploy mode)
# Not exercised (no such engine here): Docker < 25 without DNSNames → the guard turns red instead of passing
# (the `docker inspect` template fails); read in the code, written in the runbook.
#
#   tests/shared-names-live.sh [workdir]
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset CI COMPOSE_PROFILES COMPOSE_FILE COMPOSE_PROJECT_NAME
FAILS=0
OUT="$WORK/out"
expect() { # label, rc wanted, text (empty: any)
  if [[ "$RC" == "$2" ]] && { [[ -z "$3" ]] || grep -qF -- "$3" "$OUT"; }; then echo "   PASS  $1"
  else echo "   FAIL  $1 (rc $RC)"; sed 's/^/         | /' "$OUT"; FAILS=$((FAILS + 1)); fi
}

d="$WORK/x35app"
git clone -q "$SRC" "$d"
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$d" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$d" )
( cd "$d" && git add -A && git commit -qm wt --allow-empty && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm cut && ./oliva init "X35 App" >/dev/null 2>&1 && ./oliva env init --staging >/dev/null 2>&1 ) || { echo "cannot birth the app"; exit 1; }
sed -i 's|^DATABASE_URL=.*|DATABASE_URL=postgresql://u:Prod-Pass-11aa22bb33@postgres:5432/x_db|' "$d/.env"
sed -i 's|^DATABASE_URL=.*|DATABASE_URL=postgresql://s:Stg-Pass-44cc55dd66@postgres:5432/x_stg_db|' "$d/.env.staging"
cat > "$d/compose.app.yml" <<'Y'
services:
  pdf:
    image: busybox:1.36
    networks: [app_network]
Y

created=""
for n in data_net proxy_net; do docker network inspect "$n" >/dev/null 2>&1 || { docker network create "$n" >/dev/null; created+=" $n"; }; done
proj() { # project, service, network, [count]
  cat > "$WORK/$1.yml" <<Y
services:
  $2:
    image: busybox:1.36
    command: ["sleep", "600"]
    networks: [net]
networks:
  net: { external: true, name: $3 }
Y
  docker compose -p "$1" -f "$WORK/$1.yml" up -d >/dev/null 2>&1 || echo "could not start $1"
}
unproj() { docker compose -p "$1" -f "$WORK/$1.yml" down -t 0 >/dev/null 2>&1; }
PROJS="infra other1 other2 old190 infra2 intr p-prod p-stg infra-alt"
cleanup() { for p in $PROJS; do unproj "$p"; done; docker rm -f x35lone >/dev/null 2>&1; for n in $created; do docker network rm "$n" >/dev/null 2>&1; done; }
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT
g() { ( cd "$d" && source scripts/lib/compose-files.sh && source scripts/lib/shared-names.sh \
        && oliva_compose "$2" -p "$1" && shared_names_guard "${3:-deploy}" "${OLIVA_COMPOSE[@]}" ) > "$OUT" 2>&1; RC=$?; }

for P in aaa-x35 zzz-x35; do
  echo "── app project $P (sorts $([[ "$P" < data_net ]] && echo before || echo after) data_net)"
  g "$P" shared; expect "$P: nothing on the networks: green" 0 ""
  proj infra postgres data_net
  g "$P" shared; expect "$P: infra's postgres (project infra): green" 0 "answered by this project or infra only"
  proj other1 backend data_net
  g "$P" shared; expect "$P: another app's backend on data_net (not a name this stack resolves from there): green" 0 ""
  docker run -d --rm --name x35lone --network data_net --network-alias postgres busybox:1.36 sleep 600 >/dev/null
  g "$P" shared; expect "$P: 💥 a docker run container answering postgres: red, as an owner of its own" 1 "and container x35lone (no Compose project) answers to it too"
  docker rm -f x35lone >/dev/null
  proj infra2 postgres data_net
  g "$P" shared; expect "$P: 💥 a second project answering postgres: red" 1 "and infra2 answers to it too"
  unproj infra2
  proj other2 realtime data_net
  g "$P" shared; expect "$P: 💥 another project's realtime on data_net (MERCURE_URL's host; this stack's hub is off): red" 1 "\"realtime\" is one of Oliva's service names (this stack does not run it), and on data_net it is answered by other2"
  unproj other2
  proj old190 frontend proxy_net
  g "$P" shared; expect "$P: 💥 a pre-1.9.0 frontend on proxy_net (the gateway's upstream): red" 1 "\"frontend\" is a service of this stack, and on proxy_net it is answered by old190"
  unproj old190
  proj intr pdf data_net
  g "$P" shared; expect "$P: 💥 another project answering the layer's service name (pdf) on data_net: red" 1 "\"pdf\" is a service of this stack, and on data_net it is answered by intr"
  unproj intr
  unproj other1
done

echo "── production and its staging, side by side"
proj p-prod backend data_net; proj p-stg backend data_net
# The real names: an app `x35app` and its staging `x35app-staging`, each with its backend-image services on data_net.
cat > "$WORK/pp.yml" <<'Y'
services:
  backend: { image: busybox:1.36, command: ["sleep", "600"], networks: [data_net] }
  worker: { image: busybox:1.36, command: ["sleep", "600"], networks: [data_net] }
  realtime-relay: { image: busybox:1.36, command: ["sleep", "600"], networks: [data_net] }
networks:
  data_net: { external: true }
Y
unproj p-prod; unproj p-stg
docker compose -p x35app -f "$WORK/pp.yml" up -d >/dev/null 2>&1; docker compose -p x35app-staging -f "$WORK/pp.yml" up -d >/dev/null 2>&1
g x35app shared; expect "production with its staging's containers on data_net: green" 0 ""
g x35app-staging staging; expect "staging with production's containers on data_net: green" 0 ""
docker compose -p x35app -f "$WORK/pp.yml" down -t 0 >/dev/null 2>&1; docker compose -p x35app-staging -f "$WORK/pp.yml" down -t 0 >/dev/null 2>&1

echo "── infra under another project name"
unproj infra; proj infra-alt postgres data_net
g x35app shared; expect "💥 infra's postgres under another project, undeclared: red" 1 "infra-alt answers to it too"
echo "OLIVA_INFRA_PROJECT=infra-alt" >> "$d/.env"
g x35app shared; expect "the same, declared (OLIVA_INFRA_PROJECT=infra-alt): green" 0 ""
sed -i '/^OLIVA_INFRA_PROJECT=/d' "$d/.env"; unproj infra-alt

echo "── a shared network missing on the host"
docker run -d --rm --name x35lone --network proxy_net busybox:1.36 sleep 600 >/dev/null   # keeps proxy_net busy
if [[ " $created " == *" data_net "* ]]; then
  docker network rm data_net >/dev/null
  g x35app shared deploy; expect "💥 deploy mode: data_net missing is an error (up would fail after down)" 1 "the shared network data_net does not exist on this host"
  g x35app shared verify; expect "verify mode: said, not an error" 0 "data_net does not exist on this host: nothing to collide with here"
  docker network create data_net >/dev/null
else
  echo "   SKIP  data_net existed before this run: not removed"
fi
docker rm -f x35lone >/dev/null 2>&1

echo
if (( FAILS )); then echo "FAILED: $FAILS"; exit 1; fi
echo "ALL PASS"
