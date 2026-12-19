# shellcheck shell=bash
#
# The kind rule of sync.sh (official kinds, docs/roadmap/epics/E-official-services-runbook.md, C3). Sourced by it,
# only in an app whose backend is an official kind. Oliva's merge brings scripts/oliva/kinds/; this brings what
# changed there into the app's copy, file by file, by class. Everything is read from git, never from the app's tree:
#
#   base    the kind at the version .oliva-app records (backend_from): the oldest first-parent commit of the merged
#           ref that holds that OLIVA_VERSION (OS21)
#   theirs  the kind at the merged ref
#   ours    the app's file before the merge
#
#   kind_sync_prepare <ref> <version>   before the merge: the base, every reason to refuse (1: nothing was changed)
#   kind_sync_apply                     after the merge and the slot rule, nothing committed yet: applies the change,
#                                       leaves each conflict in the index (git refuses the commit), prints one line
#                                       per file, records the new version
#   kind_sync_advice <file>             what to do with a conflict of the rule's; 1 when it is not one
#
# owned   untouched by the app → updated; edited by both → always left for review, even when it merges cleanly; edited
#         only by the app → left as it is, and named
# shared  merged; a clash is a conflict
# app     never written again (a new one is created once)
# lock    left to `sync.sh locks`; a new one is created
# shellcheck source=/dev/null
declare -F _ss_data >/dev/null || source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"
KS_KIND="" KS_FROM="" KS_TO="" KS_REF="" KS_BASE="" KS_SRC="" KS_TMP=""
declare -A KS_OLD=() KS_OLDC=() KS_NEW=() KS_NEWC=() KS_APP=() KS_REN=() KS_ADVICE=()   # blobs: "<mode> <sha>"; C: class
KS_LACKS=()

