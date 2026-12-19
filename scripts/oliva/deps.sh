#!/usr/bin/env bash
#
# Mantenimiento de dependencias de una app Oliva (sirve igual en Oliva y en cada fork).
#
#   scripts/oliva/deps.sh due         # offline, 1 segundo: ¿toca ciclo? ¿toca audit? (chequeo de inicio de sesión)
#   scripts/oliva/deps.sh report      # qué hay viejo: imágenes base, EOL, composer, yarn, actions, CVEs
#   scripts/oliva/deps.sh update      # rama chore/deps-<fecha>: bump DENTRO de los rangos + verify + commit
#   scripts/oliva/deps.sh audit       # solo CVEs, a demanda (fuera del ciclo): composer + yarn + imágenes (Trivy)
#   scripts/oliva/deps.sh scan-images # solo las imágenes base con Trivy (lo usa el CI)
#                                       (since 1.14.0 `audit` and `scan-images` also scan the images of the
#                                       services the app's layer adds: OD4-C, see layer_images)
#
# Qué automatiza y qué no: `update` sube patch/minor dentro de las restricciones de
# composer.json/package.json — lo que casi nunca rompe y siempre conviene. Los saltos
# de imagen base (FrankenPHP, node, postgres, rabbitmq) y los majors de paquetes NO se
# automatizan: `report` los lista y se hacen a mano, uno por commit, con verify.sh.
# Motivo: el único update que rompió algo en serio fue un salto de FrankenPHP (Mercure).
#
# Dos cadencias distintas: el CICLO de deps (`due`/`report`/`update`, ~45 días) es por
# FRESCURA; el AUDIT (`audit`, ~7 días) es por SEGURIDAD — un CVE no espera al ciclo.
# `audit` cubre la capa que composer/yarn audit no ven: el SO y los binarios DENTRO de
# las imágenes base (Trivy). Fuentes: una por capa, no apiladas (ver docs/oliva/actualizaciones.md).
set -euo pipefail
# BASH_SOURCE (no $0) para que el locate de libs funcione igual al ejecutar y al sourcear
# (los tests sourcean este archivo para probar las funciones de runtime; ver guarda al final).
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$_here/lib.sh"
source "$_here/../lib/docker-prune.sh"
source "$_here/../lib/compose-files.sh"
source "$_here/../lib/backend-slot.sh"
require_repo_root

# The layers that read Oliva's PHP backend (composer, the PHP runtime, FrankenPHP, Symfony's EOL) run for
# backend=default only (P2, H3). In a custom app they used to run on nothing: `report` died silently after
# its first header, `audit` ran `docker run ""` and then printed "composer: failed, rerun" and "runtime
# (PHP): ok" (a green for a layer that never ran), `update` died on a missing FROM. The images (Trivy), the
# frontend and the actions are every app's. Asked lazily: `due` (doctor, every session) needs no slot.
php_backend() {
  oliva_state backend >/dev/null || die "fix .oliva-app first: deps cannot tell whose backend this is."
  slot_is_oliva_default backend
}
# The SKIP line names the state; computed where it is printed (php_backend may have run in a subshell). An absent
# backend is not "outside Oliva's net": there is none (B4's wording in verify, B5 here).
skip_php() {
  if dep_absent backend; then echo "SKIP (backend absent)"
  elif [[ -n "$(oliva_kind backend)" ]]; then echo "SKIP (backend=$(oliva_state backend): this version of Oliva does not read its packages: check them with their own tool)"
  else echo "SKIP (backend=$(oliva_state backend): outside Oliva's net)"; fi
}
# dep_absent <slot> → 0 when the marker says the slot is absent (scaffolding B5): its images, runtimes and packages are
# not scanned nor reported, and the SKIP says so. The reader's error counts as present (then a missing file is loud);
# the commands that read slots check the marker first (deps_marker_ok), so it does not happen there.
dep_absent() { local rc=0; slot_present "$1" || rc=$?; (( rc == 1 )); }
deps_marker_ok() { oliva_state backend >/dev/null || die "fix .oliva-app first: deps cannot tell which slots this app has."; }
# The slots with images or packages of their own that are absent here, for the SKIP line of the image layers.
absent_image_slots() { local s out=(); for s in backend frontend database queue realtime; do dep_absent "$s" && out+=("$s"); done; echo "${out[*]}"; }

DUE_DAYS="${OLIVA_DEPS_DUE_DAYS:-45}"
AUDIT_DUE_DAYS="${OLIVA_AUDIT_DUE_DAYS:-7}"   # CVEs se mueven más rápido que el ciclo de frescura
AUDIT_STATE=".oliva/audit-state"               # fecha del último audit (por-repo, gitignored)
# Trivy pinneado (aquasec/trivy solo publica tags exactos, sin major.minor). Se corre como
# contenedor: nada que instalar en el host. Bumpearlo en el ciclo como cualquier otra imagen.
# OJO: la v0.69.4 estuvo comprometida (incidente de supply-chain 2026-03) → nunca bajar de 0.71.1.
TRIVY_VERSION="${OLIVA_TRIVY_VERSION:-0.72.0}"

# ── due ────────────────────────────────────────────────────────────────────────
cmd_due() {
  local last days
  last="$(git log -1 --format=%cs --grep='^chore(deps)' 2>/dev/null || true)"
  if [[ -z "$last" ]]; then
    echo "deps: nunca se corrió un ciclo (no hay commits chore(deps)). Correr: scripts/oliva/deps.sh report"
  else
    days=$(( ( $(date +%s) - $(date -d "$last" +%s) ) / 86400 ))
    if (( days >= DUE_DAYS )); then
      echo "deps: último ciclo hace ${days} días (${last}) → TOCA. Correr: scripts/oliva/deps.sh report"
    else
      echo "deps: último ciclo hace ${days} días (${last}), OK (umbral ${DUE_DAYS})."
    fi
  fi
  audit_due_line
}

