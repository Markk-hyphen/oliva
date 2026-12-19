# shellcheck shell=bash
#
# The one reader (and writer) of the app's marker, .oliva-app (scaffolding, phase A1). Sourced.
# Self-contained on purpose: the deploys source scripts/lib/* without scripts/oliva/lib.sh.
# Every function fails on what it cannot read (message on stderr, return 1): an unreadable marker, an
# unknown key, a duplicate line or an unknown state is never taken as the default.
#
#   oliva_marker_get <key>          → the value ("" when the key is absent)
#   oliva_marker_set <key> <value>  → writes key=value in place (or appends); one line per key
#   oliva_marker_check              → validates every line of the marker
#   oliva_state <slot>              → default | <kind> | custom | absent   (no line, or no marker: default)
#   oliva_states                    → "<slot>=<state>" for every slot, one per line
#   oliva_kind <slot>               → the official kind that fills the slot; nothing when none does (1: cannot be read)
#   slot_present <slot>             → 0 when the slot is filled (any state but absent)
#   slot_is_oliva_default <slot>    → 0 for Oliva's default (the backend: Oliva's PHP, Doctrine, composer)
#   slot_owned_by_app <slot>        → 0 when the app owns the slot's paths (custom): the sync keeps them its
#   slot_tested_from_outside <slot> → 0 when Oliva tests the slot from outside (custom, an official kind)
#   backend_can <capability>        → 0 yes, 1 no, 2 not declared yet (a custom card's `pending`)
#   oliva_state_runs <slot> <state> → 0 when this tree runs the state (not a `pending` line of the data)
#   oliva_states_check              → the marker, then the combination rules C1–C7 (C8 is a birth flag, init's;
#                                     C9, C10 are oliva_marker_check's): 0 valid (notices on stderr), 1 refused.
#                                     OLIVA_STATES_FIX=flags phrases each fix as init's flags (birth, B6)
#   oliva_absent_paths <slot>       → the patterns an absent slot takes with it (slot-absent-paths.txt), one per line
#
# Errors print the reason and return 1 (capabilities: 2) from every function; callers never discard them
# (A2's grep test), and every tool runs oliva_marker_check first and stops on it, so a capability's 2 is
# never mistaken for a "no".
OLIVA_SLOT_MARKER="${OLIVA_SLOT_MARKER:-.oliva-app}"
OLIVA_SLOT_STATES="${OLIVA_SLOT_STATES:-scripts/oliva/slot-states.txt}"
OLIVA_KINDS_DIR="${OLIVA_KINDS_DIR:-scripts/oliva/kinds}"
OLIVA_SLOT_ABSENT_PATHS="${OLIVA_SLOT_ABSENT_PATHS:-scripts/oliva/slot-absent-paths.txt}"
# Keys of the marker that are not slots: the app's identity and the compose layout it crossed to.
# backend_from: the Oliva version the files of the backend's kind came from (OS21: the base of the next sync's merge).
# Written at birth and by a finished sync, never by hand; it goes with an official kind and only with one.
OLIVA_MARKER_KEYS="name born_on adopted_on date backend_from compose_layout"

_ss_data() { case "$1" in /*) echo "$1" ;; *) echo "${OLIVA_DATA_ROOT:-.}/$1" ;; esac; }
_ss_msg() { echo "!! $*" >&2; }   # prints only: every caller returns explicitly (safe under set -e)

# _ss_slots → "<slot> <state>…" lines from slot-states.txt.
_ss_slots() {
  local f; f="$(_ss_data "$OLIVA_SLOT_STATES")"
  [[ -r "$f" ]] || { _ss_msg "$f is missing or unreadable: Oliva cannot tell which slots exist."; return 1; }
  awk '$1 == "slot" { $1 = ""; sub(/^ /, ""); print }' "$f"
}

# _ss_lines → the marker's non-empty, non-comment lines, CR stripped. No marker: nothing (Oliva's own repo).
_ss_lines() {
  [[ -e "$OLIVA_SLOT_MARKER" ]] || return 0
  [[ -r "$OLIVA_SLOT_MARKER" ]] || { _ss_msg "$OLIVA_SLOT_MARKER exists but cannot be read: Oliva cannot tell what this app is."; return 1; }
  tr -d '\r' < "$OLIVA_SLOT_MARKER" | awk 'NF && !/^[[:space:]]*#/'
}

_ss_kinds() { local d; for d in "$(_ss_data "$OLIVA_KINDS_DIR")/$1"/*/; do if [[ -d "$d" ]]; then basename "$d"; fi; done; }

