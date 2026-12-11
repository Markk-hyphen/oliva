#!/usr/bin/env bash
#
# The crossing into the 1.14.0 compose layout (docs/roadmap/epics/E-backend-slot.md, phase D step 5):
# `./oliva init --adopt` and the guard `compose-layout` (scripts/oliva/adopt-layout.sh,
# scripts/lib/compose-layout.sh). Apps born at v1.13.2 cross into this checkout (cut like `release`, as
# 1.14.0) by the real path: their OWN 1.13.2 `sync.sh`, the conflicts resolved as `[LAYOUT]` says, then
# `init --adopt` on the sync branch. Static: `docker compose config` only, nothing started or built.
#
#   A1 an app's dev edits (an env value, a ports item, an added service) land in compose.override.yml;
#      the dev config equals the one of a hand-written expected file (💥 control: one edit less differs);
#      old files gone, marker written, guard green; a second run: "nothing to adopt", rc 0
#   A2 💥 each case it cannot carry stops it, named, nothing written: a removal, a variable, an anchor, a
#      key outside the families, an edit in another old file, container_name, COMPOSE_FILE in .env, a
#      dev-only service moved to compose.app.yml, an edit after the crossing in an Oliva file, a merge in
#      progress, a dirty tree
#   A3 the manual path: a compose.override.yml written by hand after a stop is proven (kept); 💥 one that
#      misses the change fails the proof, nothing written
#   A4 a refused commit (a hook): written and staged, said so; `git reset --hard` undoes it
#   A5 apps born on 1.14.0 (default, custom): marker, guard green, "nothing to adopt"
#   A6 a custom app born at 1.13.2 crosses: its compose/backend/dev.yml written, guard green
#   A7 the guard: each finding alone red with its message, and green again once undone; a custom app's
#      own compose/backend/dev.yml is not checked (💥 the same edit in an Oliva file is)
#   A8 where the guard speaks: verify's step compose-layout, doctor, deploy.sh and deploy-staging.sh
#      (abort before the env check, nothing stopped)
#   A9 the 1.14.0 sync.sh (an app that took the tooling first): [LAYOUT] on the old override, and the
#      closing line naming init --adopt
#   A10 compose.app.yml is an identity path: a later sync keeps the app's
#   A11 Oliva's own repository: --adopt refuses, named
#
#   tests/adopt-layout.sh [workdir]      about 8 minutes, no image built. Oliva's own test (a project path).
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
# Every git write of this test happens under WORK: a failed cd must never land one in a real repository.
in_work() { [[ "$PWD" == "$WORK"/* ]] || { echo "!! not under $WORK ($PWD): stopping" >&2; exit 99; }; }

# ── The upstream: this working tree as 1.14.0, cut and merged over v1.13.2 like release.sh does ──────
UP="$WORK/up"
git clone -q "$SRC" "$UP" || exit 1
cd "$UP" && in_work
( cd "$SRC" && git diff HEAD --binary ) | git apply --whitespace=nowarn 2>/dev/null
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$UP" )
( cd "$SRC" && git ls-files --deleted -z ) | xargs -0 -r rm -f
echo 1.14.0 > OLIVA_VERSION
git add -A && git commit -qm "1.14.0 (test, working tree)" && git branch -qf wt
PP="$(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt)"
git switch -q -C release v1.13.2 && git merge -q --no-ff --no-commit wt >/dev/null 2>&1
# shellcheck disable=SC2086
git rm -rqf --ignore-unmatch $PP >/dev/null 2>&1
[[ -z "$(git diff --name-only --diff-filter=U)" ]] || { echo "!! the test release has conflicts outside Oliva's project paths" >&2; exit 1; }
git add -A && git commit -qm "release: Oliva 1.14.0 (test)" && git tag -f v1.14.0 >/dev/null || exit 1
cd "$WORK" || exit 1

# born <name> <ref> [custom]: an app born by `./oliva init` at <ref>, from the test upstream.
born() {
  local dir="$WORK/$1" flag=()
  [[ "${3:-}" == custom ]] && flag=(--backend=custom)
  git clone -q --no-checkout "$UP" "$dir" || return 1
  ( cd "$dir" && in_work && git checkout -q -B release "$2" && git branch -qD main 2>/dev/null
    ./oliva init "Adopt App" "${flag[@]}" >/dev/null 2>&1 || exit 1
    git add -A && { git diff --cached --quiet || git commit -qm "born"; } >/dev/null ) || return 1
  [[ -f "$dir/.oliva-app" ]] || return 1
  echo "$dir"
}
born_or_die() { born "$@" || { echo "!! could not make the app $1 at $2" >&2; exit 1; }; }
copy() { rm -rf "$WORK/$2"; cp -a "$1" "$WORK/$2"; echo "$WORK/$2"; }
commit_all() { git add -A && git commit -qm "$1" >/dev/null; }
# cross <dir>: the app's own sync.sh merges the test 1.14.0; old compose files in conflict are removed
# (`[LAYOUT]`), every other conflict takes Oliva's; the merge is committed. Stays on the sync branch.
cross() {
  ( cd "$1" && in_work
    scripts/oliva/sync.sh start > "$1.sync.log" 2>&1
    local f
    for f in $(git diff --name-only --diff-filter=U); do
      case "$f" in
        docker-compose*.yml) git rm -q "$f" ;;
        *) { git checkout -q --theirs -- "$f" 2>/dev/null && git add "$f"; } || git rm -q "$f" ;;
      esac
    done
    [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] && git commit -q --no-edit
    git cat-file -e HEAD:compose.base.yml ) || { echo "!! the crossing of $1 failed (log: $1.sync.log)" >&2; return 1; }
}
adopt() { ( cd "$1" && in_work && ./oliva init --adopt > "$1.adopt" 2>&1 ); }
# The dev config, x- extension fields dropped. Compared, never printed (the app's .env has real secrets).
devcfg() { ( cd "$1" && docker compose -p adoptapp --profile '*' config 2>/dev/null ) | sed "s#$1#<root>#g" \
  | awk '/^x-[a-z-]+:/ { s = 1; next } s && /^[^ ]/ { s = 0 } !s'; }
# A stop: rc != 0, the reason named, HEAD and the tree as before.
stopped() {   # stopped <dir> <needle> <head before> <status before> <rc>
  [[ "$5" != 0 ]] && grep -qF -- "$2" "$1.adopt" \
    && [[ "$(git -C "$1" rev-parse HEAD)" == "$3" && "$(git -C "$1" status --porcelain)" == "$4" ]]
}
# ins_after <file> <line, exact> <text>: insert <text> (may hold \n) after the first line equal to <line>.
ins_after() { awk -v l="$2" -v t="$3" '!d && $0 == l { print; n = split(t, a, "\\n"); for (i = 1; i <= n; i++) print a[i]; d = 1; next } 1' "$1" > "$1.t" && mv "$1.t" "$1"; }
# in_block <file> <service> <key line> <text>: insert <text> after <key line> inside the service's block.
in_block() { awk -v s="  $2:" -v k="$3" -v t="$4" '$0 == s { b = 1 } b && /^  [a-z][a-z0-9_-]*:$/ && $0 != s { b = 0 }
  b && !d && $0 == k { print; n = split(t, a, "\\n"); for (i = 1; i <= n; i++) print a[i]; d = 1; next } 1' "$1" > "$1.t" && mv "$1.t" "$1"; }

MAIL='
  mail:
    image: busybox:1.36
    restart: unless-stopped
    ports:
      - "8025:8025"
    networks:
      - app_network'
# The base app: born at 1.13.2 with three dev edits of the kinds adopt carries.
BASE="$(born_or_die base v1.13.2)" || exit 1
( cd "$BASE" && in_work
  in_block docker-compose.override.yml worker "    environment:" "      MAILER_DSN: smtp://mail:1025"
  ins_after docker-compose.override.yml '      - "${DB_PORT:-5432}:5432"' '      - "127.0.0.1:5439:5432"'
  printf '%s\n' "$MAIL" >> docker-compose.override.yml
  commit_all "dev edits" ) || exit 1
check "setup: the three edits are in the base app's old override" \
  'grep -q "MAILER_DSN: smtp://mail:1025" "$BASE/docker-compose.override.yml" && grep -q "5439:5432" "$BASE/docker-compose.override.yml" && grep -q "^  mail:" "$BASE/docker-compose.override.yml"'

echo "── A1 the edits carried to compose.override.yml, proven"
a="$(copy "$BASE" a1)"; cross "$a" || exit 1
pre_adopt="$(copy "$a" a1-pre)"
adopt "$a"; rc=$?
check "rc 0 (output: $a.adopt)" '[[ $rc == 0 ]]'
check "no docker-compose*.yml left" '! ls "$a"/docker-compose*.yml >/dev/null 2>&1'
# Changes to Oliva's services come from the resolved config: the ports item in its long form (published: "5439").
check "compose.override.yml holds the three edits" 'grep -q "MAILER_DSN: smtp://mail:1025" "$a/compose.override.yml" && grep -q "published: \"5439\"" "$a/compose.override.yml" && grep -q "^  mail:" "$a/compose.override.yml"'
check ".oliva-app records the layout" 'grep -qx "compose_layout=1.15.0" "$a/.oliva-app"'
check "the guard is green" '( cd "$a" && bash scripts/lib/compose-layout.sh 2>/dev/null )'
check "one commit, named" '[[ "$(git -C "$a" log -1 --format=%s)" == "init: adopt the 1.15.0 compose layout (Adopt App)" && -z "$(git -C "$a" status --porcelain)" ]]'
# The expected result, written by hand on the same crossed app: what an app would write following the guide.
exp="$(copy "$pre_adopt" a1-exp)"
( cd "$exp" && in_work && git rm -q docker-compose*.yml 2>/dev/null
  printf 'services:%s\n  worker:\n    environment:\n      MAILER_DSN: smtp://mail:1025\n  database:\n    ports:\n      - "127.0.0.1:5439:5432"\n' "$MAIL" > compose.override.yml
  bash -c "source scripts/lib/compose-files.sh && oliva_render_state" )   # since 1.15.0 an app renders its dev list
check "the dev config equals the hand-written expected one, values included" '[[ -n "$(devcfg "$a")" && "$(devcfg "$a")" == "$(devcfg "$exp")" ]]'
sed -i '/5439/d' "$exp/compose.override.yml"
check "💥 control: the expected file with one edit less differs" '[[ "$(devcfg "$a")" != "$(devcfg "$exp")" ]]'
h="$(git -C "$a" rev-parse HEAD)"; adopt "$a"; rc=$?
check "a second run: nothing to adopt, rc 0, nothing written" '[[ $rc == 0 && "$(git -C "$a" rev-parse HEAD)" == "$h" ]] && grep -q "nothing to adopt" "$a.adopt"'

echo "── A2 💥 what it cannot carry stops it, named, nothing written"
# name | edit before the crossing (in the old override) | edit after it | needle
A2=(
"remove|sed -i '/RABBITMQ_MANAGEMENT_PORT/d' docker-compose.override.yml||rabbitmq: this app removed ports"
"variable|sed -i 's#MAILER_DSN: smtp://mail:1025#MAILER_DSN: \${MAILER_DSN:-smtp://mail:1025}#' docker-compose.override.yml||carries a variable"
"anchor|sed -i 's/^services:\$/x-mail: \&mail\n  stop_grace_period: 3s\nservices:/; s/^  mail:\$/  mail:\n    <<: *mail/' docker-compose.override.yml||YAML anchor"
"family|in_block docker-compose.override.yml worker '    tty: true' '    stop_grace_period: 7s'||worker: this app changed stop_grace_period"
"prod-edit|printf '\n# the app edited this\n' >> docker-compose.prod.yml||docker-compose.prod.yml: this app had edited it"
"container-name|sed -i 's/^  mail:\$/  mail:\n    container_name: mail/' docker-compose.override.yml||container_name"
"compose-file||echo COMPOSE_FILE=compose.yaml >> .env|.env sets COMPOSE_FILE"
"leak||printf 'services:%s\n' \"\$MAIL\" > compose.app.yml|dev only before 1.14.0"
"oliva-file-after||in_block compose/gateway/dev.yml gateway '  gateway:' '    stop_grace_period: 3s'|compose/gateway/dev.yml differs from Oliva 1.14.0"
)
for spec in "${A2[@]}"; do
  IFS='|' read -r name pre post needle <<< "$spec"
  d="$(copy "$BASE" "a2-$name")"
  if [[ -n "$pre" ]]; then ( cd "$d" && in_work && eval "$pre" && commit_all "edit before the crossing" ) || { bad "$name: setup"; continue; }; fi
  cross "$d" || { bad "$name: the crossing"; continue; }
  if [[ -n "$post" ]]; then ( cd "$d" && in_work && eval "$post" && { git add -A; git diff --cached --quiet || git commit -qm "edit after the crossing"; } ) || { bad "$name: setup after"; continue; }; fi
  h="$(git -C "$d" rev-parse HEAD)"; st="$(git -C "$d" status --porcelain)"
  adopt "$d"; rc=$?
  check "$name: stopped, named, nothing written" 'stopped "$d" "$needle" "$h" "$st" "$rc"' || sed -n '1,6p' "$d.adopt" | sed 's/^/        /'
done
d="$(copy "$BASE" a2-merging)"
( cd "$d" && in_work && scripts/oliva/sync.sh start > "$d.sync.log" 2>&1 ); h="$(git -C "$d" rev-parse HEAD)"; st="$(git -C "$d" status --porcelain)"
adopt "$d"; rc=$?
check "a merge in progress: refused, named, nothing written" 'stopped "$d" "a merge is in progress" "$h" "$st" "$rc"'
d="$(copy "$pre_adopt" a2-dirty)"; echo "# dirty" >> "$d/compose.app.yml"; h="$(git -C "$d" rev-parse HEAD)"; st="$(git -C "$d" status --porcelain)"
adopt "$d"; rc=$?
check "a dirty tree: refused, nothing written" '[[ $rc != 0 && "$(git -C "$d" rev-parse HEAD)" == "$h" && "$(git -C "$d" status --porcelain)" == "$st" ]]'

echo "── A3 the manual path: a hand-written compose.override.yml is proven"
for v in good wrong; do
  d="$(copy "$WORK/a2-family" "a3-$v")"
  grace="    stop_grace_period: 7s\n"; [[ $v == wrong ]] && grace=""
  ( cd "$d" && in_work && git rm -q docker-compose*.yml 2>/dev/null
    printf "services:%s\n  worker:\n${grace}    environment:\n      MAILER_DSN: smtp://mail:1025\n  database:\n    ports:\n      - \"127.0.0.1:5439:5432\"\n" "$MAIL" > compose.override.yml
    commit_all "compose.override.yml by hand" )
  h="$(git -C "$d" rev-parse HEAD)"; st="$(git -C "$d" status --porcelain)"
  adopt "$d"; rc=$?
  if [[ $v == good ]]; then
    check "the right file: adopted, kept as written" '[[ $rc == 0 ]] && grep -q "keep      compose.override.yml" "$d.adopt" && grep -q "stop_grace_period: 7s" "$d/compose.override.yml"'
  else
    check "💥 a file without the change: the proof fails on it, nothing written" 'stopped "$d" "dev: services.worker.stop_grace_period" "$h" "$st" "$rc"'
  fi
done

echo "── A4 a refused commit"
d="$(copy "$pre_adopt" a4)"
printf '#!/bin/sh\nexit 1\n' > "$d/.git/hooks/pre-commit"; chmod +x "$d/.git/hooks/pre-commit"
h="$(git -C "$d" rev-parse HEAD)"; adopt "$d"; rc=$?
check "rc 1, said so, the result staged" '[[ $rc == 1 && "$(git -C "$d" rev-parse HEAD)" == "$h" ]] && grep -q "git refused the commit" "$d.adopt" && [[ -n "$(git -C "$d" diff --cached --name-only)" ]]'
git -C "$d" reset -q --hard HEAD
check "git reset --hard HEAD undoes it: the tree as before, no compose.override.yml" '[[ -z "$(git -C "$d" status --porcelain)" && ! -e "$d/compose.override.yml" ]] && ! grep -q compose_layout "$d/.oliva-app"'

echo "── A5 apps born on 1.14.0"
for kind in default custom; do
  d="$(born_or_die "a5-$kind" v1.14.0 "$kind")" || exit 1
  adopt "$d"; rc=$?
  check "$kind: marker, guard green, nothing to adopt" 'grep -qx "compose_layout=1.15.0" "$d/.oliva-app" && ( cd "$d" && bash scripts/lib/compose-layout.sh 2>/dev/null ) && [[ $rc == 0 ]] && grep -q "nothing to adopt" "$d.adopt"'
done

echo "── A6 a custom app born at 1.13.2 crosses"
d="$(born_or_die a6 v1.13.2 custom)" || exit 1
cross "$d" || exit 1; adopt "$d"; rc=$?
check "adopted, its compose/backend/dev.yml written, guard green" '[[ $rc == 0 && -f "$d/compose/backend/dev.yml" ]] && grep -q "compose/backend/dev.yml" "$d.adopt" && ( cd "$d" && bash scripts/lib/compose-layout.sh 2>/dev/null )'
check "split like a birth (R24): worker in dev.queue.yml, scheduler in dev.scheduler.yml, neither in dev.yml" 'grep -q "^  worker:" "$d/compose/backend/dev.queue.yml" && grep -q "^  scheduler:" "$d/compose/backend/dev.scheduler.yml" && ! grep -qE "^  (worker|scheduler):" "$d/compose/backend/dev.yml" && [[ ! -e "$d/compose/backend/dev.scheduler+database.yml" ]]'

echo "── A7 the guard, finding by finding"
g="$(copy "$a" a7)"
red_with() { ( cd "$g" && in_work && source scripts/lib/compose-layout.sh && ! compose_layout_guard && grep -qF -- "$1" <<< "${CL_ERR[*]}" ); }
green() { ( cd "$g" && source scripts/lib/compose-layout.sh && compose_layout_guard ); }
G=(
"an old file back after the adoption: no circular advice|touch docker-compose.override.yml|rm docker-compose.override.yml|back after this app adopted the new one"
"an old file before the adoption: init --adopt named|touch docker-compose.override.yml; sed -i '/^compose_layout=/d' .oliva-app|rm docker-compose.override.yml; git checkout -q -- .oliva-app|./oliva init --adopt carries what was yours in it"
"another old file|touch docker-compose.prod.yml|rm docker-compose.prod.yml|docker-compose.prod.yml is a file of the layout before 1.14.0"
"the marker missing|sed -i '/^compose_layout=/d' .oliva-app|git checkout -q -- .oliva-app|does not record the 1.15.0 compose layout"
"no .oliva-app|mv .oliva-app .oa|mv .oa .oliva-app|this app was never adopted"
"compose.app.yml missing|mv compose.app.yml ca|mv ca compose.app.yml|compose.app.yml is missing"
"compose/backend/dev.yml missing|mv compose/backend/dev.yml bd|mv bd compose/backend/dev.yml|compose/backend/dev.yml is missing"
"an Oliva file edited|echo '# mine' >> compose/backend/prod.yml|git checkout -q -- compose/backend/prod.yml|compose/backend/prod.yml differs from Oliva 1.14.0"
"COMPOSE_FILE in .env|echo 'export COMPOSE_FILE=x.yml' >> .env|sed -i '/COMPOSE_FILE/d' .env|.env sets COMPOSE_FILE"
)
check "green before" 'green'
for spec in "${G[@]}"; do
  IFS='|' read -r name break fix needle <<< "$spec"
  ( cd "$g" && in_work && eval "$break" )
  check "💥 $name: red, named" 'red_with "$needle"'
  ( cd "$g" && in_work && eval "$fix" )
  check "$name undone: green" 'green'
done
c="$(copy "$WORK/a5-custom" a7-custom)"
echo '# mine' >> "$c/compose/backend/dev.yml"
check "custom: its own compose/backend/dev.yml edited, green" '( cd "$c" && source scripts/lib/compose-layout.sh && compose_layout_guard )'
echo '# mine' >> "$c/compose/gateway/dev.yml"
check "💥 custom: the same edit in compose/gateway/dev.yml, red" '( cd "$c" && source scripts/lib/compose-layout.sh && ! compose_layout_guard && grep -qF "compose/gateway/dev.yml differs" <<< "${CL_ERR[*]}" )'

echo "── A8 where the guard speaks"
r="$(copy "$a" a8-red)"; touch "$r/docker-compose.override.yml"
only_layout="$(grep -oE '^(step|step_default) +[a-z-]+|^step_present +[a-z]+ +[a-z-]+' "$r/scripts/oliva/verify.sh" | awk '$NF != "compose-layout" { printf "%s ", $NF }')ci-build conformance mercure"
out="$( cd "$r" && OLIVA_VERIFY_SKIP="$only_layout" scripts/oliva/verify.sh 2>&1 )"; rc=$?
check "verify on a red app: step compose-layout FAILs, naming the file, rc 1" '[[ $rc == 1 ]] && grep -q "FAIL  compose-layout" <<< "$out" && grep -q "docker-compose.override.yml is a file of the layout" <<< "$out"'
out="$( cd "$a" && OLIVA_VERIFY_SKIP="$only_layout" scripts/oliva/verify.sh 2>&1 )"; rc=$?
check "verify on the adopted app: PASS  compose-layout, rc 0" '[[ $rc == 0 ]] && grep -q "PASS  compose-layout" <<< "$out"'
out="$( cd "$r" && ./oliva doctor 2>&1 )"
check "doctor: its section names the finding" 'sed -n "/── compose layout ──/,/── /p" <<< "$out" | grep -q "!! docker-compose.override.yml is a file of the layout"'
out="$( cd "$a" && ./oliva doctor 2>&1 )"
check "doctor on the adopted app: on the layout" 'sed -n "/── compose layout ──/,/── /p" <<< "$out" | grep -q "on the 1.15.0 compose layout"'
for s in deploy.sh deploy-staging.sh; do
  out="$( cd "$r" && in_work && SKIP_PULL=1 timeout 300 "scripts/$s" 2>&1 )"; rc=$?
  check "$s on a red app: aborted at the compose layout, before the env check" '[[ $rc != 0 ]] && grep -q ">> compose layout" <<< "$out" && grep -q "DEPLOY ABORTED" <<< "$out" && ! grep -q ">> env check" <<< "$out"'
done

echo "── A9 the 1.14.0 sync.sh speaks of the layout"
d="$(copy "$BASE" a9)"
( cd "$d" && in_work && git fetch -q oliva-upstream && git checkout -q oliva-upstream/release -- oliva scripts/oliva scripts/lib && commit_all "tooling first"
  scripts/oliva/sync.sh start > "$d.sync.log" 2>&1 )
# git pairs the old override with a new file or not (N8): the label lands on one or the other.
check "the conflict from the old override: labelled [LAYOUT], init --adopt named" 'grep -qE "\[LAYOUT\] (docker-compose.override.yml|compose/[a-z]+/dev.yml)" "$d.sync.log" && grep -q "after the merge commit, ./oliva init --adopt" "$d.sync.log"'
check "the closing line names init --adopt, before verify" 'grep -q "this merge brings the 1.15.0 compose layout: once the merge is committed, here, before verify: ./oliva init --adopt" "$d.sync.log"'

echo "── A10 compose.app.yml is the app's: a later sync keeps it"
d="$(copy "$a" a10)"
( cd "$d" && in_work && printf 'services:\n  pdf:\n    image: busybox:1.36\n' > compose.app.yml && commit_all "a layer of my own" )
( cd "$UP" && in_work && git worktree add -q -b next "$WORK/up-next" release && cd "$WORK/up-next" && in_work \
  && sed -i '1s/^/# the template, reworded\n/' compose.app.yml && echo 1.14.1 > OLIVA_VERSION && commit_all "1.14.1 (test)" ) || exit 1
( cd "$d" && in_work && git fetch -q oliva-upstream next && scripts/oliva/sync.sh start oliva-upstream/next > "$d.sync.log" 2>&1 )
check "the sync says it kept it, and it is the app's" 'grep -q "\[YOURS\]  compose.app.yml" "$d.sync.log" && grep -q "^  pdf:" "$d/compose.app.yml" && ! grep -q "reworded" "$d/compose.app.yml"'

echo "── A11 Oliva's own repository"
o="$WORK/self"; git clone -q "$SRC" "$o" && ( cd "$o" && in_work && git remote add oliva-upstream "$UP" && git fetch -q oliva-upstream
  ( cd "$SRC" && git diff HEAD --binary ) | git apply --whitespace=nowarn 2>/dev/null
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$o" ) )
out="$( cd "$o" && ./oliva init --adopt 2>&1 )"; rc=$?
check "--adopt refused, naming Oliva's repository" '[[ $rc != 0 ]] && grep -q "this is Oliva'"'"'s own repository" <<< "$out"'

echo
if (( FAILS )); then echo "adopt-layout: $FAILS FAILED (work dir: $WORK)"; exit 1; fi
echo "adopt-layout: all passed"
