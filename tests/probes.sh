#!/usr/bin/env bash
#
# The probes of the two declared clauses (docs/roadmap/epics/E-backend-slot.md, phase C, step 7):
# D1 trusted proxies (`oliva-probe client-ip`) and D2 draining (`/_oliva/slow` + SIGTERM), through
# ./oliva conformance, on the default backend and on Python backends, each break alone.
#
#   tests/probes.sh [workdir]      (slow: one conformance run per case, ~1.5 min each)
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
cd "$SRC" || exit 1
STATE_BACKUP=""; [[ -f .oliva/conformance-state ]] && { STATE_BACKUP="$WORK/state.bak"; cp .oliva/conformance-state "$STATE_BACKUP"; }
cf() { local log="$1"; shift; timeout 900 ./oliva conformance "$@" > "$log" 2>&1; }
dline() { grep -E "^   [A-Z]+ +$2 " "$1" | sed -n 1p; }      # dline <log> <id>

echo "── P1 the default backend, end to end (no argument: built like the deploys)"
cf "$WORK/p1.log"; rc=$?
check "CONFORMANT (rc $rc)" '(( rc == 0 ))'
check "D1 PASS: gateway trusted, public forgery dropped" 'dline "$WORK/p1.log" D1 | grep -q "^   PASS"'
check "D2 PASS: the 5 s request completed across SIGTERM" 'dline "$WORK/p1.log" D2 | grep -q "^   PASS"'
check "no D1x/D2x warning on the default" '! grep -qE " D[12]x " "$WORK/p1.log"'
PROD="$(docker compose $(./oliva compose-files prod) config --images 2>/dev/null | grep -E -- '-backend:prod$' | sed -n 1p)"
STG="oliva-conformance-backend:staging"
check "the verdict state carries D1=PASS and D2=PASS" 'grep -qx "D1=PASS" .oliva/conformance-state && grep -qx "D2=PASS" .oliva/conformance-state'

echo "── P2/P3 💥 the default, with its trusted proxies misconfigured (the staging image's ENV)"
printf 'FROM %s\nENV SYMFONY_TRUSTED_PROXIES=0.0.0.0/0\n' "$STG" | docker build -q -t probes-test-trustall - >/dev/null
printf 'FROM %s\nENV SYMFONY_TRUSTED_PROXIES=127.0.0.1/32\n' "$STG" | docker build -q -t probes-test-trustnone - >/dev/null
cf "$WORK/p2.log" "$PROD" --staging probes-test-trustall
check "trust everything: D1 FAIL, the public forgery accepted; NOT CONFORMANT" 'dline "$WORK/p2.log" D1 | grep -q "^   FAIL.*PUBLIC peer" && grep -q "NOT CONFORMANT" "$WORK/p2.log"'
cf "$WORK/p3.log" "$PROD" --staging probes-test-trustnone
check "trust nothing private: D1 FAIL, the gateway not trusted" 'dline "$WORK/p3.log" D1 | grep -q "^   FAIL.*gateway is not trusted"'

echo "── P4 💥 public/index.php setting trusted proxies itself (a clone of this checkout)"
cl="$WORK/clone"; git clone -q "$SRC" "$cl"; ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$cl" && git apply --whitespace=nowarn )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | xargs -0 -r cp --parents -t "$cl"
cp .env "$cl/.env" && printf '\n// %s\nSymfony\\Component\\HttpFoundation\\Request::setTrustedProxies([\x270.0.0.0/0\x27], -1);\n' "test" >> "$cl/backend/public/index.php"
( cd "$cl" && timeout 900 ./oliva conformance "$PROD" --staging "$STG" ) > "$WORK/p4.log" 2>&1
check "WARN D1x: D1 does not see code in public/index.php" 'dline "$WORK/p4.log" D1x | grep -q "^   WARN.*public/index.php sets trusted proxies itself"'

