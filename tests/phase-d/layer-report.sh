#!/usr/bin/env bash
# PROTOTYPE from phase D step 0 (M14), kept for step 1. Not product, not wired to anything.
# M14 prototype: the lines the tools would print about an app's layer, computed from the resolved
# config with and without it. Values are never printed (they may be secrets): keys only.
#   layer-report.sh <stack label> <layer file> -- <compose args without the layer…>
set -u
STACK="$1"; LAYER="$2"; shift 3
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
docker compose "$@" --profile '*' config --format json > "$W/a.json" 2>"$W/err" || { echo "!! layer: Oliva's stack does not resolve: $(head -c 200 "$W/err")"; exit 1; }
docker compose "$@" -f "$LAYER" --profile '*' config --format json > "$W/b.json" 2>"$W/err" || { echo "!! layer: $LAYER does not resolve ($STACK): $(head -c 200 "$W/err")"; exit 1; }
[ "$(jq '.services|length' "$W/a.json")" -gt 0 ] || { echo "!! layer: control failed, empty stack"; exit 4; }
proj=$(jq -r .name "$W/b.json")
jq -r --arg stack "$STACK" --arg proj "$proj" --slurpfile A "$W/a.json" '
  ($A[0].services) as $a | .services as $b |
  ([$b|keys[]|select($a[.]|not)]) as $added |
  ([$b|keys[]|select($a[.] and ($a[.] != $b[.]))]) as $mod |
  def nets(s): (s.networks // {} | keys);
  def hc(s): if s.healthcheck and (s.healthcheck.disable|not) then "healthcheck" else "NOHC" end;
  if ($added|length)==0 and ($mod|length)==0 then empty else
  ">> layer (compose.app.yml, \($stack)): \($added|length) service(s) added, \($mod|length) of Oliva'"'"'s modified",
  ( $added[] as $s | $b[$s] as $v |
    "   + \($s)  \(if $v.build then "built here" else ($v.image // "?") end)  networks: \(nets($v)|join(","))  \(hc($v))  \(if ($v.ports//[])|length>0 then "ports: \([$v.ports[]|"\(.published // "")→\(.target)"]|join(","))" else "" end)" ),
  ( $mod[] as $s |
    ([$b[$s]|keys[]|select($a[$s][.] != $b[$s][.])]) as $ks |
    "   ~ \($s)  " + ([$ks[] as $k |
        if ($a[$s][$k]|type)=="object" and ($b[$s][$k]|type)=="object" then
          "\($k): " + ([$b[$s][$k]|keys[]|select($a[$s][$k][.] != $b[$s][$k][.])]|join(","))
        else $k end]|join("; ")) ),
  # errors and announcements (OD3, OD4, OD7, OD8)
  ( $added[] as $s | $b[$s] as $v | select((nets($v)|index("app_network"))|not)
    | "!! \($s): not on app_network: Oliva'"'"'s services cannot reach it (OD7). Add  networks: [app_network]" ),
  ( ($added + $mod)[] as $s | $b[$s] as $v | (nets($v) - ($a[$s] // {} | nets(.)))[] | select(. == "proxy_net" or . == "data_net")
    | "   \($s) joins \(.): shared by every app on this host; its name \"\($s)\" is an alias there (OD7)" ),
  ( $mod[] as $s | select(($b[$s].ports//[]) != ($a[$s].ports//[]))
    | "!! \($s): the layer adds ports to Oliva'"'"'s service; ports append and cannot be removed by Oliva (OD3)" ),
  ( ($added + $mod)[] as $s | $b[$s] as $v | select($v.build and $v.image and ($v.image | startswith("\($proj)-\($s):") | not))
    | "!! \($s): builds with image: \($v.image): that tag is host-wide; name it \"${COMPOSE_PROJECT_NAME}-\($s):${OLIVA_STACK}\" (OD4)" )
  end
' "$W/b.json" | while IFS= read -r l; do
  if [[ "$l" == *"  NOHC"* ]]; then
    s=$(awk '{print $2}' <<<"$l"); img=$(jq -r --arg s "$s" '.services[$s].image // empty' "$W/b.json")
    if [ -n "$img" ] && docker image inspect -f '{{if .Config.Healthcheck}}y{{end}}' "$img" 2>/dev/null | grep -q y; then l="${l/  NOHC/  healthcheck (image)}"
    else l="${l/  NOHC/  no healthcheck: up --wait cannot tell a crash loop (X31)}"; fi
  fi
  echo "$l"
done
# env_file is not in config's output (Compose inlines it into environment): read the layer's text.
grep -n 'env\.staging' "$LAYER" | while IFS=: read -r n _; do echo "!! $(basename "$LAYER"):$n mentions .env.staging: on shared infra the layer is in production's stack too (OD8)"; done
