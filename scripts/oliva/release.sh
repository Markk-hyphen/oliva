#!/usr/bin/env bash
#
# Publica una versión de Oliva. Solo en el repo de Oliva, sobre main.
#
#   scripts/oliva/release.sh 1.2.0
#
# Exige que docs/oliva/UPGRADING.md ya tenga la sección "## 1.2.0": las notas son lo
# que sync.sh le muestra a cada fork, así que no se publica sin escribirlas. Desde 1.5.0
# además valida que cada ítem de "Acción requerida" tenga su etiqueta [lugar(, guard: id)]
# y que el guard exista (lib/upgrade-guards.sh, lint_upgrade_actions).
# Since 1.7.0 it also refuses when `composer audit` reports advisories or when the full
# audit (`deps.sh audit`) is older than OLIVA_AUDIT_DUE_DAYS (7).
# Escribe OLIVA_VERSION, commitea y crea el tag anotado v1.2.0. NO pushea: imprime el comando.
# Since 1.7.0 the tag is NOT on main: it is on the `release` branch, which this script cuts
# (main minus the paths in project-paths.txt). Apps clone and sync from `release`.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$(dirname "$0")/../lib/upgrade-guards.sh"
require_repo_root

ver="${1:-}"
[[ "$ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "uso: scripts/oliva/release.sh X.Y.Z"
[[ "$(git branch --show-current)" == main ]] || die "las versiones salen de main."
require_clean_tree
version_lt "$(local_oliva_version)" "$ver" || die "$ver no es mayor que la actual ($(local_oliva_version))."
# Every sync engine released before 1.15.0 pipes UPGRADING.md into a reader that stops early: past the pipe's
# buffer, a recent git dies of SIGPIPE and their `sync.sh start` ends silently with 141 (X46, measured with git
# 2.56: 0/40 under 48 KB, 40/40 over 64 KB). The apps on those engines read this file to cross.
up_size="$(wc -c < docs/oliva/UPGRADING.md)"
(( up_size <= 49152 )) || die "docs/oliva/UPGRADING.md is $(( up_size / 1024 )) KB, over 48 KB: the sync engines before 1.15.0 die on it with a recent git (X46). Move the oldest sections, unchanged, to the top of docs/oliva/UPGRADING-archive.md (newest first, like this file)."
grep -qE "^## ${ver//./\\.}( |$)" docs/oliva/UPGRADING.md \
  || die "falta la sección '## $ver' en docs/oliva/UPGRADING.md (qué cambia y qué tiene que hacer cada fork)."
lint_upgrade_actions "$ver" \
  || die "etiquetas de 'Acción requerida' inválidas en '## $ver' (formato: cabecera de docs/oliva/UPGRADING.md)."
git rev-parse -q --verify "refs/tags/v$ver" >/dev/null && die "el tag v$ver ya existe."

# A release does not go out on known advisories (friction log X7: 1.6.0 was published ten
# days after the 14 Symfony advisories it carried, because nothing here looked).
# Two checks, on purpose different:
#   - composer audit, now: a red one always has a way out (`deps update`, or an accepted
#     advisory in composer.json → config.audit.ignore), so it blocks.
#   - the full audit (images, runtime): it must be RECENT, not clean. Base images carry
#     findings with no release to move to yet; demanding zero would block every release.
audit_state=".oliva/audit-state"; audit_max="${OLIVA_AUDIT_DUE_DAYS:-7}"
[[ -f "$audit_state" ]] \
  || die "the full audit never ran in this checkout. Run: scripts/oliva/deps.sh audit"
audit_days=$(( ( $(date +%s) - $(date -d "$(awk '{print $1; exit}' "$audit_state")" +%s) ) / 86400 ))
(( audit_days < audit_max )) \
  || die "the last full audit is $audit_days days old (limit: $audit_max). Run: scripts/oliva/deps.sh audit"
info "composer audit (a release does not ship known advisories)"
run_composer audit --locked \
  || die "composer audit reports advisories. Fix: scripts/oliva/deps.sh update — or accept one explicitly in backend/composer.json (config.audit.ignore) and say why in UPGRADING.md."

# ── the cut ───────────────────────────────────────────────────────────────────────────
# `release` = main without Oliva's own project files. It is how EVERY app receives Oliva,
# so it fails closed: anything unexpected undoes the version commit and tags nothing.
cut_release() {
  local ver="$1" created=0 paths=() unmerged extra
  mapfile -t paths < <(project_paths)
  (( ${#paths[@]} )) || { echo "scripts/oliva/project-paths.txt is empty or missing"; return 1; }

  if git show-ref -q --verify refs/heads/release; then
    git switch -q release
  elif git show-ref -q --verify refs/remotes/origin/release; then
    git switch -q -c release origin/release
  else
    git switch -q -c release; created=1          # first cut: starts at main
  fi

  undo() {
    git merge --abort 2>/dev/null || git reset -q --hard
    git switch -q main
    (( created )) && git branch -q -D release
    return 0
  }

  # modify/delete conflicts on project paths are expected here: main keeps editing files
  # that release deleted. `rm -f` because files main ADDED since the last cut arrive staged,
  # and a plain `git rm` refuses those and aborts the whole command.
  git merge --no-ff --no-commit main >/dev/null 2>&1 || true
  git rm -rfq --ignore-unmatch -- "${paths[@]}"

  unmerged="$(git diff --name-only --diff-filter=U)"
  if [[ -n "$unmerged" ]]; then
    echo "the cut left conflicts outside project-paths.txt (release must never have changes of its own):"
    echo "$unmerged" | sed 's/^/   /'
    undo; return 1
  fi
  # release must equal main except for the project paths, exactly.
  extra="$(comm -3 <(git diff --cached --name-only main | sort) \
                   <(git ls-tree -r --name-only main -- "${paths[@]}" | sort))"
  if [[ -n "$extra" ]]; then
    echo "release would differ from main in paths that are not project paths (or keep a project path):"
    echo "$extra" | sed 's/^/   /'
    undo; return 1
  fi

  git commit -q -m "release: Oliva $ver"
  git tag -a "v$ver" -m "Oliva $ver"
  git switch -q main
}

printf '%s\n' "$ver" > OLIVA_VERSION
git add OLIVA_VERSION
git commit -q -m "release: Oliva $ver"
if ! cut_release "$ver"; then
  git reset -q --hard HEAD~1      # the version commit: the tree was clean and it is ours
  die "the release branch could not be cut. Nothing was tagged; main is back where it was."
fi
# Las acciones de la versión son para los forks: en el checkout de Oliva ya están hechas
# (las escribió quien publica). Sin esto, `doctor` de Oliva las listaría como pendientes.
mkdir -p "$(dirname "$OLIVA_ACK_FILE")" && echo "$ver" > "$OLIVA_ACK_FILE"
info "Oliva $ver lista. Publicar: git push origin main release v$ver"
info "Después, en cada app: scripts/oliva/sync.sh check"
