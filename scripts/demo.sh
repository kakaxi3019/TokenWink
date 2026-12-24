#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin="$PWD/.build/TokenBar.app/Contents/MacOS/TokenBar"
capture() {
  local dir=".build/demo/zh-$1"
  shift
  mkdir -p "$dir"
  (cd "$dir" && TOKENBAR_LANGUAGE=zh "$bin" --preview --demo-running "$@")
}
capture other --high-usage --compact
capture total --compact
capture turn --turn --compact
capture standard --standard --turn
capture session --standard
swift scripts/demo.swift
