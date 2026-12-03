#!/usr/bin/env bash
# PROTOTYPE from phase D step 0 (M9, M15), kept so step 5 does not redo it. Not product, not wired
# to anything; results and its known limits in docs/roadmap/epics/E-backend-slot.md, M9.
# M9/OD6 prototype: the override migration AFTER the merge, from git history only, whatever the
# merge did (a silent rename carry, a conflict, nothing). Run in an app on its sync branch.
#   migrate-post.sh <ref>
set -u
X="$(cd "$(dirname "$0")" && pwd)"
REF="$1"
if [ -f "$(git rev-parse --git-dir)/MERGE_HEAD" ]; then pre=HEAD; else pre=HEAD^1; fi
pre="$(git rev-parse "$pre")"
base="$(git merge-base "$pre" "$REF")"
W=$(mktemp -d); trap 'git worktree remove --force "$W/pre" >/dev/null 2>&1; rm -rf "$W"' EXIT
git worktree add -q --detach "$W/pre" "$pre"
cp .env.example "$W/pre/.env" 2>/dev/null
git show "$base:docker-compose.override.yml" > "$W/oliva-at-base.yml"
echo ">> the app's override at $pre vs Oliva's at $(git show "$base:OLIVA_VERSION")"
bash "$X/override-extract.sh" "$W/pre" "$W/oliva-at-base.yml" "$W/layer.yml"; rc=$?
if (( rc != 0 )); then echo "!! STOP: edits that cannot be placed (above). Nothing changed."; exit 1; fi
# Oliva's files exactly as the ref has them; the layer is the app's.
for f in compose.base.yml compose.dev.yml backend/compose.dev.yml compose.yaml; do git checkout -q "$REF" -- "$f"; done
git rm -q --cached --ignore-unmatch docker-compose.override.yml docker-compose.yml >/dev/null; rm -f docker-compose.override.yml docker-compose.yml
cp "$W/layer.yml" compose.app.yml; git add compose.app.yml
echo ">> layer written: compose.app.yml ($(jq -r '.services // {} | keys | join(", ")' compose.app.yml))"
