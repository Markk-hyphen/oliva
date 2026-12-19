#!/usr/bin/env bash
#
# The kind's manifest reader (scripts/lib/kind.sh, official kinds C1): a valid kind is read whole; each way a
# kind can be wrong, alone, is refused at load with its own reason, and nothing on stdout. Plus the lint of what
# only this repository can get wrong, run on every kind Oliva ships. No docker, a few seconds.
#
#   tests/kind-manifest.sh
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/testkind.sh"
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS+1)); }
mkdir -p "$W/app/scripts"; cd "$W/app" || exit 1
cp -r "$SRC/scripts/lib" "$SRC/scripts/oliva" scripts/
K=scripts/oliva/kinds/backend/testkind; rm -rf scripts/oliva/kinds; testkind_write "$W/good" || exit 1
fresh() { rm -rf "$K"; mkdir -p "$(dirname "$K")"; cp -a "$W/good" "$K"; }
# As the deploys run it: set -euo pipefail.
run() { bash -c 'set -euo pipefail; source scripts/lib/kind.sh; "$@"' _ "$@" > "$W/out" 2> "$W/err"; }
says() { grep -qF -- "$1" "$W/err"; }
# refused <name> <message>: the kind as it stands is refused, for that reason ONLY, and nothing is printed as read.
refused() {
  local rc=0; run oliva_kind_read backend testkind || rc=$?
  if (( rc == 1 )) && says "$2" && [[ ! -s "$W/out" && "$(grep -c . "$W/err")" == "${3:-1}" ]]; then ok "$1: refused"
  else bad "$1: rc=$rc, $(wc -l < "$W/out") rows, $(cat "$W/err")"; fi
  fresh
}

echo "── a valid kind"
fresh
run oliva_kind_read backend testkind && [[ ! -s "$W/err" ]] && ok "read, silent" || bad "valid kind: $(cat "$W/err")"
[[ "$(grep -c '^cap' "$W/out")/$(grep -c '^file' "$W/out")" == 4/11 ]] && grep -qxP 'file\towned\tbackend/oliva-migrate\t755' "$W/out" && grep -qxP 'file\tshared\tbackend/server.py\t644' "$W/out" \
  && ok "its capabilities, every file with class and mode" || bad "rows: $(cat "$W/out")"
sed -i 's/$/\r/' $K/kind.txt; cp "$W/out" "$W/lf"; run oliva_kind_read backend testkind && cmp -s "$W/lf" "$W/out" && ok "CRLF: the same rows" || bad "CRLF: $(cat "$W/err")"; fresh
echo "renamed backend/old.py backend/server.py" >> $K/kind.txt; run oliva_kind_read backend testkind && grep -qxP 'renamed\tbackend/old.py\tbackend/server.py' "$W/out" && ok "a rename" || bad "rename: $(cat "$W/err")"; fresh
echo '{}' > $K/files/backend/x.lock; echo "lock backend/x.lock" >> $K/kind.txt; echo "hook locks" >> $K/kind.txt; mkdir $K/hooks; echo '#!/bin/sh' > $K/hooks/locks
run oliva_kind_read backend testkind && grep -qxP 'hook\tlocks' "$W/out" && ok "a lock with its hook" || bad "lock: $(cat "$W/err")"; fresh
printf 'JWT_SECRET backend secret gen:hex32\nAPP_SECRET backend secret gen:hex32\n' > $K/env.manifest
run oliva_kind_read backend testkind && [[ ! -s "$W/err" ]] && ok "its variables (a name of the default backend's included: not read under a kind)" || bad "env: $(cat "$W/err")"; fresh
mkdir -p "$W/old"; cp -a "$W/good/." "$W/old/"; sed -i '/supports-queue/d;/dev.queue/d' "$W/old/kind.txt"; rm "$W/old/files/compose/backend/dev.queue.yml"
run oliva_kind_read backend testkind "$W/old" && ! grep -q supports-queue "$W/out" && ok "another version, from its directory" || bad "dir: $(cat "$W/err")"

