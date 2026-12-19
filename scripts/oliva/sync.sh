#!/usr/bin/env bash
#
# Sync de un fork con Oliva (upstream). Se corre DESDE EL FORK, en su raíz.
#
#   scripts/oliva/sync.sh check          # offline-friendly, segundos: ¿cuánto atrás estoy? + notas de upgrade
#   scripts/oliva/sync.sh start [ref]    # rama chore/oliva-sync-<versión>, merge de Oliva, clasifica conflictos
#   scripts/oliva/sync.sh locks          # regenera composer.lock / yarn.lock (durante o después del merge)
#   scripts/oliva/sync.sh verify         # = scripts/oliva/verify.sh (respeta OLIVA_VERIFY_SKIP)
#   scripts/oliva/sync.sh pending        # acciones de upgrade pendientes en esta máquina (lo usa doctor)
#   scripts/oliva/sync.sh ack            # da por hechas EN ESTA MÁQUINA las acciones de upgrade
#                                        # pendientes (las que muestran doctor y deploy.sh)
#
# Flujo completo: check → start → (resolver conflictos) → locks → git commit → verify
#                 → git switch main && git merge --no-ff chore/oliva-sync-… (flujo solo-dev, sin PR)
#                 → hacer las acciones [local]/[decisión] que muestra doctor → ack
# Las [host] se reconocen en cada host (deploy.sh las muestra allá). Ver lib/upgrade-guards.sh.
#
# El remote de Oliva se llama `oliva-upstream` (OLIVA_REMOTE para cambiarlo). Si no
# existe, `check`/`start` dicen cómo agregarlo.
set -euo pipefail
# The tree this engine runs from: the app's root in a normal run, the destination's extracted scripts under
# a hand-off (see sync_handoff). Oliva's data files are read from it, never from the app's tree (N1).
OLIVA_DATA_ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/slot-state.sh"   # the marker's one reader (scaffolding A1)
source "$(dirname "$0")/../lib/upgrade-guards.sh"
require_repo_root

UP="${OLIVA_REMOTE}/${OLIVA_BRANCH}"

# Under a hand-off this engine runs from a temporary copy of the destination's scripts, and removes it on
# exit: only that directory, only when this engine really runs from it and it lives under the temp root
# with the hand-off's prefix (N2). A normal run, or a variable pointing anywhere else, removes nothing.
handoff_cleanup() {
  local d="${OLIVA_SYNC_HANDED_OFF:-}" root
  [[ -n "$d" && -d "$d" ]] || return 0
  d="$(cd "$d" && pwd -P)"; root="$(cd "${TMPDIR:-/tmp}" && pwd -P)"
  [[ "$d" == "$OLIVA_DATA_ROOT" && "$d" == "$root"/oliva-sync.* ]] && rm -rf -- "$d"
  return 0
}
# EXIT alone covers SIGINT and SIGTERM: bash runs the EXIT trap when one of them ends it (measured in
# tests/sync-handoff.sh H5, with and without INT/TERM traps: same result).
[[ -z "${OLIVA_SYNC_HANDED_OFF:-}" ]] || trap handoff_cleanup EXIT

ensure_remote() {
  git remote get-url "$OLIVA_REMOTE" >/dev/null 2>&1 \
    || die "no existe el remote '$OLIVA_REMOTE'. Agregalo: git remote add $OLIVA_REMOTE $OLIVA_REMOTE_URL"
}

# Apps follow `release` (see OLIVA_BRANCH in lib.sh). An upstream older than 1.7.0 has no
# such branch: fall back to `main`, out loud, so a sync never silently follows nothing.
#
# X39 (measured 2026-12-05): a stale local ref (e.g. a leftover refs/remotes/<remote>/release/<old-branch>,
# from a deleted remote branch or a non-standard refspec used before) makes `git fetch … release` fail with
# "cannot lock ref" EVEN THOUGH the branch exists upstream and the network is fine. The old code read any
# fetch failure as "no release branch, or no network" and silently fell back — to `main` (merging Oliva's own
# project files into the app) when no local ref existed yet, or to a stale local `release` (an old Oliva,
# believed current) when one did. Both are silent wrong merges, not "offline". So: never infer the branch's
# existence from whether the fetch worked — ask the remote directly with `ls-remote`, which fails on its own
# when there really is no network, and only then is "offline, use what's local" a safe conclusion.
fetch_upstream() {
  local err
  if err="$(git fetch "$OLIVA_REMOTE" "$OLIVA_BRANCH" 2>&1)"; then return 0; fi
  if git ls-remote --exit-code --heads "$OLIVA_REMOTE" "$OLIVA_BRANCH" >/dev/null 2>&1; then
    # The branch exists upstream: the fetch failed for a local reason (a stale ref, a lock), not
    # "no such branch" and not "offline" (ls-remote just reached the remote fine). Falling back here
    # would merge the wrong thing with nothing to show for it.
    die "git fetch $OLIVA_REMOTE $OLIVA_BRANCH failed, although the branch exists upstream (network is fine):
  ${err:-(no output)}
This is local git state, usually a stale remote-tracking ref. Try:
  git remote prune $OLIVA_REMOTE
and run this again."
  fi
  if git rev-parse -q --verify "refs/remotes/$UP" >/dev/null; then
    warn "no pude confirmar si $OLIVA_REMOTE tiene la rama '$OLIVA_BRANCH' (¿sin red? ${err:-}). Uso lo último conocido."
    return 0
  fi
  warn "$OLIVA_REMOTE has no '$OLIVA_BRANCH' branch (an Oliva older than 1.7.0?). Falling back to main."
  UP="${OLIVA_REMOTE}/main"
  git fetch -q "$OLIVA_REMOTE" main 2>/dev/null \
    || warn "no pude hacer fetch de $OLIVA_REMOTE (¿sin red?). Uso lo último conocido."
}

