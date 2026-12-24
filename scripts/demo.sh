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
  (cd "$dir" && TOKENWINK_LANGUAGE="$lang" "$bin" --preview --demo-running "$@")
}
capture other --high-usage --compact
capture total --compact
capture turn --turn --compact
capture standard --standard --turn
capture session --standard
swift scripts/demo.swift "$lang"