# _ks_versions <ref>: <version>\t<commit>, newest first: where each version starts on the ref's own line.
_ks_versions() {
  local c v
  while IFS= read -r c; do
    v="$(git show "$c:OLIVA_VERSION" 2>/dev/null | tr -d '[:space:]')" || continue
    printf '%s\t%s\n' "$v" "$c"
  done < <(git log --first-parent --format=%H "$1" -- OLIVA_VERSION)
}
# _ks_manifest <commit>: file\t<class>\t<path>\t<mode> | renamed\t<old>\t<new>. An older version is only read, never
# judged: today's rules are not the ones it was written under.
_ks_manifest() {
  git show "$1:$KS_SRC/kind.txt" 2>/dev/null | awk '
    { sub(/\r$/, "") }
    $1 ~ /^(owned|shared|app|lock)$/ { print "file\t" $1 "\t" $2 "\t" ($3 == "755" ? "100755" : "100644") }
    $1 == "renamed" { print "renamed\t" $2 "\t" $3 }'
}
# _ks_load <commit> <blobs array> <class array>
_ks_load() {
  local -n blobs="$2" classes="$3"
  local meta path what class mode rows; local -A sha=()
  while IFS=$'\t' read -r meta path; do sha["${path#"$KS_SRC/files/"}"]="${meta##* }"; done < <(git ls-tree -r "$1" -- "$KS_SRC/files/")
  rows="$(_ks_manifest "$1")" || return 1
  while IFS=$'\t' read -r what class path mode; do
    [[ "$what" == file ]] || continue
    [[ -n "${sha["$path"]:-}" ]] || { _ss_msg "$KS_SRC at $1 lists $path and does not ship it."; return 1; }
    blobs["$path"]="$mode ${sha["$path"]}"; classes["$path"]="$class"
  done <<< "$rows"
  (( ${#blobs[@]} ))
}
_ks_blob() { git cat-file blob "${1##* }"; }                       # <mode> <sha> → its bytes
_ks_binary() { ! tr -d '\0' < "$1" | cmp -s - "$1"; }

kind_sync_prepare() {
  local vers v c rows meta path
  KS_REF="$1" KS_TO="$2"
  KS_KIND="$(oliva_kind backend)" || return 1
  KS_SRC="scripts/oliva/kinds/backend/$KS_KIND"
  KS_FROM="$(oliva_marker_get backend_from)" || return 1
  [[ -n "$KS_FROM" ]] || { _ss_msg "$OLIVA_SLOT_MARKER: backend=$KS_KIND without backend_from: Oliva cannot tell which version its files came from, so it cannot tell your changes from its own → restore the line: git log -p -- $OLIVA_SLOT_MARKER. Nothing was changed."; return 1; }
  vers="$(_ks_versions "$KS_REF")"
  KS_BASE="$(awk -F'\t' -v v="$KS_FROM" '$1 == v { c = $2 } END { print c }' <<< "$vers")"
  if [[ -z "$KS_BASE" ]] || grep -qsxF -- "$KS_BASE" "$(git rev-parse --git-path shallow)"; then
    _ss_msg "$OLIVA_SLOT_MARKER says the $KS_KIND backend came from Oliva $KS_FROM, and $KS_REF has no such version in its history here → a wrong line (git log -p -- $OLIVA_SLOT_MARKER), or a shallow clone (git fetch --unshallow $OLIVA_REMOTE). Nothing was changed."; return 1
  fi
  _ks_load "$KS_BASE" KS_OLD KS_OLDC || { _ss_msg "Oliva $KS_FROM shipped no $KS_KIND backend, and $OLIVA_SLOT_MARKER says this app's came from it → git log -p -- $OLIVA_SLOT_MARKER. Nothing was changed."; return 1; }

  # The new side is judged whole, by the reader, as a birth would.
  KS_TMP="$(git rev-parse --git-dir)/oliva-kind-sync"
  rm -rf -- "${KS_TMP:?}"; mkdir -p "$KS_TMP/new" || return 1
  git archive "$KS_REF" -- "$KS_SRC" 2>/dev/null | tar -x -C "$KS_TMP/new" 2>/dev/null \
    || { _ss_msg "Oliva $KS_TO ships no $KS_KIND backend. Nothing was changed."; return 1; }
  _ss_kind_lib && oliva_kind_read backend "$KS_KIND" "$KS_TMP/new/$KS_SRC" >/dev/null \
    || { _ss_msg "the $KS_KIND backend of Oliva $KS_TO cannot be read (above): that is Oliva's to fix. Nothing was changed."; return 1; }
  _ks_load "$KS_REF" KS_NEW KS_NEWC || return 1

  while IFS=$'\t' read -r meta path; do read -r v _ c <<< "$meta"; KS_APP["$path"]="$v $c"; done < <(git ls-tree -r HEAD)
  _ks_renames "$vers" || return 1
  # A file git does not track where the kind will write: the merge would replace it, unsaid.
  rows=""
  for path in "${!KS_NEW[@]}"; do
    if [[ -z "${KS_APP["$path"]:-}" && -z "${KS_OLD["$path"]:-}" ]] && [[ -e "$path" || -L "$path" ]] && ! in_absent_slot "$path"; then rows+=" $path"; fi
  done
  [[ -z "$rows" ]] || { _ss_msg "Oliva $KS_TO's $KS_KIND backend brings$rows, and this checkout has a file there that git does not track: it would be overwritten. Move it away first. Nothing was changed."; return 1; }
  _ks_evidence "$vers"
}

# _ks_renames <versions>: KS_REN[<new path>]=<path at the base>. An app that skips versions goes through each one's
# `renamed` lines, oldest first. A line left over from an older version says nothing: its new path is already in the base.
_ks_renames() {
  local v c o n what path orig; local -a line=()
  local -A cur=() to=()
  while IFS=$'\t' read -r v c; do
    [[ "$c" != "$KS_BASE" ]] || break
    line=("$c" "${line[@]}")
  done <<< "$1"
  for c in "${line[@]}" "$KS_REF"; do
    to=()
    while IFS=$'\t' read -r what o n _; do
      if [[ "$what" == renamed ]]; then to["$o"]="$n"; fi
    done < <(_ks_manifest "$c")
    for o in "${!to[@]}"; do
      n="${to["$o"]}"
      orig="$o"
      for path in "${!cur[@]}"; do if [[ "${cur["$path"]}" == "$o" ]]; then orig="$path"; fi; done
      if [[ -n "${KS_OLD["$orig"]:-}" ]]; then cur["$orig"]="$n"; fi
    done
  done
  for orig in "${!cur[@]}"; do
    n="${cur["$orig"]}"
    if [[ -n "${KS_NEW["$n"]:-}" && -z "${KS_OLD["$n"]:-}" && -z "${KS_NEW["$orig"]:-}" ]]; then KS_REN["$n"]="$orig"; fi
  done
}

# _ks_evidence <versions>: is what the recorded version brought really in the app (OS21)? A record newer than the files
# would make the rule take Oliva's changes for things the app undid, and drop them in silence. None of it there: refused,
# unless the person says the app turned that version down. Some files without it: named, and the sync goes on.
_ks_evidence() {
  local v c past=0 path x o r; local -a has=() lacks=(); local -A X=() XC=()
  if [[ -n "${OLIVA_KIND_REJECTED:-}" && "$OLIVA_KIND_REJECTED" != "$KS_FROM" ]]; then
    _ss_msg "OLIVA_KIND_REJECTED=$OLIVA_KIND_REJECTED, but this app's $KS_KIND backend is recorded from Oliva $KS_FROM: it is said of that version only. Nothing was changed."; return 1
  fi
  while IFS=$'\t' read -r v c; do
    if [[ "$c" == "$KS_BASE" ]]; then past=1; continue; fi
    (( past )) || continue
    X=() XC=(); git cat-file -e "$c:$KS_SRC/kind.txt" 2>/dev/null || break     # the kind's first version: nothing to compare
    _ks_load "$c" X XC || break
    has=() lacks=()
    for path in $(printf '%s\n' "${!KS_OLD[@]}" "${!X[@]}" | LC_ALL=C sort -u); do
      if in_absent_slot "$path"; then continue; fi
      case "${KS_OLDC["$path"]:-${XC["$path"]:-}}" in app|lock) continue ;; esac     # the sync never writes them
      x="${X["$path"]:-}" o="${KS_APP["$path"]:-}"; r="${KS_OLD["$path"]:-}"
      if [[ "${r##* }" == "${x##* }" ]]; then continue; fi
      if [[ -z "$r" ]]; then if [[ -z "$o" ]]; then has+=("$path"); else lacks+=("$path"); fi; continue; fi
      if [[ -z "$o" ]]; then lacks+=("$path"); continue; fi
      _ks_blob "$r" > "$KS_TMP/c"; _ks_blob "$o" > "$KS_TMP/o"; : > "$KS_TMP/x"; if [[ -n "$x" ]]; then _ks_blob "$x" > "$KS_TMP/x"; fi
      if _ks_binary "$KS_TMP/c"; then
        if [[ "${o##* }" == "${x##* }" ]]; then lacks+=("$path"); else has+=("$path"); fi; continue
      fi
      case "$(LC_ALL=C awk '{ sub(/\r$/, "") } $0 == "" { next } f == 1 { C[$0] = 1 } f == 2 { X[$0] = 1 } f == 3 { O[$0] = 1 }
          END { for (l in C) if (!(l in X)) { a = 1; if (l in O) h = 1 }
                for (l in X) if (!(l in C)) { d = 1; if (l in O) k = 1 }
                print a ? (h ? "has" : "lacks") : d ? (k ? "lacks" : "has") : "-" }' f=1 "$KS_TMP/c" f=2 "$KS_TMP/x" f=3 "$KS_TMP/o")" in
        has) has+=("$path") ;; lacks) lacks+=("$path") ;; esac
    done
    (( ${#has[@]} + ${#lacks[@]} )) || continue       # nothing there tells the two versions apart: an older one may
    break
  done <<< "$1"
  if (( ${#has[@]} == 0 && ${#lacks[@]} > 0 )) && [[ "${OLIVA_KIND_REJECTED:-}" != "$KS_FROM" ]]; then
    _ss_msg "$OLIVA_SLOT_MARKER says the $KS_KIND backend's files came from Oliva $KS_FROM, but nothing that version changed is in this app (${lacks[*]}).
   - If the line is wrong, this sync would lose those changes without a word: put back the version the files really came from (git log -p -- $OLIVA_SLOT_MARKER), commit, and run it again.
   - If this app turned down everything $KS_FROM brought, on purpose, say so for this sync (never by changing the line):
       OLIVA_KIND_REJECTED=$KS_FROM scripts/oliva/sync.sh start $KS_REF
   Nothing was changed."; return 1
  fi
  KS_LACKS=("${lacks[@]}")
  return 0
}

_ks_stop() { die "the $KS_KIND backend: $* (above). Nothing was committed: git merge --abort undoes the merge."; }
_ks_put() {    # _ks_put <path> <mode> <sha>: the file, in the index and in the tree, with exactly that mode
  git update-index --add --cacheinfo "$2,$3,$1" && git checkout-index -f -u -q -- "$1" || _ks_stop "could not write $1"
}
_ks_rm() { git rm -q -f -- "$1" || _ks_stop "could not remove $1"; }
_ks_seed() {   # _ks_seed <path> <base> <ours> <theirs>: a conflict in the index (stages 1, 2, 3; an empty one is absent)
  local n=1 b lines="0 0000000000000000000000000000000000000000"$'\t'"$1"$'\n'
  for b in "$2" "$3" "$4"; do if [[ -n "$b" ]]; then lines+="$b $n"$'\t'"$1"$'\n'; fi; n=$((n + 1)); done
  printf '%s' "$lines" | git update-index --index-info || _ks_stop "could not record the conflict of $1"
}
# _ks_merge <path> <base> <ours> <theirs> <mode>: the three-way merge, in KS_MERGED: merged | clash | apart (a binary
# or a link: the app's is left in the tree). Never stages a conflict: the caller seeds it.
_ks_merge() {
  local path="$1" base="$2" ours="$3" theirs="$4" mode="$5" t="$KS_TMP" crlf=0 rc=0 sha f
  : > "$t/b"; if [[ -n "$base" ]]; then _ks_blob "$base" > "$t/b"; fi
  _ks_blob "$ours" > "$t/a"; _ks_blob "$theirs" > "$t/c"
  for f in a b c; do if _ks_binary "$t/$f"; then rc=1; fi; done
  if (( rc )) || [[ "${ours%% *}" == 120000 ]]; then KS_MERGED=apart; _ks_put "$path" ${ours}; return 0; fi
  # A copy the app re-encoded CRLF would clash on every line: merged on LF, written back CRLF.
  if ! grep -q $'\r' "$t/b" && ! grep -q $'\r' "$t/c" && [[ -s "$t/a" && "$(grep -c $'\r$' "$t/a")" == "$(wc -l < "$t/a")" ]]; then
    crlf=1; sed 's/\r$//' "$t/a" > "$t/a2"; mv "$t/a2" "$t/a"
  fi
  git merge-file -q -L app -L base -L oliva "$t/a" "$t/b" "$t/c" || rc=$?
  (( rc < 128 )) || _ks_stop "git could not merge $path"
  if (( crlf )); then
    if [[ -n "$(tail -c1 "$t/a")" ]]; then sed '$!s/$/\r/' "$t/a" > "$t/a2"; else sed 's/$/\r/' "$t/a" > "$t/a2"; fi
    mv "$t/a2" "$t/a"
  fi
  sha="$(git hash-object -w --no-filters --stdin < "$t/a")" || _ks_stop "could not store $path"
  _ks_put "$path" "$mode" "$sha"
  if (( rc )); then KS_MERGED=clash; else KS_MERGED=merged; fi
}
_ks_say() { printf '   %-10s %s\n' "$1" "$2"; }
_ks_conflict() { KS_ADVICE["$1"]="$2"; _ks_say "[CONFLICT]" "$1  → $2"; }
kind_sync_advice() { [[ -n "${KS_ADVICE["$1"]:-}" ]] && echo "${KS_ADVICE["$1"]}"; }

kind_sync_apply() {
  local rel prev class base ours theirs mode b o t moved f replayed=""; local -A done_=()
  echo; echo "── The $KS_KIND backend, an official one: Oliva $KS_FROM → $KS_TO, applied to this app's copy ──"
  if (( ${#KS_LACKS[@]} )); then
    echo "   Without what Oliva $KS_FROM changed in them (turned down by this app, or never applied: check if you do not remember it):"
    printf '      %s\n' "${KS_LACKS[@]}"
  fi
  for rel in $(printf '%s\n' "${!KS_NEW[@]}" | LC_ALL=C sort); do
    class="${KS_NEWC["$rel"]}" prev="${KS_REN["$rel"]:-$rel}" theirs="${KS_NEW["$rel"]}"
    done_["$prev"]=1
    if in_absent_slot "$rel"; then continue; fi
    base="${KS_OLD["$prev"]:-}" ours="${KS_APP["$prev"]:-}" moved=""
    if [[ "$prev" != "$rel" ]]; then
      if [[ -n "${KS_APP["$rel"]:-}" ]]; then
        # The app already has something at the new path: that is its file. A copy at the old one is judged as deleted.
        if [[ -n "$ours" ]]; then done_["$prev"]=""; base=""; fi
        ours="${KS_APP["$rel"]}"
      elif [[ -n "$ours" ]]; then
        _ks_rm "$prev"; _ks_put "$rel" ${ours}; moved=" (moved from $prev)"
      fi
    fi
    b="${base##* }" o="${ours##* }" t="${theirs##* }" mode="${theirs%% *}"
    # A mode the kind did not change stays the app's, except in an owned file Oliva writes.
    if [[ "$class" != owned && -n "$base" && -n "$ours" && "${base%% *}" == "$mode" ]]; then mode="${ours%% *}"; fi

    if [[ -z "$ours" ]]; then
      if [[ -z "$base" ]]; then
        _ks_put "$rel" ${theirs}
        if [[ "$class" == app ]]; then _ks_say new "$rel (yours from now on: no sync writes it again)"; else _ks_say new "$rel"; fi
      elif [[ "$class" == app || "$class" == lock || "$b" == "$t" ]]; then _ks_say "left out" "$rel (this app deleted it)"
      else
        _ks_put "$rel" ${theirs}; _ks_seed "$rel" "$base" "" "$theirs"
        _ks_conflict "$rel" "this app deleted it and Oliva changed it: git add $rel takes Oliva's, git rm $rel keeps it out"
      fi
      continue
    fi
    case "$class" in
      app) if [[ -n "$moved" ]]; then _ks_say moved "$rel$moved"; fi; continue ;;
      lock)
        if [[ "$b" != "$t" ]]; then _ks_say lock "$rel$moved: Oliva changed it; left as it is → scripts/oliva/sync.sh locks"
        elif [[ -n "$moved" ]]; then _ks_say moved "$rel$moved"; fi
        continue ;;
    esac
    if [[ "$o" == "$t" || "$o" == "$b" ]]; then
      if [[ "$ours" != "$mode $t" ]]; then _ks_put "$rel" "$mode" "$t"; _ks_say updated "$rel$moved"
      elif [[ -n "$moved" ]]; then _ks_say moved "$rel$moved"; fi
    elif [[ "$b" == "$t" ]]; then
      # Edited by the app alone. The kind may still have changed its mode.
      if [[ "${base%% *}" != "${theirs%% *}" && "${ours%% *}" != 120000 ]]; then _ks_put "$rel" "${theirs%% *}" "$o"; moved+=" (mode ${theirs%% *})"; fi
      if [[ "$class" == owned ]]; then _ks_say drift "$rel$moved: Oliva's file, edited by this app; kept as you have it"
      else _ks_say yours "$rel$moved: your changes kept, nothing new from Oliva"; fi
    else
      _ks_merge "$rel" "$base" "$ours" "$theirs" "$mode"
      case "$KS_MERGED:$class" in
        merged:shared) _ks_say merged "$rel$moved: your changes and Oliva's" ;;
        merged:*) _ks_seed "$rel" "$base" "$ours" "$theirs"
          _ks_conflict "$rel" "Oliva's file, edited by this app too. They merged without a clash: read it, then git add $rel" ;;
        clash:*) _ks_seed "$rel" "$base" "$ours" "$theirs"
          _ks_conflict "$rel" "both changed the same lines: combine them between the markers, then git add $rel" ;;
        *) _ks_seed "$rel" "$base" "$ours" "$theirs"
          _ks_conflict "$rel" "both changed it and it cannot be merged as text; yours is in the tree: git add $rel keeps it, git checkout --theirs -- $rel && git add $rel takes Oliva's" ;;
      esac
    fi
  done
  for rel in $(printf '%s\n' "${!KS_OLD[@]}" | LC_ALL=C sort); do      # gone from the kind
    if [[ -n "${done_["$rel"]:-}" || -n "${KS_NEW["$rel"]:-}" || "${KS_OLDC["$rel"]}" == app ]] || in_absent_slot "$rel"; then continue; fi
    ours="${KS_APP["$rel"]:-}" base="${KS_OLD["$rel"]}"
    [[ -n "$ours" ]] || continue
    if [[ "${ours##* }" == "${base##* }" ]]; then _ks_rm "$rel"; _ks_say removed "$rel"
    else
      _ks_seed "$rel" "$base" "$ours" ""
      _ks_conflict "$rel" "Oliva removed it and this app had edited it: git rm $rel lets it go, git add $rel keeps it as yours"
    fi
  done
  oliva_marker_set backend_from "$KS_TO" && git add -- "$OLIVA_SLOT_MARKER" || _ks_stop "could not record Oliva $KS_TO in $OLIVA_SLOT_MARKER"

  # rerere records each clash, and brings back a resolution given before. Not staged for the person, whatever
  # rerere.autoupdate says (cmd_start turns it on for Oliva's own merge): this is the app's code, it is read first.
  if (( ${#KS_ADVICE[@]} )); then
    git -c rerere.autoupdate=false rerere >/dev/null 2>&1 || true
    for f in "${!KS_ADVICE[@]}"; do
      if [[ "${KS_ADVICE["$f"]}" == both\ changed\ the\ same* ]] && ! grep -q '^<<<<<<< ' "$f"; then
        KS_ADVICE["$f"]="git brought back how you resolved it before: read it, then git add $f"; replayed+=" $f"
      fi
    done
    if [[ -n "$replayed" ]]; then echo "   Resolved as you did before, still to be read and added:$replayed"; fi
  fi
  rm -rf -- "${KS_TMP:?}"
}