oliva_marker_check() {
  local slots lines key val st ok k bad=0
  slots="$(_ss_slots)" || return 1
  lines="$(_ss_lines)" || return 1
  declare -A seen=()
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    if [[ "$line" != *=* ]]; then _ss_msg "$OLIVA_SLOT_MARKER: \"$line\" is not key=value."; bad=1; continue; fi
    key="${line%%=*}"; val="${line#*=}"
    if [[ -n "${seen[$key]:-}" ]]; then _ss_msg "$OLIVA_SLOT_MARKER: \"$key\" appears twice (\"$key=${seen[$key]}\" and \"$line\"): keep one line."; bad=1; continue; fi
    seen[$key]="$val"
    if [[ "$key" == backend_from && ! "$val" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      _ss_msg "$OLIVA_SLOT_MARKER: backend_from=$val is not an Oliva version (X.Y.Z). Restore the line as it was: git log -p -- $OLIVA_SLOT_MARKER"; bad=1; continue
    fi
    [[ " $OLIVA_MARKER_KEYS " == *" $key "* ]] && continue
    st="$(awk -v s="$key" '$1 == s { $1 = ""; print }' <<< "$slots")"
    if [[ -z "$st" ]]; then
      _ss_msg "$OLIVA_SLOT_MARKER: \"$key\" is neither a slot ($(awk '{ printf "%s%s", s, $1; s = ", " }' <<< "$slots")) nor one of Oliva's keys ($OLIVA_MARKER_KEYS)."; bad=1; continue
    fi
    ok=0
    for k in $st; do
      [[ "$k" == kind ]] && continue
      [[ "$k" == "$val" ]] && ok=1
    done
    if (( ! ok )) && [[ " $st " == *" kind "* && -n "$val" ]] && grep -qx -- "$val" <<< "$(_ss_kinds "$key")"; then ok=1; fi
    if (( ! ok )); then
      local known; known="$(for k in $st; do if [[ "$k" == kind ]]; then _ss_kinds "$key"; else echo "$k"; fi; done | paste -sd' ')"
      _ss_msg "$OLIVA_SLOT_MARKER: $key=$val is not a state of the $key slot. Valid: ${known// /, }."; bad=1
    fi
  done <<< "$lines"
  return "$bad"
}

oliva_marker_get() {
  local lines; lines="$(_ss_lines)" || return 1
  local n; n="$(awk -F= -v k="$1" '$1 == k { c++ } END { print c + 0 }' <<< "$lines")"
  (( n <= 1 )) || { _ss_msg "$OLIVA_SLOT_MARKER: \"$1\" appears $n times: keep one line."; return 1; }
  awk -v k="$1" 'index($0, k "=") == 1 { print substr($0, length(k) + 2) }' <<< "$lines"
}

oliva_marker_set() {
  local key="$1" val="$2" tmp
  [[ "$key" =~ ^[a-z_]+$ ]] || { _ss_msg "oliva_marker_set: \"$key\" is not a key."; return 1; }
  [[ "$val" != *$'\n'* ]] || { _ss_msg "oliva_marker_set: a value is one line."; return 1; }
  oliva_marker_check || { _ss_msg "$OLIVA_SLOT_MARKER: not written (fix the lines above first)."; return 1; }
  tmp="$(mktemp "${OLIVA_SLOT_MARKER}.XXXXXX")" || return 1
  { [[ -e "$OLIVA_SLOT_MARKER" ]] && tr -d '\r' < "$OLIVA_SLOT_MARKER" | awk -v k="$key" 'index($0, k "=") != 1'
    printf '%s=%s\n' "$key" "$val"; } > "$tmp" || { rm -f "$tmp"; return 1; }
  chmod 644 "$tmp"                                     # mktemp makes 0600; the marker is a plain tracked file
  OLIVA_SLOT_MARKER="$tmp" oliva_marker_check || { rm -f "$tmp"; _ss_msg "$OLIVA_SLOT_MARKER: $key=$val not written."; return 1; }
  mv -f "$tmp" "$OLIVA_SLOT_MARKER" || { rm -f "$tmp"; return 1; }
}

# oliva_marker_unset <key>: removes the key's line (a slot back at default has no line, as a born app's marker).
oliva_marker_unset() {
  local key="$1" tmp
  [[ "$key" =~ ^[a-z_]+$ ]] || { _ss_msg "oliva_marker_unset: \"$key\" is not a key."; return 1; }
  oliva_marker_check || { _ss_msg "$OLIVA_SLOT_MARKER: not written (fix the lines above first)."; return 1; }
  [[ -e "$OLIVA_SLOT_MARKER" ]] || return 0
  tmp="$(mktemp "${OLIVA_SLOT_MARKER}.XXXXXX")" || return 1
  tr -d '\r' < "$OLIVA_SLOT_MARKER" | awk -v k="$key" 'index($0, k "=") != 1' > "$tmp" || { rm -f "$tmp"; return 1; }
  chmod 644 "$tmp"
  OLIVA_SLOT_MARKER="$tmp" oliva_marker_check || { rm -f "$tmp"; _ss_msg "$OLIVA_SLOT_MARKER: $key not removed."; return 1; }
  mv -f "$tmp" "$OLIVA_SLOT_MARKER" || { rm -f "$tmp"; return 1; }
}

oliva_state() {
  local v
  oliva_marker_check || return 1
  _ss_slots | awk -v s="$1" '$1 == s { f = 1 } END { exit !f }' \
    || { _ss_msg "\"$1\" is not a slot Oliva knows."; return 1; }
  v="$(oliva_marker_get "$1")" || return 1
  echo "${v:-default}"
}

oliva_states() {
  local s st
  oliva_marker_check || return 1
  while read -r s _; do
    st="$(oliva_marker_get "$s")" || return 1
    echo "$s=${st:-default}"
  done < <(_ss_slots)
}

# A state that is a name of its own is a kind: oliva_marker_check accepted it because its directory exists.
oliva_kind() {
  local st; st="$(oliva_state "$1")" || return 1
  case "$st" in default|custom|absent) ;; *) echo "$st" ;; esac
}
# backend_skip_reason → why a check that reads Oliva's default backend does not run here. A kind is not the app's own
# backend: those checks read another one, and its own go through the contract.
backend_skip_reason() {
  local st k; st="$(oliva_state backend)" || return 1; k="$(oliva_kind backend)" || return 1
  if [[ -n "$k" ]]; then echo "backend=$st: a check of the default backend's"; else echo "backend=$st: outside Oliva's net"; fi
}
# _ss_kind_lib: the kind's reader, loaded only by an app that has one.
_ss_kind_lib() {
  declare -F oliva_kind_read >/dev/null && return 0
  # shellcheck source=/dev/null
  source "$(dirname "${BASH_SOURCE[0]}")/kind.sh" || { _ss_msg "kind.sh cannot be loaded."; return 1; }
}

