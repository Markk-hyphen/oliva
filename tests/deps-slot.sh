#!/usr/bin/env bash
#
# 1.14.2 P2 (runbook E-official-services-runbook.md): deps.sh by the backend's slot state, and the class
# "die inside $(…)" (a die there ends only the subshell). Fast and offline: apps cut like `release` and born
# with ./oliva init; the deps layers are called by sourcing deps.sh, never the network or Trivy. The full
# commands (report/audit/update in a custom app) were run by hand for P2 and are in the runbook's ledger.
#
#   tests/deps-slot.sh [workdir]      (default: a new mktemp -d; kept on failure)
#
# Needs docker only for D4 (it must stop BEFORE any docker run; docker is there to prove it would have run).
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
mkdir -p "$WORK"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
SKIP='SKIP (backend=custom: outside Oliva.s net)'

# app <name> [init flags]: this checkout's working tree, cut like release, born with ./oliva init.
app() {
  local dir="$WORK/$1"; shift
  git clone -q "$SRC" "$dir" || return 1
  ( cd "$SRC" && git diff HEAD --binary ) | ( cd "$dir" && git apply --whitespace=nowarn 2>/dev/null || true )
  ( cd "$SRC" && git ls-files --others --exclude-standard -z ) | ( cd "$SRC" && xargs -0 -r cp --parents -t "$dir" )
  ( cd "$dir" && git add -A && git commit -qm wt --allow-empty \
    && git rm -rq --ignore-unmatch $(grep -vE '^[[:space:]]*(#|$)' scripts/oliva/project-paths.txt) && git commit -qm cut \
    && ./oliva init "$(basename "$dir")" "$@" && git add -A && git commit -qm born --allow-empty ) >/dev/null 2>&1 || return 1
  echo "$dir"
}
# in <dir> <shell>: run <shell> with deps.sh sourced (its dispatcher does not run when sourced).
in_deps() { ( cd "$1" && bash -c "source scripts/oliva/deps.sh; $2" 2>&1 ); }

cust="$(app cust --backend=custom)" || { echo "could not birth the custom app"; exit 1; }
def="$(app def)" || { echo "could not birth the default app"; exit 1; }

echo "── D1 the PHP layers of deps.sh in a custom app"
out="$(in_deps "$cust" 'report_composer; report_runtime')"
check "report: composer and runtime say SKIP, once each" '[[ "$(grep -c "$SKIP" <<< "$out")" == 2 ]]'
out="$(in_deps "$cust" 'eol_line() { echo "EOL $1"; }; report_eol')"; rc=$?
check "report_eol runs to its end (it died silently after its header)" '(( rc == 0 )) && grep -q "EOL nodejs" <<< "$out"'
check "report_eol: php and symfony SKIP, not read" 'grep -q "php, symfony: $SKIP" <<< "$out" && ! grep -q "EOL php" <<< "$out"'
out="$(in_deps "$cust" 't=$(mktemp -d); : > $t/yarn; audit_summary $t 0 0 0 0; rm -rf $t')"
check "audit summary: composer and runtime rows say SKIP (runtime said ok)" '[[ "$(grep "$SKIP" <<< "$out" | grep -cE "^   (composer|runtime \(PHP\)) ")" == 2 ]] && ! grep -qE "runtime \(PHP\) +ok" <<< "$out"'
out="$(in_deps "$def" 'report_composer() { :; }; php_backend && echo DEFAULT-IS-PHP')"
check "control: a default app is a PHP backend" 'grep -q DEFAULT-IS-PHP <<< "$out"'

echo "── D2 the runtime row never says ok for a check that did not run"
out="$(in_deps "$def" 't=$(mktemp -d); : > $t/yarn; RUNTIME_UNCHECKED=1; audit_summary $t 0 0 0 1; rm -rf $t')"
check "unchecked → 'not checked, see above'" 'grep -qE "runtime \(PHP\) +not checked, see above" <<< "$out"'
out="$(in_deps "$def" 't=$(mktemp -d); : > $t/yarn; audit_summary $t 0 0 0 1; rm -rf $t')"
check "control: checked and current → ok" 'grep -qE "runtime \(PHP\) +ok" <<< "$out"'
( cd "$def" && sed -i 's/ AS frankenphp_upstream/ AS renamed_upstream/' backend/Dockerfile )
out="$(in_deps "$def" 'check_runtime >/dev/null 2>&1; echo "unchecked=$RUNTIME_UNCHECKED"')"
check "💥 an unreadable FROM marks the runtime unchecked" 'grep -q "unchecked=1" <<< "$out"'

