<p align="center"><img src="docs/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center"><strong>A floating token counter for Codex Desktop on macOS.</strong></p>
<p align="center">
  <a href="README.zh-CN.md">简体中文</a> · <a href="https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg"><strong>Download for Mac ↓</strong></a> · <a href="#install">Install</a> · <a href="README.en.md">User guide</a> · <a href="CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml"><img src="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml/badge.svg" alt="macOS checks"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-172333" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-57dbb2" alt="MIT"></a>
</p>

TokenBar **follows your active chat** and shows input, output and cache hits beside Codex. Click once to switch between the latest turn and the whole chat.

**969 KiB DMG** (v0.4.1) · Offline counting · No API key · No telemetry

![Switch Codex chats, click TokenBar for turn totals, hover for a breakdown and right-click for exact counts and switch from Compact to Standard. The bar moves to the top as the window expands and returns below when restored. Sample data.](docs/demo.en.gif)

## While you work

- **Maximize Codex.** When space runs out below the window, the bar moves to the top, clear of the prompt box.
- **Run chats in parallel.** See how many are running. Pin one to keep its numbers in view while you work in another.
- **Understand a spike.** Hover to see how many times Codex called the model, how much input was cached and the estimated API cost for the turn and session.
- **Running low on context?** Copy `/compact` or a handoff prompt from the right-click menu. You choose when to send it.
- **Check quota at a glance.** See remaining quota and reset times. If you have a free reset, the menu shows its expiry when available. TokenBar never uses it.

## Install

**[Download TokenBar for macOS](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg)** · Apple silicon and Intel · macOS 13+ · [SHA-256](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg.sha256)

1. Open the DMG and drag **TokenBar.app** into **Applications**. Prefer a [ZIP](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.zip)? Unzip it first.
2. Open TokenBar and bring a local Codex chat to the front. Usage appears after the first model call.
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

**Privacy** · TokenBar makes no model calls. Once per launch, opening the menu on an eligible OpenAI chat checks for free quota resets through Codex. [Disable this online check](PRIVACY.md#english).

## Quick controls

**Right-click** for exact counts, layouts and chat pinning. **Drag** to move the bar. If hidden, click the menu bar gauge → **Show bar**.

**Why is input so high?** One turn can include several calls that reuse the same context. Cached input is already included. API estimates can differ from your bill.

[Reading the numbers](README.en.md#reading-the-bar) · [Low context and quota](README.en.md#context-quota-and-shortcuts) · [Compatibility and limitations](README.en.md#privacy-and-limitations)

<details>
<summary>Update or uninstall</summary>

Choose **TokenBar → Check for Updates** to check GitHub on demand. Nothing installs automatically.

**Downloaded app** · Quit TokenBar and replace it in the same folder. Before removing it, turn off **Start with Codex**, then quit and move the app to the Trash. For Homebrew, use `brew uninstall --cask kakaxi3019/tokenbar/tokenbar` instead.

**Source install** · From the repository directory, run `git pull --ff-only` and repeat your install command. To remove TokenBar, run `scripts/manage.sh uninstall`. Your Codex files stay intact.

</details>

## Behind TokenBar

GPT-6.3 wrote all the code for TokenBar. I call my part “蹬模型” — trying each build, spotting what felt off and asking the model to refine it, over and over.

Contact · [jupiter3019@163.com](mailto:jupiter3019@163.com)

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

Independent community project, unaffiliated with OpenAI.
