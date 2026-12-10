# shellcheck shell=bash
# Sourced by Oliva's own tests (a project path): phase B's absent slots, simulated until birth does it (B6).
#   oliva_test_make_absent <app dir> <slot>…  → the `pending` lines removed from slot-states.txt, each slot
#   `=absent` in .oliva-app, its paths removed (the runbook's "Removed when absent" column, joints included),
#   compose.state.yml rendered from the marker, the result committed. Returns 1 on any error.
oliva_test_make_absent() {
  local d="$1" s p; shift
  ( cd "$d" || exit 1
    sed -i '/^pending /d' scripts/oliva/slot-states.txt
    for s in "$@"; do
      echo "$s=absent" >> .oliva-app
      case "$s" in
        backend)   p=(backend docs/examples compose/backend .env.backend compose/joints/backend+* secrets/jwt secrets/jwt-staging) ;;
        frontend)  p=(frontend compose/frontend .env.frontend) ;;
        database)  p=(compose/database compose/joints/*+database compose/backend/dev.*+database.yml) ;;
        queue)     p=(compose/queue compose/joints/backend+queue compose/backend/dev.queue.yml) ;;
        realtime)  p=(realtime compose/realtime) ;;
        # Not backend/scheduler/: the backend image bakes its crontab (backend/Dockerfile COPY), found in B4.
        scheduler) p=(compose/scheduler compose/joints/scheduler+database compose/backend/dev.scheduler*.yml) ;;
        *) echo "!! oliva_test_make_absent: unknown slot $s" >&2; exit 1 ;;
      esac
      for x in "${p[@]}"; do [[ -e "$x" ]] && { git rm -rq -- "$x" 2>/dev/null || rm -rf -- "$x"; }; done
    done
    source scripts/lib/compose-files.sh && oliva_render_state || exit 1
    git add -A && git commit -qm "absent: $*" ) || return 1
}
