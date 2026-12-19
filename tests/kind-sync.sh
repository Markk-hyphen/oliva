#!/usr/bin/env bash
#
# The kind rule in the sync (official kinds, C3; scripts/lib/kind-sync.sh), by the real path: a test Oliva whose
# `release` has three versions of the test kind (1.16.0, 1.17.0, 1.18.0), an app born with `./oliva init
# --backend=testkind`, and `scripts/oliva/sync.sh start`, hand-off included. OM10's assertions, the situations of
# tests/scaffolding/kind-base/probe.py, every refusal (nothing written). With --live: the
# app after two syncs, its edits kept, through `./oliva verify` (which runs conformance).
#
#   tests/kind-sync.sh [--live] [workdir]
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
LIVE=0; [[ "${1:-}" == --live ]] && { LIVE=1; shift; }
source "$SRC/tests/lib/workdir.sh"; source "$SRC/tests/lib/testkind.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2
oliva_test_guard_src "$SRC"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
export TMPDIR="$WORK/tmp"; mkdir -p "$TMPDIR"
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
stop() { echo "kind-sync: $1: the test stops here (an empty directory would make what follows act on this checkout)"; exit 2; }
K=scripts/oliva/kinds/backend/testkind
lines() { local i; for i in $(seq 1 12); do echo "$1 line $i"; done; }

# ── the test Oliva ─────────────────────────────────────────────────────────────
UP="$WORK/up"
git clone -q "$SRC" "$UP" || stop "clone"
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$UP" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$UP" )
( cd "${UP:?}" && git checkout -q -B release && git add -A && git commit -qm "this checkout's working tree" --allow-empty \
  && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm "cut like release" ) >/dev/null || stop "cut"
