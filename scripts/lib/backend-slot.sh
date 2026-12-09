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

OLIVA_SLOT_SERVICES="${OLIVA_SLOT_SERVICES:-scripts/oliva/slot-services.txt}"

# Where Oliva's data files are read from disk. The two names above are repository paths (sync.sh also
# reads them from a ref with `git show <ref>:<path>`); on disk they resolve against OLIVA_DATA_ROOT: the
# checkout (`.`) for every tool, the extracted destination under a sync hand-off (1.14.2, OS9), where the
# app's tree is still the previous version until the merge (runbook N1).
oliva_data_file() { case "$1" in /*) echo "$1" ;; *) echo "${OLIVA_DATA_ROOT:-.}/$1" ;; esac; }

# oliva_slot_services <slot> [file] → the slot's services, space-separated with a space at each end
# (" migrate backend … "), from scripts/oliva/slot-services.txt (or the file given: sync.sh reads the
# ref's copy). Empty when the slot has no line.
oliva_slot_services() {
  local f="${2:-$(oliva_data_file "$OLIVA_SLOT_SERVICES")}"
  # Never fails: a script sourcing this under `set -e` must not die silently on a checkout without the
  # file (a tree older than 1.14.0, or a test copying only part of the machinery). No file: empty.
  [[ -r "$f" ]] || { echo " "; return 0; }
  awk -v s="$1" '!/^#/ && $1 == s { for (i = 2; i <= NF; i++) out = out " " $i } END { print out " " }' "$f" 2>/dev/null || echo " "
  return 0
}

# The services built from backend/Dockerfile: in an app with backend=custom, compose/backend/dev.yml (their
# dev setup) is the app's. One list for init.sh and sync.sh, read from the data file.
# shellcheck disable=SC2034  # used by the scripts that source this file
OLIVA_BACKEND_IMAGE_SERVICES="$(oliva_slot_services backend)"
[[ "$OLIVA_BACKEND_IMAGE_SERVICES" == " " ]] && OLIVA_BACKEND_IMAGE_SERVICES=" migrate backend worker realtime-relay scheduler "

# oliva_service_blocks "<svc> …" < compose-file → the blocks of those services in its `services:`
# section, each with the comment lines just above it (they describe that service, not the one
# before). Lets sync.sh compare only the backend-image blocks of two versions of the override.
oliva_service_blocks() {
  awk -v want=" $1 " '
    /^services:/ { insvc = 1; next }
    !insvc { next }
    /^[^ #]/ { insvc = 0; next }                                     # another top-level key
    /^  [a-zA-Z0-9_-]+:[[:space:]]*$/ {                              # a service starts
      name = $1; sub(/:$/, "", name); keep = index(want, " " name " ") > 0
      if (keep) printf "%s", buf
      buf = ""; if (keep) print; next }
    /^  #/ || /^[[:space:]]*$/ { buf = buf $0 "\n"; next }          # belongs to the next service
    { if (keep) printf "%s", buf; buf = ""; if (keep) print }'
}

# The one reader of the marker (scaffolding A1). oliva_slot stays for the callers A2 has not moved yet: it
# answers only default|custom, and refuses every other state out loud (absent and the kinds are not
# handled by those callers), so no caller takes a state it does not know for the default.
# shellcheck source=/dev/null
source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"
oliva_slot() {
  local v
  v="$(oliva_state "$1")" || return 1
  case "$v" in
    default|custom) echo "$v" ;;
    *) echo "!! $OLIVA_SLOT_MARKER says $1=$v: this tool does not handle that state yet (only default and custom)." >&2
       return 1 ;;
  esac
}

oliva_slot_names() {
  { echo backend; awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$(oliva_data_file "$OLIVA_SLOT_PATHS")" 2>/dev/null; } | sort -u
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

# ── What the card says, said on every run (phase C, QC2/QC5) ─────────────────────────────
#   backend_card_guard COMPOSE...  → 0 fine or only warnings; 1 an error (stderr): the card cannot
#                                    be read, or it declares scheduled tasks with no scheduler
# Default backend: nothing to say. Custom: a missing or unreadable card is an error (the guards
# that read its declarations would be blind); a clause still pending warns on every run (the image
# gate measures the mandatory ones for real, the card says what the app claims); the
# `Runs scheduled tasks` declaration is checked here (queues and realtime: queue-guard.sh).
backend_card_guard() {
  local rows pend_m pend_r pend_d decl services
  [[ "$(oliva_slot backend 2>/dev/null)" == custom ]] || return 0
  if ! rows="$(oliva_card_read)"; then
    echo "!! backend=custom, and backend/CONTRACT.md cannot be read (above): Oliva cannot tell where this backend stands, nor which services it needs." >&2
    return 1
  fi
  pend_m="$(awk -F'\t' '$1 == "clause" && $2 == "mandatory" && $4 == "pending" { printf "%s%s", s, $3; s = ", " }' <<< "$rows")"
  pend_r="$(awk -F'\t' '$1 == "clause" && $2 == "recommended" && $4 == "pending" { printf "%s%s", s, $3; s = ", " }' <<< "$rows")"
  pend_d="$(awk -F'\t' '$1 == "clause" && $2 == "declared" && $4 == "pending" { printf "%s%s", s, $3; s = ", " }' <<< "$rows")"
  [[ -n "$pend_m" ]] && echo "!  backend/CONTRACT.md: mandatory clauses still pending: $pend_m. The image gate tests them on every deploy; mark each done once your backend honours it." >&2
  [[ -n "$pend_r" ]] && echo "!  backend/CONTRACT.md: recommended clauses pending: $pend_r (the stack works without them)." >&2
  [[ -n "$pend_d" ]] && echo "   backend/CONTRACT.md: declared clauses not stated yet: $pend_d." >&2

  decl="$(awk -F'\t' '$1 == "decl" && $2 == "Runs scheduled tasks" { print $3 }' <<< "$rows")"
  (( $# )) || return 0
  services=" $("$@" config --services 2>/dev/null | tr '\n' ' ')"
  case "$decl" in
    pending) echo "!  backend/CONTRACT.md says 'Runs scheduled tasks: pending': Oliva cannot see whether your backend needs cron → answer yes or no there." >&2 ;;
    no) [[ "$services" == *" scheduler "* ]] && echo "!  backend/CONTRACT.md says 'Runs scheduled tasks: no', but the 'cron' profile runs the scheduler → turn it off, or answer yes." >&2 ;;
    yes)
      if [[ "$services" != *" scheduler "* ]]; then
        cat >&2 <<'MSG'

!! ================================================================
!! SCHEDULED TASKS DECLARED WITH NO SCHEDULER: backend/CONTRACT.md
!! says 'Runs scheduled tasks: yes', but the 'cron' profile is off:
!! no scheduler runs, and your tasks never would.
!!
!! Fix: in this machine's .env add cron to COMPOSE_PROFILES
!!   COMPOSE_PROFILES=cron          (or queues,cron)
!! ================================================================

MSG
        return 1
      fi ;;
  esac
  return 0
}

# ── The conformance verdict, for the image at hand (phase C, QC2/QC6) ─────────────────────
#   oliva_conformance_status <image>  → one line on stdout; return 0 CONFORMANT for this very image,
#                                       1 a mandatory clause failed on it, 2 not tested for it
#                                       (no verdict, another image, an incomplete run)
# The verdict is written by ./oliva conformance in .oliva/conformance-state (gitignored), tied to
# what the image is (oliva_image_identity): a changed image is never taken for a tested one, and a
# rebuild from cache of the same code is the same image.
OLIVA_CONFORMANCE_STATE="${OLIVA_CONFORMANCE_STATE:-.oliva/conformance-state}"

# oliva_image_identity <image> → what the image IS: a hash of its layers and its config (command,
# entrypoint, env, healthcheck, labels). Not `.Id`: with Docker's containerd image store the ID is
# the digest of an index that carries a provenance attestation with timestamps, so every rebuild,
# even fully cached, gets a new ID and a verdict tied to it never applied again (1.13.0, measured on
# GitHub's ubuntu-26.04 runners; the classic store keeps the ID stable, which hid it).
oliva_image_identity() {
  local j
  j="$(docker image inspect -f '{{json .RootFS.Layers}}{{json .Config}}' "$1" 2>/dev/null)" || return 1
  [[ -n "$j" ]] || return 1
  j="$(printf '%s' "$j" | sha256sum)"   # no `cut`: a caller's function of that name would run instead
  printf 'layers+config:%s' "${j%% *}"
}

oliva_conformance_status() {
  local img="$1" id st_id verdict date failed ident st_ident
  id="$(docker image inspect -f '{{.Id}}' "$img" 2>/dev/null)" \
    || { echo "the image $img is not built: no verdict can apply to it (build it, then ./oliva conformance)"; return 2; }
  ident="$(oliva_image_identity "$img")" || ident=""
  if [[ ! -f "$OLIVA_CONFORMANCE_STATE" ]]; then
    echo "declared, not tested: ./oliva conformance has never run here → run it (it tests $img against the contract)"; return 2
  fi
  st_id="$(sed -n 's/^image_id=//p' "$OLIVA_CONFORMANCE_STATE")"
  st_ident="$(sed -n 's/^image_identity=//p' "$OLIVA_CONFORMANCE_STATE")"
  verdict="$(sed -n 's/^verdict=//p' "$OLIVA_CONFORMANCE_STATE")"
  date="$(sed -n 's/^date=//p' "$OLIVA_CONFORMANCE_STATE")"
  # A verdict written before 1.13.1 has no identity: its ID still decides (stable on the classic store).
  if [[ -n "$st_ident" ]]; then
    [[ "$st_ident" == "$ident" ]] && st_id="$id" || st_id=""
  fi
  if [[ -z "$st_id" || "$st_id" != "$id" ]]; then
    echo "not tested for THIS image: the last verdict ($verdict, $date) was on another build → run ./oliva conformance"; return 2
  fi
  case "$verdict" in
    CONFORMANT) echo "CONFORMANT for this image ($date)"; return 0 ;;
    NOT_CONFORMANT)
      failed="$(awk -F= '$2 == "FAIL" { printf "%s%s", s, $1; s = " " }' "$OLIVA_CONFORMANCE_STATE")"
      echo "NOT CONFORMANT for this image ($date): $failed failed → ./oliva conformance shows why"; return 1 ;;
    INCOMPLETE) echo "INCOMPLETE for this image ($date): a mandatory clause was not tested → ./oliva conformance --staging <image>"; return 2 ;;
    *) echo "unreadable verdict in $OLIVA_CONFORMANCE_STATE → run ./oliva conformance"; return 2 ;;
  esac
}
