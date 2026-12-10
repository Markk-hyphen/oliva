#!/usr/bin/env bash
#
# Birth flags (scaffolding B6): `./oliva init "Name" --<slot>=<state>`. Apps cut like `release` from this working
# tree and born with flags, one per combination class, plus every invalid combination. No stack is started: the
# static steps of `verify` (Compose resolves every stack) stand for "it runs"; tests/absent-live.sh starts them.
#
#   B1  each class: the files of an absent slot gone (every pattern of scripts/oliva/slot-absent-paths.txt), the
#       present ones kept, the marker, compose.state.yml, N12 (no frontend/ re-created), R4/R15 (.env.backend,
#       secrets/jwt), the README's table, one commit, verify's static steps green
#   B2  profiles: none without a flag (the maintainer's decision, 2026-12-10); each opt-in slot asked for turns its
#       own on; a custom backend's realtime without the relay; the demo as before
#   B3  💥 every invalid combination: refused before anything is written (remotes, branch, HEAD, files, no .env, no
#       marker), the message naming the flag to change
#
#   tests/birth-slots.sh [workdir]      (default: a new mktemp -d; kept on failure) — about two minutes
#
# Needs docker (compose config). Oliva's own test.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2
oliva_test_guard_src "$SRC"
trap 'oliva_test_src_check $?' EXIT
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# cut <name>: this working tree, cut like release, not born yet.
cut() {
  local d="$WORK/$1"
  git clone -q "$SRC" "$d" || return 1
  local wtdiff; wtdiff="$(cd "$SRC" && git diff HEAD --binary)"
  [[ -z "$wtdiff" ]] || ( cd "$d" && git apply --whitespace=nowarn <<< "$wtdiff" ) || return 1
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$d" )
  ( cd "$d" && git add -A && git commit -qm wt --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm "cut like release" ) || return 1
  echo "$d"
}
# born <name> <flags…>: cut, then born with those flags (never inside $(): it sets D and BRC). Output in $WORK/<name>.out.
D="" BRC=""
born() { local n="$1"; shift; D="$(cut "$n")" || return 1; ( cd "$D" && ./oliva init "Born $n" "$@" ) > "$WORK/$n.out" 2>&1; BRC=$?; }
# gone <dir> <slot>: every pattern of the slot's absent list matches nothing in the tree nor in git.
gone() { local d="$1" p hits=""
  while read -r p; do
    # A word with no glob character is not expanded, nullglob or not: each match is tested to exist.
    hits+="$(cd "$d" && shopt -s nullglob && for x in $p; do [[ -e "$x" || -L "$x" ]] && echo "$x"; done)"
    hits+="$(cd "$d" && git ls-files -- "$p" | sed -n 1p)"
  done < <(awk -v s="$2" '$1 == s && NF == 2 { print $2 }' "$d/scripts/oliva/slot-absent-paths.txt")
  [[ -z "$hits" ]]; }
statics() { ( cd "$1" && OLIVA_VERIFY_ONLY="states compose compose-layout env app queue backend mounts" scripts/oliva/verify.sh ) > "$WORK/$(basename "$1").verify" 2>&1; }
vsum() { sed -n '/── verify:/,$p' "$WORK/$1.verify" | grep -E '^   (PASS|FAIL|SKIP|WARN) ' | awk '{ print $1 }' | sort | uniq -c | awk '{ printf "%s%s=%s", s, $2, $1; s = " " }'; }
prof() { sed -n 's/^COMPOSE_PROFILES=//p' "$1/.env" | sed -n '$p'; }
marker_slots() { grep -vE '^(name|born_on|date|compose_layout)=' "$1/.oliva-app" | LC_ALL=C sort | paste -sd' '; }

