#!/bin/sh
#
# oliva-test: the backend contract's Tests hook (recommended clause, docs/oliva/backend-contract.md).
# Runs the backend's tests and exits non-zero when one fails. In the default backend's dev image
# only. `./oliva verify` (step `tests`) and CI run it; any backend that ships its own is run the
# same way.
#
# Symfony's test environment uses its own database (`<name>_test`, `when@test` in doctrine.yaml).
# When a test boots the kernel, it is created (if missing) and migrated first; with unit tests only,
# nothing is touched. Arguments go to PHPUnit.
set -eu
cd /app
if grep -rqsE 'KernelTestCase|WebTestCase|ApiTestCase' tests; then
  # X41 (measured 2026-12-05): `--quiet` hid the real cause of a failure here (a Postgres collation
  # drift, X42) behind a bare, unexplained FAIL — only a WARNING reached the log, no error. Without
  # it, a failure prints what actually broke.
  bin/console --env=test --no-interaction doctrine:database:create --if-not-exists
  bin/console --env=test --no-interaction doctrine:migrations:migrate --allow-no-migration
  echo "oliva-test: test database ready (created if missing, migrations applied)"
fi
# Dev runs as the host's user and /app is the image's (root): PHPUnit could not create its
# cacheDirectory there and warned on every run (E8, 1.13.0). var/ is bind-mounted and the user's.
if [ ! -w /app ] && [ -d var ] && [ -w var ]; then
  exec php vendor/bin/phpunit --cache-directory var/cache/phpunit "$@"
fi
exec php vendor/bin/phpunit "$@"
