# shellcheck shell=bash
# The app's compose layer: what it may add and change (phase D of E-backend-slot: OD3, OD4, OD7, OD8,
# OD10). One implementation for the four tools that speak about it (the deploys before `down`, `verify`
# step `layer`, `doctor`), so the same fact is said in the same words everywhere.
#
#   layer_guard <mode> <stack> [-p NAME]
#     mode   deploy  every rule; an image the healthcheck rule needs and the host lacks is an error
#                    (the deploys call it after build and pull)
#            verify  every rule; such an image is a warning (LG_WARN=1)
#            doctor  one summary line and each error, nothing else
#     stack  dev | prod | shared | staging (scripts/lib/compose-files.sh)
#   → 0 when nothing is refused, 1 otherwise (each refusal names the allowed way). Nothing is printed
#     for an app with no layer. Sets LG_ADDED (the services the app's files add) and LG_SUMMARY.
#
#   layer_status <compose command…>   after `up --wait`: "layer: pdf healthy, mail running, not checked"
#
# What it compares: the stack's resolved `config` with Oliva's files only, with compose.app.yml (every
# stack), and in dev with compose.override.yml too (dev only, where the rules relax). Values are read in
# memory and never printed, hashed or quoted (they may be secrets): only keys, names and image refs.
# Requires bash, awk (POSIX: hosts run mawk) and docker compose; no jq. Self-contained, like every file
# of scripts/lib (the deploys source them without scripts/oliva/lib.sh).
source "$(dirname "${BASH_SOURCE[0]}")/slot-state.sh"   # the marker's one reader (A2: a file that calls it loads it)

source "$(dirname "${BASH_SOURCE[0]}")/compose-files.sh"
source "$(dirname "${BASH_SOURCE[0]}")/backend-slot.sh"

LG_DATA="scripts/oliva/layer-data.txt"

# _lg_flatten: a normalized `config` (YAML) on stdin → one line per scalar, "path<TAB>value", the path
# joined with "." and list items as "[n]". A block scalar (|, >) is one value, its lines joined. The shape Compose
# prints (2.26 to v5: sorted keys, two-space indent, flow only for {} [] null) is all it has to read.
# `_lg_flatten raw` keeps each scalar as printed (quotes and escapes), for a caller that decodes it exactly
# (env-check.sh compares values with secrets: `x\y` printed plain and `"x\\y"` are the same value).
_lg_flatten() {
  awk -v raw="${1:-0}" '
    function lead(s,   n) { n = match(s, /[^ ]/); return n ? n - 1 : length(s) }
    function path(d,   i, p) { p = K[1]; for (i = 2; i <= d; i++) p = p "." K[i]; return p }
    function unq(v,   q) {
      if (raw == "raw") return v
      q = substr(v, 1, 1)
      if (length(v) >= 2 && (q == "\"" || q == SQ) && substr(v, length(v), 1) == q) v = substr(v, 2, length(v) - 2)
      return v
    }
    function key_of(s,   k) {         # sets KEY and VAL; 0 when s is not "key:" / "key: value"
      if (s ~ /^"/) {
        k = index(substr(s, 2), "\""); if (!k) return 0
        KEY = substr(s, 2, k - 1); s = substr(s, k + 2)
        if (s !~ /^:( |$)/) return 0
        VAL = substr(s, 3); return 1
      }
      k = match(s, /:( |$)/); if (!k) return 0
      KEY = substr(s, 1, k - 1); VAL = substr(s, k + 2)
      return KEY !~ / /
    }
    function emit_key(n, d) {         # a "key[: value]" line at indent n, its parent at depth d
      D = d + 1; K[D] = KEY; I[D] = n
      if (VAL == "") return            # a container: its children follow
      if (VAL ~ /^[|>][-+0-9]*$/) { BP = path(D); BV = VAL; BLK = n; D = d; return }
      print path(D) "\t" unq(VAL); D = d
    }
    BEGIN { D = 0; BLK = -1; SQ = sprintf("%c", 39) }
    BLK >= 0 && (/^[[:space:]]*$/ || lead($0) > BLK) { BV = BV "\036" $0; next }
    BLK >= 0 { print BP "\t" BV; BLK = -1 }
    /^[[:space:]]*$/ || /^[[:space:]]*#/ { next }
    {
      n = lead($0); line = substr($0, n + 1)
      while (D > 0 && I[D] >= n) D--
      if (line == "-" || substr(line, 1, 2) == "- ") {
        c = path(D); idx = ++CNT[c]
        D++; K[D] = "[" idx "]"; I[D] = n
        rest = substr(line, 3)
        if (rest == "") next
        if (key_of(rest)) { emit_key(n + 2, D); next }
        print path(D) "\t" unq(rest); D--
        next
      }
      if (key_of(line)) emit_key(n, D)
    }
    END { if (BLK >= 0) print BP "\t" BV }'
}

