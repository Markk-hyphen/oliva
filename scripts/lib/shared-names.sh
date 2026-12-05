# shellcheck shell=bash
# X35 of the friction log (phase D of E-backend-slot, OD10-6): on shared infra a name can resolve to another
# project's container. A container on its app network and on a shared one (data_net, proxy_net) is answered
# from the first network IN NAME ORDER that has the name (M19, measured on two engines): for an app named
# after "d", data_net comes first, and any other project's container there answering one of this app's names
# takes it over, round-robin or whole. Until the real fix (a shared network per project, with the
# oliva-shared-infra kit), this checks that no such collision exists right now, independently of the order.
#
#   shared_names_guard <mode> COMPOSE...
#     mode  deploy  a shared network missing on this host is an error (`up` would fail after `down`)
#           verify | doctor  it is said and skipped
#   → 0 nothing collides; 1 a collision, or something it could not read (never "passed" on a guess)
#
# The names: what this stack's services on a shared network resolve, per OD10-6: the hosts of DATABASE_URL,
# RABBITMQ_DSN and MERCURE_URL, the gateway's upstreams, and the app's own services (the layer's). Not every
# Oliva name: every app's `backend` sits on data_net by design, and nothing of Oliva's resolves it from there.
#   - a name of THIS stack (one of its services): any other owner registering it on that network → red
#   - an infra name (layer-data.txt `reserved`: postgres, rabbitmq): its owner must be the infra project
#     (layer-data.txt `infra-project`, or OLIVA_INFRA_PROJECT in .env); another owner, or two → red
#   - any other name (another project's alias the gateway points at on purpose): two owners → red
# An owner is a Compose project; a container with no project label (docker run) is an owner of its own (N6).
# Reads `docker inspect` (DNSNames: Docker 25+, API 1.44). Self-contained, like every file of scripts/lib.

SN_DATA="scripts/oliva/layer-data.txt"

# _sn_flat: the stack's config, flattened (path<TAB>value) by layer-guard.sh's flattener when sourced; this file
# keeps its own reading minimal so the deploys can source it alone.
_sn_services() { awk '/^[^ ]/ { top = $0 } top == "services:" && /^  [^ ]/ { s = $1; sub(/:$/, "", s); print s }'; }

# _sn_service_nets <svc>: the network keys a service joins (config prints them as a map).
_sn_service_nets() {
  awk -v s="  $1:" '/^[^ ]/ { top = $0; ins = 0; next } top != "services:" { next }
    /^  [^ ]/ { ins = ($0 == s); n = 0; next } !ins { next }
    /^    [^ ]/ { n = ($0 == "    networks:"); next }
    n && /^      [^ ]/ { k = $1; sub(/:.*/, "", k); print k }'
}

# _sn_external_nets: "key<TAB>docker name" of each top-level network declared external.
_sn_external_nets() {
  awk '/^[^ ]/ { top = $0; next } top != "networks:" { next }
    /^  [^ ]/ { if (k != "" && ext) print k "\t" (nm != "" ? nm : k); k = $1; sub(/:.*/, "", k); ext = 0; nm = ""; next }
    /^    external: true/ { ext = 1 }
    /^    name: / { nm = $2 }
    END { if (k != "" && ext) print k "\t" (nm != "" ? nm : k) }'
}

# _sn_env <svc> <NAME>: a variable of a service's resolved environment (the scalar as printed, unquoted).
_sn_env() {
  awk -v s="  $1:" -v n="      $2:" '/^[^ ]/ { top = $0; ins = 0; next } top != "services:" { next }
    /^  [^ ]/ { ins = ($0 == s); e = 0; next } !ins { next }
    /^    [^ ]/ { e = ($0 == "    environment:"); next }
    e && index($0, n) == 1 { v = substr($0, length(n) + 1); sub(/^ /, "", v); gsub(/^["'"'"']|["'"'"']$/, "", v); print v; exit }'
}

