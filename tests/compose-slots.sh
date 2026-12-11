#!/usr/bin/env bash
#
# Compose by slot and joint, from the marker (scaffolding B1; OM8 made real). Apps born from v1.14.2 and from
# this working tree (cut like `release`), the same env files on both:
#   - identity: every stack's `config` (all profiles, and the default ones) equal to 1.14.2's, through Oliva's
#     helper; dev also through a bare `docker compose` from the root, from backend/ and from / (an include of
#     compose.state.yml, R1); a custom backend's too (its dev files split, R24);
#   - the matrix: with every state running (phase B simulated in the copy's data), each combination of absent
#     slots on each stack resolves through the helper, with no service of an absent slot, and a bare dev too;
#   - x-backend-build: its copies byte-equal (R9).
#   - the compose-layout guard on a slot left out: green, then a hand-edited state file and a file of the
#     absent slot each red in the guard, doctor, verify and deploy (before its build).
#   - the crossing by sync (OS17): apps born on 1.14.2 (default, custom) sync to a test 1.15.0; the 1.15.0
#     engine records the layout and renders the state, stacks identical; 💥 N14 an app on 1.14.1 jumping
#     straight: red naming init --adopt, then green after it.
# No containers. ~4 min.
#
#   tests/compose-slots.sh [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
W="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
unset COMPOSE_FILE COMPOSE_PROFILES COMPOSE_PROJECT_NAME OLIVA_STACK
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
REF=v1.14.2

# born <dir> <ref|wt> [custom]: an app born from the tag, or from this working tree cut like release.
born() {
  local d="$W/$1" from="$2" kind="${3:-}"
  rm -rf "$d"; git clone -q "$SRC" "$d" || return 1
  if [[ "$from" == wt ]]; then
    ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$d" && git apply --whitespace=nowarn 2>/dev/null || true )
    ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$d" )
    ( cd "$d" && git add -A && git commit -qm wt --allow-empty \
      && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm cut ) >/dev/null || return 1
  else
    # A born app has no `main` until its init makes one; this checkout's own `main` (CI on a push to main) made
    # 1.14.2's init fail ("a branch named 'main' already exists"), as every other birth here already handles.
    ( cd "$d" && git checkout -q "$from" -B release && { git branch -qD main 2>/dev/null; true; } ) || return 1
  fi
  ( cd "$d" && ./oliva init "Slots App" ${kind:+--backend=custom} >/dev/null 2>&1 ) || return 1
}
canon() { sed "s#$W/$1/#$W/APP/#g; s#$W/$1\"#$W/APP\"#g" | python3 "$SRC/tests/lib/canon-b2.py"; }   # B2's gateway additions left out: asserted below
# cfg <dir> <stack> <all|default> → the canonical config through the helper
cfg() {
  local prof=(); [[ "$3" == all ]] && prof=(--profile '*')
  ( cd "$W/$1" && source scripts/lib/compose-files.sh && oliva_compose "$2" && "${OLIVA_COMPOSE[@]}" -p app "${prof[@]}" config --format json 2>"$W/$1.err" ) | canon "$1"
}

echo "── setup: apps born from $REF and from this tree"
born old "$REF" && born new wt && born oldc "$REF" custom && born newc wt custom || { echo "birth failed"; exit 1; }
( cd "$W/old" && ./oliva env init >/dev/null 2>&1 && ./oliva env init --staging >/dev/null 2>&1 ) || { echo "env init failed"; exit 1; }
for a in new oldc newc; do cp "$W/old/.env" "$W/old/.env.staging" "$W/$a/"; rm -rf "$W/$a/secrets"; cp -a "$W/old/secrets" "$W/$a/"; done

