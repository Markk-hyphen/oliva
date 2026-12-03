#!/usr/bin/env bash
#
# The image gate (scripts/lib/image-gate.sh; docs/roadmap/epics/E-backend-slot.md, phase C, QC5):
# positive controls and one negative control per failure it must catch, plus the default backend
# through the compose mode, the way verify and the deploys call it.
#
#   tests/image-gate.sh            (from the repository root; builds throwaway images gate-test-*)
#
# Exit 0 every case behaved as expected, 1 otherwise. Oliva's own test: a project path.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
GATE=scripts/lib/image-gate.sh
FIX=tests/image-gate
PROBE=busybox:1.36
FAILS=0
LOG="$(mktemp)"
export OLIVA_GATE_START_BOUND="${OLIVA_GATE_START_BOUND:-12}"   # keeps the negative cases short

b() { docker build -q --target "$1" -t "gate-test-$2" "${@:3}" "$FIX" >/dev/null || { echo "build of $2 failed"; exit 1; }; }
echo ">> building the control images"
b prod good-prod; b staging good-staging
b prod no-health --build-arg HEALTH=missing; b prod db-health --build-arg HEALTH=db
b prod html-health --build-arg HEALTH=html; b prod ignore-term --build-arg TERM_MODE=ignore
b prod no-migrate --build-arg MIGRATE=absent; b prod migrate-noexec --build-arg MIGRATE=noexec
b prod seed-in-prod --build-arg SEED_IN_PROD=yes; b staging staging-no-seed --build-arg SEED_IN_STAGING=no
b prod probe-in-prod --build-arg PROBE_IN_PROD=yes; b prod slow-in-prod --build-arg SLOW=yes
printf 'FROM busybox:1.36-musl AS b\nFROM scratch\nCOPY --from=b /bin/busybox /usr/local/bin/oliva-migrate\nENV PATH=/usr/local/bin\n' \
  | docker build -q -t gate-test-nosh - >/dev/null
# The good image, without a HEALTHCHECK / with one that calls a tool the image does not have
printf 'FROM gate-test-good-prod\nHEALTHCHECK NONE\n' | docker build -q -t gate-test-no-healthcheck - >/dev/null
printf 'FROM gate-test-good-prod\nHEALTHCHECK CMD curl -fsS http://localhost/health || exit 1\n' | docker build -q -t gate-test-hc-curl - >/dev/null

# case <id> <expect pass|fail> <grep that must match the output> <gate args…>
case_() {
  local id="$1" want="$2" pat="$3" rc s=$SECONDS; shift 3
  "$GATE" "$@" > "$LOG" 2>&1; rc=$?
  local got=pass; (( rc == 0 )) || got=fail
  if [[ "$got" == "$want" ]] && grep -qE -- "$pat" "$LOG"; then
    echo "   PASS  $id  ($want, $((SECONDS - s)) s)"
  else
    echo "   FAIL  $id  expected $want matching '$pat', got $got (rc $rc):"; sed 's/^/            /' "$LOG"; FAILS=$((FAILS + 1))
  fi
}
img() { echo --image "gate-test-$1" --target "$2" --probe-image "$PROBE" --exec oliva-migrate "${@:3}"; }

