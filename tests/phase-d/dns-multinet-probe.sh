#!/usr/bin/env bash
# PROTOTYPE / MEASUREMENT from phase D step 0 (M19), kept so it can be re-run on another Docker engine.
# Not product, not wired to anything. Results in docs/roadmap/epics/E-backend-slot.md, M19.
#
# The question: on shared infra every app's backend-image services sit on the shared `data_net`, and
# Compose registers each service's NAME as an alias on every network it joins. What does Docker's
# embedded DNS answer to a container attached to its own app network AND the shared one, when the name
# exists on both (another project's `backend`), or only on the shared one (another project's `pdf`)?
# Real containers (busybox httpd answering its own identity), real Compose projects, one shared
# external network standing for data_net. Nothing of Oliva's runs; nothing is left behind.
#
#   tests/phase-d/dns-multinet-probe.sh        (needs docker, docker compose, busybox:1.36 or network)
set -u
IMG=busybox:1.36
S="m19$RANDOM"                       # suffix: never collides with a real project or network
# M19_SHARED_PREFIX: the shared network's name prefix. Its name sorting before or after the app
# networks (`<project>_app_network`) is a variable of the result (see the epic).
NET="${M19_SHARED_PREFIX:-}${S}_shared"
W=$(mktemp -d)
cleanup() {
  for p in a b c; do docker compose -p "${S}$p" -f "$W/$p.yml" down -t 0 --remove-orphans >/dev/null 2>&1; done
  docker network rm "$NET" >/dev/null 2>&1
  rm -rf "$W"
}
trap cleanup EXIT

echo "== versions"
docker version --format 'docker client {{.Client.Version}} / server {{.Server.Version}}' 2>&1
docker compose version 2>&1

docker network create "$NET" >/dev/null || { echo "cannot create network"; exit 1; }

# A web service answering its identity on :80.
web() { # $1 service name, $2 identity, $3 networks yaml (indented 4)
  cat <<Y
  $1:
    image: $IMG
    command: ["sh", "-c", "mkdir -p /w && echo $2 > /w/index.html && exec httpd -f -p 80 -h /w"]
    networks:
$3
Y
}
client() { # $1 name, $2 networks yaml
  cat <<Y
  $1:
    image: $IMG
    command: ["sleep", "3600"]
    networks:
$2
Y
}
nets_footer() {
  cat <<Y
networks:
  app_network: {}
  shared:
    external: true
    name: $NET
Y
}

# Project A: the app under test. Its backend on app + shared (as Oliva's on shared infra); its pdf on app
# only; clients in both network orders, and one on app only, one on shared only (an edge-like peer).
{ echo "services:"
  web backend A-backend "      - app_network
      - shared"
  web pdf A-pdf "      - app_network"
  client c_app_shared "      - app_network
      - shared"
  client c_shared_app "      - shared
      - app_network"
  client c_app "      - app_network"
  # Compose's per-network `priority` (the order Compose connects a container to its networks): does
  # it decide which network the DNS answers from, whatever the names sort to?
  client c_prio_app "      app_network: {priority: 1000}
      shared: {priority: 1}"
  client c_prio_shared "      app_network: {priority: 1}
      shared: {priority: 1000}"
  nets_footer; } > "$W/a.yml"
# Project B: another app on the same host. Its backend on app + shared; its pdf joins shared (a layer
# service on data_net); `onlyb` exists only in B, on shared.
{ echo "services:"
  web backend B-backend "      - app_network
      - shared"
  web pdf B-pdf "      - app_network
      - shared"
  web onlyb B-onlyb "      - app_network
      - shared"
  nets_footer; } > "$W/b.yml"
# Project C: alias-only on the shared network — is the bare service name still registered there?
{ echo "services:"
  cat <<Y
  aliasonly:
    image: $IMG
    command: ["sh", "-c", "mkdir -p /w && echo C-aliasonly > /w/index.html && exec httpd -f -p 80 -h /w"]
    networks:
      app_network: {}
      shared:
        aliases: [${S}c-aliasonly]
Y
  nets_footer; } > "$W/c.yml"

