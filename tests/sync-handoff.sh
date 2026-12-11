#!/usr/bin/env bash
#
# The sync hand-off (1.14.2, OS9; runbook E-official-services-runbook.md, P1), by the real path: a test
# upstream at "1.14.2" (release v1.14.1 + this checkout's scripts/), throwaway apps born from it with
# `./oliva init`, and synthetic "1.14.3" upstreams whose sync engine writes a trace. Each 💥 runs alone and
# must turn the observable the other way. Never touches a real app.
#
#   tests/sync-handoff.sh [workdir]      (default: a new mktemp -d; kept on failure)
#
# Needs the tag v1.14.1. No docker. Exit 0 every assertion held, 1 otherwise. Oliva's own test.
set -uo pipefail
SRC="$(cd "$(dirname "$0")/.." && pwd)"
source "$SRC/tests/lib/workdir.sh"
WORK="$(oliva_test_workdir "${1:-}")" || exit 2   # new or empty, outside a git tree (X47)
oliva_test_guard_src "$SRC"                          # red if this test changes the checkout it runs from
mkdir -p "$WORK"; WORK="$(cd "$WORK" && pwd -P)"
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@test GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@test
# The hand-off's temporary directories land here, so "nothing left behind" is checkable.
export TMPDIR="$WORK/tmp"; mkdir -p "$TMPDIR"
TRACE="$WORK/trace"; export OLIVA_TEST_TRACE="$TRACE"
FAILS=0
ok()  { echo "   PASS  $*"; }
bad() { echo "   FAIL  $*"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
no_tmp_left() { [[ -z "$(find "$TMPDIR" -mindepth 1 -maxdepth 1 -name 'oliva-sync.*')" ]]; }

# ── the test upstream ────────────────────────────────────────────────────────────
UP="$WORK/up"
git clone -q "$SRC" "$UP" || exit 1
( cd "$UP" && git checkout -q -B release v1.14.1 \
  && rm -rf scripts/oliva scripts/lib && cp -a "$SRC/scripts/oliva" "$SRC/scripts/lib" scripts/ \
  && echo 1.14.2 > OLIVA_VERSION && git add -A && git commit -qm "Oliva 1.14.2 (test): the hand-off" \
  && git tag t1142 ) || { echo "could not build the test upstream"; exit 1; }

# The trace a synthetic engine writes as soon as it runs: who it is, where it reads data from, and what it
# read (the app's tree carries OLDTREE/bogus markers in these files; the destination's do not). The bogus
# marker is a path under a slot Oliva knows: an unknown slot is refused by the reader (scaffolding A1).
# shellcheck disable=SC2016
TRACE_LINE='[[ -n "${OLIVA_TEST_TRACE:-}" ]] \&\& echo "engine=SYNTH data=$OLIVA_DATA_ROOT handed=${OLIVA_SYNC_HANDED_OFF:-} services=$OLIVA_BACKEND_IMAGE_SERVICES slots=$(oliva_slot_names | tr "\\n" ,) paths=$(awk "{ print \\$2 }" "$(oliva_data_file "$OLIVA_SLOT_PATHS")" | tr "\\n" ,)" >> "$OLIVA_TEST_TRACE"'
# variant <branch> <version> <extra shell>: a synthetic upstream from t1142 with the trace and <extra>.
variant() {
  ( cd "$UP" && git checkout -q -B "$1" t1142 \
    && sed -i "0,/^require_repo_root\$/s##require_repo_root\n${TRACE_LINE//SYNTH/$2}#" scripts/oliva/sync.sh \
    && echo "$2" > OLIVA_VERSION && eval "${3:-true}" && git add -A && git commit -qm "synthetic $1" ) \
    || { echo "could not build variant $1"; exit 1; }
}
variant release 1.14.3
variant nodata  1.14.3 "sed -i 's#^OLIVA_DATA_ROOT=.*#OLIVA_DATA_ROOT=.#' scripts/oliva/sync.sh"
variant noproto 1.14.3 "git rm -q scripts/oliva/sync-engine.version"
variant proto2  1.14.3 "echo 2 > scripts/oliva/sync-engine.version"
variant same    1.14.2
git -C "$UP" checkout -q release
grep -q 'engine=1.14.3' "$UP/scripts/oliva/sync.sh" || { echo "the trace line did not land in the synthetic engine"; exit 1; }

# born <name> [setup shell]: an app born from the test upstream at 1.14.2, whose tree's slot data carries
# markers the destination's does not (N1). Prints its directory.
born() {
  local dir="$WORK/$1"
  git clone -q --no-checkout "$UP" "$dir" || return 1
  ( cd "$dir" || exit 1
    git checkout -q -B release t1142 && git branch -qD main 2>/dev/null
    ./oliva init "$1" >/dev/null 2>&1 || { echo "init failed" >&2; exit 1; }
    sed -i 's/^backend .*/& OLDTREE/' scripts/oliva/slot-services.txt
    echo 'backend bogus/' >> scripts/oliva/slot-paths.txt   # a slot Oliva knows, a path the destination lacks
    eval "${2:-true}"
    git add -A && git commit -qm "test setup" ) >&2 || return 1
  echo "$dir"
}
# Each run starts with no hand-off directory, so a "nothing left" check measures that run alone.
fresh() { : > "$TRACE"; rm -rf "$TMPDIR"/oliva-sync.*; }
sync_to() { fresh; ( cd "$1" && scripts/oliva/sync.sh start ${2:+"$2"} > "$1.sync.log" 2>&1 ); echo $? > "$1.sync.rc"; }
rc() { cat "$1.sync.rc"; }
finished() { [[ "$(rc "$1")" == 0 ]] && grep -q "al terminar: scripts/oliva/sync.sh verify" "$1.sync.log"; }
traced() { grep -q "engine=$1" "$TRACE"; }

echo "── H1 an app on 1.14.2 syncs to 1.14.3: the destination's engine merges"
d="$(born h1)"; sync_to "$d"
check "the sync ran to its end (rc 0, last step printed)" 'finished "$d"'
check "the 1.14.3 engine ran (its trace)" 'traced 1.14.3'
check "it ran from a hand-off directory under TMPDIR" 'grep -q "handed=$TMPDIR/oliva-sync\." "$TRACE"'
check "the log says so, both sides" 'grep -q "handing off to the sync engine of Oliva 1.14.3" "$d.sync.log" && grep -q "handed off from Oliva 1.14.2" "$d.sync.log"'
check "the merge brought 1.14.3" '[[ "$(cat "$d/OLIVA_VERSION")" == 1.14.3 ]]'
check "no temporary directory left" 'no_tmp_left'
check "the app's scripts/ are intact" '[[ -f "$d/scripts/oliva/sync.sh" && -f "$d/scripts/lib/backend-slot.sh" ]]'

echo "── H1 💥 the same app with the hand-off call removed from its engine"
d="$(born h1x "sed -i '/^  sync_handoff \"\${1:-\$UP}\"\$/d' scripts/oliva/sync.sh")"
check "(setup) the call is gone from the app's engine" '! grep -q "^  sync_handoff " "$d/scripts/oliva/sync.sh"'
sync_to "$d"
check "💥 no trace: the app's own engine merged" '! traced 1.14.3 && finished "$d"'

echo "── H2 N1: the destination's engine reads the destination's data, not the app's tree"
d="$(born h2)"; sync_to "$d"; cp "$TRACE" "$d.trace"
check "slot-services read from the destination (no OLDTREE)" 'traced 1.14.3 && ! grep -q OLDTREE "$TRACE"'
check "slot-paths read from the destination (no bogus path)" 'traced 1.14.3 && ! grep -q "bogus" "$TRACE"'
d="$(born h2x)"; sync_to "$d" oliva-upstream/nodata
check "💥 an engine reading the cwd's data sees the app's tree (OLDTREE and bogus)" 'traced 1.14.3 && grep -q OLDTREE "$TRACE" && grep -q bogus "$TRACE"'
# That broken engine also leaves its directory behind (the cleanup trusts OLIVA_DATA_ROOT, which this variant
# breaks): proof the two are tied, and removed here so the later "nothing left" checks start clean.
check "💥 and its hand-off directory is left (the cleanup is tied to the data root)" '! no_tmp_left'
rm -rf "$TMPDIR"/oliva-sync.*

echo "── H3 N2: the cleanup removes only the hand-off directory"
d="$(born h3)"; sync_to "$d" oliva-upstream/same
check "a ref that is not newer: no hand-off, the app's engine merged" 'finished "$d" && ! traced 1.14.2'
check "a normal run leaves scripts/oliva/ intact" '[[ -f "$d/scripts/oliva/sync.sh" && -f "$d/scripts/oliva/lib.sh" ]]'
d="$(born h3x)"
( cd "$d" && OLIVA_SYNC_HANDED_OFF="$d/scripts/oliva" scripts/oliva/sync.sh start oliva-upstream/same > "$d.sync.log" 2>&1 ); echo $? > "$d.sync.rc"
check "💥 the variable pointing at the app's scripts/oliva: nothing removed" '[[ -f "$d/scripts/oliva/sync.sh" ]]'
d="$(born h3y)"
( cd "$d" && OLIVA_SYNC_HANDED_OFF="$d" scripts/oliva/sync.sh start oliva-upstream/same > "$d.sync.log" 2>&1 ); echo $? > "$d.sync.rc"
check "💥 the variable pointing at the app's root (where the engine runs): nothing removed" '[[ -f "$d/OLIVA_VERSION" && -f "$d/scripts/oliva/sync.sh" ]]'
d="$(born h3z)"; mkdir -p "$TMPDIR/oliva-sync.decoy"
( cd "$d" && OLIVA_SYNC_HANDED_OFF="$TMPDIR/oliva-sync.decoy" scripts/oliva/sync.sh start oliva-upstream/same > "$d.sync.log" 2>&1 ); echo $? > "$d.sync.rc"
check "💥 a hand-off-looking directory the engine does not run from: kept" '[[ -d "$TMPDIR/oliva-sync.decoy" ]]'
rmdir "$TMPDIR/oliva-sync.decoy"

echo "── H4 scope"
d="$(born h4a)"; sync_to "$d" oliva-upstream/noproto
check "a destination without the protocol file: said out loud, the app's engine merged" 'grep -q "predates the sync hand-off" "$d.sync.log" && ! traced 1.14.3 && finished "$d"'
d="$(born h4b)"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" oliva-upstream/proto2
check "an unknown protocol: refused, naming both" '[[ "$(rc "$d")" != 0 ]] && grep -q "protocol .2.; this one (Oliva 1.14.2) speaks 1" "$d.sync.log"'
check "and nothing changed: same HEAD, no sync branch, clean, no trace, no temp dir" '[[ "$(git -C "$d" rev-parse HEAD)" == "$pre" ]] && [[ -z "$(git -C "$d" branch --list "chore/*")" ]] && [[ -z "$(git -C "$d" status --porcelain)" ]] && ! traced 1.14.3 && no_tmp_left'
d="$(born h4c "git branch -q local-next oliva-upstream/release && git checkout -q local-next && echo x > local.txt && git add local.txt && git commit -qm local && git checkout -q -")"
sync_to "$d" local-next
check "a ref not on oliva-upstream: announced, then handed off" 'grep -q "local-next is not on oliva-upstream/release" "$d.sync.log" && traced 1.14.3 && finished "$d"'
d="$(born h4d)"; fresh; ( cd "$d" && scripts/oliva/sync.sh check > "$d.check.log" 2>&1 ); crc=$?
check "check with the app behind: reports it" '(( crc == 0 )) && grep -q "upstream en 1.14.3" "$d.check.log"'
check "💥 check executes nothing of the ref and creates no temp dir (N13)" '! traced 1.14.3 && no_tmp_left'
check "doctor reaches the sync only through check" 'grep -q "sync.sh check" "$SRC/oliva" && ! grep -q "sync.sh start" "$SRC/oliva"'

echo "── H5 interrupted (a git shim slows one command so a signal lands inside it)"
SHIM="$WORK/shim"; mkdir -p "$SHIM"; REALGIT="$(command -v git)"
cat > "$SHIM/git" <<EOF
#!/usr/bin/env bash
if [[ "\${1:-}" == "\${SHIM_SLOW:-none}" ]] && { [[ -z "\${SHIM_ONLY_HANDED:-}" ]] || [[ -n "\${OLIVA_SYNC_HANDED_OFF:-}" ]]; }; then
  touch "$WORK/shim.reached"; sleep 20
fi
exec "$REALGIT" "\$@"
EOF
chmod +x "$SHIM/git"
interrupt() {   # interrupt <dir> <signal> <git subcommand> [only-handed]
  local d="$1" pid i
  rm -f "$WORK/shim.reached"; fresh
  set -m
  ( cd "$d" && PATH="$SHIM:$PATH" SHIM_SLOW="$3" SHIM_ONLY_HANDED="${4:-}" exec scripts/oliva/sync.sh start > "$d.sync.log" 2>&1 ) &
  pid=$!
  set +m
  for i in $(seq 1 100); do [[ -f "$WORK/shim.reached" ]] && break; sleep 0.1; done
  [[ -f "$WORK/shim.reached" ]] || { kill -KILL -- "-$pid" 2>/dev/null; echo "shim never reached" > "$d.sync.rc"; return; }
  kill "-$2" -- "-$pid"; wait "$pid"; echo $? > "$d.sync.rc"
}
for sig in INT TERM; do
  d="$(born "h5a$sig")"; pre="$(git -C "$d" rev-parse HEAD)"; interrupt "$d" "$sig" archive
  check "SIG$sig while extracting (old engine): stopped, no temp dir, nothing changed" '[[ "$(rc "$d")" =~ ^(130|143)$ ]] && no_tmp_left && [[ "$(git -C "$d" rev-parse HEAD)" == "$pre" && -z "$(git -C "$d" branch --list "chore/*")" ]]'
  d="$(born "h5b$sig")"; interrupt "$d" "$sig" merge handed
  check "SIG$sig while merging (destination's engine): stopped, no temp dir" '[[ "$(rc "$d")" =~ ^(130|143)$ ]] && traced 1.14.3 && no_tmp_left'
done

echo "── X48 a ref this app does not have stops the sync, it never reads as \"nothing to bring\""
# v8.8.8 is tagged upstream after the app was born (its clone would bring it). The sync fetches
# `oliva-upstream release`, an explicit refspec with no destination: git follows no tag on it (measured,
# git 2.43, OM11), so a version tag is never brought by the sync itself.
d="$(born x48a)"; git -C "$UP" tag v8.8.8 release; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" v8.8.8
check "control: the tag is upstream and not here" 'git -C "$UP" rev-parse -q --verify v8.8.8 >/dev/null && ! git -C "$d" rev-parse -q --verify v8.8.8 >/dev/null'
cp "$d.sync.log" "$d.sync.first.log"
check "💥 an upstream tag never fetched here: red (rc $(rc "$d"))" '[[ "$(rc "$d")" != 0 ]]'
check "it names the one fetch that brings it" 'grep -qF "git fetch oliva-upstream tag v8.8.8 --no-tags" "$d.sync.log"'
check "it never says \"nada para traer\"" '! grep -q "nada para traer" "$d.sync.log"'
check "and the tag is still not here (the sync fetched release only)" '! git -C "$d" rev-parse -q --verify v8.8.8 >/dev/null'
check "nothing changed: same HEAD, no sync branch, no temp dir" '[[ "$(git -C "$d" rev-parse HEAD)" == "$pre" && -z "$(git -C "$d" branch --list "chore/*")" ]] && no_tmp_left'
( cd "$d" && git fetch -q oliva-upstream tag v8.8.8 --no-tags ); sync_to "$d" v8.8.8
check "after the named fetch the same command syncs (rc 0, last step printed)" 'finished "$d"'
d="$(born x48b)"; pre="$(git -C "$d" rev-parse HEAD)"; sync_to "$d" oliva-upstream/relase
check "💥 a typo in the ref: red, named as not a commit, nothing changed" '[[ "$(rc "$d")" != 0 ]] && grep -q "is not a commit in this repository" "$d.sync.log" && [[ "$(git -C "$d" rev-parse HEAD)" == "$pre" && -z "$(git -C "$d" branch --list "chore/*")" ]]'
d="$(born x48c)"; sync_to "$d" "$(git -C "$d" rev-parse HEAD)"
check "control: a ref already merged still says \"nada para traer\", rc 0" '[[ "$(rc "$d")" == 0 ]] && grep -q "nada para traer" "$d.sync.log"'

echo "── N3 the frozen part stays small"
n="$(awk '/^sync_handoff\(\) \{/{f=1} f{n++} f&&/^\}/{print n; exit}' "$SRC/scripts/oliva/sync.sh")"
check "sync_handoff is at most 30 lines ($n)" '[[ -n "$n" ]] && (( n <= 30 ))'

echo
if (( FAILS == 0 )); then echo "sync-handoff: every assertion held"; rm -rf "$WORK"; exit 0; fi
echo "sync-handoff: $FAILS assertion(s) failed. Apps and logs kept in $WORK"
exit 1
