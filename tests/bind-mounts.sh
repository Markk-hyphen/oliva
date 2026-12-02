#!/usr/bin/env bash
#
# Bind mounts (docs/roadmap/epics/E-backend-slot.md, phase C, step 3): Oliva's compose files in the
# long syntax with create_host_path: false, bind_guard, and the dev override a custom birth writes.
# By the real path: this checkout's stacks, and apps born in clones of it cut like `release`.
#
#   tests/bind-mounts.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$(mktemp -d)}"; mkdir -p "$WORK"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
# shellcheck source=/dev/null
source "$SRC/scripts/lib/bind-guard.sh"

# Not named `cut`: it would shadow coreutils cut in any library sourced here.
cutapp() {   # a clone of this checkout's working tree, cut like `release`
  local dir="$WORK/$1"
  git clone -q "$SRC" "$dir" || return 1
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm "working tree" --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
    && git commit -qm "cut like release" ) >/dev/null || return 1
  echo "$dir"
}
STACKS=("docker compose --profile *"
        "docker compose -f docker-compose.yml -f docker-compose.prod.yml --profile *"
        "docker compose -f docker-compose.yml -f docker-compose.prod.yml -f docker-compose.shared-infra.yml --profile *"
        "docker compose -f docker-compose.yml -f docker-compose.prod.yml -f docker-compose.shared-infra.yml -f docker-compose.staging.yml --profile *")
