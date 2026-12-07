#!/bin/sh
set -eu
m=${1:?usage: luinos/manzil-paths.sh <manzil-manifest.json> [home]}
home=${2:-/home/y0usaf}
q() { sed 's/[\\"]/\\&/g; s/.*/    "&" "home\/&"/'; }
printf '(defmfn manzil-home-paths ()\n  (quote (\n'
jq -r --arg h "$home/" '.files[] | [.type, (.source // ""), (.target | ltrimstr($h))] | @tsv' "$m" | while IFS='	' read -r t s r; do
  printf '%s\n' "$r" | q
  if [ "$t" = symlink ] && [ -d "$s" ]; then (cd "$s" && find . ! -type d | sed "s#^\./#$r/#") | q; fi
done
jq -r --arg h "$home/" '[.files[].target | ltrimstr($h) | split("/") | . as $p | range(1; length) | $p[:.] | join("/")] | unique[]' "$m" | q
printf '    )))\n'
