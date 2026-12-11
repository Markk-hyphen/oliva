#!/usr/bin/env bash
#
# OM1–OM4 probe (scaffolding runbook): the Compose behaviours the slot assembly rests on, asserted on the
# Compose that runs it (CI: both ends, job compose-ends). `config` only, no containers.
#
#   tests/scaffolding/compose-probe.sh [workdir]
set -uo pipefail
W="${1:-$(mktemp -d)}"; rm -rf "$W"; mkdir -p "$W"; W="$(cd "$W" && pwd -P)"; cd "$W" || exit 1
FAILS=0; ok() { echo "   PASS  $*"; }; bad() { echo "   FAIL  $*"; FAILS=$((FAILS+1)); }
echo "   Compose $(docker compose version --short)"
svc() { printf 'services:\n  %s:\n    image: busybox:1.36\n' "$1"; }
valid() { docker compose "$@" config --services >/dev/null 2>"$W/err"; }
# OM1 — include interpolates a variable in its path (shell and .env)
mkdir -p om1/parts && cd om1 && svc a > parts/a.yml && svc b > parts/b.yml
printf 'include:\n  - parts/${B_FILE:-a}.yml\n' > compose.yaml
[[ "$(docker compose config --services 2>/dev/null)" == a ]] && [[ "$(B_FILE=b docker compose config --services 2>/dev/null)" == b ]] \
  && { echo B_FILE=b > .env; [[ "$(docker compose config --services 2>/dev/null)" == b ]]; } \
  && ok "OM1 include interpolates its path, from the shell and from .env" || bad "OM1 include path interpolation"
cd "$W"
# OM2 — depends_on an undefined service invalidates the project; required: false does not save it
mkdir om2 && cd om2
printf 'services:\n  b:\n    image: busybox:1.36\n    depends_on: [a]\n' > c1.yml
printf 'services:\n  b:\n    image: busybox:1.36\n    depends_on:\n      a: {condition: service_started, required: false}\n' > c2.yml
! valid -f c1.yml && grep -q 'depends on undefined service' "$W/err" && ok "OM2 depends_on an undefined service: the project is invalid" || bad "OM2 undefined dependency accepted"
! valid -f c2.yml && ok "OM2 … and required: false does not save it" || bad "OM2 required:false accepted"
cd "$W"
# OM3 — a nested include resolves paths against the including file's directory
mkdir -p om3/compose/slots om3/elsewhere && cd om3 && svc a > compose/slots/a.yml
printf 'include:\n  - path:\n      - slots/a.yml\n' > compose/state.yml           # relative to the file
printf 'include:\n  - compose/state.yml\n' > compose.yaml
[[ "$(docker compose config --services 2>/dev/null)" == a ]] && [[ "$(cd elsewhere && docker compose --project-directory .. config --services 2>/dev/null)" == a ]] \
  && [[ "$(cd compose/slots && docker compose config --services 2>/dev/null)" == a ]] && ok "OM3 nested include, paths relative to the including file: works from the root and from foreign cwds" || bad "OM3 relative-to-file include"
printf 'include:\n  - path:\n      - compose/slots/a.yml\n' > compose/state.yml   # written relative to the root
! (cd elsewhere && docker compose --project-directory .. config --services >/dev/null 2>&1) && ok "OM3 … a root-relative path in the nested file fails" || bad "OM3 root-relative path accepted (rule unproven here)"
cd "$W"
# OM4 — a profile-gated service depending on an undefined one: fine off, invalid on and with '*'
mkdir om4 && cd om4
printf 'services:\n  x:\n    image: busybox:1.36\n  w:\n    image: busybox:1.36\n    profiles: [queues]\n    depends_on: [rabbitmq]\n' > c.yml
valid -f c.yml && ok "OM4 profile off: valid" || bad "OM4 profile off invalid"
! valid -f c.yml --profile queues && ok "OM4 profile on: invalid" || bad "OM4 profile on accepted"
! valid -f c.yml --profile '*' && ok "OM4 --profile '*' (every down/deploy): invalid" || bad "OM4 '*' accepted"
echo; (( FAILS == 0 )) && { echo "compose-probe: every assertion held"; rm -rf "$W"; exit 0; }; echo "compose-probe: $FAILS failed; kept in $W"; exit 1