# _lg_facts <flat before> <flat after>: what the second view adds or changes over the first, one fact per
# line (TSV). Never a variable's value. The two inputs are file names (process substitutions).
#   ADD svc · GONE svc · MOD svc key · ENV svc name new|changed|removed
#   VOL svc target new|changed|removed type source read_only · DEP/LAB svc name new|changed|removed
#   A svc attr value (added services: image build restart container_name network_mode net hc port bind)
#   TOPNET|TOPVOL key name external   (top-level networks/volumes the second view adds or changes)
_lg_facts() {
  awk -F'\t' '
    function split3(p) { n = split(p, a, "."); SV = a[2]; KY = a[3]; RS = ""
      for (j = 4; j <= n; j++) RS = RS (j > 4 ? "." : "") a[j] }
    function get(k) { return (k in C) ? C[k] : "" }
    FNR == NR { P[$1] = $2; po[++np] = $1; next }
    { C[$1] = $2; co[++nc] = $1 }
    function walk(side, ord, cnt, M,    i, p) {
      for (i = 1; i <= cnt; i++) {
        p = ord[i]; if (p !~ /^services\./) {
          if (p ~ /^(networks|volumes)\.[^.]+\./) { split(p, b, "."); top = b[1] "\t" b[2]
            TOPSIG[side, top] = TOPSIG[side, top] "|" p "=" M[p]; TOPS[top] = 1
            if (b[3] == "name") TOPNAME[side, top] = M[p]
            if (b[3] == "external" && M[p] == "true") TOPEXT[side, top] = "yes" }
          continue }
        split3(p)
        SVC[side, SV] = 1; ALL[SV] = 1
        SIG[side, SV, KY] = SIG[side, SV, KY] "|" RS "=" M[p]; KEYS[SV, KY] = 1
        if (KY == "environment") { ENVV[side, SV, RS] = M[p]; ENVK[SV, RS] = 1 }
        else if (KY == "volumes" && RS ~ /^\[[0-9]+\]\./) {
          split(RS, v, "."); e = v[1]; f = substr(RS, length(e) + 2)
          VSIG[side, SV, e] = VSIG[side, SV, e] "|" f "=" M[p]
          if (f == "target") VT[side, SV, e] = M[p]
          if (f == "type") VTY[side, SV, e] = M[p]
          if (f == "source") VSR[side, SV, e] = M[p]
          if (f == "read_only" && M[p] == "true") VRO[side, SV, e] = "ro"
          VE[side, SV, e] = 1 }
        else if (KY == "depends_on" || KY == "labels") { nm = RS; if (KY == "depends_on") { split(RS, v, "."); nm = v[1] }
          NSIG[side, SV, KY, nm] = NSIG[side, SV, KY, nm] "|" RS "=" M[p]; NK[SV, KY, nm] = 1 }
      }
    }
    function vols(side, sv,    k, e) {     # target → signature, for one side
      for (k in VE) { split(k, z, SUBSEP); if (z[1] != side || z[2] != sv) continue
        e = z[3]; TS[side, VT[side, sv, e]] = VSIG[side, sv, e]
        TTY[side, VT[side, sv, e]] = VTY[side, sv, e]; TSR[side, VT[side, sv, e]] = VSR[side, sv, e]
        TRO[side, VT[side, sv, e]] = (VRO[side, sv, e] == "ro" ? "ro" : "rw"); TT[VT[side, sv, e]] = 1 }
    }
    END {
      walk("P", po, np, P); walk("C", co, nc, C)
      for (sv in ALL) {
        inP = ((("P", sv) in SVC)); inC = ((("C", sv) in SVC))
        if (inC && !inP) {
          print "ADD\t" sv
          x = "services." sv "."
          if (get(x "image") != "") print "A\t" sv "\timage\t" get(x "image")
          if ((x "build.context") in C || (x "build") in C) print "A\t" sv "\tbuild\tyes"
          if (get(x "restart") != "") print "A\t" sv "\trestart\t" get(x "restart")
          if (get(x "container_name") != "") print "A\t" sv "\tcontainer_name\t" get(x "container_name")
          if (get(x "network_mode") != "") print "A\t" sv "\tnetwork_mode\t" get(x "network_mode")
          hc = "none"
          if (get(x "healthcheck.disable") == "true" || get(x "healthcheck.test.[1]") == "NONE" || get(x "healthcheck.test") == "NONE") hc = "disabled"
          else if ((x "healthcheck.test.[1]") in C || (x "healthcheck.test") in C) hc = "test"
          print "A\t" sv "\thc\t" hc
          for (i = 1; i <= nc; i++) { p = co[i]
            if (index(p, "services." sv ".networks.") == 1) { r = substr(p, length("services." sv ".networks.") + 1); split(r, b, "."); if (!((sv, b[1]) in SEEN)) { SEEN[sv, b[1]] = 1; print "A\t" sv "\tnet\t" b[1] } }
            if (index(p, "services." sv ".ports.") == 1 && p ~ /\.published$/) print "A\t" sv "\tport\t" C[p]
          }
          vols("C", sv)
          for (t in TT) if ((("C", t) in TS)) print "A\t" sv "\tbind\t" TTY["C", t] "\t" TSR["C", t] "\t" t "\t" TRO["C", t]
          delete TT; delete TS; delete TTY; delete TSR; delete TRO; continue
        }
        if (inP && !inC) { print "GONE\t" sv; continue }
        for (k in KEYS) { split(k, z, SUBSEP); if (z[1] != sv) continue; ky = z[2]
          if (SIG["P", sv, ky] != SIG["C", sv, ky]) print "MOD\t" sv "\t" ky }
        for (k in ENVK) { split(k, z, SUBSEP); if (z[1] != sv) continue; nm = z[2]
          hp = (("P", sv, nm) in ENVV); hcv = (("C", sv, nm) in ENVV)
          if (hcv && !hp) print "ENV\t" sv "\t" nm "\tnew"
          else if (hp && !hcv) print "ENV\t" sv "\t" nm "\tremoved"
          else if (ENVV["P", sv, nm] != ENVV["C", sv, nm]) print "ENV\t" sv "\t" nm "\tchanged" }
        vols("P", sv); vols("C", sv)
        for (t in TT) {
          hp = (("P", t) in TS); hcv = (("C", t) in TS)
          if (hcv && !hp) print "VOL\t" sv "\t" t "\tnew\t" TTY["C", t] "\t" TSR["C", t] "\t" TRO["C", t]
          else if (hp && !hcv) print "VOL\t" sv "\t" t "\tremoved\t" TTY["P", t] "\t" TSR["P", t] "\t" TRO["P", t]
          else if (TS["P", t] != TS["C", t]) print "VOL\t" sv "\t" t "\tchanged\t" TTY["C", t] "\t" TSR["C", t] "\t" TRO["C", t] }
        delete TT; delete TS; delete TTY; delete TSR; delete TRO
        for (k in NK) { split(k, z, SUBSEP); if (z[1] != sv) continue
          tag = (z[2] == "labels" ? "LAB" : "DEP")
          hp = (("P", sv, z[2], z[3]) in NSIG); hcv = (("C", sv, z[2], z[3]) in NSIG)
          if (hcv && !hp) print tag "\t" sv "\t" z[3] "\tnew"
          else if (hp && !hcv) print tag "\t" sv "\t" z[3] "\tremoved"
          else if (NSIG["P", sv, z[2], z[3]] != NSIG["C", sv, z[2], z[3]]) print tag "\t" sv "\t" z[3] "\tchanged" }
      }
      for (t in TOPS) if (TOPSIG["P", t] != TOPSIG["C", t] && (("C", t) in TOPSIG))
        print (t ~ /^networks/ ? "TOPNET" : "TOPVOL") "\t" substr(t, index(t, "\t") + 1) "\t" TOPNAME["C", t] "\t" (TOPEXT["C", t] == "yes" ? "yes" : "no")
    }' "$1" "$2"
}