echo "── B2: the gateway's slot states are the only addition to $REF's gateway (their effect: tests/gateway-slots.sh)"
for st in dev prod staging; do
  g="$( for a in old new; do ( cd "$W/$a" && source scripts/lib/compose-files.sh && oliva_compose "$st" && "${OLIVA_COMPOSE[@]}" -p app config --format json 2>/dev/null ) \
        | python3 -c 'import json,sys; e=json.load(sys.stdin)["services"]["gateway"].get("environment",{}); print(json.dumps(e, sort_keys=True))'; done )"
  added="$(python3 -c 'import json,sys; o,n=[json.loads(l) for l in sys.stdin.read().splitlines()]; print(" ".join(f"{k}={n[k]}" for k in sorted(set(n)-set(o))), "|", [k for k in o if o[k]!=n.get(k)])' <<< "$g")"
  [[ "$added" == "OLIVA_GATEWAY_BACKEND=present OLIVA_GATEWAY_BACKEND_EXTERNAL= OLIVA_GATEWAY_FRONTEND=present OLIVA_GATEWAY_FRONTEND_EXTERNAL= OLIVA_GATEWAY_REALTIME=present OLIVA_GATEWAY_REALTIME_EXTERNAL= | []" ]] \
    && ok "$st: the gateway gains exactly the six states (three present, no knob), nothing else changed" || bad "$st: gateway env vs $REF: $added"
done

echo "── identity with $REF, an all-default app"
for st in dev prod shared staging; do for p in all default; do
  a="$(cfg old $st $p)"; b="$(cfg new $st $p)"
  [[ -n "$a" && "$a" == "$b" ]] && ok "$st ($p profiles) identical" || { bad "$st ($p profiles) differs: $(head -c 200 "$W/new.err")"; diff <(echo "$a") <(echo "$b") | head -8 | sed 's/^/        /'; }
done; done
base="$(cfg old dev all)"
for from in . backend /; do
  if [[ "$from" == / ]]; then b="$( cd / && docker compose --project-directory "$W/new" -p app --profile '*' config --format json 2>/dev/null | canon new )"
  else b="$( cd "$W/new/$from" && docker compose -p app --profile '*' config --format json 2>/dev/null | canon new )"; fi
  [[ "$base" == "$b" ]] && ok "a bare docker compose from $from: dev identical (compose.yaml → compose.state.yml)" || bad "a bare docker compose from $from differs"
done

echo "── identity with $REF, a custom backend (its dev files split by slot: R24)"
for st in dev prod shared staging; do
  a="$(cfg oldc $st all)"; b="$(cfg newc $st all)"
  [[ -n "$a" && "$a" == "$b" ]] && ok "custom: $st identical" || { bad "custom: $st differs: $(head -c 200 "$W/newc.err")"; diff <(echo "$a") <(echo "$b") | head -8 | sed 's/^/        /'; }
done
for f in dev.yml dev.queue.yml dev.scheduler.yml; do
  [[ -f "$W/newc/compose/backend/$f" ]] && ok "custom: compose/backend/$f written at birth (the app's)" || bad "custom: no compose/backend/$f"
done
[[ ! -e "$W/newc/compose/backend/dev.scheduler+database.yml" ]] && ok "custom: no dev.scheduler+database.yml (the default's wait is not imposed on its scheduler)" || bad "custom: dev.scheduler+database.yml written"

# 💥 the default's dev extra left in the custom app: the identity above must see it (proves the comparison bites).
cp "$SRC/compose/backend/dev.scheduler+database.yml" "$W/newc/compose/backend/"
( cd "$W/newc" && source scripts/lib/compose-files.sh && oliva_render_state )
[[ "$(cfg oldc dev all)" != "$(cfg newc dev all)" ]] && ok "💥 the default's scheduler+database extra in a custom app: dev differs" || bad "💥 the default's extra in a custom app: not seen"
rm -f "$W/newc/compose/backend/dev.scheduler+database.yml"; ( cd "$W/newc" && source scripts/lib/compose-files.sh && oliva_render_state )
[[ "$(cfg oldc dev all)" == "$(cfg newc dev all)" ]] && ok "control: removed again, identical" || bad "control: still differs after removing it"

