#!/bin/bash
# Run on a logged-in Mac after scripts/build.sh. All fixtures are synthetic.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/.build/TokenWink.app/Contents/MacOS/TokenWink"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
check() {
  local name=$1 strip=$2
  shift 2
  mkdir "$name"
  (
    cd "$name"
    "$app" --preview "$@"
    for f in "$strip.png" details.png; do
      test -s "$f"
      sips -g pixelWidth -g pixelHeight "$f" | awk '
        /pixelWidth:/ { w=$2 }
        /pixelHeight:/ { h=$2 }
        END { exit !(w>100 && h>10 && w<=2400 && h<=1600) }'
    done
  )
}
for lang in en zh; do
  export TOKENWINK_LANGUAGE="$lang"
  check "$lang-standard" preview --standard --dual-quota --turn
  check "$lang-overflow" narrow --all --narrow --light --warning --unpriced
  check "$lang-external" preview --compact --third-party --light
  check "$lang-pinned" preview --persistent --pinned --low-quota
done
