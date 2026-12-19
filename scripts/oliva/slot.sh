#!/usr/bin/env bash
#
# ./oliva slot: an app's slots after birth (scaffolding phase F, OS15; runbook E-official-services-runbook.md).
#
#   ./oliva slot                          every slot, its state, what it means, the states it can move to
#   ./oliva slot <slot> <state> [--yes]   move queue, realtime, scheduler or frontend between default and absent
#
# A move prints what it will do and asks; with no terminal (an agent, a script) it needs --yes. It is judged by the
# same checks verify and the deploys run (the slot combination, the compose layout, the queue, realtime and cron
# guards): the change is made in the tree, checked, and undone if any of them is red, so nothing half-done stays.
# A move is one commit of its own. The backend and the database are chosen at birth; the gateway is always there.
set -euo pipefail
cd "$(dirname "$0")/../.."
source scripts/oliva/lib.sh
# shellcheck source=scripts/lib/slot-state.sh
source scripts/lib/slot-state.sh         # the marker's one reader (A2: a file that calls it loads it)
# shellcheck source=scripts/lib/backend-slot.sh
source scripts/lib/backend-slot.sh       # the contract card: what the app uses of its backend
# shellcheck source=scripts/lib/compose-layout.sh
source scripts/lib/compose-layout.sh     # compose_layout_guard (and compose-files.sh: oliva_render_state)
source scripts/oliva/birth-lib.sh        # render, custom_backend_dev_part: what a birth writes, written the same way
# The guards verify and the deploys run on a slot's use (a move to absent is judged by them).
source scripts/lib/env-check.sh
source scripts/lib/queue-guard.sh
source scripts/lib/cron-guard.sh

# The slots this command moves after birth, and the two states it moves them between.
MOVABLE="queue realtime scheduler frontend"

meaning() {   # meaning <slot> <state> → one line
  case "$1:$2" in
    backend:default)   echo "Oliva's backend: Symfony on FrankenPHP" ;;
    backend:custom)    echo "your own backend (backend/), held to docs/oliva/backend-contract.md" ;;
    backend:absent)    echo "no backend: the gateway answers /api and /health with 404" ;;
    frontend:default)  echo "Oliva's frontend: Vite (frontend/), behind the gateway" ;;
    frontend:absent)   echo "no frontend: the gateway answers / with 404" ;;
    database:default)  echo "PostgreSQL with pgvector, the app's data" ;;
    database:absent)   echo "no database" ;;
    queue:default)     echo "RabbitMQ and the worker (profile queues)" ;;
    queue:absent)      echo "no broker, no worker: messages are handled synchronously" ;;
    realtime:default)  echo "the Mercure hub (profile realtime; its relay: realtime-relay)" ;;
    realtime:absent)   echo "no hub: /.well-known/mercure answers 404" ;;
    scheduler:default) echo "supercronic, running backend/scheduler/crontab (profile cron)" ;;
    scheduler:absent)  echo "no scheduler: backend/scheduler/crontab is not run" ;;
    gateway:default)   echo "Caddy, the stack's one HTTP entry" ;;
    backend:*)         echo "an official backend of Oliva's, copied into backend/ and updated by each sync" ;;
    *)                 echo "the $2 $1" ;;
  esac
}

# The profile a present opt-in slot runs under, and whether .env turns it on.
slot_profile() { case "$1" in queue) echo queues ;; realtime) echo realtime ;; scheduler) echo cron ;; esac; }
env_profiles() { [[ -f .env ]] && sed -n 's/^[[:space:]]*COMPOSE_PROFILES=//p' .env | sed -n '$p' | tr -d "\"' " || true; }

# fixed <slot> → why this slot does not move after birth (empty: it moves).
fixed() {
  case "$1" in
    backend)  echo "the backend is chosen at birth: another backend is other code, owning the app's data. A new app: ./oliva init \"Name\" --backend=<default|$(_ss_kinds backend | sed 's/$/|/' | tr -d '\n')custom|absent>" ;;
    database) echo "the database is chosen at birth: it holds the app's data, and Oliva does not create or drop one under a running app. A new app: ./oliva init \"Name\" --database=<default|absent>" ;;
    gateway)  echo "every request enters through the gateway: it is always there" ;;
  esac
}

