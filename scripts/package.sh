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
  case "$(lipo -archs "$file")" in
    "x86_64 arm64"|"arm64 x86_64") ;;
    *) echo "Missing architecture in $tool" >&2; exit 1 ;;
  esac
done

# Extract the already signed slices, including the startup helper. This keeps
# each CPU's executable identical to the one in the universal download.
assets=("$name")
for arch in universal arm64 x86_64; do
  if [[ $arch == universal ]]; then
    root="$stage/check"
    dmg=TokenWink.dmg
  else
    root="$stage/$arch"
    dmg="TokenWink-$arch.dmg"
    thin="$root/TokenWink.app"
    ditto "$verified" "$thin"
    for tool in TokenWink Watcher; do
      file="$thin/Contents/MacOS/$tool"
      lipo "$verified/Contents/MacOS/$tool" -thin "$arch" -output "$file"
      test -x "$file"
      test "$(lipo -archs "$file")" = "$arch"
    done
    codesign --verify --deep --strict "$thin"
  fi
  ln -s /Applications "$root/Applications"
  hdiutil create -quiet -volname TokenWink -fs HFS+ -format ULMO -srcfolder "$root" "$stage/$dmg"
  hdiutil verify -quiet "$stage/$dmg"
  assets+=("$dmg")
done

mkdir -p .build/packages
for asset in "${assets[@]}"; do
  (cd "$stage" && stat -f '%N %z bytes' "$asset" && shasum -a 256 "$asset" > "$asset.sha256")
  mv "$stage/$asset" "$stage/$asset.sha256" .build/packages/
  (cd .build/packages && shasum -a 256 -c "$asset.sha256")
done