echo "── B1 each combination class, born with flags"
# class|flags|absent slots|expected slots lines in the marker
while IFS='|' read -r n flags absent want; do
  born "$n" $flags || { bad "$n: could not cut"; continue; }; d="$D"
  check "$n: born, rc 0 ($BRC)" '(( BRC == 0 ))'
  check "$n: the marker records exactly the flags ($want)" '[[ "$(marker_slots "$d")" == "$want" ]]'
  for s in $absent; do check "$n: $s absent, every path it takes with it gone (slot-absent-paths.txt)" 'gone "$d" "$s"'; done
  check "$n: compose.state.yml is the rendering of the marker, naming no absent slot's file" \
    '[[ "$(cd "$d" && source scripts/lib/compose-files.sh && oliva_render_state --print)" == "$(cat "$d/compose.state.yml")" ]] && ! grep -qE "compose/($(sed "s/ /|/g" <<< "${absent:-none}"))/" "$d/compose.state.yml"'
  check "$n: one commit for the birth, tree clean" '[[ "$(cd "$d" && git log -1 --format=%s)" == "init: Born $n on Oliva "* && -z "$(cd "$d" && git status --porcelain)" ]]'
  statics "$d"; r="$(vsum "$n")"
  check "$n: verify's static steps green ($r)" '[[ "$r" == "PASS=8" ]]'
done <<'EOF'
fe|--backend=absent --database=absent --queue=absent --realtime=absent --scheduler=absent|backend database queue realtime scheduler|backend=absent database=absent queue=absent realtime=absent scheduler=absent
api|--frontend=absent|frontend|frontend=absent
lean|--realtime absent --queue=absent --scheduler=absent|queue realtime scheduler|queue=absent realtime=absent scheduler=absent
cq|--backend=custom --queue=absent --scheduler=absent|queue scheduler|backend=custom queue=absent scheduler=absent
all||none|
EOF
FE="$WORK/fe"; API="$WORK/api"; LEAN="$WORK/lean"; CQ="$WORK/cq"; ALL="$WORK/all"
check "fe: frontend/ kept and the starting page rendered; no backend/, no .env.backend, no docs/examples, no secrets/jwt" \
  '[[ -f "$FE/frontend/index.html" && ! -e "$FE/backend" && ! -e "$FE/.env.backend" && ! -e "$FE/docs/examples" && ! -e "$FE/secrets/jwt" ]]'
check "api: N12, no frontend/ at all (the starting page not rendered back), no .env.frontend; backend/ and secrets/jwt there" \
  '[[ ! -e "$API/frontend" && ! -e "$API/.env.frontend" && -f "$API/backend/Dockerfile" && -f "$API/secrets/jwt/private.pem" ]]'
check "lean: backend/scheduler/crontab kept (the backend image COPYs it); no realtime/, no dev.queue.yml, no dev.scheduler*.yml" \
  '[[ -f "$LEAN/backend/scheduler/crontab" && ! -e "$LEAN/realtime" && ! -e "$LEAN/compose/backend/dev.queue.yml" && -z "$(ls "$LEAN"/compose/backend/dev.scheduler*.yml 2>/dev/null)" ]]'
check "cq: the custom backend's dev.yml written, its dev.queue.yml and dev.scheduler.yml gone with their slots" \
  '[[ -f "$CQ/compose/backend/dev.yml" && ! -e "$CQ/compose/backend/dev.queue.yml" && ! -e "$CQ/compose/backend/dev.scheduler.yml" && -f "$CQ/backend/CONTRACT.md" ]]'
check "fe: the README names no backend, hub or database, nor bin/console" \
  '! grep -qE "^\| (Backend|Mercure hub|Database) \||bin/console" "$FE/README.md" && grep -q "^| App |" "$FE/README.md"'
check "lean: the README keeps the backend and the database, drops the hub" \
  'grep -q "^| Backend |" "$LEAN/README.md" && grep -q "^| Database |" "$LEAN/README.md" && ! grep -q "^| Mercure hub |" "$LEAN/README.md"'
check "all (no flags): the README as the template renders it, every row" \
  '[[ "$(grep -cE "^\| (App|Backend|Mercure hub|Database) \|" "$ALL/README.md")" == 4 ]]'
check "fe: init said what each absent slot took" 'grep -q "^>> absent: backend database queue realtime scheduler" "$WORK/fe.out" && grep -q "^   frontend" "$WORK/api.out"'