# A version before the kind existed, made here: CI's checkout is shallow, the real ones are not in its history.
( cd "${UP:?}" && echo 1.15.9 > OLIVA_VERSION && git commit -qam "release 1.15.9, no kind yet" ) || stop "1.15.9"
testkind_write "$UP/$K" || stop "test kind"
T="$UP/$K/files/backend/t"; mkdir -p "$T" "$UP/$K/hooks"
printf '#!/bin/sh\ntrue\n' > "$UP/$K/hooks/locks"; chmod +x "$UP/$K/hooks/locks"
class() { sed -i "\\# backend/t/$2\\( 755\\)\\?\$#d" "$UP/$K/kind.txt"; [[ "$1" == - ]] || echo "$1 backend/t/$2${3:+ $3}" >> "$UP/$K/kind.txt"; }
file() { lines "$3" > "$T/$2"; class "$1" "$2"; }
sub() { grep -q "^$2\$" "$T/$1" || stop "no line '$2' in $1"; sed -i "s/^$2\$/$3/" "$T/$1"; }
release() {   # release <version>: the change lands first, then the version, as in Oliva
  ( cd "${UP:?}" && git add -A && git commit -qm "changes for $1" && echo "$1" > OLIVA_VERSION && git commit -qam "release $1" && git tag "t$1" ) || stop "release $1"
  ( cd "${UP:?}" && bash -c 'source scripts/lib/slot-state.sh; source scripts/lib/kind.sh; oliva_kind_lint backend testkind '"$K" ) || stop "the kind of $1 is not valid"
}
echo 'hook locks' >> "$UP/$K/kind.txt"
for f in main own_edit own_apart legacy legacy2 keep_old old_name gone_own; do file owned "$f.py" "$f"; done
file owned run.sh run
for f in config settings crlf notes doc once; do file shared "$f.txt" "$f"; done
file app routes.py routes
echo "pkg==1" > "$T/reqs.lock"; class lock reqs.lock
printf 'PNG\0\1v1' > "$T/logo.bin"; class owned logo.bin; printf 'BIN\0\1v1' > "$T/icon.bin"; class shared icon.bin
release 1.16.0
# 1.17.0
sub main.py "main line 3" "main line 3 v2"; chmod +x "$T/run.sh"; class owned run.sh 755
sub config.txt "config line 10" "config line 10 v2"; sub settings.txt "settings line 5" "settings line 5 OLIVA"
sub routes.py "routes line 1" "routes line 1 v2"; sub crlf.txt "crlf line 8" "crlf line 8 v2"
sub own_edit.py "own_edit line 6" "own_edit line 6 v2"; sub own_apart.py "own_apart line 10" "own_apart line 10 v2"
sub notes.txt "notes line 4" "notes line 4 v2"; sub once.txt "once line 8" "once line 8 v2"
mv "$T/old_name.py" "$T/new_name.py"; sub new_name.py "old_name line 2" "old_name line 2 v2"; class - old_name.py; class owned new_name.py
mv "$T/keep_old.py" "$T/keep_new.py"; class - keep_old.py; class owned keep_new.py
printf 'renamed backend/t/old_name.py backend/t/new_name.py\nrenamed backend/t/keep_old.py backend/t/keep_new.py\n' >> "$UP/$K/kind.txt"
rm "${T:?}/legacy.py" "${T:?}/legacy2.py"; class - legacy.py; class - legacy2.py
echo "pkg==2" > "$T/reqs.lock"; printf 'PNG\0\1v2' > "$T/logo.bin"; printf 'BIN\0\1v2' > "$T/icon.bin"
file owned new.py new; file app newapp.py newapp
echo "# v2" >> "$UP/$K/files/compose/backend/dev.queue.yml"; echo "# v2" >> "$UP/$K/files/compose/backend/dev.yml"
echo "<?php // the default's" > "$UP/backend/src/OnlyDefault.php"; echo "# default v2" >> "$UP/backend/Dockerfile"
sed -i '1a # OLIVA v2' "$UP/$K/files/backend/server.py"
release 1.17.0
# 1.18.0: the second rename of a file, a `renamed` line left over from 1.17.0
mv "$T/new_name.py" "$T/final_name.py"; class - new_name.py; class owned final_name.py
sed -i '/^renamed backend\/t\/old_name.py/d' "$UP/$K/kind.txt"; echo 'renamed backend/t/new_name.py backend/t/final_name.py' >> "$UP/$K/kind.txt"
sed -i '/^renamed backend\/t\/keep_old.py/d' "$UP/$K/kind.txt"
sub main.py "main line 9" "main line 9 v3"; sub settings.txt "settings line 11" "settings line 11 v3"; sub config.txt "config line 6" "config line 6 v3"
release 1.18.0
git -C "${UP:?}" checkout -q -B stale t1.18.0; echo 'renamed backend/t/keep_old.py backend/t/keep_new.py' >> "$UP/$K/kind.txt"; git -C "$UP" commit -qam "a stale renamed line"; git -C "$UP" checkout -q release

