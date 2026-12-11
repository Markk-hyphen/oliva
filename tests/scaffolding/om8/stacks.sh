# files <stack> [absent slots...] → the -f list of the split layout, from present slots
files() {
  local stack="$1"; shift; local absent=" $* " levels l o f
  case "$stack" in dev) levels="base dev";; prod) levels="base prod";; shared) levels="base prod shared";; staging) levels="base prod shared staging";; esac
  local slots="gateway backend scheduler database queue realtime frontend"
  local joints="backend+database backend+queue scheduler+database"
  for l in $levels; do
    for o in $slots; do
      [[ "$absent" == *" $o "* ]] && continue
      if [[ $o == gateway && $l == base ]]; then f=compose.base.yml; else f=compose/$o/$l.yml; fi
      [[ -f $f ]] && printf -- '-f\n%s\n' "$f"
    done
    for o in $joints; do
      a=${o%+*}; b=${o#*+}; [[ "$absent" == *" $a "* || "$absent" == *" $b "* ]] && continue
      f=compose/joints/$o/$l.yml; [[ -f $f ]] && printf -- '-f\n%s\n' "$f"
    done
  done
  printf -- '-f\ncompose.app.yml\n'
}
envf() { [[ "$1" == staging ]] && printf -- '--env-file\n.env\n--env-file\n.env.staging\n'; }
tag() { [[ "$1" == shared ]] && echo prod || echo "$1"; }
