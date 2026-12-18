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
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
mkdir -p "$WORK"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
stop() { echo "!! $1 failed: the test stops here (an empty app directory would make what follows act on this checkout, X47)" >&2; exit 2; }

# The sync machinery of this checkout, copied into an app.
MACHINERY=(scripts/oliva/sync.sh scripts/oliva/lib.sh scripts/oliva/slot-paths.txt scripts/oliva/slot-services.txt scripts/oliva/slot-states.txt
           scripts/lib/upgrade-guards.sh scripts/lib/backend-slot.sh scripts/lib/slot-state.sh scripts/lib/cron-guard.sh)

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
d="$(born s1 v1.12.0 custom old)" || stop "born s1 v1.12.0 custom old"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
check "conflicts in backend/ (the failure the rule removes)" '[[ -n "$(conflicts "$d")" ]]'
check "dev-cache-heal.php lands in the custom backend/ (silent add)" '[[ -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'

echo "── S2 custom app, born 1.12.0, rule → 1.12.1 (conflicting merge)"
d="$(born s2 v1.12.0 custom new)" || stop "born s2 v1.12.0 custom new"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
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
d="$(born s3 v1.12.0 custom new)" || stop "born s3 v1.12.0 custom new"; pre="$(git -C "$d" rev-parse HEAD)"
synth "$d" v1.12.0 up-add "echo 'echo new' > backend/frankenphp/new-thing.sh; echo '# synthetic' >> gateway/Caddyfile"
sync_to "$d" up-add
check "no conflict" '[[ -z "$(conflicts "$d")" ]]'
check "the added file is not in the app" '[[ ! -e "$d/backend/frankenphp/new-thing.sh" ]]'
check "and not in the merge commit" '! grep -q new-thing.sh <<< "$(git -C "$d" ls-tree -r --name-only HEAD)"'
check "backend/ identical to the app's" 'same_as_pre "$d" "$pre"'
check "the gateway change arrived" 'grep -q "# synthetic" "$d/gateway/Caddyfile"'
check "the work tree is clean (merge commit amended)" '[[ -z "$(git -C "$d" status --porcelain --untracked-files=no)" ]]'

echo "── S4 positive control: DEFAULT app, rule present → 1.12.1"
d="$(born s4 v1.12.0 default new)" || stop "born s4 v1.12.0 default new"; sync_to "$d" v1.12.1
check "no conflict" '[[ -z "$(conflicts "$d")" ]]'
check "💥 default app: the sync ran to its end (rc 0, last step printed) — X33" 'finished "$d"'
check "default app: the merge said LIMPIO" 'grep -q "merge LIMPIO" "$d.sync.log"'
check "the default receives Oliva's new backend file" '[[ -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'
check "no replaced-slot block" '! grep -q "Replaced slots" "$d.sync.log"'
# (init removes the live demo at birth: LiveController.php is the only backend file an app differs on)
check "everything equals 1.12.1" 'outside_equals "$d" v1.12.1 && git -C "$d" diff --quiet v1.12.1 HEAD -- backend ":!backend/src/Controller/LiveController.php"'

echo "── S5 long jump: custom app born 1.10.0 → 1.12.1 (a file moved OUT of backend/ in 1.12.0)"
d="$(born s5 v1.10.0 custom new)" || stop "born s5 v1.10.0 custom new"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v1.12.1
check "no conflict left" '[[ -z "$(conflicts "$d")" ]]'
check "the moved file taken from Oliva" '[[ -f "$d/scripts/oliva/known-public-secrets.sha256" ]] && grep -q "moved out of a replaced slot" "$d.sync.log"'
check "backend/ identical to the app's" 'same_as_pre "$d" "$pre"'
check "everything else equals 1.12.1" 'outside_equals "$d" v1.12.1'

