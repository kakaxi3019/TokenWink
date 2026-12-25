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
  check "$lang-zero" preview --standard --exhausted
  check "$lang-dual-zero" preview --standard --dual-quota --exhausted --light --multi-window --blank-title
  check "$lang-multi" preview --standard --dual-quota --multi-window --light
  check "$lang-pinned" preview --persistent --pinned --low-quota
done

# Check both marker shape and placement
# without tying the test to font rasterization, display scale or an exact RGB.
swift - <<'SWIFT'
import AppKit

for lang in ["en", "zh"] {
  for dual in [false, true] {
    let name = dual ? "dual-zero" : "zero"
    let url = URL(fileURLWithPath: "\(lang)-\(name)/preview.png")
    guard let image = NSBitmapImageRep(data: try Data(contentsOf: url)) else {
      fatalError("Invalid preview: \(name)")
    }
    let mid = image.pixelsWide / 2
    func coral(_ x: Int, _ y: Int) -> Bool {
      guard let c = image.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
      return c.redComponent > c.greenComponent + 0.2
    }
    let bottom = image.pixelsHigh - 2
    precondition(coral(mid, bottom) && !coral(mid + 24, bottom), "Missing or oversized zero marker")
    precondition(coral(mid, 1) == !dual, "Wrong upper quota marker")
  }
}
SWIFT