for p in a b c; do
  docker compose -p "${S}$p" -f "$W/$p.yml" up -d --quiet-pull >/dev/null 2>"$W/up-$p.err" \
    || { echo "up $p failed: $(head -c 300 "$W/up-$p.err")"; exit 1; }
done
sleep 2

row() { printf '%-62s %s\n' "$1" "$2"; }
# How many addresses the embedded DNS returns for <name>, from <container service> of project A.
naddr() { docker compose -p "${S}a" -f "$W/a.yml" exec -T "$1" nslookup "$2" 127.0.0.11 2>/dev/null \
  | awk '/^Name:/ {n=1; next} n && /^Address/ {c++} END {print c+0}'; }
# Who answers 20 requests to http://<name>/ from <container service> of project A.
who() { docker compose -p "${S}a" -f "$W/a.yml" exec -T "$1" sh -c \
  "for i in \$(seq 20); do wget -qO- -T 2 http://$2/ 2>/dev/null || echo none; done" \
  | sort | uniq -c | awk '{printf "%s×%s ", $1, $2}'; }

echo "== M19: name resolution with two networks (A = this app, B = another app on the shared network)"
row "(columns)" "addresses returned | who answered 20 requests"
for c in c_app_shared c_shared_app; do
  row "$c → backend (A's on app+shared, B's on shared)" "$(naddr $c backend) | $(who $c backend)"
  row "$c → pdf (A's on app only, B's on app+shared)"   "$(naddr $c pdf) | $(who $c pdf)"
  row "$c → onlyb (exists only in B, on shared)"        "$(naddr $c onlyb) | $(who $c onlyb)"
done
for c in c_prio_app c_prio_shared; do
  row "$c → backend"  "$(naddr $c backend) | $(who $c backend)"
  row "$c → pdf"      "$(naddr $c pdf) | $(who $c pdf)"
done
row "c_app (app only) → backend"                         "$(naddr c_app backend) | $(who c_app backend)"
row "c_app (app only) → onlyb"                           "$(naddr c_app onlyb) | $(who c_app onlyb)"
# An A container on the shared network only: stands for the edge on proxy_net, or a data_net peer.
docker run -d --rm --name "${S}edge" --network "$NET" $IMG sleep 3600 >/dev/null
edgewho() { docker exec "${S}edge" sh -c "for i in \$(seq 20); do wget -qO- -T 2 http://$1/ 2>/dev/null || echo none; done" | sort | uniq -c | awk '{printf "%s×%s ", $1, $2}'; }
edgen() { docker exec "${S}edge" nslookup "$1" 127.0.0.11 2>/dev/null | awk '/^Name:/ {n=1; next} n && /^Address/ {c++} END {print c+0}'; }
row "shared-only peer → backend"                          "$(edgen backend) | $(edgewho backend)"
row "shared-only peer → pdf"                              "$(edgen pdf) | $(edgewho pdf)"
row "alias-only: shared-only peer → aliasonly (bare name)" "$(edgen aliasonly) | $(edgewho aliasonly)"
row "alias-only: shared-only peer → ${S}c-aliasonly"       "$(edgen ${S}c-aliasonly) | $(edgewho ${S}c-aliasonly)"
docker rm -f "${S}edge" >/dev/null 2>&1
# Which networks Docker reports for A's client, in its own order (attachment order may matter).
row "c_app_shared networks (inspect order)" "$(docker inspect -f '{{range $k, $v := .NetworkSettings.Networks}}{{$k}} {{end}}' "$(docker compose -p "${S}a" -f "$W/a.yml" ps -q c_app_shared)" | sed "s/${S}a_//g; s/$NET/shared/")  (shared network: $NET)"
row "aliases of B's pdf on the shared network" "$(docker inspect -f "{{json (index .NetworkSettings.Networks \"$NET\").Aliases}}{{json (index .NetworkSettings.Networks \"$NET\").DNSNames}}" "$(docker compose -p "${S}b" -f "$W/b.yml" ps -q pdf)" | sed "s/${S}//g")"
echo "== done"
