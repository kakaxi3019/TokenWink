#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
lang=${1:-zh}
[[ "$lang" == zh || "$lang" == en ]] || exit 2
bin="$PWD/.build/TokenWink.app/Contents/MacOS/TokenWink"
capture() {
  local dir=".build/demo/$lang-$1"
  shift
  mkdir -p "$dir"
  (cd "$dir" && TOKENWINK_LANGUAGE="$lang" "$bin" --preview --dual-quota --demo-running "$@")
}
capture other --high-usage --compact
capture total --compact
capture turn --turn --compact
capture standard --standard --turn
capture light --standard --turn --light
swift scripts/icon.swift --wink-frames
swift scripts/demo.swift "$lang"
if [[ "${2:-}" == --movie ]]; then
  swift scripts/demo.swift --movie "$lang"
  "${FFMPEG:-ffmpeg}" -loglevel error -y -f concat -safe 0 -i ".build/demo/film-$lang/frames.txt" \
    -vf "fps=25,scale=1866:1080,pad=1920:1080:27:0:color=0xededef,format=yuv420p" \
    -t 29.8 -c:v libx264 -crf 15 -preset fast -movflags +faststart -an ".build/demo/TokenWink-$lang.mp4"
fi
