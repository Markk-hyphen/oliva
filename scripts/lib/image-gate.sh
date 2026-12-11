#!/usr/bin/env bash
#
# The image gate (docs/roadmap/epics/E-backend-slot.md, phase C, QC5). Tests the backend image
# ABOUT TO BE DEPLOYED against the mandatory clauses that are cheap to test (Q3: Server, Migrate,
# Seed, Signals), the same way for the default backend and a custom one. The deploys run it after
# `build` and before `down` (possible since X21: the new image exists while the old stack serves);
# `./oliva verify` runs it after `prod-build`. It replaces the Symfony route grep of 1.11.0.
#
#   image-gate.sh COMPOSE...       e.g. image-gate.sh docker compose $(./oliva compose-files prod)
#       Reads the resolved config: the image every service built from the backend's Dockerfile
#       runs, each one's command, the backend's environment AS COMPOSE RESOLVES IT, the gateway's
#       image (the probe: built in the same deploy, no pull).
#   image-gate.sh --image IMG --target prod|staging|dev [--exec CMD]... [--env-file F]
#                 [--probe-image IMG] [--entrypoint E] [-- ARG...]
#       The same checks on one image (tests).
#
# Checks, on one image:
#   exec     every command a service runs from it exists and is executable. Read with
#            `docker create` + `docker cp` over the image's PATH: nothing runs, no shell needed
#   seed     oliva-seed absent from a prod image, present in staging/dev
#   probes   oliva-probe absent from a prod image; GET /_oliva/slow not answered 200 by it
#   health   started alone on an internal network, no database: GET /health → 200 application/json;
#            and the image declares a HEALTHCHECK, which, run once inside it, exits 0 (the worker and
#            the realtime relay wait for a HEALTHY backend: without one they never start, after `down`)
#   signals  `docker stop -t 10` ends it without SIGKILL
#
# Exit 0 every check held; 1 one failed (each failure says what it saw and the fix).
# OLIVA_GATE_START_BOUND (default 30) bounds the wait for /health, in seconds.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BOUND="${OLIVA_GATE_START_BOUND:-30}"
GRACE=10
FAILED=0
LIVENESS=1
TMPD="$(mktemp -d)"; NET=""; SRV=""
cleanup() {
  [[ -n "$SRV" ]] && docker rm -f "$SRV" >/dev/null 2>&1
  [[ -n "$NET" ]] && docker network rm "$NET" >/dev/null 2>&1
  rm -rf "$TMPD"
}
trap cleanup EXIT
trap 'echo "!! image gate interrupted" >&2; cleanup; exit 130' INT TERM

ok()  { echo "   ok    $1  $2"; }
bad() { echo "!! FAIL  $1  $2" >&2; FAILED=1; }

# The backend slot absent (scaffolding B4): no backend image to gate. Said, never silent. The reader's error
# stops the gate (a marker it cannot read is not "absent").
# shellcheck source=/dev/null
source "$HERE/slot-state.sh" || { echo "!! image gate: slot-state.sh cannot be loaded" >&2; exit 1; }
_gate_rc=0; slot_present backend || _gate_rc=$?
case $_gate_rc in
  1) echo "   SKIP  image gate (backend absent: no backend image in this stack)"; exit 0 ;;
  2) echo "!! image gate: .oliva-app cannot be read (above)" >&2; exit 1 ;;
esac