echo "── S6 💥 add/add: Oliva adds backend/app.py, the app has its own"
d="$(born s6 v1.12.0 custom new)" || stop "born s6 v1.12.0 custom new"; pre="$(git -C "$d" rev-parse HEAD)"
synth "$d" v1.12.0 up-addadd "echo 'OLIVA VERSION' > backend/app.py"
sync_to "$d" up-addadd
check "no conflict left" '[[ -z "$(conflicts "$d")" ]]'
check "the app keeps ITS backend/app.py" 'grep -q "my own backend" "$d/backend/app.py"'

echo "── S7 💥 an unreadable slot state stops the sync"
d="$(born s7 v1.12.0 custom new)" || stop "born s7 v1.12.0 custom new"; sed -i 's/^backend=custom$/backend=python/' "$d/.oliva-app"
git -C "$d" commit -qam "bad state"; sync_to "$d" v1.12.1; src=$?
check "sync refuses, naming the line" 'grep -q "backend=python" "$d.sync.log" && grep -q "fix .oliva-app" "$d.sync.log"'
check "and leaves no merge in progress or merged backend files" '[[ ! -f "$d/backend/frankenphp/dev-cache-heal.php" ]]'

echo "── S8 upgrade actions labelled for a slot state"
d="$(born s8 v1.12.0 custom new)" || stop "born s8 v1.12.0 custom new"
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
d4="$(born s8d v1.12.0 default new)" || stop "born s8d v1.12.0 default new"; out="$(pend "$d4")"
check "default app: the default-only action is pending, the custom-only is not" 'grep -q "only for the default backend" <<< "$out" && ! grep -q "only for a custom backend" <<< "$out"'

echo "── S9 the upgrade notes sync shows mark an action for another slot state (never hide it)"
mk_notes='printf "%s\n" 1.12.9 > OLIVA_VERSION; { sed -n "1,/^## /{/^## /!p}" docs/oliva/UPGRADING.md; printf "%s\n" "## 1.12.9 — test" "" "**Action required in the app**" "" "- [merge, slot: backend=default] DEFAULT-ONLY-STEP" "- [merge] EVERYONE-STEP" "" "**What changed**" "" "- x" ""; sed -n "/^## /,\$p" docs/oliva/UPGRADING.md; } > u.tmp && mv u.tmp docs/oliva/UPGRADING.md'
for kind in custom default; do
  d="$(born "s9$kind" v1.12.0 "$kind" new)" || stop "born "s9$kind" v1.12.0 "$kind" new"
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

# S10/S11 (the override notice) went with 1.14.0: Oliva ships no docker-compose.override.yml, and the backend's dev
# setup is compose/backend/dev.yml, a slot path. tests/slot-ownership.sh (O3) proves the slot rule on it.

echo "── S10 the upgrade notes of a long UPGRADING.md: the sync does not die on a reader that stops early"
# The 1.15.0 sync died on CI with exit 141: `git show | awk '…exit…'` with a 92 KB document, a race the
# pipe's buffer decides. A document of ~1 MB makes it certain, so the old function is the control.
big="$WORK/bignotes"
mkdir -p "$big/docs/oliva" && (
  cd "$big" || exit 1; git init -q
  { printf '## 9.9.9\n- [merge] the newest action\n\n## 9.9.8\n'; for i in $(seq 20000); do echo "older line $i, padding padding padding"; done; } > docs/oliva/UPGRADING.md
  git add -A && git commit -qm notes )
notes_with() {   # notes_with <sync.sh source>: upgrade_notes HEAD 9.9.8 in $big, under the sync's own shell options
  local fn; fn="$(awk '/^upgrade_notes\(\) \{/,/^\}/' <<< "$1")"
  ( cd "$big" && bash -c "set -euo pipefail; oliva_states() { echo backend=default; }; $fn; n=\"\$(upgrade_notes HEAD 9.9.8)\"; printf '%s\n' \"\$n\"" )
}
out="$(notes_with "$(git -C "$SRC" show 711be52:scripts/oliva/sync.sh)")"; rc=$?
(( rc == 141 )) && ok "💥 control: the function before the fix dies with 141 on it, printing nothing" || bad "💥 control: old function rc $rc (the document does not trigger it)"
for i in 1 2 3; do
  out="$(notes_with "$(cat "$SRC/scripts/oliva/sync.sh")")"; rc=$?
  (( rc == 0 )) && grep -qF "the newest action" <<< "$out" && ! grep -qF "older line" <<< "$out" \
    && ok "run $i: rc 0, the newer section shown, the older ones not" || bad "run $i: rc $rc: $(head -c 120 <<< "$out")"