echo "── 💥 the lines"
t() { printf '%s\n' "$1" >> $K/kind.txt; }
t "suports-queue";                          refused "a misspelt capability" '"suports-queue" is not a line Oliva knows'
t "owend backend/server.py";                refused "a misspelt class" '"owend backend/server.py" is not a line Oliva knows'
t "supports-queue";                         refused "a capability twice" '"supports-queue" appears twice'
t "shared backend/Dockerfile";              refused "a path twice" '"backend/Dockerfile" appears twice'
t "owned backend/a b";                      refused "a path with a space" 'and 755 after it only if'
t "owned backend/a 777";                    refused "another mode" 'and 755 after it only if'
t "hook seed";                              refused "an unknown hook" 'a hook is one of'
printf 'hook locks\nhook locks\n' >> $K/kind.txt; mkdir $K/hooks; echo x > $K/hooks/locks; refused "a hook twice" 'the hook "locks" appears twice'
t "renamed backend/a";                      refused "half a rename" 'write renamed <old> <new>'
t "renamed backend/Dockerfile backend/server.py"; refused "renamed from a path still there" 'that path is still one of the files of the kind'
t "renamed backend/a backend/b";            refused "renamed to a path it does not have" 'the new path is not one of the files of the kind'
printf 'renamed backend/a backend/server.py\nrenamed backend/b backend/server.py\n' >> $K/kind.txt; refused "two files renamed to one" 'a path is renamed once'

echo "── 💥 the paths: nothing outside the slot"
for p in compose/frontend/dev.yml compose/backend/prod.yml compose/backend/dev.frontend.yml frontend/x scripts/lib/x .env .env.backend.local .oliva-app backendx/y; do
  t "owned $p"; refused "owned $p" "\"$p\" is outside the backend slot"; done
for p in /etc/passwd backend/../.env ../x backend//x backend/. ./backend/x 'backend/$(x)' 'backend/*'; do
  t "owned $p"; refused "owned $p" "\"$p\" is not a plain path"; done
t "renamed frontend/x backend/server.py"; refused "renamed from outside the slot" '"frontend/x" is outside the backend slot'

echo "── 💥 the files"
rm $K/files/backend/probe.py;                                       refused "a listed file missing" 'lists backend/probe.py, but'
echo x > $K/files/backend/extra.py;                                 refused "a file nobody listed" 'does not list files/backend/extra.py'
rm $K/files/backend/probe.py; ln -s /etc/passwd $K/files/backend/probe.py; refused "a symlink for a file" 'is not a readable regular file'
ln -s /etc $K/files/backend/etc;                                    refused "an unlisted symlink" 'does not list files/backend/etc'
echo '{}' > $K/files/backend/x.lock; t "lock backend/x.lock";       refused "a lock with no hook" 'declares no `hook locks`'
t "hook locks";                                                     refused "a hook that is not there" 'hooks/locks is not a readable regular file'
rm -rf $K/files; run oliva_kind_read backend testkind; says "files/ cannot be read" && [[ ! -s "$W/out" ]] && ok "no files/: refused, said once as such" || bad "no files/: $(cat "$W/err")"; fresh
rm $K/kind.txt;                                                     refused "no kind.txt" 'is missing or unreadable'
: > $K/kind.txt; rm -rf $K/files; run oliva_kind_read backend testkind; says "lists no file" && [[ ! -s "$W/out" ]] && ok "an empty kind: refused" || bad "empty: $(cat "$W/err")"; fresh

echo "── 💥 a backend kind is complete"
for f in backend/Dockerfile backend/CONTRACT.md .env.backend compose/backend/dev.yml; do
  rm "$K/files/$f"; sed -i "\\# $f\$#d" $K/kind.txt; refused "no $f" "ships no $f: every backend kind does"; done
