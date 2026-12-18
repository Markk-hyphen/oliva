#!/usr/bin/env bash
#
# X53: every secret-shaped value written in a file that reaches an app (a product file: tracked, not
# in project-paths.txt) is refused by the secret checks: a placeholder, a publicly known value
# (scripts/oliva/known-public-secrets.sha256) or a neutral DSN. The list promises "every value a
# secret variable ever had in a tracked file of Oliva"; this test keeps the promise for every
# file of the product, docs included (a person copies a value from a doc into `.env`). A name is
# secret-shaped when it ends in SECRET, PASSWORD, PASSPHRASE, _KEY or _TOKEN; an interpolation
# (`$X`, `${X}`), a Symfony `%param%`, a `<placeholder>` and an empty value are not values.
# tests/ is a project path: its fixtures are not public values on purpose (they stand for real ones).
#
#   tests/known-public-secrets.sh [checkout]     (default: this checkout; static, about a second)
#
# Exit 0 every value is covered, 1 otherwise (each named with file:line). Oliva's own test.
set -uo pipefail
SRC="$(cd "${1:-$(dirname "$0")/..}" && pwd)"
cd "$SRC" || exit 2
# shellcheck source=scripts/lib/env-check.sh
source scripts/lib/env-check.sh || exit 2
for f in oliva_is_placeholder oliva_is_public oliva_is_neutral_dsn; do
  declare -F "$f" >/dev/null || { echo "!! $f not defined by scripts/lib/env-check.sh" >&2; exit 2; }
done
mapfile -t project < <(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt)
(( ${#project[@]} )) || { echo "!! scripts/oliva/project-paths.txt is empty or unreadable" >&2; exit 2; }

product() {   # tracked files minus the project paths (a trailing / is a directory)
  local f p
  while IFS= read -r -d '' f; do
    for p in "${project[@]}"; do
      [[ "$p" == */ && "$f" == "$p"* ]] && continue 2
      [[ "$f" == "$p" ]] && continue 2
    done
    printf '%s\0' "$f"
  done < <(git ls-files -z)
}

FAILS=0; SEEN=0
while IFS= read -r hit; do
  loc="${hit%%:*}"; rest="${hit#*:}"; loc="$loc:${rest%%:*}"; kv="${rest#*:}"
  kv="$(sed -E 's/^[^A-Z]*//' <<< "$kv")"
  name="${kv%%=*}"; val="${kv#*=}"
  if [[ "$val" =~ ^\"(.*)\"$ || "$val" =~ ^\'(.*)\'$ ]]; then val="${BASH_REMATCH[1]}"; fi
  case "$val" in ''|'$'*|'<'*|'('*|'%'*) continue ;; esac   # %param% is Symfony's reference, not a value
  SEEN=$((SEEN + 1))
  oliva_is_placeholder "$val" || oliva_is_public "$val" || oliva_is_neutral_dsn "$val" && continue
  echo "   FAIL  $loc  $name: a value no secret check refuses → add its hash to scripts/oliva/known-public-secrets.sha256 (printf %s 'value' | sha256sum)"
  FAILS=$((FAILS + 1))
done < <(product | xargs -0 grep -I -H -n -o -E \
  '(^|[[:space:]"`(])[A-Z][A-Z0-9_]*(SECRET|PASSWORD|PASSPHRASE|_KEY|_TOKEN)=("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]"`\\)]+)' 2>/dev/null)

(( SEEN )) || { echo "!! no secret-shaped value found in the product files: the scan is broken" >&2; exit 2; }
if (( FAILS )); then echo "FAIL: $FAILS of $SEEN values"; exit 1; fi
echo "OK: $SEEN secret-shaped values in the product files, each refused by the secret checks"