done
# A local version the document does not have, ahead of it (a checkout on a newer Oliva than the ref): no notes.
# The old function read up to an equal version, so it printed the whole history (hidden while it died of 141).
ahead() { local fn; fn="$(awk '/^upgrade_notes\(\) \{/,/^\}/' <<< "$1")"; ( cd "$big" && bash -c "$2 oliva_states() { echo backend=default; }; $fn; upgrade_notes HEAD 10.0.0" ) 2>/dev/null; }
out="$(ahead "$(git -C "$SRC" show 711be52:scripts/oliva/sync.sh)" "")"
grep -qF "older line 20000" <<< "$out" && ok "💥 control: before, a version ahead of the document printed its whole history (no pipefail)" || bad "💥 control: the old function did not print the history ($(wc -l <<< "$out") lines)"
out="$(ahead "$(cat "$SRC/scripts/oliva/sync.sh")" "set -euo pipefail;")"; rc=$?
(( rc == 0 )) && [[ -z "$out" ]] && ok "a version ahead of the document: no notes, rc 0" || bad "a version ahead: rc $rc, $(wc -l <<< "$out") lines"
out="$( cd "$big" && bash -c "set -euo pipefail; oliva_states() { echo backend=default; }; $(awk '/^upgrade_notes\(\) \{/,/^\}/' "$SRC/scripts/oliva/sync.sh"); upgrade_notes HEAD 9.9.7" )"
grep -qF "the newest action" <<< "$out" && grep -qF "older line 1," <<< "$out" && ok "a version between, not in the document: every newer section" || bad "a version between: $(head -c 100 <<< "$out")"

# ── B7: absent slots stay absent across a sync (scaffolding), apps born from THIS working tree with the flags ──
# cut_born <name> <flags…>: this working tree cut like release (branch `cut` of the app's repository), the app born
# from it with those flags. Prints its directory.
cut_born() {
  local name="$1" dir="$WORK/$1" wtdiff; shift
  git clone -q "$SRC" "$dir" || return 1
  wtdiff="$(cd "$SRC" && git diff HEAD --binary)"
  [[ -z "$wtdiff" ]] || ( cd "$dir" && git apply --whitespace=nowarn <<< "$wtdiff" ) || return 1
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm wt --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm "cut like release" \
    && git branch -q cut && ./oliva init "Kept $name" "$@" >/dev/null 2>&1 ) || return 1
  echo "$dir"
}
# The next version, as Oliva would ship it: a change in every slot's files, and the layout's sums rewritten.
# 99.0.0, never a number Oliva will use: at the real next version the apps are born on it and nothing is handed off.
NEXT='echo 99.0.0 > OLIVA_VERSION
  echo "# synthetic 99.0.0" >> compose/queue/base.yml
  echo "# synthetic 99.0.0" >> compose/realtime/base.yml
  mkdir -p realtime && echo new > realtime/new-thing.txt
  echo "SYNTH_BACKEND=1" >> .env.backend
  echo "<?php // synthetic" > backend/src/SynthThing.php
  echo "SYNTH_FRONTEND=1" >> .env.frontend
  echo "# synthetic" >> frontend/yarn.lock
  echo "// synthetic" > frontend/src/synth.js
  bash scripts/lib/compose-layout.sh --write-sums >/dev/null'
