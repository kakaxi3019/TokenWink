#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bin="$PWD/.build/TokenBar.app/Contents/MacOS/TokenBar"
mkdir -p .build/demo
capture() {
  local name=$1
  shift
  mkdir -p ".build/demo/$name"
  (cd ".build/demo/$name" && TOKENBAR_LANGUAGE=en "$bin" --preview "$@")
}
capture total
capture turn --turn
capture other --third-party --high-usage
capture warn --warning
capture narrow --all --narrow
swift scripts/demo.swift
