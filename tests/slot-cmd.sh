#!/usr/bin/env bash
#
# ./oliva slot (scaffolding phase F, OS15): the listing, the refusals, and the moves of queue, realtime, scheduler and
# frontend between default and absent, by the real path: apps born in a clone of this checkout cut like `release` and
# tagged as its version (the tag a move reads from, R17). Static unless a step says otherwise.
#
#   tests/slot-cmd.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
stop() { echo "!! $1: the test stops here (an empty app directory would make what follows act elsewhere, X47)" >&2; exit 2; }

# The cut: this checkout's tree (tracked, changed, untracked), project paths removed, as version $VER, tagged v$VER.
VER=1.15.0
CUT="$WORK/cut"
git clone -q "$SRC" "$CUT" || stop "clone"
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$CUT" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$CUT" )
( cd "$CUT" && git checkout -q -B release && echo "$VER" > OLIVA_VERSION && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "release: Oliva $VER (test cut)" && git tag -f -a "v$VER" -m "test cut" >/dev/null ) || stop "the cut"

# born <dir name> [init flags…]: an app born from the cut, as an app is (clone of release + ./oliva init), named after its
# directory or $NAME. Sets D.
born() {
  D="$WORK/$1"; shift
  git clone -q --branch release "$CUT" "$D" || stop "clone of $D"
  ( cd "$D" && ./oliva init "${NAME:-$(basename "$D")}" "$@" ) > "$D.init.log" 2>&1 || { cat "$D.init.log" >&2; stop "birth of $D"; }
  [[ -f "$D/.oliva-app" ]] || stop "no marker in $D"
}
# slot <dir> <args…>: ./oliva slot there; output in $OUT, rc in $RC.
slot() { local d="$1"; shift; OUT="$( cd "$d" && ./oliva slot "$@" </dev/null 2>&1 )"; RC=$?; }
has() { grep -qF -- "$1" <<< "$OUT"; }
same() { [[ "$(git -C "$1" rev-parse HEAD)" == "$2" && -z "$(git -C "$1" status --porcelain)" ]]; }   # same <dir> <HEAD before>

echo "── F1 the listing"
born f1
slot "$D"
check "rc 0, every slot listed with its state" '[[ $RC == 0 ]] && for s in backend frontend database queue realtime scheduler gateway; do grep -qE "^$s +default " <<< "$OUT" || exit 1; done'
check "an opt-in slot present and off says how to turn it on" 'has "[off: add queues to COMPOSE_PROFILES in .env to run it]"'
check "the movable slots name their move, the others why they stay" 'has "→ absent: ./oliva slot queue absent" && has "→ absent: ./oliva slot frontend absent" && grep -qE "→ stays: the backend is chosen at birth" <<< "$OUT" && grep -qE "→ stays: every request enters through the gateway" <<< "$OUT"'
born f1b --queue=absent --scheduler=default
slot "$D"
check "an absent slot listed with the way back; an asked one on in .env" 'grep -qE "^queue +absent " <<< "$OUT" && has "→ default: ./oliva slot queue default" && grep -E "^scheduler " <<< "$OUT" | grep -qF "[on in .env]"'