# ── the app: born once, copied for each case ───────────────────────────────────
born() {   # born <name> <init flags…>
  local dir="$WORK/$1"; shift
  git clone -q --no-checkout "$UP" "$dir" && ( cd "${dir:?}" && git checkout -q -B release t1.16.0 && ./oliva init "$(basename "$dir")" --backend=testkind "$@" > "$dir.init" 2>&1 && git fetch -q oliva-upstream 'refs/tags/*:refs/tags/*' ) || return 1
  echo "$dir"
}
BORN="$(born born)" || stop "the app was not born: $(tail -5 "$WORK/born.init")"
d="$BORN"; t="$d/backend/t"
app_edit() { grep -q "^$2" "${t:?}/$1" || stop "no line '$2' in the app's $1"; sed -i "s/^$2\$/$2 APP/" "$t/$1"; }
commit() { git -C "${d:?}" add -A && git -C "$d" commit -qm "$1" || stop "commit: $1"; }
app_edit config.txt "config line 2"; app_edit settings.txt "settings line 5"; app_edit routes.py "routes line 7"
app_edit legacy2.py "legacy2 line 1"; app_edit old_name.py "old_name line 11"; app_edit own_edit.py "own_edit line 6"; app_edit own_apart.py "own_apart line 1"
app_edit gone_own.py "gone_own line 1"
sed -i 's/$/\r/' "$t/crlf.txt"; rm "${t:?}/notes.txt" "${t:?}/doc.txt"; printf 'BIN\0\1APP' > "$t/icon.bin"
echo "the app's" > "$d/backend/mine.py"; echo "# APP" >> "$d/backend/server.py"; commit "app work"
WORKED="$WORK/worked"; cp -a "$d" "$WORKED"
use() { d="$WORK/$1"; t="$d/backend/t"; cp -a "${2:-$WORKED}" "$d" || stop "copy $1"; git -C "$d" status >/dev/null; }   # use <name> [<from>]
sync() { ( cd "${d:?}" && scripts/oliva/sync.sh start "$@" ) > "$d.log" 2>&1; rc=$?; }
says() { grep -qF -- "$1" "$d.log"; }
bring() { git -C "${d:?}" fetch -q oliva-upstream "$1:refs/heads/up/$1" || stop "fetch $1"; }
st() { git -C "${d:?}" status --porcelain=v1 -- "backend/t/$1" | cut -c1-2; }
marker() { sed -n 's/^backend_from=//p' "${d:?}/.oliva-app"; }
has() { grep -qxF -- "$2" "$t/$1"; }
unmerged() { git -C "${d:?}" diff --name-only --diff-filter=U | sed 's#.*/##' | LC_ALL=C sort | paste -sd' '; }
resolve() {   # the developer answers each conflict
  sed -i '/^<<<<<<< /d; /^=======$/d; /^>>>>>>> /d' "$t/settings.txt" "$t/own_edit.py"
  sed -i 's/^settings line 5 OLIVA$/settings line 5 RESOLVED/; /^settings line 5 APP$/d' "$t/settings.txt"; sed -i '/^own_edit line 6 v2$/d' "$t/own_edit.py"
  git -C "${d:?}" rm -q backend/t/legacy2.py; git -C "$d" add -A && git -C "$d" commit -q --no-edit
}

