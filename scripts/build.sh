#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
dest=.build/TokenBar.app
mkdir -p "$dest/Contents/MacOS" "$dest/Contents/Resources"
install -m 644 assets/TokenBar.icns "$dest/Contents/Resources/TokenBar.icns"
install -m 755 "$bin/TokenBar" "$dest/Contents/MacOS/TokenBar"
install -m 755 "$bin/Watcher" "$dest/Contents/MacOS/Watcher"
# Strip only the packaged copies. SwiftPM keeps the full binaries and dSYMs.
strip -x "$dest/Contents/MacOS/TokenBar" "$dest/Contents/MacOS/Watcher"
cat > "$dest/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>TokenBar</string>
<key>CFBundleIdentifier</key><string>io.github.kakaxi3019.TokenBar</string>
<key>CFBundleName</key><string>TokenBar</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>TokenBar.icns</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>zh-Hans</string></array>
<key>CFBundleShortVersionString</key><string>0.4.1</string>
<key>CFBundleVersion</key><string>5</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
plutil -lint "$dest/Contents/Info.plist"
codesign --force --sign - "$dest/Contents/MacOS/Watcher"
codesign --force --sign - "$dest"
codesign --verify --strict "$dest"
