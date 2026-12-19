#!/usr/bin/env bash
#
# The birth of an app. Run once, in a fresh clone of Oliva's `release` branch:
#
#   git clone -b release https://github.com/Markk-hyphen/oliva.git my-app
#   cd my-app
#   ./oliva init "My App" [--origin <url>] [--demo] [--<slot>=<state>]…
#
# It gives the app its identity and nothing else: remotes, its own README.md,
# AGENTS.md, agent-commits.md and docs/concepts.md (from scripts/oliva/templates/),
# the live demo out (kept with --demo), the tracked marker .oliva-app, a .env,
# and a first commit. It asks for one thing, the name.
#
#   --backend=custom   the app brings its own backend (docs/oliva/backend-contract.md). The
#                      default backend (Symfony on FrankenPHP) is left out: backend/ starts with a
#                      one-stage Dockerfile to fill and the contract card, backend/CONTRACT.md.
#                      backend/ is the app's from then on; no sync writes there. Not with --demo
#                      (the demo publishes from the default backend). --backend=default is a no-op.
#
#   --backend=<kind>   an official backend other than the default, shipped by Oliva in scripts/oliva/kinds/backend/.
#                      Its files are copied into the app; each sync brings Oliva's changes to them. Oliva ships none
#                      yet: the flag names the ones there are. Not with --demo.
#
#   --<slot>=absent    the app is born without that slot (scaffolding B6): backend, frontend, database, queue,
#                      realtime, scheduler (never the gateway). Its files are left out (scripts/oliva/slot-absent-
#                      paths.txt), its services are never defined, its variables never generated. Checked before
#                      anything is written: a combination that cannot run (no backend with a database present,
#                      backend and frontend both absent, …) is refused, naming the flag to change.
#   --queue=default, --realtime=default, --scheduler=default
#                      ask for that opt-in slot: its profile is turned on in .env (queues; realtime, plus
#                      realtime-relay under the default backend; cron). Without the flag the slot is present and
#                      off, as before.
#
#   ./oliva init --adopt ["Name"] [--backend=custom]
#
# The same step for an app that already exists, and, since 1.14.0, the step that brings it to the
# compose layout (docs/oliva/UPGRADING.md, 1.14.0). It does what is missing, in one commit:
#   - the identity (an app born before 1.7.0): it never overwrites or deletes anything of the app's,
#     creates what is missing, sets aside an AGENTS.md / README.md that is still Oliva's, leaves the demo;
#   - the compose layout (after the sync that brought 1.14.0 is merged and committed): the app's edits to
#     docker-compose.override.yml, read from git history, go to compose.override.yml (dev only); Oliva's
#     compose files are restored; the old ones removed. Proven first (every stack changes what the app
#     changed before); a stop names what cannot be carried and writes nothing.
# An app already on the layout: "nothing to adopt", rc 0.
#
# With --backend=custom it only DECLARES a backend the app already replaced by hand: the marker
# line and the card if missing, nothing deleted. It refuses when backend/ is still Oliva's default:
# turning an app with data into another backend is not a declaration (the schema and the data
# belong to the backend: E-backend-slot Q1); that path is a new app born with --backend=custom.
#
# Why: until 1.7.0 an app was born as a clone of Oliva, with Oliva's name, log,
# roadmap and demo, and paid for it in conflicts on every sync
# (docs/friction-log.md S3, T2, T3, S1).
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/backend-slot.sh"
source "$(dirname "$0")/adopt-layout.sh"
source "$(dirname "$0")/birth-lib.sh"   # render, custom_backend_dev_part (shared with ./oliva slot)
require_repo_root

