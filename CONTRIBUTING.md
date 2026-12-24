# Contributing

Use Swift 5.9+ on macOS. Keep all data access local. Do not include raw logs, databases, conversation titles, private paths or credentials in issues, fixtures or screenshots.

## Checks

```bash
swift test -c release -Xswiftc -warnings-as-errors
bash -n scripts/build.sh
bash -n scripts/manage.sh
scripts/build.sh
```

Run `swift format format -i -r Sources Tests` if your toolchain includes swift-format. To regenerate mock screenshots in a logged-in desktop session:

```bash
cd docs
../.build/TokenBar.app/Contents/MacOS/TokenBar --preview
../.build/TokenBar.app/Contents/MacOS/TokenBar --preview --narrow
```

## Design

- Core/Routes follows ownerRoutePath events for the current desktop process. Keep partial lines between reads. A non-local route clears the selection.
- Core/Catalog resolves IDs via read-only SQLite. The selected thread can be older than the recent menu entries. Cache metadata for up to ten seconds and invalidate it on selection changes. The fallback scans local session filenames.
- Core/Usage reads backwards in 32 KiB chunks to locate a usable sample and a turn baseline. After finding a sample, bound further cold lookups to the last 16 MiB. It tracks file identity, size, modification time and the most recent line boundary. Unchanged files need only a metadata check. A cold scan with no valid sample can still reach the beginning. Keep fragment sizes bounded.
- Core/History follows only same-session links with explicit byte limits. Core/APIValue retains six in-memory cursors on the serial pricing queue. Check both cold and warm tab switches. Use synthetic fixtures for tests and screenshots.
- Core/Quota checks up to eight recent sessions every 15 seconds. Never combine quota windows from different snapshots.
- TokenBar owns AppKit UI on the main thread and serializes refreshes off the main thread. Watcher listens for application launches using NSWorkspace.

For reader changes compare bytes read for a cold sample, 100 unchanged refreshes and one append. The tests enforce those invariants without timing assumptions. For UI changes test short and long values, window resizing, hidden state, menu pinning, switching tabs while another thread emits tokens and quitting Codex. Describe tested macOS and Swift versions and remaining limitations in the pull request.

Run all checks with `scripts/check.sh`. The optional [macOS Actions example](docs/macos-ci.yml.example) runs this command on pushes and pull requests. Repository maintainers can enable it by placing it at `.github/workflows/macos.yml` with workflow write permission. CI is not enabled by default.
