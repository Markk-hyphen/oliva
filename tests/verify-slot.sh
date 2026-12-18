#!/usr/bin/env bash
#
# Slot-aware verify, doctor and conformance verdict (docs/roadmap/epics/E-backend-slot.md, phase C,
# step 6), by the real path: full `scripts/oliva/verify.sh` runs on a default app and a custom app
# born in clones of this checkout cut like `release`, then one deliberate break at a time.
#
#   tests/verify-slot.sh [workdir]      (slow: builds and starts two stacks; ~15 min cold)
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
ALL_STEPS="env app queue backend mounts up php-version health worker-mode dev-cache gateway mercure migrations schema tests prod-build gate prod-worker ci-build conformance"

# Not named `cut`: it would shadow coreutils cut in any library sourced here.
cutapp() {
  local dir="$WORK/$1"
  git clone -q "$SRC" "$dir" || return 1
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm "working tree" --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) \
    && git commit -qm "cut like release" ) >/dev/null || return 1
  echo "$dir"
}
# vrun <dir> <port> <log> [steps to RUN, all others skipped; none = every step]
vrun() {
  local dir="$1" port="$2" log="$3"; shift 3
  local skip="" s
  if (( $# )); then for s in $ALL_STEPS; do [[ " $* " == *" $s "* ]] || skip+="$s "; done; fi
  ( cd "$dir" && GATEWAY_PORT="$port" OLIVA_VERIFY_SKIP="$skip ${EXTRA_SKIP:-}" timeout 1500 scripts/oliva/verify.sh ) > "$log" 2>&1
}
res() { sed -n '/── verify:/,$p' "$1" | awk -v s="$2" '!f && $2 == s { print $1; f = 1 }'; }   # res <log> <step> → PASS|FAIL|SKIP|WARN
line() { sed -n '/── verify:/,$p' "$1" | grep -E "^   [A-Z]+  $2( |$)"; }

# A custom backend for the tests: Python, the contract's executables; oliva-test by variant.
fill_custom() {   # fill_custom <dir> <none|pass|fail|inner127>
  local d="$1/backend" t=""
  cp "$SRC/tests/image-gate/server.py" "$d/server.py"
  case "$2" in
    pass)     t='RUN printf "#!/bin/sh\necho 3 tests passed\n" > /usr/local/bin/oliva-test && chmod +x /usr/local/bin/oliva-test' ;;
    fail)     t='RUN printf "#!/bin/sh\necho 1 test FAILED >&2\nexit 1\n" > /usr/local/bin/oliva-test && chmod +x /usr/local/bin/oliva-test' ;;
    inner127) t='RUN printf "#!/bin/sh\nno-such-test-runner\n" > /usr/local/bin/oliva-test && chmod +x /usr/local/bin/oliva-test' ;;
  esac
  cat > "$d/Dockerfile" <<EOF
FROM python:3.12-alpine AS app
COPY server.py /srv/server.py
RUN printf '#!/bin/sh\necho "migrate: schema current"\n' > /usr/local/bin/oliva-migrate && chmod +x /usr/local/bin/oliva-migrate
HEALTHCHECK --interval=5s CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost/health').status == 200 else 1)"
CMD ["python", "/srv/server.py"]
FROM app AS prod
FROM app AS staging
RUN printf '#!/bin/sh\necho "nothing to seed"\n' > /usr/local/bin/oliva-seed && chmod +x /usr/local/bin/oliva-seed
FROM staging AS dev
$t
EOF
}

# ════════════════════════════════════════════════════════════════════════════════════════
echo "── V1 a default app: full verify (realtime on, so mercure runs)"
d="$(cutapp vs-default)"; ( cd "$d" && ./oliva init "Default App" >/dev/null 2>&1 && printf 'COMPOSE_PROFILES=realtime,realtime-relay\nGATEWAY_PORT=18101\nDB_PORT=25481\n' >> .env )
vrun "$d" 18101 "$WORK/v1.log"; rc=$?
check "rc 0 (rc $rc)" '(( rc == 0 ))'
for s in env app queue backend mounts up php-version health worker-mode dev-cache gateway mercure migrations schema tests prod-build gate prod-worker; do
  check "default: $s PASS" '[[ "$(res "$WORK/v1.log" "$s")" == PASS ]]'
done
check "default: ci-build SKIP for its usual reason (no extensions), not for a custom backend" 'line "$WORK/v1.log" ci-build | grep -q "php-extensions.txt"'
check "default: no step named phpunit any more, no conformance step, no custom summary" '[[ -z "$(res "$WORK/v1.log" phpunit)" && -z "$(res "$WORK/v1.log" conformance)" ]] && ! grep -q "backend=custom" "$WORK/v1.log"'
check "default: health answered from the gateway, the backend's JSON" 'grep -q "{\"status\":\"ok\"}" "$WORK/v1.log"'
check "default: tests ran the default's oliva-test (PHPUnit)" 'grep -qE "PHPUnit|OK \(" "$WORK/v1.log"'

