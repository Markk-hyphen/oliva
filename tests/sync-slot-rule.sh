#!/usr/bin/env bash
#
# The slot rule of sync.sh (docs/roadmap/epics/E-backend-slot.md, phase C, QC4), by the real
# path: throwaway apps born with `./oliva init` from Oliva's release tags, then this checkout's
# sync machinery copied in (as if the app were already on the version that has it), then the
# app's own `scripts/oliva/sync.sh start <ref>`. Never touches a real app.
#
#   tests/sync-slot-rule.sh [workdir]      (default: a new mktemp -d; kept on failure)
#
# Needs the tags v1.10.0, v1.12.0, v1.12.1 in this repository, docker (sync.sh locks runs yarn).
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${1:-$(mktemp -d)}"
mkdir -p "$WORK"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# The sync machinery of this checkout, copied into an app.
MACHINERY=(scripts/oliva/sync.sh scripts/oliva/lib.sh scripts/oliva/slot-paths.txt scripts/oliva/slot-services.txt
           scripts/lib/upgrade-guards.sh scripts/lib/backend-slot.sh scripts/lib/cron-guard.sh)

# born <name> <tag> <custom|default> <new|old>: an app born from release at <tag>; with `new`, this
# checkout's sync machinery; with `custom`, its backend replaced. Prints the app's directory.
born() {
  local name="$1" tag="$2" kind="$3" mach="$4" dir="$WORK/$1" f
  git clone -q --no-checkout "$SRC" "$dir" || return 1
  ( cd "$dir" || exit 1
    git checkout -q -B release "$tag" && git branch -qD main 2>/dev/null
    ./oliva init "$name" >/dev/null 2>&1 || { echo "init failed" >&2; exit 1; }
    if [[ "$mach" == new ]]; then
      for f in "${MACHINERY[@]}"; do mkdir -p "$(dirname "$f")"; cp "$SRC/$f" "$f"; done
    fi
    if [[ "$kind" == custom ]]; then
      git rm -rq backend docs/examples
      mkdir -p backend
      printf 'FROM python:3.12-slim AS app\nCOPY app.py /app/\nFROM app AS prod\nFROM app AS staging\nFROM staging AS dev\n' > backend/Dockerfile
      echo 'print("my own backend")' > backend/app.py
      echo '*.local' > backend/.gitignore
      echo 'backend=custom' >> .oliva-app
    fi
    git add -A && git commit -qm "test setup: $kind backend, $mach sync machinery"
    [[ "$kind" == custom ]] && echo 'NOT TRACKED, must survive' > backend/dev.local
    true ) || return 1
  echo "$dir"
}

# synth <dir> <tag> <name> <script>: an upstream branch from <tag> with a change made by <script>.
synth() {
  ( cd "$1" && git worktree add -q -b "$3" "../wt-$3-$(basename "$1")" "$2" \
    && cd "../wt-$3-$(basename "$1")" && eval "$4" && git add -A && git commit -qm "synthetic: $3" \
    && cd "$1" && git worktree remove "../wt-$3-$(basename "$1")" )
}