layout_ok() { ( cd "$1" && OLIVA_VERIFY_ONLY="states compose-layout" scripts/oliva/verify.sh ) > "$1.layout.log" 2>&1; }
present_none() { local d="$1" p; shift; for p in "$@"; do [[ -e "$d/$p" ]] && { echo "present: $p" >&2; return 1; }; git -C "$d" ls-files --error-unmatch -- "$p" >/dev/null 2>&1 && { echo "tracked: $p" >&2; return 1; }; done; return 0; }
drift_of() { sed -n '/── Drift/,/^$/p' "$1.sync.log"; }

echo "── S11 B7 frontend-only app (backend database queue realtime scheduler absent) → 99.0.0 that changes them"
d="$(cut_born k1 --backend=absent --database=absent --queue=absent --realtime=absent --scheduler=absent)" || stop "cut_born k1"
synth "$d" cut next "$NEXT"; sync_to "$d" next
check "the sync ran to its end, handed off to 99.0.0's engine (rc $(cat "$d.sync.rc"))" 'finished "$d" && grep -q "handing off to the sync engine of Oliva 99.0.0" "$d.sync.log"'
check "no conflict left (compose/queue/base.yml was modify/delete), tree clean" '[[ -z "$(conflicts "$d")" && -z "$(git -C "$d" status --porcelain --untracked-files=no)" ]]'
check "nothing of an absent slot came back (backend/, .env.backend, compose/queue, realtime/, compose/realtime)" \
  'present_none "$d" backend .env.backend compose/queue compose/realtime realtime compose/backend docs/examples'
check "the absent block says it, per slot" 'grep -q "^── Absent slots" "$d.sync.log" && grep -q "\[queue=absent\]  compose/queue" "$d.sync.log" && grep -q "\[realtime=absent\]  realtime" "$d.sync.log" && grep -q "\[backend=absent\]  .env.backend" "$d.sync.log"'
check "the present frontend received 99.0.0 (synth.js, .env.frontend's line)" '[[ -f "$d/frontend/src/synth.js" ]] && grep -q SYNTH_FRONTEND "$d/.env.frontend"'
check "drift does not list an absent slot's file" '! grep -qE "compose/queue|realtime/|\.env\.backend|backend/" <<< "$(drift_of "$d")"'
layout_ok "$d"; check "compose-layout green after the sync (R13: no absent file back, sums of 99.0.0)" 'grep -q "PASS  compose-layout" "$d.layout.log"'

echo "── S12 B7 API app (frontend absent): yarn.lock changed upstream, locks skip yarn"
d="$(cut_born k2 --frontend=absent)" || stop "cut_born k2"
synth "$d" cut next "$NEXT"; sync_to "$d" next
check "the sync ran to its end, no conflict" 'finished "$d" && [[ -z "$(conflicts "$d")" ]]'
check "no frontend/, no .env.frontend" 'present_none "$d" frontend .env.frontend compose/frontend'
check "the dependencies line does not name frontend/yarn.lock" '! grep -q "yarn.lock" <<< "$(grep "cambió dependencias" "$d.sync.log")"'
check "the backend received 99.0.0 (SynthThing.php, .env.backend's line)" '[[ -f "$d/backend/src/SynthThing.php" ]] && grep -q SYNTH_BACKEND "$d/.env.backend"'
( cd "$d" && scripts/oliva/sync.sh locks > "$d.locks.log" 2>&1 ); lrc=$?
check "sync.sh locks: rc 0, SKIP yarn (frontend absent), never regenerating it (rc $lrc)" '(( lrc == 0 )) && grep -q "SKIP yarn (frontend absent)" "$d.locks.log" && ! grep -q "regenerando frontend/yarn.lock" "$d.locks.log"'
layout_ok "$d"; check "compose-layout green after the sync" 'grep -q "PASS  compose-layout" "$d.layout.log"'

