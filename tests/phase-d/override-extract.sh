#!/usr/bin/env bash
# PROTOTYPE from phase D step 0 (M9, M15), kept so step 5 does not redo it. Not product, not wired
# to anything; results and its known limits in docs/roadmap/epics/E-backend-slot.md, M9.
# M9 prototype: extract an app's edits to its override into a layer, mechanically.
# Usage: extract.sh <app checkout> <oliva override at the app's version> <out layer>
# Prints the layer path and the edits it could not place (removals); exit 2 if any.
# Proof: config(base + Oliva's override + layer) == config(base + the app's override), whole.
set -u
APP="$1"; OV="$2"; OUT="$3"
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
# Work on a copy with EMPTY env files: Oliva's own ${…} resolve to their defaults on both sides and
# cancel out; no real value (secrets) can reach the layer. (--no-interpolate fails schema validation
# on typed fields since 1.11.0: stop_grace_period: ${WORKER_STOP_GRACE_PERIOD:-10s}.)
cp -r "$APP" "$W/app"; cd "$W/app" || exit 1
for f in .env .env.staging; do : > "$f"; done
cfg() { env -i PATH="$PATH" HOME="$HOME" docker compose -p m9x "${@/#/-f}" --profile '*' config --no-path-resolution --format json 2>"$W/err" \
        || { echo "CONFIG ERROR: $(head -c 300 "$W/err")" >&2; exit 1; }; }
# An edit carrying a variable cannot be moved faithfully (its default would be resolved away).
grep -n '\${' docker-compose.override.yml | while IFS= read -r l; do
  grep -qxF -- "${l#*:}" "$OV" || echo "LOST: override line ${l%%:*} carries a variable, not extracted: ${l#*:}"
done > "$W/varlost"
cp "$OV" "$W/oliva.yml"
cfg docker-compose.yml "$W/oliva.yml" > "$W/x.json"          # Oliva at the app's version
cfg docker-compose.yml docker-compose.override.yml > "$W/y.json"  # the app as it runs today
jq -n --slurpfile X "$W/x.json" --slurpfile Y "$W/y.json" '
  ($X[0]) as $x | ($Y[0]) as $y |
  def keyof: if type == "object" and has("target") then .target else tojson end;
  # diff of one value: {emit: <what the layer must carry or null>, lost: [paths]}
  def d($a; $b; $p):
    if $a == $b then {emit: null, lost: []}
    elif ($a|type) == "object" and ($b|type) == "object" then
      reduce (($a + $b)|keys[]) as $k ({emit: {}, lost: []};
        if ($b|has($k)) | not then .lost += ["\($p).\($k) removed"]
        elif ($a|has($k)) | not then .emit[$k] = $b[$k]
        else d($a[$k]; $b[$k]; "\($p).\($k)") as $r
             | (if $r.emit != null then .emit[$k] = $r.emit else . end) | .lost += $r.lost end)
      | if .emit == {} then .emit = null else . end
    elif ($a|type) == "array" and ($b|type) == "array" then
      ($a|map(keyof)) as $ak | ($b|map(keyof)) as $bk |
      {emit: ([$b[] | select((keyof) as $k | $ak | index($k) | not)] | if length == 0 then null else . end),
       lost: [$a[] | (keyof) as $k | select($bk | index($k) | not) | "\($p)[\($k)] removed or changed"]}
      | if (.emit != null) and ([$a[] | (keyof) as $k | select($bk | index($k))] | length) != ($a|length) then . else . end
    else {emit: $b, lost: []} end;
  ["services","networks","volumes"] as $tops
  | reduce $tops[] as $t ({layer: {}, lost: []};
      d(($x[$t] // {}); ($y[$t] // {}); $t) as $r
      | (if $r.emit != null then .layer[$t] = $r.emit else . end) | .lost += $r.lost)
' > "$W/r.json"
[ -n "${VERIFY_ONLY:-}" ] || jq '.layer' "$W/r.json" > "$OUT"
jq -r '.lost[]' "$W/r.json" | sed 's/^/LOST: /'; cat "$W/varlost"
# The proof, on two views: without interpolation (what the files say) and resolved (what Docker gets).
# Normalized only for representation: `environment` list -> map, `volumes` sorted by target.
N='walk(if type == "object" and has("services") then .services |= map_values(
      (if (.environment|type) == "array" then .environment |= (map(capture("^(?<k>[^=]+)=?(?<v>.*)$")) | map({(.k): .v}) | add) else . end)
      | (if (.volumes|type) == "array" then .volumes |= sort_by(.target) else . end)) else . end)'
cfg docker-compose.yml "$W/oliva.yml" "$OUT" > "$W/z.json"
res() { (cd "$APP" && docker compose -p m9x "${@/#/-f}" --profile '*' config --format json 2>/dev/null); }
ok=1
for v in "$(res docker-compose.yml docker-compose.override.yml)" "$(res docker-compose.yml "$W/oliva.yml" "$OUT")"; do [ "$(jq ".services|length" <<<"$v" 2>/dev/null)" -gt 0 ] 2>/dev/null || { echo "CONTROL FAILED: a resolved view is empty"; exit 4; }; done
if diff <(jq -S "$N" "$W/y.json") <(jq -S "$N" "$W/z.json") > "$W/diff"; then echo "PROOF (files):    identical"
else ok=0; echo "PROOF (files):    DIFFERENT"; head -20 "$W/diff"; fi
if diff <(res docker-compose.yml docker-compose.override.yml | jq -S "$N") <(res docker-compose.yml "$W/oliva.yml" "$OUT" | jq -S "$N") > "$W/diff2"; then echo "PROOF (resolved): identical"
else ok=0; echo "PROOF (resolved): DIFFERENT"; head -20 "$W/diff2"; fi
(( ok )) || exit 3
[ "$(jq '.lost|length' "$W/r.json")" = 0 ] && [ ! -s "$W/varlost" ] || exit 2
