# shellcheck shell=bash
# The compose layout guard (E-backend-slot phase D, OD6-7; runbook N9, N10; scaffolding B1). Since 1.15.0 an
# app's compose files are Oliva's (compose.yaml, compose.base.yml, compose/<slot>/<level>.yml,
# compose/joints/<a>+<b>/<level>.yml, compose/backend/dev.<slot>.yml), the app's own (compose.app.yml, every
# stack; compose.override.yml, dev only) and compose.state.yml, rendered from the app's .oliva-app. The
# crossing (from the old layout, or from 1.14.0's) is `./oliva init --adopt`, after the merge. This guard is
# red while it is not done, or undone:
#
#   - a file of the old layout remains (docker-compose*.yml): a bare `docker compose` loads a leftover
#     docker-compose.override.yml SILENTLY, the tools (-f) never do (N9, measured);
#   - .oliva-app does not record the adopted layout: after a clean crossing nothing else shows that the
#     app's dev edits were never carried (N10);
#   - compose.app.yml is missing, or compose.state.yml is missing or differs from what .oliva-app says
#     (R11: a bare `docker compose` would fail, or load another set of slots than the tools);
#   - a file of a present slot is missing, or a file of an absent slot is there (R13: the lists skip a
#     missing file, so a deleted Oliva file would drop out of every stack silently);
#   - one of Oliva's compose files differs from Oliva's at this version (scripts/oliva/compose-layout.sha256):
#     git can carry an app's edit into an Oliva file with no conflict (M9), and `config` does not show it;
#   - COMPOSE_FILE in .env: a bare `docker compose` would read other files than the tools.
#
# Self-contained (deploys source scripts/lib without scripts/oliva/lib.sh): bash + POSIX tools,
# sha256sum. Run from the project's root.
#
#   compose_layout_guard   → 0 green; 1 red, with CL_ERR (one line per finding, each naming its fix), and
#                            CL_STOP=1 when the app has not crossed to this layout (layout line, compose.state.yml,
#                            compose.app.yml): every stack is then another one, or none (X49: verify stops there)
#   compose_layout_print   → the guard's lines, `!!` prefixed, on stderr; same return code
#   compose_layout_sums    → the checksum lines of Oliva's compose files in this tree (for the data file)

# The marker is read by the one reader (scaffolding A1), self-contained too.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"
# The state file is compared with its rendering (compose-files.sh, self-contained too).
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/compose-files.sh"

OLIVA_COMPOSE_LAYOUT="1.15.0"
OLIVA_COMPOSE_SUMS="scripts/oliva/compose-layout.sha256"
OLIVA_OLD_LAYOUT_FILES="docker-compose.yml docker-compose.override.yml docker-compose.prod.yml docker-compose.staging.yml docker-compose.shared-infra.yml"

# Oliva's compose files, every slot's and joint's included (the data file lists them all).
compose_layout_oliva_files() {
  echo compose.yaml; echo compose.base.yml
  find compose -name '*.yml' -type f 2>/dev/null | LC_ALL=C sort
  return 0
}