echo "── S13 B7 custom backend (R4 replayed): Oliva adds a line to .env.backend"
d="$(cut_born k3 --backend=custom)" || stop "cut_born k3"; pre="$(git -C "$d" rev-parse HEAD)"
synth "$d" cut next "$NEXT"; sync_to "$d" next
check "the sync ran to its end, the .env.backend conflict settled by the rule (R4: left to the person before)" 'finished "$d" && [[ -z "$(conflicts "$d")" ]] && grep -q "settled by rule" "$d.sync.log" && ! grep -q "\[MANUAL\] .env.backend" "$d.sync.log"'
check "the app's .env.backend untouched, no FrankenPHP line invited" 'git -C "$d" diff --quiet "$pre" HEAD -- .env.backend && ! grep -q SYNTH_BACKEND "$d/.env.backend"'
check "said among the replaced slot's paths" 'grep -q "\[backend=custom\]  .env.backend" "$d.sync.log"'

echo "── S14 control: a default app (every slot) receives every change"
d="$(cut_born k4)" || stop "cut_born k4"
synth "$d" cut next "$NEXT"; sync_to "$d" next
check "finished, no conflict, no absent block" 'finished "$d" && [[ -z "$(conflicts "$d")" ]] && ! grep -q "^── Absent slots" "$d.sync.log"'
check "every change arrived (compose/queue, realtime/new-thing.txt, .env.backend, SynthThing.php, synth.js)" \
  'grep -q "synthetic 99.0.0" "$d/compose/queue/base.yml" && [[ -f "$d/realtime/new-thing.txt" && -f "$d/backend/src/SynthThing.php" && -f "$d/frontend/src/synth.js" ]] && grep -q SYNTH_BACKEND "$d/.env.backend"'

echo "── S15 💥 the destination's engine without the absent rule: the files come back, and the layout guard says so (R13)"
d="$(cut_born k5 --queue=absent)" || stop "cut_born k5"
# The mutation empties the absent list AFTER the data check (else the engine stops on "names nothing" and the
# reappearance is never tested).
synth "$d" cut next-norule "$NEXT"'
  sed -i "s/^  \\[\\[ -n \"\\\$rows\" || -n \"\\\$absent\" \\]\\] || return 0\$/  absent=\"\" # MUTATED\\n&/" scripts/oliva/sync.sh
  grep -q "absent=\"\" # MUTATED" scripts/oliva/sync.sh'
sync_to "$d" next-norule
eng="$(git -C "$d" show next-norule:scripts/oliva/sync.sh)"
check "control of the mutation: the destination engine ran with it, past the data check" 'grep -q "handing off to the sync engine of Oliva 99.0.0" "$d.sync.log" && grep -qF "absent=\"\" # MUTATED" <<< "$eng" && ! grep -q "names nothing" "$d.sync.log"'
check "💥 compose/queue is back in the app" '[[ -f "$d/compose/queue/base.yml" ]] || grep -q "compose/queue" <<< "$(conflicts "$d")"'
( cd "$d" && git add -A && git commit -qm "taken as merged" --no-edit ) >/dev/null 2>&1
layout_ok "$d"; check "💥 compose-layout red, naming the absent slot's file" '! grep -q "PASS  compose-layout" "$d.layout.log" && grep -q "compose/queue" "$d.layout.log"'

echo "── S16 💥 an absent slot the data names nothing for: the sync stops, saying so"
d="$(cut_born k6 --queue=absent)" || stop "cut_born k6"
synth "$d" cut next-nodata "$NEXT"'
  sed -i "/^queue /d" scripts/oliva/slot-absent-paths.txt'
sync_to "$d" next-nodata
check "refused naming the slot and the file (rc $(cat "$d.sync.rc"))" '[[ "$(cat "$d.sync.rc")" != 0 ]] && grep -q "names nothing for the absent queue" "$d.sync.log"'

echo
if (( FAILS == 0 )); then echo "sync-slot-rule: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "sync-slot-rule: $FAILS assertion(s) failed. Apps and logs kept in $WORK"
exit 1