echo "── compose files no stack loads: the guard names them (a misspelt slot, a joint or a directory of the app's own)"
gl() { ( cd "$W/$1" && bash scripts/lib/compose-layout.sh ) 2>&1; }
out="$(gl newc)"; rc=$?
(( rc == 0 )) && ok "control: the custom app's guard is green (its three dev files known)" || { bad "control: custom guard rc $rc"; sed 's/^/        /' <<< "$out" | head -3; }
printf 'services: {}\n' > "$W/newc/compose/backend/dev.scheduler+database.yml"
out="$(gl newc)"; rc=$?
(( rc != 0 )) && grep -q "compose.state.yml differs" <<< "$out" && ! grep -q "no stack loads" <<< "$out" \
  && ok "custom: its own dev.scheduler+database.yml: the state must be rendered again (said), not refused as unloaded" || bad "custom: after adding its own dev file: rc $rc: $(head -c 160 <<< "$out")"
( cd "$W/newc" && source scripts/lib/compose-files.sh && oliva_render_state )
out="$(gl newc)"; rc=$?
(( rc == 0 )) && grep -qx "      - compose/backend/dev.scheduler+database.yml" "$W/newc/compose.state.yml" && ok "custom: rendered again → green, the file listed" || bad "custom: after rendering: rc $rc: $(head -c 160 <<< "$out")"
rm -f "$W/newc/compose/backend/dev.scheduler+database.yml"; ( cd "$W/newc" && source scripts/lib/compose-files.sh && oliva_render_state )
for f in compose/backend/dev.qeue.yml compose/backend/dev.gateway.yml compose/joints/backend+qeue/base.yml compose/mine/dev.yml; do
  mkdir -p "$W/newc/$(dirname "$f")"; printf 'services: {}\n' > "$W/newc/$f"
  out="$(gl newc)"; rc=$?
  (( rc != 0 )) && grep -qF "$f is under compose/ but no stack loads it" <<< "$out" && ok "💥 custom: $f → red, named" || bad "💥 custom: $f → rc $rc"
  rm -f "$W/newc/$f"; rmdir "$W/newc/$(dirname "$f")" 2>/dev/null
done
mkdir -p "$W/new/compose/backend"; printf 'services: {}\n' > "$W/new/compose/backend/dev.queue+realtime.yml"
out="$(gl new)"; rc=$?
(( rc != 0 )) && grep -qF "dev.queue+realtime.yml is under compose/ but no stack loads it" <<< "$out" && ok "💥 default: a backend dev file that is not Oliva's (the default's are) → red" || bad "💥 default: rc $rc"
rm -f "$W/new/compose/backend/dev.queue+realtime.yml"
(( $(gl new >/dev/null; echo $?) == 0 )) && ok "control: removed, the default app green again" || bad "control: default still red"

echo "── the matrix: every combination of absent slots, every stack (phase B simulated)"
sed -i '/^pending /d' "$W/new/scripts/oliva/slot-states.txt"
declare -A SVC=( [backend]="migrate backend realtime-relay" [scheduler]="scheduler" [database]="database" [queue]="rabbitmq" [realtime]="realtime" [frontend]="frontend" )
combo() {
  local st s x fail="" svcs m
  cp "$W/old.marker" "$W/new/.oliva-app"; for s in "$@"; do echo "$s=absent" >> "$W/new/.oliva-app"; done
  ( cd "$W/new" && source scripts/lib/compose-files.sh && oliva_render_state ) || { echo "        absent=[$*] render failed"; return 1; }
  for st in dev prod shared staging; do
    svcs="$( cd "$W/new" && source scripts/lib/compose-files.sh && oliva_compose "$st" && "${OLIVA_COMPOSE[@]}" -p app --profile '*' config --services 2>"$W/combo.err" )" \
      || { fail+=" $st:invalid($(head -c 160 "$W/combo.err"))"; continue; }
    for s in "$@"; do for x in ${SVC[$s]}; do grep -qx "$x" <<< "$svcs" && fail+=" $st:$x"; done; done
    [[ " $* " == *" queue "* || " $* " == *" backend "* ]] && grep -qx worker <<< "$svcs" && fail+=" $st:worker"
  done
  m="$( cd "$W/new" && docker compose -p app --profile '*' config --services 2>&1 )" || fail+=" bare-dev:invalid"
  for s in "$@"; do for x in ${SVC[$s]}; do grep -qx "$x" <<< "$m" && fail+=" bare-dev:$x"; done; done
  [[ -z "$fail" ]] || { echo "        absent=[$*]$fail"; return 1; }
}
cp "$W/new/.oliva-app" "$W/old.marker"
n=0; nb=0
for d in "" database; do for q in "" queue; do for r in "" realtime; do for c in "" scheduler; do for f in "" frontend; do
  n=$((n + 1)); combo $d $q $r $c $f || nb=$((nb + 1))
