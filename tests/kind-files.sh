#!/usr/bin/env bash
#
# An app on an official kind, day to day (official kinds, C4): its files against the marker (an edit named, another
# backend refused), what verify, doctor, deps and the deploy say of it, ./oliva slot under a kind (its dev files, never
# the default's; the card decides), and the way to a backend of one's own. Apps born by the real path from a cut of this
# checkout carrying the test kind. No containers (the deploys run must stop before building).
#
#   tests/kind-files.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"; source "$SRC/tests/lib/testkind.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2
oliva_test_guard_src "$SRC"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1${OUT:+: $(sed -n '1,4p' <<< "$OUT")}"; fi; }
stop() { echo "kind-files: $1: the test stops here (an empty directory would make what follows act on this checkout)"; exit 2; }
KB=scripts/oliva/kinds/backend; K=$KB/testkind
VER="$(cat "$SRC/OLIVA_VERSION")"

CUT="$WORK/cut"
git clone -q "$SRC" "$CUT" || stop "clone"
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$CUT" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$CUT" )
testkind_write "$CUT/$K" || stop "test kind"
mkdir -p "$CUT/$K/files/docs/examples"; echo "an example" > "$CUT/$K/files/docs/examples/job.example"; echo "owned docs/examples/job.example" >> "$CUT/$K/kind.txt"
cp -r "$CUT/$K" "$CUT/$KB/otherkind"; echo "# the other kind" >> "$CUT/$KB/otherkind/files/backend/Dockerfile"
cp -r "$CUT/$K" "$CUT/$KB/noqueue"; testkind_without "$CUT/$KB/noqueue" supports-queue; echo "# no queue" >> "$CUT/$KB/noqueue/files/backend/Dockerfile"
( cd "${CUT:?}" && git checkout -q -B release && git add -A && git commit -qm "working tree" \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "release: Oliva $VER (test cut)" && git tag -f -a "v$VER" -m "test cut" >/dev/null ) || stop "the cut"
born() {   # born <dir> [init flags…]: sets D
  D="$WORK/$1"; shift
  git clone -q --branch release "$CUT" "$D" || stop "clone of $D"
  ( cd "${D:?}" && ./oliva init Twin "$@" ) > "$D.init.log" 2>&1 || stop "birth of $D: $(tail -3 "$D.init.log")"
}
files() { OUT="$( cd "${D:?}" && bash -c 'set -euo pipefail; source scripts/lib/backend-slot.sh; backend_files_guard' 2>&1 )"; RC=$?; }
run() { OUT="$( cd "${D:?}" && "$@" </dev/null 2>&1 )"; RC=$?; }
has() { grep -qF -- "$1" <<< "$OUT"; }
back() { git -C "${D:?}" reset -q --hard "${1:-HEAD}"; }
same() { [[ "$(git -C "${D:?}" rev-parse HEAD)" == "$1" && -z "$(git -C "$D" status --porcelain)" ]]; }
commit() { git -C "${D:?}" add -A && git -C "$D" commit -q --allow-empty -m "$1" || stop "commit $1"; }