echo "── 1.16.0 → 1.17.0, every class"
use one; PRE="$(git -C "$d" rev-parse HEAD)"; sync t1.17.0
check "the sync ran to its end (rc $rc), by the destination's engine" '(( rc == 0 )) && says "handed off from Oliva 1.16.0" && says "al terminar: scripts/oliva/sync.sh verify"'
check "the default backend's files did not land, its change neither" '[[ ! -e "$d/backend/src" ]] && ! grep -q "default v2" "$d/backend/Dockerfile" && cmp -s "$d/backend/Dockerfile" <(git -C "$d" show "t1.17.0:$K/files/backend/Dockerfile")'
check "owned, untouched by the app: updated" 'has main.py "main line 3 v2"'
check "mode 644 → 755, in the tree and in the index" '[[ -x "$t/run.sh" && "$(git -C "$d" ls-files -s backend/t/run.sh | cut -c1-6)" == 100755 ]]'
check "shared, edits apart: merged, both kept, no conflict" 'has config.txt "config line 2 APP" && has config.txt "config line 10 v2" && [[ "$(st config.txt)" == "M " ]]'
check "shared, same line: conflict with markers" '[[ "$(st settings.txt)" == UU ]] && grep -q "^<<<<<<< app" "$t/settings.txt"'
check "app class: not written" 'has routes.py "routes line 7 APP" && ! has routes.py "routes line 1 v2"'
check "renamed by the manifest: the app's edit and Oliva's change at the new path, for review" '[[ ! -e "$t/old_name.py" && "$(st new_name.py)" == AA || "$(st new_name.py)" == UU ]] && has new_name.py "old_name line 2 v2" && has new_name.py "old_name line 11 APP"'
check "renamed, untouched: moved" '[[ ! -e "$t/keep_old.py" && -f "$t/keep_new.py" ]] && [[ "$(st keep_new.py)" != U* ]]'
check "removed from the kind, untouched: removed" '[[ ! -e "$t/legacy.py" ]]'
check "removed from the kind, edited by the app: conflict, the app's copy in the tree" '[[ "$(st legacy2.py)" == UD ]] && has legacy2.py "legacy2 line 1 APP"'
check "owned, same line: conflict" '[[ "$(st own_edit.py)" == UU ]] && grep -q "^<<<<<<< app" "$t/own_edit.py"'
check "owned, edits apart: merged in the tree, left for review" '[[ "$(st own_apart.py)" == UU ]] && has own_apart.py "own_apart line 1 APP" && has own_apart.py "own_apart line 10 v2" && says "They merged without a clash"'
check "owned, edited by the app alone: left, and named" 'has gone_own.py "gone_own line 1 APP" && [[ -z "$(st gone_own.py)" ]] && grep -q "drift.*gone_own.py" "$d.log"'
check "shared the app deleted, changed in the kind: conflict" '[[ "$(st notes.txt)" == DU ]]'
check "shared the app deleted, unchanged: stays deleted" '[[ ! -e "$t/doc.txt" && -z "$(st doc.txt)" ]]'
check "the lockfile: left to sync.sh locks, said" 'grep -q "pkg==1" "$t/reqs.lock" && grep -q "lock .*reqs.lock.*sync.sh locks" "$d.log"'
check "owned binary: replaced" 'cmp -s "$t/logo.bin" <(printf "PNG\0\1v2")'
check "shared binary changed by both: conflict, the app's bytes in the tree" '[[ "$(st icon.bin)" == UU ]] && cmp -s "$t/icon.bin" <(printf "BIN\0\1APP")'
check "new files, owned and app" '[[ -f "$t/new.py" && -f "$t/newapp.py" ]] && says "newapp.py (yours from now on"'
check "a CRLF copy against an LF change: merged, every line still CRLF" '[[ "$(st crlf.txt)" == "M " ]] && grep -q "crlf line 8 v2" "$t/crlf.txt" && [[ "$(grep -c $'"'\r\$'"' "$t/crlf.txt")" == 12 ]]'
check "the app's own file in backend/: untouched" '[[ "$(cat "$d/backend/mine.py")" == "the app'"'"'s" ]]'
check "each conflict listed with what to do, none as Oliva's framework" '[[ "$(grep -c "\[BACKEND\]" "$d.log")" == 7 ]] && ! grep -qE "\[(OLIVA|MANUAL)\].*backend/" "$d.log"'
check "the marker: 1.17.0, staged with the merge" '[[ "$(marker)" == 1.17.0 ]] && git -C "$d" diff --cached --name-only | grep -qx .oliva-app'
check "git refuses the commit while a conflict remains" '! git -C "$d" commit -qm x 2>/dev/null'
use abort "$d"; git -C "$d" merge --abort; check "git merge --abort: exactly as before the sync" '[[ "$(git -C "$d" rev-parse HEAD)" == "$PRE" && -z "$(git -C "$d" status --porcelain)" && "$(marker)" == 1.16.0 ]]'
use advice "$WORK/one"; ( cd "${d:?}" && git checkout -q --theirs -- backend/t/icon.bin && git add backend/t/icon.bin && git rm -q backend/t/notes.txt && git add backend/t/legacy2.py )
check "the commands each conflict prints do what they say" 'cmp -s "$t/icon.bin" <(printf "BIN\0\1v2") && [[ ! -e "$t/notes.txt" && "$(st notes.txt)" == "" ]] && has legacy2.py "legacy2 line 1 APP" && [[ "$(unmerged)" != *icon* && "$(unmerged)" != *legacy2* && "$(unmerged)" != *notes* ]]'
d="$WORK/one" t="$WORK/one/backend/t"; resolve
check "resolved: one merge commit, two parents, the rule's work in it" '[[ "$(git -C "$d" rev-list --parents -n1 HEAD | wc -w)" == 3 && "$(git -C "$d" show HEAD:.oliva-app | sed -n "s/^backend_from=//p")" == 1.17.0 && -z "$(git -C "$d" status --porcelain)" ]]'
inapp() { ( cd "${d:?}" && bash -c 'set -euo pipefail; source scripts/lib/compose-files.sh; source scripts/lib/compose-layout.sh; "$@"' _ "$@" ) > "$WORK/out" 2>&1; }
check "the app is valid after it: states and compose layout" 'inapp oliva_states_check && inapp compose_layout_print && [[ ! -s "$WORK/out" ]] && grep -q "^# v2" "$d/compose/backend/dev.queue.yml"'
RESOLVED="$WORK/one"

