#!/usr/bin/env bash
#
# Slot ownership in the 1.14.0 layout (docs/roadmap/epics/E-backend-slot.md, phase D step 4). Apps born
# from this checkout (cut like `release`) and from v1.13.2, synced by the real `sync.sh`.
#
#   O1 a born default app and a born custom app resolve the same dev `config` as at 1.13.2 (custom: no
#      mount of backend/ on the five services) · 💥 the default's backend dev file in a custom app
#   O2 a sync that touches no slot: silent, default and custom
#   O3 Oliva changes compose/backend/dev.yml: the default app receives it silently; a custom app keeps
#      its own, told what was not applied
#   O4 💥 an app's edit to a slot file Oliva owns: drift, named; a custom app's own backend file is not
#   O5 the 1.13.2 `sync.sh` honours the new slot line from the ref (a custom app does not receive
#      compose/backend/dev.yml; a default app does)
#
#   tests/slot-ownership.sh [workdir]      about 2 minutes, no image built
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

# The upstream: this checkout's working tree, cut like `release`, tagged oliva-wt (release tags kept).
UP="$WORK/up"
git clone -q "$SRC" "$UP" || exit 1
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$UP" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$UP" )
( cd "$SRC" && git ls-files --deleted -z ) | ( cd "$UP" && xargs -0 -r rm -f )
( cd "$UP" && git add -A && git commit -qm "working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
  && git commit -qm "cut like release" && git tag oliva-wt ) || { echo "!! could not cut the upstream" >&2; exit 1; }

# born <name> <ref> <default|custom>: an app born by `./oliva init` at <ref>. Prints its directory.
born() {
  local dir="$WORK/$1" flag=()
  [[ "$3" == custom ]] && flag=(--backend=custom)
  git clone -q --no-checkout "$UP" "$dir" || return 1
  ( cd "$dir" && git checkout -q -B release "$2" && git branch -qD main 2>/dev/null
    ./oliva init "Slot App" "${flag[@]}" >/dev/null 2>&1 || { echo "init failed: $1" >&2; exit 1; }
    git add -A && { git diff --cached --quiet || git commit -qm "born"; } >/dev/null ) || return 1
  [[ -f "$dir/.oliva-app" ]] || return 1
  echo "$dir"
}
# A birth that fails stops the run: every check after it would read a directory that is not there.
born_or_die() { born "$@" || { echo "!! could not make the app $1 at $2" >&2; exit 1; }; }
# synth <dir> <name> <script>: an upstream branch from oliva-wt with the change <script> makes.
synth() {
  ( cd "$1" && git worktree add -q -b "$2" "../wt-$2-$(basename "$1")" oliva-wt \
    && cd "../wt-$2-$(basename "$1")" && eval "$3" && git add -A && git commit -qm "synthetic: $2" \
    && cd "$1" && git worktree remove "../wt-$2-$(basename "$1")" )
}
sync_to() { ( cd "$1" && scripts/oliva/sync.sh start "$2" > "$1.sync.log" 2>&1 ); local rc=$?; echo "$rc" > "$1.sync.rc"; return "$rc"; }
finished() { [[ "$(cat "$1.sync.rc")" == 0 ]] && grep -q "al terminar: scripts/oliva/sync.sh verify" "$1.sync.log"; }
silent() { ! grep -qE "Replaced slots|── Drift|Conflictos|this app has backend=custom" "$1.sync.log"; }
drift_of() { sed -n "/── Drift/,/^$/p" "$1.sync.log"; }
# The dev config, the x- extension fields dropped (YAML anchors, not applied to any service by themselves).
devcfg() { ( cd "$1" && docker compose -p slotapp --profile '*' config 2>/dev/null ) | sed "s#$1#<root>#g" \
  | awk '/^x-[a-z-]+:/ { s = 1; next } s && /^[^ ]/ { s = 0 } !s'; }
