#!/usr/bin/env bash
#
# The one reader of .oliva-app (scaffolding A1): scripts/lib/slot-state.sh. Every state of every slot read
# back, the capabilities per state, the writer, and the 💥: every marker Oliva cannot read is an error with
# its own message, never the default. No docker, ~2 s.
#
#   tests/slot-state.sh
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
W="$(mktemp -d)"; trap 'chmod -R u+rw "$W" 2>/dev/null; rm -rf "$W"' EXIT
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS+1)); }
cd "$W" || exit 1
mkdir -p scripts/oliva scripts/lib
cp "$SRC"/scripts/oliva/{slot-states,slot-paths,slot-services}.txt scripts/oliva/
cp "$SRC/scripts/lib/slot-state.sh" "$SRC/scripts/lib/backend-slot.sh" "$SRC/scripts/lib/kind.sh" scripts/lib/
source "$SRC/tests/lib/testkind.sh"
testkind_write kinds/backend/testkind; testkind_without kinds/backend/testkind supports-realtime supports-scheduler
export OLIVA_KINDS_DIR="$W/kinds"
run() { bash -c 'source scripts/lib/backend-slot.sh; "$@"' _ "$@" 2>"$W/err"; }
rc_of() { run "$@" >/dev/null; echo $?; }
err_has() { grep -qF -- "$1" "$W/err"; }
marker() { printf '%s\n' "$@" > .oliva-app; }

echo "── reading"
rm -f .oliva-app
[[ "$(run oliva_states | paste -sd' ')" == "backend=default frontend=default database=default queue=default realtime=default scheduler=default gateway=default" ]] \
  && ok "no marker (Oliva's own repository): every slot default" || bad "no marker: $(run oliva_states | paste -sd' ')"
marker name=app adopted_on=1.14.0 date=2026-12-05 compose_layout=1.14.0
[[ "$(rc_of oliva_marker_check)" == 0 && "$(run oliva_state backend)" == default ]] && ok "a real app's marker (identity keys only): valid, default" || bad "real marker: $(cat "$W/err")"
n=0; m=0
while read -r _ slot states; do
  for st in $states; do
    [[ "$st" == kind ]] && { [[ "$slot" == backend ]] && st=testkind || continue; }
    m=$((m+1)); marker name=app "$slot=$st"
    [[ "$(run oliva_state "$slot")" == "$st" ]] && n=$((n+1)) || bad "$slot=$st read back as '$(run oliva_state "$slot")': $(cat "$W/err")"
  done
done < <(grep '^slot ' scripts/oliva/slot-states.txt)
(( n == m && m >= 16 )) && ok "every state of every slot read back ($n)" || bad "states read back: $n of $m"
printf 'name=app\r\nbackend=custom\r\n' > .oliva-app
[[ "$(run oliva_state backend)" == custom ]] && ok "CRLF marker read" || bad "CRLF: $(cat "$W/err")"

echo "── backend_from (official kinds, OS21)"
marker name=app backend=testkind backend_from=1.16.0; [[ "$(rc_of oliva_marker_check)$(run oliva_kind backend)" == 0testkind ]] && ok "a kind and its version" || bad "kind marker: $(cat "$W/err")"
marker name=app backend=custom; [[ -z "$(run oliva_kind backend)" && ! -s "$W/err" ]] && ok "custom is no official kind" || bad "oliva_kind custom"
for v in 1.16 v1.16.0 "" 1.16.0x; do marker name=app backend=testkind "backend_from=$v"; [[ "$(rc_of oliva_marker_check)" == 1 ]] && err_has "is not an Oliva version" && ok "backend_from=$v: refused" || bad "backend_from=$v: $(cat "$W/err")"; done