# ── one image ──────────────────────────────────────────────────────────────────────────
# gate_image IMAGE TARGET PROBE_IMAGE ENV_FILE ENTRYPOINT "EXEC…" ARG…
gate_image() {
  local img="$1" target="$2" probe="$3" envf="$4" ep="$5" execs="$6"; shift 6
  local cid path rc c t0 t1 ms code ct out ex prod=0
  [[ "$target" == prod ]] && prod=1
  echo ">> image gate: $img (target $target)"
  t0=$SECONDS

  cid="$(docker create --entrypoint /oliva-gate-never-runs "$img" 2>/dev/null)" \
    || { bad image "$img does not exist locally (was it built?)"; return; }
  path="$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$img" | sed -n 's/^PATH=//p')"
  path="${path:-/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin}"
  # has_exec NAME → 0 executable, 2 present but not executable, 1 absent
  has_exec() {
    local d mode cands=() ds
    if [[ "$1" == /* ]]; then cands=("$1"); else IFS=: read -ra ds <<< "$path"; for d in "${ds[@]}"; do cands+=("$d/$1"); done; fi
    for d in "${cands[@]}"; do
      mode="$(docker cp "$cid:$d" - 2>/dev/null | tar -tvf - 2>/dev/null | sed -n '1s/ .*//p')"
      [[ -n "$mode" ]] || continue
      [[ "$mode" == l* || "$mode" == *x* ]] && return 0
      return 2
    done
    return 1
  }
  for c in $execs; do
    has_exec "$c"; rc=$?
    case $rc in
      0) ok exec "$c present and executable" ;;
      2) bad exec "$c is in the image but not executable → chmod +x it in backend/Dockerfile" ;;
      *) bad exec "$c is missing from the image: the service that runs it would never start → add it in backend/Dockerfile (docs/oliva/backend-contract.md)" ;;
    esac
  done
  has_exec oliva-seed; rc=$?
  if (( prod )); then
    (( rc == 1 )) && ok seed "oliva-seed absent from the production image" \
      || bad seed "oliva-seed is in the PRODUCTION image: production could be seeded, its data replaced → copy it only in the staging/dev stages"
    has_exec oliva-probe; rc=$?
    (( rc == 1 )) && ok probes "oliva-probe absent from the production image" \
      || bad probes "oliva-probe is in the PRODUCTION image → copy it only in the staging/dev stages (conformance runs it on staging)"
  else
    (( rc == 0 )) && ok seed "oliva-seed present in the $target image" \
      || bad seed "oliva-seed missing or not executable in the $target image: the staging deploy seeds with it → add it to that stage (one that prints 'nothing to seed' and exits 0 honours the clause)"
  fi
  docker rm -f "$cid" >/dev/null 2>&1
  (( LIVENESS )) || { echo "   image gate: $img, $(( SECONDS - t0 )) s (commands only)"; return; }

  # The image's own HEALTHCHECK. Without one, `depends_on: service_healthy` (worker, realtime-relay)
  # makes `up` fail with "has no healthcheck configured", and a deploy finds out after `down`.
  local hc=()
  mapfile -t hc < <(docker image inspect -f '{{if .Config.Healthcheck}}{{range .Config.Healthcheck.Test}}{{println .}}{{end}}{{end}}' "$img" 2>/dev/null | sed '/^$/d')
  if (( ${#hc[@]} == 0 )) || [[ "${hc[0]}" == NONE ]]; then
    bad health "the image declares no HEALTHCHECK: the worker and the realtime relay wait for a healthy backend and would never start, and \`up --wait\` cannot tell started from ready → add one to backend/Dockerfile that GETs /health (HEALTHCHECK CMD …)"
  fi

  # liveness, no database, then SIGTERM
  NET="oliva-gate-$$-$RANDOM"; SRV="oliva-gate-srv-$$-$RANDOM"
  docker network create --internal "$NET" >/dev/null || { bad health "cannot create a network for the test"; return; }
  local run=(docker run -d --name "$SRV" --network "$NET")
  [[ -n "$envf" ]] && run+=(--env-file "$envf")
  [[ -n "$ep" ]] && run+=(--entrypoint "$ep")
  if ! "${run[@]}" "$img" "$@" >/dev/null 2>"$TMPD/run.err"; then
    bad health "the image does not start: $(sed -n 1p "$TMPD/run.err")"
    return
  fi
  probe_get() {   # probe_get PATH → sets code, ct
    out="$(docker run --rm --network "$NET" --entrypoint wget "$probe" \
            -S -q -O /dev/null -T 3 --header 'Host: localhost' "http://$SRV$1" 2>&1)" || true
    code="$(sed -n 's/^ *HTTP\/[0-9.]* \([0-9][0-9][0-9]\).*/\1/p' <<< "$out" | sed -n '$p')"
    ct="$(sed -n 's/^ *[Cc]ontent-[Tt]ype: *//p' <<< "$out" | sed -n '$p' | tr -d '\r')"
  }
  local up=0 alive=1 tl=$SECONDS
  code="" ct=""
  while :; do
    [[ "$(docker inspect -f '{{.State.Running}}' "$SRV" 2>/dev/null)" == true ]] || { alive=0; break; }
    probe_get /health
    [[ "$code" == 200 && "$ct" == application/json* ]] && { up=1; break; }
    # A definite wrong answer for 5 s is not a slow start: stop waiting.
    [[ "$code" =~ ^(404|405|5[0-9][0-9])$ || ( "$code" == 200 && "$ct" != application/json* ) ]] && (( SECONDS - tl >= 5 )) && break
    (( SECONDS - tl >= BOUND )) && break
    sleep 1
  done
  if (( up )); then
    ok health "GET /health → 200 $ct, with no database"
    # Run the image's HEALTHCHECK once, as Docker would: a check that calls a tool the image lacks
    # (curl in an image without curl) is never healthy, and nothing else would notice before `down`.
    if (( ${#hc[@]} )) && [[ "${hc[0]}" != NONE ]]; then
      local hrc=0 hout
      case "${hc[0]}" in
        CMD-SHELL) hout="$(docker exec "$SRV" /bin/sh -c "${hc[1]}" 2>&1)" || hrc=$? ;;
        CMD)       hout="$(docker exec "$SRV" "${hc[@]:1}" 2>&1)" || hrc=$? ;;
        *)         hrc=99; hout="unknown healthcheck form ${hc[0]}" ;;
      esac
      if (( hrc == 0 )); then ok health "the image's HEALTHCHECK passes inside it (${hc[*]:1})"
      else bad health "the image's HEALTHCHECK (${hc[*]:1}) fails inside it, exit $hrc: $(sed -n '$p' <<< "$hout") → a tool it calls may be missing from the image"; fi
    fi
  elif (( ! alive )); then
    bad health "the server exited while starting, before answering /health. Its last lines:"
    docker logs --tail 8 "$SRV" 2>&1 | sed 's/^/            /' >&2
  else
    case "$code" in
      200) bad health "GET /health answered 200 but '$ct': it must be application/json" ;;
      404) bad health "GET /health answered 404: the backend has no /health route (contract, Server clause)" ;;
      5??) bad health "GET /health answered $code: it must not depend on the database or any I/O (there is none here, on purpose)" ;;
      "")  bad health "GET /health never answered within ${BOUND} s: is the server listening on :80, plain HTTP? does /health wait for the database? (a slow start: OLIVA_GATE_START_BOUND)" ;;
      *)   bad health "GET /health answered $code (expected 200 application/json)" ;;
    esac
  fi
  if (( prod && up )); then
    probe_get "/_oliva/slow?ms=1"
    [[ "$code" == 200 ]] && bad probes "the production image answers GET /_oliva/slow: the probe must exist only in staging/dev" \
      || ok probes "GET /_oliva/slow not served by the production image (${code:-no answer})"
  fi
  if [[ "$(docker inspect -f '{{.State.Running}}' "$SRV" 2>/dev/null)" == true ]]; then
    t1=$EPOCHREALTIME
    docker stop -t "$GRACE" "$SRV" >/dev/null
    ms=$(( (${EPOCHREALTIME/./} - ${t1/./}) / 1000 ))
    ex="$(docker inspect -f '{{.State.ExitCode}}' "$SRV")"
    if [[ "$ex" == 137 ]]; then bad signals "SIGTERM ignored: killed after the ${GRACE} s grace period → handle SIGTERM (or run under an init); every deploy would SIGKILL it"
    else ok signals "stopped on SIGTERM in ${ms} ms (exit $ex)"; fi
  fi
  docker rm -f "$SRV" >/dev/null 2>&1; SRV=""
  docker network rm "$NET" >/dev/null 2>&1; NET=""
  echo "   image gate: $img, $(( SECONDS - t0 )) s"
}