rm $K/files/compose/backend/dev.queue.yml; sed -i '/dev.queue.yml/d' $K/kind.txt;         refused "queues with no dev.queue.yml" 'supports-queue, but ships no compose/backend/dev.queue.yml'
rm $K/files/compose/backend/dev.scheduler.yml; sed -i '/dev.scheduler.yml/d' $K/kind.txt; refused "cron with no dev.scheduler.yml" 'supports-scheduler, but ships no'
sed -i '/^supports-queue/d' $K/kind.txt;                            refused "dev.queue.yml with no queues" 'does not say supports-queue: no app would ever load it'
sed -i 's#^owned compose/backend/dev.yml#shared compose/backend/dev.yml#' $K/kind.txt; refused "a compose file the app could edit" 'must be owned'
sed -i 's#^shared backend/CONTRACT.md#owned backend/CONTRACT.md#' $K/kind.txt; refused "a card the app could not edit" 'must be shared'
D=$K/files/compose/backend/dev.yml
printf '  frontend:\n    image: x\n' >> $D;                         refused "another slot's service" 'defines "frontend", which does not run the backend'
printf 'volumes:\n  x:\n' >> $D;                                    refused "a top-level volumes" 'has a top-level `volumes:`'
printf '  "frontend": {image: x}\n' >> $D;                          refused "a service written another way" 'is not written as'
echo 'services: {backend: {image: x}}' > $D;                        refused "services on one line" 'has a top-level `services:`' 2
sed -i '0,/^Status: done/s//Status: pending/' $K/files/backend/CONTRACT.md; refused "a mandatory clause pending" 'leaves mandatory clauses pending: Image'
sed -i 's/^Uses queues: no/Uses queues: maybe/' $K/files/backend/CONTRACT.md; refused "a card nobody can read" 'cannot be read (above)' 2
sed -i '/^supports-realtime/d' $K/kind.txt; sed -i 's/^Publishes realtime: no/Publishes realtime: yes/' $K/files/backend/CONTRACT.md; refused "a card that says more than the kind can" "says 'Publishes realtime: yes', and it does not say supports-realtime"
sed -i 's/^supports-realtime/publishes-through-database/' $K/kind.txt; refused "publishing with no realtime" 'publishes-through-database needs supports-realtime'

echo "── 💥 its variables"
e() { printf '%s\n' "$1" > $K/env.manifest; }
e "A frontend plain -";                     refused "another slot's" 'A is of the slot "frontend"'
e "POSTGRES_PASSWORD backend secret gen:hex32"; refused "a name Oliva reads elsewhere" 'POSTGRES_PASSWORD is already one of Oliva'
e "A backend secret gen:hex4";              refused "a weak generator" 'unknown or weak generator'
e "JWT_PASSPHRASE backend secret gen:hex32"; refused "JWT_PASSPHRASE" "a name of its own"
e "APP_SECRET backend share -";             refused "a share row" 'only an app shares'
e $'A backend plain -\nA backend plain -';  refused "a variable twice" 'declares a variable twice: A'

echo "── 💥 the names and the data"
for k in default custom absent ../x Foo ""; do run oliva_kind_read backend "$k"; [[ $? == 1 && "$(grep -c . "$W/err")" == 1 ]] && says "cannot name a kind" && ok "a kind named \"$k\": refused" || bad "name $k: $(cat "$W/err")"; done
run oliva_kind_read queue testkind "$W/good"; [[ $? == 1 && "$(grep -c . "$W/err")" == 1 ]] && says "gives the queue slot no path" && ok "a slot that holds no kind: refused" || bad "queue: $(cat "$W/err")"
mv scripts/oliva/slot-paths.txt "$W/sp"; refused "slot-paths.txt missing" 'cannot tell which paths a backend kind may write'; mv "$W/sp" scripts/oliva/slot-paths.txt
mv scripts/oliva/slot-services.txt "$W/ss"; run oliva_kind_read backend testkind; says "names no service of the backend slot" && ok "slot-services.txt missing: refused" || bad "services: $(cat "$W/err")"; mv "$W/ss" scripts/oliva/slot-services.txt
mv scripts/oliva/env.manifest "$W/em"; e "A backend plain -"; refused "Oliva's env.manifest missing" 'its variables cannot be checked' 2; mv "$W/em" scripts/oliva/env.manifest
cp scripts/oliva/slot-paths.txt "$W/sp"; echo "backend compose/backend/dev.cache.yml" >> scripts/oliva/slot-paths.txt
printf 'services:\n  worker:\n    image: x\n' > $K/files/compose/backend/dev.cache.yml; t "owned compose/backend/dev.cache.yml"; refused "a dev file for a slot that does not exist" '"cache" is not a slot'; cp "$W/sp" scripts/oliva/slot-paths.txt

