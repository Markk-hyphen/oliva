# shellcheck shell=bash
# `./oliva init --adopt`, the compose layout half (E-backend-slot phase D, OD6; runbook N8-N13). Sourced by
# scripts/oliva/init.sh after lib.sh. Brings a checkout that crossed into 1.14.0 (the merge done and committed,
# by whichever sync.sh) to the new layout:
#
#   - the app's edits to docker-compose.override.yml, read from HISTORY (the commit before the crossing, against
#     Oliva at the app's version), never from what git did with the file (N8): services it added are copied as
#     text (comments and ${VAR} kept), changes to Oliva's services are copied from the resolved `config`;
#     all of it goes to compose.override.yml (dev only, as the old override was), never to compose.app.yml;
#   - in an app with its own backend, the five backend-image services' blocks go to compose/backend/dev.yml,
#     dev.queue.yml (worker) and dev.scheduler.yml (scheduler), split like a birth writes them (R24);
#   - Oliva's compose files restored to Oliva's at this version; the old layout's files removed.
#
# Proven before anything is written, in a scratch worktree: for every stack, what the app changes against
# Oliva after the migration equals what it changed before it (dev), or nothing (prod, shared, staging).
# Stops, naming each, on what cannot be placed faithfully: a removal of something of Oliva's, an edit that
# carries a variable, an edit Oliva also made since, a service name Oliva now uses, a YAML anchor, an edit
# outside the override, a change made after the merge outside the override's lines, a key the layer rules
# refuse even in dev. A stop writes nothing.
#
# Values are compared in memory and never printed: keys, service names and file names only.
#
#   adopt_layout_plan    rc 0: planned and proven (AL_* filled, AL_T the scratch worktree); rc 1: stopped
#                        (AL_STOP). Call it with `set +e`: its checks are conditions, not errors.
#   adopt_layout_apply   copies the plan into the checkout, records the layout in .oliva-app (no commit)
#   adopt_layout_cleanup removes the scratch worktree

source "$(dirname "${BASH_SOURCE[0]}")/../lib/slot-state.sh"   # the marker's one reader (scaffolding A1)
source "$(dirname "${BASH_SOURCE[0]}")/../lib/compose-layout.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/compose-files.sh"
source "$(dirname "${BASH_SOURCE[0]}")/../lib/layer-guard.sh"

AL_BACKEND_SERVICES="migrate backend worker realtime-relay scheduler"
# Changes to one of Oliva's services the migration writes itself. Anything else stops, and the app writes
# compose.override.yml by hand: the next run proves that file instead of writing one.
AL_FAMILIES="environment labels volumes ports extra_hosts"

_al_stop() { AL_STOP+=("$*"); }
_al_say()  { AL_SAY+=("$*"); }

# ── YAML of `docker compose config` (normalized: 2-space indent, block style) ────────────────────────
# path <TAB> value <TAB> first line <TAB> last line. List items as `[n]`; block scalars joined by \036.
_al_flat() {
  awk '
    function lead(s,   n) { n = match(s, /[^ ]/); return n ? n - 1 : length(s) }
    function path(d,   i, p) { p = K[1]; for (i = 2; i <= d; i++) p = p "." K[i]; return p }
    function unq(v,   q) {
      q = substr(v, 1, 1)
      if (length(v) >= 2 && (q == "\"" || q == SQ) && substr(v, length(v), 1) == q) v = substr(v, 2, length(v) - 2)
      return v
    }
    function key_of(s,   k) {
      if (s ~ /^"/) {
        k = index(substr(s, 2), "\""); if (!k) return 0
        KEY = substr(s, 2, k - 1); s = substr(s, k + 2)
        if (s !~ /^:( |$)/) return 0
        VAL = substr(s, 3); return 1
      }
      k = match(s, /:( |$)/); if (!k) return 0
      KEY = substr(s, 1, k - 1); VAL = substr(s, k + 2)
      return KEY !~ / /
    }
    function emit_key(n, d) {
      D = d + 1; K[D] = KEY; I[D] = n
      if (VAL == "") return
      if (VAL ~ /^[|>][-+0-9]*$/) { BP = path(D); BV = VAL; BLK = n; BS = NR; BE = NR; D = d; return }
      print path(D) "\t" unq(VAL) "\t" NR "\t" NR; D = d
    }
    BEGIN { D = 0; BLK = -1; SQ = sprintf("%c", 39) }
    BLK >= 0 && (/^[[:space:]]*$/ || lead($0) > BLK) { BV = BV "\036" $0; if ($0 !~ /^[[:space:]]*$/) BE = NR; next }
    BLK >= 0 { print BP "\t" BV "\t" BS "\t" BE; BLK = -1 }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    {
      n = lead($0); line = substr($0, n + 1)
      while (D > 0 && I[D] >= n) D--
      if (line == "-" || substr(line, 1, 2) == "- ") {
        c = path(D); idx = ++CNT[c]
        D++; K[D] = "[" idx "]"; I[D] = n
        rest = substr(line, 3)
        if (rest == "") next
        if (key_of(rest)) { emit_key(n + 2, D); next }
        print path(D) "\t" unq(rest) "\t" NR "\t" NR; D--
        next
      }
      if (key_of(line)) emit_key(n, D)
    }
    END { if (BLK >= 0) print BP "\t" BV "\t" BS "\t" BE }'
}