done; done; done; done; done
n=$((n + 1)); combo backend database queue realtime scheduler || nb=$((nb + 1))
(( nb == 0 )) && ok "$n combinations x 4 stacks + a bare dev: each resolves, no service of an absent slot" || bad "$nb of $n combinations"
cp "$W/old.marker" "$W/new/.oliva-app"; ( cd "$W/new" && source scripts/lib/compose-files.sh && oliva_render_state )

echo "── a reader failing halfway: every list builder says so and makes no list (no partial view)"
half() {   # half <code> [slot]: run <code> with oliva_marker_get failing on <slot> (queue), after the whole-marker check passed
  ( cd "$W/new" && source scripts/lib/compose-files.sh && source scripts/lib/compose-layout.sh && source scripts/lib/backend-slot.sh   # loaded first: oliva_states_check would load it later, re-sourcing the reader over the simulation
    set +u   # as CI's slot step runs it (bash -c, no set -u): an unbound variable must not be what makes it red
    eval "$(declare -f oliva_marker_get | sed '1s/oliva_marker_get/_real_marker_get/')"
    oliva_marker_get() { [[ "$1" == "${HALF_SLOT:-queue}" ]] && { echo "!! simulated read failure" >&2; return 1; }; _real_marker_get "$@"; }
    eval "$1" )
}
out="$(half 'oliva_slot_files prod' 2>/dev/null)"; rc=$?
(( rc != 0 )) && [[ -z "$out" ]] && ok "oliva_slot_files: rc $rc, no list" || bad "oliva_slot_files: rc $rc, printed $(wc -l <<< "$out") lines (a partial list)"
half 'oliva_compose_args prod' >/dev/null 2>&1; rc=$?
(( rc != 0 )) && ok "oliva_compose_args: rc $rc" || bad "oliva_compose_args: rc 0 on a partial read"
half 'oliva_compose_views dev' >/dev/null 2>&1; rc=$?
(( rc != 0 )) && ok "oliva_compose_views dev: rc $rc" || bad "oliva_compose_views dev: rc 0 on a partial read"
half 'oliva_render_state --print' >/dev/null 2>&1; rc=$?
(( rc != 0 )) && ok "oliva_render_state: rc $rc" || bad "oliva_render_state: rc 0 on a partial read"
bad_slots=""
for hs in backend frontend database queue realtime scheduler gateway; do
  HALF_SLOT=$hs half 'oliva_states_check' >/dev/null 2>&1 || continue; bad_slots+=" states_check:$hs"
done
for hs in backend frontend database queue realtime scheduler gateway; do
  HALF_SLOT=$hs half 'oliva_slot_files prod' >/dev/null 2>&1 || continue; bad_slots+=" slot_files:$hs"
done
[[ -z "$bad_slots" ]] && ok "oliva_states_check and oliva_slot_files: red with the read failing on each of the seven slots" || bad "green on a partial read:$bad_slots"
out="$(half 'compose_layout_guard; echo "rc=$?"; printf "%s\n" "${CL_ERR[@]}"' 2>/dev/null)"
grep -q "^rc=0$" <<< "$out" && bad "compose-layout: green on a partial read" || ok "compose-layout: red on a partial read"
# control: the same harness with no failure lists what the marker says
out="$( cd "$W/new" && source scripts/lib/compose-files.sh && oliva_slot_files prod )"
grep -qx compose/queue/prod.yml <<< "$out" || grep -qx compose/queue/base.yml <<< "$out" && ok "control: without the failure the list has the queue's files" || bad "control: no queue file in the list"

