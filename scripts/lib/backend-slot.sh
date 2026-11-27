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

# ── The contract card (backend/CONTRACT.md, phase C, QC2) ────────────────────────────────
# Written by `./oliva init --backend=custom`, then the app's. Prose for people, and read by the
# tools: each clause of the contract is a `### <Clause>` heading followed by `Status: pending|done`,
# and the declarations are `<Declaration>: pending|yes|no` lines. Strict on purpose: a card Oliva
# cannot read is an error that names the line, never "all done".
#
#   oliva_card_read [file]  → stdout: `clause<TAB>kind<TAB>name<TAB>status` and
#                             `decl<TAB>name<TAB>value` rows; return 1 (errors on stderr) when the
#                             card is missing or not readable
OLIVA_CARD="${OLIVA_CARD:-backend/CONTRACT.md}"
OLIVA_CARD_MANDATORY="Image|Server|Migrate|Seed|Signals"
OLIVA_CARD_RECOMMENDED="Logs|Database URL|Trusted hosts|Error envelope|Tests|Probes"
OLIVA_CARD_DECLARED="Trusted proxies|Draining|Request isolation"
OLIVA_CARD_DECLARATIONS="Uses queues|Publishes realtime|Runs scheduled tasks"

oliva_card_read() {
  local card="${1:-$OLIVA_CARD}"
  [[ -f "$card" ]] || { echo "!! $card is missing: this app declares backend=custom, and the card is how Oliva knows where its backend stands. Restore it (git log -- $card), or write it again: ./oliva init --adopt --backend=custom" >&2; return 1; }
  awk -v card="$card" -v M="$OLIVA_CARD_MANDATORY" -v R="$OLIVA_CARD_RECOMMENDED" \
      -v D="$OLIVA_CARD_DECLARED" -v DE="$OLIVA_CARD_DECLARATIONS" '
    function err(msg) { printf "!! %s:%d: %s\n", card, NR, msg > "/dev/stderr"; bad = 1 }
    BEGIN {
      n = split(M, a, "|"); for (i = 1; i <= n; i++) kind[a[i]] = "mandatory"
      n = split(R, a, "|"); for (i = 1; i <= n; i++) kind[a[i]] = "recommended"
      n = split(D, a, "|"); for (i = 1; i <= n; i++) kind[a[i]] = "declared"
      n = split(DE, a, "|"); for (i = 1; i <= n; i++) isdecl[a[i]] = 1
    }
    { sub(/\r$/, "") }
    /^## / { sect = substr($0, 4); cur = ""; next }
    /^### / {
      cur = substr($0, 5); sub(/[[:space:]]+$/, "", cur)
      if (!(cur in kind)) { cur = ""; next }           # a heading of the app'"'"'s own: not a clause
      if (cur in status) err("the clause \"" cur "\" appears twice")
      next
    }
    /^Status:/ {
      if (cur == "") next
      v = $0; sub(/^Status:[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
      if (cur in status) next
      if (v != "pending" && v != "done") { err("clause \"" cur "\": \"Status: " v "\" (use pending or done)"); status[cur] = "?"; next }
      status[cur] = v; next
    }
    {
      line = $0
      for (d in isdecl) if (index(line, d ":") == 1) {
        v = substr(line, length(d) + 2); sub(/^[[:space:]]*/, "", v); sub(/[[:space:]]+$/, "", v)
        if (d in decl) err("the declaration \"" d "\" appears twice")
        else if (v != "pending" && v != "yes" && v != "no") { err("\"" d ": " v "\" (use yes, no or pending)"); decl[d] = "?" }
        else decl[d] = v
      }
    }
    END {
      for (c in kind) if (!(c in status)) { printf "!! %s: the clause \"%s\" (%s) is missing, or has no \"Status: pending|done\" line under its heading\n", card, c, kind[c] > "/dev/stderr"; bad = 1 }
      for (d in isdecl) if (!(d in decl)) { printf "!! %s: the declaration line \"%s: pending|yes|no\" is missing\n", card, d > "/dev/stderr"; bad = 1 }
      if (bad) exit 1
      n = split(M "|" R "|" D, order, "|")
      for (i = 1; i <= n; i++) printf "clause\t%s\t%s\t%s\n", kind[order[i]], order[i], status[order[i]]
      n = split(DE, order, "|")
      for (i = 1; i <= n; i++) printf "decl\t%s\t%s\n", order[i], decl[order[i]]
    }' "$card"
}