TPL="scripts/oliva/templates"
GUIDE_IMPORT="@docs/oliva/agent-guide.md"
name="" origin="" demo=0 adopt=0
# The slots, from the data (scripts/oliva/slot-states.txt): one flag each, --<slot>=<state> (or --<slot> <state>).
SLOTS="$(_ss_slots | awk '{ print $1 }')" || die "cannot read the slots Oliva knows (above)."
declare -A REQ=()
slot_flag() {   # slot_flag <--slot> <state>
  local k="${1#--}"
  grep -qx -- "$k" <<< "$SLOTS" || die "unknown option: $1 (see ./oliva init --help)"
  [[ -n "$2" && "$2" != -* ]] || die "$1 needs a state: $1=<state> ($(awk -v s="$k" '$1 == s { $1 = ""; sub(/^ /, ""); gsub(/ kind/, ""); gsub(/ /, ", "); print }' <<< "$(_ss_slots)"))"
  [[ -z "${REQ[$k]:-}" ]] || die "$1 given twice"
  REQ[$k]="$2"
}
while (( $# )); do
  case "$1" in
    --origin) origin="${2:-}"; [[ -n "$origin" ]] || die "--origin needs a URL"; shift 2 ;;
    --demo)   demo=1; shift ;;
    --adopt)  adopt=1; shift ;;
    -h|--help) sed -n '3,/^set -euo/p' "$0" | sed '$d'; exit 0 ;;
    --*=*)    slot_flag "${1%%=*}" "${1#*=}"; shift ;;
    --*)      slot_flag "$1" "${2:-}"; shift 2 ;;
    -*)       die "unknown option: $1 (see ./oliva init --help)" ;;
    *)        [[ -z "$name" ]] || die "one name only (quote it if it has spaces)"; name="$1"; shift ;;
  esac
done

backend="${REQ[backend]:-default}" kind=""
if (( adopt )); then
  # --adopt declares what an app already is; a slot changes after birth with ./oliva slot (phase F), not here.
  for k in "${!REQ[@]}"; do
    [[ "$k" == backend && ( "${REQ[$k]}" == custom || "${REQ[$k]}" == default ) ]] && continue
    die "--$k=${REQ[$k]} is a birth flag: with --adopt only --backend=custom (declaring a backend you already replaced)."
  done
fi
case "$backend" in
  default|custom|absent) ;;
  *) kinds="$(_ss_kinds backend | paste -sd' ')"
     if grep -qxF -- "$backend" <<< "${kinds// /$'\n'}" && [[ -n "$backend" ]]; then kind="$backend"
     else die "--backend=$backend: Oliva knows --backend=default (the default backend, Symfony on FrankenPHP), --backend=custom (your own, honouring docs/oliva/backend-contract.md) and --backend=absent (no backend: a frontend-only app). $(if [[ -n "$kinds" ]]; then echo "Official backends in this version: ${kinds// /, }."; else echo "There is no other official backend yet: --backend=custom is available."; fi)"; fi ;;
esac
if [[ -n "$kind" ]] && (( demo )); then
  die "--demo and --backend=$kind do not go together: the demo publishes its live canvas from the default backend's PHP (LiveController). Leave out --demo."
fi
if [[ "$backend" == custom ]] && (( demo )); then
  die "--demo and --backend=custom do not go together: the demo publishes its live canvas from the default backend's PHP (LiveController), which a custom backend does not have. Leave out --demo."
fi
# C8: the demo publishes from the default backend's PHP to the hub and shows it in the default frontend.
if (( demo )); then
  [[ "$backend" == absent ]] && die "--demo and --backend=absent do not go together: the demo's live canvas is published by the default backend. Leave out --demo."
  [[ "${REQ[frontend]:-default}" == default ]] || die "--demo and --frontend=${REQ[frontend]} do not go together: the demo's canvas lives in the default frontend. Leave out --demo."
  [[ "${REQ[realtime]:-default}" == absent ]] && die "--demo and --realtime=absent do not go together: the demo publishes through the realtime hub. Leave out --demo."
fi
[[ -d "$TPL" ]] || die "$TPL is missing: this checkout is older than Oliva 1.7.0. Sync first."

# ── the price of a custom backend, said once at birth (E-backend-slot, QC1) ───────────────
custom_price() {
  cat <<'EOF'

   What a custom backend means, read it once:
   - backend/ is yours. Oliva's default backend (Symfony on FrankenPHP) was left out, and Oliva
     never writes in backend/ again: no sync brings changes into it.
   - Yours from now on: the backend's dependencies and their security updates, its tests, its
     schema and migrations, the safety of its seed. Oliva's dependency cycle and CVE audit do not
     reach inside it.
   - Still Oliva's: the gateway (routing, security headers), the database and the broker, deploys
     and staging, and testing your backend FROM OUTSIDE against the contract: on every deploy,
     before anything is stopped (the image gate), and whenever you run ./oliva conformance.
   - Checks that read PHP say "SKIP (backend=custom: outside Oliva's net)": not broken, and not
     yours to fix.
   - This is a birth choice: going back to the default backend later means a new app, since the
     schema and the data belong to the backend.

   Next:
   1. Fill the `app` stage of backend/Dockerfile (the comments in it say how).
   2. Go through backend/CONTRACT.md: what each clause asks, then mark it done.
   3. ./oliva conformance            tests your image against the contract
   4. docker compose up -d --wait, then ./oliva doctor
   The contract: docs/oliva/backend-contract.md
EOF
}
# The backend slot's dev files for a custom backend (E-backend-slot, QC8 and phase D's OD5; split in 1.15.0,
# scaffolding R24). In an app whose backend is its own, compose/backend/dev.yml (migrate, backend,
# realtime-relay), dev.queue.yml (worker, loaded while the queue slot is present) and dev.scheduler.yml
# (scheduler, while the scheduler slot is) are the APP'S: the slot rule keeps them out of every sync. Written
# once from templates that explain themselves, without the default's Symfony mounts, user and FrankenPHP options.
write_custom_backend_dev() {
  local part
  for part in "" .queue .scheduler; do custom_backend_dev_part "$part" || die "could not write compose/backend/dev$part.yml (above)."; done
  # The default's other dev extras (dev.<slot>+<slot>.yml: its scheduler waits for the database) describe
  # Oliva's backend, not this one: removed, so no default behaviour is imposed on the app's image. The app
  # may write its own (the same slot rule keeps it).
  local f
  for f in compose/backend/dev.*.yml; do
    case "$f" in compose/backend/dev.queue.yml|compose/backend/dev.scheduler.yml) ;; *) [[ -e "$f" ]] && rm -f -- "$f" ;; esac
  done
}

