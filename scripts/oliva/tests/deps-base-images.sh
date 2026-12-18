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

# 3. supercronic's pin (X50, 1.15.1): read from the ENV instruction, never from a comment that names it, nor from
#    the SHA256 line next to it.
cat > "$tmp/Dockerfile.sc" <<'DOCKERFILE'
# deps.sh reads `SUPERCRONIC_VERSION=` with awk: this comment must not be the answer
ENV SUPERCRONIC_SHA256=e618162b8c48b42027460defcfebf68349011c99c65e263a9965623a035be48f
ENV SUPERCRONIC_VERSION=v9.9.9
DOCKERFILE
check "supercronic: the ENV line, not a comment naming it" "v9.9.9" "$(supercronic_version "$tmp/Dockerfile.sc")"
check "supercronic: nothing when there is no pin" "" "$(supercronic_version "$tmp/Dockerfile")"
check "checkout: supercronic's pin is a version" "1" "$(supercronic_version backend/Dockerfile | grep -cE '^v[0-9]+\.[0-9]+\.[0-9]+$')"
sc_sum="$(awk -F= '/^ENV SUPERCRONIC_SHA256=/ {print $2; exit}' backend/Dockerfile)"
check "checkout: supercronic is pinned by a sha256" "1" "$(grep -cE '^[0-9a-f]{64}$' <<<"$sc_sum")"
check "checkout: the build checks that sha256" "1" "$(grep -c 'sha256sum -c /tmp/supercronic.sha256' backend/Dockerfile)"

(( fails == 0 )) && echo "OK" || { echo "$fails failed"; exit 1; }