echo "── V2 default 💥 tests"
mkdir -p "$d/backend/tests"
cat > "$d/backend/tests/OlivaFailTest.php" <<'EOF'
<?php
use PHPUnit\Framework\TestCase;
final class OlivaFailTest extends TestCase { public function testFails(): void { $this->assertSame(1, 2); } }
EOF
vrun "$d" 18101 "$WORK/v2a.log" tests
check "a failing test: tests FAIL" '[[ "$(res "$WORK/v2a.log" tests)" == FAIL ]]'
printf '<?php\nuse PHPUnit\\Framework\\TestCase;\nfinal class OlivaFailTest extends TestCase { public function testErrors(): void { throw new \\RuntimeException("boom"); } }\n' > "$d/backend/tests/OlivaFailTest.php"
vrun "$d" 18101 "$WORK/v2b.log" tests
check "a test that errors (PHPUnit exit 2): FAIL, not WARN" '[[ "$(res "$WORK/v2b.log" tests)" == FAIL ]]'
rm -f "$d/backend/tests/OlivaFailTest.php"
EXTRA_SKIP=phpunit vrun "$d" 18101 "$WORK/v2c.log" tests
check "OLIVA_VERIFY_SKIP=phpunit (the old name) still skips tests" '[[ "$(res "$WORK/v2c.log" tests)" == SKIP ]]'

echo "── V3 default 💥 health and mercure, from the gateway"
( cd "$d" && docker compose stop backend >/dev/null 2>&1 )
vrun "$d" 18101 "$WORK/v3a.log" health
# (from the gateway container straight to the backend, not through its proxy: no 502, no answer)
check "backend stopped: health FAIL, saying nothing answered" '[[ "$(res "$WORK/v3a.log" health)" == FAIL ]] && grep -q "GET /health on the backend (from the gateway) = no answer" "$WORK/v3a.log"'
( cd "$d" && docker compose start backend >/dev/null 2>&1 && docker compose up -d --wait >/dev/null 2>&1 )
cp "$d/.env.backend" "$WORK/envbackend.orig"
sed -i 's#^MERCURE_URL=.*#MERCURE_URL=http://realtime:9/.well-known/mercure#' "$d/.env.backend"
vrun "$d" 18101 "$WORK/v3b.log" mercure
check "MERCURE_URL wrong: mercure FAIL naming the URL" '[[ "$(res "$WORK/v3b.log" mercure)" == FAIL ]] && grep -q "realtime:9" "$WORK/v3b.log"'
cp "$WORK/envbackend.orig" "$d/.env.backend"
( cd "$d" && docker compose stop realtime >/dev/null 2>&1 )
vrun "$d" 18101 "$WORK/v3c.log" mercure
check "the hub stopped: mercure not PASS" '[[ "$(res "$WORK/v3c.log" mercure)" != PASS ]]'
vrun "$d" 18101 "$WORK/v3d.log" mercure; true
( cd "$d" && docker compose up -d --wait >/dev/null 2>&1 )
vrun "$d" 18101 "$WORK/v3e.log" mercure
check "the hub back: mercure PASS (the negative cases were not flaky)" '[[ "$(res "$WORK/v3e.log" mercure)" == PASS ]]'

echo "── V11 the verdict writer: ./oliva conformance on the default, then the image IDs"
( cd "$d" && timeout 900 ./oliva conformance ) > "$WORK/v11.log" 2>&1; crc=$?
check "conformance CONFORMANT (rc $crc)" '(( crc == 0 )) && grep -q "CONFORMANT" "$WORK/v11.log"'
check ".oliva/conformance-state written: verdict, image ID, one line per assertion" 'grep -qx "verdict=CONFORMANT" "$d/.oliva/conformance-state" && grep -q "^image_id=sha256:" "$d/.oliva/conformance-state" && grep -qx "K3=PASS" "$d/.oliva/conformance-state" && grep -qx "D1=PASS" "$d/.oliva/conformance-state" && grep -qx "D2=PASS" "$d/.oliva/conformance-state"'
# Identity, not ID (1.13.1): with the containerd image store a cached rebuild changes the ID (tests/image-identity.sh).
cid="$(sed -n 's/^image_identity=//p' "$d/.oliva/conformance-state")"
vid="$( source "$d/scripts/lib/backend-slot.sh" && oliva_image_identity "$(basename "$d")-backend:prod")"
check "MEASURE: the image conformance built is the image verify built (same identity: $([[ "$cid" == "$vid" ]] && echo yes || echo NO))" '[[ -n "$cid" && "$cid" == "$vid" ]]'
( cd "$d" && docker compose down -v >/dev/null 2>&1 )