slot_present() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" != absent ]]; }
slot_is_oliva_default() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" == default ]]; }
slot_owned_by_app() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" == custom ]]; }
slot_tested_from_outside() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" != default && "$st" != absent ]]; }

# backend_can <needs-database|supports-queue|supports-realtime|supports-scheduler>
backend_can() {
  local cap="$1" st f decl
  case "$cap" in needs-database|supports-queue|supports-realtime|supports-scheduler|publishes-through-database) ;;
    *) _ss_msg "backend_can: \"$cap\" is not a capability."; return 2 ;; esac
  st="$(oliva_state backend)" || return 2
  case "$st" in
    absent) return 1 ;;
    default)
      f="$(_ss_data "$OLIVA_SLOT_STATES")"
      awk -v c="$cap" '$1 == "default" && $2 == "backend" { for (i = 3; i <= NF; i++) if ($i == c) f = 1 } END { exit !f }' "$f" ;;
    custom)
      case "$cap" in
        needs-database) return 0 ;;       # the card has no such declaration yet: assume it does (C4 stays safe)
        publishes-through-database) return 1 ;;   # it posts to the hub itself, or through a relay of its own
        supports-queue) decl="Uses queues" ;; supports-realtime) decl="Publishes realtime" ;;
        supports-scheduler) decl="Runs scheduled tasks" ;;
      esac
      declare -F oliva_card_read >/dev/null || { _ss_msg "backend_can: the card reader (backend-slot.sh) is not loaded."; return 2; }
      local rows v; rows="$(oliva_card_read)" || return 2
      v="$(awk -F'\t' -v d="$decl" '$1 == "decl" && $2 == d { print $3 }' <<< "$rows")"
      case "$v" in yes) return 0 ;; no) return 1 ;; *) return 2 ;; esac ;;
    *)
      f="$(_ss_data "$OLIVA_KINDS_DIR")/backend/$st/kind.txt"
      [[ -r "$f" ]] || { _ss_msg "$f is missing: the kind \"$st\" cannot say what it supports."; return 2; }
      awk -v c="$cap" '{ sub(/\r$/, "") } $1 == c { f = 1 } END { exit !f }' "$f" ;;
  esac
}

