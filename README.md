<p align="center"><img src="docs/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center"><strong>See what each Codex prompt costs in tokens, right beside your chat.</strong></p>
<p align="center">
  <a href="README.zh-CN.md">简体中文</a> · <a href="#install">Install</a> · <a href="README.en.md">User guide</a> · <a href="CHANGELOG.md">Changelog</a>
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml"><img src="https://github.com/kakaxi3019/TokenBar/actions/workflows/macos.yml/badge.svg" alt="macOS checks"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-172333" alt="macOS 13+">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-57dbb2" alt="MIT"></a>
</p>

![Four native previews showing session totals, one turn, a custom provider and a low-context reminder](docs/demo.gif)

TokenBar follows the local conversation you open in Codex Desktop. See the latest turn, cached input, model calls and remaining context without leaving your editor. The demo uses synthetic data.

**Local-first · No telemetry · No model calls.** Token counts and cost estimates work offline with local logs. The first menu opened on an identified OpenAI chat checks saved resets online once per launch via the bundled Codex CLI. You can disable this check. [Privacy and network access](PRIVACY.md).

## Install

You need macOS 13+, Swift 5.9+ and Codex Desktop with local session logs. Run `xcode-select --install` first if you need Apple's command line tools.

```bash
git clone https://github.com/kakaxi3019/TokenBar.git
cd TokenBar
scripts/manage.sh install
```

This builds and ad hoc signs the app locally in `~/Applications`. A user LaunchAgent opens it with Codex. Prefer manual startup? Run `scripts/manage.sh install --manual` instead. Neither mode needs sudo.

## First minute

Open a local chat and finish one model call. The bar appears while Codex is in front and moves above the window when space below runs out.

| Action | Result |
| --- | --- |
| Click | Switch between session totals and the latest turn |
| Hover | Inspect calls, cached and uncached input, output, estimated API cost and quota |
| Right-click | Pin a chat, select fields or open Codex tools |
| Drag | Move the bar. Top and bottom positions are remembered separately |
| Click the menu bar gauge | Restore a hidden bar or reset its position |

Choose Compact, Standard or Pro under **Layout & fields**. Compact shows only input, output and cached input. The bar fits two lines. Hover to reveal any items behind **+N**. A turn can include many model calls that reuse the same context. Cached input is already included in input totals.

## When context runs low

At 15% remaining, right-click for a compression command or a handoff prompt. TokenBar copies text only. You choose when to send it. At 10% quota remaining, the most depleted active window takes priority in the card. Compact keeps its three fields. Quota sharing requires matching account, user and plan. Custom providers skip ChatGPT plan and cost estimates.

Estimates use standard text prices and can differ from actual charges. Navigation depends on undocumented local events and may miss a window switch. Pin the conversation if needed. See [data sources and limitations](README.en.md#privacy-and-limitations).

## Update or remove

Run `git pull --ff-only` and repeat your install command. To uninstall, run `scripts/manage.sh uninstall` from the checkout. Codex files stay intact.

[Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

Independent community project, unaffiliated with OpenAI.