cmd_list() {
  local s st prof profs note to
  profs=",$(env_profiles),"
  printf '%-10s %-8s %s\n' slot state "what it means"
  while IFS='=' read -r s st; do
    note=""
    prof="$(slot_profile "$s")"
    if [[ -n "$prof" && "$st" != absent ]]; then
      [[ "$profs" == *",$prof,"* ]] && note="  [on in .env]" || note="  [off: add $prof to COMPOSE_PROFILES in .env to run it]"
    fi
    printf '%-10s %-8s %s%s\n' "$s" "$st" "$(meaning "$s" "$st")" "$note"
    if [[ " $MOVABLE " == *" $s "* ]]; then
      [[ "$st" == absent ]] && to=default || to=absent
      printf '%-10s %-8s → %s: ./oliva slot %s %s\n' "" "" "$to" "$s" "$to"
    else
      printf '%-10s %-8s → stays: %s\n' "" "" "$(fixed "$s")"
    fi
  done < <(oliva_states)
}

# require_tag → the tag of this checkout's Oliva version, as a commit here; never the tree nor release's tip (R17).
require_tag() {
  local v; v="$(local_oliva_version)"
  git rev-parse -q --verify "refs/tags/v$v^{commit}" >/dev/null && { echo "v$v"; return 0; }
  die "v$v (this app's Oliva version) is not in this repository: a slot is brought back exactly as Oliva $v ships it, from that tag, never from the tree or release's tip. Bring it, then run this again:
  git fetch $OLIVA_REMOTE tag v$v --no-tags
Nothing was changed."
}

# confirm <yes> → 0 to go on. A terminal is asked; anything else needs --yes (an agent never answers a prompt).
confirm() {
  (( $1 )) && return 0
  if [[ -t 0 ]]; then
    local a; read -r -p "Do it? [y/N] " a || a=""
    [[ "$a" == [yYsS]* ]] && return 0
    return 1
  fi
  warn "no terminal to ask: run it again with --yes to do what is listed above."
  return 1
}

