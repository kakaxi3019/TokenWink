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
  check "$lang-wait" preview --standard --turn --tool-wait
  check "$lang-standard" preview --standard --dual-quota --turn
  check "$lang-snapshot" preview --standard --snapshot --warning --turn
  check "$lang-snapshot-narrow" narrow --standard --snapshot --light --narrow
  check "$lang-overflow" narrow --all --narrow --light --warning --unpriced
  check "$lang-external" preview --compact --third-party --light
  check "$lang-side" preview --standard --demo-running --side-chat --multi-window --dual-quota
  check "$lang-partial" preview --standard --partial-price --high-usage
  check "$lang-free" preview --free
  check "$lang-weekly" preview --standard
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
    let marker = dual ? bottom : 1
    precondition(coral(mid, marker) && !coral(mid + 24, marker), "Missing or oversized zero marker")
    precondition(!coral(mid, dual ? 1 : bottom), "Duplicate zero marker")

    let sample = dual ? "standard" : "weekly"
    let path = URL(fileURLWithPath: "\(lang)-\(sample)/preview.png")
    let bar = NSBitmapImageRep(data: try Data(contentsOf: path))!
    func lit(_ fraction: Double, bottom: Bool = false) -> Bool {
      let x = Int(Double(bar.pixelsWide) * fraction)
      let c = bar.colorAt(x: x, y: bottom ? bar.pixelsHigh - 2 : 1)!.usingColorSpace(.sRGB)!
      return c.greenComponent > c.redComponent + 0.2
    }
    // Weekly 55% spans the top and wraps the ends. Dual 72%/55% has separate centered strokes.
    precondition(lit(0.5) && lit(0.17) && lit(0.08) == !dual, "Wrong upper progress")
    precondition(lit(0.5, bottom: true) == dual && !lit(0.17, bottom: true), "Wrong lower progress")
  }
}
SWIFT