echo "── Python backends (a replacement offering the probes, or not)"
py="$WORK/py"; mkdir -p "$py"; cp tests/image-gate/server.py "$py/"
cat > "$py/probe.py" <<'EOF'
import ipaddress, sys
mode = sys.argv[4] if len(sys.argv) > 4 else "trusting-private"
peer, xff = sys.argv[2], sys.argv[3]
print(xff if mode == "naive" or ipaddress.ip_address(peer).is_private else peer)
EOF
cat > "$py/Dockerfile" <<'EOF'
FROM python:3.12-alpine AS app
ARG TERM_MODE=handle
COPY server.py /srv/server.py
COPY probe.py /srv/probe.py
RUN printf '#!/bin/sh\necho migrate\n' > /usr/local/bin/oliva-migrate && chmod +x /usr/local/bin/oliva-migrate
ENV SLOW=yes TERM_MODE=$TERM_MODE
HEALTHCHECK CMD python -c "import urllib.request,sys; sys.exit(0 if urllib.request.urlopen('http://localhost/health').status == 200 else 1)"
CMD ["python", "/srv/server.py"]
FROM app AS prod
ENV SLOW=no
FROM app AS staging
ARG PROBE=good CMDX=same
RUN printf '#!/bin/sh\necho seeded\n' > /usr/local/bin/oliva-seed && chmod +x /usr/local/bin/oliva-seed; \
    if [ "$PROBE" = good ]; then printf '#!/bin/sh\nexec python /srv/probe.py "$@"\n' > /usr/local/bin/oliva-probe; fi; \
    if [ "$PROBE" = naive ]; then printf '#!/bin/sh\nexec python /srv/probe.py "$@" naive\n' > /usr/local/bin/oliva-probe; fi; \
    if [ "$PROBE" != none ]; then chmod +x /usr/local/bin/oliva-probe; fi; \
    if [ "$PROBE" = none ]; then rm -f /srv/server.py.slow; fi
EOF
pb() { docker build -q --target "$1" -t "probes-test-py-$2" "${@:3}" "$py" >/dev/null || { echo "build $2 failed"; exit 1; }; }
pb prod prod; pb staging good; pb staging naive --build-arg PROBE=naive; pb staging drop --build-arg TERM_MODE=drop
pb staging none --build-arg PROBE=none
printf 'FROM probes-test-py-none\nENV SLOW=no\n' | docker build -q -t probes-test-py-noslow - >/dev/null
printf 'FROM probes-test-py-good\nCMD ["python", "-u", "/srv/server.py"]\n' | docker build -q -t probes-test-py-othercmd - >/dev/null

cf "$WORK/p5.log" probes-test-py-prod --staging probes-test-py-good
check "P5 a replacement with correct probes: D1 PASS, D2 PASS (Python, not PHP)" 'dline "$WORK/p5.log" D1 | grep -q "^   PASS" && dline "$WORK/p5.log" D2 | grep -q "^   PASS"'
cf "$WORK/p6.log" probes-test-py-prod --staging probes-test-py-drop
check "P6 💥 a server that exits at once on SIGTERM: D2 FAIL, the request cut" 'dline "$WORK/p6.log" D2 | grep -q "^   FAIL.*draining"'
cf "$WORK/p7.log" probes-test-py-prod --staging probes-test-py-naive
check "P7 💥 a probe that always believes the header: D1 FAIL (public forgery)" 'dline "$WORK/p7.log" D1 | grep -q "^   FAIL.*PUBLIC peer"'
cf "$WORK/p8.log" probes-test-py-prod --staging probes-test-py-noslow
check "P8 no probe, no /_oliva/slow: D1 and D2 DECLARED, not tested, never PASS" 'dline "$WORK/p8.log" D1 | grep -q "^   DECLARED.*not tested" && dline "$WORK/p8.log" D2 | grep -q "^   DECLARED.*not tested"'
cf "$WORK/p9.log" probes-test-py-prod --staging probes-test-py-othercmd
check "P9 💥 staging starting another command than prod: WARN D2x" 'dline "$WORK/p9.log" D2x | grep -q "^   WARN.*different commands"'

docker rmi -f probes-test-trustall probes-test-trustnone $(docker images -q 'probes-test-py-*' | sort -u) >/dev/null 2>&1
if [[ -n "$STATE_BACKUP" ]]; then cp "$STATE_BACKUP" .oliva/conformance-state; else rm -f .oliva/conformance-state; fi
echo
if (( FAILS == 0 )); then echo "probes: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "probes: $FAILS assertion(s) failed. Logs kept in $WORK"; exit 1
