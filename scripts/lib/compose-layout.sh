# shellcheck shell=bash
# The compose layout guard (E-backend-slot phase D, OD6-7; runbook N9, N10). Since 1.14.0 an app's
# compose files are Oliva's (compose.yaml, compose.base.yml, compose.prod.yml, compose.staging.yml,
# compose.shared-infra.yml, compose/<slot>/dev.yml) plus the app's own (compose.app.yml, every stack;
# compose.override.yml, dev only). The crossing from the old layout is `./oliva init --adopt`, after
# the merge. This guard is red while it is not done, or undone:
#
#   - a file of the old layout remains (docker-compose*.yml): a bare `docker compose` loads a leftover
#     docker-compose.override.yml SILENTLY, the tools (-f) never do (N9, measured);
#   - .oliva-app does not record the adopted layout: after a clean crossing nothing else shows that the
#     app's dev edits were never carried (N10);
#   - compose.app.yml or compose/backend/dev.yml is missing: compose.yaml includes both;
#   - one of Oliva's compose files differs from Oliva's at this version (scripts/oliva/compose-layout.sha256):
#     git can carry an app's edit into an Oliva file with no conflict (M9), and `config` does not show it;
#   - COMPOSE_FILE in .env: a bare `docker compose` would read other files than the tools.
#
# Self-contained (deploys source scripts/lib without scripts/oliva/lib.sh): bash + POSIX tools,
# sha256sum. Run from the project's root.
#
#   compose_layout_guard   → 0 green; 1 red, with CL_ERR (one line per finding, each naming its fix)
#   compose_layout_print   → the guard's lines, `!!` prefixed, on stderr; same return code
#   compose_layout_sums    → the checksum lines of Oliva's compose files in this tree (for the data file)

# The marker is read by the one reader (scaffolding A1), self-contained too.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"

OLIVA_COMPOSE_LAYOUT="1.14.0"
OLIVA_COMPOSE_SUMS="scripts/oliva/compose-layout.sha256"
OLIVA_OLD_LAYOUT_FILES="docker-compose.yml docker-compose.override.yml docker-compose.prod.yml docker-compose.staging.yml docker-compose.shared-infra.yml"