# _sn_host <value>: the host of a URL (scheme://[user[:pass]@]host[:port]/…), or of host[:port].
_sn_host() {
  local v="$1"
  v="${v#*://}"; v="${v%%/*}"; v="${v##*@}"
  if [[ "$v" == \[* ]]; then return 0; fi   # an IPv6 literal: not a name
  printf '%s' "${v%%:*}"
}

# A name Docker's embedded DNS would answer: no dot, no colon, not localhost, not empty.
_sn_dns_name() { [[ -n "$1" && "$1" != *.* && "$1" != *:* && "$1" != localhost && "$1" =~ ^[A-Za-z0-9_-]+$ ]]; }

shared_names_guard() {
  local mode="${1:-verify}"; shift
  local cfg proj infra s k v net nets svcs reserved errs=0 checked=0
  cfg="$("$@" config 2>/dev/null)" || { echo "!! names: Compose cannot resolve this stack (env check names the error)." >&2; return 1; }
  proj="$(awk '/^name:/ { print $2; exit }' <<< "$cfg")"
  local -A EXT=() RESOLVES=() OURS=()
  while IFS=$'\t' read -r k v; do [[ -n "$k" ]] && EXT[$k]="$v"; done < <(_sn_external_nets <<< "$cfg")
  (( ${#EXT[@]} )) || return 0      # no shared network in this stack (dev, standalone production): nothing to collide with
  svcs=" $(_sn_services <<< "$cfg" | tr '\n' ' ')"
  for s in $svcs; do OURS[$s]=1; done
  # Oliva's service names count as this stack's even when it does not run that service (a profile off, a slot
  # elsewhere): MERCURE_URL still says http://realtime, and another project's `realtime` would answer it.
  for s in $(awk '!/^#/ && NF { for (i = 2; i <= NF; i++) print $i }' scripts/oliva/slot-services.txt 2>/dev/null); do OURS[$s]=1; done

  # The app's own services (not in Oliva's service → slot map).
  local -a appsvc=()
  for s in $svcs; do
    awk -v s="$s" '!/^#/ { for (i = 2; i <= NF; i++) if ($i == s) f = 1 } END { exit !f }' scripts/oliva/slot-services.txt 2>/dev/null || appsvc+=("$s")
  done

  # What each service on a shared network resolves, per network: RESOLVES["<docker net>|<name>"] = "svc …".
  local up h
  for s in $svcs; do
    nets=""
    for k in $(_sn_service_nets "$s" <<< "$cfg"); do [[ -n "${EXT[$k]:-}" ]] && nets+=" ${EXT[$k]}"; done
    [[ -n "$nets" ]] || continue
    local -a names=()
    for v in DATABASE_URL RABBITMQ_DSN MERCURE_URL; do names+=("$(_sn_host "$(_sn_env "$s" "$v" <<< "$cfg")")"); done
    if [[ "$s" == gateway ]]; then
      for v in GATEWAY_BACKEND_UPSTREAM GATEWAY_REALTIME_UPSTREAM GATEWAY_FRONTEND_UPSTREAM; do
        for up in $(_sn_env "$s" "$v" <<< "$cfg"); do names+=("$(_sn_host "$up")"); done
      done
    fi
    names+=("${appsvc[@]}")
    for h in "${names[@]}"; do
      _sn_dns_name "$h" || continue
      for net in $nets; do [[ " ${RESOLVES[$net|$h]:-} " == *" $s "* ]] || RESOLVES[$net|$h]+="${RESOLVES[$net|$h]:+ }$s"; done
    done
  done
  (( ${#RESOLVES[@]} )) || return 0

  reserved=" $(awk '$1 == "reserved" { printf "%s ", $2 }' "$SN_DATA" 2>/dev/null)"
  infra="$(sed -nE 's/^OLIVA_INFRA_PROJECT=["'"'"']?([^"'"'"']*)["'"'"']?$/\1/p' .env 2>/dev/null | tail -1)"
  [[ -n "$infra" ]] || infra="$(awk '$1 == "infra-project" { print $2; exit }' "$SN_DATA" 2>/dev/null)"
  [[ -n "$infra" ]] || infra=infra

  # Who registers each name on each shared network that matters.
  local -A OWNERS=()     # "<net>|<name>" → "owner …" (distinct)
  local ids line cname cproj dns als o n
  for net in $(printf '%s\n' "${!RESOLVES[@]}" | sed 's/|.*//' | sort -u); do
    if ! ids="$(docker network inspect "$net" -f '{{range $k, $v := .Containers}}{{$k}} {{end}}' 2>/dev/null)"; then
      if [[ "$mode" == deploy ]]; then
        echo "!! names: the shared network $net does not exist on this host: \`up\` would fail after \`down\` → start the shared infra (it creates proxy_net and data_net)" >&2
        errs=1
      else
        echo "   names: $net does not exist on this host: nothing to collide with here"
      fi
      continue
    fi
    checked=1
    [[ -n "${ids// /}" ]] || continue
    # shellcheck disable=SC2086  # one argument per container id
    if ! line="$(docker inspect -f '{{.Name}}|{{index .Config.Labels "com.docker.compose.project"}}|{{with index .NetworkSettings.Networks "'"$net"'"}}{{range .DNSNames}}{{.}} {{end}}|{{range .Aliases}}{{.}} {{end}}{{end}}' $ids 2>&1)"; then
      echo "!! names: cannot read who answers which name on $net (\`docker inspect\` failed: $(sed -n 1p <<< "$line")). It needs Docker 25+ (DNSNames). Not checked, so not passed." >&2
      errs=1; continue
    fi
    # "|", not a tab: IFS whitespace collapses an empty field (a container with no project label).
    while IFS='|' read -r cname cproj dns als; do
      cname="${cname#/}"
      o="${cproj:-container $cname (no Compose project)}"
      for n in $cname $dns $als; do
        [[ -n "${RESOLVES[$net|$n]:-}" ]] || continue
        [[ "|${OWNERS[$net|$n]:-}|" == *"|$o|"* ]] || OWNERS[$net|$n]+="${OWNERS[$net|$n]:+|}$o"
      done
    done <<< "$line"
  done

  local key name foreign
  local -a ow=()
  for key in $(printf '%s\n' "${!RESOLVES[@]}" | sort); do
    net="${key%%|*}"; name="${key#*|}"
    IFS='|' read -ra ow <<< "${OWNERS[$key]:-}"
    (( ${#ow[@]} )) || continue
    if [[ -n "${OURS[$name]:-}" ]]; then
      foreign=""
      for o in "${ow[@]}"; do [[ "$o" == "$proj" ]] || foreign+="${foreign:+, }$o"; done
      [[ -n "$foreign" ]] || continue
      echo "!! names: \"$name\" is $( [[ " $svcs " == *" $name "* ]] && echo "a service of this stack" || echo "one of Oliva's service names (this stack does not run it)"), and on $net it is answered by $foreign: ${RESOLVES[$key]} (on $net) may reach that one instead (Docker answers from the first network in name order, X35) → rename this service, or take the other project's container off $net" >&2
      errs=1
    elif [[ "$reserved" == *" $name "* ]]; then
      for o in "${ow[@]}"; do
        [[ "$o" == "$infra" ]] && continue
        echo "!! names: \"$name\" on $net is infra's name, and $o answers to it too: ${RESOLVES[$key]} may send this app's connections there (X35) → take that container off $net or rename it (infra's project here is \"$infra\"; another one: OLIVA_INFRA_PROJECT in .env)" >&2
        errs=1
      done
    elif (( ${#ow[@]} > 1 )); then
      echo "!! names: \"$name\" on $net is answered by several owners ($(IFS=,; echo "${ow[*]}" | sed 's/,/, /g')): ${RESOLVES[$key]} reach them in turn (X35) → only one may answer to it" >&2
      errs=1
    fi
  done
  if (( ! errs && checked )) && [[ "$mode" != doctor ]]; then
    echo "   names: what this stack resolves on $(printf '%s\n' "${!RESOLVES[@]}" | sed 's/|.*//' | sort -u | paste -sd, - | sed 's/,/, /g') is answered by this project or infra only"
  fi
  return $errs
}
