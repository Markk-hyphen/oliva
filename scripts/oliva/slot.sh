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
source scripts/lib/slot-state.sh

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
    *)                 echo "the $2 $1" ;;
  esac
}

# The profile a present opt-in slot runs under, and whether .env turns it on.
slot_profile() { case "$1" in queue) echo queues ;; realtime) echo realtime ;; scheduler) echo cron ;; esac; }
env_profiles() { [[ -f .env ]] && sed -n 's/^[[:space:]]*COMPOSE_PROFILES=//p' .env | sed -n '$p' | tr -d "\"' " || true; }

# fixed <slot> → why this slot does not move after birth (empty: it moves).
fixed() {
  case "$1" in
    backend)  echo "the backend is chosen at birth: another backend is other code, owning the app's data. A new app: ./oliva init \"Name\" --backend=<default|custom|absent>" ;;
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
    die "nothing was changed."
  fi
  die "no terminal to ask: run it again with --yes to do what is listed above. Nothing was changed."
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
  die "$slot: $from → $to ($tag) is not done by this version of the command yet. Nothing was changed."
}

# ── main ─────────────────────────────────────────────────────────────────────────────────────────────────────────
is_app || die "no .oliva-app here: slots belong to an app (Oliva's own repository runs every slot)."
oliva_states_check || die "fix .oliva-app first (above): every slot is read from it."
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
  0) (( yes )) && die "--yes goes with a move: ./oliva slot <slot> <state> --yes"; cmd_list ;;
  2) cmd_move "${args[0]}" "${args[1]}" "$yes" ;;
  *) die "usage: ./oliva slot   or   ./oliva slot <slot> <default|absent> [--yes]" ;;
esac
