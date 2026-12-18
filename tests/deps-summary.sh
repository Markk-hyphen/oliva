#!/usr/bin/env bash
#
# deps.sh update's summary of what the lock changed (lock_diff_summary). Fast and offline: deps.sh is
# sourced (its dispatcher does not run), fed two "name version" lists.
#
#   tests/deps-summary.sh
#
# The case that broke it (2026-12-17): `join` needs both lists sorted by its key, `sort` under a UTF-8
# locale puts symfony/cache-contracts before symfony/cache, and join only checks the order when a line
# has no pair: an update that removed a package died under set -e, before verify, with nothing committed.
# S0 proves the fixture reproduces that failure with the old pipeline, so S1-S6 test the case that broke.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT

# Both lists sorted as deps.sh writes them (plain `sort`, the caller's locale), under a UTF-8 locale.
# C.UTF-8 sorts by code point (the old pipeline held there): S0 needs a locale that collates.
UTF8=1
if locale -a 2>/dev/null | grep -qiE '^en_US\.utf-?8$'; then export LC_ALL=en_US.UTF-8
else UTF8=0; export LC_ALL=C.UTF-8; fi
printf '%s\n' 'myclabs/deep-copy 1.14.0' 'symfony/cache v7.4.24' 'symfony/cache-contracts v3.6.0' \
  'doctrine/dbal 3.10.0' 'acme/zero 0.4.2' 'acme/same 1.0.0' | sort > "$T/before"
printf '%s\n' 'symfony/cache v7.4.27' 'symfony/cache-contracts v3.6.0' 'doctrine/dbal 4.0.1' \
  'acme/zero 0.5.0' 'acme/same 1.0.0' 'acme/new 2.1.0' | sort > "$T/after"

echo "== S0 the fixture reproduces the old failure (join, under $LC_ALL)"
if (( ! UTF8 )); then
  echo "   SKIP  S0 no en_US.UTF-8 locale here: the old failure cannot be reproduced (S1-S8 still run)"
elif join -a2 -e '(nuevo)' -o '0,1.2,2.2' "$T/before" "$T/after" >/dev/null 2>"$T/join.err"; then
  bad "S0 the old join pipeline passed on this fixture: it does not test the case that broke"
else
  grep -q 'not sorted\|not in sorted order' "$T/join.err" && ok "S0 old join fails: $(head -1 "$T/join.err")" \
    || bad "S0 old join failed for another reason: $(cat "$T/join.err")"
fi

out="$(cd "$SRC" && bash -c 'set -euo pipefail; source scripts/oliva/deps.sh; lock_diff_summary "$1" "$2"' _ "$T/before" "$T/after" 2>&1)"
rc=$?
echo "== the summary (rc=$rc)"; printf '%s\n' "$out" | sed 's/^/      /'
expect() { if grep -qxF -- "$2" <<<"$out"; then ok "$1"; else bad "$1: missing line «$2»"; fi; }
[[ $rc -eq 0 ]] && ok "S1 exits 0 under set -euo pipefail" || bad "S1 exit $rc"
expect "S2 changed version, the prefix pair" '- symfony/cache: v7.4.24 → v7.4.27'
expect "S3 removed package" '- myclabs/deep-copy: 1.14.0 → (eliminado)'
expect "S4 new package" '- acme/new: (nuevo) → 2.1.0'
expect "S5 major jump marked" '- doctrine/dbal: 3.10.0 → 4.0.1  ⇑ MAJOR'
expect "S5b 0.x minor counts as major" '- acme/zero: 0.4.2 → 0.5.0  ⇑ MAJOR'
if grep -qE 'acme/same|cache-contracts' <<<"$out"; then bad "S6 an unchanged package is listed"; else ok "S6 unchanged packages left out"; fi
[[ "$(wc -l <<<"$out")" -eq 5 ]] && ok "S7 exactly 5 lines" || bad "S7 $(wc -l <<<"$out") lines, expected 5"
[[ "$out" == "$(LC_ALL=C sort <<<"$out")" ]] && ok "S8 lines in a stable (C) order" || bad "S8 order is not C order"

echo
(( FAILS )) && { echo "deps-summary: $FAILS FAIL"; exit 1; }
echo "deps-summary: all PASS"