echo "── capabilities"
cap() { local s="$1" c="$2"; run "$c" "$s"; echo $?; }
row() { echo "$(cap "$1" slot_present)$(cap "$1" slot_is_oliva_default)$(cap "$1" slot_owned_by_app)$(cap "$1" slot_tested_from_outside)"; }
marker name=app;                  [[ "$(row backend)" == 0011 ]] && ok "default: present, Oliva's, not the app's, not tested from outside" || bad "default row $(row backend)"
marker name=app backend=custom;   [[ "$(row backend)" == 0100 ]] && ok "custom: present, not Oliva's, the app's, tested from outside" || bad "custom row $(row backend)"
marker name=app backend_from=1.15.0 backend=testkind; [[ "$(row backend)" == 0110 ]] && ok "a kind: present, not Oliva's, not the app's, tested from outside" || bad "kind row $(row backend)"
marker name=app queue=absent;     [[ "$(row queue)" == 1111 ]] && ok "absent: nothing" || bad "absent row $(row queue)"
marker name=app
[[ "$(rc_of backend_can supports-queue)$(rc_of backend_can supports-scheduler)$(rc_of backend_can needs-database)" == 000 ]] && ok "default backend: needs a database, supports queue and scheduler (data)" || bad "default caps"
marker name=app backend_from=1.15.0 backend=testkind
[[ "$(rc_of backend_can supports-queue)$(rc_of backend_can supports-realtime)" == 01 ]] && ok "a kind's capabilities from its kind.txt" || bad "kind caps"
marker name=app backend=absent
[[ "$(rc_of backend_can needs-database)" == 1 ]] && ok "absent backend: supports nothing" || bad "absent caps"
marker name=app backend=custom
sed 's/{{[A-Z_]*}}/x/g' "$SRC/scripts/oliva/templates/backend-custom/CONTRACT.md.tpl" > /dev/null 2>&1
mkdir -p backend; cp "$SRC/scripts/oliva/templates/backend-custom/CONTRACT.md.tpl" backend/CONTRACT.md
[[ "$(rc_of backend_can supports-queue)" == 2 ]] && ok "custom, card says pending: 2 (not declared), never a no" || bad "custom pending: $(rc_of backend_can supports-queue) $(cat "$W/err")"
sed -i 's/^Uses queues:.*/Uses queues: yes/; s/^Publishes realtime:.*/Publishes realtime: no/' backend/CONTRACT.md
[[ "$(rc_of backend_can supports-queue)$(rc_of backend_can supports-realtime)" == 01 ]] && ok "custom: the card's declarations (yes / no)" || bad "custom decl: $(cat "$W/err")"

echo "── writer"
marker name=app date=2026-12-05
run oliva_marker_set backend custom && run oliva_marker_set backend custom && run oliva_marker_set compose_layout 1.15.0
[[ "$(grep -c '^backend=' .oliva-app)" == 1 && "$(run oliva_state backend)" == custom && "$(run oliva_marker_get compose_layout)" == 1.15.0 && "$(run oliva_marker_get name)" == app ]] \
  && ok "set twice: one line; other keys kept" || bad "writer: $(cat .oliva-app | paste -sd' ')"
[[ "$(stat -c %a .oliva-app)" == 644 ]] && ok "the marker stays 644 (mktemp makes 0600)" || bad "mode $(stat -c %a .oliva-app)"
run oliva_marker_set compose_layout 1.15.1; [[ "$(grep -c '^compose_layout=' .oliva-app)" == 1 ]] && ok "replacing a value: one line" || bad "replace"
marker name=app backend=custom backend=default
[[ "$(rc_of oliva_marker_set queue absent)" == 1 ]] && [[ "$(grep -c '^queue=' .oliva-app)" == 0 ]] && ok "never writes over a broken marker" || bad "set over a duplicate"
[[ "$(rc_of oliva_marker_set "bad key" x)" == 1 ]] && ok "refuses a key that is not a key" || bad "bad key"
marker name=app
[[ "$(rc_of oliva_marker_set backend fastapl)" == 1 ]] && ! grep -q fastapl .oliva-app && ok "refuses to write a state the slot does not take (validated before it lands)" || bad "set invalid value: $(cat .oliva-app | paste -sd' ')"
[[ -z "$(find . -maxdepth 1 -name '.oliva-app.*')" ]] && ok "no temporary file left behind" || bad "temp left: $(ls -a)"

echo "── 💥 markers Oliva cannot read (each: an error naming it, rc 1, never the default)"
boom() { local name="$1" want="$2"; shift 2; marker "$@"
  local r; r="$(rc_of oliva_state backend)"
  if [[ "$r" != 0 ]] && err_has "$want"; then ok "💥 $name → \"$want\""; else bad "💥 $name: rc $r, $(cat "$W/err")"; fi
  local c; run slot_present backend >/dev/null; c=$?; (( c == 2 )) || bad "💥 $name: slot_present answered $c (must be 2, not a yes/no)"; }
