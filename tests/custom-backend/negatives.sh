#!/usr/bin/env bash
#
# The negative controls of the custom-backend path: the control backend broken one clause at a
# time, through tests/custom-backend/ci.sh, as CI would run it. Every break must make the path fail,
# at the step that is expected to catch it.
#
#   tests/custom-backend/negatives.sh [workdir]     (slow: one birth and run per break)
#
# Exit 0 every break was caught where expected, 1 otherwise. Oliva's own test: a project path.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="${1:-$(mktemp -d)}"; mkdir -p "$WORK"
FAILS=0

# breaks: <name>|<where it must be caught>|<what must be in the output>|<mutation, run in backend/>
BREAKS=(
  'health-route|conformance|K1 *GET http://backend:80/health → 404|sed -i "s#path == \"/health\"#path == \"/healthz\"#" server.py'
  'migrate-not-idempotent|conformance|FAIL +K3|sed -i "s/CREATE TABLE IF NOT EXISTS notes/CREATE TABLE notes/" oliva-migrate'
  'seed-adds|conformance|FAIL +K6.*different data|sed -i "/TRUNCATE notes/d" oliva-seed'
  'seed-in-prod|conformance|FAIL +K6.*EXISTS in the production image|sed -i "s#^COPY server.py ./#COPY server.py ./\nCOPY --chmod=755 oliva-seed /usr/local/bin/oliva-seed#" Dockerfile'
  'sigterm-ignored|conformance|FAIL +K7|sed -i "s#signal.signal(signal.SIGTERM, lambda \*a: threading.Thread(target=server.shutdown).start())#signal.signal(signal.SIGTERM, signal.SIG_IGN)#" server.py'
  'drain-drops|conformance|FAIL +D2|sed -i "s#signal.signal(signal.SIGTERM, lambda \*a: threading.Thread(target=server.shutdown).start())#signal.signal(signal.SIGTERM, lambda *a: os._exit(0))#" server.py'
  'probe-naive|conformance|FAIL +D1.*PUBLIC peer|sed -i "s#print(xff.split(\",\")\[0\].strip() if ipaddress.ip_address(peer).is_private else peer)#print(xff)#" probe.py'
  'no-healthcheck|verify|declares no HEALTHCHECK|sed -i "/^HEALTHCHECK/d" Dockerfile'
  'tests-fail|verify|FAIL  tests|sed -i "s/self.assertEqual((r.code, r.body()), (404/self.assertEqual((r.code, r.body()), (418/" test_server.py'
)
for b in "${BREAKS[@]}"; do
  IFS='|' read -r name where pat mutation <<< "$b"
  printf '%s\n' "$mutation" > "$WORK/$name.mutate"
  OLIVA_CONTROL_MUTATE="$WORK/$name.mutate" timeout 1500 "$HERE/ci.sh" "$WORK/$name" > "$WORK/$name.log" 2>&1; rc=$?
  reached="$(grep -E '^== custom-backend: \./oliva (conformance|verify)' "$WORK/$name.log" | sed -n '$s/.*\.\/oliva \([a-z]*\).*/\1/p')"
  # the mutation must have changed something (a sed that matches nothing would test nothing)
  changed="$(cd "$WORK/$name" 2>/dev/null && git show --stat HEAD -- backend | grep -c '|')"
  if (( rc != 0 )) && [[ "$reached" == "$where" ]] && grep -qE -- "$pat" "$WORK/$name.log"; then
    echo "   PASS  $name: caught by $where"
  else
    echo "   FAIL  $name: rc $rc, last step reached '$reached' (expected $where), pattern '$pat' $(grep -qE -- "$pat" "$WORK/$name.log" && echo found || echo 'NOT found')"
    FAILS=$((FAILS + 1))
  fi
  [[ "$changed" -gt 0 ]] || echo "         (the mutation of $name may have changed nothing: check $WORK/$name.mutate)"
done

echo "── the trap of PF3: the fixture does not reach the app"
mkdir -p "$WORK/empty-fixture"
OLIVA_CONTROL_FIXTURE="$WORK/empty-fixture" timeout 600 "$HERE/ci.sh" "$WORK/no-fixture" > "$WORK/no-fixture.log" 2>&1; rc=$?
if (( rc != 0 )) && grep -q "the control backend did not reach the app" "$WORK/no-fixture.log" && ! grep -q "^== custom-backend: ./oliva" "$WORK/no-fixture.log"; then
  echo "   PASS  no-fixture: stopped before conformance and verify, saying why"
else echo "   FAIL  no-fixture: rc $rc"; FAILS=$((FAILS + 1)); fi

echo
if (( FAILS == 0 )); then echo "custom-backend negatives: every break was caught where expected"; rm -rf "$WORK"; exit 0; fi
echo "custom-backend negatives: $FAILS not caught as expected. Logs in $WORK"; exit 1
