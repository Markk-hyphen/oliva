# shellcheck shell=bash
#
# Bind-mount guard (docs/roadmap/epics/E-backend-slot.md, phase C, QC8). Sourced. Static: reads
# what Compose resolves, never a container, so the deploys run it before `down`. Self-contained
# (the deploys source scripts/lib/* without scripts/oliva/lib.sh).
#
#   bind_guard COMPOSE...  → 0 fine, 1 a bind-mount source is missing or was made by Docker
#                            (stderr: each one, the cause and the fix)
#
# A bind mount whose host path does not exist is not an error for Docker with the short syntax
# (`- ./a:/b`, which means create_host_path): it creates the path as a root-owned DIRECTORY and
# mounts it, hiding whatever the image has at the target. Measured (QC8, O2/O3): 14 root-owned
# directories in a custom app's backend/ (`backend/.env`, `phpunit.dist.xml`… as directories),
# and the image's /app/public shown empty in dev. Since 1.13.0 Oliva's own compose files use the
# long syntax with `create_host_path: false`, so `up` itself fails on a missing source; this guard
# catches the rest (a short-syntax mount an app adds, damage already done) and says the fix.
#
# Only the active services (the profiles COMPOSE_PROFILES turns on): a service that does not run
# mounts nothing.

_bind_warn() { echo "!! $*" >&2; }
bind_guard() {
  local cfg svc src tgt bad=0 root rel
  cfg="$("$@" config 2>/dev/null)" || { echo "!! mounts: Compose cannot resolve this stack (env check names the error)." >&2; return 1; }
  root="$(pwd -P)"
  while IFS=$'\x1f' read -r svc src tgt; do
    rel="${src#"$root"/}"
    if [[ ! -e "$src" ]]; then
      _bind_warn "service '$svc' mounts $rel, which does not exist."
      _bind_warn "  With the short syntax Docker would create it as a root-owned directory and mount it over $tgt,"
      _bind_warn "  hiding what the image has there; with create_host_path: false, \`up\` fails on it."
      _bind_warn "  Fix: create it, or remove that mount from the compose file that adds it (in dev: compose/<slot>/dev.yml, compose.app.yml or compose.override.yml)."
      bad=1
    elif [[ -d "$src" && "$src" == "$root"/* && "$(stat -c %u "$src")" == 0 && "$(stat -c %u "$root")" != 0 ]] \
         && [[ -z "$(find "$src" -mindepth 1 \( -not -type d -o -not -user 0 \) -print -quit 2>/dev/null)" ]]; then
      # Made by Docker: a root-owned directory with no file at any depth and nothing of anyone
      # else's inside (a mount below another one, like config/ + config/jwt/, makes nested ones).
      _bind_warn "service '$svc' mounts $rel, a root-owned directory with no file in it: almost certainly made by Docker"
      _bind_warn "  from a path that did not exist. It hides what the image has at $tgt."
      _bind_warn "  Fix: remove it (it is root's): docker run --rm -v \"\$PWD:/w\" alpine rm -r \"/w/$rel\""
      _bind_warn "  then create the real file or directory, or remove the mount."
      bad=1
    fi
  done < <(awk '
      function unq(v) { if (v ~ /^".*"$/ || v ~ /^\047.*\047$/) v = substr(v, 2, length(v) - 2); return v }
      function flush() { if (type == "bind" && src != "") printf "%s\037%s\037%s\n", svc, unq(src), unq(tgt); type = ""; src = ""; tgt = "" }
      /^[^ ]/ { flush(); top = $0; next }
      top != "services:" { next }
      /^  [^ ]/ { flush(); svc = $1; sub(/:$/, "", svc); inv = 0; next }
      /^    [^ ]/ { flush(); inv = ($1 == "volumes:"); next }
      inv && /^      - type: / { flush(); type = $3; next }
      inv && /^        source: / { src = substr($0, index($0, "source: ") + 8); next }
      inv && /^        target: / { tgt = substr($0, index($0, "target: ") + 8); next }
      END { flush() }' <<< "$cfg")
  return $bad
}