echo "── F1 💥 refusals: nothing changed, each named"
born f1r; pre="$(git -C "$D" rev-parse HEAD)"
slot "$D" backend absent
check "💥 backend: stays, chosen at birth, naming init" '[[ $RC != 0 ]] && has "backend stays default: the backend is chosen at birth" && has "./oliva init" && same "$D" "$pre"'
slot "$D" database absent
check "💥 database: stays, naming why" '[[ $RC != 0 ]] && has "database stays default: the database is chosen at birth" && same "$D" "$pre"'
slot "$D" gateway absent
check "💥 gateway: always there" '[[ $RC != 0 ]] && has "every request enters through the gateway" && same "$D" "$pre"'
slot "$D" queue custom
check "💥 queue custom: default and absent only" '[[ $RC != 0 ]] && has "between default and absent only" && same "$D" "$pre"'
slot "$D" quue absent
check "💥 a slot that does not exist: named, the slots listed" '[[ $RC != 0 ]] && has "\"quue\" is not a slot" && has "backend frontend" && same "$D" "$pre"'
slot "$D" queue
check "💥 one argument: the usage" '[[ $RC != 0 ]] && has "usage: ./oliva slot" && same "$D" "$pre"'
slot "$D" --yes
check "💥 --yes alone: goes with a move" '[[ $RC != 0 ]] && has "--yes goes with a move" && same "$D" "$pre"'
slot "$D" queue default
check "already in that state: said, rc 0, nothing changed" '[[ $RC == 0 ]] && has "queue is already default" && same "$D" "$pre"'
git -C "$D" tag -d "v$VER" >/dev/null
slot "$D" queue absent --yes
check "💥 the version's tag missing: refused naming the fetch, nothing changed (R17)" '[[ $RC != 0 ]] && has "git fetch oliva-upstream tag v$VER --no-tags" && same "$D" "$pre"'
born f1m; echo "queue=sometimes" >> "$D/.oliva-app"; git -C "$D" commit -qam "a state Oliva does not know"
slot "$D"
check "💥 a marker Oliva cannot read: refused before listing, naming the line" '[[ $RC != 0 ]] && has "fix .oliva-app first" && has "sometimes" && ! grep -qE "^queue +sometimes" <<< "$OUT"'
OUT="$( cd "$CUT" && ./oliva slot 2>&1 )"; RC=$?
check "💥 Oliva's own tree (no marker): refused" '[[ $RC != 0 ]] && has "no .oliva-app here"'

# The twins are born with one name on the same day: their whole trees (paths, modes, contents) must be equal.
tree_of() { git -C "$1" ls-tree -r HEAD; }
cfg_of() { ( cd "$1" && COMPOSE_PROJECT_NAME=twin docker compose --profile '*' config 2>&1 | sed "s#$1#APP#g" ); }

for spec in "queue|--queue=absent|--queue=default" "realtime|--realtime=absent|--realtime=default" \
            "scheduler|--scheduler=absent|--scheduler=default" "frontend|--frontend=absent|" \
            "scheduler|--backend=custom --scheduler=absent|--backend=custom" "queue|--backend=custom --queue=absent|--backend=custom"; do
  IFS='|' read -r slot fa fb <<< "$spec"
  echo "── F2 $slot absent → default ($fa), against an app born with it ($fb)"
  NAME=Twin born "a-${fa//[^a-z]/}" $fa; A="$D"; pre="$(git -C "$A" rev-parse HEAD)"
  NAME=Twin born "b-${fb//[^a-z]/}-$slot" $fb; B="$D"
  slot "$A" "$slot" default --yes
  check "rc 0, one commit \"slot: $slot default\" on top, clean tree" '[[ $RC == 0 ]] && [[ "$(git -C "$A" rev-parse HEAD~1)" == "$pre" ]] && git -C "$A" log -1 --format=%s | grep -qx "slot: $slot default (Oliva $VER)" && [[ -z "$(git -C "$A" status --porcelain)" ]]'
  if [[ "$slot" == realtime ]]; then
    # README.md is the app's: the move never edits it, and says what a born app's table has.
    check "the same tree as the app born with it, but README.md (the app's, named in the output)" 'diff <(tree_of "$A" | grep -v "	README.md\$") <(tree_of "$B" | grep -v "	README.md\$") >&2 && has "README    yours, not edited" && grep -qF "| Mercure hub |" "$B/README.md" && ! grep -qF "| Mercure hub |" "$A/README.md"'
  else
    check "the same tree as the app born with it: every path, mode and content (.oliva-app included)" 'diff <(tree_of "$A") <(tree_of "$B") >&2'
  fi
  check ".oliva-app: no $slot line" '! grep -q "^$slot=" "$A/.oliva-app"'
  cp "$A/.env" "$B/.env"
  check "the same dev stack (docker compose config, every profile, with the same .env)" 'diff <(cfg_of "$A") <(cfg_of "$B") >&2'
  check "the layout guard and the states check are green" '( cd "$A" && source scripts/lib/compose-layout.sh && compose_layout_guard && oliva_states_check ) >&2'