# _lg_oliva_vars: Oliva's variables (its manifest, the environment keys of its compose files, layer-data's
# `var` lines). The compose files read are Oliva's: compose.base.yml and every file under compose/, except the
# paths slot-paths.txt hands to the app while it owns the slot (backend=custom: compose/backend/dev*.yml).
_lg_oliva_vars() {
  local -a files=(compose.base.yml)
  local f slot path own
  while IFS= read -r f; do
    own=0
    while read -r slot path; do
      [[ -z "$slot" || "$slot" == \#* ]] && continue
      [[ "$f" == "$path"* ]] && slot_owned_by_app "$slot" && own=1
    done < scripts/oliva/slot-paths.txt
    (( own )) || files+=("$f")
  done < <(find compose -name '*.yml' -type f 2>/dev/null | LC_ALL=C sort)
  {
    awk '!/^[[:space:]]*#/ && NF { print $1 }' scripts/oliva/env.manifest 2>/dev/null
    # The variables of the official kind that fills the backend slot are Oliva's too.
    f="$(oliva_kind backend)"; [[ -z "$f" ]] || awk '!/^[[:space:]]*#/ && NF { print $1 }' "$OLIVA_KINDS_DIR/backend/$f/env.manifest" 2>/dev/null
    awk '$1 == "var" { print $2 }' "$LG_DATA" 2>/dev/null
    awk '/^    environment:/ { e = 1; next }
         e && /^      - [A-Za-z_][A-Za-z0-9_]*=/ { l = $0; sub(/^ *- */, "", l); sub(/=.*/, "", l); print l; next }
         e && /^      [A-Za-z_][A-Za-z0-9_]*:/   { l = $0; sub(/^ */, "", l); sub(/:.*/, "", l); print l; next }
         /^    [^ ]/ || /^  [^ ]/ || /^[^ ]/ { e = 0 }' "${files[@]}" 2>/dev/null
  } | sort -u
}

# A `share` row (env-check.sh) never widens the allowlist: it lets a service of the app receive one of Oliva's
# secrets, it does not make the variable the app's.
_lg_app_vars() { awk '!/^[[:space:]]*#/ && NF && $3 != "share" { print $1 }' env.manifest 2>/dev/null | sort -u; }

# _lg_text_rules <file> <strict 0|1>: rules read from the layer's text. `env_file` is folded into
# `environment` by `config` (M14), and `!reset`/`!override` leave no trace there either.
_lg_text_rules() {
  local f="$1" strict="$2" n line
  [[ -f "$f" ]] || return 0
  while IFS=: read -r n line; do
    [[ -z "$n" ]] && continue
    if (( strict )); then
      LG_ERR+=("$f:$n: env_file: a service of the layer would receive a whole file (production's values in staging, M7; every Oliva secret, M16). Pass each variable: environment: { NAME: \"\${NAME}\" }")
    else
      LG_NOTE+=("$f:$n: env_file (dev only: allowed; the file reaches that service whole)")
    fi
  done <<< "$(grep -nE '(^|[{,[:space:]])env_file[[:space:]]*:' "$f" | grep -vE '^[0-9]+:[[:space:]]*#')"
  while IFS=: read -r n line; do
    [[ -z "$n" ]] && continue
    if (( strict )); then
      LG_ERR+=("$f:$n: !reset/!override undo Oliva's settings (OD3). The layer can only add: a new variable, a new volume target, depends_on, labels")
    else
      LG_NOTE+=("$f:$n: !reset/!override (dev only: allowed)")
    fi
  done <<< "$(grep -nE '!(reset|override)([[:space:]]|$)' "$f" | grep -vE '^[0-9]+:[[:space:]]*#')"
}

# _lg_image_hc <image>: the image's own HEALTHCHECK → test | disabled | none | absent (not on this host)
_lg_image_hc() {
  local out
  out="$(docker image inspect -f '{{if .Config.Healthcheck}}{{range .Config.Healthcheck.Test}}{{.}} {{end}}{{else}}-{{end}}' "$1" 2>/dev/null)" \
    || { echo absent; return; }
  case "$out" in
    -) echo none ;;
    NONE*) echo disabled ;;
    *) echo test ;;
  esac
}

