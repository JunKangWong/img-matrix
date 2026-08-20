#!/usr/bin/env bash
# img-matrix.sh — compare declared container images across two clusters.
# Read-only: runs `kubectl get` and nothing else.
set -uo pipefail

usage() {
  cat >&2 <<'EOF'
usage: img-matrix.sh [-t] [-d] [-l] [-C] <kubeconfig-a> <kubeconfig-b>

  -t  compare tags only (strip image name and registry)
  -d  show drifted rows only
  -l  shade for a light terminal background
  -C  disable colour and shading
EOF
  exit 2
}

tags_only=0 drift_only=0 light=0 no_colour=0
while getopts ":tdlCh" o; do
  case $o in
    t) tags_only=1 ;;
    d) drift_only=1 ;;
    l) light=1 ;;
    C) no_colour=1 ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ $# -eq 2 ] || usage

for f in "$1" "$2"; do
  [ -r "$f" ] || { echo "cannot read: $f" >&2; exit 3; }
done

colour=1
[ -t 1 ] || colour=0
[ -n "${NO_COLOR:-}" ] && colour=0
[ "$no_colour" -eq 1 ] && colour=0

ABSENT="(absent)"

# ---------- collect ----------

dump() {
  kubectl --kubeconfig "$1" get deploy,sts,ds -A \
    -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"\t"}{range .spec.template.spec.containers[*]}{.image}{","}{end}{"\n"}{end}' \
  || return 1
}

# Strip registry hosts, optionally strip image names, dedupe repeated containers.
clean() {
  sed -E 's#[a-z0-9.-]+\.(azurecr\.io|io|com)/##g' \
  | if [ "$tags_only" -eq 1 ]; then sed -E 's#[^,\t]*:##g'; else cat; fi \
  | awk -F'\t' 'BEGIN { OFS = "\t" }
      {
        n = split($2, c, ","); delete seen; out = ""
        for (i = 1; i <= n; i++)
          if (c[i] != "" && !seen[c[i]]++)
            out = (out == "" ? c[i] : out " " c[i])
        print $1, out
      }' \
  | LC_ALL=C sort
}

a=$(mktemp) b=$(mktemp)
trap 'rm -f "$a" "$b"' EXIT

dump "$1" | clean > "$a" || { echo "failed reading cluster A: $1" >&2; exit 4; }
dump "$2" | clean > "$b" || { echo "failed reading cluster B: $2" >&2; exit 4; }

label_a=$(basename "$1" | sed -E 's/\.(yaml|yml)$//')
label_b=$(basename "$2" | sed -E 's/\.(yaml|yml)$//')

merged=$(join -t$'\t' -a1 -a2 -e "$ABSENT" -o 0,1.2,2.2 "$a" "$b")

# ---------- render ----------

printf '%s\n' "$merged" | awk -F'\t' \
    -v la="$label_a" -v lb="$label_b" -v abs="$ABSENT" \
    -v colour="$colour" -v light="$light" -v drift_only="$drift_only" '
function repeat(s, n,   r) { r = ""; while (n-- > 0) r = r s; return r }
function pad(s, n)         { return s repeat(" ", n - length(s)) }

# Foreground-only reset. A full reset would clear the row background too.
function cell(s, w, c) { return c s (c == "" ? "" : FG) repeat(" ", w - length(s)) }

BEGIN {
  if (colour) {
    RED = "\033[31m"
    DIM = light ? "\033[38;5;245m" : "\033[38;5;244m"
    BLD = "\033[1m"
    FG  = "\033[39m\033[22m"      # reset colour + weight, keep background
    BG  = light ? "\033[48;5;255m" : "\033[48;5;236m"
    OFF = "\033[0m"
  }
  w1 = length("WORKLOAD"); w2 = length(la); w3 = length(lb)
}

{
  n++
  key[n] = $1; va[n] = $2; vb[n] = $3
  same[n] = ($2 == $3)
  if (!same[n]) drift++
  if ($2 == abs || $3 == abs) missing++

  if (drift_only && same[n]) next
  shown[n] = 1
  if (length($1) > w1) w1 = length($1)
  if (length($2) > w2) w2 = length($2)
  if (length($3) > w3) w3 = length($3)
}

END {
  if (n == 0) { print "no workloads found in either cluster"; exit }

  print "┌─" repeat("─", w1) "─┬─" repeat("─", w2) "─┬─" repeat("─", w3) "─┬───┐"
  printf "│ %s │ %s │ %s │   │\n", \
    cell("WORKLOAD", w1, BLD), cell(la, w2, BLD), cell(lb, w3, BLD)
  print "├─" repeat("─", w1) "─┼─" repeat("─", w2) "─┼─" repeat("─", w3) "─┼───┤"

  for (i = 1; i <= n; i++) {
    if (!shown[i]) continue
    r++
    bg   = (r % 2 == 0) ? BG : ""
    ca   = (va[i] == abs) ? DIM : ""
    cb   = (vb[i] == abs) ? DIM : ""
    kc   = same[i] ? DIM : ""
    mark = same[i] ? " " : RED "◆" FG

    printf "%s│ %s │ %s │ %s │ %s │%s\n", bg, \
      cell(key[i], w1, kc), cell(va[i], w2, ca), cell(vb[i], w3, cb), mark, \
      (bg == "" ? "" : OFF)
  }

  print "└─" repeat("─", w1) "─┴─" repeat("─", w2) "─┴─" repeat("─", w3) "─┴───┘"
  printf "%d workloads   %d match   %s%d drift%s   %d absent on one side\n", \
    n, n - drift, (drift ? RED : ""), drift, (drift ? OFF : ""), missing
}
'

# Exit 1 when the two clusters differ.
printf '%s\n' "$merged" | awk -F'\t' '$2 != $3 { d++ } END { exit (d ? 1 : 0) }'