# ── a move: made in the tree, judged by the checks verify runs, undone whole when one is red ─────────────────────
require_pristine() {
  [[ ! -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] || die "a merge is in progress: finish it first. Nothing was changed."
  [[ -z "$(git status --porcelain)" ]] \
    || die "the tree has changes (git status): commit or stash them first. A move is one commit of its own, and is undone whole when a check is red. Nothing was changed."
}
# The tree was clean (require_pristine): this removes only what the move wrote. Ignored files (.env) are never touched.
undo() { git reset -q --hard HEAD; git clean -fdq; }
refuse() { undo; die "$* Nothing was changed."; }

# _match <path> <pattern>: the pattern names the path, a directory above it, or matches it as a glob (slot-absent-paths.txt).
_match() {
  [[ "$1" == "$2" || "$1" == "$2"/* ]] && return 0
  # shellcheck disable=SC2053   # the pattern is a glob on purpose
  [[ "$1" == $2 || "$1" == $2/* ]]
}
# in_slots <path> <slot>…: the path is one of those slots' files.
in_slots() {
  local p="$1" s pat; shift
  for s in "$@"; do
    while IFS= read -r pat; do [[ -n "$pat" ]] && _match "$p" "$pat" && return 0; done < <(oliva_absent_paths "$s")
  done
  return 1
}
other_absent() { oliva_states | sed -n 's/=absent$//p' | awk -v s="$1" '$0 != s'; }
# An app born with --demo keeps the live demo (its controller); one born without has the starter pages.
demo_app() { [[ -f backend/src/Controller/LiveController.php ]]; }
STARTER="frontend/index.html frontend/src/main.js frontend/src/style.css"

# services: what the dev stack defines with every profile, one per line (empty without docker or .env).
services() { docker compose --profile '*' config --services 2>/dev/null | LC_ALL=C sort || true; }

# The profiles a present slot runs under (the realtime relay: under Oliva's default backend, which publishes through the bus).
slot_profiles() {
  case "$1" in
    queue) echo queues ;; scheduler) echo cron ;;
    realtime) echo realtime; backend_can publishes-through-database && echo realtime-relay ;;
  esac
  return 0
}
profiles_add() {   # profiles_add <profile>… into .env's COMPOSE_PROFILES (the same edit init makes)
  local prof current
  [[ -f .env ]] || return 0
  for prof in "$@"; do
    current="$(env_profiles)"
    [[ ",$current," == *",$prof,"* ]] && continue
    if grep -qE '^COMPOSE_PROFILES=' .env; then
      sed -i -E "s/^(COMPOSE_PROFILES=)(.*)$/\1\2,${prof}/; s/^(COMPOSE_PROFILES=),/\1/" .env
    else
      printf 'COMPOSE_PROFILES=%s\n' "$prof" >> .env
    fi
  done
}

profiles_remove() {   # profiles_remove <profile>… from .env's COMPOSE_PROFILES
  local cur p keep=() out
  [[ -f .env ]] && grep -qE '^COMPOSE_PROFILES=' .env || return 0
  cur="$(env_profiles)"
  IFS=, read -ra cur <<< "$cur"
  for p in "${cur[@]}"; do [[ -n "$p" && " $* " != *" $p "* ]] && keep+=("$p"); done
  out="$(IFS=,; echo "${keep[*]}")"
  sed -i -E "s/^COMPOSE_PROFILES=.*/COMPOSE_PROFILES=${out}/" .env
}
volumes() { docker compose --profile '*' config --volumes 2>/dev/null | LC_ALL=C sort || true; }
project() { docker compose config 2>/dev/null | sed -n 's/^name: //p' || true; }

# marker_in_birth_order: the slot lines in the data's order, compose_layout last, as ./oliva init writes them (a moved
# app's marker is then the marker of an app born that way). Through the one writer: unset, then set again.
marker_in_birth_order() {
  local s v layout
  local -a lines=()
  while IFS= read -r s; do v="$(oliva_marker_get "$s")" || return 1; [[ -n "$v" ]] && lines+=("$s=$v"); done < <(_ss_slots | awk '{ print $1 }')
  layout="$(oliva_marker_get compose_layout)" || return 1
  for v in "${lines[@]}"; do oliva_marker_unset "${v%%=*}" || return 1; done
  [[ -z "$layout" ]] || oliva_marker_unset compose_layout || return 1
  for v in "${lines[@]}"; do oliva_marker_set "${v%%=*}" "${v#*=}" || return 1; done
  [[ -z "$layout" ]] || oliva_marker_set compose_layout "$layout"
}
# profiles_without <profile>…: .env's COMPOSE_PROFILES without them (what the move leaves).
profiles_without() {
  local cur p keep=()
  IFS=, read -ra cur <<< "$(env_profiles)"
  for p in "${cur[@]}"; do [[ -n "$p" && " $* " != *" $p "* ]] && keep+=("$p"); done
  (IFS=,; echo "${keep[*]}")
}

# slot_vars <slot>: the variables Oliva's and the app's manifests give the slot.
slot_vars() { cat scripts/oliva/env.manifest env.manifest 2>/dev/null | awk -v s="$1" '!/^[[:space:]]*#/ && $2 == s { print $1 }' | paste -sd' ' || true; }

# judge: the checks verify runs first, on the tree as the move left it.
# A refusal that was there before the move is not the move's: two slots the backend does not use leave one at a time,
# and each would be refused for the other. STATES_BEFORE: the refusals before it (cmd_move).
states_refusals() { oliva_states_check 2>&1 >/dev/null | grep '^!!' || true; }
judge() {
  local after new
  if ! oliva_states_check >/dev/null 2>&1; then   # reader-error-shown: printed below
    after="$(states_refusals)"
    new="$(grep -vxF -- "$STATES_BEFORE" <<< "$after" || true)"
    if [[ -z "$after" || -z "$STATES_BEFORE" || -n "$new" ]]; then
      oliva_states_check || true
      refuse "with $1, .oliva-app would describe a combination Oliva does not run (above)."
    fi
    warn "red before this move and still red after it (verify and the deploys stop on it until it is done):"
    sed 's/^!! /     /' <<< "$after" >&2
  fi
  if ! compose_layout_guard; then
    local e; for e in "${CL_ERR[@]}"; do warn "compose-layout: $e"; done
    refuse "with $1, the compose layout would be red (above): this is a bug in Oliva's slot data or in this command; report it."
  fi
}

# templates <tag>: $tag's own templates (never this tree's) in TPL, and the app's name, for what init renders.
templates() {
  [[ -n "${TPL_DIR:-}" ]] && return 0
  TPL_DIR="$(mktemp -d)"; trap 'rm -rf "$TPL_DIR"' EXIT
  git archive "$1" scripts/oliva/templates | tar -x -C "$TPL_DIR" || refuse "could not read $1's templates (above)."
  TPL="$TPL_DIR/scripts/oliva/templates"; name="$(oliva_marker_get name)"
}

# born_list <slot> <tag>: the slot's files as a birth with it at <tag> gives them, given the app's other states. One line
# each, tab-separated: `tag <path>` (the file as $tag has it), `render <template> <path>` (what init renders: the starter
# pages), `custom <part> <path>` (a custom backend's dev file for the slot), `kind <source in $tag> <path>` (an official
# backend's file for the slot, from its kind at $tag).
born_list() {
  local slot="$1" tag="$2" f custom=0 k; k="$(oliva_kind backend)" || return 1
  local -a others=()
  mapfile -t others < <(other_absent "$slot")
  [[ "$(oliva_state backend)" == custom ]] && custom=1
  while IFS= read -r f; do
    in_slots "$f" "$slot" || continue
    # A file of a slot still left out (compose/joints/scheduler+database with the database absent). Not reachable in 1.15.0
    # (a custom backend needs a database, C4; no backend takes the scheduler with it, C3); kept for the kinds (1.16.0).
    (( ${#others[@]} )) && in_slots "$f" "${others[@]}" && continue
    # The default's dev files: not a custom backend's nor an official kind's.
    if (( custom )) || [[ -n "$k" ]]; then [[ "$f" == compose/backend/dev.* ]] && continue; fi
    if [[ "$slot" == frontend ]] && ! demo_app; then
      [[ "$f" == frontend/src/js/live.js || " $STARTER " == *" $f "* ]] && continue   # no demo: the starter pages
    fi
    printf 'tag\t%s\n' "$f"
  done < <(git ls-tree -r --name-only "$tag")
  if [[ -n "$k" ]]; then
    local src="scripts/oliva/kinds/backend/$k/files/"
    while IFS= read -r f; do
      f="${f#"$src"}"
      in_slots "$f" "$slot" || continue
      (( ${#others[@]} )) && in_slots "$f" "${others[@]}" && continue
      printf 'kind\t%s\t%s\n' "$src$f" "$f"
    done < <(git ls-tree -r --name-only "$tag" -- "$src")
  fi
  if (( custom )); then
    case "$slot" in
      queue) printf 'custom\t.queue\tcompose/backend/dev.queue.yml\n' ;;
      scheduler) printf 'custom\t.scheduler\tcompose/backend/dev.scheduler.yml\n' ;;
    esac
  fi
  if [[ "$slot" == frontend ]] && ! demo_app; then
    printf 'render\tfrontend/index.html.tpl\tfrontend/index.html\nrender\tfrontend/main.js.tpl\tfrontend/src/main.js\nrender\tfrontend/style.css.tpl\tfrontend/src/style.css\n'
  fi
  return 0
}

# born_write <kind> <source> <path> <tag> [<destination>]: one line of born_list, written to <destination> (default: <path>).
born_write() {
  local dst="${5:-$3}"
  case "$1" in
    tag) mkdir -p "$(dirname "$dst")" && git show "$4:$3" > "$dst" ;;
    kind) mkdir -p "$(dirname "$dst")" && git show "$4:$2" > "$dst" ;;
    render) render "$TPL/$2" "$dst" ;;
    custom) custom_backend_dev_part "$2" "$dst" ;;
  esac
}

# materialize <slot> <tag>: the slot's files, written as born_list says.
materialize() {
  local slot="$1" tag="$2" list kind src path
  list="$(born_list "$slot" "$tag")"
  grep -q . <<< "$list" || refuse "$tag holds no file of the $slot slot (scripts/oliva/slot-absent-paths.txt): this is a bug in Oliva; report it."
  templates "$tag"
  while IFS=$'\t' read -r kind src path; do
    if [[ "$kind" == tag ]]; then
      git checkout -q "$tag" -- "$src" || refuse "could not take $src from $tag (above)."    # its mode too
    else
      born_write "$kind" "$src" "$path" "$tag" || refuse "could not write $path (above)."
    fi
  done <<< "$list"
}

# kind_shipped <path> <tag> <blob>: an app that made an official kind its own (backend=custom) still has that kind's dev
# files as Oliva shipped them: not its own work.
kind_shipped() {
  local k
  slot_owned_by_app backend || return 1
  for k in $(_ss_kinds backend); do
    [[ "$(git rev-parse -q --verify "$2:scripts/oliva/kinds/backend/$k/files/$1" 2>/dev/null)" == "$3" ]] && return 0
  done
  return 1
}

# app_changes <slot> <tag>: the slot's tracked files that differ from what a birth with it gives (edited), or that a birth
# does not have (added). One line each: `edited <path>` / `added <path>`.
app_changes() {
  local slot="$1" tag="$2" list kind src path want have tmp
  local -A born=()
  list="$(born_list "$slot" "$tag")"
  templates "$tag"; tmp="$(mktemp)"
  while IFS=$'\t' read -r kind src path; do
    [[ -n "$kind" ]] || continue
    if [[ "$kind" == tag ]]; then path="$src"; born[$path]="$(git rev-parse "$tag:$src")"
    else born_write "$kind" "$src" "$path" "$tag" "$tmp" && born[$path]="$(git hash-object "$tmp")"; fi
  done <<< "$list"
  rm -f "$tmp"
  while IFS= read -r path; do
    in_slots "$path" "$slot" || continue
    have="$(git rev-parse "HEAD:$path")"; want="${born[$path]:-}"
    if [[ "$have" != "$want" ]] && kind_shipped "$path" "$tag" "$have"; then continue; fi
    if [[ -z "$want" ]]; then echo "added $path"; elif [[ "$have" != "$want" ]]; then echo "edited $path"; fi
  done < <(git ls-files)
  return 0
}

to_default() {
  local slot="$1" tag="$2" yes="$3" before after added profs vars
  require_pristine
  before="$(services)"
  materialize "$slot" "$tag"
  oliva_marker_unset "$slot" && marker_in_birth_order || refuse "could not write .oliva-app (above)."
  oliva_render_state || refuse "could not render compose.state.yml (above)."
  judge "$slot=default"
  after="$(services)"
  added="$(comm -13 <(echo "$before") <(echo "$after") | paste -sd' ')"
  profs="$(slot_profiles "$slot" | paste -sd' ')"; vars="$(slot_vars "$slot")"
  info "$slot: absent → default, as an app born with it on Oliva $(local_oliva_version) ($tag):"
  git add -A
  echo "   files     $(git diff --cached --name-only | awk -F/ '{ print ($2 == "" ? $1 : $1 "/" ($3 == "" ? $2 : $2 "/…")) }' | LC_ALL=C sort -u | paste -sd' ')  ($(git diff --cached --name-only | wc -l) files)"
  echo "   marker    .oliva-app: the line $slot=absent removed (a slot at default has no line)"
  echo "   compose   compose.state.yml rendered again${added:+; new services: $added}"
  [[ -n "$vars" ]] && echo "   .env      ./oliva env init generates what is missing of: $vars (and in .env.staging, where it exists)"
  [[ -n "$profs" ]] && echo "   profile   COMPOSE_PROFILES in .env gets: $profs"
  [[ "$slot" == realtime ]] && echo "   README    yours, not edited: an app born with the hub lists it in its table (| Mercure hub | http://localhost/.well-known/mercure |)"
  echo "   commit    slot: $slot default"
  confirm "$yes" || refuse "not done."
  git commit -qm "slot: $slot default (Oliva $(local_oliva_version))" || refuse "the commit failed (above)."
  if [[ -f .env ]]; then
    scripts/oliva/env.sh init || warn "env init failed (above): run ./oliva env init before starting the stack."
    # shellcheck disable=SC2086  # one word per profile
    [[ -z "$profs" ]] || { profiles_add $profs; info "profiles on in .env: $(env_profiles)"; }
  else
    warn "no .env here: ./oliva env init creates it$( [[ -n "$profs" ]] && echo ", then add $profs to COMPOSE_PROFILES")."
  fi
  info "$slot is back. Next: docker compose up -d --wait. On each host: git pull, ./oliva env init$( [[ -n "$profs" ]] && echo ", COMPOSE_PROFILES with $profs") in its .env, then its deploy."
}

# The card of a custom or an official backend, for the slots it declares. Under an official one kind.txt says what it
# can do and the card what this app uses (OS22): the card decides whether a slot can go.
card_decl() { case "$1" in queue) echo "Uses queues" ;; realtime) echo "Publishes realtime" ;; scheduler) echo "Runs scheduled tasks" ;; esac; }
card_says() { oliva_card_read 2>/dev/null | awk -F'\t' -v d="$1" '$1 == "decl" && $2 == d { print $3 }' || true; }   # empty: unreadable
card_cap() { case "$1" in queue) echo supports-queue ;; realtime) echo supports-realtime ;; scheduler) echo supports-scheduler ;; esac; }