# The identity rule. Applied after EVERY merge of Oliva, whether it conflicted or not.
#   - docs/oliva/ is product: taken from Oliva.
#   - each identity path the app had before the merge is restored from that commit,
#     existence included.
# Why not trust the merge: when Oliva moved its guide from AGENTS.md to docs/oliva/, git saw a
# rename and carried each app's OWN AGENTS.md into the file Oliva owns, leaving the app
# without one; an app that had never edited README.md simply lost it. Rename detection
# cannot be switched off on the git versions in use (tried on 2.43). Measured on copies of
# three real apps: with this rule the first sync leaves only unrelated conflicts and the
# next ones none.
apply_identity_rule() {
  local pre="$1" ref="$2" f restored=0
  if git cat-file -e "$ref:docs/oliva" 2>/dev/null; then
    git checkout -q "$ref" -- docs/oliva/
  fi
  while IFS= read -r f; do
    git cat-file -e "$pre:$f" 2>/dev/null || continue
    if [[ -e "$f" ]] && git diff --quiet "$pre" -- "$f" 2>/dev/null \
       && ! grep -qxF "$f" <<< "$(git diff --name-only --diff-filter=U)"; then
      continue    # untouched by the merge
    fi
    git checkout -q "$pre" -- "$f"
    (( restored )) || { echo; echo "── Identity: these files are this app's, Oliva does not write them ──"; }
    echo "   [YOURS]  $f  → kept yours"
    restored=1
  done < <(identity_paths)
  return 0
}