echo ">> direct mode"
# shellcheck disable=SC2046
{
case_ G1  pass "HEALTHCHECK passes inside it"         $(img good-prod prod)
case_ G2  pass 'oliva-seed present'                  $(img good-staging staging)
case_ G3  fail 'answered 404'                        $(img no-health prod)
# G4: a /health that needs the database either answers 5xx or hangs resolving it: both name the database
case_ G4  fail 'answered 5[0-9][0-9]: it must not depend|wait for the database' $(img db-health prod)
case_ G5  fail "answered 200 but 'text/html"         $(img html-health prod)
case_ G6  fail 'SIGTERM ignored'                     $(img ignore-term prod)
case_ G7  fail 'oliva-migrate is missing'            $(img no-migrate prod)
case_ G8  fail 'oliva-migrate is in the image but not executable' $(img migrate-noexec prod)
case_ G9  fail 'oliva-seed is in the PRODUCTION'     $(img seed-in-prod prod)
case_ G10 fail 'oliva-seed missing or not executable' $(img staging-no-seed staging)
case_ G11 fail 'oliva-consume is missing'            $(img good-prod prod --exec oliva-consume)
case_ G16 fail 'oliva-probe is in the PRODUCTION'    $(img probe-in-prod prod)
case_ G17 fail 'answers GET /_oliva/slow'            $(img slow-in-prod prod)
case_ G21 fail 'declares no HEALTHCHECK'             $(img no-healthcheck prod)
case_ G22 fail "HEALTHCHECK .* fails inside it"      $(img hc-curl prod)
}
# G12: no shell in the image: the command check still works (liveness then fails: no server)
"$GATE" --image gate-test-nosh --target prod --probe-image "$PROBE" --exec oliva-migrate > "$LOG" 2>&1
if grep -q 'ok    exec  oliva-migrate present' "$LOG" && grep -q 'ok    seed' "$LOG"; then echo "   PASS  G12  (exec check without a shell)"
else echo "   FAIL  G12"; sed 's/^/            /' "$LOG"; FAILS=$((FAILS + 1)); fi
# G18: a stack command that does not serve /health fails even if the image's CMD would pass
case_ G18 fail 'never answered|exited while starting' --image gate-test-good-prod --target prod --probe-image "$PROBE" --exec oliva-migrate -- sleep 300
# G19: interrupted in the middle (Ctrl-C = SIGINT to the foreground process; a cancelled CI job =
# SIGTERM) leaves nothing behind. Not `cmd & kill -INT`: a background job of a non-interactive
# shell starts with SIGINT ignored, so it never arrives (measured: the gate simply finished).
for sig in INT TERM; do
  timeout -s "$sig" 4 "$GATE" $(img ignore-term prod) > "$LOG" 2>&1; irc=$?
  left="$(docker ps -aq --filter 'name=oliva-gate-' | wc -l) containers, $(docker network ls -q --filter 'name=oliva-gate-' | wc -l) networks"
  if (( irc == 130 || irc == 124 )) && grep -q 'image gate interrupted' "$LOG" && [[ "$left" == "0 containers, 0 networks" ]]; then
    echo "   PASS  G19  SIG$sig mid-gate: stopped (rc $irc), $left left"
  else echo "   FAIL  G19  SIG$sig: rc $irc, $left left"; sed 's/^/            /' "$LOG"; FAILS=$((FAILS + 1)); fi
done

echo ">> compose mode, the default backend (needs .env from ./oliva env init)"
PROD=(docker compose -f compose.base.yml -f compose.prod.yml -f compose.app.yml)
if "${PROD[@]}" build -q backend gateway >/dev/null 2>&1; then
  OLIVA_GATE_START_BOUND=30 "$GATE" "${PROD[@]}" > "$LOG" 2>&1; rc=$?
  if (( rc == 0 )) && grep -q 'ok    signals' "$LOG" && grep -q 'HEALTHCHECK passes inside it' "$LOG"; then echo "   PASS  G13  default prod through compose ($(sed -n 's/^   image gate: //p' "$LOG"))"
  else echo "   FAIL  G13 (rc $rc)"; sed 's/^/            /' "$LOG"; FAILS=$((FAILS + 1)); fi
  # G13b: every profile, so every backend-image command is checked
  OLIVA_GATE_START_BOUND=30 "$GATE" "${PROD[@]}" --profile '*' > "$LOG.b" 2>&1; rc=$?
  if (( rc == 0 )) && grep -q 'oliva-consume present' "$LOG.b" && grep -q 'oliva-relay present' "$LOG.b" && grep -q 'supercronic present' "$LOG.b"; then
    echo "   PASS  G13b default prod, every profile: oliva-migrate, oliva-consume, oliva-relay, supercronic ($(sed -n 's/^   image gate: //p' "$LOG.b"))"
  else echo "   FAIL  G13b (rc $rc)"; sed 's/^/            /' "$LOG.b"; FAILS=$((FAILS + 1)); fi
  rm -f "$LOG.b"
  img13="$(sed -n 's/^>> image gate: \([^ ]*\) .*/\1/p' "$LOG" | sed -n 1p)"
  # G15: the same image with no environment: the production image refuses empty secrets
  case_ G15 fail 'exited while starting' --image "$img13" --target prod --probe-image "$PROBE" --exec oliva-migrate
  # G20: an overlay giving the backend a command that does not serve /health
  printf 'services:\n  backend:\n    command: ["sleep", "300"]\n' > "$LOG.yml"
  "$GATE" "${PROD[@]}" -f "$LOG.yml" > "$LOG" 2>&1; rc=$?
  if (( rc != 0 )) && grep -qE 'never answered|exited while starting' "$LOG"; then echo "   PASS  G20  resolved backend command used, not the image's"
  else echo "   FAIL  G20 (rc $rc)"; sed 's/^/            /' "$LOG"; FAILS=$((FAILS + 1)); fi
  rm -f "$LOG.yml"
else
  echo "   FAIL  G13  the default prod images do not build"; FAILS=$((FAILS + 1))
fi

docker rmi -f $(docker images -q 'gate-test-*' | sort -u) >/dev/null 2>&1
rm -f "$LOG"
echo
(( FAILS == 0 )) && { echo "image-gate: every case behaved as expected"; exit 0; }
echo "image-gate: $FAILS case(s) did not"; exit 1
