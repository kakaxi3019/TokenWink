#!/bin/bash
# No network, account or real session required. Optional input is read locally.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d "${TMPDIR:-/tmp}/TokenWinkChecks.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
flags=(-O -package-name TokenWink -target "$(uname -m)-apple-macosx13.0")
swiftc "${flags[@]}" -whole-module-optimization -emit-module -emit-module-path "$scratch/Core.swiftmodule" \
  -module-name Core -emit-object Sources/Core/*.swift -o "$scratch/Core.o"
ditto assets/Export "$scratch/Export"
swiftc "${flags[@]}" \
  -I "$scratch" "$scratch/Core.o" Sources/TokenWink/{ReplyRenderer,ReplyPreview,PagedPDF,LongImage,ResetMenu}.swift \
  Tests/ExportChecks/main.swift -o "$scratch/check"
"$scratch/check" "$scratch" "$@"