# The same, to compare with an older Oliva: JSON, B2's gateway additions (the slot states, dev's bind of
# gateway/slots) left out (tests/compose-slots.sh asserts them), the x- fields dropped.
cmpcfg() { ( cd "$1" && docker compose -p slotapp --profile '*' config --format json 2>/dev/null ) | sed "s#$1#<root>#g" \
  | python3 "$SRC/tests/lib/canon-b2.py" --drop-x; }

BE="migrate backend worker realtime-relay scheduler"
backend_mounts() {   # services among the five with a bind of backend/ in the dev config
  awk -v be=" $BE " '/^  [a-z][a-z0-9_-]*:$/ { s = $1; sub(/:$/, "", s) }
    /source: <root>\/backend/ && index(be, " " s " ") && !seen[s]++ { printf "%s ", s }' <<< "$1"
}

echo "── O1 a born app resolves the same dev config as at 1.13.2"
for kind in default custom; do
  o="$(born_or_die "o1old$kind" v1.13.2 "$kind")" || exit 1; n="$(born_or_die "o1new$kind" oliva-wt "$kind")" || exit 1
  cp "$o/.env" "$n/.env"   # the same generated secrets on both sides: a value compared, never printed
  oc="$(devcfg "$o")"; nc="$(devcfg "$n")"; ocj="$(cmpcfg "$o")"; ncj="$(cmpcfg "$n")"
  check "$kind: both resolve (${#oc} and ${#nc} bytes)" '[[ -n "$oc" && -n "$nc" && -n "$ocj" && -n "$ncj" ]]'
  check "$kind: the same dev config as 1.13.2, values included (B2's gateway states aside)" '[[ "$ocj" == "$ncj" ]]'
  [[ "$kind" == default ]] && check "default: the five services mount backend/ (control: the next check can fail)" '[[ "$(tr " " "\n" <<< "$(backend_mounts "$nc")" | sort | xargs)" == "$(tr " " "\n" <<< "$BE" | sort | xargs)" ]]'
  [[ "$kind" == custom ]] && check "custom: no mount of backend/ on the five services" '[[ -z "$(backend_mounts "$nc")" ]]'
done
cp "$WORK/o1newdefault/compose/backend/dev.yml" "$WORK/o1newcustom/compose/backend/dev.yml"
check "💥 the default's backend dev file in a custom app: its config is not 1.13.2's, PHP mounts back" '[[ "$(cmpcfg "$WORK/o1newcustom")" != "$ocj" && -n "$(backend_mounts "$(devcfg "$WORK/o1newcustom")")" ]]'

echo "── O2 a sync that touches no slot: silent"
for kind in default custom; do
  d="$(born_or_die "o2$kind" oliva-wt "$kind")" || exit 1
  synth "$d" up-gw "echo '# synthetic' >> gateway/Caddyfile"
  sync_to "$d" up-gw
  check "$kind: the sync ran to its end" 'finished "$d"'
  check "$kind: silent (no replaced slot, drift, conflict or override notice)" 'silent "$d"'
  check "$kind: the change arrived" 'grep -q "# synthetic" "$d/gateway/Caddyfile"'
done

echo "── O3 Oliva changes compose/backend/dev.yml (and compose/gateway/dev.yml)"
change="sed -i 's/^  backend:\$/&\\n    # synthetic: a new dev option of the default backend/' compose/backend/dev.yml && grep -q 'synthetic: a new dev option' compose/backend/dev.yml && echo '# synthetic-gw' >> compose/gateway/dev.yml"
d="$(born_or_die o3default oliva-wt default)" || exit 1; synth "$d" up-slot "$change"; sync_to "$d" up-slot
check "default: the sync ran to its end, silent" 'finished "$d" && silent "$d"'
check "default: both changes received" 'grep -q "synthetic: a new dev option" "$d/compose/backend/dev.yml" && grep -q "# synthetic-gw" "$d/compose/gateway/dev.yml"'
d="$(born_or_die o3custom oliva-wt custom)" || exit 1; pre="$(git -C "$d" rev-parse HEAD)"; synth "$d" up-slot "$change"; sync_to "$d" up-slot
check "custom: the sync ran to its end" 'finished "$d"'
check "custom: compose/backend/dev.yml is still the app's" 'git -C "$d" diff --quiet "$pre" -- compose/backend && [[ -z "$(git -C "$d" status --porcelain -- compose/backend)" ]]'
check "custom: the gateway's change arrived" 'grep -q "# synthetic-gw" "$d/compose/gateway/dev.yml"'
check "custom: told what was not applied, naming compose/backend/" 'grep -q "Replaced slots" "$d.sync.log" && grep -q "\[backend=custom\]  compose/backend/" "$d.sync.log"'
check "custom: no drift, no old override notice" '[[ -z "$(drift_of "$d")" ]] && ! grep -q "this app has backend=custom" "$d.sync.log"'