# oliva_absent_paths <slot> → its patterns; 1 (said) when the data is unreadable or names none for a slot that has
# files of its own (only the gateway, never absent, has none): an empty answer would remove nothing, silently.
oliva_absent_paths() {
  local f out; f="$(_ss_data "$OLIVA_SLOT_ABSENT_PATHS")"
  [[ -r "$f" ]] || { _ss_msg "$f is missing or unreadable: Oliva cannot tell what an absent $1 takes with it."; return 1; }
  out="$(awk -v s="$1" '$1 == s && NF == 2 { print $2 }' "$f")"
  [[ -n "$out" ]] || { _ss_msg "$f names nothing for the $1 slot."; return 1; }
  echo "$out"
}

# _ss_fix <the fix in the marker's words> <the same in init's flags>: which one the caller asked for.
_ss_fix() { if [[ "${OLIVA_STATES_FIX:-}" == flags ]]; then echo "$2"; else echo "$1"; fi; }

# oliva_state_runs <slot> <state> → 0 when this tree runs it; 1 when the data marks it `pending`.
oliva_state_runs() {
  local f; f="$(_ss_data "$OLIVA_SLOT_STATES")"
  ! awk -v s="$1" -v v="$2" '$1 == "pending" && $2 == s { for (i = 3; i <= NF; i++) if ($i == v) f = 1 } END { exit !f }' "$f"
}

# _ss_evidence <capability> → where the backend's answer comes from, for a message.
_ss_evidence() {
  local st; st="$(oliva_state backend)" || return 0
  case "$st" in
    default) echo "Oliva's default backend" ;;
    custom) case "$1" in
      supports-queue) echo "backend/CONTRACT.md says 'Uses queues: no'" ;;
      supports-scheduler) echo "backend/CONTRACT.md says 'Runs scheduled tasks: no'" ;;
      supports-realtime) echo "backend/CONTRACT.md says 'Publishes realtime: no'" ;;
      *) echo "backend=custom" ;; esac ;;
    *) echo "the $st kind (scripts/oliva/kinds/backend/$st/kind.txt)" ;;
  esac
}

