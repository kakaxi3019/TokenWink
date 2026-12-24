<h1 align="center"><img src="docs/icon.png" width="40" align="absmiddle" alt=""> TokenBar</h1>
<p align="center">
  A floating Mac app that follows your active Codex chat and shows input, output and cache hits.<br>
  <strong>969 KiB</strong> · macOS 13+ · Offline counting · No API key
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg"><strong>Download for Mac ↓</strong></a>　·　<a href="README.en.md">User guide</a>　·　<a href="README.zh-CN.md">简体中文</a>
</p>

## Install

1. **[Download the DMG](https://github.com/kakaxi3019/TokenBar/releases/latest/download/TokenBar-macOS-universal.dmg)** for Apple silicon or Intel Macs.
2. **Install** by opening the DMG and dragging **TokenBar.app** into **Applications**.
3. **See your usage.** Launch TokenBar from Applications and switch to a local Codex chat. In a new chat, usage appears after the first model call.

This build is not notarized. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445).

<p align="center"><a href="docs/demo.en.gif"><img src="docs/demo.en.gif" width="720" alt="TokenBar follows the active chat, switches scopes, shows usage details and moves to the top when Codex expands"></a></p>

## Using the bar

- **Click** to switch between turn and session totals. **Hover** for model calls, API cost estimates, remaining context and quota.
- **Right-click** to pin a chat, change layouts or enable **TokenBar → Start with Codex**. The bar moves to the top when space runs out below the window.

No telemetry or model calls. Once per launch, opening the menu on an eligible chat checks online for free quota resets. [Disable this check](PRIVACY.md#english).

[Homebrew](README.en.md#homebrew) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

---

<p align="center">
  <strong>GPT-6.3 Astra</strong> built the entire project. I just kept “蹬模型” — trying each build and prompting the model to improve it.<br>
  <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a>
</p>