# The exit code is kept next to the log: X33 (1.13.2) was a sync dying with rc 1 and no message after
# a clean merge, invisible to every check that only looked at files.
sync_to() { ( cd "$1" && scripts/oliva/sync.sh start "$2" > "$1.sync.log" 2>&1 ); local rc=$?; echo "$rc" > "$1.sync.rc"; return "$rc"; }
# finished <dir>: the sync ran to its end (rc 0 and its last step printed).
finished() { [[ "$(cat "$1.sync.rc")" == 0 ]] && grep -q "al terminar: scripts/oliva/sync.sh verify" "$1.sync.log"; }
conflicts() { git -C "$1" diff --name-only --diff-filter=U; }
same_as_pre() { git -C "$1" diff --quiet "$2" -- backend docs/examples; }
outside_equals() {   # everything outside the slot, identity and the copied machinery equals <ref>
  [[ -z "$(git -C "$1" diff --name-only "$2" HEAD -- . ':!backend' ':!docs/examples' ':!README.md' \
      ':!AGENTS.md' ':!agent-commits.md' ':!docs/concepts.md' ':!.oliva-app' ':!frontend/index.html' \
      ':!frontend/src' "${MACHINERY[@]/#/:!}")" ]]
}

echo "── S1 negative control: custom app, the sync.sh of 1.12.0 (no rule) → 1.12.1"
d="$(born s1 v1.12.0 custom old)"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
check "conflicts in backend/ (the failure the rule removes)" '[[ -n "$(conflicts "$d")" ]]'
check "dev-cache-heal.php lands in the custom backend/ (silent add)" '[[ -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'

echo "── S2 custom app, born 1.12.0, rule → 1.12.1 (conflicting merge)"
d="$(born s2 v1.12.0 custom new)"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
check "no conflict left" '[[ -z "$(conflicts "$d")" ]]'
check "custom app: the sync ran to its end (rc 0, last step printed)" 'finished "$d"'
check "backend/ and docs/examples/ identical to the app's" 'same_as_pre "$d" "$pre"'
check "no PHP or composer file in backend/" '[[ -z "$(find "$d/backend" -name "*.php" -o -name "composer.*")" ]]'
check "no empty directory left in backend/" '[[ -z "$(find "$d/backend" -type d -empty)" ]]'
check "the gitignored backend/dev.local survived" '[[ -f "$d/backend/dev.local" ]]'
check "the app's own code survived" '[[ -f "$d/backend/app.py" ]]'
check "everything else equals 1.12.1" 'outside_equals "$d" v1.12.1'
check "the block lists what was not applied" 'grep -q "Replaced slots" "$d.sync.log" && grep -q "dev-cache-heal.php" "$d.sync.log"'
check "the merge message names replaced slots" 'grep -q "identity paths or replaced slots" "$d.sync.log"'
check "drift does not report backend files" '! grep -q "backend/" <<< "$(sed -n "/── Drift/,/^$/p" "$d.sync.log")"'
check "the dependencies line leaves composer out" '! grep -q composer <<< "$(grep "cambió dependencias" "$d.sync.log")"'
( cd "$d" && git commit -qm "merge" --no-edit 2>/dev/null; scripts/oliva/sync.sh locks > "$d.locks.log" 2>&1 ); lrc=$?
check "sync.sh locks: rc 0" '(( lrc == 0 ))'
check "sync.sh locks: SKIP composer, and no 'sin cambios' after it" 'grep -q "SKIP composer" "$d.locks.log" && ! grep -q "composer: sin cambios" "$d.locks.log"'

echo "── S3 custom app, upstream only ADDS a backend file and edits the gateway (clean merge)"
d="$(born s3 v1.12.0 custom new)"; pre="$(git -C "$d" rev-parse HEAD)"
synth "$d" v1.12.0 up-add "echo 'echo new' > backend/frankenphp/new-thing.sh; echo '# synthetic' >> gateway/Caddyfile"
sync_to "$d" up-add
check "no conflict" '[[ -z "$(conflicts "$d")" ]]'
check "the added file is not in the app" '[[ ! -e "$d/backend/frankenphp/new-thing.sh" ]]'
check "and not in the merge commit" '! grep -q new-thing.sh <<< "$(git -C "$d" ls-tree -r --name-only HEAD)"'
check "backend/ identical to the app's" 'same_as_pre "$d" "$pre"'
check "the gateway change arrived" 'grep -q "# synthetic" "$d/gateway/Caddyfile"'
check "the work tree is clean (merge commit amended)" '[[ -z "$(git -C "$d" status --porcelain --untracked-files=no)" ]]'

echo "── S4 positive control: DEFAULT app, rule present → 1.12.1"
d="$(born s4 v1.12.0 default new)"; sync_to "$d" v1.12.1
check "no conflict" '[[ -z "$(conflicts "$d")" ]]'
check "💥 default app: the sync ran to its end (rc 0, last step printed) — X33" 'finished "$d"'
check "default app: the merge said LIMPIO" 'grep -q "merge LIMPIO" "$d.sync.log"'
check "the default receives Oliva's new backend file" '[[ -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'
check "no replaced-slot block" '! grep -q "Replaced slots" "$d.sync.log"'
# (init removes the live demo at birth: LiveController.php is the only backend file an app differs on)
check "everything equals 1.12.1" 'outside_equals "$d" v1.12.1 && git -C "$d" diff --quiet v1.12.1 HEAD -- backend ":!backend/src/Controller/LiveController.php"'

echo "── S5 long jump: custom app born 1.10.0 → 1.12.1 (a file moved OUT of backend/ in 1.12.0)"
d="$(born s5 v1.10.0 custom new)"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
check "no conflict left" '[[ -z "$(conflicts "$d")" ]]'
check "the moved file taken from Oliva" '[[ -f "$d/scripts/oliva/known-public-secrets.sha256" ]] && grep -q "moved out of a replaced slot" "$d.sync.log"'
check "backend/ identical to the app's" 'same_as_pre "$d" "$pre"'
check "everything else equals 1.12.1" 'outside_equals "$d" v1.12.1'

echo "── S6 💥 add/add: Oliva adds backend/app.py, the app has its own"
d="$(born s6 v1.12.0 custom new)"; pre="$(git -C "$d" rev-parse HEAD)"
synth "$d" v1.12.0 up-addadd "echo 'OLIVA VERSION' > backend/app.py"
sync_to "$d" up-addadd
check "no conflict left" '[[ -z "$(conflicts "$d")" ]]'
check "the app keeps ITS backend/app.py" 'grep -q "my own backend" "$d/backend/app.py"'

echo "── S7 💥 an unreadable slot state stops the sync"
d="$(born s7 v1.12.0 custom new)"; sed -i 's/^backend=custom$/backend=python/' "$d/.oliva-app"
git -C "$d" commit -qam "bad state"; sync_to "$d" v1.12.1; src=$?
check "sync refuses, naming the line" 'grep -q "backend=python" "$d.sync.log" && grep -q "fix .oliva-app" "$d.sync.log"'
check "and leaves no merge in progress or merged backend files" '[[ ! -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'

echo "── S8 upgrade actions labelled for a slot state"
d="$(born s8 v1.12.0 custom new)"
note='## 9.9.9 — test

**Action required in the app**

- [local] for everyone
- [local, slot: backend=default] only for the default backend
- [local, slot: backend=custom] only for a custom backend

**What changed**

- x
'
( cd "$d" && source scripts/lib/upgrade-guards.sh && printf '%s' "$note" > /tmp/up-$$.md
  lint_upgrade_actions 9.9.9 /tmp/up-$$.md >/dev/null ); lint_ok=$?
check "lint accepts slot: backend=default|custom" '(( lint_ok == 0 ))'
( cd "$d" && source scripts/lib/upgrade-guards.sh && printf '%s' "${note/backend=custom/backend=bogus}" > /tmp/up-$$.md
  lint_upgrade_actions 9.9.9 /tmp/up-$$.md > "$d.lint.log" ); lint_bad=$?
check "💥 lint rejects slot: backend=bogus" '(( lint_bad != 0 ))'
( cd "$d" && source scripts/lib/upgrade-guards.sh && printf '%s' "${note/backend=custom]/frontend=custom]}" > /tmp/up-$$.md
  lint_upgrade_actions 9.9.9 /tmp/up-$$.md >/dev/null ); lint_unknown=$?
check "💥 lint rejects an unknown slot" '(( lint_unknown != 0 ))'
rm -f /tmp/up-$$.md
pend() {   # pending local actions of a 9.9.9 section, in app $1
  ( cd "$1" && { printf '%s\n' "$note"; git show HEAD:docs/oliva/UPGRADING.md | sed -n '/^## /,$p'; } > docs/oliva/UPGRADING.md \
    && echo 9.9.9 > OLIVA_VERSION && git commit -qam "fake 9.9.9" && mkdir -p .oliva && echo 9.9.8 > .oliva/acked-version \
    && source scripts/lib/upgrade-guards.sh && pending_upgrade_actions "local" )
}
out="$(pend "$d")"
check "custom app: the default-only action is not pending" '! grep -q "only for the default backend" <<< "$out"'
check "custom app: the custom-only and general actions are pending" 'grep -q "only for a custom backend" <<< "$out" && grep -q "for everyone" <<< "$out"'
d4="$(born s8d v1.12.0 default new)"; out="$(pend "$d4")"
check "default app: the default-only action is pending, the custom-only is not" 'grep -q "only for the default backend" <<< "$out" && ! grep -q "only for a custom backend" <<< "$out"'

echo "── S9 the upgrade notes sync shows mark an action for another slot state (never hide it)"
mk_notes='printf "%s\n" 1.12.9 > OLIVA_VERSION; { sed -n "1,/^## /{/^## /!p}" docs/oliva/UPGRADING.md; printf "%s\n" "## 1.12.9 — test" "" "**Action required in the app**" "" "- [merge, slot: backend=default] DEFAULT-ONLY-STEP" "- [merge] EVERYONE-STEP" "" "**What changed**" "" "- x" ""; sed -n "/^## /,\$p" docs/oliva/UPGRADING.md; } > u.tmp && mv u.tmp docs/oliva/UPGRADING.md'
for kind in custom default; do
  d="$(born "s9$kind" v1.12.0 "$kind" new)"
  synth "$d" v1.12.0 up-notes "$mk_notes"
  sync_to "$d" up-notes
  check "$kind app: the sync ran to its end" 'finished "$d"'
  if [[ "$kind" == custom ]]; then
    check "custom app: the default-only step is shown AND marked" 'grep -q "only for backend=default apps: not this one" <<< "$(grep "DEFAULT-ONLY-STEP" "$d.sync.log")"'
  else
    check "default app: the default-only step is shown, not marked" 'grep -q "DEFAULT-ONLY-STEP" "$d.sync.log" && ! grep -q "not this one" <<< "$(grep "DEFAULT-ONLY-STEP" "$d.sync.log")"'
  fi
  check "$kind app: the general step is shown, not marked" 'grep -q "EVERYONE-STEP" "$d.sync.log" && ! grep -q "not this one" <<< "$(grep "EVERYONE-STEP" "$d.sync.log")"'
done

echo "── S10 Oliva changes a backend block of docker-compose.override.yml (SHARED): a custom app is told, a default one is not"
for kind in custom default; do
  d="$(born "s10$kind" v1.12.0 "$kind" new)"
  synth "$d" v1.12.0 up-override "sed -i 's/^  backend:\$/&\\n    # synthetic: a new dev option of the default backend/' docker-compose.override.yml && grep -q 'synthetic: a new dev option' docker-compose.override.yml"
  sync_to "$d" up-override
  check "$kind app: the sync ran to its end (a notice check is only meaningful then)" 'finished "$d"'
  if [[ "$kind" == custom ]]; then
    check "custom app: the override notice is printed" 'grep -q "docker-compose.override.yml: Oliva changed it, and this app has backend=custom" "$d.sync.log"'
  else
    check "default app: no override notice" '! grep -q "this app has backend=custom" "$d.sync.log"'
  fi
done

echo "── S11 Oliva changes only the gateway's block of the override (1.13.0's X26 fix): no notice"
d="$(born s11custom v1.12.0 custom new)"
synth "$d" v1.12.0 up-gateway "sed -i 's/^      GATEWAY_FRONTEND_UPSTREAM: frontend:3000\$/      GATEWAY_FRONTEND_UPSTREAM: \${GATEWAY_FRONTEND_UPSTREAM:-frontend:3000}/' docker-compose.override.yml && grep -q 'GATEWAY_FRONTEND_UPSTREAM:-frontend:3000' docker-compose.override.yml"
sync_to "$d" up-gateway
check "custom app: the gateway change merged" 'grep -q "GATEWAY_FRONTEND_UPSTREAM:-frontend:3000" "$d/docker-compose.override.yml"'
check "💥 custom app: no override notice for a change outside the backend blocks" '! grep -q "this app has backend=custom" "$d.sync.log"'

echo
if (( FAILS == 0 )); then echo "sync-slot-rule: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "sync-slot-rule: $FAILS assertion(s) failed. Apps and logs kept in $WORK"
exit 1
