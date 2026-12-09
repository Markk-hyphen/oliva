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
#   slot_present <slot>             → 0 when the slot is filled (any state but absent)
#   slot_is_oliva_default <slot>    → 0 for Oliva's default (the backend: Oliva's PHP, Doctrine, composer)
#   slot_owned_by_app <slot>        → 0 when the app owns the slot's paths (custom): the sync keeps them its
#   slot_tested_from_outside <slot> → 0 when Oliva tests the slot from outside (custom, an official kind)
#   backend_can <capability>        → 0 yes, 1 no, 2 not declared yet (a custom card's `pending`)
#
# Errors print the reason and return 1 (capabilities: 2) from every function; callers never discard them
# (A2's grep test), and every tool runs oliva_marker_check first and stops on it, so a capability's 2 is
# never mistaken for a "no".
OLIVA_SLOT_MARKER="${OLIVA_SLOT_MARKER:-.oliva-app}"
OLIVA_SLOT_STATES="${OLIVA_SLOT_STATES:-scripts/oliva/slot-states.txt}"
OLIVA_KINDS_DIR="${OLIVA_KINDS_DIR:-scripts/oliva/kinds}"
# Keys of the marker that are not slots: the app's identity and the compose layout it crossed to.
OLIVA_MARKER_KEYS="name born_on adopted_on date compose_layout"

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

slot_present() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" != absent ]]; }
slot_is_oliva_default() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" == default ]]; }
slot_owned_by_app() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" == custom ]]; }
slot_tested_from_outside() { local st; st="$(oliva_state "$1")" || return 2; [[ "$st" != default && "$st" != absent ]]; }

# backend_can <needs-database|supports-queue|supports-realtime|supports-scheduler>
backend_can() {
  local cap="$1" st f decl
  case "$cap" in needs-database|supports-queue|supports-realtime|supports-scheduler) ;;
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
      awk -v c="$cap" '$1 == c { f = 1 } END { exit !f }' "$f" ;;
  esac
}
