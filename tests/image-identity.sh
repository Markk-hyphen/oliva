#!/usr/bin/env bash
#
# The conformance verdict's tie to an image (1.13.1). 1.13.0 tied it to `docker image inspect .Id`;
# with Docker's containerd image store that ID is the digest of an index carrying a provenance
# attestation with timestamps, so a cached rebuild of the same code got a new ID and the verdict
# never applied again (measured on GitHub's ubuntu-26.04 runners). Now it is tied to the image's
# layers and config (oliva_image_identity). This suite proves it on BOTH stores: the host's, and a
# Docker-in-Docker daemon with the containerd snapshotter turned on explicitly.
#
#   tests/image-identity.sh [workdir]      about a minute (pulls docker:28.3.3-dind and busybox)
#
# Exit 0 every assertion held, 1 otherwise. Oliva's own test: a project path, never in an app.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
DIND=oliva-identity-dind
cleanup() { docker rm -f "$DIND" >/dev/null 2>&1; docker rmi -f oliva-identity:t >/dev/null 2>&1; true; }
trap 'r=$?; cleanup; oliva_test_src_check "$r"' EXIT

# shellcheck source=../scripts/lib/backend-slot.sh
source "$SRC/scripts/lib/backend-slot.sh"

# A tiny image: one file and a command. b <context> builds it as oliva-identity:t.
mkdir -p "$WORK/ctx"
printf 'FROM busybox:1.36\nCOPY payload /payload\nCMD ["cat", "/payload"]\n' > "$WORK/ctx/Dockerfile"
echo one > "$WORK/ctx/payload"
b() { docker build -q -t oliva-identity:t "$WORK/ctx" >/dev/null; }
# state <file> <id> [identity]: a verdict as ./oliva conformance writes it (without identity: pre-1.13.1)
state() { printf 'verdict=CONFORMANT\ndate=2026-12-02T00:00:00Z\nimage=oliva-identity:t\nimage_id=%s\n%sK1=PASS\n' \
  "$2" "${3:+image_identity=$3
}" > "$1"; }
status() { OLIVA_CONFORMANCE_STATE="$1" oliva_conformance_status oliva-identity:t; }

run_store() {   # run_store <label>: every assertion against the daemon DOCKER_HOST points at
  local L="$1" id1 id2 i1 i2 i3 st="$WORK/state-$1" out rc
  echo one > "$WORK/ctx/payload"
  b; id1="$(docker image inspect -f '{{.Id}}' oliva-identity:t)"; i1="$(oliva_image_identity oliva-identity:t)"
  b; id2="$(docker image inspect -f '{{.Id}}' oliva-identity:t)"; i2="$(oliva_image_identity oliva-identity:t)"
  echo "   ($L: ID ${id1:7:12} → ${id2:7:12}, identity ${i1: -12} → ${i2: -12})"
  check "$L: a cached rebuild of the same code has the same identity" '[[ -n "$i1" && "$i1" == "$i2" ]]'
  state "$st" "$id1" "$i1"
  out="$(status "$st")"; rc=$?
  check "$L: a verdict written on the first build applies to the rebuild (rc $rc: $out)" '(( rc == 0 ))'
  echo two > "$WORK/ctx/payload"; b; i3="$(oliva_image_identity oliva-identity:t)"
  check "$L 💥: changed code is another identity" '[[ "$i3" != "$i1" ]]'
  out="$(status "$st")"; rc=$?
  check "$L 💥: ...and the old verdict does not apply to it (rc $rc)" '(( rc == 2 )) && [[ "$out" == "not tested for THIS image"* ]]'
  echo one > "$WORK/ctx/payload"
  sed -i 's/CMD \["cat", "\/payload"\]/CMD ["head", "\/payload"]/' "$WORK/ctx/Dockerfile"; b
  check "$L 💥: a changed command (same files) is another identity" '[[ "$(oliva_image_identity oliva-identity:t)" != "$i1" ]]'
  sed -i 's/CMD \["head", "\/payload"\]/CMD ["cat", "\/payload"]/' "$WORK/ctx/Dockerfile"
  b; id2="$(docker image inspect -f '{{.Id}}' oliva-identity:t)"
  ID_STABLE=$([[ "$id1" == "$id2" ]] && echo yes || echo no)
  state "$st" "$id1"
  out="$(status "$st")"; rc=$?
  OLD_FORMAT_RC=$rc
}

echo "── the host's image store ($(docker info -f '{{.Driver}}' 2>/dev/null))"
docker pull -q busybox:1.36 >/dev/null
run_store host
check "host: the classic store keeps the ID across a cached rebuild (why 1.13.0 passed here)" '[[ "$ID_STABLE" == yes ]]'
check "host: a pre-1.13.1 verdict (ID only) still applies: no forced re-run after the upgrade (rc $OLD_FORMAT_RC)" '(( OLD_FORMAT_RC == 0 ))'
docker rmi -f oliva-identity:t >/dev/null 2>&1

echo "── Docker-in-Docker with the containerd image store"
docker rm -f "$DIND" >/dev/null 2>&1
mkdir -p "$WORK/dind"; printf '{"features": {"containerd-snapshotter": true}}\n' > "$WORK/dind/daemon.json"
docker run -d --privileged --name "$DIND" -e DOCKER_TLS_CERTDIR= -p 127.0.0.1::2375 \
  -v "$WORK/dind/daemon.json:/etc/docker/daemon.json:ro" docker:28.3.3-dind >/dev/null || { bad "dind did not start"; exit 1; }
port="$(docker port "$DIND" 2375/tcp | sed -n 's/.*://p' | head -n1)"
export DOCKER_HOST="tcp://127.0.0.1:$port"
for _ in $(seq 60); do docker info >/dev/null 2>&1 && break; sleep 1; done
store="$(docker info -f '{{range .DriverStatus}}{{index . 0}}={{index . 1}} {{end}}' 2>/dev/null)"
check "dind: the containerd snapshotter is the image store ($store)" '[[ "$store" == *"io.containerd.snapshotter"* ]]'
docker pull -q busybox:1.36 >/dev/null
run_store containerd
check "containerd: a cached rebuild gets a NEW ID (the 1.13.0 bug, reproduced)" '[[ "$ID_STABLE" == no ]]'
check "containerd 💥: a verdict tied to the ID only (1.13.0's) does not apply to the rebuild (rc $OLD_FORMAT_RC)" '(( OLD_FORMAT_RC == 2 ))'
unset DOCKER_HOST

echo
if (( FAILS == 0 )); then echo "image-identity: every assertion held"; else echo "image-identity: $FAILS FAILED (files in $WORK)"; fi
exit $(( FAILS > 0 ))
