# shellcheck shell=bash
# Sourced by Oliva's tests (a project path: never in an app). Two rules every test that takes a work
# directory follows, after a run on a reused directory committed into this checkout (X47):
#
#   WORK="$(oliva_test_workdir "${1:-}")" || exit 2
#     A new directory, or an empty one, outside any git work tree. A reused directory made a clone
#     fail, the app's directory came back empty, and `git -C "" commit -a` / `cd ""` ran here.
#
#   oliva_test_guard_src "$SRC"      (a test with its own EXIT trap calls oliva_test_src_check "$r" at its end)
#     On exit, red when HEAD, a branch or tag, or the set of untracked files of the checkout the test
#     runs from changed while it ran, naming what changed and how to put it back.

oliva_test_workdir() {
  local d="${1:-}"
  if [[ -z "$d" ]]; then mktemp -d; return; fi
  if [[ -e "$d" && ! -d "$d" ]]; then echo "!! work dir $d exists and is not a directory" >&2; return 1; fi
  if [[ -d "$d" && -n "$(ls -A -- "$d")" ]]; then
    echo "!! work dir $d is not empty: a test never reuses one (a clone into it fails, and what the test does next lands elsewhere). Give a new path, or empty it first." >&2
    return 1
  fi
  local p="$d"
  while [[ ! -d "$p" ]]; do p="$(dirname -- "$p")"; done   # its nearest existing ancestor: nothing is created before the check
  if git -C "$p" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "!! work dir $d is inside a git work tree ($(git -C "$p" rev-parse --show-toplevel)): an empty path in the test would act on that repository. Use a path outside it (the default is mktemp -d)." >&2
    return 1
  fi
  mkdir -p -- "$d" || return 1
  cd -- "$d" && pwd -P
}

_ot_snapshot() {   # _ot_snapshot <repo>: what a test must never change there
  echo "HEAD $(git -C "$1" rev-parse HEAD 2>/dev/null)"
  git -C "$1" symbolic-ref -q HEAD 2>/dev/null | sed 's/^/on /'
  git -C "$1" for-each-ref --format='ref %(refname) %(objectname)' refs/heads refs/tags 2>/dev/null
  git -C "$1" ls-files --others --exclude-standard 2>/dev/null | sed 's/^/untracked /'
}

oliva_test_guard_src() {
  OT_SRC="$1"
  OT_SNAP="$(_ot_snapshot "$OT_SRC")"
  trap oliva_test_src_check EXIT
}

oliva_test_src_check() {   # [rc]: from a test's own EXIT trap, pass the status it saw first ('r=$?; cleanup; oliva_test_src_check "$r"')
  local rc="${1:-$?}" now diff
  [[ -n "${OT_SRC:-}" ]] || return "$rc"
  now="$(_ot_snapshot "$OT_SRC")"
  [[ "$now" == "$OT_SNAP" ]] && return "$rc"
  diff="$(diff <(echo "$OT_SNAP") <(echo "$now") | sed -n 's/^</   before:/p; s/^>/   now:   /p')"
  {
    echo
    echo "!! THIS TEST CHANGED THE CHECKOUT IT RUNS FROM ($OT_SRC):"
    echo "$diff"
    echo "   Put it back by hand: git reset --mixed <the HEAD before> (keeps your files), git branch -D <the new branches>,"
    echo "   rm the new untracked files; then find the step that ran here (an empty directory variable: cd \"\" or git -C \"\")."
  } >&2
  OT_SRC=""
  exit 1
}