echo "── the files against the marker"
born kf-app --backend=testkind; APP="$D"
files; check "as born: silent" '[[ $RC == 0 && -z "$OUT" ]]'
echo "# mine" >> "$D/backend/server.py"; files; check "a shared file edited: silent" '[[ $RC == 0 && -z "$OUT" ]]'
echo "# mine" >> "$D/backend/probe.py"; chmod -x "$D/backend/oliva-seed"; rm "${D:?}/backend/test_server.py"; files
check "owned files edited (bytes, mode) and deleted: named, not refused" '[[ $RC == 0 ]] && grep -q "this app edited:.*backend/probe.py" <<< "$OUT" && grep -q "this app edited:.*backend/oliva-seed" <<< "$OUT" && grep -q "this app deleted: backend/test_server.py" <<< "$OUT" && ! has server.py\ '; back
rm -r "${D:?}/docs"; files; check "docs/ gone (what a deploy leaves on its host): silent" '[[ $RC == 0 && -z "$OUT" ]]'; back
cp "$SRC/backend/Dockerfile" "$D/backend/Dockerfile"; files
check "💥 the default backend's files under the kind's name: red, both named" '[[ $RC == 1 ]] && has "says backend=testkind, but backend/ holds Oliva'"'"'s default backend"'
run env OLIVA_VERIFY_ONLY=app ./oliva verify; check "   … and verify is red on it" '[[ $RC != 0 ]] && has "FAIL  app" && has "holds Oliva"'
run ./oliva doctor; check "   … and doctor says it" 'has "holds Oliva'"'"'s default backend"'
run env SKIP_PULL=1 timeout 300 ./scripts/deploy.sh; check "   … and the deploy stops before building, because of it" '[[ $RC != 0 ]] && has "DEPLOY ABORTED" && has "holds Oliva" && ! has ">> env check"'
run ./oliva env init --staging; run env SKIP_PULL=1 timeout 300 ./scripts/deploy-staging.sh; check "   … and staging's" '[[ $RC != 0 ]] && has "STAGING DEPLOY ABORTED" && has "holds Oliva" && ! has ">> env check"'
back; run env SKIP_PULL=1 timeout 300 ./scripts/deploy.sh; check "   control: as born, the deploy goes past it, to env check (which stops it: no external database)" '[[ $RC != 0 ]] && ! has "holds" && has ">> env check" && has "DATABASE_URL points at the local"'
cp "$D/$KB/otherkind/files/backend/Dockerfile" "$D/backend/Dockerfile"; files
check "💥 another kind's files: red, naming it" '[[ $RC == 1 ]] && has "holds the otherkind backend"'; back
git -C "$D" rm -rq backend docs/examples; files; check "💥 none of its files: red" '[[ $RC == 1 ]] && has "holds none of its files"'; back
cp -a "$APP" "$WORK/lost"; D="$WORK/lost"; git -C "$D" status >/dev/null; sed -i '/^backend/d' "$D/.oliva-app"; files
check "💥 the marker's backend lines lost: not taken for the default, the kind named" '[[ $RC == 1 ]] && has "is the testkind backend"'
born dflt; files; check "a default app: silent" '[[ $RC == 0 && -z "$OUT" ]]'
born cust --backend=custom; cp "$D/$K/files/backend/Dockerfile" "$D/backend/Dockerfile"; files
check "a custom app, whatever its files: silent" '[[ $RC == 0 && -z "$OUT" ]]'
run bash -c 'source scripts/lib/slot-state.sh; backend_skip_reason'; check "custom: the checks of the default are still \"outside Oliva's net\"" '[[ "$OUT" == "backend=custom: outside Oliva'"'"'s net" ]]'

echo "── what the tools say of it"
D="$APP"; run ./oliva doctor
check "doctor: an official backend, its version; not the person's own, nothing \"outside Oliva's net\"" 'has "backend=testkind: an official backend, as Oliva $VER ships it" && ! has "your own backend" && ! has "outside Oliva" && has "SKIP (backend=testkind: a check of the default backend"'
run bash -c 'source scripts/oliva/deps.sh; skip_php'; check "deps: its packages are not read, said" 'has "does not read its packages"'
mv "$D/backend/CONTRACT.md" "$WORK/card"; run env OLIVA_VERIFY_ONLY=app ./oliva verify
check "the card missing: red, with the kind's own as the way back, no word of custom" '[[ $RC != 0 ]] && has "cp $KB/testkind/files/backend/CONTRACT.md backend/CONTRACT.md" && ! has custom'; mv "$WORK/card" "$D/backend/CONTRACT.md"
run ./oliva slot; check "slot's list: an official backend; the births it can name include the kinds" '[[ $RC == 0 ]] && has "testkind an official backend of Oliva" && has "--backend=<default|" && has "testkind|"'

