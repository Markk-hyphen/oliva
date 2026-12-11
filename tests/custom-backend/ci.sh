#!/usr/bin/env bash
#
# The custom-backend path, end to end, as CI runs it (job `custom-backend`) and as a person runs it:
# an app born from this checkout with `./oliva init --backend=custom`, the control backend of
# tests/custom-backend/backend put in it, then `./oliva conformance` (must be CONFORMANT) and
# `./oliva verify` (must pass, its conformance step PASS for the image it builds).
#
#   tests/custom-backend/ci.sh <workdir>
#
#   OLIVA_CONTROL_MUTATE=<script>  run inside the app's backend/ before the first commit (the negative
#                                  controls: tests/custom-backend/negatives.sh)
#   OLIVA_CONTROL_KEEP=1           leave the app and its stack up afterwards
#   OLIVA_CONTROL_FIXTURE=<dir>    another backend directory (default: tests/custom-backend/backend)
#
# Exit 0 the path holds; 1 otherwise. Oliva's own test: a project path, never in an app.
set -euo pipefail
SRC="$(cd "$(dirname "$0")/../.." && pwd)"
APP="${1:?usage: tests/custom-backend/ci.sh <workdir>}"
export GIT_AUTHOR_NAME="${GIT_AUTHOR_NAME:-oliva-ci}" GIT_AUTHOR_EMAIL="${GIT_AUTHOR_EMAIL:-ci@oliva.invalid}"
export GIT_COMMITTER_NAME="$GIT_AUTHOR_NAME" GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
step() { echo; echo "== custom-backend: $*"; }

step "an app born from this checkout, cut like release"
git clone -q "$SRC" "$APP"
# What is on disk here (uncommitted work included), so a local run tests the working tree.
( cd "$SRC" && git diff HEAD --binary ) | ( cd "$APP" && git apply --whitespace=nowarn 2>/dev/null || true )
( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$APP" )
cd "$APP"
git add -A && git commit -qm "this checkout" --allow-empty
git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt)
git commit -qm "cut like release"
if [[ -z "${OLIVA_CONTROL_KEEP:-}" ]]; then
  trap 'cd "$APP" && docker compose --profile "*" down -v >/dev/null 2>&1 || true' EXIT
fi
# Its card answers 'Uses queues: no' and 'Runs scheduled tasks: no': since B6 (absent runs) those slots present
# would be refused (C5, C7), so the app is born without them, as its card says.
./oliva init "Control App" --backend=custom --queue=absent --scheduler=absent

step "the control backend, from THIS checkout (the release cut removed tests/)"
rm -rf backend
mkdir backend
cp -r "${OLIVA_CONTROL_FIXTURE:-$SRC/tests/custom-backend/backend}/." backend/ 2>/dev/null || true
# The trap of PF3 (E-backend-slot): if the fixture did not arrive, everything after would test the
# unfilled scaffold, or nothing. Fail here instead.
[[ -f backend/oliva-migrate && -f backend/server.py && -f backend/CONTRACT.md ]] \
  || { echo "::error::the control backend did not reach the app (backend/ has no server.py/oliva-migrate/CONTRACT.md)"; exit 1; }
if [[ -n "${OLIVA_CONTROL_MUTATE:-}" ]]; then ( cd backend && bash "$OLIVA_CONTROL_MUTATE" ); fi
git add -A && git commit -qm "the control backend"

step "./oliva conformance (this checkout's prod and staging images)"
./oliva conformance

step "./oliva verify"
./oliva verify | tee "$APP.verify.log"
sed -n '/── verify:/,$p' "$APP.verify.log" | grep -qE '^   PASS  conformance' \
  || { echo "::error::verify did not find the conformance verdict for the image it built"; exit 1; }
step "the custom-backend path holds"
