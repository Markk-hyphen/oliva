# shellcheck shell=bash
# What an app is born with, rendered: shared by ./oliva init (the birth) and ./oliva slot (a slot brought back after
# birth must be what a birth with it gives, scaffolding phase F). Sourced; reads the caller's $name, $TPL and
# local_oliva_version (scripts/oliva/lib.sh).

# shellcheck disable=SC2154  # name: the caller's (init: the app being born; slot: the marker's)
render() {  # render <template> <destination>
  mkdir -p "$(dirname "$2")"
  sed -e "s|{{APP_NAME}}|${name//|/\\|}|g" \
      -e "s|{{OLIVA_VERSION}}|$(local_oliva_version)|g" \
      -e "s|{{DATE}}|$(date +%F)|g" "$1" > "$2"
}

# custom_backend_dev_part <part> [<destination>]: compose/backend/dev<part>.yml of a custom backend (part: "", .queue,
# .scheduler), written there or to <destination>.
custom_backend_dev_part() {
  local part="$1" dst="${2:-compose/backend/dev$1.yml}" tmp body what
  case "$part" in
    "") what="the services that run your backend's image in every stack's dev: migrate, backend, realtime-relay" ;;
    .queue) what="the queue worker your image runs (oliva-consume), loaded in dev while the queue slot is present" ;;
    .scheduler) what="the scheduler your image runs (supercronic), loaded in dev while the scheduler slot is present" ;;
    *) echo "custom_backend_dev_part: no part \"$part\"" >&2; return 1 ;;
  esac
  tmp="$(mktemp)"; body="$(mktemp)"
  # Rendered to a file of its own: `render … /dev/stdout` inside the redirection below would reopen
  # $tmp with O_TRUNC and erase the header already written.
  render "$TPL/backend-custom/compose-backend-dev$part.yml.tpl" "$body"
  {
    echo "# Dev setup of YOUR backend (backend=custom): $what."
    cat <<'HDR'
# This file is the app's: a sync never writes it (scripts/oliva/slot-paths.txt). Loaded in dev only, through
# compose.yaml (a bare `docker compose`) or Oliva's helper (scripts/lib/compose-files.sh). The backend's dev
# files may hold only the five services that run the backend image (migrate, worker, realtime-relay,
# scheduler, backend): another slot's service here is refused (tests/compose-layout.sh). The app's other
# services go in compose.app.yml, dev-only ones in compose.override.yml.
services:
HDR
    cat "$body"
  } > "$tmp"
  chmod 644 "$tmp"
  mkdir -p "$(dirname "$dst")" && mv "$tmp" "$dst"; rm -f "$body"
}