echo "── ./oliva slot under a kind"
tree_of() { git -C "$1" ls-tree -r HEAD; }
for s in queue scheduler; do
  born "a-$s" --backend=testkind "--$s=absent"; A="$D"; pre="$(tree_of "$A")"; born "b-$s" --backend=testkind; B="$D"; D="$A"
  run ./oliva slot "$s" default --yes
  check "$s absent → default: the tree of an app born with it, the kind's dev file included" '[[ $RC == 0 ]] && diff <(tree_of "$A") <(tree_of "$B") >&2 && cmp -s "$A/compose/backend/dev.$s.yml" "$A/$K/files/compose/backend/dev.$s.yml"'
  run ./oliva slot "$s" absent --yes
  check "$s → absent again: the tree it was born with" '[[ $RC == 0 ]] && diff <(tree_of "$A") <(echo "$pre") >&2'
done
D="$WORK/b-queue"; card() { sed -i "s/^$1: .*/$1: $2/" "${D:?}/backend/CONTRACT.md"; commit "card"; pre="$(git -C "$D" rev-parse HEAD)"; }
card "Uses queues" yes; run ./oliva slot queue absent --yes
check "💥 the card says the app uses queues: refused, naming it" '[[ $RC != 0 ]] && has "Uses queues: yes" && has "Answer '"'no'"' there first" && same "$pre"'
card "Uses queues" pending; run ./oliva slot queue absent --yes; check "💥 the card not answered: refused" '[[ $RC != 0 ]] && has "answer it first" && same "$pre"'
card "Uses queues" no; echo "# mine" >> "$D/compose/queue/base.yml"; commit "an edit"; pre="$(git -C "$D" rev-parse HEAD)"; run ./oliva slot queue absent --yes
check "💥 a file of the slot this app edited: refused" '[[ $RC != 0 ]] && same "$pre"'
born nq --backend=noqueue --queue=absent; card "Runs scheduled tasks" no; run ./oliva slot queue default --yes
check "💥 a slot the kind cannot use: refused, undone whole" '[[ $RC != 0 ]] && has "the noqueue kind" && same "$pre"'
# kind.txt without queues, a card saying yes: what M3 found to be a dead end.
cp -a "$WORK/a-scheduler" "$WORK/dead"; D="$WORK/dead"; git -C "$D" status >/dev/null; sed -i 's/^backend=testkind/backend=noqueue/' "$D/.oliva-app"; cp "$D/$KB/noqueue/files/backend/Dockerfile" "$D/backend/"; rm "${D:?}/compose/backend/dev.queue.yml"; run bash -c "source scripts/lib/compose-files.sh; oliva_render_state"; card "Uses queues" yes
run bash -c 'source scripts/lib/slot-state.sh; oliva_states_check'; check "the states check names the move" '[[ $RC == 1 ]] && has "./oliva slot queue absent"'
run ./oliva slot queue absent --yes; check "   … the move says what the card must answer, and why" '[[ $RC != 0 ]] && has "the noqueue backend cannot" && same "$pre"'
card "Uses queues" no; run ./oliva slot queue absent --yes; r1=$RC; run bash -c 'source scripts/lib/slot-state.sh; oliva_states_check'; check "   … and then it runs, and the states are green" '[[ $r1$RC == 00 ]]'

echo "── a backend of one's own, from a kind"
D="$WORK/b-scheduler"; pre="$(git -C "$D" rev-parse HEAD)"; run ./oliva init --adopt --backend=custom
check "declared custom: the version line goes with the kind, nothing deleted" '[[ $RC == 0 ]] && grep -qx "backend=custom" "$D/.oliva-app" && ! grep -q "^backend_from" "$D/.oliva-app" && [[ "$(git -C "$D" diff --name-only "$pre" HEAD)" == .oliva-app ]]'
check "   … the slots its card answers no for: said, with the moves" 'has "./oliva slot queue absent" && has "./oliva slot scheduler absent" && has "verify and the deploys stop"'
run ./oliva slot queue absent --yes; r1=$RC; run ./oliva slot scheduler absent --yes; r2=$RC
run bash -c 'source scripts/lib/slot-state.sh; oliva_states_check && source scripts/lib/compose-layout.sh && compose_layout_guard'; check "   … and after them the states and the layout are green" '[[ $r1$r2$RC == 000 ]]'
echo; (( FAILS == 0 )) && { echo "kind-files: every assertion held"; exit 0; }; echo "kind-files: $FAILS failed (logs in $WORK)"; exit 1