# backend/ still holds Oliva's default backend (its Dockerfile names the FrankenPHP stage).
default_backend_here() { grep -qs 'frankenphp_upstream' backend/Dockerfile; }
declare_custom() {   # the marker line and the card, nothing else
  if default_backend_here; then
    die "backend/ is still Oliva's default backend (backend/Dockerfile builds FrankenPHP). --backend=custom
       declares a backend you ALREADY replaced; it never deletes one. Turning an app with data into
       another backend is not a declaration: the schema and the data belong to the backend. The path
       is a new app, born with: ./oliva init \"Name\" --backend=custom, and your code moved into it."
  fi
  # The card first, the marker line last: a failure in between leaves nothing declared.
  if [[ -f backend/CONTRACT.md ]]; then echo "   kept      backend/CONTRACT.md"
  else render "$TPL/backend-custom/CONTRACT.md.tpl" backend/CONTRACT.md; echo "   created   backend/CONTRACT.md (every clause pending: go through it)"; fi
  # An official backend the app takes over: no sync updates it from here on, so no version to record.
  oliva_marker_set backend custom && oliva_marker_unset backend_from || die "could not write backend=custom to $OLIVA_APP_MARKER (above)."
}

has_upstream() { git remote get-url "$OLIVA_REMOTE" >/dev/null 2>&1; }

write_marker() {  # write_marker born_on|adopted_on
  rm -f "$OLIVA_APP_MARKER"   # a fresh marker, written through the one writer (scaffolding A1)
  oliva_marker_set name "$name" && oliva_marker_set "$1" "$(local_oliva_version)" && oliva_marker_set date "$(date +%F)" \
    || die "could not write $OLIVA_APP_MARKER (above)."
}
# The commit that closes an adoption. A refusal (a hook, no identity) leaves the result written but not
# committed: say so, and how to finish or undo, instead of stopping on git's own message.
commit_or_explain() {
  git commit -q -m "$1" && return 0
  echo "!! the result is written and staged, but git refused the commit (above). Finish with: git commit -m \"$1\"" >&2
  echo "   or undo it all (the tree was clean before this run; files that were untracked stay): git reset --hard HEAD" >&2
  exit 1
}
layout_adopted() { local l; l="$(oliva_marker_get compose_layout)" || die "fix $OLIVA_APP_MARKER first (above)."; [[ "$l" == "$OLIVA_COMPOSE_LAYOUT" ]]; }

