#!/usr/bin/env bash
#
# OM10 probe (scaffolding runbook, step 0): the kind rule (kindrule.py, a prototype) over two syncs of a test
# kind, v1 -> v2 -> v3, on an app that edited, deleted and re-encoded its copy. Every class, a rename and a
# delete by manifest, a mode change, CRLF, binaries, a shared file the app deleted, conflicts seeded in the
# index and **replayed by rerere** when the same sync is redone. No containers.
#
#   tests/scaffolding/om10/run.sh [workdir]
set -uo pipefail
H="$(cd "$(dirname "$0")" && pwd)"; W="${1:-$(mktemp -d)}"; mkdir -p "$W"; W="$(cd "$W" && pwd -P)"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_NOSYSTEM=1 HOME="$W"
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS+1)); }
K="$W/kind"; A="$W/app"; rm -rf "$K" "$A"; mkdir -p "$K"/{v1,v2,v3}
lines() { for i in $(seq 1 12); do echo "$1 line $i"; done; }
# ── v1
cd "$K/v1"
lines main > main.py; lines run > run.sh; lines cfg > config.yaml; lines set > settings.py; lines rt > routes.py
lines old > old_name.py; lines leg > legacy.py; lines leg2 > legacy2.py; lines crlf > crlf.txt; lines own > owned_edited.py
lines note > notes.md; lines doc > doc.md; echo "pkg==1" > requirements.lock
printf 'PNG\0\1\2v1' > logo.png; printf 'BIN\0\1\2v1' > icon.bin
cat > kind.txt <<'K'
owned main.py
owned run.sh
shared config.yaml
shared settings.py
app routes.py
owned old_name.py
owned legacy.py
owned legacy2.py
shared crlf.txt
owned owned_edited.py
shared notes.md
shared doc.md
lock requirements.lock
owned logo.png
shared icon.bin
K
# ── v2: what Oliva changes
cp -a "$K/v1/." "$K/v2/"; cd "$K/v2"
sed -i 's/main line 3/main line 3 v2/' main.py
sed -i 's/cfg line 10/cfg line 10 v2/' config.yaml
sed -i 's/set line 5/set line 5 OLIVA/' settings.py
sed -i 's/rt line 1/rt line 1 v2/' routes.py
sed 's/old line 2/old line 2 v2/' old_name.py > new_name.py; rm old_name.py
rm legacy.py legacy2.py
sed -i 's/crlf line 8/crlf line 8 v2/' crlf.txt
sed -i 's/own line 6/own line 6 v2/' owned_edited.py
sed -i 's/note line 4/note line 4 v2/' notes.md
echo "pkg==2" > requirements.lock
printf 'PNG\0\1\2v2' > logo.png; printf 'BIN\0\1\2v2' > icon.bin
lines new > new.py; lines newapp > newapp.py
cat > kind.txt <<'K'
owned main.py
owned run.sh 755
shared config.yaml
shared settings.py
app routes.py
owned new_name.py
renamed old_name.py new_name.py
shared crlf.txt
owned owned_edited.py
shared notes.md
shared doc.md
lock requirements.lock
owned logo.png
shared icon.bin
owned new.py
app newapp.py
K
# ── v3: a second change, away from the app's edits
cp -a "$K/v2/." "$K/v3/"; cd "$K/v3"; sed -i 's/set line 11/set line 11 v3/' settings.py; sed -i 's/main line 9/main line 9 v3/' main.py
# ── the app, born from v1, then edited by its developer
mkdir -p "$A/backend" && cd "$A" && git init -q && git config rerere.enabled true && git config core.autocrlf false
cp -a "$K/v1/." backend/; rm backend/kind.txt; git add -A; git commit -qm born
sed -i 's/cfg line 2/cfg line 2 APP/' backend/config.yaml
sed -i 's/set line 5/set line 5 APP/' backend/settings.py
sed -i 's/rt line 7/rt line 7 APP/' backend/routes.py
sed -i 's/leg2 line 1/leg2 line 1 APP/' backend/legacy2.py
sed -i 's/old line 11/old line 11 APP/' backend/old_name.py
sed -i 's/$/\r/' backend/crlf.txt
sed -i 's/own line 6/own line 6 APP/' backend/owned_edited.py
git rm -q backend/notes.md backend/doc.md
printf 'BIN\0\1\2APP' > backend/icon.bin
git add -A; git commit -qm "app work"; APPWORK=$(git rev-parse HEAD)
echo "── sync 1 (v1 -> v2)"
python3 "$H/kindrule.py" "$K/v1" "$K/v2" backend | sed 's/^/      /'
st() { git status --porcelain=v1 -- "$1" | cut -c1-2; }
[[ "$(cat backend/main.py)" == "$(cat "$K/v2/main.py")" ]] && ok "owned, untouched by the app: updated" || bad "owned update"
[[ -x backend/run.sh && "$(git ls-files -s backend/run.sh | cut -c1-6)" == 100755 ]] && ok "mode change 644 -> 755 applied, in the index (OM5)" || bad "mode not applied"
grep -q 'cfg line 2 APP' backend/config.yaml && grep -q 'cfg line 10 v2' backend/config.yaml && [[ "$(st backend/config.yaml)" == "M " ]] && ok "shared, edits apart: merged, both kept" || bad "shared merge"
[[ "$(st backend/settings.py)" == UU ]] && grep -q '^<<<<<<< app' backend/settings.py && ok "shared, same line: conflict seeded (UU, markers)" || bad "shared conflict: $(st backend/settings.py)"
grep -q 'rt line 7 APP' backend/routes.py && ! grep -q 'rt line 1 v2' backend/routes.py && ok "app class: untouched although the kind changed it" || bad "app class touched"
[[ ! -e backend/old_name.py ]] && grep -q 'old line 2 v2' backend/new_name.py && grep -q 'old line 11 APP' backend/new_name.py && [[ "$(st backend/new_name.py)" == UU ]] && ok "rename by manifest: moved, the kind's change and the app's edit merged into the new path (owned edited: seeded for review)" || bad "rename: $(st backend/new_name.py)"
[[ ! -e backend/legacy.py && "$(st backend/legacy.py)" == "D " ]] && ok "delete by manifest, untouched: deleted" || bad "delete"
[[ "$(st backend/legacy2.py)" == UD ]] && ok "deleted in the kind, edited by the app: conflict (UD)" || bad "legacy2: $(st backend/legacy2.py)"
[[ "$(st backend/owned_edited.py)" == UU ]] && ok "owned, edited by the app on the same line: conflict" || bad "owned edited: $(st backend/owned_edited.py)"
[[ "$(st backend/notes.md)" == DU ]] && ok "shared the app deleted, changed in the kind: conflict (DU)" || bad "notes: $(st backend/notes.md)"
[[ ! -e backend/doc.md && -z "$(st backend/doc.md)" ]] && ok "shared the app deleted, unchanged: stays deleted, silent" || bad "doc"
grep -q 'pkg==1' backend/requirements.lock && ok "lock: left to sync.sh locks" || bad "lock"
cmp -s backend/logo.png "$K/v2/logo.png" && ok "owned binary: replaced" || bad "binary owned"
[[ "$(st backend/icon.bin)" == UU ]] && cmp -s backend/icon.bin <(printf 'BIN\0\1\2APP') && ok "shared binary edited by both: conflict, the app's bytes in the tree" || bad "binary shared: $(st backend/icon.bin)"
[[ -f backend/new.py && -f backend/newapp.py ]] && ok "new owned and new app files: materialized" || bad "new files"
[[ "$(st backend/crlf.txt)" == "M " ]] && grep -q 'crlf line 8 v2' backend/crlf.txt && [[ "$(grep -c $'\r$' backend/crlf.txt)" == 12 ]] && ok "CRLF copy + an LF change in the kind: merged, every line still CRLF" || bad "crlf: $(st backend/crlf.txt)"
git commit -qm x 2>/dev/null && bad "commit allowed with conflicts" || ok "git refuses the commit while conflicts remain"
git rerere >/dev/null 2>&1; [[ -n "$(git rerere status)" ]] && ok "rerere recorded the preimages ($(git rerere status | wc -l) files)" || bad "rerere recorded nothing"
# the developer resolves
sed -i '/^<<<<<<< app$/d; /^||||||| base$/,/^=======$/d; /^>>>>>>> oliva$/d' backend/settings.py backend/owned_edited.py
sed -i 's/set line 5 OLIVA/set line 5 RESOLVED/; /set line 5 APP/d' backend/settings.py
sed -i '/own line 6 v2/d' backend/owned_edited.py
grep -q '^<<<<<<<' backend/new_name.py && bad "new_name.py has markers (clean merge expected)"
git add backend/settings.py backend/owned_edited.py backend/new_name.py; git rm -q backend/legacy2.py; git add backend/notes.md backend/icon.bin
git commit -qm "sync 1" && ok "resolved and committed" || bad "commit after resolving"
RESOLVED=$(git show HEAD:backend/settings.py | md5sum)
echo "── the same sync redone (rerere replays)"
git checkout -q -b redo "$APPWORK"
python3 "$H/kindrule.py" "$K/v1" "$K/v2" backend >/dev/null; git rerere >/dev/null 2>&1
[[ "$(md5sum < backend/settings.py)" == "$RESOLVED" ]] && ok "rerere replayed the resolution of settings.py" || bad "settings.py not replayed"
grep -q '^<<<<<<<' backend/owned_edited.py && bad "owned_edited.py not replayed" || ok "… and of owned_edited.py"
[[ "$(st backend/settings.py)" == UU ]] && ok "still UU until git add: the replay is shown, not committed for you" || bad "replay staged itself: $(st backend/settings.py)"
git checkout -q -f master 2>/dev/null || git checkout -q -f main
echo "── sync 2 (v2 -> v3), on top of the resolution"
python3 "$H/kindrule.py" "$K/v2" "$K/v3" backend | sed 's/^/      /'
grep -q 'set line 5 RESOLVED' backend/settings.py && grep -q 'set line 11 v3' backend/settings.py && [[ "$(st backend/settings.py)" == "M " ]] && ok "shared: the app's resolution kept, the new change merged, no conflict again" || bad "sync 2 settings: $(st backend/settings.py)"
grep -q 'main line 9 v3' backend/main.py && ok "owned: updated again" || bad "sync 2 owned"
grep -q 'own line 6 APP' backend/owned_edited.py && [[ -z "$(st backend/owned_edited.py)" ]] && ok "owned the app edited, unchanged in the kind: left alone (drift, for C4)" || bad "owned_edited sync 2: $(st backend/owned_edited.py)"
[[ ! -e backend/legacy2.py && ! -e backend/old_name.py ]] && ok "deleted and renamed files stay gone (no resurrection)" || bad "resurrection"
grep -q 'old line 11 APP' backend/new_name.py && [[ -z "$(st backend/new_name.py)" ]] && ok "v2's 'renamed' line still in v3's manifest: harmless (one hop only)" || bad "stale renamed line: $(st backend/new_name.py)"
echo "── 💥 mutations of the prototype"
mut() { git -C "$A" checkout -q -f -B mut "$APPWORK"; sed "$1" "$H/kindrule.py" > "$W/mut.py"; ( cd "$A" && python3 "$W/mut.py" "$K/v1" "$K/v2" backend >/dev/null 2>&1 ); }
mut 's/^    os.chmod(path, 0o755.*$/    pass/'; [[ "$(git -C "$A" ls-files -s backend/run.sh | cut -c1-6)" == 100755 ]] && bad "💥 no chmod still 755" || ok "💥 without the explicit mode the 755 is lost (OM5 holds)"
mut 's/^        seed(app, base, ours, None, mode); print/        print/'; [[ -z "$(git -C "$A" status --porcelain=v1 -- backend/legacy2.py)" ]] && ok "💥 without seeding, an app edit to a deleted file passes silently" || bad "💥 seed mutation not visible"
mut 's/^    prev = renames.get(rel, rel) .*$/    prev = rel/'; ! grep -q 'old line 11 APP' "$A/backend/new_name.py" && [[ "$(git -C "$A" status --porcelain=v1 -- backend/old_name.py | cut -c1-2)" == UD ]] && ok "💥 without the manifest's rename the app's edit stays behind in a UD conflict on the old path" || bad "💥 rename mutation not visible"
mut 's/if crlf else ours/if False else ours/; s/^    if crlf: merged = .*$/    pass/'; [[ "$(git -C "$A" status --porcelain=v1 -- backend/crlf.txt | cut -c1-2)" == UU ]] && ok "💥 without the EOL handling the CRLF copy is one whole-file conflict" || bad "💥 crlf mutation not visible"
git -C "$A" checkout -q -f main 2>/dev/null || git -C "$A" checkout -q -f master; git -C "$A" reset -q --hard; git -C "$A" checkout -q -B stale HEAD
sed 's/^    if prev not in ofiles or rel in ofiles:.*$/    if False:/' "$H/kindrule.py" > "$W/mut.py"; ( cd "$A" && git reset -q --hard "$(git rev-parse HEAD)" && python3 "$W/mut.py" "$K/v2" "$K/v3" backend >/dev/null 2>&1 ); \
  grep -q 'old line 11 APP' "$A/backend/new_name.py" && bad "💥 stale renamed line not visible" || ok "💥 without the one-hop rule a stale 'renamed' line overwrites the app's file with the kind's"
echo; (( FAILS == 0 )) && { echo "om10: every assertion held"; rm -rf "$W"; exit 0; }; echo "om10: $FAILS failed; kept in $W"; exit 1
