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

# born <name> [init flags…]: an app born from the cut, as an app is (clone of release + ./oliva init). Sets D.
born() {
  D="$WORK/$1"; shift
  git clone -q --branch release "$CUT" "$D" || stop "clone of $D"
  ( cd "$D" && ./oliva init "$(basename "$D")" "$@" ) > "$D.init.log" 2>&1 || { cat "$D.init.log" >&2; stop "birth of $D"; }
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

echo
if (( FAILS == 0 )); then echo "slot-cmd: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "slot-cmd: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
