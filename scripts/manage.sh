#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="$HOME/Applications/TokenWink.app"
bundle=io.github.kakaxi3019.TokenBar
label="$bundle.Watcher"
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
case "${1:-}" in
  install|uninstall) ;;
  *) echo "Usage: $0 install [--manual] | uninstall" >&2; exit 2 ;;
esac
# The old and new bundles share preferences and a single launchd service.
installed="$app"
legacy="$HOME/Applications/TokenBar.app"
if [[ ! -L "$legacy" && -d "$legacy" && "$(plutil -extract CFBundleIdentifier raw "$legacy/Contents/Info.plist" 2>/dev/null || true)" = "$bundle" ]]; then
  if [[ -e "$app" ]]; then
    echo "Two installations found. Keep only one copy in ~/Applications before continuing." >&2
    exit 1
  fi
  installed="$legacy"
fi
if [[ -L "$app" || ( -e "$app" && "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null || true)" != "$bundle" ) ]]; then
  echo "Refusing to replace an unrelated application at $app" >&2
  exit 1
fi
executable=TokenWink
if [[ -d "$installed" ]]; then
  executable=$(plutil -extract CFBundleExecutable raw "$installed/Contents/Info.plist")
  [[ "$executable" = TokenWink || "$executable" = TokenBar ]] || exit 1
fi
if [[ -L "$agent" || ( -e "$agent" && "$(plutil -extract Label raw "$agent" 2>/dev/null || true)" != "$label" ) ]]; then
  echo "Unexpected launch agent at $agent" >&2
  exit 1
fi
if [[ -f "$agent" ]]; then
  tool=$(plutil -extract ProgramArguments.0 raw "$agent" 2>/dev/null || true)
  if [[ "$tool" != "$app/Contents/MacOS/Watcher" && "$tool" != "$legacy/Contents/MacOS/Watcher" ]]; then
    echo "The startup service belongs to another installation. Disable it in that copy first." >&2
    exit 1
  fi
fi
if [[ "$1" = install ]]; then
  [[ "${2:-}" = "" || "${2:-}" = --manual ]] || exit 2
  # Preserve manual startup on upgrades, including a switch made in the app.
  manual=false
  if [[ "${2:-}" = --manual || ( -d "$installed" && ! -f "$agent" ) ]]; then manual=true; fi
  scripts/build.sh
  mkdir -p "$HOME/Applications" "$HOME/Library/LaunchAgents"
  stage=$(mktemp -d "$HOME/Applications/.tokenwink.XXXXXXXX")
  ditto .build/TokenWink.app "$stage/TokenWink.app"
  codesign --verify --strict "$stage/TokenWink.app"
fi
if launchctl print "$domain/$label" >/dev/null 2>&1; then
  launchctl bootout "$domain/$label"
fi
if [[ -f "$agent" ]]; then unlink "$agent"; fi
# Stop only the installed executable owned by this user.
was_running=false
for pid in $(pgrep -u "$(id -u)" -x "$executable" || true); do
  if [[ "$(ps -p "$pid" -o comm=)" = "$installed/Contents/MacOS/$executable" ]]; then
    was_running=true
    kill "$pid" 2>/dev/null || true
    # The watcher checks for an existing instance when bootstrapped.
    for ((attempt=0; attempt<60; attempt++)); do
      if ! kill -0 "$pid" 2>/dev/null; then break; fi
      sleep 0.05
    done
    if kill -0 "$pid" 2>/dev/null; then
      echo "TokenWink is still running. Quit it before retrying." >&2
      exit 1
    fi
  fi
done
if [[ "$1" = install ]] && ! defaults read "$bundle" fields >/dev/null 2>&1; then
  if [[ -d "$installed" ]]; then
    defaults write "$bundle" fields -array input miss hit output rate remaining
  elif ! defaults read "$bundle" >/dev/null 2>&1; then
    defaults write "$bundle" stripTheme -string system
    defaults write "$bundle" fields -array input output hit
  fi
fi
if [[ -d "$installed" ]]; then
  backup=$(mktemp -d "${TMPDIR:-/tmp}/TokenWink.XXXXXXXX")
  mv "$installed" "$backup/"
  echo "Previous build moved to $backup"
fi
if [[ "$1" = uninstall ]]; then
  defaults delete "$bundle" 2>/dev/null || true
  echo 'TokenWink removed.'
  exit 0
fi
mv "$stage/TokenWink.app" "$app"
rmdir "$stage"
if [[ "$manual" = false ]]; then
  plutil -create xml1 "$agent"
  plutil -insert Label -string "$label" "$agent"
  plutil -insert ProgramArguments -json '[]' "$agent"
  plutil -insert ProgramArguments.0 -string "$app/Contents/MacOS/Watcher" "$agent"
  plutil -insert RunAtLoad -bool true "$agent"
  plutil -insert KeepAlive -bool true "$agent"
  plutil -insert ProcessType -string Background "$agent"
  launchctl bootstrap "$domain" "$agent"
  # Restore the running app even if Launch Services still lists the old PID.
  if [[ "$was_running" = true ]]; then open -g "$app"; fi
else
  open -g "$app"
fi
echo "Installed $app"
