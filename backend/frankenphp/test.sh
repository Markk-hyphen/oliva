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
  bin/console --env=test --no-interaction doctrine:database:create --if-not-exists --quiet
  bin/console --env=test --no-interaction doctrine:migrations:migrate --allow-no-migration --quiet
  echo "oliva-test: test database ready (created if missing, migrations applied)"
fi
exec php vendor/bin/phpunit "$@"