# slot_guard <slot>: the check verify and the deploys run on that slot's use, on the dev stack as the tree is now.
slot_guard() {
  local -a dev
  oliva_compose dev || return 1; dev=("${OLIVA_COMPOSE[@]}")
  case "$1" in
    queue) queue_guard "${dev[@]}" ;;
    realtime) realtime_guard "${dev[@]}" ;;
    scheduler) cron_absent_guard ;;
    *) return 0 ;;
  esac
}

to_absent() {
  local slot="$1" tag="$2" yes="$3" changes n said decl before after gone vbefore vafter vgone proj profs left c v
  require_pristine
  [[ -f .env ]] || die "no .env here: the checks that judge this move read the stack it defines. ./oliva env init, then run this again. Nothing was changed."
  # 1. The app's own work in the slot's files: never removed by a command.
  changes="$(app_changes "$slot" "$tag")"
  if [[ -n "$changes" ]]; then
    n="$(grep -c . <<< "$changes")"
    warn "the $slot slot's files hold this app's own work ($n, compared with what Oliva $(local_oliva_version) gives an app born with it):"
    sed -n '1,15p' <<< "$changes" | sed 's/^/     /' >&2
    (( n > 15 )) && warn "     … and $((n - 15)) more"
    die "$slot stays default: move what is yours out of those paths first (or keep the slot). Nothing was changed."
  fi
  # 2. A backend whose card says this app uses the slot.
  decl="$(card_decl "$slot")"
  if [[ -n "$decl" ]] && slot_tested_from_outside backend; then
    said="$(card_says "$decl")"
    case "$said" in
      no) ;;
      yes)
        if [[ -n "$(oliva_kind backend)" ]] && ! backend_can "$(card_cap "$slot")"; then
          die "$slot stays default: backend/CONTRACT.md says '$decl: yes', and the $(oliva_state backend) backend cannot (its kind.txt): answer 'no' there, commit, and run this again. Nothing was changed."
        fi
        die "$slot stays default: backend/CONTRACT.md says '$decl: yes': your backend uses it. Answer 'no' there first if it does not. Nothing was changed." ;;
      *) die "$slot stays default: backend/CONTRACT.md says '$decl: pending (or cannot be read)': answer it first. Nothing was changed." ;;
    esac
  fi
  before="$(services)"; vbefore="$(volumes)"; proj="$(project)"
  # 3. The move, in the tree.
  local -a files=()
  while IFS= read -r -d '' c; do in_slots "$c" "$slot" && files+=("$c"); done < <(git ls-files -z)
  (( ${#files[@]} )) || refuse "this app has no file of the $slot slot to remove (scripts/oliva/slot-absent-paths.txt): this is a bug in Oliva; report it."
  git rm -q -- "${files[@]}" || refuse "could not remove the $slot slot's files (above)."
  oliva_marker_set "$slot" absent && marker_in_birth_order || refuse "could not write .oliva-app (above)."
  oliva_render_state || refuse "could not render compose.state.yml (above)."
  judge "$slot=absent"
  # 4. The use of the slot, as verify and the deploys judge it, on the stack as it would be.
  # The stack as it would be: its profiles in .env taken out too (the realtime relay without its hub is red, rightly so
  # before the move, not after it).
  profs="$(slot_profiles "$slot" | paste -sd' ')"
  # shellcheck disable=SC2086  # one word per profile
  COMPOSE_PROFILES="$(profiles_without $profs)" slot_guard "$slot" \
    || refuse "$slot stays default: with it absent, the check above would be red (this app uses it)."
  after="$(services)"; vafter="$(volumes)"
  gone="$(comm -23 <(echo "$before") <(echo "$after") | paste -sd' ')"
  vgone="$(comm -23 <(echo "$vbefore") <(echo "$vafter") | paste -sd' ')"
  info "$slot: default → absent, as an app born without it on Oliva $(local_oliva_version):"
  git add -A
  echo "   files     removed: $(git diff --cached --name-only --diff-filter=D | awk -F/ '{ print ($2 == "" ? $1 : $1 "/" ($3 == "" ? $2 : $2 "/…")) }' | LC_ALL=C sort -u | paste -sd' ')  ($(git diff --cached --name-only --diff-filter=D | wc -l) files)"
  echo "   marker    .oliva-app: $slot=absent"
  echo "   compose   compose.state.yml rendered again${gone:+; services gone: $gone}"
  [[ -n "$gone" ]] && echo "   stop      this stack's containers of: $gone (stopped and removed; nothing else is touched)"
  [[ -n "$profs" ]] && echo "   profile   COMPOSE_PROFILES in .env loses: $profs"
  [[ -n "$vgone" ]] && echo "   volumes   kept, never deleted by this command: $vgone (said again below, with how to delete them)"
  [[ "$slot" == realtime ]] && echo "   README    yours, not edited: an app born without the hub has no '| Mercure hub |' row in its table"
  echo "   commit    slot: $slot absent"
  confirm "$yes" || refuse "not done."
  git commit -qm "slot: $slot absent (Oliva $(local_oliva_version))" || refuse "the commit failed (above)."
  # N15: what Compose would leave running under a plain `up -d` (an orphan) is stopped and removed here.
  if [[ -n "$gone" && -n "$proj" ]]; then
    for v in $gone; do
      c="$(docker ps -aq --filter "label=com.docker.compose.project=$proj" --filter "label=com.docker.compose.service=$v" 2>/dev/null || true)"
      [[ -z "$c" ]] && continue
      # shellcheck disable=SC2086  # container ids, one word each
      docker rm -f $c >/dev/null && echo "   stopped   $v ($proj)" || warn "could not remove the $v container (above): docker compose down --remove-orphans does it."
    done
  fi
  # shellcheck disable=SC2086  # one word per profile
  [[ -z "$profs" ]] || { profiles_remove $profs; info "profiles on in .env: $(env_profiles | grep . || echo '(none)')"; }
  for v in $vgone; do
    [[ -n "$proj" ]] && [[ -n "$(docker volume ls -q --filter "name=^${proj}_${v}\$" 2>/dev/null || true)" ]] \
      && echo "   kept      volume ${proj}_${v} (its data). To delete it: docker volume rm ${proj}_${v}"
  done
  local -a pats=(); mapfile -t pats < <(oliva_absent_paths "$slot")
  left="$(git ls-files --others --ignored --exclude-standard --directory -- "${pats[@]}" | paste -sd' ' || true)"
  [[ -z "$left" ]] || echo "   left      on disk, ignored by git (generated): $left. Delete them if you want: rm -rf $left"
  info "$slot is absent. On each host: git pull, then its deploy (it removes the containers no stack defines any more)$( [[ -n "$profs" ]] && echo "; take $profs out of COMPOSE_PROFILES in its .env")."
}

cmd_move() {
  local slot="$1" to="$2" yes="$3" from why
  _ss_slots | awk -v s="$slot" '$1 == s { f = 1 } END { exit !f }' \
    || die "\"$slot\" is not a slot. The slots: $(_ss_slots | awk '{ print $1 }' | paste -sd' ')."
  from="$(oliva_state "$slot")" || die "fix .oliva-app first (above)."
  why="$(fixed "$slot")"
  [[ -z "$why" ]] || die "$slot stays $from: $why. Nothing was changed."
  case "$to" in
    default|absent) ;;
    *) die "$slot=$to: after birth, ./oliva slot moves $slot between default and absent only. Nothing was changed." ;;
  esac
  if [[ "$from" == "$to" ]]; then info "$slot is already $to: nothing to do."; return 0; fi
  [[ "$from" == default || "$from" == absent ]] || die "$slot is $from: ./oliva slot moves it between default and absent only. Nothing was changed."
  local tag; tag="$(require_tag)" || exit 1
  STATES_BEFORE="$(states_refusals)"
  compose_layout_guard || { local e; for e in "${CL_ERR[@]}"; do warn "compose-layout: $e"; done; die "the compose layout is red already (above): fix it first, a move is judged by it. Nothing was changed."; }
  case "$to" in
    default) to_default "$slot" "$tag" "$yes" ;;
    absent) to_absent "$slot" "$tag" "$yes" ;;
  esac
}

# ── main ─────────────────────────────────────────────────────────────────────────────────────────────────────────
is_app || die "no .oliva-app here: slots belong to an app (Oliva's own repository runs every slot)."
# The marker must be readable. Whether its combination runs is judged after a move (judge), not before: a move is
# how an app out of a valid combination gets back into one (a custom card answering 'Uses queues: no').
oliva_marker_check || die "fix .oliva-app first (above): every slot is read from it."
args=(); yes=0
for a in "$@"; do
  case "$a" in
    --yes|-y) yes=1 ;;
    -h|--help) sed -n '3,12p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) die "unknown option: $a (./oliva slot --help)" ;;
    *) args+=("$a") ;;
  esac
done
case "${#args[@]}" in
  0) (( yes )) && die "--yes goes with a move: ./oliva slot <slot> <state> --yes"
     cmd_list
     oliva_states_check >/dev/null || { warn "this combination is one Oliva does not run (above): verify, doctor and the deploys stop on it."; exit 1; } ;;
  2) cmd_move "${args[0]}" "${args[1]}" "$yes" ;;
  *) die "usage: ./oliva slot   or   ./oliva slot <slot> <default|absent> [--yes]" ;;
esac