# The compose layout half of --adopt, planned and proven before anything is written (adopt-layout.sh).
plan_layout() {
  local rc=0 l
  info "compose layout: reading this app's edits from git history, proving the result"
  set +e; adopt_layout_plan; rc=$?; set -e
  if (( rc != 0 )); then
    echo "!! the compose layout cannot be adopted as it is. Nothing was written:" >&2
    for l in "${AL_STOP[@]}"; do echo "   - $l" >&2; done
    adopt_layout_cleanup
    exit 1
  fi
}
say_layout() {
  local l; for l in "${AL_SAY[@]}"; do echo "   $l"; done
  if [[ -s "$AL_WORK/dold" ]]; then echo "   proof     every stack changes what this app changed before the crossing (dev), nothing else"
  else echo "   proof     this app had changed nothing in its dev stack before the crossing: every stack is Oliva's (plus compose.app.yml)"; fi
}

if is_app; then
  if (( adopt )) && [[ "$backend" == custom ]]; then
    require_clean_tree
    slot_owned_by_app backend && die "already declared: $OLIVA_APP_MARKER says backend=custom. Nothing to do."
    name="$(oliva_marker_get name)" || die "fix $OLIVA_APP_MARKER first (above)."
    info "declaring '$name' as an app with its own backend (nothing is deleted)"
    declare_custom
    git add -A
    git commit -q -m "init: declare backend=custom for $name"
    info "done: backend=custom declared and committed."
    # From here on the card is what Oliva knows of the backend: a present slot it answers "no" for is red in verify.
    oliva_states_check || echo "!! verify and the deploys stop on the lines above until they are done (they are the next step, not a failure of this one)." >&2
    custom_price
    exit 0
  fi
  if (( adopt )); then
    has_upstream || die "--adopt is for an existing app: no '$OLIVA_REMOTE' remote here."
    [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] && die "a merge is in progress: resolve it and commit it first, then ./oliva init --adopt."
    name="$(oliva_marker_get name)" || die "fix $OLIVA_APP_MARKER first (above)."
    if layout_adopted; then
      # The state file follows the marker: after a hand edit, or a marker that changed, render it again.
      if [[ "$(oliva_render_state --print 2>/dev/null)" != "$(cat compose.state.yml 2>/dev/null)" ]]; then   # reader-error-shown: the guard below
        require_clean_tree
        oliva_render_state || die "could not render compose.state.yml (above)."
        if compose_layout_guard; then
          git add compose.state.yml; commit_or_explain "init: render compose.state.yml from .oliva-app ($name)"
          info "compose.state.yml rendered from .oliva-app and committed."; exit 0
        fi
        git checkout -q -- compose.state.yml 2>/dev/null || rm -f -- compose.state.yml
      fi
      if compose_layout_guard; then info "nothing to adopt: '$name' is an app on the $OLIVA_COMPOSE_LAYOUT compose layout."; exit 0; fi
      echo "!! '$name' adopted the $OLIVA_COMPOSE_LAYOUT compose layout, but:" >&2
      printf '   - %s\n' "${CL_ERR[@]}" >&2
      exit 1
    fi
    require_clean_tree
    if [[ "$(oliva_marker_get compose_layout)" == 1.14.0 ]]; then
      # From 1.14.0: the files are already Oliva's split ones (the merge brought them); what an app adds is its
      # own list, compose.state.yml, and the layout line. Proven by the guard before anything is committed.
      info "adopting the $OLIVA_COMPOSE_LAYOUT compose layout for '$name' (from 1.14.0: compose.state.yml from .oliva-app)"
      oliva_render_state || die "could not render compose.state.yml (above)."
      oliva_marker_set compose_layout "$OLIVA_COMPOSE_LAYOUT" || die "could not write $OLIVA_APP_MARKER (above)."
      if ! compose_layout_guard; then
        echo "!! the result is not on the $OLIVA_COMPOSE_LAYOUT compose layout yet; nothing was committed (undone):" >&2
        printf '   - %s\n' "${CL_ERR[@]}" >&2
        git checkout -q -- "$OLIVA_APP_MARKER"; rm -f -- compose.state.yml
        exit 1
      fi
      echo "   write     compose.state.yml (this app's dev list, from .oliva-app)"
      echo "   record    compose_layout=$OLIVA_COMPOSE_LAYOUT in $OLIVA_APP_MARKER"
      git add compose.state.yml "$OLIVA_APP_MARKER"
      commit_or_explain "init: adopt the $OLIVA_COMPOSE_LAYOUT compose layout ($name)"
      info "done, committed. Next: ./oliva verify"
      exit 0
    fi
    plan_layout
    info "adopting the $OLIVA_COMPOSE_LAYOUT compose layout for '$name'"
    adopt_layout_apply; oliva_render_state || die "could not render compose.state.yml (above)."; git add compose.state.yml
    say_layout; adopt_layout_cleanup
    commit_or_explain "init: adopt the $OLIVA_COMPOSE_LAYOUT compose layout ($name)"
    info "done, committed. Next: ./oliva verify"
    exit 0
  fi
  die "already initialized: $OLIVA_APP_MARKER exists ($(oliva_marker_get name)). Nothing to do."
