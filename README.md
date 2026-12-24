<p align="center"><img src="docs/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center"><strong>The missing status bar for Codex Desktop on macOS.</strong></p>
<p align="center">
  <a href="README.zh-CN.md">简体中文</a> · <a href="https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg"><strong>Download for Mac ↓</strong></a> · <a href="#install">Install</a> · <a href="README.en.md">User guide</a> · <a href="CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml"><img src="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml/badge.svg" alt="macOS checks"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-172333" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-57dbb2" alt="MIT"></a>
</p>

**See token usage as you work.** TokenBar follows the active Codex chat. Click to switch between this turn and the full chat, or hover for remaining context and estimated API cost.

Local token counting · No API key · No telemetry

![Switch Codex chats, click TokenBar for turn totals, hover for a breakdown and right-click for exact counts and switch from Compact to Standard. The bar moves to the top as the window expands and returns below when restored. Sample data.](docs/demo.en.gif)

## Install

**[Download TokenBar for macOS](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg)** · Apple silicon and Intel · macOS 13+ · [SHA-256](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg.sha256)

1. Open the DMG and drag **TokenBar.app** into **Applications**. Prefer a [ZIP](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.zip)? Unzip it first.
2. Open TokenBar alongside Codex Desktop. The first launch shows input, output and cached input.
3. Optional · Right-click the bar → **TokenBar → Start with Codex**.

The download is ad hoc signed and has no Apple notarization. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445) before proceeding.

<details>
<summary>Install with Homebrew</summary>

```bash
brew tap kakaxi3019/tokenbar https://github.com/kakaxi3019/TokenBar.git
brew install --cask kakaxi3019/tokenbar/tokenbar
```

Quit TokenBar before running `brew upgrade --cask kakaxi3019/tokenbar/tokenbar`.

</details>

<details>
<summary>Build from source</summary>

Requires Swift 5.9+. Run `xcode-select --install` if you need Apple’s command line tools.

```bash
git clone https://github.com/kakaxi3019/TokenBar.git
cd TokenBar
scripts/manage.sh install
```

TokenBar installs in `~/Applications` and starts with Codex. For manual startup, use `scripts/manage.sh install --manual` instead. No sudo required.

</details>

**Privacy** · Token counts and estimates work offline. No telemetry or model calls. Once per launch, opening a menu on an identified OpenAI chat checks available resets online through Codex. [Disable this check or review data access](PRIVACY.md#english).

## Using TokenBar

Bring Codex to the front and open a local chat with a completed model call.

| Action | Result |
| --- | --- |
| Click the bar | Switch between this turn and the conversation total |
| Hover | See model calls, cached and uncached input, output, estimated cost and quota |
| Right-click | Pin a chat, change the layout or open exact usage details |
| Drag | Move the bar. Top and bottom positions are saved separately |
| Click the menu bar gauge | Choose **Show bar** or **Reset position** if the bar is missing |

**Why is input so high?** One turn can include several calls that reuse the same context. Cached tokens already count toward input. API estimates are approximate and may differ from your bill.

[Reading the numbers](README.en.md#reading-the-bar) · [Low context and quota](README.en.md#context-quota-and-shortcuts) · [Compatibility and limitations](README.en.md#privacy-and-limitations)

## Update or remove

Choose **TokenBar → Check for Updates** to check GitHub on demand. Nothing installs automatically.

**Downloaded app** · Quit TokenBar and replace it in the same folder. Before removing it, turn off **Start with Codex**, then quit and move the app to the Trash. For Homebrew, use `brew uninstall --cask kakaxi3019/tokenbar/tokenbar` instead.

**Source install** · From the repository directory, run `git pull --ff-only` and repeat your install command. To remove TokenBar, run `scripts/manage.sh uninstall`. Your Codex files stay intact.

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

Independent community project, unaffiliated with OpenAI.