echo "── D3 backend_base_image takes the stage named frankenphp_upstream, nothing else"
bbi() { printf '%s\n' "$@" > "$WORK/bbi/backend/Dockerfile"; ( cd "$WORK/bbi" && source "$SRC/scripts/oliva/lib.sh" && backend_base_image ); }
mkdir -p "$WORK/bbi/backend"
check "FROM a:1 AS frankenphp_upstream → a:1" '[[ "$(bbi "FROM a:1 AS frankenphp_upstream" "FROM frankenphp_upstream AS base")" == a:1 ]]'
check "flags and lowercase: from --platform=x a:2 as frankenphp_upstream → a:2" '[[ "$(bbi "from --platform=x a:2 as frankenphp_upstream")" == a:2 ]]'
check "💥 the stage renamed: empty, never \"frankenphp_upstream\" from a line that mentions it" '[[ -z "$(bbi "FROM a:1 AS other" "FROM frankenphp_upstream AS base")" ]]'
check "env-check's copy agrees" '[[ "$(cd "$WORK/bbi" && printf "%s\n" "FROM a:1 AS other" "FROM frankenphp_upstream AS base" > backend/Dockerfile && source "$SRC/scripts/lib/env-check.sh" 2>/dev/null && _oliva_backend_base_image)" == "" ]]'

echo "── D4 composer_tool_image dying inside \$(…): the caller stops, docker never runs with an empty image"
if command -v docker >/dev/null 2>&1; then
  out="$(in_deps "$def" 'run_composer audit --locked 2>&1 | tee /dev/null || echo CALLER-SAW-FAILURE')"
  check "no FROM: the die's message, the caller sees the failure" 'grep -q "no encuentro el FROM" <<< "$out" && grep -q CALLER-SAW-FAILURE <<< "$out"'
  check "💥 and no docker run \"\" (invalid reference format)" '! grep -q "invalid reference format" <<< "$out"'
  ( cd "$def" && sed -i 's/^FROM [^ ]* AS renamed_upstream/FROM example.invalid\/nonexistent:1 AS frankenphp_upstream/' backend/Dockerfile )
  out="$(in_deps "$def" 'run_composer audit --locked 2>&1 | tee /dev/null || echo CALLER-SAW-FAILURE')"
  check "a base image that does not build: named, the caller stops" 'grep -q "could not build the tools image" <<< "$out" && grep -q CALLER-SAW-FAILURE <<< "$out"'
  check "💥 and no docker run of a tag that was never built" '! grep -q "Unable to find image" <<< "$out"'
else
  echo "   SKIP  no docker here"
fi

echo "── D5 a bad value rule in the manifest never reaches .env"
rule() {   # rule <value rule> → rc of env init and the BADX line it left (or none)
  ( cd "$cust" && sed -i '/^BADX /d' env.manifest && echo "BADX backend secret $1" >> env.manifest \
    && rm -rf .env secrets/jwt && ./oliva env init > "$WORK/rule.log" 2>&1; echo "rc=$? $(grep '^BADX' .env 2>/dev/null || echo none)" )
}
for r in gen:hexzz gen:hex0 gen:hex8 gen:hex16x same: same:bad-name; do
  check "💥 $r: refused, naming the line, nothing written" '[[ "$(rule "$r")" == "rc=1 none" ]] && grep -q "env.manifest:[0-9]*:" "$WORK/rule.log"'
done
check "gen:hex16 accepted and generated" '[[ "$(rule gen:hex16)" =~ ^rc=0\ BADX=[0-9a-f]{32}$ ]]'
( cd "$cust" && sed -i '/^BADX /d' env.manifest )

echo
if (( FAILS == 0 )); then echo "deps-slot: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "deps-slot: $FAILS assertion(s) failed. Apps and logs kept in $WORK"
exit 1