# Oliva's compose files, every slot's included (the data file lists them all).
compose_layout_oliva_files() {
  local f
  for f in compose.yaml compose.base.yml compose.prod.yml compose.staging.yml compose.shared-infra.yml; do echo "$f"; done
  for f in compose/*/dev.yml; do [[ -f "$f" ]] && echo "$f"; done
  return 0
}

compose_layout_sums() {
  local f
  while IFS= read -r f; do sha256sum -- "$f"; done < <(compose_layout_oliva_files)
}

# Oliva's own repository, where its compose files ARE the reference (tests/compose-layout.sh checks the data
# file against them) and no .oliva-app is expected. docs/friction-log.md is on Oliva's main only (never in a release, nor in an app that
# synced main before 1.7.0, which may still carry docs/roadmap.md).
_cl_is_oliva() { [[ -f docs/friction-log.md && ! -f .oliva-app ]]; }

# A path a replaced slot owns (scripts/oliva/slot-paths.txt + `<slot>=custom` in .oliva-app) is the app's.
_cl_app_owned() {
  local slot path
  while read -r slot path; do
    [[ -z "$slot" || "$slot" == \#* ]] && continue
    [[ "$1" == "$path"* ]] || continue
    slot_owned_by_app "$slot" && return 0
  done < scripts/oliva/slot-paths.txt 2>/dev/null
  return 1
}

compose_layout_guard() {
  CL_ERR=()
  local f want have ver
  ver="$(cat OLIVA_VERSION 2>/dev/null || echo '?')"
  local adopted=0 layout="" readable=1
  if [[ -f .oliva-app ]] && { ! oliva_marker_check || ! layout="$(oliva_marker_get compose_layout)"; }; then
    readable=0; CL_ERR+=(".oliva-app cannot be read (the reason above): Oliva cannot tell which compose layout this app crossed to. Fix that line first")
  fi
  [[ "$layout" == "$OLIVA_COMPOSE_LAYOUT" ]] && adopted=1
  for f in $OLIVA_OLD_LAYOUT_FILES; do
    [[ -e "$f" ]] || continue
    if (( adopted )); then
      # Adopted already: init --adopt would only repeat this line. The file came back after the adoption.
      CL_ERR+=("$f is a file of the layout before 1.14.0, back after this app adopted the new one: a bare \`docker compose\` would load it silently (docker-compose.override.yml), Oliva's tools never. Move what you need from it to compose.override.yml (dev) or compose.app.yml (every stack), then delete it")
    elif [[ "$f" == docker-compose.override.yml ]]; then
      CL_ERR+=("$f is a file of the layout before 1.14.0: a bare \`docker compose\` still loads it, silently, and Oliva's tools do not. ./oliva init --adopt carries what was yours in it to compose.override.yml, then removes it")
    else
      CL_ERR+=("$f is a file of the layout before 1.14.0 (now compose.base.yml and compose.<stack>.yml): ./oliva init --adopt")
    fi
  done
  if [[ -f .oliva-app ]] && (( readable && ! adopted )); then
    CL_ERR+=(".oliva-app does not record the $OLIVA_COMPOSE_LAYOUT compose layout: the edits this app had in docker-compose.override.yml were not carried yet. ./oliva init --adopt (it reads them from git history; nothing is lost while you wait)")
  elif [[ ! -f .oliva-app ]] && ! _cl_is_oliva; then
    CL_ERR+=("no .oliva-app: this app was never adopted. ./oliva init --adopt (the identity and the $OLIVA_COMPOSE_LAYOUT compose layout, in one run)")
  fi
  [[ -f compose.app.yml ]] || CL_ERR+=("compose.app.yml is missing, and compose.yaml includes it: ./oliva init --adopt writes it (Oliva's empty template)")
  [[ -f compose/backend/dev.yml ]] || CL_ERR+=("compose/backend/dev.yml is missing, and compose.yaml includes it: ./oliva init --adopt writes it")
  if ! _cl_is_oliva && [[ -f "$OLIVA_COMPOSE_SUMS" ]]; then
    while read -r want f; do
      [[ -z "$f" || "$want" == \#* ]] && continue
      [[ -f "$f" ]] || continue                  # missing: reported above (backend) or by Compose itself
      _cl_app_owned "$f" && continue
      have="$(sha256sum -- "$f")"; have="${have%% *}"   # no `cut`: a caller's function of that name would run instead
      [[ "$have" == "$want" ]] || CL_ERR+=("$f differs from Oliva $ver's: Oliva's compose files are not edited in an app (a merge may also have carried an edit there). Move what is yours to compose.app.yml (every stack) or compose.override.yml (dev only), then restore it: git checkout <Oliva $ver's commit> -- $f")
    done < "$OLIVA_COMPOSE_SUMS"
  fi
  if [[ -f .env ]] && grep -qE '^[[:space:]]*(export[[:space:]]+)?COMPOSE_FILE=' .env; then
    CL_ERR+=(".env sets COMPOSE_FILE: a bare \`docker compose\` would read those files, Oliva's tools never (they pass -f). Remove the line")
  fi
  (( ${#CL_ERR[@]} == 0 ))
}

compose_layout_print() {
  local rc=0 e
  compose_layout_guard || rc=1
  for e in "${CL_ERR[@]}"; do echo "!! compose-layout: $e" >&2; done
  return "$rc"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  case "${1:-}" in
    --write-sums) { echo "# Oliva's compose files at this version (scripts/lib/compose-layout.sh). Regenerate: bash scripts/lib/compose-layout.sh --write-sums"; compose_layout_sums; } > "$OLIVA_COMPOSE_SUMS" && echo "wrote $OLIVA_COMPOSE_SUMS" ;;
    *) compose_layout_print ;;
  esac
fi
