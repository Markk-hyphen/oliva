# shellcheck shell=bash
#
# Slot states (docs/roadmap/epics/E-backend-slot.md, phase C). Sourced. Self-contained on purpose:
# the deploys source scripts/lib/* without scripts/oliva/lib.sh (lesson of 1.12.0's build_guard).
#
#   oliva_slot <slot>        → prints default|custom; returns 1 (message on stderr) on any other
#                              value: a state Oliva cannot read is never taken as the default
#   oliva_slot_states        → "backend=custom …", one word per slot named in slot-paths.txt
#   oliva_slot_names         → the slot names slot-paths.txt knows (one per line)
#
# The state lives in the app's tracked marker .oliva-app as `<slot>=custom` (written by
# `./oliva init --backend=custom`). No line, or no marker (Oliva's own repository): default.

OLIVA_SLOT_MARKER="${OLIVA_SLOT_MARKER:-.oliva-app}"
OLIVA_SLOT_PATHS="${OLIVA_SLOT_PATHS:-scripts/oliva/slot-paths.txt}"

oliva_slot() {
  local v
  v="$(sed -n "s/^$1=//p" "$OLIVA_SLOT_MARKER" 2>/dev/null | sed -n '$p' | tr -d '\r')"
  case "$v" in
    ""|default) echo default ;;
    custom)     echo custom ;;
    *) echo "!! $OLIVA_SLOT_MARKER says $1=$v: Oliva only knows $1=custom (or no line, the default). Fix that line." >&2
       return 1 ;;
  esac
}

oliva_slot_names() {
  { echo backend; awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$OLIVA_SLOT_PATHS" 2>/dev/null; } | sort -u
}

oliva_slot_states() {
  local s out="" st
  while IFS= read -r s; do
    st="$(oliva_slot "$s")" || return 1
    out+="$s=$st "
  done < <(oliva_slot_names)
  echo "${out% }"
}