echo "── the same sync redone: rerere"
use redo "$RESOLVED"; git -C "$d" checkout -q -B main "$PRE"; sync t1.17.0
check "each text resolution is back in the tree, still to be added" 'has settings.txt "settings line 5 RESOLVED" && ! grep -q "^<<<<<<<" "$t/own_edit.py" && [[ "$(st settings.txt)" == UU && "$(st own_edit.py)" == UU ]] && says "Resolved as you did before"'

echo "── 1.17.0 → 1.18.0, on top of the resolution"
use two "$RESOLVED"; sync t1.18.0
check "no question asked twice: only the owned files both changed" '(( rc == 0 )) && [[ -z "$(unmerged)" ]] && says "merge LIMPIO"'
check "shared: the resolution kept, the new change merged" 'has settings.txt "settings line 5 RESOLVED" && has settings.txt "settings line 11 v3" && has config.txt "config line 2 APP" && has config.txt "config line 6 v3"'
check "owned updated; renamed again with the app's edit; nothing resurrected" 'has main.py "main line 9 v3" && has final_name.py "old_name line 11 APP" && [[ ! -e "$t/new_name.py" && ! -e "$t/old_name.py" && ! -e "$t/legacy2.py" ]]'
check "committed, the marker 1.18.0" '[[ "$(marker)" == 1.18.0 && -z "$(git -C "$d" status --porcelain)" && "$(git -C "$d" rev-list --parents -n1 HEAD | wc -w)" == 3 ]]'
use stale "$RESOLVED"; app_edit keep_new.py "keep_old line 4"; commit "edit"; bring stale; sync up/stale
check "a renamed line left over from an older version: harmless" '(( rc == 0 )) && has keep_new.py "keep_old line 4 APP" && [[ -z "$(st keep_new.py)" ]]'

( cd "${UP:?}" && git checkout -q -B fold t1.18.0 && git rm -q "$K/files/backend/t/gone_own.py" && sed -i '/ backend\/t\/gone_own.py$/d' "$K/kind.txt" && echo 'renamed backend/t/gone_own.py backend/t/main.py' >> "$K/kind.txt" && git commit -qam fold && git checkout -q release ) || stop "fold"
use fold "$RESOLVED"; bring fold; sync up/fold
check "a file \"renamed\" onto one that was already there: that one updated as itself, the app's edit to the other a conflict" 'has main.py "main line 9 v3" && [[ -z "$(st main.py | tr -d "M ")" && "$(st gone_own.py)" == UD ]]'

echo "── 1.16.0 → 1.18.0, skipping 1.17.0"
use skip; sync t1.18.0
check "a file renamed twice: the app's edit at the last path" '(( rc == 0 )) && [[ ! -e "$t/old_name.py" && ! -e "$t/new_name.py" ]] && has final_name.py "old_name line 11 APP" && has final_name.py "old_name line 2 v2"'
check "a rename whose line 1.18.0 no longer carries" '[[ ! -e "$t/keep_old.py" && -f "$t/keep_new.py" ]]'
check "both versions' changes" 'has main.py "main line 3 v2" && has main.py "main line 9 v3" && [[ "$(marker)" == 1.18.0 ]]'