boom "backend=fastapl" "backend=fastapl is not a state of the backend slot. Valid: default, testkind, custom, absent" name=app backend=fastapl
boom "a duplicate line" '"backend" appears twice' name=app backend=custom backend=custom
boom "gateway=absent" "gateway=absent is not a state of the gateway slot. Valid: default" name=app gateway=absent
boom "frontend=fastapi (kinds only where the slot takes them)" "frontend=fastapi is not a state of the frontend slot" name=app frontend=fastapi
boom "an unknown key" '"colour" is neither a slot' name=app colour=blue
boom "a line without =" '"backend custom" is not key=value' name=app "backend custom"
boom "an empty value" "backend= is not a state of the backend slot" name=app "backend="
marker name=app backend=fastapl
r="$(OLIVA_KINDS_DIR="$W/nokinds" rc_of oliva_state backend)"
[[ "$r" == 1 ]] && err_has "Valid: default, custom, absent." && ok "💥 no kind installed: the valid list names only real states (never the word 'kind')" || bad "no kinds: $(cat "$W/err")"
marker name=app; chmod 000 .oliva-app
[[ "$(rc_of oliva_state backend)" == 1 ]] && err_has "exists but cannot be read" && ok "💥 an unreadable marker → error" || bad "💥 unreadable: $(cat "$W/err")"
chmod 644 .oliva-app; mv scripts/oliva/slot-states.txt scripts/oliva/x
[[ "$(rc_of oliva_state backend)" == 1 ]] && err_has "slot-states.txt is missing" && ok "💥 the data file missing → error" || bad "💥 no data: $(cat "$W/err")"
mv scripts/oliva/x scripts/oliva/slot-states.txt
marker name=app frontend=nope colour=blue
out="$(bash -ec 'source scripts/lib/slot-state.sh; oliva_marker_check; echo AFTER' 2>&1)"
grep -q "frontend=nope" <<< "$out" && grep -q '"colour"' <<< "$out" && ! grep -q AFTER <<< "$out" && ok "under set -e: every error printed, then the caller stops" || bad "set -e: $out"

echo "── A3: the combination (oliva_states_check)"
grep -v '^pending' scripts/oliva/slot-states.txt > "$W/nopending.txt"   # phase B, simulated: every state runs
chk()  { bash -c 'source scripts/lib/slot-state.sh; oliva_states_check' 2>"$W/err"; }       # the reader alone
chkB() { OLIVA_SLOT_STATES="$W/nopending.txt" chk; }
says() { local w; for w in "$@"; do grep -qF -- "$w" "$W/err" || return 1; done; }
no_rule_numbers() { ! grep -qE '\bC[0-9]+\b' "$W/err"; }
marker name=app adopted_on=1.14.0 date=2026-12-05 compose_layout=1.14.0
chk && [[ ! -s "$W/err" ]] && ok "the three real apps' marker (identity only): valid, silent" || bad "real marker: $(cat "$W/err")"
# Since B6 every absent runs; frontend=custom is the one state still pending.
marker name=app frontend=custom
if ! chk && says "frontend=custom: this version of Oliva knows the state but does not run it yet" "remove the line \`frontend=custom\`"; then ok "not run yet, refused with its fix: frontend=custom"
else bad "pending frontend=custom: $(cat "$W/err")"; fi
OLIVA_STATES_FIX=flags chk; says "leave out --frontend=custom" && ok "with OLIVA_STATES_FIX=flags (birth) the fix is the flag" || bad "flags fix: $(cat "$W/err")"
for st in "queue=absent" "realtime=absent"; do
  marker name=app "$st"
  chk && ok "B6: $st runs (no pending line): valid" || bad "$st after B6: $(cat "$W/err")"