echo "── B2 profiles: only an explicit flag turns one on"
check "no flag: COMPOSE_PROFILES stays empty (a present opt-in slot is off, as before B6)" '[[ -z "$(prof "$ALL")" && -z "$(prof "$LEAN")" ]]'
born opt --queue=default --realtime=default --scheduler=default; d="$D"
check "--queue/--realtime/--scheduler=default: queues, realtime, realtime-relay, cron on, said ($(prof "$d"))" \
  '[[ "$(prof "$d")" == "queues,realtime,realtime-relay,cron" ]] && grep -q "asked with --queue=default --realtime=default --scheduler=default" "$WORK/opt.out"'
born optq --queue=default; d="$D"; check "--queue=default alone: queues only ($(prof "$d"))" '[[ "$(prof "$d")" == queues ]]'
born optc --backend=custom --realtime=default; d="$D"
check "a custom backend's --realtime=default: the hub, no relay (it posts to the hub itself) ($(prof "$d"))" '[[ "$(prof "$d")" == realtime ]]'
born demo --demo; d="$D"; check "--demo as before: realtime and realtime-relay ($(prof "$d"))" '[[ "$(prof "$d")" == "realtime,realtime-relay" ]]'

echo "── B3 💥 invalid combinations: refused, nothing written, the flag to change named"
R="$(cut refuse)" || { echo "!! cut failed"; exit 2; }; n=0
snap() { ( cd "$R" && git remote; git branch --show-current; git rev-parse HEAD; git status --porcelain --ignored; ls -A ) 2>&1; }
S0="$(snap)"
while IFS='|' read -r flags says; do
  out="$( cd "$R" && eval ./oliva init X $flags 2>&1 )"; rc=$?
  check "💥 $flags → refused naming \"$says\", nothing written" '(( rc != 0 )) && grep -qF -- "$says" <<< "$out" && [[ "$(snap)" == "$S0" ]]'
  # A case that wrote something leaves the clone changed: a fresh one, so the next case is judged alone.
  [[ "$(snap)" == "$S0" ]] || { n=$((n + 1)); R="$(cut "refuse$n")" || exit 2; S0="$(snap)"; }
done <<'EOF'
--database=absent|leave out --database=absent
--backend=absent|add --database=absent --queue=absent --realtime=absent --scheduler=absent
--backend=absent --frontend=absent --database=absent --queue=absent --realtime=absent --scheduler=absent|leave out --backend=absent or --frontend=absent
--gateway=absent|your flags: gateway=absent is not a state of the gateway slot
--frontend=custom|leave out --frontend=custom
--backend=custom --database=absent|leave out --database=absent
--queue=nope|queue=nope is not a state of the queue slot. Valid: default, absent
--demo --frontend=absent|--demo and --frontend=absent do not go together
--demo --realtime=absent|--demo and --realtime=absent do not go together
--demo --backend=absent|--demo and --backend=absent do not go together
--demo --backend=custom|--demo and --backend=custom do not go together
--backend=fastapi|--backend=fastapi: Oliva knows
--cache=absent|unknown option: --cache
--queue=absent --queue=default|--queue given twice
--queue|--queue needs a state
EOF
out="$( cd "$ALL" && ./oliva init --adopt --queue=absent 2>&1 )"; rc=$?   # refused at parsing, before --adopt looks at the app
check "💥 --adopt with a slot flag other than --backend=custom: refused, a birth flag" '(( rc != 0 )) && grep -q "is a birth flag" <<< "$out"'

echo "── release's lint of UPGRADING 1.15.0 (B6's action names the states step as its guard)"
lint="$( cd "$ALL" && bash -c 'source scripts/oliva/lib.sh; source scripts/lib/upgrade-guards.sh; lint_upgrade_actions 1.15.0' 2>&1 )"; rc=$?
check "the lint passes (rc $rc), the guard \`states\` known" '(( rc == 0 )) && grep -q "guard: states" "$ALL/docs/oliva/UPGRADING.md"'
[[ $rc == 0 ]] || echo "$lint" | sed 's/^/      /'

echo
if (( FAILS == 0 )); then echo "birth-slots: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "birth-slots: $FAILS assertion(s) failed (work dir kept: $WORK)"
exit 1