echo "── an app with nothing edited, and one with slots left out"
use clean "$BORN"; git -C "$d" reset -q --hard HEAD~1; sync t1.17.0
check "untouched: no conflict, the app equals the kind of 1.17.0 (the lock aside)" '(( rc == 0 )) && [[ -z "$(unmerged)" && -z "$(git -C "$d" status --porcelain)" && -z "$(diff -r -x reqs.lock -x mine.py -x routes.py "$d/$K/files/backend" "$d/backend")" ]]'
d="$(born lean --queue=absent --scheduler=absent)" || stop "lean"; t="$d/backend/t"; sync t1.17.0
check "the absent queue's dev file, changed in the kind: not brought, not said" '(( rc == 0 )) && [[ ! -e "$d/compose/backend/dev.queue.yml" ]] && ! says "dev.queue.yml" && inapp compose_layout_print && grep -q "^# v2" "$d/compose/backend/dev.yml"'

echo "── the record and the files (OS21)"
DONE="$WORK/done"; cp -a "$WORK/clean" "$DONE"
setfrom() { sed -i "s/^backend_from=.*/backend_from=$1/" "${d:?}/.oliva-app"; commit "record $1"; }
refused() {   # refused <name> <message> [<ref>]: rc 1, the message, nothing changed
  local before; before="$(git -C "${d:?}" rev-parse HEAD; git -C "$d" branch; git -C "$d" status --porcelain)"; sync "${3:-t1.18.0}"
  if (( rc )) && says "$2" && says "Nothing was changed" && [[ "$(git -C "$d" rev-parse HEAD; git -C "$d" branch; git -C "$d" status --porcelain)" == "$before" ]]; then ok "$1: refused, nothing changed"; else bad "$1: rc=$rc $(tail -4 "$d.log")"; fi
}
use newer "$BORN"; git -C "$d" reset -q --hard HEAD~1; setfrom 1.17.0; refused "the record newer than the files" "nothing that version changed is in this app"
( export OLIVA_KIND_REJECTED=1.16.0; refused "the way out, naming another version" "it is said of that version only"; exit "$FAILS" ); FAILS=$?
export OLIVA_KIND_REJECTED=1.17.0; sync t1.18.0; unset OLIVA_KIND_REJECTED
check "a version turned down whole, said for this sync: goes on, names the files, the app's stay as they were" '(( rc == 0 )) && says "Without what Oliva 1.17.0 changed" && has main.py "main line 9 v3" && ! has main.py "main line 3 v2" && [[ "$(marker)" == 1.18.0 ]]'
use partial "$BORN"; git -C "$d" reset -q --hard HEAD~1; sed -i 's/^once line 8$/once line 8 v2/' "$t/once.txt"; setfrom 1.17.0; sync t1.18.0
check "the record newer, one change ported by hand: goes on and names the rest" '(( rc == 0 )) && says "Without what Oliva 1.17.0 changed" && grep -qx "      backend/t/main.py" "$d.log" && ! grep -qx "      backend/t/once.txt" "$d.log" && ! grep -qE "^      backend/t/(routes.py|reqs.lock)" "$d.log"'
use older "$DONE"; setfrom 1.16.0; sync t1.18.0
check "the record older than the files: conflicts at most, nothing lost" '(( rc == 0 )) && has main.py "main line 3 v2" && has main.py "main line 9 v3" && has config.txt "config line 6 v3"'
use typo "$DONE"; setfrom 1.17.9; refused "a version that never was" "has no such version in its history"
use nokey "$DONE"; sed -i '/^backend_from=/d' "$d/.oliva-app"; commit "no record"; refused "no record" "without backend_from"
use early "$DONE"; setfrom 1.15.9; refused "a version with no such kind" "shipped no testkind backend"
use hand "$BORN"; git -C "$d" reset -q --hard HEAD~1; git -C "$d" merge -q --no-ff -m "by hand" t1.17.0 >/dev/null 2>&1 || { git -C "$d" checkout -q HEAD -- .oliva-app backend README.md 2>/dev/null; git -C "$d" rm -rq --cached backend/src >/dev/null 2>&1; rm -rf -- "${d:?}/backend/src"; commit "by hand"; }
sync t1.18.0; check "1.17.0 merged by hand, the rule never ran: 1.18.0 brings both" '(( rc == 0 )) && has main.py "main line 3 v2" && has main.py "main line 9 v3" && [[ "$(marker)" == 1.18.0 ]]'
use editkinds "$DONE"; for f in "$d/$K/files/backend/t/once.txt" "$t/once.txt"; do sed -i 's/^once line 2$/once line 2 APP/' "$f"; done
sed -i 's/^config line 6$/config line 6 APP/' "$t/config.txt" "$d/$K/files/backend/t/config.txt"; commit "the app edits kinds/ too"; sync t1.18.0
check "the app edited Oliva's copy of the kind: its edits survive, the clash is a conflict" 'has once.txt "once line 2 APP" && [[ "$(st config.txt)" == UU ]]'
use squash "$DONE"; git -C "$d" reset -q --hard "$(git -C "$d" commit-tree 'HEAD^{tree}' -p "$(git -C "$d" rev-parse HEAD^1)" -m squashed)"; sync t1.18.0
check "the previous sync squashed: nothing lost" 'has main.py "main line 9 v3" && has config.txt "config line 10 v2" && has config.txt "config line 6 v3" && [[ ! -e "$t/legacy.py" ]]'