done
marker name=app scheduler=absent
chk && ok "B6: scheduler=absent runs (no pending line): valid" || bad "scheduler=absent after B6: $(cat "$W/err")"
marker name=app gateway=absent
! chk && says "gateway=absent is not a state of the gateway slot" && ok "gateway=absent refused (the data gives the gateway one state)" || bad "gateway=absent: $(cat "$W/err")"
# The rules, with every state running (phase B simulated).
marker name=app backend=absent frontend=absent database=absent queue=absent realtime=absent scheduler=absent
! chkB && says "backend and frontend are both absent: nothing would answer behind the gateway" && ok "both backend and frontend absent: refused" || bad "C2: $(cat "$W/err")"
marker name=app backend=absent queue=absent
! chkB && says "backend is absent, but database realtime scheduler are present" "database=absent realtime=absent scheduler=absent" && ok "backend absent with backend-tied slots present: refused, naming each" || bad "C3: $(cat "$W/err")"
marker name=app backend=absent database=absent queue=absent realtime=absent scheduler=absent
chkB && ok "a frontend-only app (backend and every tied slot absent): valid" || bad "frontend-only: $(cat "$W/err")"
marker name=app database=absent
! chkB && says "database is absent, but the backend (default) needs one" && ! says "sends its updates through a database table" && ok "database absent under the default backend: refused once (the realtime rule does not repeat the fix)" || bad "C4: $(cat "$W/err")"
testkind_write kinds/backend/hubkind; testkind_without kinds/backend/hubkind needs-database supports-queue supports-scheduler; echo publishes-through-database >> kinds/backend/hubkind/kind.txt
marker name=app backend_from=1.15.0 backend=hubkind database=absent queue=absent scheduler=absent
! chkB && says "realtime is present and the backend (hubkind) sends its updates through a database table" && ok "realtime through a database table with no database (a kind that needs none otherwise): refused" || bad "C6: $(cat "$W/err")"
marker name=app backend_from=1.15.0 backend=hubkind database=absent queue=absent scheduler=absent realtime=absent
chkB && ok "the same kind with realtime absent: valid" || bad "C6 fixed: $(cat "$W/err")"
marker name=app backend_from=1.15.0 backend=testkind
! chkB && says "scheduler is present, but the backend (testkind) does not use it (the testkind kind" && ok "scheduler present under a kind that does not support it: refused, the kind named as evidence" || bad "C7 kind: $(cat "$W/err")"
# A custom backend answers from its card.
mkdir -p backend
card() { sed -e "s/^Uses queues: pending/Uses queues: $1/" -e "s/^Runs scheduled tasks: pending/Runs scheduled tasks: $2/" "$SRC/scripts/oliva/templates/backend-custom/CONTRACT.md.tpl" > backend/CONTRACT.md; }
marker name=app backend=custom
card yes yes; chkB && [[ ! -s "$W/err" ]] && ok "custom, card yes/yes: valid, silent" || bad "custom yes: $(cat "$W/err")"
card no yes;  ! chkB && says "queue is present, but the backend (custom) does not use it (backend/CONTRACT.md says 'Uses queues: no')" "./oliva slot queue absent" "Uses queues: yes" && ok "custom, card 'Uses queues: no', phase B: refused, both fixes named" || bad "C5 custom: $(cat "$W/err")"
card yes no;  ! chkB && says "scheduler is present, but the backend (custom)" "Runs scheduled tasks: no" && ok "custom, card 'Runs scheduled tasks: no', phase B: refused" || bad "C7 custom: $(cat "$W/err")"
card no no;   ! chk && says "queue is present, but the backend (custom) does not use it" "scheduler is present, but the backend (custom)" && ok "custom, card no/no, since B6 (absent runs): refused, not just announced" || bad "C5/C7 since B6: $(cat "$W/err")"
card no no;   ! OLIVA_STATES_FIX=flags chk && says "add --queue=absent" "add --scheduler=absent" && ok "… with OLIVA_STATES_FIX=flags: the fixes are flags" || bad "C5/C7 flags: $(cat "$W/err")"
card pending pending; chkB && ok "custom, card pending: not refused here (the card guard asks for the answer)" || bad "pending card: $(cat "$W/err")"
marker name=app backend=custom queue=absent scheduler=absent
card no no; chkB && ok "custom, card no/no with queue and scheduler absent: valid" || bad "custom absent: $(cat "$W/err")"
marker name=app backend=custom
card no yes; ! chkB && says "Uses queues: no" && ok "the card reader is loaded by the check itself (only slot-state.sh sourced): a 'no' is still read" || bad "card reader: $(cat "$W/err")"
rm -rf backend kinds/backend/hubkind
marker name=app backend=fastapl
! chk && says "backend=fastapl is not a state of the backend slot" && ok "an unreadable marker: the check stops on it first" || bad "typo: $(cat "$W/err")"
# Every message names evidence and a fix, never a rule's number (OS15).
for m in "backend=absent frontend=absent database=absent queue=absent realtime=absent scheduler=absent" "backend=absent queue=absent" "database=absent"; do
  # shellcheck disable=SC2086
  marker name=app $m; chkB; cat "$W/err" >> "$W/allmsgs"; done
