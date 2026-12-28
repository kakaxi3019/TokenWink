# Contributing

Use Swift 5.9+ on macOS. Keep token accounting local. Update checks must stay manual and use only the public GitHub releases API. The only account lookup is the saved-reset check (on the first eligible chat and on menu opens after cache expiry, unless disabled) through the bundled Codex CLI. Keep it read-only and match both the account and user. Never start a model turn, redeem a reset or change account settings on the user’s behalf. Keep the request list covered by the stdio test. Do not include raw logs, databases, conversation titles, private paths or credentials in issues, fixtures or screenshots.

## Before proposing a feature

Use the [five questions](AGENTS.md) to describe a recurring need, the gap in Codex and the cost to people who leave the feature unused.

## Checks

```bash
scripts/check.sh
scripts/check-exports.sh
scripts/package.sh
```

Run the export checks in a logged-in macOS desktop session. The default fixture is synthetic. For a local benchmark, pass an absolute path to a Codex rollout as the only argument. This also samples recent activity from the local catalog. The script tests all five formats on up to two replies, then benchmarks PDF generation and viewport changes on up to 277 replies. Timing excludes compilation. Memory is the test process footprint, excluding WebKit helpers. Viewport timing measures layout updates, not screen frame rates. Compare like-for-like inputs on the same hardware. Do not share private input or exported files.

Run `swift format format -i -r Sources Tests` if your toolchain includes swift-format. To regenerate the README animations in a logged-in desktop session, build the app first and run:

```bash
scripts/demo.sh zh
scripts/demo.sh en
```

Add `--movie` after the language for a silent 1080p MP4 under 30 seconds in `.build/demo/`. This requires FFmpeg with libx264. Set `FFMPEG` to its path if needed. The script uses the built app’s sample bar and hover card, a simulated chat and menus, and captured export windows with fictional data in `scripts/demo-assets/`.

Run `scripts/wink.sh` to generate the standalone single-blink icon in `.build/demo/` as a transparent GIF, transparent animated PNG and silent MP4. It uses the same FFmpeg setup. It also refreshes the small, single-play `docs/icon.gif` used by both READMEs. Keep `docs/icon.png` for reduced motion. The app draws its own small menu bar mark and never loads these files.

### Keep demo media out of Git

Use `.build/` or a temporary directory for tests, previews and benchmarks. Keep `.git/` for Git. Commit the generator and small source fixtures only. GIFs and MP4s go in `.build/demo/`.

1. Check both languages with sample data. Upload all four files to a dedicated media prerelease such as [demos-3](https://github.com/kakaxi3019/TokenWink/releases/tag/demos-3). Use a fresh tag like `demos-4` with `gh release create --prerelease --latest=false`. Keep earlier assets available for older READMEs.
2. Update the English and Chinese README image sources and video links to the new release downloads. Keep the preview at 580 px and link it to the same full-size GIF release asset.
3. Verify public downloads against local SHA-256 hashes, check animation in the rendered READMEs, play both videos and confirm that `releases/latest` still points to the app.

## Design

- Core/Routes follows ownerRoutePath events for the current desktop process. Keep partial lines between reads. A non-local route clears the selection.
- Core/Catalog resolves IDs via read-only SQLite. The selected thread can be older than the recent menu entries. Cache metadata for up to ten seconds and invalidate it on selection changes. The fallback scans local session filenames.
- Core/Usage reads backwards in 32 KiB chunks to locate a usable sample and a turn baseline. Read back as needed for the tracked chat. Allow one extra 16 MiB beyond the initial 16 MiB background budget only for an unresolved start. It tracks file identity, size, modification time and the most recent line boundary. Unchanged files need only a metadata check. A cold scan without a sample yields after 2 MiB and resumes with a cancellable deep lookup on the next refresh. Keep fragment sizes bounded.
- Core/History follows only same-session links with explicit byte limits. Core/APIValue retains six in-memory cursors on the serial pricing queue. Check both cold and warm tab switches. Use synthetic fixtures for tests and screenshots.
- Core/Quota checks up to eight recent sessions every 15 seconds. Never combine quota windows from different snapshots. Require matching account, user and plan before sharing across chats.
- TokenWink owns AppKit UI on the main thread and serializes refreshes off the main thread. Watcher listens for application launches using NSWorkspace.

For reader changes compare bytes read for a cold sample, 100 unchanged refreshes and one append. The tests enforce those invariants without timing assumptions. For UI changes test short and long values, window resizing, hidden state, menu pinning, switching tabs while another thread emits tokens and quitting Codex. Describe tested macOS and Swift versions and remaining limitations in the pull request.

## CI and releases

Pull requests and main pushes run the macOS workflow. Checks default to `macos-26-intel`. To switch the runner pool for subsequent pushes and pull requests without a commit, set the Actions repository variable `MACOS_RUNNER` to `macos-26` or `macos-15`. English tests, Chinese tests, the native build, bilingual UI previews and offline export checks have separate logs. For a manual run, select **Build and verify packages without publishing** only when you need universal and single-architecture builds and ZIP verification. If runner capacity is limited, use **Actions → macOS → Run workflow** with a different runner. A new run on the same ref cancels the previous run. Run `scripts/check-ui.sh` after building on a logged-in Mac to smoke-test both languages, themes, narrow layouts and provider states. CI uses synthetic fixtures. Inspect the rendered layouts on a Mac for visual changes.

Run `swift scripts/icon.swift` only when the artwork changes. It uses Xcode’s `pngcrush` for the large PNGs and preserves all ten icon representations. Normal builds use the checked-in ICNS. Use the executable's `--preview --chinese` or `--preview --english` flags in a scratch directory for individual screenshots. Add `--narrow --all`, `--warning`, `--empty`, `--unpriced` or `--third-party` to check edge cases.

The build strips local symbols from the packaged executables before signing. Retain the matching SwiftPM binaries and dSYMs for debugging.

For a release, update both bundle version fields in `scripts/build.sh` and the changelog, then run `scripts/check.sh` and `scripts/package.sh vX.Y.Z`. An authorized maintainer pushing a matching semantic version tag triggers a **draft** with Apple silicon and Intel DMGs, a universal DMG and ZIP, and legacy TokenBar copies of the universal files. Each file has a SHA-256 checksum. The package script rejects mismatched versions, keeps the native app intact and verifies signatures, executable permissions and both architectures after extraction. Keep the asset name stable for the README download links. Verify the extracted app on a separate Mac and review signing, installation and release notes before publishing. The current workflow does not notarize or publish automatically.

The DMGs use macOS ULMO compression. `TokenWink.dmg` and `TokenWink.zip` stay universal. `TokenWink-arm64.dmg` (Apple silicon) and `TokenWink-x86_64.dmg` (Intel) contain the corresponding signed slices of both executables and all resources. Mount each image, check its Applications shortcut and verify the installed app on matching hardware.

The tag workflow attaches all three DMGs, the universal ZIP, legacy universal aliases and their checksums to the draft.

When the release is public, update both README download sizes and versions from the published assets. Move shipped features from the source-only sections into the corresponding steps in both guides and review the privacy notice and screenshots.

Before updating the Homebrew cask, verify both published architecture-specific DMGs against their SHA-256 files. Set the release version and the two checksums in `Casks/tokenwink.rb`. Test both architectures with `brew fetch --cask --arch=arm` and `--arch=intel` against the tap.