# Canonical form: a list of items is a SET keyed by each item's whole content (order is not meaning in
# volumes, ports, networks...), except command/entrypoint/healthcheck test, kept whole and in order.
# id <TAB> value <TAB> first line <TAB> last line.
_al_canon() {
  awk -F'\t' '
    function sortjoin(n, a,   i, j, t, s) {
      for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
      s = a[1]; for (i = 2; i <= n; i++) s = s ";" a[i]; return s
    }
    {
      p = index($1, ".[")
      if (!p) { print; next }
      L = substr($1, 1, p - 1); r = substr($1, p + 2); q = index(r, "]")
      n = substr(r, 1, q - 1); rest = substr(r, q + 1)
      g = L SUBSEP n
      if (!(g in S)) { S[g] = $3; E[g] = $4; ORD[++NG] = g; GL[g] = L } else { if ($3 < S[g]) S[g] = $3; if ($4 > E[g]) E[g] = $4 }
      C[g]++; P[g, C[g]] = (rest == "" ? $2 : substr(rest, 2) "=" $2)
    }
    END {
      for (k = 1; k <= NG; k++) {
        g = ORD[k]; L = GL[g]
        if (L ~ /\.(command|entrypoint|test)$/) {
          if (!(L in OV)) { OS[L] = S[g]; OL[++NO] = L; OV[L] = "" } else OV[L] = OV[L] "\037"
          for (i = 1; i <= C[g]; i++) OV[L] = OV[L] P[g, i]
          OE[L] = E[g]
          continue
        }
        delete A; for (i = 1; i <= C[g]; i++) A[i] = P[g, i]
        key = sortjoin(C[g], A)
        print L "[]" key "\t" key "\t" S[g] "\t" E[g]
      }
      for (k = 1; k <= NO; k++) { L = OL[k]; print L "\t" OV[L] "\t" OS[L] "\t" OE[L] }
    }'
}

# _al_delta <oliva canon> <app canon> → KIND <TAB> id   (ADD: only the app; REM: only Oliva; CHG: both, differ)
_al_delta() {
  awk -F'\t' 'NR == FNR { X[$1] = $2; next } { Y[$1] = $2 }
    END {
      for (k in Y) if (!(k in X)) print "ADD\t" k; else if (X[k] != Y[k]) print "CHG\t" k
      for (k in X) if (!(k in Y)) print "REM\t" k
    }' "$1" "$2" | sort
}

_al_val() { awk -F'\t' -v id="$2" '$1 == id { print $2; f = 1; exit } END { if (!f) print "\001ABSENT" }' "$1"; }
_al_services() { awk -F'\t' 'index($1, "services.") == 1 { s = substr($1, 10); sub(/\..*/, "", s); sub(/\[\].*/, "", s); if (!(s in seen)) { seen[s] = 1; print s } }' "$1" | sort; }

# ── Files, trees, configs ────────────────────────────────────────────────────────────────────────────
# _al_tree <commit> <dir>: the compose files of <commit>, with EMPTY env files: interpolation and env_file
# then resolve Oliva's own ${…} to their defaults on both sides, which cancel out (M9), and no secret is read.
_al_tree() {
  local c="$1" d="$2" f
  mkdir -p "$d"
  git ls-tree -r --name-only "$c" | grep -E '^(docker-compose[^/]*\.ya?ml|compose[^/]*\.ya?ml|compose/.+\.ya?ml|\.oliva-app)$' > "$d.list" || true
  [[ -s "$d.list" ]] && git archive --format=tar "$c" $(cat "$d.list") | tar -x -C "$d"
  _al_empty_env "$d"
  _al_state "$d"
}
# _al_state <dir>: since 1.15.0 dev's list is compose.state.yml, rendered from the tree's marker (no marker:
# every slot default). A tree of the old layout (no compose.base.yml) has none to render.
_al_state() {
  [[ -f "$1/compose.base.yml" && -f "$1/compose.yaml" ]] || return 0
  grep -q 'compose.state.yml' "$1/compose.yaml" || return 0
  ( cd "$1" && oliva_render_state ) || _al_stop "could not render compose.state.yml in a scratch tree (above)"
}
_al_tree_from_dir() {   # the same from a work tree (the scratch worktree)
  local src="$1" d="$2" f
  mkdir -p "$d"
  ( cd "$src" && { for f in docker-compose*.y*ml compose*.y*ml .oliva-app; do if [[ -f "$f" ]]; then echo "$f"; fi; done
                   find compose -name '*.y*ml' -type f 2>/dev/null; } ) > "$d.list"
  while IFS= read -r f; do mkdir -p "$d/$(dirname "$f")"; cp "$src/$f" "$d/$f"; done < "$d.list"
  _al_empty_env "$d"
  _al_state "$d"
}
_al_empty_env() {
  local d="$1" e
  for e in .env .env.backend .env.frontend .env.staging backend/.env frontend/.env \
           $(cat "$d"/*.y*ml $(find "$d/compose" -name '*.y*ml' 2>/dev/null) 2>/dev/null | sed -n 's/^[[:space:]]*-\{0,1\}[[:space:]]*\(path:[[:space:]]*\)\{0,1\}\(\.\{1,2\}\/[^[:space:]#]*\.env[^[:space:]#]*\)$/\2/p; s/^[[:space:]]*env_file:[[:space:]]*\(\.[^[:space:]#[]*\)$/\1/p'); do
    e="${e#./}"; [[ "$e" == ../* || "$e" == /* ]] && continue
    mkdir -p "$d/$(dirname "$e")"; : > "$d/$e"
  done
}
# _al_config <dir> <compose args…> → canonical lines of what that stack resolves (root written as ".")
_al_config() {
  local d="$1"; shift
  ( cd "$d" && env -i PATH="$PATH" HOME="$HOME" ${DOCKER_HOST:+DOCKER_HOST="$DOCKER_HOST"} \
      ${DOCKER_CONTEXT:+DOCKER_CONTEXT="$DOCKER_CONTEXT"} ${DOCKER_CONFIG:+DOCKER_CONFIG="$DOCKER_CONFIG"} \
      docker compose -p oliva-adopt --profile '*' "$@" config ) > "$d.yml" 2> "$d.err" || return 1
  awk -v d="$d" '{ while ((i = index($0, d)) > 0) $0 = substr($0, 1, i - 1) "." substr($0, i + length(d)); print }' "$d.yml" > "$d.yml.rel"
  _al_flat < "$d.yml.rel" | _al_canon | sort > "$d.canon"
}
_al_old_args() {   # the old layout's stacks
  case "$1" in
    dev)  echo "-f docker-compose.yml -f docker-compose.override.yml" ;;   # oliva-compose-list: the layout before 1.14.0, which the helper does not know
  esac
}

# ── Text of the old override ─────────────────────────────────────────────────────────────────────────
# _al_block <file> <top key> <entry>: the entry's lines under a top-level key (services/networks/volumes),
# with the comment lines just above it, re-indented to 2 spaces.
_al_block() {
  awk -v top="$2" -v name="$3" '
    function lead(s,   n) { n = match(s, /[^ ]/); return n ? n - 1 : length(s) }
    /^[^ #]/ { intop = ($0 ~ "^" top ":[[:space:]]*$"); if (on) exit; next }
    !intop { next }
    {
      if (/^[[:space:]]*$/) { if (on) buf[++nb] = ""; next }
      n = lead($0); t = substr($0, n + 1)
      if (!on && t ~ /^#/) { cm[++nc] = $0; next }
      if (!on && base == "" ) base = n
      if (n == base && t !~ /^#/) {
        k = t; sub(/:.*/, "", k); gsub(/^["\047]|["\047]$/, "", k)
        if (on) exit
        if (k == name) { on = 1; for (i = 1; i <= nc; i++) out[++no] = cm[i]; out[++no] = $0; nc = 0; next }
        nc = 0; next
      }
      if (n == base && t ~ /^#/) { if (on) { buf[++nb] = $0; next } cm[++nc] = $0; next }
      if (on) { for (i = 1; i <= nb; i++) out[++no] = buf[i]; nb = 0; out[++no] = $0 } else nc = 0
    }
    END {
      for (i = 1; i <= no; i++) { l = out[i]; if (l == "") { print ""; continue }
        m = lead(l); if (m < base) print "  " substr(l, m + 1); else print "  " substr(l, base + 1) }
    }' "$1"
}