cp "$W/allmsgs" "$W/err"; no_rule_numbers && [[ "$(grep -c '^!!' "$W/err")" == "$(grep -c '→' "$W/err")" ]] && ok "every refusal names its fix (→) and no rule number" || bad "messages: $(cat "$W/err")"

echo "── A2: no tool reads the marker or decides by a state's name outside the reader (grep, on the repository)"
# Oliva's code: the scripts, the CLI, CI. Tests and templates are not tools.
# The globs expand inside the repository (the test runs in a temp dir): a glob that matched nothing would
# scan nothing, silently. So the list is built there, and the scan refuses a short list.
mapfile -t CODE < <(cd "$SRC" && ls oliva scripts/oliva/*.sh scripts/lib/*.sh scripts/deploy.sh scripts/deploy-staging.sh scripts/down.sh scripts/down-staging.sh .github/workflows/ci.yml)
(( ${#CODE[@]} >= 25 )) && ok "the scan covers ${#CODE[@]} files of Oliva's code" || bad "the scan covers only ${#CODE[@]} files: a glob did not expand"
gscan() { ( cd "$SRC" && grep -nE "$1" "${CODE[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*#' | grep -v '^scripts/lib/slot-state.sh:' ); }
hits="$(gscan '(^|[^a-z_])(sed|grep|awk|cat|tr|head|tail|cut|source)[[:space:]][^|;)]*(\.oliva-app|OLIVA_APP_MARKER|OLIVA_SLOT_MARKER)' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*echo ')"
[[ -z "$hits" ]] && ok "no reader of .oliva-app outside the reader" || bad "the marker read outside the reader:"$'\n'"$hits"
hits="$(gscan '>>?[[:space:]]*"?(\$\{?OLIVA_APP_MARKER|\$\{?OLIVA_SLOT_MARKER|\.oliva-app)')"
[[ -z "$hits" ]] && ok "no writer of .oliva-app outside the reader" || bad "the marker written outside the reader:"$'\n'"$hits"
hits="$(gscan '(oliva_state|oliva_states|oliva_slot|oliva_slot_states|oliva_marker_get|oliva_marker_check|slot_present|slot_is_oliva_default|slot_owned_by_app|slot_tested_from_outside|backend_can)\b[^|;]*2>/dev/null' | grep -v 'reader-error-shown')"
[[ -z "$hits" ]] && ok "no call to the reader with its error discarded (except where the line says where it is shown)" || bad "the reader's error discarded:"$'\n'"$hits"
hits="$(gscan '"\$(\{)?(bslot|bstate|BACKEND_SLOT|BACKEND_STATE|DOCTOR_BACKEND|st|state)(\})?" *(==|!=) *"?(custom|default)\b')"
[[ -z "$hits" ]] && ok "no decision by comparing a state's name (capabilities instead)" || bad "decisions by a state's name:"$'\n'"$hits"
hits="$(gscan '\boliva_slot(_states)?\b')"
[[ -z "$hits" ]] && ok "oliva_slot is gone (no caller was left)" || bad "oliva_slot still called:"$'\n'"$hits"

# A file that calls the reader loads it itself (directly, or through backend-slot.sh, which does): one that
# relied on its caller's order would get a 127 inside an `if`, read as "no", the default's path, silently.
RFN='\b(oliva_state|oliva_states|oliva_marker_get|oliva_marker_check|oliva_marker_set|slot_present|slot_is_oliva_default|slot_owned_by_app|slot_tested_from_outside|backend_can)\b'
hits=""
for f in "${CODE[@]}"; do
  [[ "$f" == scripts/lib/slot-state.sh || "$f" == *.yml ]] && continue
  grep -vE '^[[:space:]]*#' "$SRC/$f" | grep -qE "$RFN" || continue
  grep -qE 'source .*(slot-state|backend-slot)\.sh' "$SRC/$f" || hits+="$f "
done
[[ -z "$hits" ]] && ok "every file that calls the reader sources it itself" || bad "calls the reader without sourcing it: $hits"

echo; (( FAILS == 0 )) && { echo "slot-state: every assertion held"; exit 0; }; echo "slot-state: $FAILS failed"; exit 1
