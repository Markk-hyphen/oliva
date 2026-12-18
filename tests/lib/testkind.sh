# shellcheck shell=bash
# The test kind (official kinds, C1–C5): Oliva ships none yet, so the tests make one from the control backend
# (tests/custom-backend/backend), which honours the contract and runs. Sourced; needs SRC (the checkout).
#
#   testkind_write <dir>            → a valid backend kind in <dir> (kind.txt, files/), supporting every slot
#   testkind_without <dir> <cap>…   → the same kind without those capabilities (and the dev files that go with them)
testkind_write() {
  local d="$1" f part tpl="$SRC/scripts/oliva/templates/backend-custom"
  mkdir -p "$d/files/backend" "$d/files/compose/backend"
  cp "$SRC"/tests/custom-backend/backend/* "$d/files/backend/" || return 1
  sed -i -E -e 's/^Status: pending/Status: done/' -e 's/^(Uses queues|Publishes realtime|Runs scheduled tasks): .*/\1: no/' "$d/files/backend/CONTRACT.md"
  sed 's/{{[A-Z_]*}}/testkind/g' "$tpl/env.backend.tpl" > "$d/files/.env.backend"
  for part in "" .queue .scheduler; do
    { echo "services:"; cat "$tpl/compose-backend-dev$part.yml.tpl"; } > "$d/files/compose/backend/dev$part.yml"
  done
  chmod 755 "$d/files/backend/oliva-migrate" "$d/files/backend/oliva-seed"
  {
    echo "# The test kind."
    printf '%s\n' needs-database supports-queue supports-realtime supports-scheduler
    echo "owned backend/Dockerfile"; echo "shared backend/CONTRACT.md"; echo "shared .env.backend"
    echo "owned backend/oliva-migrate 755"; echo "owned backend/oliva-seed 755"
    for f in probe.py test_server.py; do echo "owned backend/$f"; done
    echo "shared backend/server.py"
    for part in "" .queue .scheduler; do echo "owned compose/backend/dev$part.yml"; done
  } > "$d/kind.txt"
}
testkind_without() {
  local d="$1" c; shift
  for c in "$@"; do
    sed -i "/^$c\$/d" "$d/kind.txt"
    case "$c" in supports-queue|supports-scheduler)
      c="${c#supports-}"; sed -i "/ compose\/backend\/dev\.$c\.yml\$/d" "$d/kind.txt"; rm -f "$d/files/compose/backend/dev.$c.yml" ;; esac
  done
}