done
check "realtime under the default backend: realtime and realtime-relay on in .env" 'grep -qE "^COMPOSE_PROFILES=.*realtime-relay" "$WORK/a-realtimeabsent/.env" && grep -qE "^COMPOSE_PROFILES=(.*,)?realtime(,|$)" "$WORK/a-realtimeabsent/.env"'
check "queue: RabbitMQ's secrets generated by env init" 'grep -qE "^RABBITMQ_PASSWORD=[0-9a-f]{16,}" "$WORK/a-queueabsent/.env"'

echo "── F2 💥 refusals of a move, the app left as it was"
born f2n --queue=absent; pre="$(git -C "$D" rev-parse HEAD)"
slot "$D" queue default
check "💥 no terminal, no --yes: the plan printed, then refused, nothing changed" '[[ $RC != 0 ]] && has "new services: rabbitmq worker" && has "run it again with --yes" && has "Nothing was changed" && same "$D" "$pre"'
echo "x" > "$D/stray.txt"
slot "$D" queue default --yes
check "💥 an untracked file: refused (a move is one commit, undone whole)" '[[ $RC != 0 ]] && has "the tree has changes" && [[ "$(git -C "$D" rev-parse HEAD)" == "$pre" ]] && [[ -f "$D/stray.txt" ]]'
rm -f "$D/stray.txt"
born f2c --backend=custom --queue=absent
sed -i "s/^\(- \*\*Uses queues:\*\*\|Uses queues:\).*/Uses queues: no/" "$D/backend/CONTRACT.md"; grep -q "Uses queues: no" "$D/backend/CONTRACT.md" || stop "the card edit did not apply"
git -C "$D" commit -qam "the card says no queues"; pre="$(git -C "$D" rev-parse HEAD)"
slot "$D" queue default --yes
check "💥 a custom card answering 'Uses queues: no': refused by the states check, undone whole" '[[ $RC != 0 ]] && has "Uses queues: no" && has "Nothing was changed" && same "$D" "$pre" && [[ ! -e "$D/compose/queue" ]]'

echo "── F2 a slot brought back is Oliva's again: the next sync brings its changes; one still absent stays out"
born f2s --queue=absent; S1="$D"; born f2t --queue=absent; S2="$D"
slot "$S1" queue default --yes; [[ $RC == 0 ]] || stop "the move of $S1"
( cd "$CUT" && echo "# changed in $VER-next" >> compose/queue/base.yml && echo "1.15.1" > OLIVA_VERSION \
  && bash scripts/lib/compose-layout.sh --write-sums >/dev/null && git commit -qam "release: Oliva 1.15.1 (test): the queue changed" \
  && git tag -a v1.15.1 -m next ) || stop "the next cut"
( cd "$S1" && scripts/oliva/sync.sh start ) > "$S1.sync.log" 2>&1; rc1=$?
( cd "$S2" && scripts/oliva/sync.sh start ) > "$S2.sync.log" 2>&1; rc2=$?
check "the app whose queue came back: synced (rc $rc1), the queue's change arrived, the layout green" '[[ $rc1 == 0 ]] && grep -q "changed in $VER-next" "$S1/compose/queue/base.yml" && ( cd "$S1" && source scripts/lib/compose-layout.sh && compose_layout_guard )'
check "the app whose queue is still absent: synced (rc $rc2), no compose/queue" '[[ $rc2 == 0 ]] && [[ ! -e "$S2/compose/queue" ]] && grep -q "Absent slots" "$S2.sync.log"'

echo
if (( FAILS == 0 )); then echo "slot-cmd: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "slot-cmd: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
