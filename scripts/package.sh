#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/TokenWink.app
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
if [[ "${1:-v$version}" != "v$version" ]]; then
  echo "Expected tag v$version" >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
# Automatic checks verify the native app. Build installers only on demand or for tags.
if [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_EVENT_NAME:-} != workflow_dispatch && ${GITHUB_REF:-} != refs/tags/* ]]; then
  echo "Native signature verified. Skipping installer generation."
  exit 0
fi
case "$(lipo -archs "$app/Contents/MacOS/TokenWink")" in
  arm64) other=x86_64 ;;
  x86_64) other=arm64 ;;
  *) echo "Run scripts/build.sh for a native build first" >&2; exit 1 ;;
esac

# Keep the installer native and the cross-build separate from SwiftPM's host products.
flags=(-c release --scratch-path ".build/cross-$other" --triple "$other-apple-macosx13.0")
swift build "${flags[@]}"
bin=$(swift build "${flags[@]}" --show-bin-path)
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/TokenWink.app"
ditto "$app" "$bundle"
for tool in TokenWink Watcher; do
  out="$bundle/Contents/MacOS/$tool"
  strip -x -o "$stage/$tool" "$bin/$tool"
  lipo -create "$app/Contents/MacOS/$tool" "$stage/$tool" -output "$out"
  chmod 755 "$out"
done
codesign --force --sign - "$bundle/Contents/MacOS/Watcher"
codesign --force --sign - "$bundle"
name=TokenWink.zip
ditto -c -k --keepParent --norsrc "$bundle" "$stage/$name"
ditto -x -k "$stage/$name" "$stage/check"
verified="$stage/check/TokenWink.app"
codesign --verify --deep --strict "$verified"
cmp LICENSE "$verified/Contents/Resources/LICENSE"
for tool in TokenWink Watcher; do
  file="$verified/Contents/MacOS/$tool"
  test -x "$file"
  # Automatic checks verify the native app. Build installers only on demand or for tags.
if [[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_EVENT_NAME:-} != workflow_dispatch && ${GITHUB_REF:-} != refs/tags/* ]]; then
  echo "Native signature verified. Skipping installer generation."
  exit 0
fi
case "$(lipo -archs "$file")" in
    "x86_64 arm64"|"arm64 x86_64") ;;
    *) echo "Missing architecture in $tool" >&2; exit 1 ;;
  esac
done
dmg=TokenWink.dmg
ln -s /Applications "$stage/check/Applications"
hdiutil create -volname TokenWink -fs HFS+ -format UDZO -srcfolder "$stage/check" "$stage/$dmg"
hdiutil verify "$stage/$dmg"
mkdir -p .build/packages
mv "$stage/$name" "$stage/$dmg" .build/packages/
cd .build/packages
for asset in "$name" "$dmg"; do
  shasum -a 256 "$asset" > "$asset.sha256"
  shasum -a 256 -c "$asset.sha256"
done