echo "── the compose-layout guard on an app that leaves the queue out (R11, R13): doctor, verify, deploy"
L="$W/new"
lay() {   # lay <tag>: guard, doctor, verify, deploy on $L → "$tag.{g,d,v,p}" and their rc
  ( cd "$L" && bash scripts/lib/compose-layout.sh ) > "$W/$1.g" 2>&1; echo $? > "$W/$1.grc"
  ( cd "$L" && ./oliva doctor ) > "$W/$1.d" 2>&1
  ( cd "$L" && OLIVA_VERIFY_ONLY=compose-layout ./oliva verify ) > "$W/$1.v" 2>&1; echo $? > "$W/$1.vrc"
  ( cd "$L" && SKIP_PULL=1 timeout 120 ./scripts/deploy.sh ) > "$W/$1.p" 2>&1; echo $? > "$W/$1.prc"
}
red() {   # red <tag> <text>: red in all four, each naming <text>; the deploy before its build
  local t="$1" x="$2"
  [[ $(cat "$W/$t.grc") != 0 ]] && grep -qF -- "$x" "$W/$t.g" && ok "$t guard: red, naming it" || bad "$t guard: rc $(cat "$W/$t.grc")"
  sed -n '/compose layout/,/── /p' "$W/$t.d" | grep -qF -- "$x" && ok "$t doctor: says it" || bad "$t doctor: silent"
  [[ $(cat "$W/$t.vrc") != 0 ]] && grep -qF -- "$x" "$W/$t.v" && ok "$t verify: red, naming it" || bad "$t verify: rc $(cat "$W/$t.vrc")"
  [[ $(cat "$W/$t.prc") != 0 ]] && grep -q "DEPLOY ABORTED: '.*' is not on the" "$W/$t.p" && ! grep -q '^>> build' "$W/$t.p" && ok "$t deploy: aborted before the build" || bad "$t deploy: rc $(cat "$W/$t.prc")"
}
( cd "$L" && source scripts/lib/slot-state.sh && oliva_marker_set queue absent && source scripts/lib/compose-files.sh && oliva_render_state \
  && git rm -q compose/queue/*.yml compose/backend/dev.queue.yml compose/joints/backend+queue/*.yml && git add -A && git commit -qm "queue absent" )
lay q0
[[ $(cat "$W/q0.grc") == 0 ]] && ok "control: queue=absent, its files deleted, the state rendered: guard green" || { bad "control: guard rc $(cat "$W/q0.grc")"; sed 's/^/        /' "$W/q0.g"; }
grep -q "on the 1.15.0 compose layout" "$W/q0.d" && ok "control: doctor green" || bad "control: doctor not green"
[[ $(cat "$W/q0.vrc") == 0 ]] && ok "control: verify green" || bad "control: verify rc $(cat "$W/q0.vrc")"
grep -q '^>> env check' "$W/q0.p" && ! grep -q '^>> build' "$W/q0.p" && ok "control: the deploy goes past the layout (env check stops it: deploy.sh is shared infra, no local database; nothing built)" || bad "control: the deploy stopped at the layout, or reached its build"
# 💥 M3 a hand edit: the absent queue's dev file put back in the state file
sed -i 's|^      - compose/realtime/dev.yml$|&\n      - compose/queue/dev.yml|' "$L/compose.state.yml"
grep -q "compose/queue/dev.yml" "$L/compose.state.yml" || bad "M3 did not apply"
lay m3; red m3 "compose.state.yml differs from what .oliva-app says"
git -C "$L" checkout -q -- compose.state.yml
# 💥 M4 a file of the absent slot left in place
mkdir -p "$L/compose/queue"; git -C "$L" show HEAD~1:compose/queue/base.yml > "$L/compose/queue/base.yml"
lay m4; red m4 "compose/queue/base.yml is a file of a slot this app left out"
rm -f "$L/compose/queue/base.yml"; rmdir "$L/compose/queue" 2>/dev/null

echo "── the crossing by sync (OS17): apps on 1.14.2 sync to a test 1.15.0 (this tree, merged over $REF like release)"
UP="$W/up"; rm -rf "$UP"; git clone -q "$SRC" "$UP"
( cd "$UP" && ( cd "$SRC" && git diff HEAD --binary ) | git apply --whitespace=nowarn 2>/dev/null
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$UP" )
  echo 1.15.0 > OLIVA_VERSION; git add -A && git commit -qm "1.15.0 (test, working tree)" --allow-empty && git branch -qf wt
  git switch -q -C release "$REF" && git merge -q --no-ff --no-commit wt >/dev/null 2>&1
  git rm -rqf --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) >/dev/null 2>&1
  [[ -z "$(git diff --name-only --diff-filter=U)" ]] && git add -A && git commit -qm "release: Oliva 1.15.0 (test)" ) \
  || { bad "could not build the test 1.15.0 upstream"; }
# crossapp <name> <ref> [custom]: born at <ref> from the test upstream, env files shared, oliva-upstream set.
crossapp() {
  local d="$W/$1"; rm -rf "$d"; git clone -q --no-checkout "$UP" "$d" || return 1
  ( cd "$d" && git checkout -q -B release "$2" && git branch -qD main 2>/dev/null; git remote rename origin oliva-upstream \
    && ./oliva init "Cross App" ${3:+--backend=custom} >/dev/null 2>&1 ) || return 1
  cp "$W/old/.env" "$W/old/.env.staging" "$d/"; rm -rf "$d/secrets"; cp -a "$W/old/secrets" "$d/"
}
synced() { ( cd "$W/$1" && scripts/oliva/sync.sh start oliva-upstream/release ) > "$W/$1.sync" 2>&1; }
snap() { local st; for st in dev prod shared staging; do cfg "$1" "$st" all; done; }
for kind in "" custom; do
  n="x14${kind:+c}"; lbl="${kind:-default}"
  crossapp "$n" "$REF" $kind || { bad "$lbl: birth at $REF failed"; continue; }
  before="$(snap "$n")"; pre="$(git -C "$W/$n" rev-parse HEAD)"; synced "$n"; rc=$?
  d="$W/$n"
  [[ $rc == 0 && ! -f "$(git -C "$d" rev-parse --git-dir)/MERGE_HEAD" ]] && ok "$lbl: the sync ran clean (rc 0)" || { bad "$lbl: sync rc $rc"; tail -5 "$W/$n.sync" | sed 's/^/        /'; }
  grep -qx "compose_layout=1.15.0" "$d/.oliva-app" && ok "$lbl: the layout recorded, by the 1.15.0 engine" || bad "$lbl: .oliva-app says $(grep compose_layout "$d/.oliva-app")"
  grep -q "the 1.15.0 compose layout: compose.state.yml rendered" "$W/$n.sync" && ok "$lbl: the sync says so" || bad "$lbl: the sync is silent about it"
  [[ -z "$(git -C "$d" status --porcelain)" ]] && git -C "$d" log -1 --format=%s | grep -q "^sync: the 1.15.0 compose layout" && ok "$lbl: committed after the merge, tree clean" || bad "$lbl: not committed: $(git -C "$d" status --porcelain | head -3 | tr '\n' ' ')"
  ( cd "$d" && bash scripts/lib/compose-layout.sh >/dev/null 2>&1 ) && ok "$lbl: the compose-layout guard green" || bad "$lbl: guard red: $( cd "$d" && bash scripts/lib/compose-layout.sh 2>&1 | head -3)"
  [[ -n "$before" && "$before" == "$(snap "$n")" ]] && ok "$lbl: the four stacks identical before and after the sync" || bad "$lbl: a stack changed across the sync"
  if [[ -n "$kind" ]]; then
    [[ ! -e "$d/compose/backend/dev.scheduler+database.yml" && ! -e "$d/compose/backend/dev.queue.yml" ]] && ok "custom: no backend dev file of Oliva's arrived (R23: the app's)" || bad "custom: Oliva's backend dev files reached the app"
    git -C "$d" diff --quiet "$pre" HEAD -- compose/backend/dev.yml && ok "custom: its compose/backend/dev.yml untouched by the sync" || bad "custom: the sync changed compose/backend/dev.yml"
    for f in base prod shared staging; do [[ -f "$d/compose/backend/$f.yml" ]] || bad "custom: compose/backend/$f.yml (Oliva's contract) did not arrive"; done
  fi
done
# 💥 N14: an app on 1.14.1 syncs straight to 1.15.0: its own engine merges (no hand-off), nothing renders.
crossapp x141 v1.14.1 || bad "birth at v1.14.1 failed"
synced x141; rc=$?
# The old engine must have MERGED (rc 0, 1.15.0's files here): before 1.15.0 split UPGRADING.md, it died of
# SIGPIPE with a recent git before merging (X46), and the checks below passed on an app still on 1.14.1.
[[ $rc == 0 ]] && [[ "$(cat "$W/x141/OLIVA_VERSION")" == 1.15.0 && -f "$W/x141/compose.base.yml" ]] \
  && ok "N14: 1.14.1's own engine merged 1.15.0 (rc 0), with any git" || { bad "N14: the 1.14.1 engine's sync: rc $rc, OLIVA_VERSION $(cat "$W/x141/OLIVA_VERSION")"; tail -4 "$W/x141.sync" | sed 's/^/        /'; }
grep -q "compose_layout=1.14.0" "$W/x141/.oliva-app" && [[ ! -f "$W/x141/compose.state.yml" ]] && ok "💥 N14 control: 1.14.1's engine leaves the layout at 1.14.0, no state file" || bad "N14: the old engine rendered (the case proves nothing)"
out="$( cd "$W/x141" && bash scripts/lib/compose-layout.sh 2>&1 )"; rc=$?
(( rc != 0 )) && grep -q "init --adopt" <<< "$out" && ok "💥 N14: the guard is red and names ./oliva init --adopt" || bad "N14: guard rc $rc: $out"
( cd "$W/x141" && ./oliva init --adopt > "$W/x141.adopt" 2>&1 ); rc=$?
(( rc == 0 )) && ( cd "$W/x141" && bash scripts/lib/compose-layout.sh >/dev/null 2>&1 ) && grep -qx "compose_layout=1.15.0" "$W/x141/.oliva-app" && [[ -z "$(git -C "$W/x141" status --porcelain)" ]] \
  && ok "N14: after ./oliva init --adopt: layout 1.15.0, guard green, committed" || { bad "N14: init --adopt rc $rc"; tail -5 "$W/x141.adopt" | sed 's/^/        /'; }

echo "── x-backend-build: one block, copied where the backend image is built (R9)"
blocks="$(cd "$SRC" && for f in $(grep -rl '^x-backend-build:' compose compose.base.yml 2>/dev/null); do awk '/^x-backend-build:/ { p = 1 } p && /^[a-z]/ && !/^x-backend-build:/ { exit } p' "$f" | md5sum; done | sort -u | wc -l)"
copies="$(cd "$SRC" && grep -rl '^x-backend-build:' compose compose.base.yml 2>/dev/null | wc -l)"
(( copies >= 3 && blocks == 1 )) && ok "$copies copies, byte-equal" || bad "x-backend-build: $copies copies, $blocks different blocks"

echo; (( FAILS == 0 )) && { echo "compose-slots: every assertion held"; rm -rf "$W"; exit 0; }
echo "compose-slots: $FAILS failed (work dir: $W)"; exit 1
