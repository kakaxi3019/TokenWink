#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/TokenBar.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
if [[ "${1:-v$version}" != "v$version" ]]; then
  echo "Expected tag v$version" >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
arch=$(lipo -archs "$app/Contents/MacOS/TokenBar")
name="TokenBar-$version-macos-${arch// /-}.zip"
mkdir -p .build/packages
ditto -c -k --keepParent --norsrc "$app" ".build/packages/$name"
cd .build/packages
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"