# ════════════════════════════════════════════════════════════════════════════════════════
echo "── V5 a custom app: full verify (no oliva-test, no conformance run yet)"
c="$(cutapp vs-custom)"; ( cd "$c" && ./oliva init "Custom App" --backend=custom >/dev/null 2>&1 && printf 'GATEWAY_PORT=18102\nDB_PORT=25482\n' >> .env )
fill_custom "$c" none
vrun "$c" 18102 "$WORK/v5.log"; rc=$?
check "rc 0: WARNs fail nothing (rc $rc)" '(( rc == 0 ))'
for s in env app queue backend mounts up health gateway migrations prod-build gate; do
  check "custom: $s PASS" '[[ "$(res "$WORK/v5.log" "$s")" == PASS ]]'
done
for s in php-version worker-mode dev-cache schema prod-worker ci-build; do
  check "custom: $s SKIP (backend=custom: outside Oliva's net)" 'line "$WORK/v5.log" "$s" | grep -q "SKIP  $s (backend=custom: outside Oliva.s net)"'
done
check "custom: mercure SKIP (realtime off)" 'line "$WORK/v5.log" mercure | grep -q "realtime profile off"'
check "custom: tests WARN, no tests declared" '[[ "$(res "$WORK/v5.log" tests)" == WARN ]] && grep -q "no tests declared" "$WORK/v5.log"'
check "custom: conformance WARN, declared not tested" '[[ "$(res "$WORK/v5.log" conformance)" == WARN ]] && grep -q "declared, not tested" "$WORK/v5.log"'
check "custom: the closing line names the 6 checks that are its own" 'grep -q "backend=custom: 6 checks are your backend.s own, outside Oliva.s net: php-version worker-mode dev-cache schema prod-worker ci-build" "$WORK/v5.log"'
check "custom: migrations says it is the backend's to check" 'grep -q "last migrate run exited 0" "$WORK/v5.log"'
check "custom: health is the custom backend's own answer" 'grep -q "{\"status\":\"ok\"}" "$WORK/v5.log"'

echo "── V6 custom oliva-test: passes / 💥 fails / 💥 exists but exits 127 inside"
for v in pass fail inner127; do
  fill_custom "$c" "$v"; ( cd "$c" && docker compose up -d --build --wait backend >/dev/null 2>&1 )
  vrun "$c" 18102 "$WORK/v6-$v.log" tests
done
check "oliva-test passes: tests PASS" '[[ "$(res "$WORK/v6-pass.log" tests)" == PASS ]]'
check "💥 oliva-test fails: tests FAIL" '[[ "$(res "$WORK/v6-fail.log" tests)" == FAIL ]]'
check "💥 oliva-test exists, exits 127 inside: FAIL, not 'no tests declared'" '[[ "$(res "$WORK/v6-inner127.log" tests)" == FAIL ]] && ! grep -q "no tests declared" "$WORK/v6-inner127.log"'
fill_custom "$c" none

echo "── V7 custom realtime: mercure from the gateway, then 💥 the hub stopped"
sed -i 's/^Publishes realtime: .*/Publishes realtime: yes/' "$c/backend/CONTRACT.md"
echo "COMPOSE_PROFILES=realtime" >> "$c/.env"
( cd "$c" && docker compose up -d --build --wait >/dev/null 2>&1 )
vrun "$c" 18102 "$WORK/v7a.log" mercure
check "custom with the hub: mercure PASS (published from the gateway, not the backend)" '[[ "$(res "$WORK/v7a.log" mercure)" == PASS ]]'
( cd "$c" && docker compose stop realtime >/dev/null 2>&1 )
vrun "$c" 18102 "$WORK/v7b.log" mercure
check "💥 the hub stopped: mercure not PASS" '[[ "$(res "$WORK/v7b.log" mercure)" != PASS ]]'
sed -i '/^COMPOSE_PROFILES=realtime$/d' "$c/.env"; sed -i 's/^Publishes realtime: .*/Publishes realtime: pending/' "$c/backend/CONTRACT.md"
( cd "$c" && docker compose --profile '*' down >/dev/null 2>&1 && docker compose up -d --wait >/dev/null 2>&1 )