# ── The plan ─────────────────────────────────────────────────────────────────────────────────────────
adopt_layout_cleanup() {
  [[ -n "${AL_WORK:-}" && -d "${AL_WORK:-}" ]] || return 0
  [[ -n "${AL_T:-}" ]] && git worktree remove --force "$AL_T" >/dev/null 2>&1
  git worktree prune >/dev/null 2>&1
  rm -rf "$AL_WORK"; AL_WORK=""
}

_al_find_crossing() {   # the first-parent commit that brought compose.base.yml: AL_C, AL_PRE
  local c="HEAD" p n=0
  git cat-file -e "HEAD:compose.base.yml" 2>/dev/null || return 2
  while p="$(git rev-parse -q --verify "$c^1" 2>/dev/null)"; do
    if ! git cat-file -e "$p:compose.base.yml" 2>/dev/null; then AL_C="$(git rev-parse "$c")"; AL_PRE="$p"; return 0; fi
    c="$p"; n=$((n + 1)); (( n < 20000 )) || return 1
  done
  return 1
}

adopt_layout_plan() {
  AL_STOP=(); AL_SAY=(); AL_DIFF=(); AL_KEEP=(); AL_C=""; AL_PRE=""; AL_T=""; AL_WORK=""
  # The scratch trees hold compose files only: the reader's data is this checkout's, by absolute path.
  [[ "$OLIVA_SLOT_STATES" == /* ]] || OLIVA_SLOT_STATES="$PWD/$OLIVA_SLOT_STATES"
  [[ "$OLIVA_KINDS_DIR" == /* ]] || OLIVA_KINDS_DIR="$PWD/$OLIVA_KINDS_DIR"
  local rc ref r B O custom=0 s id kind f vo vn va line ovr="docker-compose.override.yml" fam svc key n
  if [[ -f .oliva-app ]] && ! oliva_marker_check; then
    _al_stop ".oliva-app cannot be read (the reason above): fix that line, then run this again"; return 1
  fi
  slot_owned_by_app backend && custom=1
  [[ "${AL_FORCE_CUSTOM:-}" == 1 ]] && custom=1

  if [[ -f .env ]] && grep -qE '^[[:space:]]*(export[[:space:]]+)?COMPOSE_FILE=' .env; then
    _al_stop ".env sets COMPOSE_FILE: on this machine a bare \`docker compose\` reads those files, Oliva's tools never. Remove the line, then run this again"; return 1
  fi
  rc=0; _al_find_crossing || rc=$?
  if (( rc == 2 )); then _al_stop "this checkout is not on the 1.14.0 compose layout yet (no compose.base.yml in HEAD): sync Oliva first (scripts/oliva/sync.sh start), commit the merge, then run ./oliva init --adopt"; return 1; fi
  if (( rc != 0 )); then _al_stop "no commit in this branch's first-parent history brings compose.base.yml over a checkout without it: the crossing into the 1.14.0 layout cannot be found. Was the merge rebased or squashed onto a commit that already had it?"; return 1; fi
  git cat-file -e "$AL_PRE:docker-compose.yml" 2>/dev/null \
    || { _al_stop "the commit before the crossing ($(git rev-parse --short "$AL_PRE")) has no docker-compose.yml: not the old layout. Nothing this command knows how to carry"; return 1; }

  # Oliva at the app's version (B) and at the version merged (O): merge bases with Oliva's branch, never the
  # crossing's second parent (when main merged the sync branch, that base is the app itself: N11).
  for r in "$OLIVA_REMOTE/$OLIVA_BRANCH" "$OLIVA_REMOTE/main"; do
    git rev-parse -q --verify "refs/remotes/$r" >/dev/null && { ref="$r"; break; }
  done
  [[ -n "${ref:-}" ]] || { _al_stop "no $OLIVA_REMOTE/$OLIVA_BRANCH here: Oliva's history is needed to tell your edits from Oliva's. git fetch $OLIVA_REMOTE $OLIVA_BRANCH, then run this again"; return 1; }
  B="$(git merge-base "$AL_PRE" "$ref" 2>/dev/null)" || B=""
  O="$(git merge-base HEAD "$ref" 2>/dev/null)" || O=""
  if [[ -z "$B" || -z "$O" ]]; then _al_stop "this checkout shares no history with $ref"; return 1; fi
  if [[ "$(git show "$B:OLIVA_VERSION" 2>/dev/null)" != "$(git show "$AL_PRE:OLIVA_VERSION" 2>/dev/null)" ]]; then
    _al_stop "Oliva's history in $ref does not reach the version this app was on before the crossing ($(git show "$AL_PRE:OLIVA_VERSION" 2>/dev/null || echo '?'); the merge base says $(git show "$B:OLIVA_VERSION" 2>/dev/null || echo '?')). git fetch $OLIVA_REMOTE, then run this again"; return 1
  fi
  if [[ "$(git show "$O:OLIVA_VERSION" 2>/dev/null)" != "$(cat OLIVA_VERSION)" ]] || ! git cat-file -e "$O:compose.base.yml" 2>/dev/null; then
    _al_stop "the Oliva version merged here ($(cat OLIVA_VERSION)) is not in $ref's history as a merge (a squashed merge?): its compose files cannot be restored from it. git fetch $OLIVA_REMOTE; if the merge was squashed, sync again with a real merge"; return 1
  fi
  AL_O="$O"; AL_B="$B"
  # Oliva's compose files at the version merged: the list Oliva ships with them. Missing means this tool is
  # newer than what was merged, or the file was lost: restoring "every Oliva file" from an empty list would
  # restore nothing and say nothing.
  AL_OLIVA_FILES="$(git show "$O:$OLIVA_COMPOSE_SUMS" 2>/dev/null | awk '!/^#/ && NF == 2 { print $2 }')"
  [[ -n "$AL_OLIVA_FILES" ]] || { _al_stop "$OLIVA_COMPOSE_SUMS is missing from the Oliva version merged here ($(cat OLIVA_VERSION), $(git rev-parse --short "$O")): this command needs Oliva's own list of its compose files. Sync Oliva again (the version that brings this command brings the list)"; return 1; }
  git cat-file -e "$AL_PRE:$ovr" 2>/dev/null || _al_stop "$ovr did not exist before the crossing: the app had removed Oliva's dev setup, which the new layout cannot express (a layer adds, it never removes). Recreate it as compose.override.yml by hand and commit, then run this again"

  # Edits outside the override (prod, staging, shared-infra, base): no place in the new layout.
  for f in $OLIVA_OLD_LAYOUT_FILES; do
    [[ "$f" == "$ovr" ]] && continue
    git cat-file -e "$B:$f" 2>/dev/null || git cat-file -e "$AL_PRE:$f" 2>/dev/null || continue
    git diff --quiet "$B" "$AL_PRE" -- "$f" \
      || _al_stop "$f: this app had edited it ($(git diff --numstat "$B" "$AL_PRE" -- "$f" | awk '{ print "+" $1 " -" $2 }') lines against Oliva $(git show "$B:OLIVA_VERSION")). From 1.14.0 Oliva's files are not edited in an app; the new layout has compose.app.yml (every stack) and compose.override.yml (dev only), no file per stack. Move the edit by hand where it belongs, remove it from $f, commit, and run this again"
  done
  # After the crossing: an old file kept must be as it was; an Oliva file may differ only by lines of the old override.
  for f in $OLIVA_OLD_LAYOUT_FILES; do
    git cat-file -e "HEAD:$f" 2>/dev/null || continue
    if git cat-file -e "$AL_PRE:$f" 2>/dev/null && git diff --quiet "$AL_PRE" HEAD -- "$f"; then continue; fi
    _al_stop "$f was changed after the crossing (conflict markers, or edits): what is in it now is not carried. Restore it as it was (git checkout $(git rev-parse --short "$AL_PRE") -- $f) or delete it, commit, and run this again"
  done
  local ovr_lines; ovr_lines="$(git show "$AL_PRE:$ovr" 2>/dev/null | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' | grep -vE '^(#|$)' | sort -u)"
  while IFS= read -r f; do
    git cat-file -e "HEAD:$f" 2>/dev/null || continue
    (( custom )) && _cl_app_owned_c "$f" && continue
    git diff --quiet "$O" HEAD -- "$f" && continue
    local added=() l
    while IFS= read -r l; do
      l="$(sed 's/^[[:space:]]*//; s/[[:space:]]*$//' <<< "$l")"
      [[ -z "$l" || "$l" == \#* || "$l" =~ ^(\<\<\<\<\<\<\<|=======|\>\>\>\>\>\>\>|\|\|\|\|\|\|\|) ]] && continue
      grep -qxF -- "$l" <<< "$ovr_lines" || added+=("$l")
    done < <(git diff "$O" HEAD -- "$f" | sed -n 's/^+\([^+]\)/\1/p; s/^+$//p')
    if (( ${#added[@]} )); then
      _al_stop "$f differs from Oliva $(cat OLIVA_VERSION)'s by ${#added[@]} line(s) that were not in your old override (an edit made after the crossing): restoring it would drop them. Move them to compose.override.yml (dev only) or compose.app.yml (every stack), restore the file (git checkout $(git rev-parse --short "$O") -- $f), commit, and run this again"
    else
      _al_say "restore   $f (Oliva $(cat OLIVA_VERSION)'s; it differed only by lines of your old override, carried below)"
    fi
  done <<< "$AL_OLIVA_FILES"
  (( ${#AL_STOP[@]} )) && return 1

  # ── the old configs: Oliva at the app's version, the app before the crossing (dev; other stacks are
  #    Oliva's by the checks above) ──
  AL_WORK="$(mktemp -d)"
  _al_tree "$B" "$AL_WORK/oo"; _al_tree "$AL_PRE" "$AL_WORK/oa"; _al_tree "$O" "$AL_WORK/no"
  if ! _al_config "$AL_WORK/oo" $(_al_old_args dev); then _al_stop "Oliva $(git show "$B:OLIVA_VERSION")'s dev stack does not resolve on this Compose: $(_al_err "$AL_WORK/oo.err")"; return 1; fi
  if ! _al_config "$AL_WORK/oa" $(_al_old_args dev); then _al_stop "this app's dev stack before the crossing does not resolve on this Compose: $(_al_err "$AL_WORK/oa.err")"; return 1; fi
  local oliva_dev=(-f compose.yaml)   # oliva-compose-list: Oliva's dev stack alone; the helper would add the app's compose.override.yml from the cwd
  if ! _al_config "$AL_WORK/no" "${oliva_dev[@]}"; then _al_stop "Oliva $(cat OLIVA_VERSION)'s dev stack does not resolve: $(_al_err "$AL_WORK/no.err")"; return 1; fi
  _al_delta "$AL_WORK/oo.canon" "$AL_WORK/oa.canon" > "$AL_WORK/dold"
  ( cd "$AL_WORK/oa" && env -i PATH="$PATH" HOME="$HOME" ${DOCKER_HOST:+DOCKER_HOST="$DOCKER_HOST"} docker compose -p oliva-adopt --profile '*' $(_al_old_args dev) config --services ) 2>/dev/null \
    | grep -F . | while IFS= read -r s; do echo "$s"; done > "$AL_WORK/dotnames"
  [[ -s "$AL_WORK/dotnames" ]] && _al_stop "service name(s) with a dot ($(tr '\n' ' ' < "$AL_WORK/dotnames")): this command cannot tell them apart from keys. Rename, or write compose.override.yml by hand"

  # ── classify ──
  local oo_svcs oa_svcs no_svcs added_svcs=() mod_svcs=() ovr_text
  oo_svcs=" $(_al_services "$AL_WORK/oo.canon" | tr '\n' ' ')"; oa_svcs=" $(_al_services "$AL_WORK/oa.canon" | tr '\n' ' ')"
  no_svcs=" $(_al_services "$AL_WORK/no.canon" | tr '\n' ' ')"
  ovr_text="$AL_WORK/override.pre"; git show "$AL_PRE:$ovr" > "$ovr_text"
  git show "$B:$ovr" > "$AL_WORK/override.oliva" 2>/dev/null || : > "$AL_WORK/override.oliva"
  local have_ovr=0 have_backend=0
  git cat-file -e "HEAD:compose.override.yml" 2>/dev/null && have_ovr=1
  (( custom )) && git cat-file -e "HEAD:compose/backend/dev.yml" 2>/dev/null && have_backend=1
  : > "$AL_WORK/sel"
  # A compose.override.yml the app wrote itself (after a stop, by hand): nothing to place. The proof below
  # decides whether it carries what the old override did.
  local cls_svcs="$oa_svcs"; (( have_ovr )) && cls_svcs=""
  for s in $cls_svcs; do
    if [[ "$oo_svcs" != *" $s "* ]]; then
      [[ "$no_svcs" == *" $s "* ]] && { _al_stop "$s: a service this app added, and Oliva $(cat OLIVA_VERSION) now has a service with that name: carried as is, the two would merge silently. A rename is beyond what this command can prove, so finish by hand: write compose.override.yml with your service renamed (and what points at it), git rm the docker-compose*.yml files left, add the line compose_layout=$OLIVA_COMPOSE_LAYOUT to .oliva-app, commit; ./oliva verify (step compose-layout) checks the rest"; continue; }
      added_svcs+=("$s"); continue
    fi
    if (( custom )) && [[ " $AL_BACKEND_SERVICES " == *" $s "* ]]; then continue; fi
    grep -qE "^(ADD|CHG|REM)	services\.$s(\.|\[)" "$AL_WORK/dold" || continue
    mod_svcs+=("$s")
  done
  for s in $oo_svcs; do
    [[ "$oa_svcs" == *" $s "* ]] || _al_stop "$s: one of Oliva's services, absent from this app's dev stack before the crossing: a layer cannot remove a service"
  done
  for s in "${mod_svcs[@]}"; do
    [[ "$no_svcs" == *" $s "* ]] || { _al_stop "$s: this app changed it, and Oliva $(cat OLIVA_VERSION) no longer has that service: decide by hand"; continue; }
    if (( ! have_ovr )) && grep -qE '\$' <<< "$(comm -23 <(_al_block "$ovr_text" services "$s" | sed 's/^[[:space:]]*//' | sort -u) <(_al_block "$AL_WORK/override.oliva" services "$s" | sed 's/^[[:space:]]*//' | sort -u) | sed 's/[$][$]//g')"; then
      _al_stop "$s: your change to it carries a variable (\$…): copied from the resolved config it would lose it. Write compose.override.yml by hand with that change, commit, and run this again (this command then proves your file)"; continue
    fi
    while IFS=$'\t' read -r kind id; do
      fam="${id#services."$s".}"; fam="${fam%%[.[]*}"
      va="$(_al_val "$AL_WORK/oa.canon" "$id")"; vo="$(_al_val "$AL_WORK/oo.canon" "$id")"; vn="$(_al_val "$AL_WORK/no.canon" "$id")"
      if [[ "$vn" == "$va" ]]; then _al_say "nothing   $s: ${id#services."$s".} (Oliva $(cat OLIVA_VERSION) does the same now)"; continue; fi
      if [[ "$kind" == REM ]]; then _al_stop "$s: this app removed ${id#services."$s".} (Oliva's): a layer cannot remove. Decide by hand: drop the removal, or write compose.override.yml (with !reset) yourself, commit, and run this again"; continue; fi
      if [[ " $AL_FAMILIES " != *" $fam "* ]]; then _al_stop "$s: this app changed $fam, which this command does not carry automatically. Write compose.override.yml by hand with that change, commit, and run this again"; continue; fi
      if [[ "$vo" != "$vn" ]]; then _al_stop "$s: ${id#services."$s".} changed in Oliva too since your version (and to another value than yours): decide by hand which one stays, in compose.override.yml, commit, and run this again"; continue; fi
      printf '%s\t%s\n' "$s" "$id" >> "$AL_WORK/sel"
    done < <(grep -E "^(ADD|CHG|REM)	services\.$s(\.|\[)" "$AL_WORK/dold")
  done
  # top-level networks/volumes the app added: as text; Oliva's changed: stop
  local tk name
  for tk in networks volumes; do
    (( have_ovr )) && continue
    while IFS=$'\t' read -r kind id; do
      name="${id#"$tk".}"; name="${name%%.*}"
      # Captured, never piped into grep -q (X37: under pipefail a reader that stops early can report false).
      if [[ -n "$(git show "$AL_PRE:$ovr" | _al_block /dev/stdin "$tk" "$name")" ]]; then
        if [[ "$kind" == ADD ]] && ! grep -q "^$tk\.$name\(\.\|	\)" "$AL_WORK/oo.canon"; then echo "$tk $name" >> "$AL_WORK/top"; continue; fi
      fi
      _al_stop "top-level $tk.$name: changed against Oliva's: decide by hand"
    done < <(grep -E "^(ADD|CHG|REM)	$tk\." "$AL_WORK/dold")
  done
  [[ -f "$AL_WORK/top" ]] && sort -u -o "$AL_WORK/top" "$AL_WORK/top"
  for s in "${added_svcs[@]:+${added_svcs[@]}}"; do
    grep -qE '(^|[[:space:]:,\[{])[&*][A-Za-z0-9_-]+|<<:' <<< "$(_al_block "$ovr_text" services "$s")" \
      && _al_stop "$s: its block uses a YAML anchor or alias, which does not resolve once copied out of the file it was defined in. Write it out in full in compose.override.yml by hand, commit, and run this again"
  done
  (( ${#AL_STOP[@]} )) && return 1

  # ── write, in a scratch worktree ──
  AL_T="$AL_WORK/wt"
  git worktree add -q --detach "$AL_T" HEAD >/dev/null 2>&1 || { _al_stop "could not make a scratch worktree"; return 1; }
  while IFS= read -r f; do
    (( custom )) && _cl_app_owned_c "$f" && continue
    git -C "$AL_T" checkout -q "$O" -- "$f"
  done <<< "$AL_OLIVA_FILES"
  git -C "$AL_T" cat-file -e "HEAD:compose.app.yml" 2>/dev/null || { git -C "$AL_T" checkout -q "$O" -- compose.app.yml; _al_say "create    compose.app.yml (Oliva's empty template: the app's layer, every stack)"; }
  for f in $OLIVA_OLD_LAYOUT_FILES; do
    [[ -e "$AL_T/$f" ]] || continue
    git -C "$AL_T" rm -q -- "$f"
    if [[ "$f" == "$ovr" ]]; then _al_say "remove    $f (what was yours in it: compose.override.yml)"; else _al_say "remove    $f (Oliva's, replaced by compose.base.yml and compose/)"; fi
  done
  if (( have_ovr )); then
    _al_say "keep      compose.override.yml (already yours: proven below, not rewritten)"
  elif (( ${#added_svcs[@]} )) || [[ -s "$AL_WORK/sel" || -s "${AL_WORK}/top" ]]; then
    _al_write_override "$AL_T/compose.override.yml" "${added_svcs[@]}"
    git -C "$AL_T" add compose.override.yml
  fi
  if (( custom )); then
    if (( have_backend )); then _al_say "keep      compose/backend/dev.yml (already yours: proven below)"
    else : > "$AL_WORK/backend-written"; _al_write_backend "$AL_T"; xargs -r git -C "$AL_T" add -- < "$AL_WORK/backend-written"; fi
  fi

  # Since 1.15.0 dev's list is the app's compose.state.yml, from its marker: rendered in the result too.
  ( cd "$AL_T" && oliva_render_state ) || { _al_stop "could not render compose.state.yml in the result (above)"; return 1; }
  git -C "$AL_T" add compose.state.yml

  # ── the proof ──
  _al_tree_from_dir "$AL_T" "$AL_WORK/na"
  local st stacks="dev prod shared staging" args
  for st in $stacks; do
    # A list that cannot be made stops the proof: `config` with no -f would resolve compose.yaml (dev) instead.
    ( cd "$AL_WORK/no" && oliva_compose_args "$st" && printf '%s\n' "${OLIVA_COMPOSE_ARGS[@]}" ) > "$AL_WORK/args.$st.no" 2>"$AL_WORK/args.$st.no.err" \
      || { _al_stop "Oliva's $st stack has no compose list: $(_al_err "$AL_WORK/args.$st.no.err")"; continue; }
    ( cd "$AL_WORK/na" && oliva_compose_args "$st" && printf '%s\n' "${OLIVA_COMPOSE_ARGS[@]}" ) > "$AL_WORK/args.$st.na" 2>"$AL_WORK/args.$st.na.err" \
      || { _al_stop "the migrated $st stack has no compose list: $(_al_err "$AL_WORK/args.$st.na.err")"; continue; }
    mapfile -t args < "$AL_WORK/args.$st.no"; cp -r "$AL_WORK/no" "$AL_WORK/no.$st"
    _al_config "$AL_WORK/no.$st" "${args[@]}" || { _al_stop "Oliva's $st stack does not resolve: $(_al_err "$AL_WORK/no.$st.err")"; continue; }
    mapfile -t args < "$AL_WORK/args.$st.na"; cp -r "$AL_WORK/na" "$AL_WORK/na.$st"
    _al_config "$AL_WORK/na.$st" "${args[@]}" || { _al_stop "the migrated $st stack does not resolve: $(_al_err "$AL_WORK/na.$st.err")"; continue; }
    _al_delta "$AL_WORK/no.$st.canon" "$AL_WORK/na.$st.canon" > "$AL_WORK/dnew.$st"
  done
  (( ${#AL_STOP[@]} )) && return 1
  _al_prove
  (( ${#AL_STOP[@]} )) && return 1

  # the layer rules on the result (isolation, image names, …), as `verify` will run them
  ( cd "$AL_T" && _al_empty_env_missing . && layer_guard verify dev >/dev/null 2>&1 ) || {
    local e; while IFS= read -r e; do _al_stop "the layer rules refuse the result: ${e#!! }"; done < <(cd "$AL_T" && layer_guard verify dev 2>&1 >/dev/null | grep '^!!')
    (( ${#AL_STOP[@]} )) || _al_stop "the layer rules refuse the result (run ./oliva verify after a manual fix to see why)"
    return 1; }
  return 0
}
_al_empty_env_missing() { local e; for e in .env .env.backend .env.frontend .env.staging backend/.env; do [[ -e "$1/$e" ]] || : > "$1/$e"; done; }
_al_err() { grep -v 'level=warning' "$1" | sed -n '1,3p' | tr -s ' \n' '  ' | cut -c1-300; }   # yaml errors put the cause on line 2
_cl_app_owned_c() { [[ "$1" == compose/backend/dev.yml || "$1" == compose/backend/dev.*.yml ]]; }   # R23: only the backend's dev files are a custom app's

# Every stack: after the migration the app changes, against Oliva, exactly what it changed before (dev), or
# what it added itself to compose.app.yml since the crossing (prod, shared, staging), never something that was
# dev only before (a leak into production).
_al_prove() {
  local kind id va vn st dev_ids
  while IFS=$'\t' read -r kind id; do
    va="$(_al_val "$AL_WORK/oa.canon" "$id")"; vn="$(_al_val "$AL_WORK/na.dev.canon" "$id")"
    [[ "$va" == "$vn" ]] && continue
    # Oliva changed this key too, and a compose.override.yml the APP wrote keeps Oliva's new value: the choice the
    # stop offered. Never for a file this command wrote: there, Oliva's value means a change dropped (have_ovr is
    # adopt_layout_plan's local, seen here because _al_prove runs inside it).
    if (( ${have_ovr:-0} )) && [[ "$vn" == "$(_al_val "$AL_WORK/no.dev.canon" "$id")" && "$(_al_val "$AL_WORK/oo.canon" "$id")" != "$vn" ]]; then
      _al_say "choice    ${id#services.}: Oliva's value kept (Oliva changed it too since your version)"; continue
    fi
    AL_DIFF+=("dev: $id")
  done < "$AL_WORK/dold"
  # compose.app.yml is loaded in dev too: what the app added there since the crossing shows in every stack,
  # so a dev key that production also has is the layer's (judged with prod, shared, staging below).
  while IFS=$'\t' read -r kind id; do
    awk -F'\t' -v id="$id" '$2 == id { f = 1 } END { exit !f }' "$AL_WORK/dold" && continue
    awk -F'\t' -v id="$id" '$2 == id { f = 1 } END { exit !f }' "$AL_WORK/dnew.prod" && continue
    AL_DIFF+=("dev: $id (changed by the migration, not by the app)")
  done < "$AL_WORK/dnew.dev"
  dev_ids="$(cut -f2 "$AL_WORK/dold")"
  for st in prod shared staging; do
    while IFS=$'\t' read -r kind id; do
      if grep -qxF -- "$id" <<< "$dev_ids"; then
        AL_DIFF+=("$st: $id (dev only before 1.14.0; compose.app.yml now gives it to every stack: move it to compose.override.yml)")
      else
        AL_KEEP+=("$st: ${id%%\[\]*}")
      fi
    done < "$AL_WORK/dnew.$st"
  done
  if (( ${#AL_DIFF[@]} )); then
    _al_stop "the proof failed: the migrated stacks do not change what this app changed before the crossing. Nothing was written. Differences (keys only):"
    local d; for d in "${AL_DIFF[@]:0:20}"; do AL_STOP+=("    $d"); done
    (( ${#AL_DIFF[@]} > 20 )) && AL_STOP+=("    … $(( ${#AL_DIFF[@]} - 20 )) more")
  fi
  if (( ${#AL_KEEP[@]} )); then
    _al_say "keep      compose.app.yml (yours since the crossing: $(printf '%s\n' "${AL_KEEP[@]}" | sed 's/^[a-z]*: //' | sort -u | sed -n '1,5p' | tr '\n' ' '))"
  fi
  return 0
}

_al_write_override() {
  local out="$1"; shift
  local s fam id prev_s="" prev_f="" desc=() lines
  {
    echo "# The app's dev-only compose file (Oliva has none): a bare \`docker compose\` and Oliva's tools load it in"
    echo "# dev, after compose.yaml. Written by \`./oliva init --adopt\` on $(date +%F) from docker-compose.override.yml as it"
    echo "# was before the 1.14.0 merge ($(git rev-parse --short "$AL_PRE")): what this app had added or changed there."
    echo "# Services it added are copied as written; changes to Oliva's services as \`docker compose config\` resolves"
    echo "# them, so a short item (\"127.0.0.1:5439:5432\") may read in its long form. Both mean the same."
    echo "# Yours from now on: Oliva never writes it. Every stack's services go in compose.app.yml instead."
    echo "services:"
    for s in "$@"; do _al_block "$AL_WORK/override.pre" services "$s"; desc+=("$s (added)"); done
    while IFS=$'\t' read -r s id; do
      fam="${id#services."$s".}"; fam="${fam%%[.[]*}"
      [[ "$s" != "$prev_s" ]] && { echo "  $s:"; prev_f=""; }
      [[ "$fam" != "$prev_f" ]] && { echo "    $fam:"; desc+=("$s: $fam"); }
      lines="$(awk -F'\t' -v id="$id" '$1 == id { print $3 "\t" $4; exit }' "$AL_WORK/oa.canon")"
      sed -n "${lines%%	*},${lines##*	}p" "$AL_WORK/oa.yml.rel"
      prev_s="$s"; prev_f="$fam"
    done < <(sort -t$'\t' -k1,1 -k2,2 "$AL_WORK/sel")
    if [[ -s "$AL_WORK/top" ]]; then
      local tk name cur=""
      while read -r tk name; do
        [[ "$tk" != "$cur" ]] && { echo "$tk:"; cur="$tk"; }
        _al_block "$AL_WORK/override.pre" "$tk" "$name"; desc+=("$tk.$name")
      done < "$AL_WORK/top"
    fi
  } > "$out"
  _al_say "write     compose.override.yml ($(printf '%s\n' "${desc[@]}" | awk '!s[$0]++' | tr '\n' ';' | sed 's/;$//; s/;/; /g'))"
}

# The backend's dev blocks, split by the slot they run in (R24), like init writes them at birth: dev.yml
# (migrate, backend, realtime-relay: always written), dev.queue.yml (worker) and dev.scheduler.yml (scheduler),
# each only when the old override had the block. Writes into <dir>/compose/backend; prints the files written.
_al_write_backend() {
  local root="$1" part out s svcs found
  mkdir -p "$root/compose/backend"
  for part in "" .queue .scheduler; do
    case "$part" in
      "") svcs="migrate backend realtime-relay" ;; .queue) svcs="worker" ;; .scheduler) svcs="scheduler" ;;
    esac
    found=()
    for s in $svcs; do [[ -n "$(_al_block "$AL_WORK/override.pre" services "$s")" ]] && found+=("$s"); done
    [[ -z "$part" || ${#found[@]} -gt 0 ]] || continue
    out="compose/backend/dev$part.yml"
    {
      echo "# Dev setup of the backend slot: YOUR backend (backend=custom). This file is the app's: a sync never"
      echo "# writes it (scripts/oliva/slot-paths.txt). Written by \`./oliva init --adopt\` on $(date +%F) from the backend"
      echo "# services' blocks of docker-compose.override.yml as it was before the 1.14.0 layout. The backend's dev files"
      echo "# hold only the services that run the backend image (dev.queue.yml: the worker, loaded while the queue slot"
      echo "# is present; dev.scheduler.yml: the scheduler); the app's other services go in compose.app.yml, dev-only"
      echo "# ones in compose.override.yml."
      echo "services:"
      for s in "${found[@]}"; do _al_block "$AL_WORK/override.pre" services "$s"; done
    } > "$root/$out"
    _al_say "write     $out (your backend's dev blocks: ${found[*]:-none})"
    echo "$out" >> "$AL_WORK/backend-written"
  done
}

adopt_layout_apply() {
  local f st
  while IFS= read -r line; do
    st="${line:0:2}"; f="${line:3}"
    case "$st" in
      D*|" D") git rm -q -- "$f" 2>/dev/null || rm -f -- "$f" ;;
      *) mkdir -p "$(dirname "$f")"; cp "$AL_T/$f" "$f"; git add -- "$f" ;;
    esac
  done < <(git -C "$AL_T" status --porcelain --no-renames)
  oliva_marker_set compose_layout "$OLIVA_COMPOSE_LAYOUT" || return 1
  git add .oliva-app
}