echo "── what else can be in the way"
use untracked "$BORN"; git -C "$d" reset -q --hard HEAD~1; echo '/backend/t/new.py' >> "$d/.git/info/exclude"; echo secret > "$t/new.py"; refused "a file git does not track where the kind brings one" "brings backend/t/new.py" t1.17.0
check "   … and it is still there" '[[ "$(cat "$t/new.py")" == secret ]]'
use taken "$BORN"; git -C "$d" reset -q --hard HEAD~1; echo "the app's new.py" > "$t/new.py"; echo "the app's keep_new" > "$t/keep_new.py"; commit "own files"; sync t1.17.0
check "the app already has a file of its own where the kind brings one: conflict" '[[ "$(st new.py)" == AA && "$(st keep_new.py)" == AA ]] && grep -q "the app.s new.py" "$t/new.py" && [[ ! -e "$t/keep_old.py" ]]'
use link "$BORN"; git -C "$d" reset -q --hard HEAD~1; rm "${t:?}/main.py"; ln -s run.sh "$t/main.py"; commit "a link"; sync t1.17.0
check "a file the app replaced with a link: conflict, the link in the tree" '[[ -L "$t/main.py" && "$(st main.py)" == [UA][UA] ]]'
use mode "$BORN"; git -C "$d" reset -q --hard HEAD~1; chmod +x "$t/once.txt"; echo "x APP" >> "$t/run.sh"; commit "modes"; sync t1.17.0
check "a mode the app set on a shared file stays; one the kind changed reaches a file the app edited" '[[ -x "$t/once.txt" && -x "$t/run.sh" ]] && has once.txt "once line 8 v2" && has run.sh "x APP"'
use hook "$BORN"; git -C "$d" reset -q --hard HEAD~1; printf '#!/bin/sh\necho no; exit 1\n' > "$d/.git/hooks/pre-commit"; chmod +x "$d/.git/hooks/pre-commit"; sync t1.17.0
check "a hook of the app's refusing the commit: said, the merge staged" '(( rc )) && says "git refused the merge commit" && [[ -f "$d/.git/MERGE_HEAD" ]]'
use docker "$BORN"; git -C "$d" reset -q --hard HEAD~1; D="$d/backend/Dockerfile"; sed -i '1s/$/ APP/' "$D"; echo "# APP" >> "$D"; commit "the app's Dockerfile"; PRE="$(git -C "$d" rev-parse HEAD)"
( cd "${UP:?}" && git checkout -q -B dock t1.17.0 && echo "# v2" >> "$K/files/backend/Dockerfile" && echo 1.17.3 > OLIVA_VERSION && git commit -qam dock && git checkout -q release ) || stop "dock"; bring dock; sync up/dock
check "the default, the kind and the app all changed backend/Dockerfile: the kind's conflict, without the default's lines" '[[ "$(git -C "$d" status --porcelain backend/Dockerfile | cut -c1-2)" == UU ]] && grep -q "^<<<<<<< app" "$D" && grep -qx "# v2" "$D" && ! grep -q "default v2" "$D"'
sed -i '/^<<<<<<< /d; /^=======$/d; /^>>>>>>> /d; s/^# APP$/# BOTH/' "$D"; cp "$D" "$WORK/Dockerfile.resolved"; git -C "$d" add -A; git -C "$d" commit -q --no-edit
git -C "$d" checkout -q -B main "$PRE"; sync up/dock
check "   … and redone: that resolution is the one brought back" 'cmp -s "$D" "$WORK/Dockerfile.resolved" && [[ "$(git -C "$d" status --porcelain backend/Dockerfile | cut -c1-2)" == UU ]]'
( cd "${UP:?}" && git checkout -q -B broken t1.17.0 && echo "owned compose/frontend/dev.yml" >> "$K/kind.txt" && echo 1.17.1 > OLIVA_VERSION && git commit -qam broken && git checkout -q -B dropped t1.17.0 && git rm -rq "$K" && echo 1.17.2 > OLIVA_VERSION && git commit -qam dropped && git checkout -q release ) || stop "variants"
use broken "$DONE"; bring broken; refused "a kind writing outside its slot" "is outside the backend slot" up/broken
before="$(git -C "$d" rev-parse HEAD)"; bring dropped; sync up/dropped
check "a version without the kind: refused, nothing merged" '(( rc )) && grep -q testkind "$d.log" && [[ "$(git -C "$d" rev-parse HEAD)" == "$before" && -z "$(git -C "$d" status --porcelain)" ]]'
check "nothing left behind" '[[ -z "$(find "$WORK" -maxdepth 3 -name oliva-kind-sync -path "*/.git/*" | grep -vE "/(newer|typo|early|untracked|broken|partial)/")" && -z "$(ls -A "$TMPDIR" | grep oliva-sync)" ]]'
if (( LIVE )); then
  echo "── live: the app after 1.16.0 → 1.17.0 → 1.18.0"
  use kind-sync-app "$WORK/two"
  cleanup_live() {   # only this app's project and the images it built
    ( cd "${d:?}" && docker compose --profile '*' down -v ) >/dev/null 2>&1
    docker images --format '{{.Repository}}:{{.Tag}}' | grep '^kind-sync-app-' | xargs -r docker rmi >/dev/null 2>&1
  }
  trap 'r=$?; cleanup_live; oliva_test_src_check "$r"' EXIT
  sed -i -E '/^(GATEWAY_PORT|DB_PORT)=/d' "$d/.env"; printf 'GATEWAY_PORT=18121\nDB_PORT=25521\n' >> "$d/.env"
  ( cd "${d:?}" && ./oliva conformance ) > "$WORK/conformance.log" 2>&1
  ( cd "${d:?}" && ./oliva verify ) > "$WORK/verify.log" 2>&1; rc=$?
  check "verify green (rc $rc), conformance and the compose layout included" '(( rc == 0 )) && grep -qE "^   PASS  conformance" "$WORK/verify.log" && grep -qE "^   PASS  compose-layout" "$WORK/verify.log"'
  (( rc == 0 )) || sed -n '/── verify:/,$p' "$WORK/verify.log"
  served="$(cd "${d:?}" && docker compose exec -T backend cat /srv/server.py)"
  check "the running backend has the app's edit and Oliva's change" 'grep -qx "# APP" <<< "$served" && grep -qx "# OLIVA v2" <<< "$served"'
fi
echo; (( FAILS == 0 )) && { echo "kind-sync: every assertion held"; exit 0; }; echo "kind-sync: $FAILS failed (logs in $WORK)"; exit 1