echo "── O4 💥 an app's edit to a slot file Oliva owns: drift, named"
d="$(born_or_die o4default oliva-wt default)" || exit 1
( cd "$d" && echo '# the app edits Oliva' >> compose/gateway/dev.yml && git commit -qam "edit Oliva's gateway dev file" )
synth "$d" up-gw "echo '# synthetic' >> gateway/Caddyfile"; sync_to "$d" up-gw
check "default: the drift names compose/gateway/dev.yml" 'grep -q "compose/gateway/dev.yml" <<< "$(drift_of "$d")"'
d="$(born_or_die o4custom oliva-wt custom)" || exit 1
( cd "$d" && echo '# mine' >> compose/backend/dev.yml && echo '# the app edits Oliva' >> compose/frontend/dev.yml && git commit -qam "edits" )
synth "$d" up-gw "echo '# synthetic' >> gateway/Caddyfile"; sync_to "$d" up-gw
check "custom: the drift names compose/frontend/dev.yml" 'grep -q "compose/frontend/dev.yml" <<< "$(drift_of "$d")"'
check "custom: its own compose/backend/dev.yml is not drift" '! grep -q "compose/backend" <<< "$(drift_of "$d")"'

echo "── O5 the 1.13.2 sync.sh honours the new slot line from the ref"
d="$(born_or_die o5custom v1.13.2 custom)" || exit 1; pre="$(git -C "$d" rev-parse HEAD)"
check "control: the app's sync.sh is 1.13.2's (no compose/ line in its own slot-paths.txt)" '! grep -q "compose/backend/" "$d/scripts/oliva/slot-paths.txt" && cmp -s "$d/scripts/oliva/sync.sh" <(git -C "$UP" show v1.13.2:scripts/oliva/sync.sh)'
sync_to "$d" oliva-wt
check "custom: the backend's dev files not received (not in the tree, not in the index)" '[[ ! -e "$d/compose/backend/dev.yml" ]] && [[ -z "$(git -C "$d" ls-files -- compose/backend/dev.yml "compose/backend/dev.*.yml")" ]]'
check "custom: the backend's contract files received (R23: base, prod, shared, staging stay Oliva's)" '[[ -f "$d/compose/backend/base.yml" && -f "$d/compose/backend/prod.yml" && -f "$d/compose/backend/shared.yml" && -f "$d/compose/backend/staging.yml" ]]'
check "custom: backend/ as it was" 'git -C "$d" diff --quiet "$pre" -- backend'
check "custom: the other slots' dev files received" '[[ -f "$d/compose/gateway/dev.yml" && -f "$d/compose/frontend/dev.yml" ]]'
check "custom: the replaced-slot block names compose/backend/" 'grep -q "compose/backend/" "$d.sync.log"'
d="$(born_or_die o5default v1.13.2 default)" || exit 1; sync_to "$d" oliva-wt
check "default: compose/backend/dev.yml received" '[[ -f "$d/compose/backend/dev.yml" ]]'
echo "   (O5 conflicts, for the record: custom [$(git -C "$WORK/o5custom" diff --name-only --diff-filter=U | tr '\n' ' ')] default [$(git -C "$d" diff --name-only --diff-filter=U | tr '\n' ' ')]; step 5 settles the layout)"

echo
if (( FAILS == 0 )); then echo "slot-ownership: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "slot-ownership: $FAILS assertion(s) failed. Apps and logs kept in $WORK"
exit 1
