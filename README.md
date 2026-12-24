<h1 align="center"><img src="docs/icon.png" width="40" align="absmiddle" alt=""> TokenWink</h1>
<p align="center">
  A tiny floating token bar for Codex. Your AI usage, at a glance.<br>
  <strong>&lt; 1 MiB</strong> · macOS 13+ · Offline counting · No API key
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg"><strong>Download for Mac ↓</strong></a>　·　<a href="README.en.md">User guide</a>　·　<a href="README.zh-CN.md">简体中文</a>
</p>

## Install

**Coming from TokenBar?** [Upgrade without losing your settings](README.en.md#upgrading-from-tokenbar).

1. **[Download the DMG](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg)** for Apple silicon or Intel Macs.
2. **Install** by opening the DMG and dragging **TokenWink.app** into **Applications**.
3. **See your usage.** Launch TokenWink from Applications and switch to a local Codex chat. In a new chat, usage appears after the first model call.

This build is not notarized. If macOS blocks it, review [Apple’s guidance](https://support.apple.com/en-us/102445).

<p align="center"><a href="docs/demo.en.gif"><img src="docs/demo.en.gif" width="720" alt="TokenWink follows the active chat, switches scopes, shows usage details and moves to the top when Codex expands"></a></p>

## Using the bar

- The bar follows the active chat and shows input, output and cache hits. **Click** to switch between turn and session totals. **Hover** for model calls, API cost estimates, remaining context and quota.
- **Right-click** to pin a chat, change layouts or enable **TokenWink → Start with Codex**. The bar moves to the top when space runs out below the window.

No telemetry or model calls. Once per launch, opening the menu on an eligible chat checks online for free quota resets. [Disable this check](PRIVACY.md#english).

[Homebrew](README.en.md#homebrew) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

---

<p align="center">
  <strong>GPT-6.3 Astra</strong> built the entire project. I just kept “蹬模型” — trying each build and prompting the model to improve it.<br>
  <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a>
</p>