# ── direct mode ────────────────────────────────────────────────────────────────────────
if [[ "${1:-}" == --image ]]; then
  img="" target="" probe="" envf="" ep="" execs=""
  while (( $# )); do
    case "$1" in
      --image) img="$2"; shift 2 ;;
      --target) target="$2"; shift 2 ;;
      --exec) execs+="$2 "; shift 2 ;;
      --env-file) envf="$2"; shift 2 ;;
      --probe-image) probe="$2"; shift 2 ;;
      --entrypoint) ep="$2"; shift 2 ;;
      --) shift; break ;;
      *) echo "image-gate: unknown option $1" >&2; exit 2 ;;
    esac
  done
  [[ -n "$img" && -n "$target" && -n "$probe" ]] || { echo "image-gate: --image, --target and --probe-image are required" >&2; exit 2; }
  gate_image "$img" "$target" "$probe" "$envf" "$ep" "$execs" "$@"
  exit $FAILED
fi

# ── compose mode ───────────────────────────────────────────────────────────────────────
(( $# )) || { sed -n '3,30p' "$0"; exit 2; }
# shellcheck source=/dev/null
source "$HERE/env-check.sh"
cfg="$("$@" config 2>"$TMPD/config.err")" || { echo "!! image gate: the compose config does not resolve: $(sed -n 1p "$TMPD/config.err")" >&2; exit 1; }

# One line per service: name, build context, target, image, command, entrypoint (lists joined by \x1e).
rows="$(awk '
  /^[^ ]/ { flush(); top = $0; next }
  top != "services:" { next }
  /^  [^ ]/ { flush(); svc = $1; sub(/:$/, "", svc); sect = ""; next }
  /^    [^ ]/ { sect = $1; sub(/:$/, "", sect)
                if (sect == "image") img = unq(substr($0, index($0, ":") + 2))
                if (sect == "command" && $0 ~ /: .+$/) cmd = unq(substr($0, index($0, ":") + 2))
                if (sect == "entrypoint" && $0 ~ /: .+$/) ep = unq(substr($0, index($0, ":") + 2))
                next }
  sect == "build" && /^      context: / { ctx = unq(substr($0, index($0, ":") + 2)); next }
  sect == "build" && /^      target: /  { tgt = unq(substr($0, index($0, ":") + 2)); next }
  sect == "command" && /^      - /     { cmd = cmd (cmd == "" ? "" : "\036") unq(substr($0, 9)); next }
  sect == "entrypoint" && /^      - /  { ep = ep (ep == "" ? "" : "\036") unq(substr($0, 9)); next }
  function unq(v) { if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2); gsub(/\\"/, "\"", v); return v }
  function flush() { if (svc != "") printf "%s\037%s\037%s\037%s\037%s\037%s\n", svc, ctx, tgt, img, cmd, ep
                     svc = ""; ctx = ""; tgt = ""; img = ""; cmd = ""; ep = "" }
  END { flush() }' <<< "$cfg")"

bctx="" bimg="" btgt="" bcmd="" bep="" probe=""
while IFS=$'\x1f' read -r svc ctx tgt img cmd ep; do
  [[ "$svc" == backend ]] && { bctx="$ctx"; bimg="$img"; btgt="$tgt"; bcmd="$cmd"; bep="$ep"; }
  [[ "$svc" == gateway ]] && probe="$img"
done <<< "$rows"
[[ -n "$bctx" ]] || { echo ">> image gate: no backend service built in this stack, nothing to test"; exit 0; }
[[ -n "$probe" ]] || { echo "!! image gate: no gateway image in this stack to probe with" >&2; exit 1; }
docker image inspect "$probe" >/dev/null 2>&1 || { echo "!! image gate: the gateway image $probe is not built: build the stack first" >&2; exit 1; }

# Every image built from the backend's Dockerfile, and the commands its services run.
declare -A EXECS=() TARGETS=()
while IFS=$'\x1f' read -r svc ctx tgt img cmd ep; do
  [[ "$ctx" == "$bctx" && -n "$img" ]] || continue
  TARGETS[$img]="$tgt"
  first="${ep%%$'\x1e'*}"; [[ -n "$first" ]] || first="${cmd%%$'\x1e'*}"
  [[ -n "$first" ]] && EXECS[$img]+="$first "
done <<< "$rows"

# The backend's environment as Compose resolves it: never the raw files (a raw .env made the
# default fail for a reason that does not exist in a real stack: E-backend-slot, G13).
envf="$TMPD/backend.env"
( umask 077; _ec_service_env backend <<< "$cfg" | awk -F'\t' '{ print $1 "=" $2 }' > "$envf" )

for img in "${!TARGETS[@]}"; do
  if [[ "$img" == "$bimg" ]]; then
    # The backend's own entrypoint/command, when the stack sets them, is what gets started.
    IFS=$'\x1e' read -ra args <<< "$bcmd"
    epfirst=""; eprest=()
    if [[ -n "$bep" ]]; then IFS=$'\x1e' read -ra e <<< "$bep"; epfirst="${e[0]}"; eprest=("${e[@]:1}"); fi
    [[ -n "$bcmd" ]] || args=()
    gate_image "$img" "${TARGETS[$img]}" "$probe" "$envf" "$epfirst" "${EXECS[$img]:-}" "${eprest[@]}" "${args[@]}"
  else
    # Another image from the backend's Dockerfile (a service on another target): its services'
    # commands and the seed rule are checked; liveness is the backend image's.
    LIVENESS=0
    gate_image "$img" "${TARGETS[$img]}" "$probe" "$envf" "" "${EXECS[$img]:-}"
    LIVENESS=1
  fi
done
exit $FAILED