echo "── V9 custom 💥 health: the backend serves no /health"
echo "HEALTH=missing" >> "$c/.env.backend"; ( cd "$c" && docker compose up -d --wait backend >/dev/null 2>&1 )
vrun "$c" 18102 "$WORK/v9.log" health
check "health FAIL, the 404 named" '[[ "$(res "$WORK/v9.log" health)" == FAIL ]] && grep -q "= 404" "$WORK/v9.log"'
sed -i '/^HEALTH=missing$/d' "$c/.env.backend"; ( cd "$c" && docker compose up -d --wait backend >/dev/null 2>&1 )

echo "── V8 custom: the verdict, every state (synthetic state files on the real prod image)"
pimg="$(basename "$c")-backend:prod"; pid="$(docker image inspect -f '{{.Id}}' "$pimg")"
st="$c/.oliva/conformance-state"; mkdir -p "$c/.oliva"
vstate() { printf 'verdict=%s\ndate=2026-11-27T00:00:00Z\nimage=%s\nimage_id=%s\nstaging=\nstaging_id=\nK1=PASS\nK3=%s\n' "$1" "$pimg" "$2" "$3" > "$st"; }
vstate CONFORMANT "$pid" PASS;          vrun "$c" 18102 "$WORK/v8a.log" conformance
check "CONFORMANT for this image: PASS" '[[ "$(res "$WORK/v8a.log" conformance)" == PASS ]]'
vstate NOT_CONFORMANT "$pid" FAIL;      vrun "$c" 18102 "$WORK/v8b.log" conformance
check "💥 NOT CONFORMANT for this image: FAIL, naming K3" '[[ "$(res "$WORK/v8b.log" conformance)" == FAIL ]] && grep -q "K3 failed" "$WORK/v8b.log"'
vstate CONFORMANT "sha256:0000" PASS;   vrun "$c" 18102 "$WORK/v8c.log" conformance
check "💥 CONFORMANT, but for another image: WARN, not PASS" '[[ "$(res "$WORK/v8c.log" conformance)" == WARN ]] && grep -q "not tested for THIS image" "$WORK/v8c.log"'
vstate INCOMPLETE "$pid" PASS;          vrun "$c" 18102 "$WORK/v8d.log" conformance
check "INCOMPLETE for this image: WARN" '[[ "$(res "$WORK/v8d.log" conformance)" == WARN ]]'
echo "garbage" > "$st";                 vrun "$c" 18102 "$WORK/v8e.log" conformance
check "💥 an unreadable state: WARN, never PASS" '[[ "$(res "$WORK/v8e.log" conformance)" == WARN ]]'
rm -f "$st"

echo "── V10 doctor on the custom app"
( cd "$c" && ./oliva doctor ) > "$WORK/v10.log" 2>&1
check "app: backend=custom, pending clauses, the verdict line" 'grep -q "backend=custom: your own backend" "$WORK/v10.log" && grep -q "mandatory clauses still pending" "$WORK/v10.log" && grep -q "conformance: declared, not tested" "$WORK/v10.log"'
# 1.14.1 added the live-demo orphan step (X45), which skips for a custom backend too: five.
check "Doctrine migrations, image vs source, Symfony cache, root files, live demo: SKIP (5)" '[[ "$(grep -c "SKIP (backend=custom: outside Oliva.s net)" "$WORK/v10.log")" == 5 ]] && grep -A1 "── live demo" "$WORK/v10.log" | grep -q "SKIP (backend=custom"'
check "the backend's UID read from /proc, with the custom note (no HOST_UID advice)" 'grep -q "backend runs as UID [0-9]* (backend=custom" "$WORK/v10.log" && ! grep -q "HOST_UID" "$WORK/v10.log"'
( cd "$c" && docker compose --profile '*' down -v >/dev/null 2>&1 )

echo "── V12 doctor on a default app: the UID line, now from /proc"
d2="$(cutapp vs-default2)"; ( cd "$d2" && ./oliva init "Default Two" >/dev/null 2>&1 && printf 'GATEWAY_PORT=18103\nDB_PORT=25483\n' >> .env && docker compose up -d --build --wait >/dev/null 2>&1 && ./oliva doctor ) > "$WORK/v12.log" 2>&1
check "default doctor: backend runs as your UID (from /proc), migrations from Doctrine, no custom line" 'grep -q "backend corre como tu UID ($(id -u))" "$WORK/v12.log" && grep -q "Current" "$WORK/v12.log" && ! grep -q "backend=custom" "$WORK/v12.log"'
( cd "$d2" && docker compose down -v >/dev/null 2>&1 )

docker images --format '{{.Repository}}:{{.Tag}}' | grep -E '^(vs-default|vs-custom|vs-default2)(-conformance)?-' | xargs -r docker rmi -f >/dev/null 2>&1
echo
if (( FAILS == 0 )); then echo "verify-slot: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "verify-slot: $FAILS assertion(s) failed. Apps and logs kept in $WORK"; exit 1