# The slot rule (docs/roadmap/epics/E-backend-slot.md, phase C, QC4). Applied after EVERY merge
# of Oliva, like the identity rule. A slot the app replaced (`<slot>=custom` in .oliva-app) owns
# the paths scripts/oliva/slot-paths.txt lists for it: they go back exactly as they were before
# the merge, existence included. Why: a custom backend kept receiving the default's files. Measured
# (epic, M1): 5 conflicts on a patch release, and a NEW Oliva file landing in the app's backend/
# with no conflict at all. The list is read from the version being merged (a path Oliva hands to
# a slot from now on is honoured at once), falling back to this checkout's.
#
# Since scaffolding B7 the same rule keeps an ABSENT slot absent: its paths (scripts/oliva/slot-absent-paths.txt,
# globs, read as git pathspecs) go back to the pre-merge tree too, which for an absent slot is "not there". A file
# Oliva adds or changes there never lands (a modify/delete conflict is resolved as deleted, said), so a sync never
# turns the compose-layout guard red (R13). A pre-1.15.0 ref has no absent list: this checkout's is read.
#
# And since 1.16.0 for a slot filled by an official kind: Oliva's merge carries the DEFAULT's files there, which are
# not this app's. They are left out the same way; what changed in the kind itself comes next (scripts/lib/kind-sync.sh).
SLOT_REF=""
slot_paths_custom() {   # <slot>\t<path>, for every slot the default does not fill (replaced, or an official kind)
  local slot path
  while read -r slot path; do
    [[ -z "$slot" || "$slot" == \#* ]] && continue
    if slot_owned_by_app "$slot" || [[ -n "$(oliva_kind "$slot")" ]]; then printf '%s\t%s\n' "$slot" "$path"; fi
  done < <( { [[ -n "$SLOT_REF" ]] && git show "$SLOT_REF:$OLIVA_SLOT_PATHS" 2>/dev/null; } || cat "$(oliva_data_file "$OLIVA_SLOT_PATHS")" 2>/dev/null)
  # X33 (1.13.2): without this the loop's status is its last `[[ … ]]`, false in a default app, and
  # `rows="$(slot_paths_custom)"` killed the sync under `set -e` right after the merge, silently.
  return 0
}
# Both tables, read once per ref: asked again for every file of the drift list, they were most of a sync's time
# (34 s in an app with a kind, 2026-12-19). cmd_start loads them before anything asks.
CUSTOM_ROWS="" ABSENT_ROWS="" SLOT_ROWS_FOR="-"
slot_rows() {
  [[ "$SLOT_ROWS_FOR" != "$SLOT_REF" ]] || return 0
  CUSTOM_ROWS="$(slot_paths_custom)"; ABSENT_ROWS="$(slot_paths_absent)"; SLOT_ROWS_FOR="$SLOT_REF"
}
in_custom_slot() {      # in_custom_slot <file> → 0 when a replaced slot owns it
  local slot path
  slot_rows
  while IFS=$'\t' read -r slot path; do
    [[ -n "$path" && "$1" == "$path"* ]] && return 0
  done <<< "$CUSTOM_ROWS"
  return 1
}
slot_paths_absent() {   # <slot>\t<pattern>, for every slot this app left out
  local slot pat gone
  # The absent slots, read once; the reader's error is printed (cmd_start checked the marker before the merge).
  gone=" $(oliva_states | sed -n 's/=absent$//p' | tr '\n' ' ') "
  [[ "$gone" == "  " ]] && return 0
  while read -r slot pat; do
    [[ -z "$slot" || "$slot" == \#* || -z "$pat" ]] && continue
    [[ "$gone" == *" $slot "* ]] && printf '%s\t%s\n' "$slot" "$pat"
  done < <( { [[ -n "$SLOT_REF" ]] && git show "$SLOT_REF:$OLIVA_SLOT_ABSENT_PATHS" 2>/dev/null; } || cat "$(oliva_data_file "$OLIVA_SLOT_ABSENT_PATHS")" 2>/dev/null)
  return 0
}
in_absent_slot() {      # in_absent_slot <file> → 0 when an absent slot's pattern covers it
  local slot pat
  slot_rows
  while IFS=$'\t' read -r slot pat; do
    # shellcheck disable=SC2053  # the pattern is a glob on purpose
    [[ -n "$pat" ]] && [[ "$1" == $pat || "$1" == $pat/* ]] && return 0
  done <<< "$ABSENT_ROWS"
  return 1
}
in_kept_slot() { in_custom_slot "$1" || in_absent_slot "$1"; }   # a path the sync leaves as the app has it
apply_slot_rule() {
  local pre="$1" ref="$2" base slot path f added changed shown=0 rows absent ashown=0
  SLOT_REF="$ref"; slot_rows
  oliva_marker_check || die "fix .oliva-app before syncing: the slot rule cannot tell what this app replaced."
  rows="$CUSTOM_ROWS" absent="$ABSENT_ROWS"
  # An absent slot with no pattern would keep nothing, silently: the data must name each one.
  for slot in $(oliva_states | sed -n 's/=absent$//p'); do
    grep -q "^$slot"$'\t' <<< "$absent" || die "scripts/oliva/slot-absent-paths.txt names nothing for the absent $slot: the sync cannot keep it absent. Nothing was committed; git merge --abort undoes the merge."
  done
  [[ -n "$rows" || -n "$absent" ]] || return 0
  base="$(git merge-base "$pre" "$ref")"
  while IFS=$'\t' read -r slot path; do
    [[ -n "$slot" ]] || continue
    changed="$(git diff --name-status "$base" "$ref" -- "$path")"
    keep_as_pre "$pre" "$path"
    [[ -n "$changed" ]] || continue
    (( ashown )) || { echo; echo "── Absent slots: Oliva's files for them were NOT brought (the app left them out) ──"; ashown=1; }
    echo "   [$slot=absent]  $path  ($(wc -l <<< "$changed") file(s) changed upstream, left out)"
  done <<< "$absent"
  [[ -n "$rows" ]] || return 0
  while IFS=$'\t' read -r slot path; do
    changed="$(git diff --name-status "$base" "$ref" -- "$path")"
    keep_as_pre "$pre" "$path"
    if [[ -n "$changed" && -n "$(oliva_kind "$slot")" ]]; then
      echo "   [$slot=$(oliva_kind "$slot")]  $path: the default $slot's changes left out ($(wc -l <<< "$changed") file(s); this app does not run it)"
    elif [[ -n "$changed" ]]; then
      (( shown )) || { echo; echo "── Replaced slots: these paths are this app's; Oliva's changes there were NOT applied ──"; shown=1; }
      echo "   [$slot=custom]  $path  ($(wc -l <<< "$changed") file(s) changed upstream):"
      sed -n '1,15p' <<< "$changed" | sed 's/^/      /'
      (( $(wc -l <<< "$changed") > 15 )) && echo "      … (git diff --name-status $base $ref -- $path)"
      echo "      Your $slot is yours: if one of these is a contract change, docs/oliva/UPGRADING.md says what it must do."
    fi
  done <<< "$rows"
  # A file Oliva MOVED out of a replaced slot (phase B moved the public-secrets list from
  # backend/frankenphp/ to scripts/oliva/): the app had deleted the source, so git reports a
  # rename/delete conflict at the destination, outside the slot. The app never had that file:
  # nothing of its own to keep, take Oliva's. Measured on 1.10.0 → 1.12.1 (epic, M5).
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    in_custom_slot "$f" && continue
    git cat-file -e "$pre:$f" 2>/dev/null && continue
    git cat-file -e "$ref:$f" 2>/dev/null || continue
    git checkout -q "$ref" -- "$f" && git add -- "$f"
    (( shown )) || { echo; echo "── Replaced slots ──"; shown=1; }
    echo "   [moved out of a replaced slot]  $f  → taken from Oliva (this app never had it)"
  done < <(git diff --name-only --diff-filter=U)
  return 0
}

# keep_as_pre <pre> <pathspec>: the paths it covers go back exactly as they were in <pre>, existence included.
# Removes from the work tree ONLY what the merge brought and the app did not have: the index after the merge
# minus the pre-merge tree. Never `git ls-files --others`: it lists ignored files too, and a local .env under the
# slot would go. A pathspec may be a glob (an absent slot's pattern): every file <pre> had under it is restored.
keep_as_pre() {
  local pre="$1" path="$2" added f
  added="$(comm -13 <(git ls-tree -r --name-only "$pre" -- "$path" | sort) <(git ls-files -- "$path" | sort -u))"
  git rm -rq --cached --ignore-unmatch -- "$path" >/dev/null
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    rm -f -- "$f"
    rmdir -p --ignore-fail-on-non-empty -- "$(dirname -- "$f")" 2>/dev/null || true
  done <<< "$added"
  git ls-tree -r -z --name-only "$pre" -- "$path" | xargs -0 -r git checkout -q "$pre" --
}

upstream_version() { git show "${1:-$UP}:OLIVA_VERSION" 2>/dev/null || echo "0.0.0"; }

# ── hand-off (OS9, 1.14.2) ─────────────────────────────────────────────────────
# #55: a sync used to be run by the app's PREVIOUS sync.sh, so every change to the sync's own logic reached
# an app one hop late. From 1.14.2, `start` runs the destination's engine: it extracts the ref's
# scripts/oliva and scripts/lib into a temporary directory and execs its sync.sh, from the app's root.
# This function is frozen in every app that has it, so it does only that (N3): what it checks is what it
# needs to decide, everything else is the destination's. Never from `check` (N13: doctor runs it each
# session; nothing of a ref runs before you ask for the merge).
OLIVA_SYNC_PROTOCOL=1       # what this engine passes: `sync.sh start <ref>`, cwd the app's root, the vars below
HANDOFF_TMP=""
sync_handoff() {            # returns when this engine merges; otherwise execs the destination's
  local ref="$1" mine theirs proto
  [[ -z "${OLIVA_SYNC_HANDED_OFF:-}" ]] || return 0                 # already the destination's: no chain
  mine="$(local_oliva_version)"; theirs="$(upstream_version "$ref")"
  version_lt "$mine" "$theirs" || return 0                           # not newer: this engine is the right one
  proto="$(git show "$ref:scripts/oliva/sync-engine.version" 2>/dev/null | tr -d '[:space:]')" || proto=""
  if [[ -z "$proto" ]]; then
    info "Oliva $theirs predates the sync hand-off: merging with this checkout's engine (Oliva $mine)."
    return 0
  fi
  [[ "$proto" == "$OLIVA_SYNC_PROTOCOL" ]] \
    || die "Oliva $theirs's sync engine speaks hand-off protocol '$proto'; this one (Oliva $mine) speaks $OLIVA_SYNC_PROTOCOL. Nothing was changed. Its docs/oliva/UPGRADING.md names the version to sync to first: scripts/oliva/sync.sh start <that version>"
  { [[ "$ref" == "$OLIVA_REMOTE"/* ]] || git merge-base --is-ancestor "$ref" "$UP" 2>/dev/null; } \
    || warn "$ref is not on $OLIVA_REMOTE/$OLIVA_BRANCH: its own sync engine runs now, as code you chose to merge."
  HANDOFF_TMP="$(mktemp -d "${TMPDIR:-/tmp}/oliva-sync.XXXXXX")" || die "could not create a temporary directory for the hand-off."
  trap 'rm -rf -- "$HANDOFF_TMP"' EXIT     # also on SIGINT/SIGTERM (H5); exec drops it, the destination cleans up
  git archive "$ref" scripts/oliva scripts/lib | tar -x -C "$HANDOFF_TMP" \
    && [[ -f "$HANDOFF_TMP/scripts/oliva/sync.sh" ]] || die "could not extract the sync engine of $ref. Nothing was changed."
  info "handing off to the sync engine of Oliva $theirs (this checkout's is $mine)"
  OLIVA_SYNC_HANDED_OFF="$HANDOFF_TMP" OLIVA_SYNC_FROM="$mine" exec bash "$HANDOFF_TMP/scripts/oliva/sync.sh" start "$ref"
}

# Imprime las secciones de docs/oliva/UPGRADING.md de <ref> más nuevas que <versión local>: compared as versions,
# so a local version the document does not have (a checkout ahead of <ref>) prints nothing, not the whole history.
# An action labelled for another slot state (`slot: backend=default` in a custom app) is marked,
# never hidden: the app sees what changed and that it is not for it.
upgrade_notes() {
  local ref="$1" since="$2" doc
  # Captured first: awk stops at the local version's section, and a `git show | awk` cut short is a SIGPIPE
  # that pipefail turns into a dead sync (exit 141, measured on CI with the 92 KB UPGRADING.md of 1.15.0).
  doc="$(git show "$ref:docs/oliva/UPGRADING.md" 2>/dev/null)" || return 0
  local older; older="$(git show "$ref:docs/oliva/UPGRADING-archive.md" 2>/dev/null)" || older=""   # 1.15.0 on; a ref before has none
  doc+=$'\n'"$older"
  awk -v since="$since" -v slots=" $(oliva_states | paste -sd' ') " '
    function newer(a, b,   x, y, i) { split(a, x, "."); split(b, y, "."); for (i = 1; i <= 3; i++) { if (x[i] + 0 != y[i] + 0) return x[i] + 0 > y[i] + 0 } return 0 }
    /^# / { printing = 0 }                                     # the title of a file (the archive follows): never a note
    /^## [0-9]+\.[0-9]+\.[0-9]+/ { printing = newer($2, since) }
    printing && /^- \[[^]]*slot: *[a-z-]+=[a-z]+/ {
      sl = $0; sub(/^.*slot: */, "", sl); sub(/[],].*$/, "", sl)
      if (!index(slots, " " sl " ")) { print $0 "   ← only for " sl " apps: not this one"; next }
    }
    printing' <<< "$doc" | sed 's/^/   /'
}

is_owned() {
  local f="$1" p
  while IFS= read -r p; do
    [[ -z "$p" || "$p" == \#* ]] && continue
    if [[ "$p" == */ ]]; then [[ "$f" == "$p"* ]] && return 0
    else [[ "$f" == "$p" ]] && return 0; fi
  done < <(git show "${OWNED_REF:-HEAD}:scripts/oliva/owned-paths.txt" 2>/dev/null || cat "$OLIVA_DATA_ROOT/scripts/oliva/owned-paths.txt" 2>/dev/null)
  return 1
}

# require_ref <ref>: the ref names a commit here, or the sync stops before anything (X48). An unknown ref used to read
# as "nothing to bring" with exit 0: `git rev-list --count HEAD..<ref>` failed, the count was empty, and the test
# fell through to "up to date". The tags are not fetched for the app on purpose: an app's own tag of the same name
# (its own v1.0.0) would make every fetch fail ("would clobber existing tag"). The message names the one fetch.
require_ref() {
  git rev-parse -q --verify "$1^{commit}" >/dev/null && return 0
  if [[ "$1" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    die "$1 is not in this repository: Oliva's version tags are not fetched by the sync. Bring that one, then run this again:
  git fetch $OLIVA_REMOTE tag $1 --no-tags
  scripts/oliva/sync.sh start $1
Nothing was changed."
  fi
  die "$1 is not a commit in this repository (a typo? an Oliva ref is $OLIVA_REMOTE/<branch> or a version tag vX.Y.Z). Nothing was changed."
}

# ── check ──────────────────────────────────────────────────────────────────────
cmd_check() {
  ensure_remote; fetch_upstream
  local mine theirs behind oldest
  mine="$(local_oliva_version)"; theirs="$(upstream_version)"
  behind="$(git rev-list --count HEAD.."$UP")"
  if (( behind == 0 )); then
    echo "oliva: al día (Oliva $mine)."
    return 0
  fi
  # `sed -n 1p`, never `head -1`: head closes the pipe after one line, git log gets SIGPIPE,
  # and under `set -o pipefail` the 141 kills this script before it prints anything (X17,
  # measured with a fork 76 commits behind). sed reads to the end. Same rule for every
  # `| head` in Oliva's scripts.
  oldest="$(git log --reverse --format=%cs HEAD.."$UP" | sed -n 1p)"
  echo "oliva: este fork está en Oliva ${mine/0.0.0/<1.1 (sin OLIVA_VERSION)} y upstream en $theirs:"
  echo "       $behind commits sin traer, el más viejo del $oldest. Sync: scripts/oliva/sync.sh start"
  local notes; notes="$(upgrade_notes "$UP" "$mine")"
  [[ -n "$notes" ]] && { echo; echo "   Notas de upgrade pendientes (docs/oliva/UPGRADING.md):"; echo "$notes"; }
  return 0
}

# ── start ──────────────────────────────────────────────────────────────────────
cmd_start() {
  ensure_remote
  # Fetch, locate, hand off (N3): everything after this line is the destination's engine from 1.14.2 on.
  [[ -n "${OLIVA_SYNC_HANDED_OFF:-}" ]] || fetch_upstream
  require_ref "${1:-$UP}"
  sync_handoff "${1:-$UP}"
  [[ -z "${OLIVA_SYNC_HANDED_OFF:-}" ]] || info "sync engine: Oliva $(upstream_version "${1:-$UP}")'s (handed off from Oliva ${OLIVA_SYNC_FROM:-?})"
  [[ ! -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] || die "ya hay un merge en curso. Terminalo (o git merge --abort)."
  require_clean_tree
  require_writable_tree
  # Before anything is merged: a slot state Oliva cannot read would leave the slot rule unable to
  # tell what is the app's, halfway through a merge.
  oliva_marker_check || die "fix .oliva-app before syncing: the slot rule cannot tell what this app replaced."
  local ref="${1:-$UP}" mine theirs branch pre
  mine="$(local_oliva_version)"; theirs="$(upstream_version "$ref")"
  local ahead; ahead="$(git rev-list --count HEAD.."$ref")" || die "could not compare HEAD with $ref (above): nothing was changed."
  (( ahead > 0 )) || { info "nada para traer: ya incluye $ref."; return 0; }

  # rerere: git recuerda cómo resolviste cada conflicto y lo reaplica en el próximo sync.
  git config rerere.enabled true
  git config rerere.autoupdate true

  branch="chore/oliva-sync-${theirs}"
  # An official backend: where its files came from, and every reason not to touch them, before anything changes (C3).
  local kind; kind="$(oliva_kind backend)" || die "fix .oliva-app before syncing."
  SLOT_REF="$ref"; slot_rows
  if [[ -n "$kind" ]]; then
    source "$(dirname "$0")/../lib/kind-sync.sh"
    kind_sync_prepare "$ref" "$theirs" || exit 1
  fi
  git show-ref -q --verify "refs/heads/$branch" && branch="${branch}-$(date +%Y%m%d%H%M)"
  git switch -q -c "$branch"
  info "rama $branch — merge de $ref (Oliva $theirs) sobre Oliva $mine"

  local notes; notes="$(upgrade_notes "$ref" "$mine")"
  if [[ -n "$notes" ]]; then
    echo; echo "── Notas de upgrade (leer ANTES de resolver) ──"; echo "$notes"; echo
  fi

  # Antes del merge: si este checkout no tiene estado de acciones de upgrade, se siembra con
  # la versión de antes del sync, así lo que trae el merge queda pendiente en `doctor`.
  seed_acked_version

  pre="$(git rev-parse HEAD)"
  local merged=0 msg
  msg="merge: sync Oliva ${theirs} into $(basename "$PWD")"
  # Never committed by git: the rules below are part of the merge, and one of them may leave a conflict in a merge git
  # found clean. Committed first and amended after, that conflict had no merge to belong to (M1).
  git merge --no-ff --no-commit --no-edit -m "$msg" "$ref" && merged=1
  [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]] \
    || die "git did not start the merge (above). Nothing was merged: fix what it says, then git switch - && git branch -D $branch, and run this again."
  apply_identity_rule "$pre" "$ref"
  apply_slot_rule "$pre" "$ref"
  if [[ -n "$kind" ]]; then kind_sync_apply; fi
  if [[ -z "$(git diff --name-only --diff-filter=U)" ]]; then
    git commit -q --no-edit || die "git refused the merge commit (above; a hook of this app's?). The merge is staged: fix it, then git commit --no-edit, or git merge --abort."
  fi
  if [[ -n "$(git diff --name-only --diff-filter=U)" ]]; then merged=0; fi
  if (( merged )); then
    info "merge LIMPIO."
  elif [[ -z "$(git diff --name-only --diff-filter=U)" ]]; then
    # Only identity paths (or docs/oliva/) conflicted, and the rule settled them.
    info "merge complete: the only conflicts were in identity paths or replaced slots, settled by rule."
  else
    echo
    echo "── Conflictos ──"
    local f
    OWNED_REF="$ref"
    while IFS= read -r f; do
      if [[ -n "$kind" ]] && kind_sync_advice "$f" > /dev/null; then echo "   [BACKEND] $f  → $(kind_sync_advice "$f")"; continue; fi
      case "$f" in
        agent-commits.md|commits.md)
          echo "   [FORK]   $f  → es el log del proyecto, no se mezcla con el de Oliva: git checkout --ours -- $f";;
        backend/composer.lock|frontend/yarn.lock)
          echo "   [LOCK]   $f  → no lo resuelvas a mano: scripts/oliva/sync.sh locks";;
        backend/symfony.lock)
          echo "   [LOCK]   $f  → combinar a mano (registro de recipes; casi siempre: unión de ambos)";;
        *)
          # 1.14.0 renamed the compose files. An edit of the app's in an old one is NOT moved by hand into a
          # new file (git's pairing of the renames varies, N8; a kept old override is loaded silently, N9):
          # ./oliva init --adopt reads it from git history and proves where it lands.
          if [[ " docker-compose.yml docker-compose.override.yml docker-compose.prod.yml docker-compose.staging.yml docker-compose.shared-infra.yml " == *" $f "* ]] \
             && git cat-file -e "$ref:compose.base.yml" 2>/dev/null && ! git cat-file -e "$ref:$f" 2>/dev/null; then
            echo "   [LAYOUT] $f  → a file of the compose layout before 1.14.0, which Oliva removed: git rm $f"
            echo "            Do not copy your edits anywhere by hand: after the merge commit, ./oliva init --adopt"
            echo "            reads them from git history, carries them to compose.override.yml and proves it."
          elif [[ "$f" == compose.yaml || "$f" =~ ^compose\.(base|prod|staging|shared-infra)\.yml$ || "$f" =~ ^compose/[^/]+/dev\.yml$ ]] \
               && ! git cat-file -e "$pre:compose.base.yml" 2>/dev/null; then
            # The same crossing, with git pairing an old file to a new one (N8): the conflict lands in Oliva's file.
            echo "   [LAYOUT] $f  → Oliva's new compose file, which git paired with an old one of yours: git checkout --theirs -- $f"
            echo "            Your edits are not lost: after the merge commit, ./oliva init --adopt reads them from git"
            echo "            history, carries them to compose.override.yml and proves it."
          elif is_owned "$f"; then
            # NUNCA sugerir theirs a ciegas: el fork pudo haber agregado algo que necesita
            # (caso real: bcmath en backend/Dockerfile). Mostrar qué cambió el fork.
            echo "   [OLIVA]  $f  → es del framework. Lo que el FORK cambió desde el último sync:"
            git diff "$(git merge-base HEAD MERGE_HEAD)" HEAD -- "$f" \
              | grep -E '^[+-][^+-]' | grep -vE '^[+-][[:space:]]*(#|//|$)' | sed -n '1,12p' | sed 's/^/              /'
            echo "            Si son solo comentarios o lo mismo que trae Oliva: git checkout --theirs -- $f"
            echo "            Si es algo que el fork necesita: moverlo a su extension point (UPGRADING.md)"
            echo "            o backportearlo a Oliva, y recién ahí tomar theirs."
          else
            echo "   [MANUAL] $f  → combinar: mantener lo del fork + traer lo nuevo de Oliva"
          fi;;
      esac
    done < <(git diff --name-only --diff-filter=U)
    echo
    echo "   Después: resolver composer.json/package.json si aparecen, scripts/oliva/sync.sh locks,"
    echo "   git add -A && git commit --no-edit, y scripts/oliva/sync.sh verify."
  fi

  # Drift: archivos de Oliva que el fork editó desde el último sync (fuente de conflictos).
  local fork_head base drift=()
  if [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]]; then fork_head=HEAD; else fork_head=HEAD^1; fi
  base="$(git merge-base "$fork_head" "$ref")"
  OWNED_REF="$ref"
  # Solo cuenta si además difiere de Oliva: un cambio idéntico en los dos lados no es drift.
  while IFS= read -r f; do
    ! in_kept_slot "$f" && is_owned "$f" && ! git diff --quiet "$fork_head" "$ref" -- "$f" && drift+=("$f")
  done < <(git diff --name-only "$base" "$fork_head")
  if (( ${#drift[@]} )); then
    echo
    echo "── Drift: archivos de Oliva que este fork tiene distintos (ver scripts/oliva/owned-paths.txt) ──"
    printf '   %s\n' "${drift[@]}"
    echo "   Si es intencional, documentalo en el AGENTS.md del fork; si no, alinealo con Oliva."
  fi

  local changed_manifests
  changed_manifests="$(git diff --name-only "$base" "$ref" -- backend/composer.json frontend/package.json backend/composer.lock frontend/yarn.lock \
    | while IFS= read -r f; do in_kept_slot "$f" || echo "$f"; done | tr '\n' ' ')"
  if [[ -n "$changed_manifests" ]]; then
    echo
    info "Oliva cambió dependencias ($changed_manifests) → corré scripts/oliva/sync.sh locks"
  fi
  is_app && sync_compose_state "$ref"
  is_app || warn "this app is not initialized (no $OLIVA_APP_MARKER). Once the merge is committed, here, before verify: ./oliva init --adopt"
  info "al terminar: scripts/oliva/sync.sh verify y, si pasa, git switch main && git merge --no-ff $branch"
}

# The app's compose list after the merge (scaffolding B1, OS17). From 1.15.0 dev's list is compose.state.yml,
# rendered from .oliva-app, and the marker records the layout. This engine (the destination's, OS9) does it:
#   - an app on the 1.14.0 layout: render, record the new layout (the crossing asks nothing else of it);
#   - an app on the destination's layout: render again (Oliva's files may have changed what a state loads);
#   - an app before 1.14.0 (its own docker-compose edits to carry): ./oliva init --adopt, as before.
# Staged with a merge in progress; committed on its own when the merge already was.
sync_compose_state() {
  local ref="$1" ref_layout app_layout what=""
  # A destination before 1.14.0 has no compose-layout.sh: git show fails, and under pipefail + set -e the
  # assignment would end the sync (rc 128) after its merge. No layout there: nothing to render.
  ref_layout="$(git show "$ref:scripts/lib/compose-layout.sh" 2>/dev/null | sed -n 's/^OLIVA_COMPOSE_LAYOUT="\(.*\)"$/\1/p')" || ref_layout=""
  [[ -n "$ref_layout" ]] || return 0
  grep -q compose.state.yml compose.yaml 2>/dev/null || return 0   # a destination without a state file
  app_layout="$(oliva_marker_get compose_layout 2>/dev/null)" || app_layout=""   # reader-error-shown: init --adopt and verify name it
  if [[ -z "$app_layout" ]] || ls docker-compose*.yml >/dev/null 2>&1; then
    info "this merge brings the $ref_layout compose layout: once the merge is committed, here, before verify: ./oliva init --adopt"
    return 0
  fi
  if ! ( source scripts/lib/compose-files.sh && oliva_render_state ); then
    warn "could not render compose.state.yml (above): once the merge is committed, here, before verify: ./oliva init --adopt"
    return 0
  fi
  if [[ "$app_layout" != "$ref_layout" ]]; then
    oliva_marker_set compose_layout "$ref_layout" || { warn "could not record the $ref_layout layout in $OLIVA_APP_MARKER (above): ./oliva init --adopt"; return 0; }
    what="the $ref_layout compose layout: compose.state.yml rendered from $OLIVA_APP_MARKER, the layout recorded"
  fi
  git add compose.state.yml "$OLIVA_APP_MARKER"
  if git diff --cached --quiet -- compose.state.yml "$OLIVA_APP_MARKER"; then return 0; fi
  [[ -n "$what" ]] || what="compose.state.yml rendered again from $OLIVA_APP_MARKER (Oliva's compose files changed)"
  if [[ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]]; then
    info "$what: staged with the merge"
  else
    git commit -q -m "sync: $what" -- compose.state.yml "$OLIVA_APP_MARKER" && info "$what: committed after the merge" \
      || warn "$what: staged, but git refused the commit (above): git commit -m \"sync: compose state\""
  fi
}

# ── locks ──────────────────────────────────────────────────────────────────────
# composer.lock: se parte del lock del FORK y se le re-aplican solo los paquetes que
# Oliva cambió entre la base y su versión ("replay" de los bumps de upstream). Así no
# se arrastran updates que nadie pidió en los paquetes propios del fork.
# yarn.lock: yarn 1 resuelve solo un lock con marcadores de conflicto al instalar; si
# el fork no tenía lock, se genera contra SU package.json.
cmd_locks() {
  local gitdir ours theirs base
  gitdir="$(git rev-parse --git-dir)"
  if [[ -f "$gitdir/MERGE_HEAD" ]]; then ours=HEAD; theirs=MERGE_HEAD
  elif git rev-parse -q --verify HEAD^2 >/dev/null; then ours=HEAD^1; theirs=HEAD^2
  else die "no hay merge en curso ni el último commit es un merge: no sé contra qué regenerar."
  fi
  base="$(git merge-base "$ours" "$theirs")"

  local php=1 bstate fe=1
  bstate="$(oliva_state backend)" || die "fix .oliva-app first."
  [[ "$(oliva_state frontend)" == absent ]] && fe=0
  slot_is_oliva_default backend || php=0
  for manifest in backend/composer.json frontend/package.json; do
    [[ -f "$manifest" ]] || continue
    grep -qE '^(<<<<<<<|>>>>>>>)' "$manifest" && die "$manifest tiene marcadores de conflicto: resolvelo primero."
  done
  (( php )) && require_bounded_constraints

  # composer
  if [[ "$bstate" == absent ]]; then
    info "SKIP composer (backend absent)"
  elif (( ! php )); then
    info "SKIP composer (backend=$bstate: not Oliva's PHP, its dependencies are its own)"
  elif ! git diff --quiet "$base" "$theirs" -- backend/composer.lock backend/composer.json \
     || grep -qE '^(<<<<<<<|>>>>>>>)' backend/composer.lock; then
    local pkgs
    pkgs="$(comm -13 <(composer_lock_versions "$base") <(composer_lock_versions "$theirs") | awk '{print $1}' | sort -u | tr '\n' ' ')"
    git show "$ours:backend/composer.lock" > backend/composer.lock
    if [[ -n "${pkgs// }" ]]; then
      info "composer: re-aplicando bumps de Oliva: $pkgs"
      # shellcheck disable=SC2086
      run_composer update "$IGNORE_EXT" --no-install --no-scripts --with-dependencies $pkgs
    else
      info "composer: Oliva no cambió versiones; solo refresco el content-hash"
      run_composer update "$IGNORE_EXT" --no-install --no-scripts --lock
    fi
    git add backend/composer.lock
  else
    info "composer: sin cambios de Oliva."
  fi

  # yarn
  if (( ! fe )); then
    info "SKIP yarn (frontend absent)"
  elif [[ -f frontend/yarn.lock ]] || git cat-file -e "$theirs:frontend/yarn.lock" 2>/dev/null; then
    if ! git diff --quiet "$base" "$theirs" -- frontend/yarn.lock frontend/package.json \
       || grep -qE '^(<<<<<<<|>>>>>>>)' frontend/yarn.lock 2>/dev/null; then
      info "yarn: regenerando frontend/yarn.lock contra el package.json del fork"
      run_yarn install
      git add frontend/yarn.lock
    else
      info "yarn: sin cambios de Oliva."
    fi
  fi

  if [[ -f "$gitdir/MERGE_HEAD" ]]; then
    info "locks listos y en staging. Seguí: resolver lo que quede, git add -A && git commit --no-edit"
  else
    info "locks regenerados. Commitealos: git commit -m 'chore: regenerate lockfiles after Oliva sync'"
  fi
}

case "${1:-}" in
  check)  cmd_check ;;
  start)  shift; cmd_start "$@" ;;
  locks)  cmd_locks ;;
  verify) exec "$(dirname "$0")/verify.sh" ;;
  ack)    ack_upgrade_actions ;;
  pending)
    show_pending_upgrade_actions "local host decisión decision" \
      && echo "   ninguna (reconocidas hasta Oliva $(oliva_acked_version))"
    exit 0 ;;
  *) sed -n '3,19p' "$0"; exit 1 ;;
esac