echo "── the states check asks the manifest"
chk() { bash -c 'set -euo pipefail; source scripts/lib/slot-state.sh; oliva_states_check' > "$W/out" 2> "$W/err"; }
printf 'name=app\nbackend=testkind\nbackend_from=1.15.0\ncompose_layout=1.15.0\n' > .oliva-app
chk && [[ ! -s "$W/err" ]] && ok "a valid kind: valid, silent" || bad "states: $(cat "$W/err")"
t "suports-queue"; ! chk && says "is not a line Oliva knows" && says "the testkind kind is not valid" && ok "a broken kind: refused, with the reason and the fix" || bad "states broken: $(cat "$W/err")"; fresh
t "suports-queue"; printf 'name=app\ncompose_layout=1.15.0\n' > .oliva-app; chk && [[ ! -s "$W/err" ]] && ok "… and an app that does not use it is not asked" || bad "unused kind: $(cat "$W/err")"; fresh

echo "── the lint (Oliva's repository)"
git init -q . && cp "$SRC/.gitignore" .
lint() { run oliva_kind_lint backend testkind "$K" "$@"; }
lint && [[ ! -s "$W/err" ]] && ok "a valid kind: clean" || bad "lint: $(cat "$W/err")"
chmod 644 $K/files/backend/oliva-seed; ! lint && says "oliva-seed is 755, files/backend/oliva-seed is 644" && ok "a mode that differs: seen" || bad "mode: $(cat "$W/err")"; fresh
echo '{}' > $K/files/backend/x.lock; printf 'lock backend/x.lock\nhook locks\n' >> $K/kind.txt; mkdir $K/hooks; echo x > $K/hooks/locks; ! lint && says "hooks/locks is not executable" && ok "a hook that cannot run: seen" || bad "hook: $(cat "$W/err")"; fresh
echo A=1 > $K/files/backend/.env; t "owned backend/.env"; ! lint && says "files/backend/.env is ignored by git" && ok "a file git ignores: seen" || bad "ignored: $(cat "$W/err")"; fresh
mkdir -p $K/files/backend/config; echo x > $K/files/backend/config/reference.php; t "owned backend/config/reference.php"; ! lint && says "no app would commit it" && ok "a file the app would not commit: seen" || bad "app-ignored: $(cat "$W/err")"; fresh
t "renamed backend/gone.py backend/server.py"; ! lint "$W/good" && says "stale \`renamed backend/gone.py" && ok "a stale rename: seen" || bad "stale: $(cat "$W/err")"; fresh
cp -a "$W/good" "$W/prev"; mv "$W/prev/files/backend/server.py" "$W/prev/files/backend/main.py"; sed -i 's#backend/server.py#backend/main.py#' "$W/prev/kind.txt"
t "renamed backend/main.py backend/server.py"; lint "$W/prev" && ok "a rename of this version: clean" || bad "rename lint: $(cat "$W/err")"; fresh

echo "── every kind Oliva ships"
n=0; cd "$SRC" || exit 1
for d in scripts/oliva/kinds/*/*/; do
  [[ -d "$d" ]] || continue
  n=$((n+1)); d="${d%/}"; s="$(basename "$(dirname "$d")")"; k="$(basename "$d")"
  # Against the last released version, when it had this kind.
  prev=(); if git cat-file -e "v$(cat OLIVA_VERSION):$d/kind.txt" 2>/dev/null; then mkdir -p "$W/rel"; git archive "v$(cat OLIVA_VERSION)" "$d" | tar -x -C "$W/rel"; prev=("$W/rel/$d"); fi
  run oliva_kind_lint "$s" "$k" "$d" "${prev[@]}" && ok "$s/$k" || bad "$s/$k: $(cat "$W/err")"
done
echo "   ($n shipped)"
echo; (( FAILS == 0 )) && { echo "kind-manifest: every assertion held"; exit 0; }; echo "kind-manifest: $FAILS failed"; exit 1