fi

# ── adopt ──────────────────────────────────────────────────────────────────────────
if (( adopt )); then
  # docs/friction-log.md lives on Oliva's main only: never in a release, nor in an app synced before 1.7.0.
  [[ -f docs/friction-log.md ]] && die "this is Oliva's own repository (or a clone of its main branch): --adopt is for an app."
  has_upstream || die "--adopt is for an existing app: no '$OLIVA_REMOTE' remote here."
  [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] && die "a merge is in progress: resolve it and commit it first, then ./oliva init --adopt."
  require_clean_tree
  # Files already untracked before this run are the person's, not this command's: never committed by it.
  mapfile -t pre_untracked < <(git ls-files --others --exclude-standard)
  [[ -n "$name" ]] || name="$(basename "$PWD")"
  # The layout first, read-only: a stop there must leave the identity unwritten too (one run, one commit).
  layout=0
  if [[ -f compose.base.yml ]]; then
    [[ "$backend" == custom ]] && AL_FORCE_CUSTOM=1
    plan_layout; layout=1
  fi
  info "adopting '$name' (nothing of yours is overwritten or deleted)"
  todo=()
  for f in AGENTS.md README.md; do
    if [[ ! -f "$f" ]]; then
      render "$TPL/$f.tpl" "$f"; echo "   created   $f"
    elif [[ "$(head -1 "$f")" == "# Oliva" ]]; then
      # Still Oliva's file, maybe with the app's own notes added to it. Set it aside
      # whole and start the app's own; a person moves across what is theirs.
      git mv "$f" "${f%.md}.pre-oliva-1.7.md"
      render "$TPL/$f.tpl" "$f"
      echo "   set aside $f → ${f%.md}.pre-oliva-1.7.md (it was still titled 'Oliva'); new $f written"
      todo+=("move what is yours from ${f%.md}.pre-oliva-1.7.md into $f, then delete it")
    else
      echo "   kept      $f"
    fi
  done
  if [[ "$(head -1 AGENTS.md)" != "$GUIDE_IMPORT" ]]; then
    printf '%s\n\n' "$GUIDE_IMPORT" | cat - AGENTS.md > AGENTS.md.tmp && mv AGENTS.md.tmp AGENTS.md
    echo "   AGENTS.md: added the import of the framework guide as its first line"
    todo+=("AGENTS.md still carries framework sections of its own: cut them, the guide is now docs/oliva/agent-guide.md")
  fi
  for pair in "agent-commits.md:agent-commits.md" "concepts.md:docs/concepts.md"; do
    f="${pair#*:}"
    if [[ "$f" == agent-commits.md && -f commits.md ]]; then echo "   kept      commits.md"; continue; fi
    if [[ -f "$f" ]]; then echo "   kept      $f"; else render "$TPL/${pair%%:*}.tpl" "$f"; echo "   created   $f"; fi
  done
  write_marker adopted_on
  if [[ "$backend" == custom ]]; then declare_custom; fi
  if (( layout )); then
    info "compose layout ($OLIVA_COMPOSE_LAYOUT)"
    adopt_layout_apply; oliva_render_state || die "could not render compose.state.yml (above)."
    say_layout; adopt_layout_cleanup
  else
    echo "   (this checkout is not on the $OLIVA_COMPOSE_LAYOUT compose layout yet: after the sync that brings it, ./oliva init --adopt again)"
  fi
  git add -A
  (( ${#pre_untracked[@]} )) && git reset -q -- "${pre_untracked[@]}"
  commit_or_explain "init: adopt $name as an app on Oliva $(local_oliva_version)"
  info "done: $OLIVA_APP_MARKER written and committed."
  if [[ "$backend" == custom ]]; then custom_price; fi
  if (( ${#todo[@]} )); then
    echo "   Left for you:"; printf '   - %s\n' "${todo[@]}"
  fi
  exit 0
fi

# ── birth ──────────────────────────────────────────────────────────────────────────
[[ -n "$name" ]] || die "give the app a name: ./oliva init \"My App\""
if [[ -f docs/roadmap.md || -f README.md ]] && ! has_upstream; then
  die "this is Oliva's own repository, or a clone of its main branch. An app starts from the release branch:
       git clone -b release $OLIVA_REMOTE_URL my-app && cd my-app && ./oliva init \"My App\"
       (an app that already exists: ./oliva init --adopt)"
fi
has_upstream && [[ -f README.md ]] \
  && die "this looks like an existing app (it has a README.md and the '$OLIVA_REMOTE' remote). Use: ./oliva init --adopt"
require_clean_tree

# The slots asked for, checked as the marker will say them, before anything is written (B6): a refusal leaves the
# clone exactly as it was (remotes, branch, files, no .env). Fixes are named as flags (OLIVA_STATES_FIX=flags).
# A custom backend answers from its card: the template's (every clause pending), since the card is not written yet.
check_birth_states() {
  local dir root card="" k rc=0
  # The marker is written as "your flags" in a directory of its own, so a message names it so (not a temp path);
  # Oliva's data is still read from this tree (OLIVA_DATA_ROOT).
  dir="$(mktemp -d)"; root="$PWD"
  for k in "${!REQ[@]}"; do [[ "${REQ[$k]}" == default ]] || echo "$k=${REQ[$k]}"; done > "$dir/your flags"
  [[ -z "$kind" ]] || echo "backend_from=$(local_oliva_version)" >> "$dir/your flags"
  if [[ "$backend" == custom ]]; then card="$dir/CONTRACT.md"; render "$TPL/backend-custom/CONTRACT.md.tpl" "$card"; fi
  # shellcheck disable=SC2034  # read by oliva_states_check, a function of this same subshell
  ( cd "$dir" && OLIVA_DATA_ROOT="$root" OLIVA_SLOT_MARKER="your flags" OLIVA_STATES_FIX=flags OLIVA_CARD="${card:-$OLIVA_CARD}" \
      && oliva_states_check ) || rc=1
  rm -rf -- "$dir"
  return "$rc"
}
check_birth_states || die "nothing was written: change the flags named above and run ./oliva init again."
ABSENT=(); for k in $SLOTS; do [[ "${REQ[$k]:-}" == absent ]] && ABSENT+=("$k"); done

# remotes: where the clone came from is Oliva, not the app's home
if ! has_upstream; then
  git remote get-url origin >/dev/null 2>&1 || die "no 'origin' remote: clone Oliva's release branch first."
  git remote rename origin "$OLIVA_REMOTE"
fi
[[ -z "$origin" ]] || git remote add origin "$origin"
# the app's own line of history is called main; the clone left it on `release`
if [[ "$(git branch --show-current)" != main ]]; then
  git branch -m main
  git branch --unset-upstream 2>/dev/null || true
fi

info "identity"
render "$TPL/README.md.tpl" README.md
render "$TPL/AGENTS.md.tpl" AGENTS.md
render "$TPL/agent-commits.md.tpl" agent-commits.md
render "$TPL/concepts.md.tpl" docs/concepts.md
echo "   README.md  AGENTS.md  agent-commits.md  docs/concepts.md"

if (( demo )); then
  info "demo kept (--demo)"
  # The demo publishes through Mercure (LiveController dispatches an Update). That needs the
  # realtime hub and relay, which are opt-in (profiles `realtime` and `realtime-relay`). Turn them on in .env, or the
  # realtime guard aborts the first deploy and the live canvas never reaches anyone.
  demo_profiles="realtime realtime-relay"
else
  info "demo removed (keep it next time with --demo)"
  rm -f backend/src/Controller/LiveController.php frontend/src/js/live.js
  # N12 holds by order: an absent frontend takes frontend/ with it further down, after this render.
  render "$TPL/frontend/index.html.tpl" frontend/index.html
  render "$TPL/frontend/main.js.tpl" frontend/src/main.js
  render "$TPL/frontend/style.css.tpl" frontend/src/style.css
fi

if [[ "$backend" == custom ]]; then
  info "backend: custom (the default backend is left out; backend/ is yours)"
  git rm -rq backend
  git ls-files 'docs/examples/*.php.example' | xargs -r git rm -q --
  mkdir -p backend
  render "$TPL/backend-custom/Dockerfile.tpl" backend/Dockerfile
  render "$TPL/backend-custom/CONTRACT.md.tpl" backend/CONTRACT.md
  render "$TPL/backend-custom/env.backend.tpl" .env.backend
  write_custom_backend_dev
  # The README's "Work on it" shows the default backend's commands (bin/console): not this app's.
  awk '
    /^docker compose exec backend bin\/console make:entity$/ { print "docker compose up -d --build backend   # your backend: build and start it (backend/Dockerfile)"; next }
    /^docker compose exec backend bin\/console make:migration$/ { print "./oliva conformance           # your backend against the contract (backend/CONTRACT.md)"; next }
    { print }' README.md > README.md.tmp && mv README.md.tmp README.md
  echo "   backend/Dockerfile (one stage to fill)  backend/CONTRACT.md (every clause pending)  .env.backend  compose/backend/dev{,.queue,.scheduler}.yml"
fi

# An official kind (official kinds, C2): the default's files leave every path of the slot, the kind's take them, with
# the class's file modes set from its manifest. It was read whole by the check above; read again, never assumed.
if [[ -n "$kind" ]]; then
  info "backend: $kind (an official backend of Oliva's; the default one is left out)"
  _ss_kind_lib || die "cannot load the kinds' reader (above): nothing was committed; git reset --hard && git clean -fd undoes this run."
  kind_rows="$(oliva_kind_read backend "$kind")" || die "the $kind backend cannot be read (above): nothing was committed; git reset --hard && git clean -fd undoes this run."
  while read -r s p; do
    [[ "$s" == backend ]] || continue
    git rm -rq --ignore-unmatch -- "$p" || die "could not leave the default backend's $p out (above): nothing was committed."
  done < scripts/oliva/slot-paths.txt
  n=0
  while IFS=$'\t' read -r what _ p mode; do
    [[ "$what" == file ]] || continue
    install -D -m "$mode" -- "$(oliva_kind_dir backend "$kind")/files/$p" "$p" || die "could not write $p (above): nothing was committed."
    n=$((n + 1))
  done <<< "$kind_rows"
  awk -v k="$kind" '
    /^docker compose exec backend bin\/console make:entity$/ { print "docker compose up -d --build backend   # build and start the " k " backend (backend/)"; next }
    /^docker compose exec backend bin\/console make:migration$/ { print "./oliva conformance           # the backend against the contract (backend/CONTRACT.md)"; next }
    { print }' README.md > README.md.tmp && mv README.md.tmp README.md
  echo "   $n files of the $kind backend, as Oliva $(local_oliva_version) ships it"
fi

# Each absent slot takes its files with it (scripts/oliva/slot-absent-paths.txt): after the custom backend's files, so
# a custom backend's dev.queue.yml goes with an absent queue. The commit below stages the deletions.
if (( ${#ABSENT[@]} )); then
  info "absent: ${ABSENT[*]} (left out)"
  for k in "${ABSENT[@]}"; do
    pats="$(oliva_absent_paths "$k")" || die "cannot tell what an absent $k takes with it (above): nothing was committed; git reset --hard && git clean -fd undoes this run."
    gone=()
    shopt -s nullglob
    while read -r pat; do
      # shellcheck disable=SC2086  # the pattern is a glob on purpose (no spaces in the data)
      for p in $pat; do [[ -e "$p" || -L "$p" ]] || continue; gone+=("$p"); rm -rf -- "$p"; done
    done <<< "$pats"
    shopt -u nullglob
    echo "   $k: ${gone[*]:-nothing to remove}"
  done
  # The README's table and commands name services this app does not have.
  awk -v nb="$([[ " ${ABSENT[*]} " == *" backend "* ]] && echo 1)" -v nr="$([[ " ${ABSENT[*]} " == *" realtime "* ]] && echo 1)" \
      -v nd="$([[ " ${ABSENT[*]} " == *" database "* ]] && echo 1)" '
    nb && (/^\| Backend \|/ || /bin\/console make:/ || /the migrate service applies it/) { next }
    nr && /^\| Mercure hub \|/ { next }
    nd && /^\| Database \|/ { next }
    { print }' README.md > README.md.tmp && mv README.md.tmp README.md
fi

write_marker born_on
# Next to the identity, before the slots: ./oliva slot rewrites the lines after it in this same order.
if [[ -n "$kind" ]]; then oliva_marker_set backend_from "$(local_oliva_version)" || die "could not write $OLIVA_APP_MARKER (above)."; fi
for k in $SLOTS; do
  [[ -n "${REQ[$k]:-}" && "${REQ[$k]}" != default ]] || continue
  oliva_marker_set "$k" "${REQ[$k]}" || die "could not write $OLIVA_APP_MARKER (above)."
done
oliva_marker_set compose_layout "$OLIVA_COMPOSE_LAYOUT" || die "could not write $OLIVA_APP_MARKER (above)."
oliva_render_state || die "could not render compose.state.yml (above)."   # this app's dev list, from its marker
[[ -f .env ]] || scripts/oliva/env.sh init
# The profiles to turn on in .env (gitignored): the demo's (the hub, and the relay that delivers what it dispatches),
# and each opt-in slot asked for by its flag (--queue=default …, B6). Without a flag a present slot stays off.
asked=()
[[ "${REQ[queue]:-}" == default ]] && { demo_profiles="${demo_profiles:-} queues"; asked+=(--queue=default); }
if [[ "${REQ[realtime]:-}" == default ]]; then
  demo_profiles="${demo_profiles:-} realtime"; asked+=(--realtime=default)
  # A backend that publishes through the bus (the default, a kind that says so) needs the relay; a custom one posts to
  # the hub itself.
  backend_can publishes-through-database && demo_profiles+=" realtime-relay"
fi
[[ "${REQ[scheduler]:-}" == default ]] && { demo_profiles="${demo_profiles:-} cron"; asked+=(--scheduler=default); }
if [[ -n "${demo_profiles:-}" ]] && [[ -f .env ]]; then
  for prof in $demo_profiles; do
    current="$(sed -n 's/^COMPOSE_PROFILES=//p' .env | sed -n '$p')"
    [[ ",$current," == *",$prof,"* ]] && continue
    if grep -qE '^COMPOSE_PROFILES=' .env; then
      sed -i -E "s/^(COMPOSE_PROFILES=)(.*)$/\1\2,${prof}/; s/^(COMPOSE_PROFILES=),/\1/" .env
    else
      printf 'COMPOSE_PROFILES=%s\n' "$prof" >> .env
    fi
  done
  info "profiles enabled in .env: $(sed -n 's/^COMPOSE_PROFILES=//p' .env) ($( (( demo )) && echo "the demo publishes through Mercure")$( (( demo )) && (( ${#asked[@]} )) && echo "; ")$( (( ${#asked[@]} )) && echo "asked with ${asked[*]}"))"
fi
git add -A
git commit -q -m "init: $name on Oliva $(local_oliva_version)"

if [[ "$backend" == custom ]]; then
  info "$name is born on Oliva $(local_oliva_version), with its own backend (backend=custom)."
  custom_price
elif [[ -n "$kind" ]]; then
  info "$name is born on Oliva $(local_oliva_version), with the official $kind backend."
  echo "   backend/ came from Oliva: each sync brings its changes and keeps yours, or asks you."
  echo "   backend/CONTRACT.md is the app's to answer at its end: whether it uses queues, realtime, scheduled tasks."
  echo "   The backend is a birth choice: the schema and the data belong to it."
  echo "   Next: docker compose up -d --wait, then ./oliva doctor"
else
  info "$name is born on Oliva $(local_oliva_version). Next:"
  echo "   docker compose up -d --wait"
  echo "   ./oliva doctor"
fi
[[ -n "$origin" ]] || echo "   (no --origin given: add one when the app has a home, or doctor keeps saying it has no CI)"