NAMES=(dev prod shared-infra staging)
binds_awk() { awk '/^[^ ]/ { top = $0; next } top != "services:" { next }
                   /^    [^ ]/ { inv = ($1 == "volumes:"); next } inv && /^      - type: bind/ { n++ } END { print n+0 }'; }
guard_count() { bind_guard "$@" 2>&1 | grep -cE "mounts .*(does not exist|no file in it)"; }
# An oracle independent of the guard: jq lists the bind sources of the active services; count the
# ones that do not exist (missing) or are root-owned directories with no file inside (made by Docker).
oracle() {   # oracle missing|docker COMPOSE...
  local what="$1" src n=0; shift
  while IFS= read -r src; do
    if [[ "$what" == missing ]]; then [[ -e "$src" ]] || n=$((n + 1))
    else [[ -d "$src" && "$(stat -c %u "$src")" == 0 && -z "$(find "$src" -mindepth 1 \( -not -type d -o -not -user 0 \) -print -quit)" ]] && n=$((n + 1)); fi
  done < <("$@" config --format json 2>/dev/null | jq -r '.services[] | (.volumes // [])[] | select(.type=="bind") | .source')
  echo "$n"
}
block() {   # block <service> <override file>: the service's lines (no comments above, no blank lines after)
  awk -v s="  $1:" '$0 == s { on = 1; print; next } on && /^  [^ #]/ { exit } on && /^  #/ { exit } on' "$2" \
    | awk '{ l[NR] = $0 } END { n = NR; while (n > 0 && l[n] ~ /^[[:space:]]*$/) n--; for (i = 1; i <= n; i++) print l[i] }'
}

echo "── this checkout's stacks (a default app)"
d0="$(cutapp default)"; ( cd "$d0" && ./oliva init "Default App" >/dev/null 2>&1 && touch .env.staging )
for i in 0 1 2 3; do
  read -ra C <<< "${STACKS[$i]}"
  a="$(cd "$d0" && "${C[@]}" config 2>/dev/null | binds_awk)"; j="$(cd "$d0" && "${C[@]}" config --format json 2>/dev/null | jq '[.services[] | (.volumes // [])[] | select(.type=="bind")] | length')"
  check "${NAMES[$i]}: the guard's parser counts what jq counts ($a = $j, not 0)" '[[ "$a" == "$j" && "$a" -gt 0 ]]'
  check "${NAMES[$i]}: every bind mount has create_host_path false" '[[ "$(cd "$d0" && "${C[@]}" config --format json 2>/dev/null | jq "[.services[] | (.volumes // [])[] | select(.type==\"bind\" and .bind.create_host_path == true)] | length")" == 0 ]]'
  check "${NAMES[$i]}: bind_guard passes" '( cd "$d0" && bind_guard "${C[@]}" 2>/dev/null )'
done

echo "── 💥 the guard on a default app"
( cd "$d0" && git rm -q backend/phpunit.dist.xml )
n="$(cd "$d0" && guard_count docker compose)"
check "phpunit.dist.xml deleted → exactly that one reported (got $n)" '[[ "$n" == 1 ]] && grep -q "mounts backend/phpunit.dist.xml, which does not exist" <<< "$(cd "$d0" && bind_guard docker compose 2>&1)"'
( cd "$d0" && git checkout -q HEAD -- backend/phpunit.dist.xml )
mv "$d0/secrets/jwt" "$d0/secrets/jwt.off"
check "prod without secrets/jwt → reported" '( cd "$d0" && ! bind_guard docker compose -f docker-compose.yml -f docker-compose.prod.yml 2>/dev/null )'
mv "$d0/secrets/jwt.off" "$d0/secrets/jwt"
printf 'services:\n  backend:\n    volumes:\n      - "./my dir/x.conf:/etc/x.conf:ro"\n' > "$d0/dc.space.yml"
check "a missing source with spaces in its path → reported" '( cd "$d0" && ! bind_guard docker compose -f docker-compose.yml -f docker-compose.override.yml -f dc.space.yml 2>/dev/null )'
mkdir -p "$d0/my dir" && touch "$d0/my dir/x.conf"
check "the same, created → passes" '( cd "$d0" && bind_guard docker compose -f docker-compose.yml -f docker-compose.override.yml -f dc.space.yml 2>/dev/null )'
rm -rf "$d0/my dir" "$d0/dc.space.yml"
docker run --rm -v "$d0/backend/var:/v" alpine sh -c 'mkdir -p /v/rootdata && echo x > /v/rootdata/f && chown -R 0:0 /v'
check "control: a root-owned directory holding a file is not reported" '( cd "$d0" && bind_guard docker compose 2>/dev/null )'
docker run --rm -v "$d0/backend/var:/v" alpine chown -R "$(id -u):$(id -g)" /v
rm -f "$d0/backend/var/rootdata/f"; rmdir "$d0/backend/var/rootdata"

echo "── 💥 up itself, the real override: a missing source fails before any container, nothing created"
( cd "$d0" && sed -i "s/^GATEWAY_PORT=.*//" .env && echo "GATEWAY_PORT=18089" >> .env && docker compose -p bmtest build -q gateway >/dev/null 2>&1 )
mv "$d0/gateway/app.d" "$d0/gateway/app.d.off"
( cd "$d0" && docker compose -p bmtest up -d --no-deps --no-build gateway ) > "$WORK/up.log" 2>&1; urc=$?
check "up fails: bind source path does not exist" '(( urc != 0 )) && grep -q "bind source path does not exist" "$WORK/up.log"'
check "no gateway/app.d created on the host" '[[ ! -e "$d0/gateway/app.d" ]]'
check "no container left running" '[[ -z "$(docker ps -q --filter label=com.docker.compose.project=bmtest)" ]]'
mv "$d0/gateway/app.d.off" "$d0/gateway/app.d"
( cd "$d0" && docker compose -p bmtest down >/dev/null 2>&1; docker rmi -f bmtest-gateway:dev >/dev/null 2>&1 )

echo "── a custom birth: the override it writes"
d1="$(cutapp custom)"; ( cd "$d1" && ./oliva init "Custom App" --backend=custom >/dev/null 2>&1 && touch .env.staging )
check "the override resolves (valid YAML, every profile)" '( cd "$d1" && docker compose --profile "*" config -q )'
# The transform's promise is textual: every service not built from backend/Dockerfile is copied as
# it is. (Comparing the resolved configs would compare each app's generated secrets.)
for svc in database rabbitmq realtime frontend gateway; do
  check "service $svc: the same lines as Oliva's override ($(block "$svc" "$d1/docker-compose.override.yml" | wc -l) lines)" \
    '[[ -n "$(block "$svc" "$d0/docker-compose.override.yml")" ]] && diff <(block "$svc" "$d0/docker-compose.override.yml") <(block "$svc" "$d1/docker-compose.override.yml") >/dev/null'
done
check "backend-image services: no bind mount, no user, dev target" '[[ "$(cd "$d1" && docker compose --profile "*" config --format json | jq "[.services | to_entries[] | select(.key|IN(\"migrate\",\"backend\",\"worker\",\"realtime-relay\",\"scheduler\")) | select(((.value.volumes // []) | map(select(.type==\"bind\")) | length) > 0 or .value.user != null or .value.build.target != \"dev\")] | length")" == 0 ]]'
check "the override explains itself (why the PHP mounts are gone, hot reload, create_host_path)" 'grep -q "described the default backend, not yours" "$d1/docker-compose.override.yml" && grep -q "For hot reload" "$d1/docker-compose.override.yml" && grep -q "Keep .create_host_path: false." "$d1/docker-compose.override.yml"'
for i in 0 1 2 3; do read -ra C <<< "${STACKS[$i]}"
  check "custom ${NAMES[$i]}: bind_guard passes (prod/staging: the empty secrets/jwt of PF2)" '( cd "$d1" && bind_guard "${C[@]}" 2>/dev/null )'
done

echo "── 💥 a custom app given Oliva's PHP override back (what a careless merge could do)"
cp "$d0/docker-compose.override.yml" "$d1/docker-compose.override.yml"
n="$(cd "$d1" && guard_count docker compose)"; o="$(cd "$d1" && oracle missing docker compose)"
check "every missing PHP mount reported (guard $n, oracle $o)" '[[ "$n" == "$o" && "$o" -gt 10 ]]'
# the damage done: Docker-made directories (root-owned, empty, nested config/ + config/jwt/)
( cd "$d1" && bind_guard docker compose 2>&1 | sed -n "s/.*mounts \([^,]*\), which does not exist.*/\1/p" | sort -u ) > "$WORK/missing"
while IFS= read -r p; do docker run --rm -v "$d1:/w" alpine mkdir -p "/w/$p"; done < "$WORK/missing"
docker run --rm -v "$d1:/w" alpine mkdir -p /w/backend/config/jwt
n2="$(cd "$d1" && bind_guard docker compose 2>&1 | grep -c "no file in it")"; o2="$(cd "$d1" && oracle docker docker compose)"
check "Docker-made directories reported as such, nested config/ included (guard $n2, oracle $o2)" '[[ "$n2" == "$o2" && "$o2" -gt 10 ]] && grep -q "mounts backend/config, a root-owned directory" <<< "$(cd "$d1" && bind_guard docker compose 2>&1)"'
docker run --rm -v "$d1:/w" alpine chown -R "$(id -u):$(id -g)" /w/backend

echo
if (( FAILS == 0 )); then echo "bind-mounts: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "bind-mounts: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
