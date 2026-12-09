#!/usr/bin/env bash
#
# OM8 probe (scaffolding runbook, step 0): Oliva's compose files split by slot and joint (split.py, by text),
# then: every stack's `config` identical to today's for an all-default app (normalized for the directory),
# dev through a rendered compose/state.yml include (also from backend/ and from / with --project-directory),
# the matrix of absent combinations (each stack resolves with --profile '*', no service of an absent slot),
# and two 💥 (worker in the backend slot; the migrate->database edge left in place). No containers.
#
#   tests/scaffolding/om8/run.sh [workdir]
set -uo pipefail
SRC="$(cd "$(dirname "$0")/../../.." && pwd)"; HERE="$(cd "$(dirname "$0")" && pwd)"
W="${1:-$(mktemp -d)}"; mkdir -p "$W"; W="$(cd "$W" && pwd -P)"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS+1)); }
git clone -q "$SRC" "$W/app" && ( cd "$W/app" && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm cut && ./oliva init om8app && ./oliva env init && ./oliva env init --staging ) >/dev/null 2>&1 || { echo "setup failed"; exit 1; }
canon() { sed "s#$W/$1/#$W/app/#g; s#$W/$1\"#$W/app\"#g" | python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin), sort_keys=True, indent=1))"; }
for st in dev prod shared staging; do for p in all default; do P=(); [[ $p == all ]] && P=(--profile '*')
  ( cd "$W/app" && source scripts/lib/compose-files.sh && oliva_compose $st && "${OLIVA_COMPOSE[@]}" -p app "${P[@]}" config --format json 2>/dev/null ) | canon app > "$W/base-$st-$p.json"
done; done
cp -a "$W/app" "$W/split"; cd "$W/split" && python3 "$HERE/split.py" >/dev/null || { echo "split failed"; exit 1; }
source "$HERE/stacks.sh"
echo "── identity, all-default app"
for st in prod shared staging; do for p in all default; do P=(); [[ $p == all ]] && P=(--profile '*')
  mapfile -t F < <(envf $st; files $st)
  OLIVA_STACK=$(tag $st) docker compose -p app "${P[@]}" "${F[@]}" config --format json 2>/dev/null | canon split > "$W/new.json"
  if diff -q "$W/base-$st-$p.json" "$W/new.json" >/dev/null; then ok "$st ($p profiles) identical"; else bad "$st ($p profiles) differs"; fi
done; done
{ echo "include:"; echo "  - path:"; files dev | grep -v '^-f$' | sed 's#^compose/##; s#^compose\.#../compose.#; s#^#      - #'; } > compose/state.yml
printf 'include:\n  - compose/state.yml\n' > compose.yaml
for p in all default; do P=(); [[ $p == all ]] && P=(--profile '*')
  docker compose -p app "${P[@]}" config --format json 2>/dev/null | canon split > "$W/new.json"
  if diff -q "$W/base-dev-$p.json" "$W/new.json" >/dev/null; then ok "dev through state.yml ($p profiles) identical"; else bad "dev ($p) differs"; fi
done
( cd backend && docker compose -p app --profile '*' config --format json 2>/dev/null ) | canon split > "$W/new.json"
diff -q "$W/base-dev-all.json" "$W/new.json" >/dev/null && ok "dev from backend/ identical" || bad "dev from backend/ differs"
( cd / && docker compose --project-directory "$W/split" -p app --profile '*' config --format json 2>/dev/null ) | canon split > "$W/new.json"
diff -q "$W/base-dev-all.json" "$W/new.json" >/dev/null && ok "dev from / (--project-directory) identical" || bad "dev from / differs"
echo "── absent combinations (C2/C3 shapes; structural)"
declare -A SVC=( [backend]="migrate backend realtime-relay" [scheduler]="scheduler" [database]="database" [queue]="rabbitmq" [realtime]="realtime" [frontend]="frontend" )
combo() { local st F svcs s x fail=""
  for st in dev prod shared staging; do mapfile -t F < <(envf $st; files $st "$@")
    svcs="$(OLIVA_STACK=$(tag $st) docker compose -p app --profile '*' "${F[@]}" config --services 2>/dev/null)" || { fail+=" $st:invalid"; continue; }
    for s in "$@"; do for x in ${SVC[$s]}; do grep -qx "$x" <<< "$svcs" && fail+=" $st:$x"; done; done
    [[ " $* " == *" queue "* || " $* " == *" backend "* ]] && grep -qx worker <<< "$svcs" && fail+=" $st:worker"
  done; [[ -z "$fail" ]] || { echo "      absent=[$*]$fail"; return 1; }; }
n=0; nb=0
for d in "" database; do for q in "" queue; do for r in "" realtime; do for c in "" scheduler; do for f in "" frontend; do
  n=$((n+1)); combo $d $q $r $c $f || nb=$((nb+1)); done; done; done; done; done
n=$((n+1)); combo backend database queue realtime scheduler || nb=$((nb+1))
(( nb == 0 )) && ok "$n combinations x 4 stacks resolve, no absent service defined" || bad "$nb of $n combinations"
echo "── 💥"
mut() { rm -rf "$W/mut"; cp -a "$W/app" "$W/mut"; ( cd "$W/mut" && sed "$1" "$HERE/split.py" > "$W/split-mut.py" && python3 "$W/split-mut.py" >/dev/null && mapfile -t F < <(files prod "${@:2}") \
  && OLIVA_STACK=prod docker compose -p app --profile '*' "${F[@]}" config --services 2>&1 >/dev/null ); }
grep -q 'depends on undefined service "rabbitmq"' <<< "$(mut "s/'worker': 'backend+queue'/'worker': 'backend'/" queue)" && ok "💥 worker in the backend slot, queue absent: invalid (OM4)" || bad "worker mutation not caught"
grep -q 'depends on undefined service "database"' <<< "$(mut "s/^EDGE_JOINT = .*/EDGE_JOINT = {}/" database)" && ok "💥 the migrate->database edge left in migrate, database absent: invalid (OM2)" || bad "edge mutation not caught"
echo; (( FAILS == 0 )) && { echo "om8: every assertion held"; rm -rf "$W"; exit 0; }; echo "om8: $FAILS failed; kept in $W"; exit 1