# Frescura del audit de seguridad (independiente del ciclo de deps). Offline: solo lee
# la fecha que `cmd_audit` dejó en AUDIT_STATE. Es el "aviso por advisory" en el flujo.
audit_due_line() {
  local last days
  if [[ ! -f "$AUDIT_STATE" ]]; then
    echo "audit: nunca se corrió. Correr: scripts/oliva/deps.sh audit"
    return 0
  fi
  last="$(cat "$AUDIT_STATE")"
  days=$(( ( $(date +%s) - $(date -d "$last" +%s) ) / 86400 ))
  if (( days >= AUDIT_DUE_DAYS )); then
    echo "audit: último hace ${days} días (${last}) → TOCA (CVEs no esperan). Correr: scripts/oliva/deps.sh audit"
  else
    echo "audit: último hace ${days} días (${last}), OK (umbral ${AUDIT_DUE_DAYS})."
  fi
}

# ── report ─────────────────────────────────────────────────────────────────────

# Tags de Docker Hub con la misma "forma" que el actual (dígitos → \d+), más nuevo primero.
# Ej: 1.13.1-php8.3.35 → ^\d+\.\d+\.\d+-php\d+\.\d+\.\d+$ ; 20-slim → ^\d+-slim$
hub_newer_tags() {
  local image="$1" repo tag regex frag url page=1
  repo="${image%%:*}"; tag="${image##*:}"
  [[ "$repo" == */* ]] || repo="library/$repo"
  regex="^$(printf '%s' "$tag" | sed -E 's/[.]/\\./g; s/[0-9]+/[0-9]+/g')\$"
  frag="$(printf '%s' "$tag" | tr -s '0-9.' '\n' | awk 'length>1' | sed -n 1p)"
  url="https://hub.docker.com/v2/repositories/${repo}/tags?page_size=100&ordering=last_updated&name=${frag}"
  {
    while [[ -n "$url" && "$url" != null && $page -le 4 ]]; do
      local body; body="$(curl -fsS "$url" 2>/dev/null)" || break
      jq -r '.results[].name' <<<"$body"
      url="$(jq -r '.next' <<<"$body")"; page=$((page+1))
    done
  } | grep -E "$regex" | sort -V | tail -1
}

eol_line() {  # eol_line <producto endoflife.date> <ciclo>
  local product="$1" cycle="$2" eol today
  eol="$(curl -fsS "https://endoflife.date/api/v1/products/${product}/" 2>/dev/null \
        | jq -r --arg c "$cycle" '.result.releases[] | select(.name==$c or (.name|startswith($c+"."))) | .eolFrom // "?"' | sed -n 1p)"
  [[ -z "$eol" ]] && { echo "   $product $cycle: sin datos"; return; }
  today="$(date +%F)"
  if [[ "$eol" != "?" && "$eol" < "$today" ]]; then
    echo "   ⛔ $product $cycle: EOL desde $eol"
  elif [[ "$eol" != "?" && "$eol" < "$(date -d '+180 days' +%F)" ]]; then
    echo "   ⚠️  $product $cycle: EOL el $eol (menos de 6 meses)"
  else
    echo "   ✓  $product $cycle: soportado hasta $eol"
  fi
}

# Imágenes base EXTERNAS (no las stages internas del Dockerfile), con los tags
# resueltos a algo concreto (pg${POSTGRES_VERSION:-15} → pg15). Lista compartida por
# el reporte de novedades (report_images) y el scan de CVEs (scan_images).
# The images a Dockerfile pulls from a registry: every FROM source that is not one of its
# own stages. A stage is whatever an earlier `AS <name>` declared (names are case-insensitive),
# so renaming stages cannot break this: until 1.12.0 a prefix list (`frankenphp_`, `base`,
# `builder`) stood in for it, the stages became dev/prod/staging, and `FROM prod AS staging`
# was sent to Trivy as an image called `prod` (friction X22). `--platform=` flags and
# `scratch` are skipped; a source that names a stage defined only LATER is an image.
dockerfile_external_refs() {
  local f
  for f in "$@"; do
    awk '
      toupper($1) == "FROM" {
        i = 2
        while (i <= NF && $i ~ /^--/) i++
        src = $i
        if (src != "scratch" && !(tolower(src) in stages)) print src
        for (j = i + 1; j < NF; j++) if (toupper($j) == "AS") stages[tolower($(j + 1))] = 1
      }
    ' "$f"
  done
}

# Scaffolding B5: the Dockerfiles of the present slots only (the gateway's always); an absent slot's directory is gone
# with it and is not scanned. A present slot whose Dockerfile is missing or unreadable is said and returns 1, never a
# shorter list: one awk over the four files used to stop at the first missing one, and `set -e` then ended the group
# before the compose images, so Trivy scanned none of the slots present (measured: pgvector left out with the database
# present, rc 0). Each file is read on its own. The compose files are those in the tree: an absent slot's are removed
# with it, and the compose-layout guard is red while one is left.
base_images() {
  local rc=0 s f r refs="" files=(compose.base.yml)
  for s in gateway backend frontend realtime; do
    if [[ "$s" != gateway ]] && dep_absent "$s"; then continue; fi
    f="$s/Dockerfile"
    if [[ ! -f "$f" ]]; then warn "deps: $s is present but $f is missing: its base images cannot be listed"; rc=1; continue; fi
    r="$(dockerfile_external_refs "$f")" || { warn "deps: could not read $f"; rc=1; continue; }
    refs+="$r"$'\n'
  done
  mapfile -t -O 1 files < <(find compose -name '*.yml' -type f | LC_ALL=C sort)
  r="$(grep -hoE 'image: *[a-z0-9./-]+:[A-Za-z0-9.${}_:-]+' "${files[@]}" | sed -E 's/image: *//' | grep -v 'COMPOSE_PROJECT_NAME' || true)"
  printf '%s\n%s\n' "$refs" "$r" | sed -E 's/\$\{POSTGRES_VERSION:-([0-9]+)\}/\1/' | awk 'NF' | sort -u
  return $rc
}

# The images of the services the app's layer adds (compose.app.yml), as production runs them (OD4-C, since
# 1.14.0): "<pulled|built>\t<image>\t<service>", one per image. Oliva's own services are base_images' (their
# Dockerfiles' FROM). A built image is the one the prod build tags (`<project>-<svc>:prod`); it exists only
# where it was built. → 1 when the prod stack does not resolve (then nothing of the layer was looked at).
layer_images() {
  local cfg
  oliva_compose prod || return 1
  cfg="$("${OLIVA_COMPOSE[@]}" --profile '*' config 2>/dev/null)" || return 1
  awk -v map="scripts/oliva/slot-services.txt" '
    BEGIN { while ((getline l < map) > 0) { if (l ~ /^#/) continue; n = split(l, f, /[ \t]+/); for (i = 2; i <= n; i++) oliva[f[i]] = 1 } }
    /^[^ ]/ { top = $0; next } top != "services:" { next }
    /^  [^ ]/ { flush(); s = $1; sub(/:$/, "", s); gsub(/"/, "", s); b = 0; img = ""; next }
    /^    build:/ { b = 1 } /^    image: / { img = $2; gsub(/"/, "", img) }
    function flush() { if (s != "" && !(s in oliva) && img != "" && !(img in seen)) { seen[img] = 1; print (b ? "built" : "pulled") "\t" img "\t" s } }
    END { flush() }' <<< "$cfg"
}

# layer_scan_list: what of the layer Trivy can scan here, one image per line; on stderr, what it cannot and
# why, and an image with no tag or `:latest` (it moves: a scan says nothing about the next pull). A moving
# version tag (`gotenberg/gotenberg:8`) is not announced. → 1 when the layer could not be read.
layer_scan_list() {
  local list kind img svc ref
  if ! list="$(layer_images)"; then
    echo "   !! the app's layer: the prod stack does not resolve here, so its images were not looked at (./oliva env check)" >&2
    return 1
  fi
  [[ -n "$list" ]] || return 0
  while IFS=$'\t' read -r kind img svc; do
    ref="${img##*/}"
    if [[ "$ref" != *:* || "$img" == *:latest ]]; then
      echo "   !  $svc (the app's layer) uses $img: no version tag, so what is scanned today is not what the next pull brings → pin a version" >&2
    fi
    if [[ "$kind" == built ]] && ! docker image inspect "$img" >/dev/null 2>&1; then
      echo "   ·  $svc (the app's layer) builds $img, not built on this machine: not scanned (build the prod stack, then scan)" >&2
      continue
    fi
    printf '%s\t%s\n' "$kind" "$img"
  done <<< "$list"
}

report_images() {
  echo "## Imágenes base (actual → más nueva con la misma forma de tag)"
  local img newest list list_rc=0 abs
  list="$(base_images)" || list_rc=1
  abs="$(absent_image_slots)"; [[ -n "$abs" ]] && echo "   SKIP  absent: $abs (their images are not listed)"
  while read -r img; do
    [[ -z "$img" ]] && continue
    newest="$(hub_newer_tags "$img" || true)"
    if [[ -z "$newest" ]]; then echo "   $img → (sin datos)"
    elif [[ "$newest" == "${img##*:}" ]]; then echo "   ✓  $img (al día)"
    else echo "   ↑  $img → ${newest}"; fi
  done <<< "$list"
  (( list_rc )) && warn "the list above is incomplete (the reason is above)"
  # supercronic lives in the default backend's image, scheduler present or not (OS18: the joints stay, inert).
  local sc_cur="" sc_new
  if slot_is_oliva_default backend; then
    sc_cur="$(supercronic_version backend/Dockerfile)"
    [[ -n "$sc_cur" ]] || warn "could not read SUPERCRONIC_VERSION from backend/Dockerfile"
  fi
  if [[ -n "$sc_cur" ]]; then
    sc_new="$(curl -fsS https://api.github.com/repos/aptible/supercronic/releases/latest 2>/dev/null | jq -r .tag_name || true)"
    echo "   $( [[ "$sc_cur" == "$sc_new" ]] && echo '✓ ' || echo '↑ ') supercronic $sc_cur → ${sc_new:-?}"
  fi
  echo
  echo "   Ojo: 'más nueva con la misma forma' puede ser un major (node 20→25) o no-LTS."
  echo "   Decidir con la tabla de EOL de abajo. FrankenPHP: tras subirlo, verify.sh [mercure] es obligatorio."
}

report_eol() {
  echo "## Ciclos de vida (EOL)"
  local php node pg rabbit sf
  # `|| true` on each: a parse that finds nothing must not end the report silently under set -e (it did,
  # right after this header, in a custom app); what Oliva should have read and could not is said. An absent slot's
  # runtime is not reported (B5): its SKIP says so.
  if php_backend; then
    php="$(backend_base_image | grep -oE 'php[0-9]+\.[0-9]+' | sed -n 1p | sed 's/php//' || true)"
    sf="$(jq -r '.extra.symfony.require // empty' backend/composer.json 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' || true)"
    if [[ -n "$php" ]]; then eol_line php "$php"; else warn "EOL: could not read PHP's version from backend/Dockerfile's FROM"; fi
    if [[ -n "$sf" ]]; then eol_line symfony "$sf"; else warn "EOL: could not read extra.symfony.require from backend/composer.json"; fi
  else
    echo "   php, symfony: $(skip_php)"
  fi
  if dep_absent frontend; then echo "   nodejs: SKIP (frontend absent)"
  else
    node="$(frontend_base_image 2>/dev/null | grep -oE ':[0-9]+' | tr -d ':' || true)"
    if [[ -n "$node" ]]; then eol_line nodejs "$node"
    elif slot_is_oliva_default frontend; then warn "EOL: could not read Node's version from frontend/Dockerfile's FROM"; fi
  fi
  if dep_absent database; then echo "   postgresql: SKIP (database absent)"
  else
    pg="$(grep -oE '^POSTGRES_VERSION=[0-9]+' .env.example | cut -d= -f2 || true)"
    if [[ -n "$pg" ]]; then eol_line postgresql "$pg"; else warn "EOL: could not read POSTGRES_VERSION from .env.example"; fi
  fi
  # The last line of this function is an if, not `[[ … ]] && …`: with the value empty that returned 1 and ended
  # `report` here under set -e (measured with the queue absent, B5).
  if dep_absent queue; then echo "   rabbitmq: SKIP (queue absent)"
  else
    rabbit="$(grep -hoE 'rabbitmq:[0-9]+' compose/queue/base.yml 2>/dev/null | cut -d: -f2 | sed -n 1p || true)"
    if [[ -n "$rabbit" ]]; then eol_line rabbitmq "$rabbit"; else warn "EOL: could not read RabbitMQ's version from compose/queue/base.yml"; fi
  fi
  return 0
}

report_composer() {
  echo "## Composer (dependencias directas desactualizadas)"
  php_backend || { echo "   $(skip_php)"; return 0; }
  run_composer outdated "$IGNORE_EXT" --direct --locked --format=json 2>/dev/null \
    | jq -r '.locked[]? | "   \(if ."latest-status"=="semver-safe-update" then "↑ " else "⇑ " end) \(.name) \(.version) → \(.latest)\(if ."latest-status"=="semver-safe-update" then "" else "  (fuera del rango: major/manual)" end)"' \
    || warn "composer outdated falló"
  echo "   (↑ = lo sube \`deps.sh update\` · ⇑ = cambiar el constraint a mano)"
  echo
  echo "## Composer audit (CVEs)"
  run_composer audit --locked 2>&1 | sed 's/^/   /' || true
}

report_yarn() {
  echo "## Frontend (yarn)"
  dep_absent frontend && { echo "   SKIP (frontend absent)"; return 0; }
  [[ -f frontend/yarn.lock ]] || { echo "   ⛔ no hay frontend/yarn.lock versionado: las builds no son reproducibles"; return; }
  docker run --rm -e HOME=/tmp -v "$PWD/frontend:/src:ro" "$(frontend_base_image)" sh -c '
    mkdir /tmp/w && cp /src/package.json /src/yarn.lock /tmp/w && cd /tmp/w &&
    yarn install --frozen-lockfile --ignore-scripts --silent >/dev/null 2>&1 &&
    yarn outdated 2>/dev/null | sed -n "/^Package/,\$p"; echo; yarn audit --summary 2>/dev/null | tail -2
  ' | sed 's/^/   /' || warn "yarn outdated falló"
}

report_actions() {
  echo "## GitHub Actions"
  local uses repo ver latest
  grep -hoE 'uses: *[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+@v[0-9.]+' .github/workflows/*.yml 2>/dev/null | sed 's/uses: *//' | sort -u \
  | while read -r uses; do
      repo="${uses%@*}"; ver="${uses#*@}"
      latest="$(curl -fsS "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null | jq -r .tag_name || true)"
      if [[ -z "$latest" || "$latest" == null ]]; then echo "   $uses → ?"
      elif [[ "${latest%%.*}" == "${ver%%.*}" ]]; then echo "   ✓  $uses (último: $latest)"
      else echo "   ↑  $uses → $latest"; fi
    done
}

# Trivy sobre cada imagen base fijada. HIGH/CRITICAL con fix disponible (--ignore-unfixed):
# lo accionable, sin ruido de CVEs que no se pueden resolver hasta que el upstream rebuildee.
# Esta es la capa que composer/yarn audit NO ven: SO + binarios DENTRO de la imagen (OpenSSL
# del postgres, el binario de Caddy en FrankenPHP, …). Escanea el REF BASE, no la imagen prod
# buildeada: ahí viven casi todos los CVEs de imagen y no hace falta buildear nada. Trivy corre
# como contenedor pinneado; su DB y las capas escaneadas se cachean en un volumen de tooling
# (mismo criterio que oliva-tools/composer de lib.sh). Devuelve != 0 si alguna imagen tiene findings.
scan_images() {
  command -v docker >/dev/null 2>&1 || { warn "docker no disponible: scan de imágenes salteado"; return 0; }
  # .trivyignore (CVEs aceptados/infixables) vive en el repo pero Trivy corre en un
  # contenedor: hay que montarlo y apuntarlo con --ignorefile, no lo toma del host solo.
  local img rc=0 ignore_mount=() ignore_flag=()
  if [[ -f .trivyignore ]]; then
    ignore_mount=(-v "$PWD/.trivyignore:/tmp/.trivyignore:ro")
    ignore_flag=(--ignorefile /tmp/.trivyignore)
  fi
  local out status kind sock=() layer_rc=0 layer base base_rc=0 abs
  # Captured, not read through `< <(…)`: a process substitution drops its exit status, and a base list that could
  # not be built must make the scan red (B5).
  base="$(base_images)" || base_rc=1
  abs="$(absent_image_slots)"; [[ -n "$abs" ]] && echo "   SKIP  absent: $abs (their images are not scanned)"
  layer="$(layer_scan_list)" || layer_rc=1
  while IFS=$'\t' read -r kind img; do
    [[ -z "$img" ]] && continue
    # A built image of the layer lives in this machine's daemon only: Trivy reads it through the socket.
    sock=(); [[ "$kind" == built ]] && sock=(-v /var/run/docker.sock:/var/run/docker.sock)
    echo "   • $img$( [[ "$kind" == base ]] || echo "  (the app's layer, $kind)")"
    # Capturamos salida + estado SIN pipe directo: con set -e + pipefail, `trivy ... | sed`
    # saldría != 0 en la 1ª imagen con findings (--exit-code 1) y abortaría el loop. El
    # `|| status=$?` neutraliza eso y deja seguir con las demás imágenes.
    status=0
    out="$(docker run --rm -v oliva-tools-trivy-cache:/root/.cache/ "${ignore_mount[@]}" "${sock[@]}" \
      "aquasec/trivy:${TRIVY_VERSION}" image \
      --severity HIGH,CRITICAL --ignore-unfixed --no-progress --quiet \
      "${ignore_flag[@]}" --exit-code 1 "$img" 2>&1)" || status=$?
    printf '%s\n' "$out" | sed 's/^/     /'
    if (( status != 0 )); then rc=1; fi
    # One line per image for the closing summary of `audit` (see audit_summary):
    # image, HIGH, CRITICAL, then the ids. Goes nowhere unless `audit` asked for it.
    if [[ -n "${AUDIT_IMG_RECORD:-}" ]]; then
      printf '%s\t%s\t%s\t%s\n' "$img" \
        "$(printf '%s\n' "$out" | grep -oE 'HIGH: [0-9]+' | awk '{n+=$2} END{print n+0}')" \
        "$(printf '%s\n' "$out" | grep -oE 'CRITICAL: [0-9]+' | awk '{n+=$2} END{print n+0}')" \
        "$(printf '%s\n' "$out" | grep -oE '(CVE-[0-9]+-[0-9]+|GHSA(-[a-z0-9]{4}){3})' | sort -u | tr '\n' ' ')" \
        >> "$AUDIT_IMG_RECORD"
    fi
  done < <([[ -n "$base" ]] && sed 's/^/base\t/' <<< "$base"; [[ -n "$layer" ]] && printf '%s\n' "$layer")
  (( base_rc )) && { rc=1; warn "the base images above are not all of this app's (the reason is above)"; }
  (( layer_rc )) && rc=1
  return $rc
}

report_trivy() {
  echo "## Imágenes base — CVEs (Trivy ${TRIVY_VERSION}, HIGH/CRITICAL con fix)"
  scan_images || true   # en el reporte es informativo; el exit code lo maneja `audit`
  echo "   (pin de Trivy: bumpearlo en el ciclo como cualquier imagen base)"
}

# ── runtime (PHP / FrankenPHP) ─────────────────────────────────────────────────────
# La capa que NI composer/yarn audit NI Trivy ven: el runtime compilado del source dentro
# de la imagen base. PHP y el binario de FrankenPHP salen compilados (no como paquetes),
# así que Trivy no los matchea contra ninguna CVE DB — probado: no detectó PHP2Shell. Esta
# capa avisa cuando el upstream ya publicó un patch más nuevo (no es ni pretende ser detección
# de lo no publicado — eso no existe). Una fuente autoritativa por runtime, no advisory-matching:
#   - PHP: php.net lista cada release de la rama; chequeo DURO = ¿hay un patch más nuevo?
#   - FrankenPHP: releases de GitHub; chequeo BLANDO (solo frescura, avisa sin fallar el audit) —
#     su módulo Go sale pseudo-versionado (v0.0.0-…) y no se matchea con advisories con confianza.
#
# El dato sale del tag del FROM (dunglas/frankenphp:<franken>-php<php>), que es el punto
# SENSIBLE: si no se puede confiar en el parseo, NO se reporta "al día" (eso sería un falso
# verde, peor que no tener la capa). Cada guarda que no puede verificar AVISA y se saltea.
# RUNTIME_UNCHECKED=1 when the PHP check could not verify (each skip below): the summary then says so instead
# of "ok", which it used to print for a layer that never ran (P2, measured with an unreadable FROM).
RUNTIME_UNCHECKED=0
check_runtime() {
  local rc=0 ref tag
  ref="$(backend_base_image 2>/dev/null || true)"
  # C1 — ¿es la imagen frankenphp? Si un fork cambió la base, el parseo "phpX.Y.Z" no aplica.
  if [[ -z "$ref" || "$ref" != *frankenphp* ]]; then
    warn "runtime: la imagen base del backend no es frankenphp (ref: '${ref:-vacío}') — capa de runtime salteada"
    RUNTIME_UNCHECKED=1; return 0
  fi
  tag="${ref##*:}"                      # 1.13.2-php8.3.36
  check_php_runtime "$tag" || rc=1      # DURO: puede poner rc=1
  check_frankenphp_runtime "$tag" || true   # BLANDO: nunca cambia rc
  return $rc
}

# DURO: 1 si hay un patch de PHP más nuevo en la misma rama. Doble verificación contra falso
# verde — la versión pinneada TIENE que figurar en php.net para esa rama; si no, el parseo o
# la rama están mal → avisa y saltea (no reporta "al día").
check_php_runtime() {
  local tag="$1" php branch body versions newer v tags vdate
  # C2 — extraer X.Y.Z de "…-phpX.Y.Z". Regex estricto: 3 componentes numéricos.
  php="$(grep -oE 'php[0-9]+\.[0-9]+\.[0-9]+' <<<"$tag" | sed -n 1p | sed 's/^php//' || true)"
  if [[ -z "$php" ]]; then
    warn "runtime PHP: no pude extraer la versión de PHP del tag '$tag' (¿cambió el formato del FROM?) — salteado"
    RUNTIME_UNCHECKED=1; return 0
  fi
  branch="${php%.*}"                    # 8.3.36 → 8.3
  body="$(curl -fsS "https://www.php.net/releases/?json&version=${branch}&max=100" 2>/dev/null || true)"
  if [[ -z "$body" ]] || ! jq -e . >/dev/null 2>&1 <<<"$body"; then
    warn "runtime PHP: no pude consultar php.net para la rama $branch (¿red?) — salteado (NO es 'al día')"
    RUNTIME_UNCHECKED=1; return 0
  fi
  # Solo versiones de ESTA rama (defensa extra aunque la API ya filtra), ordenadas ascendente.
  versions="$(jq -r 'keys_unsorted[]' <<<"$body" | grep -E "^${branch//./\\.}\.[0-9]+$" | sort -V || true)"
  # C3 — la versión pinneada DEBE estar en la lista; si no, no confío en la comparación.
  if ! grep -qxF "$php" <<<"$versions"; then
    warn "runtime PHP: la versión pinneada $php no figura en php.net/${branch} (¿parseo erróneo o rama EOL?) — salteado (NO es 'al día')"
    RUNTIME_UNCHECKED=1; return 0
  fi
  # Lo posterior al pin en orden de versión = los patches más nuevos de la rama.
  newer="$(awk -v pin="$php" 'found; $0==pin{found=1}' <<<"$versions")"
  if [[ -z "$newer" ]]; then
    echo "   ✓  PHP $php: al día en la rama $branch"
    return 0
  fi
  echo "   ⛔ PHP $php: hay patch(es) más nuevo(s) en la rama $branch — bumpear la imagen frankenphp del FROM:"
  while read -r v; do
    [[ -z "$v" ]] && continue
    tags="$(jq -r --arg v "$v" '.[$v].tags // [] | join(",")' <<<"$body" 2>/dev/null || true)"
    vdate="$(jq -r --arg v "$v" '.[$v].date // "?"' <<<"$body" 2>/dev/null || true)"
    echo "        → PHP $v (${vdate:-?}${tags:+, $tags})"
  done <<<"$newer"
  return 1
}

# BLANDO: solo frescura contra el último release de GitHub; NUNCA cambia el rc del audit.
# No matchea advisories (el módulo Go sale pseudo-versionado). GitHub 301-redirige
# dunglas/frankenphp (el repo se movió) → curl -L es obligatorio o vuelve null.
check_frankenphp_runtime() {
  local tag="$1" cur latest newest
  cur="$(grep -oE '^[0-9]+\.[0-9]+\.[0-9]+' <<<"$tag" | sed -n 1p || true)"
  if [[ -z "$cur" ]]; then
    warn "runtime FrankenPHP: no pude extraer la versión del tag '$tag' — salteado"
    return 0
  fi
  latest="$(curl -fsSL "https://api.github.com/repos/dunglas/frankenphp/releases/latest" 2>/dev/null \
            | jq -r '.tag_name // empty' 2>/dev/null | sed 's/^v//' || true)"
  if [[ -z "$latest" ]]; then
    warn "runtime FrankenPHP: no pude consultar los releases de GitHub — salteado"
    return 0
  fi
  newest="$(printf '%s\n%s\n' "$cur" "$latest" | sort -V | tail -1)"
  if [[ "$cur" == "$latest" || "$newest" == "$cur" ]]; then
    echo "   ✓  FrankenPHP $cur: al día (último release $latest)"
  else
    echo "   ⚠️  FrankenPHP $cur → $latest disponible (solo frescura, no es un advisory; flag menor)"
  fi
  return 0
}

report_runtime() {
  echo "## Runtime PHP / FrankenPHP (compilados del source — invisibles a Trivy)"
  php_backend || { echo "   $(skip_php)"; return 0; }
  check_runtime || true   # en el reporte es informativo; el exit code lo maneja `audit`
}

cmd_report() {
  echo "# Reporte de dependencias — $(basename "$PWD") (Oliva $(local_oliva_version)) — $(date +%F)"
  echo
  report_eol; echo
  report_images; echo
  report_composer; echo
  report_yarn; echo
  report_actions; echo
  report_trivy; echo
  report_runtime
}

# ── audit ────────────────────────────────────────────────────────────────────────
# Solo CVEs, a demanda, fuera del ciclo de 45 días. Una fuente por capa: composer audit
# (paquetes PHP), yarn audit (paquetes JS), Trivy (SO + binarios de las imágenes base) y
# runtime (PHP/FrankenPHP compilados del source, que Trivy no ve — ver check_runtime).
# Siempre deja la fecha en AUDIT_STATE (lo que mira `due`): el estado es "cuándo corriste
# audit", no "quedó limpio" — los CVEs encontrados ya los viste en la salida.
cmd_audit() {
  local rc=0 tmp composer_rc=0 yarn_rc=0 images_rc=0 runtime_rc=0 php=1 fe=1
  php_backend || php=0
  dep_absent frontend && fe=0
  tmp="$(mktemp -d)"
  echo "# Audit de seguridad — $(basename "$PWD") (Oliva $(local_oliva_version)) — $(date +%F)"
  echo
  echo "## Composer (CVEs)"
  if (( php )); then
    run_composer audit --locked 2>&1 | tee "$tmp/composer" || { composer_rc=1; warn "composer audit reporta CVEs"; }
  else
    echo "   $(skip_php)"
  fi
  echo
  echo "## Frontend (yarn audit)"
  if (( fe )); then
    run_yarn audit 2>&1 | tee "$tmp/yarn" || { yarn_rc=1; warn "yarn audit reporta CVEs"; }
  else
    echo "   SKIP (frontend absent)"
  fi
  echo
  echo "## Imágenes base (Trivy ${TRIVY_VERSION}, HIGH/CRITICAL con fix)"
  AUDIT_IMG_RECORD="$tmp/images" scan_images || { images_rc=1; warn "Trivy reporta CVEs en imágenes base"; }
  echo
  echo "## Runtime PHP / FrankenPHP (compilados del source — invisibles a Trivy)"
  if (( php )); then
    check_runtime || { runtime_rc=1; warn "runtime: PHP está atrás en su rama (ver arriba)"; }
  else
    echo "   $(skip_php)"
  fi
  rc=$(( composer_rc | yarn_rc | images_rc | runtime_rc ))

  echo
  audit_summary "$tmp" "$composer_rc" "$yarn_rc" "$runtime_rc" "$php" "$fe"

  mkdir -p "$(dirname "$AUDIT_STATE")"
  date +%F > "$AUDIT_STATE"
  rm -rf "$tmp"
  echo
  if (( rc == 0 )); then
    info "audit limpio. Fecha guardada en $AUDIT_STATE."
  else
    warn "audit encontró CVEs (resumen arriba). Fecha guardada en $AUDIT_STATE."
  fi
  return $rc
}

# The closing table of `audit` (friction log T9: the answer used to be a thousand lines
# and one verdict). Per layer: how many findings, how many are NEW since the last audit
# in this checkout, and the next command. The ids of each run are kept in
# .oliva/audit-findings (gitignored, like audit-state) so the next one can tell what moved.
audit_summary() {
  local tmp="$1" composer_rc="$2" yarn_rc="$3" runtime_rc="$4" php="${5:-1}" fe="${6:-1}"
  local prev="${AUDIT_STATE%/*}/audit-findings" cur="$1/findings" first=0 n img high crit ids
  [[ -f "$prev" ]] || first=1
  : > "$cur"

  # new_in <layer> <ids...> → how many of those ids were not in the previous run
  record() { local layer="$1"; shift; local id; for id in "$@"; do echo "$layer $id" >> "$cur"; done; }
  new_in() {
    local layer="$1"
    if (( first )); then echo "-"; return; fi
    grep -F "$layer " "$cur" | sort -u | comm -23 - <(sort -u "$prev") | wc -l | tr -d ' '
  }
  row() { printf '   %-38s %-28s %-6s %s\n' "$1" "$2" "$3" "$4"; }

  echo "## Summary"
  row "layer" "findings" "new" "next"

  mapfile -t ids < <(grep -oE 'PKSA(-[a-z0-9]{4}){3}' "$tmp/composer" 2>/dev/null | sort -u)
  record composer "${ids[@]}"
  if (( ! php )); then
    row "composer" "$(skip_php)" "" ""
  elif (( ${#ids[@]} )); then
    row "composer" "${#ids[@]} advisories" "$(new_in composer)" "scripts/oliva/deps.sh update (what remains needs a constraint change)"
  elif (( composer_rc )); then
    row "composer" "failed, see above" "?" "rerun; the audit could not read the advisories"
  else
    row "composer" "0" "$(new_in composer)" ""
  fi

  # `|| true`: with no such line (yarn audit failed, no network) grep's 1 under pipefail ended the summary
  # here silently, before the images, the runtime and the saved state (P2, found by tests/deps-slot.sh).
  n="$(grep -oE '^[0-9]+ vulnerabilities found' "$tmp/yarn" 2>/dev/null | awk '!f {print $1; f = 1}' || true)"
  if (( ! fe )); then
    row "yarn" "SKIP (frontend absent)" "" ""
  elif [[ -z "$n" ]]; then
    row "yarn" "$( (( yarn_rc )) && echo 'failed, see above' || echo '0')" "" ""
  else
    row "yarn" "$n" "" "$( (( n > 0 )) && echo 'scripts/oliva/deps.sh update')"
  fi

  if [[ -f "$tmp/images" ]]; then
    while IFS=$'\t' read -r img high crit ids; do
      # shellcheck disable=SC2086  # the ids are a space-separated list on purpose
      record "$img" $ids
      if (( high + crit > 0 )); then
        row "$img" "$(( high + crit )) (HIGH $high, CRITICAL $crit)" "$(new_in "$img")" "scripts/oliva/deps.sh report: a newer tag? if none, it waits on upstream"
      else
        row "$img" "0" "$(new_in "$img")" ""
      fi
    done < "$tmp/images"
  fi

  if (( ! php )); then
    row "runtime (PHP)" "$(skip_php)" "" ""
  else
    if (( runtime_rc )); then row "runtime (PHP)" "behind its branch" "" "bump the FROM in backend/Dockerfile"
    elif (( RUNTIME_UNCHECKED )); then row "runtime (PHP)" "not checked, see above" "?" "the reason is the warning above"
    else row "runtime (PHP)" "ok" "" ""; fi
  fi
  (( first )) && echo "   (new: no earlier audit recorded in this checkout to compare with)"

  mkdir -p "$(dirname "$prev")"
  sort -u "$cur" > "$prev"
}

# supercronic_version <Dockerfile>: the version its `ENV SUPERCRONIC_VERSION=` line pins, or nothing. Anchored on
# the instruction: until 1.15.1 it took the first line that merely contained the name, and a comment mentioning it
# (the X50 one did, measured) became the "version" the report compared, with no warning (it warns only on empty).
supercronic_version() { awk -F= '/^ENV SUPERCRONIC_VERSION=/ {print $2; exit}' "$1" 2>/dev/null || true; }

# Solo las imágenes base (lo usa el CI). No toca paquetes ni el state file.
cmd_scan_images() {
  echo "# Scan de imágenes base — Trivy ${TRIVY_VERSION} (HIGH/CRITICAL con fix)"
  scan_images
}

# ── update ─────────────────────────────────────────────────────────────────────
# lock_diff_summary <before> <after>: one line per package whose version changed, appeared or left,
# from two "name version" lists. Neither list needs any order: it used `join`, which needs both sorted
# by its own key, while `sort` under a UTF-8 locale ignores punctuation (symfony/cache-contracts sorted
# before symfony/cache). join only checks the order when a line has no pair, so it held until an update
# removed a package (2026-12-17, myclabs/deep-copy): then join failed, and under set -e the update died
# after the lock was written, before verify, with nothing committed and no word of what to do.
# ⇑ MAJOR: los techos frenan majors de las deps DIRECTAS; una transitiva puede saltar si la
# directa declara compatibilidad (orm acepta dbal ^3 || ^4). Mirar el changelog antes de mergear.
# En 0.x el "major" es el minor (semver de composer: ^0.4 = 0.4.*).
lock_diff_summary() {
  LC_ALL=C awk '
    function major(v,  p) { sub(/^v/, "", v); split(v, p, "."); return p[1] == "0" ? p[1] "." p[2] : p[1] }
    NR == FNR { b[$1] = $2; next }
    { a[$1] = $2 }
    END {
      for (n in a)
        if (!(n in b)) print "- " n ": (nuevo) → " a[n]
        else if (b[n] != a[n]) print "- " n ": " b[n] " → " a[n] (major(b[n]) != major(a[n]) ? "  ⇑ MAJOR" : "")
      for (n in b) if (!(n in a)) print "- " n ": " b[n] " → (eliminado)"
    }' "$1" "$2" | LC_ALL=C sort
}

cmd_update() {
  require_clean_tree
  local branch before after php=1 fe=1 summary="" files=()
  php_backend || php=0
  dep_absent frontend && fe=0
  (( php )) && require_bounded_constraints
  branch="chore/deps-$(date +%F)"
  git switch -c "$branch"
  before="$(mktemp)"; after="$(mktemp)"
  if (( php )); then
    composer_lock_versions HEAD > "$before"
    info "composer update (dentro de los rangos de composer.json)"
    run_composer update "$IGNORE_EXT" --no-install --no-scripts --with-all-dependencies
  else
    info "composer: $(skip_php)"
  fi
  if (( fe )); then
    info "yarn upgrade (dentro de los rangos de package.json)"
    run_yarn upgrade
  else
    info "yarn: SKIP (frontend absent)"
  fi

  if git diff --quiet; then
    info "nada para actualizar dentro de los rangos. Volviendo a la rama anterior."
    git switch -; git branch -d "$branch"; return 0
  fi

  if (( php )); then
    ( cd backend && jq -r '(.packages + ."packages-dev")[] | "\(.name) \(.version)"' composer.lock | sort ) > "$after"
    summary="$(lock_diff_summary "$before" "$after")"
    echo "$summary"
    info "audit"
    run_composer audit --locked || warn "composer audit reporta CVEs: revisar antes de mergear"
  fi

  info "verify (rebuild del stack dev con las nuevas versiones)"
  if ! scripts/oliva/verify.sh; then
    warn "verify FALLÓ. Los cambios quedan SIN commitear en $branch para inspeccionar."
    warn "Para descartar: git checkout -- . && git switch - && git branch -D $branch"
    exit 1
  fi

  # Only what exists: in a custom app `git add backend/composer.json` failed after verify, under set -e.
  (( php )) && files+=(backend/composer.json backend/composer.lock)
  (( fe )) && files+=(frontend/package.json frontend/yarn.lock)
  git add -- "${files[@]}"
  git commit -q -F - <<EOF
chore(deps): update dependencies within constraints ($(date +%F))

Composer packages changed:
$( (( php )) && echo "${summary:-- (sin cambios en composer.lock)}" || echo "- $(skip_php)" )

Frontend: $( (( fe )) && echo "yarn upgrade within package.json ranges (see yarn.lock diff)." || echo "SKIP (frontend absent).")
Verified with scripts/oliva/verify.sh.
EOF
  prune_build_leftovers
  info "commit hecho en $branch. Si está bien: git switch main && git merge --no-ff $branch"
  rm -f "$before" "$after"
}

# Dispatcher solo al EJECUTAR el script; al sourcearlo (tests) no corre, para poder
# llamar las funciones de runtime con tags fabricados sin disparar un subcomando.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  case "${1:-}" in
    due)         cmd_due ;;
    report)      deps_marker_ok; cmd_report ;;
    update)      deps_marker_ok; cmd_update ;;
    audit)       deps_marker_ok; cmd_audit ;;
    scan-images) deps_marker_ok; cmd_scan_images ;;
    *) sed -n '3,18p' "$0"; exit 1 ;;
  esac
fi