# _cl_file_slots <path> → the slots a compose file of Oliva's needs present, one per line (none: always loaded).
_cl_file_slots() {
  local p="$1" j
  case "$p" in
    compose/joints/*/*) j="${p#compose/joints/}"; j="${j%%/*}"; echo "${j%+*}"; echo "${j#*+}" ;;
    compose/backend/dev.*.yml) j="${p#compose/backend/dev.}"; j="${j%.yml}"; echo backend; tr '+' '\n' <<< "$j" ;;
    compose/*/*) j="${p#compose/}"; echo "${j%%/*}" ;;
  esac
}
# _cl_file_present <path> → 0 when every slot it needs is present in the marker.
_cl_file_present() {
  local s st
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    st="$(oliva_state "$s")" || return 2
    [[ "$st" == absent ]] && return 1
  done < <(_cl_file_slots "$1")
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

# _cl_kind_files <kind>: under an official kind the backend's dev files are the kind's, as Oliva ships them in
# scripts/oliva/kinds/ (OS23): each one present while its slots are, byte for byte, and no other. Adds to CL_ERR.
_cl_kind_files() {
  local kind="$1" rows dir f pres src want=" "
  _ss_kind_lib && rows="$(oliva_kind_read backend "$kind")" || { CL_ERR+=("the $kind kind cannot be read (above), so its compose files cannot be checked"); return 0; }
  dir="$(oliva_kind_dir backend "$kind")/files"; dir="${dir#./}"
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    want+="$f "; src="$dir/$f"
    pres=0; _cl_file_present "$f" || pres=$?
    if (( pres == 1 )); then
      [[ ! -e "$f" ]] || CL_ERR+=("$f is a file of a slot this app left out ($(_cl_file_slots "$f" | paste -sd' ')): delete it (git rm $f). A sync does not bring it back")
    elif (( pres == 0 )); then
      if [[ ! -f "$f" ]]; then CL_ERR+=("$f is missing: the $kind backend ships it for a slot this app has, and dev would run without it, silently. Restore it: cp $src $f")
      elif ! cmp -s -- "$src" "$f"; then CL_ERR+=("$f differs from the $kind backend's: Oliva's compose files are not edited in an app. Move what is yours to compose.override.yml (dev only) or compose.app.yml (every stack), then restore it: cp $src $f"); fi
    fi
  done <<< "$(awk -F'\t' '$1 == "file" && $3 ~ /^compose\// { print $3 }' <<< "$rows")"
  for f in compose/backend/dev*.yml; do
    [[ -e "$f" && "$want" != *" $f "* ]] || continue
    CL_ERR+=("$f is not one of the $kind backend's compose files, and dev loads it when its slots are present. Move what you need to compose.override.yml (dev only) or compose.app.yml (every stack), then delete it")
  done
  return 0
}

compose_layout_guard() {
  CL_ERR=(); CL_STOP=0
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
      CL_ERR+=("$f is a file of the layout before 1.14.0 (now compose.base.yml and compose/): ./oliva init --adopt")
    fi
  done
  # Not crossed yet: what follows describes a stack the crossing changes (X49).
  if (( readable && ! adopted )) && { [[ -f .oliva-app ]] || ! _cl_is_oliva; }; then CL_STOP=1; fi
  if [[ -f .oliva-app && "$layout" == 1.14.0 ]] && (( readable )); then
    CL_ERR+=(".oliva-app records the 1.14.0 compose layout: since $OLIVA_COMPOSE_LAYOUT Oliva's compose files are split by slot, and this app's list is compose.state.yml, rendered from .oliva-app. ./oliva init --adopt renders it and records the layout (nothing of yours moves)")
  elif [[ -f .oliva-app ]] && (( readable && ! adopted )); then
    CL_ERR+=(".oliva-app does not record the $OLIVA_COMPOSE_LAYOUT compose layout: the edits this app had in docker-compose.override.yml were not carried yet. ./oliva init --adopt (it reads them from git history; nothing is lost while you wait)")
  elif [[ ! -f .oliva-app ]] && ! _cl_is_oliva; then
    CL_ERR+=("no .oliva-app: this app was never adopted. ./oliva init --adopt (the identity and the $OLIVA_COMPOSE_LAYOUT compose layout, in one run)")
  fi
  [[ -f compose.app.yml ]] || { CL_STOP=1; CL_ERR+=("compose.app.yml is missing, and compose.yaml includes it: ./oliva init --adopt writes it (Oliva's empty template)"); }
  # The state file (R11): what a bare `docker compose` loads must be what the tools load, from the marker.
  if (( readable )) && [[ -f .oliva-app ]] || _cl_is_oliva; then
    local want_state
    if [[ ! -f compose.state.yml ]]; then
      CL_STOP=1
      CL_ERR+=("compose.state.yml is missing, and compose.yaml includes it: a bare \`docker compose\` fails. ./oliva init --adopt renders it from .oliva-app")
    elif ! want_state="$(oliva_render_state --print)"; then
      # Never green on a list that cannot be made: the comparison below would not run.
      CL_ERR+=("compose.state.yml cannot be compared: its rendering from .oliva-app failed (the reason above)")
    elif [[ "$(cat compose.state.yml)" != "$want_state" ]]; then
      CL_ERR+=("compose.state.yml differs from what .oliva-app says (a hand edit, or the marker changed since): a bare \`docker compose\` would load other slots than Oliva's tools. ./oliva init --adopt renders it again")
    fi
  fi
  if slot_owned_by_app backend && [[ ! -f compose/backend/dev.yml ]]; then
    CL_ERR+=("compose/backend/dev.yml is missing: under backend=custom it is your backend's dev setup, and the dev stack lists it. Restore it (git log -- compose/backend/dev.yml)")
  fi
  if ! _cl_is_oliva && [[ -f "$OLIVA_COMPOSE_SUMS" ]] && (( readable )); then
    local pres kind; kind="$(oliva_kind backend)" || return 1
    [[ -z "$kind" ]] || _cl_kind_files "$kind"
    while read -r want f; do
      [[ -z "$f" || "$want" == \#* ]] && continue
      _cl_app_owned "$f" && continue
      [[ -n "$kind" && "$f" == compose/backend/dev*.yml ]] && continue   # the kind's own list judges them, below
      pres=0; _cl_file_present "$f" || pres=$?
      if (( pres == 1 )); then
        # R13: an absent slot's file must be missing (the lists never load it; one left here is a trap).
        [[ -e "$f" ]] && CL_ERR+=("$f is a file of a slot this app left out ($(_cl_file_slots "$f" | paste -sd' ')=absent in .oliva-app): delete it (git rm $f). A sync does not bring it back")
        continue
      fi
      (( pres == 0 )) || continue                 # the marker cannot be read: reported above
      if [[ ! -f "$f" ]]; then
        CL_ERR+=("$f is missing: it is one of Oliva $ver's compose files for a slot this app has, and every stack would run without it, silently. Restore it: git checkout <Oliva $ver's commit> -- $f")
        continue
      fi
      have="$(sha256sum -- "$f")"; have="${have%% *}"   # no `cut`: a caller's function of that name would run instead
      [[ "$have" == "$want" ]] || CL_ERR+=("$f differs from Oliva $ver's: Oliva's compose files are not edited in an app (a merge may also have carried an edit there). Move what is yours to compose.app.yml (every stack) or compose.override.yml (dev only), then restore it: git checkout <Oliva $ver's commit> -- $f")
    done < "$OLIVA_COMPOSE_SUMS"
    # A compose file no stack loads: not Oliva's, and not one of a custom backend's dev files for slots that exist
    # (a misspelt dev.<slot>.yml, a joint or a directory of the app's own). Nothing would say it is never read.
    local known x n ok
    known=" $(_ss_slots | awk '{ print $1 }' | tr '\n' ' ') "
    while IFS= read -r f; do
      grep -qE "^[0-9a-f]+[[:space:]]+${f//+/\\+}\$" "$OLIVA_COMPOSE_SUMS" && continue
      [[ -n "$kind" && "$f" == compose/backend/dev*.yml ]] && continue   # judged with the kind's
      ok=0; x="${f#compose/backend/dev.}"; x="${x%.yml}"
      if [[ "$f" == compose/backend/dev.*.yml ]] && _cl_app_owned "$f"; then
        ok=1
        IFS=+ read -ra _cl_need <<< "$x"
        (( ${#_cl_need[@]} )) || ok=0
        for n in "${_cl_need[@]}"; do [[ "$known" == *" $n "* && "$n" != backend && "$n" != gateway ]] || ok=0; done
      fi
      (( ok )) || CL_ERR+=("$f is under compose/ but no stack loads it: not one of Oliva's compose files$([[ "$f" == compose/backend/dev.*.yml ]] && echo ", and \"${x:-}\" does not name slots this backend runs in (dev.<slot>[+<slot>].yml; slots: ${known# })"). Move what you need to compose.app.yml (every stack) or compose.override.yml (dev only), then delete it")
    done < <(find compose -name '*.yml' -type f 2>/dev/null | LC_ALL=C sort)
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