# _lg_judge <facts> <file> <strict 0|1> <stack> <project> <mode> <prev view…>: the rules of OD3, OD4, OD7, OD8
# on what one file adds and changes. Appends to LG_ERR, LG_NOTE, LG_LINES, LG_ADDED; counts LG_NADD, LG_NMOD.
_lg_judge() {
  local facts="$1" f="$2" strict="$3" stack="$4" proj="$5" mode="$6"; shift 6
  local tag; tag="$(oliva_stack_tag "$stack")"
  local -A img build restart cname nmode hc nets ports binds modk envs vols deps labs
  local kind sv a b c d e line
  local oliva_vars app_vars
  while IFS=$'\t' read -r kind sv a b c d e; do
    case "$kind" in
      ADD) LG_ADDED+=("$sv") ;;
      A) case "$a" in
           image) img[$sv]="$b" ;; build) build[$sv]=1 ;; restart) restart[$sv]="$b" ;;
           container_name) cname[$sv]="$b" ;; network_mode) nmode[$sv]="$b" ;; hc) hc[$sv]="$b" ;;
           net) nets[$sv]="${nets[$sv]:-}${nets[$sv]:+,}$b" ;; port) ports[$sv]="${ports[$sv]:-}${ports[$sv]:+,}$b" ;;
           bind) binds[$sv]="${binds[$sv]:-}""$b"$'\x1f'"$c"$'\x1f'"$d"$'\x1f'"$e"$'\n' ;;
         esac ;;
      MOD) modk[$sv]+="${modk[$sv]:+ }$a" ;;
      ENV) envs[$sv]+="$a"$'\x1f'"$b"$'\n' ;;
      VOL) vols[$sv]+="$a"$'\x1f'"$b"$'\x1f'"$c"$'\x1f'"$d"$'\x1f'"$e"$'\n' ;;
      DEP) deps[$sv]+="$a"$'\x1f'"$b"$'\n' ;;
      LAB) labs[$sv]+="$a"$'\x1f'"$b"$'\n' ;;
      GONE) LG_ERR+=("$sv: $f removes one of Oliva's services from the stack (OD3: a layer only adds; a slot is replaced by declaring it)") ;;
      TOPNET|TOPVOL)
        local what=network; [[ "$kind" == TOPVOL ]] && what=volume
        if [[ "$b" == yes ]]; then
          LG_ERR+=("$what \"$sv\": external in $f: a host-wide name shared with other projects (OD7). Use a network/volume of the project's own, without external or name:")
        elif [[ -n "$a" && "$a" != "${proj}_$sv" ]]; then
          LG_ERR+=("$what \"$sv\": name: $a in $f: global to the Docker daemon, it collides with the next app that writes it. Drop name: (Compose names it ${proj}_$sv)")
        fi ;;
    esac
  done <<< "$facts"

  # ── services the file adds ──
  local s reserved onames
  reserved=" $(awk '$1 == "reserved" { printf "%s ", $2 }' "$LG_DATA" 2>/dev/null)"
  onames=" $(_lg_oliva_names | tr '\n' ' ')"
  for s in "${LG_ADDED[@]:${LG_ADDED_FROM:-0}}"; do
    local desc health=""
    # Added, yet named like one of Oliva's services: that service is not in this stack (its slot is absent).
    [[ "$onames" == *" $s "* ]] && LG_ERR+=("$(_lg_absent_msg "$s" "$f" "a service of that name")")
    [[ -n "${cname[$s]:-}" ]] && LG_ERR+=("$s: container_name in $f: global to the Docker daemon, it collides with the next app (and with this app's staging). Drop it: Compose names the container")
    [[ -n "${nmode[$s]:-}" ]] && LG_ERR+=("$s: network_mode in $f takes it out of the app's network (OD7). Use networks: [app_network]")
    [[ "$reserved" == *" $s "* ]] && LG_ERR+=("$s: a reserved name (an infra service on data_net): a layer service called \"$s\" would take that name over in this app's own connection strings (OD7, M19). Rename it")
    if [[ ",${nets[$s]:-}," == *",proxy_net,"* || ",${nets[$s]:-}," == *",data_net,"* ]]; then
      LG_ERR+=("$s: on proxy_net/data_net in $f: shared by every app on the host, its name would answer for them (OD7, M19). The edge reaches an app service through the gateway (gateway/app.d/*.caddy)")
    fi
    if [[ -z "${nmode[$s]:-}" && ",${nets[$s]:-}," != *",app_network,"* ]]; then
      if (( strict )); then LG_ERR+=("$s: not on app_network in $f: Oliva's services cannot reach it, and up --wait stays green (OD7, M8). Add  networks: [app_network]")
      else LG_NOTE+=("$s: not on app_network (dev only: Oliva's services cannot reach it)"); fi
    fi
    if [[ -n "${build[$s]:-}" ]]; then
      if [[ -z "${img[$s]:-}" ]]; then
        LG_ERR+=("$s: builds with no image: in $f: dev and production builds of one project share ${proj}-$s:latest (M6). Add  image: \${COMPOSE_PROJECT_NAME}-$s:\${OLIVA_STACK:-dev}")
      elif [[ "${img[$s]}" != "${proj}-$s:$tag" ]] || ! _lg_probe_tag "$s" "$@"; then
        LG_ERR+=("$s: builds with image: ${img[$s]} in $f: an image: on a service that builds is the tag the build writes, host-wide (M4). Write exactly  image: \${COMPOSE_PROJECT_NAME}-$s:\${OLIVA_STACK:-dev}")
      fi
      desc="built here (${img[$s]:-?})"
    else
      desc="${img[$s]:-?}"
    fi
    # Healthcheck (OD4-B): a restart policy without one passes up --wait as Healthy in a crash loop (M11).
    local h="${hc[$s]:-none}"
    if [[ "$h" == none && -n "${img[$s]:-}" ]]; then
      case "$(_lg_image_hc "${img[$s]}")" in
        test) h=image ;; disabled) h=disabled ;; absent) h=absent ;;
      esac
    fi
    case "$h" in
      test) health="healthcheck" ;; image) health="healthcheck (image)" ;;
      disabled) health="healthcheck disabled" ;; none) health="no healthcheck" ;; absent) health="healthcheck not known (image not on this host)" ;;
    esac
    case "${restart[$s]:-}" in
      always|unless-stopped|on-failure*)
        if [[ "$h" == none || "$h" == disabled ]]; then
          if (( strict )); then LG_ERR+=("$s: restart: ${restart[$s]} with $health in $f: a crash loop passes up --wait as Healthy (M11). Add a healthcheck: (or drop the restart policy)")
          else LG_NOTE+=("$s: restart: ${restart[$s]} with $health (dev only: a crash loop looks healthy)"); fi
        elif [[ "$h" == absent ]]; then
          if [[ "$mode" == deploy ]]; then LG_ERR+=("$s: its image ${img[$s]} is not on this host after build and pull: its healthcheck cannot be checked")
          else LG_WARN=1; LG_NOTE+=("$s: healthcheck not checked: ${img[$s]} is not on this host yet (build or pull it)"); fi
        fi ;;
      "") [[ "$h" == none || "$h" == disabled ]] && LG_NOTE+=("$s: no restart policy and $health: a crash after it started leaves it down, unseen") ;;
    esac
    [[ -n "${ports[$s]:-}" ]] && LG_NOTE+=("$s: publishes host port(s) ${ports[$s]}")
    _lg_binds "$s" "${binds[$s]:-}" "$f" "$strict" "$stack"
    LG_LINES+=("   + $s  $desc  networks: ${nets[$s]:-${nmode[$s]:+network_mode}}  $health")
  done

  # ── Oliva's services the file changes ──
  local k changed ok
  for s in $(printf '%s\n' "${!modk[@]}" | sort); do
    changed=""
    LG_NMOD=$((LG_NMOD + 1))
    for k in ${modk[$s]}; do
      case "$k" in
        environment)
          local nm st app_list oliva_list items=""
          [[ -z "${app_vars+x}" ]] && app_vars="$(_lg_app_vars)" && oliva_vars="$(_lg_oliva_vars)"
          while IFS=$'\x1f' read -r nm st; do
            [[ -z "$nm" ]] && continue
            items+="${items:+,}$nm"
            if (( ! strict )); then continue; fi
            if [[ "$st" == removed ]]; then
              LG_ERR+=("$s: $f removes $nm from Oliva's service (OD3: a layer only adds)")
            elif grep -qxF "$nm" <<< "$oliva_vars"; then
              LG_ERR+=("$s: $f sets $nm, one of Oliva's variables (OD3, M3: APP_ENV: dev flipped production). Oliva's variables go in .env, where ./oliva env check sees them")
            elif ! grep -qxF "$nm" <<< "$app_vars"; then
              LG_ERR+=("$s: $f sets $nm, which the app's env.manifest does not declare (OD3: only the app's own variables). If it is the app's: add  $nm $(oliva_service_slot "$s" 2>/dev/null || echo "$s") plain -  to env.manifest")
            fi
          done <<< "${envs[$s]:-}"
          changed+="${changed:+; }environment: $items" ;;
        volumes)
          local t st2 ty src ro items=""
          while IFS=$'\x1f' read -r t st2 ty src ro; do
            [[ -z "$t" ]] && continue
            items+="${items:+,}$t"
            (( strict )) || continue
            if [[ "$st2" == new ]]; then
              _lg_binds "$s" "$ty"$'\x1f'"$src"$'\x1f'"$t"$'\x1f'"$ro"$'\n' "$f" "$strict" "$stack"
            else
              LG_ERR+=("$s: $f $( [[ "$st2" == removed ]] && echo removes || echo replaces ) Oliva's mount on $t (OD3: it would hide what the slot is). Mount on a new target")
            fi
          done <<< "${vols[$s]:-}"
          changed+="${changed:+; }volumes: $items" ;;
        depends_on|labels)
          local list="${deps[$s]:-}" nm2 st3 items=""
          [[ "$k" == labels ]] && list="${labs[$s]:-}"
          while IFS=$'\x1f' read -r nm2 st3; do
            [[ -z "$nm2" ]] && continue
            items+="${items:+,}$nm2"
            if (( strict )) && [[ "$st3" != new ]]; then
              LG_ERR+=("$s: $f $( [[ "$st3" == removed ]] && echo removes || echo changes ) Oliva's $k entry $nm2 (OD3: a layer only adds)")
            fi
          done <<< "$list"
          changed+="${changed:+; }$k: $items" ;;
        container_name|network_mode)
          LG_ERR+=("$s: $k on Oliva's service in $f: isolation (global to the daemon / out of the app's network). Remove it")
          changed+="${changed:+; }$k" ;;
        image|build)
          if (( strict )); then LG_ERR+=("$s: $f changes $k: that replaces the slot's implementation (OD3, M4: image: renames a host-wide tag). Replacing a slot is declared, not layered")
          elif [[ "$k" == image ]]; then LG_ERR+=("$s: image: on Oliva's building service in $f renames the tag its build writes, host-wide (M4). Remove it")
          fi
          changed+="${changed:+; }$k" ;;
        networks)
          if (( strict )); then LG_ERR+=("$s: $f changes networks on Oliva's service: it could join proxy_net (OD3, M8). Remove it")
          fi
          changed+="${changed:+; }networks" ;;
        *)
          (( strict )) && LG_ERR+=("$s: $f changes $k on Oliva's service: not something a layer may change (OD3: environment of the app's own, new volume targets, depends_on, labels; nothing else). Remove it")
          changed+="${changed:+; }$k" ;;
      esac
    done
    LG_LINES+=("   ~ $s  $changed")
  done
}

