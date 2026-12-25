<h1 align="center"><img src="docs/icon.png" width="40" align="absmiddle" alt=""> TokenWink</h1>
<p align="center">
  <strong>A floating token bar that follows your active chat.</strong><br>
  For Codex Desktop on macOS 13+ · Download under 1 MiB · No API key required
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg"><strong>Download for Mac ↓</strong></a> · <a href="README.en.md#homebrew">Homebrew</a> · <a href="README.en.md">User guide</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

<p align="center"><sub>Unofficial personal project. Not affiliated with, sponsored by, or endorsed by OpenAI.</sub></p>

## Quick start

1. Open the downloaded DMG and drag **TokenWink.app** into **Applications**. The same download works on Apple silicon and Intel.
2. Launch TokenWink and switch to a local Codex chat. In a new chat, usage appears after the first model call finishes.

This build is not notarized. [Apple’s guidance](https://support.apple.com/en-us/102445) · [Upgrade from TokenBar and keep your settings](README.en.md#upgrading-from-tokenbar)

<p align="center"><a href="docs/demo.en.gif"><img src="docs/demo.en.gif" width="720" alt="TokenWink follows the active chat, switches scopes, shows usage details and moves to the top when Codex expands"></a></p>

## Using the bar

The bar follows your active chat and shows input, output and cached input. It moves to the top when there’s no room below the window.

- **Click** to switch between turn and session totals.
- **Hover** for model calls, remaining context, available quota and estimated API costs. Actual charges may differ.
- **Right-click** to pin a chat, change layouts or enable **Start with Codex**.

**Privacy and network access** — TokenWink counts usage from local Codex logs. It never uploads chats, sends telemetry or calls models. TokenWink checks for free resets online through Codex when it first identifies an eligible OpenAI chat after launch and whenever you open either menu. It never uses a reset. [Disable this check](PRIVACY.md#english)

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

---

<p align="center">
  <strong>GPT-6.3 Astra</strong> built the entire project. I just kept “蹬模型” — trying each build and prompting the model to improve it.<br>
  <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a>
</p>
