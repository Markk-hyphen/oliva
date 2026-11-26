#!/usr/bin/env bash
# Test: which images `deps.sh` hands to Trivy (friction X22).
#
# `FROM prod AS staging` names a stage of the same Dockerfile, not a registry image. When the
# stages were renamed in 1.12.0 a prefix list stopped recognising it and Trivy was asked to
# scan an image called `prod`: every audit ended red, with or without real findings.
#
# Runs without Docker or a network. From anywhere: scripts/oliva/tests/deps-base-images.sh
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../../.."
source scripts/oliva/deps.sh   # sourcing runs no subcommand (see the guard at its end)

fails=0
check() { # name, expected, actual
  if [[ "$2" == "$3" ]]; then echo "   PASS  $1"
  else echo "   FAIL  $1"; echo "         expected: $(echo "$2" | tr '\n' ' ')"; echo "         actual:   $(echo "$3" | tr '\n' ' ')"; fails=$((fails + 1)); fi
}

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT

# 1. A fixture with every shape: chained stages, the staging-on-prod case, a platform flag,
#    scratch, a stage name in another case, and an image that shares its name with a stage
#    defined only later (that one IS an image).
cat > "$tmp/Dockerfile" <<'DOCKERFILE'
#syntax=docker/dockerfile:1
FROM vendor/php:1.0 AS upstream
FROM upstream AS base
FROM base AS dev
FROM base AS prod
FROM prod AS staging
FROM PROD AS shouting
FROM --platform=$BUILDPLATFORM node:24-slim AS build
FROM scratch AS empty
FROM later:1
FROM vendor/other:2 AS later
COPY --from=prod /a /b
DOCKERFILE
check "fixture: only registry images" \
  "$(printf 'vendor/php:1.0\nnode:24-slim\nlater:1\nvendor/other:2')" \
  "$(dockerfile_external_refs "$tmp/Dockerfile")"

# 2. The Dockerfiles of this checkout: no source is one of their own stages, and the real
#    images are still there.
stages="$(awk 'toupper($1) == "FROM" { for (j = 2; j < NF; j++) if (toupper($j) == "AS") print tolower($(j + 1)) }' \
  backend/Dockerfile frontend/Dockerfile gateway/Dockerfile realtime/Dockerfile | sort -u)"
images="$(base_images)"
leaked="$(grep -ixFf <(printf '%s\n' "$stages") <<<"$images" || true)"
check "checkout: no stage name reaches Trivy" "" "$leaked"
for must in 'dunglas/frankenphp:' 'caddy:' 'node:'; do
  if grep -q "^${must}" <<<"$images"; then echo "   PASS  checkout: ${must}* is scanned"
  else echo "   FAIL  checkout: ${must}* is missing from the image list"; fails=$((fails + 1)); fi
done

(( fails == 0 )) && echo "OK" || { echo "$fails failed"; exit 1; }