# oliva_states_check: what the marker says must be a combination Oliva can run. Each refusal names the
# evidence and the fix, never the rule's number (OS15). A rule whose only fix is a state this tree does not
# run yet is announced, not refused (phase B turns it into a refusal by removing the `pending` line).
oliva_states_check() {
  oliva_marker_check || return 1
  # A custom backend answers from its card, read by backend-slot.sh: without it every answer would be
  # "not declared" and C5/C7 would pass unseen.
  if ! declare -F oliva_card_read >/dev/null; then
    # shellcheck source=/dev/null
    source "$(dirname "${BASH_SOURCE[0]}")/backend-slot.sh" || { _ss_msg "states: backend-slot.sh cannot be loaded."; return 1; }
  fi
  # An official kind is what its manifest says (C1): one Oliva cannot read whole is refused here, before anything asks it.
  local kst kfrom; kst="$(oliva_kind backend)" || return 1; kfrom="$(oliva_marker_get backend_from)" || return 1
  if [[ -z "$kst" && -n "$kfrom" ]]; then
    _ss_msg "$OLIVA_SLOT_MARKER: backend_from=$kfrom says which version an official backend came from, but backend is $(oliva_state backend) → one of the two lines was edited by hand: git log -p -- $OLIVA_SLOT_MARKER"; return 1
  fi
  if [[ -n "$kst" ]]; then
    [[ -n "$kfrom" ]] || { _ss_msg "$OLIVA_SLOT_MARKER: backend=$kst without backend_from: Oliva cannot tell which version its files came from, so no sync could update them safely → restore the line: git log -p -- $OLIVA_SLOT_MARKER"; return 1; }
    _ss_kind_lib || return 1
    oliva_kind_read backend "$kst" >/dev/null || { _ss_msg "the $kst kind is not valid (above): these files are Oliva's, so restore them as Oliva ships them → git log -- $OLIVA_KINDS_DIR/backend/$kst"; return 1; }
  fi
  local -A S; local line errs=0 s b rc tied=() order=() c4=0 states
  states="$(oliva_states)" || { _ss_msg "states: the marker's slots cannot be read."; return 1; }
  while IFS= read -r line; do [[ -n "$line" ]] || continue; S[${line%%=*}]="${line#*=}"; order+=("${line%%=*}"); done <<< "$states"
  (( ${#S[@]} )) || { _ss_msg "states: the marker's slots cannot be read."; return 1; }
  _ss_no() { _ss_msg "$*"; errs=1; }
  _ss_note() { echo "!  $*" >&2; }

  # States this tree knows but does not run yet.
  for s in "${order[@]}"; do
    oliva_state_runs "$s" "${S[$s]}" && continue
    _ss_no "$s=${S[$s]}: this version of Oliva knows the state but does not run it yet: the stacks would still run Oliva's $s, silently → $(_ss_fix "remove the line \`$s=${S[$s]}\` from $OLIVA_SLOT_MARKER" "leave out --$s=${S[$s]}")."
  done
  (( errs )) && return 1

  b="${S[backend]}"
  # C1
  [[ "${S[gateway]}" == absent ]] && _ss_no "gateway=absent: every request enters through the gateway, it cannot be left out → $(_ss_fix "remove the line \`gateway=absent\` from $OLIVA_SLOT_MARKER" "leave out --gateway=absent")."
  # C2
  [[ "$b" == absent && "${S[frontend]}" == absent ]] && _ss_no "backend and frontend are both absent: nothing would answer behind the gateway → $(_ss_fix "keep one of them (remove its \`=absent\` line from $OLIVA_SLOT_MARKER)" "keep one of them (leave out --backend=absent or --frontend=absent)")."
  if [[ "$b" == absent ]]; then
    # C3
    for s in database queue realtime scheduler; do [[ "${S[$s]}" != absent ]] && tied+=("$s"); done
    (( ${#tied[@]} )) && _ss_no "backend is absent, but ${tied[*]} $( (( ${#tied[@]} > 1 )) && echo are || echo is) present: they serve the backend and nothing would use them → $(_ss_fix "add $(printf '%s=absent ' "${tied[@]}")to $OLIVA_SLOT_MARKER, or give the app a backend" "add $(printf -- '--%s=absent ' "${tied[@]}")or give the app a backend (leave out --backend=absent)")."
  else
    # C4
    if [[ "${S[database]}" == absent ]]; then
      rc=0; backend_can needs-database || rc=$?
      (( rc != 1 )) && { c4=1; _ss_no "database is absent, but the backend ($b) needs one ($(_ss_evidence needs-database)) → $(_ss_fix "remove \`database=absent\` from $OLIVA_SLOT_MARKER" "leave out --database=absent")."; }
    fi
    # C5, C7: a present slot the backend does not use.
    local cap slot card
    for slot in queue scheduler; do
      [[ "${S[$slot]}" == absent ]] && continue
      case "$slot" in queue) cap=supports-queue card="Uses queues" ;; scheduler) cap=supports-scheduler card="Runs scheduled tasks" ;; esac
      rc=0; backend_can "$cap" || rc=$?
      (( rc == 1 )) || continue     # yes, or a card's `pending` (the card guard asks for the answer)
      if oliva_state_runs "$slot" absent; then
        _ss_no "$slot is present, but the backend ($b) does not use it ($(_ss_evidence "$cap")) → $(_ss_fix "./oliva slot $slot absent" "add --$slot=absent")$([[ "$b" == custom ]] && echo ", or answer '$card: yes' in backend/CONTRACT.md if it does")."
      else
        _ss_note "$slot is present but the backend ($b) does not use it ($(_ss_evidence "$cap")): its services stay off while their profile is; \`$slot=absent\` is not run by this version of Oliva yet."
      fi
    done
    # C6
    if (( ! c4 )) && [[ "${S[realtime]}" != absent && "${S[database]}" == absent ]]; then
      rc=0; backend_can publishes-through-database || rc=$?
      (( rc != 1 )) && _ss_no "realtime is present and the backend ($b) sends its updates through a database table, but database is absent → $(_ss_fix "remove \`database=absent\`, or add \`realtime=absent\` to $OLIVA_SLOT_MARKER" "leave out --database=absent, or add --realtime=absent")."
    fi
  fi
  unset -f _ss_no _ss_note
  return "$errs"
}