# _lg_binds <svc> <entries> <file> <strict> <stack>: a writable bind of the checkout in compose.app.yml
# stops a staging deploy (production and staging share the directory on one host: OD3, OD8-F).
_lg_binds() {
  local s="$1" entries="$2" f="$3" strict="$4" stack="$5" ty src t ro
  (( strict )) || return 0
  while IFS=$'\x1f' read -r ty src t ro; do
    [[ "$ty" == bind && "$ro" == rw ]] || continue
    [[ "$src" == "$PWD" || "$src" == "$PWD"/* ]] || continue
    if [[ "$stack" == staging ]]; then
      LG_ERR+=("$s: a writable bind of the checkout (${src#"$PWD"/} → $t) in $f: production and staging on this host would write the same directory. Use a named volume (one per project), or :ro")
    else
      LG_NOTE+=("$s: writes into the checkout (${src#"$PWD"/} → $t): a staging deploy will refuse it (shared with production)")
    fi
  done <<< "$entries"
}

# _lg_probe_tag <svc> <view…>: the image tag follows OLIVA_STACK (a literal tag that happens to match the
# current stack would make dev and production share it).
_lg_probe_tag() {
  local s="$1" out; shift
  local -a v=("$@")
  v[1]="OLIVA_STACK=oliva-lg-probe"        # the view starts: env OLIVA_STACK=<tag> docker compose …
  out="$("${v[@]}" config "$s" 2>/dev/null | awk -v s="  $s:" '$0 == s { b = 1; next } /^  [^ ]/ { b = 0 } b && /^    image:/ { print $2 }')" || return 1
  [[ "$out" == *:oliva-lg-probe ]]
}

oliva_service_slot() {   # the slot a service belongs to (scripts/oliva/slot-services.txt), when any
  awk -v s="$1" '!/^#/ { for (i = 2; i <= NF; i++) if ($i == s) { print $1; exit_ = 1 } } END { exit !exit_ }' scripts/oliva/slot-services.txt 2>/dev/null
}

# The first line of Compose's error that is not one of its warnings (an unset variable is warned first).
_lg_compose_error() { grep -v 'level=warning' "$1" | sed -n 1p; }

# A service of Oliva's that this app's stack does not have, because a slot it needs is absent (scaffolding B8).
# The layer cannot touch it (Compose: "has neither an image nor a build context", or "depends on undefined
# service"), and must not define one of that name: that would replace the slot through the layer, without its
# declaration, its card or the image gate.
_lg_oliva_names() { awk '!/^[[:space:]]*#/ && NF { for (i = 2; i <= NF; i++) print $i }' scripts/oliva/slot-services.txt 2>/dev/null; }
# _lg_absent_msg <svc> <file> <what the file does with it>
_lg_absent_msg() {
  local svc="$1" f="$2" what="$3" owner gone fix="" s
  owner="$(oliva_service_slot "$svc")"
  gone="$(oliva_states | sed -n 's/=absent$//p' | tr '\n' ' ')"
  # Its own slot absent: that one is the reason. Else (worker, its slot present) one of the others it needs.
  local why="$gone"; [[ " $gone " == *" $owner "* ]] && why="$owner"
  for s in $why; do
    case "$s" in
      queue|realtime|scheduler|frontend) fix+="${fix:+, }./oliva slot $s default" ;;
      *) fix+="${fix:+, }the $s is chosen at birth (./oliva init --$s=…)" ;;
    esac
  done
  echo "$svc: $what in $f, but it is one of Oliva's services ($owner slot) and this app's stack has no $svc: $([[ "$why" == "$owner" ]] && echo "the $owner is absent" || echo "a slot it needs is absent (absent here: ${gone% })"). Remove it from $f; to have it: ${fix:-.oliva-app says nothing absent}"
}
# _lg_absent_from_error <error file> <file>: Compose's error names one of those services → the message above.
_lg_absent_from_error() {
  local line svc what
  line="$(_lg_compose_error "$1")"
  if [[ "$line" =~ service\ \"([^\"]+)\"\ has\ neither\ an\ image\ nor\ a\ build ]]; then
    svc="${BASH_REMATCH[1]}"; what="a key on it"
  elif [[ "$line" =~ depends\ on\ undefined\ service\ \"([^\"]+)\" ]]; then
    svc="${BASH_REMATCH[1]}"; what="named in a depends_on"
  else return 1; fi
  grep -qx -- "$svc" <<< "$(_lg_oliva_names)" || return 1
  _lg_absent_msg "$svc" "$2" "$what"
}

layer_guard() {
  local mode="${1:-verify}" stack="${2:-}"; shift 2 || true
  local prev cur cfg_o cfg_a cfg_d err proj msg
  LG_ERR=(); LG_NOTE=(); LG_LINES=(); LG_ADDED=(); LG_NMOD=0; LG_WARN=0; LG_SUMMARY=""
  oliva_compose_views "$stack" "$@" || return 1
  err="$(mktemp)"
  if ! cfg_o="$("${OLIVA_VIEW_OLIVA[@]}" --profile '*' config 2>"$err")"; then
    echo "!! layer: Oliva's $stack stack does not resolve: $(_lg_compose_error "$err")" >&2; rm -f "$err"; return 1
  fi
  if ! cfg_a="$("${OLIVA_VIEW_APP[@]}" --profile '*' config 2>"$err")"; then
    if msg="$(_lg_absent_from_error "$err" compose.app.yml)"; then echo "!! $msg" >&2
    else echo "!! layer: compose.app.yml does not resolve in the $stack stack: $(_lg_compose_error "$err")" >&2; fi
    rm -f "$err"; return 1
  fi
  if (( ${#OLIVA_VIEW_DEV[@]} )) && ! cfg_d="$("${OLIVA_VIEW_DEV[@]}" --profile '*' config 2>"$err")"; then
    if msg="$(_lg_absent_from_error "$err" compose.override.yml)"; then echo "!! $msg" >&2
    else echo "!! layer: compose.override.yml does not resolve: $(_lg_compose_error "$err")" >&2; fi
    rm -f "$err"; return 1
  fi
  rm -f "$err"
  proj="$(awk '/^name:/ { print $2 }' <<< "$cfg_a")"
  [[ -n "$proj" ]] || { echo "!! layer: cannot read the project name from the $stack stack's config" >&2; return 1; }

  local -a heads=()
  local facts n0 nmod0
  # compose.app.yml: every stack, strict rules
  _lg_text_rules compose.app.yml 1
  facts="$(_lg_facts <(_lg_flatten <<< "$cfg_o") <(_lg_flatten <<< "$cfg_a") | sort)"
  LG_ADDED_FROM=0; nmod0=$LG_NMOD
  _lg_judge "$facts" compose.app.yml 1 "$stack" "$proj" "$mode" "${OLIVA_VIEW_APP[@]}"
  local nadd_app=${#LG_ADDED[@]} nmod_app=$((LG_NMOD - nmod0))
  local -a lines_app=("${LG_LINES[@]}"); LG_LINES=()
  # compose.override.yml: dev only, the relaxed rules (isolation and image: on a building service stay refused)
  local nadd_dev=0 nmod_dev=0; local -a lines_dev=()
  if (( ${#OLIVA_VIEW_DEV[@]} )); then
    _lg_text_rules compose.override.yml 0
    facts="$(_lg_facts <(_lg_flatten <<< "$cfg_a") <(_lg_flatten <<< "$cfg_d") | sort)"
    LG_ADDED_FROM=$nadd_app; nmod0=$LG_NMOD
    _lg_judge "$facts" compose.override.yml 0 "$stack" "$proj" "$mode" "${OLIVA_VIEW_DEV[@]}"
    nadd_dev=$(( ${#LG_ADDED[@]} - nadd_app )); nmod_dev=$((LG_NMOD - nmod0))
    lines_dev=("${LG_LINES[@]}")
  fi

  # The summary (doctor, verify): "2 added (mail, pdf), backend modified (environment)"
  local mods="" l
  for l in "${lines_app[@]}" "${lines_dev[@]}"; do
    [[ "$l" == "   ~ "* ]] || continue
    l="${l#   ~ }"; mods+="${mods:+, }${l%%  *} modified (${l#*  })"
  done
  if (( ${#LG_ADDED[@]} )); then LG_SUMMARY="${#LG_ADDED[@]} added ($(IFS=,; echo "${LG_ADDED[*]}" | sed 's/,/, /g'))"; fi
  [[ -n "$mods" ]] && LG_SUMMARY+="${LG_SUMMARY:+, }$mods"

  if [[ "$mode" == doctor ]]; then
    [[ -n "$LG_SUMMARY" ]] && echo "   layer  $LG_SUMMARY"
  else
    if (( nadd_app || nmod_app )) || [[ ${#LG_ERR[@]} -gt 0 && ${#lines_dev[@]} -eq 0 ]]; then
      echo ">> layer (compose.app.yml, $stack): $nadd_app service(s) added, $nmod_app of Oliva's modified"
      (( ${#lines_app[@]} )) && printf '%s\n' "${lines_app[@]}"
    fi
    if (( nadd_dev || nmod_dev )); then
      echo ">> layer (compose.override.yml, dev only): $nadd_dev service(s) added, $nmod_dev of Oliva's modified"
      printf '%s\n' "${lines_dev[@]}"
    fi
    (( ${#LG_NOTE[@]} )) && printf '   %s\n' "${LG_NOTE[@]}"
  fi
  if (( ${#LG_ERR[@]} )); then
    printf '!! %s\n' "${LG_ERR[@]}" >&2
    return 1
  fi
  return 0
}

# layer_dockerfiles: the Dockerfiles the services the app adds (in compose.app.yml, and in compose.override.yml
# for dev) build, one path per line, relative to the project when inside it; Oliva's own services are not
# listed (Oliva lints those). For CI's hadolint, which is not blocking on them (OD9-7: the app's files).
# → 1 when a stack does not resolve.
layer_dockerfiles() {
  local st cfg
  for st in dev prod; do
    oliva_compose "$st" || return 1
    cfg="$("${OLIVA_COMPOSE[@]}" --profile '*' config 2>/dev/null)" || { echo "!! layer: the $st stack does not resolve" >&2; return 1; }
    awk -v root="$PWD" -v map="scripts/oliva/slot-services.txt" '
      BEGIN { while ((getline l < map) > 0) { if (l ~ /^#/) continue; n = split(l, f, /[ \t]+/); for (i = 2; i <= n; i++) oliva[f[i]] = 1 } }
      /^[^ ]/ { top = $0; next } top != "services:" { next }
      /^  [^ ]/ { flush(); s = $1; sub(/:$/, "", s); gsub(/"/, "", s); ctx = ""; df = ""; next }
      /^      context: / { ctx = substr($0, index($0, ":") + 2) }
      /^      dockerfile: / { df = substr($0, index($0, ":") + 2) }
      function flush(  p) {
        if (s == "" || ctx == "" || (s in oliva)) return
        p = (df ~ /^\//) ? df : ctx "/" (df == "" ? "Dockerfile" : df)
        if (index(p, root "/") == 1) p = substr(p, length(root) + 2)
        print p
      }
      END { flush() }' <<< "$cfg"
  done | sort -u
}

# layer_status <compose command…>: after `up --wait`, one line about the services the app's layer added
# (LG_ADDED, from the layer_guard run before `down`). Silent with no layer.
layer_status() {
  (( ${#LG_ADDED[@]} )) || return 0
  local s st out="" ps
  ps="$("$@" ps --format '{{.Service}}\t{{.State}}\t{{.Health}}' 2>/dev/null)" || ps=""
  for s in "${LG_ADDED[@]}"; do
    st="$(awk -F'\t' -v s="$s" '$1 == s { print ($3 != "" ? $3 : $2 ", not checked"); exit_ = 1 }' <<< "$ps" | sed -n 1p)"
    out+="${out:+, }$s ${st:-not running}"
  done
  echo "   layer: $out"
}
