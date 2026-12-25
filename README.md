<h1 align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/icon.png"><img src="docs/icon.gif" width="40" height="40" align="absmiddle" alt=""></picture> TokenWink</h1>
<p align="center">
  <strong>A lightweight token bar for Codex Desktop</strong><br>
  macOS 13+ · Under 1 MB to download · Local stats · No API key
</p>

<p align="center">
  <img src="docs/turn.en.png" width="360" alt="Light compact bar with input, output and cached tokens for this turn"><br>
  <img src="docs/english.png" width="557" alt="Dark bar with session totals, cache hit rate and context usage">
</p>

<p align="center">
  <strong>Download v0.6.0</strong>　<a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-arm64.dmg">Apple&nbsp;silicon&nbsp;·&nbsp;547&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-x86_64.dmg">Intel&nbsp;·&nbsp;626&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg">Universal&nbsp;·&nbsp;998&nbsp;KB</a><br>
  <a href="README.en.md#homebrew">Homebrew</a> · <a href="README.en.md">User guide</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

## See usage as you work

The bar follows your active chat and moves above the window when space below runs out.

- **Click** to switch between the latest turn and session totals.
- **Hover** to see model calls, context usage, remaining quota and estimated API cost.
- **Right-click** to choose fields, pin a chat or [export conversations](README.en.md#export-replies) as PDF, Markdown, PNG and more.

<details>
<summary>Preview the hover card and quota border</summary>

<p align="center"><img src="docs/details.en.png" width="345" alt="Hover card with turn details, session totals, API estimates and two quota windows"></p>

With one limit, both edges show the same remaining quota. With two, the top tracks the shorter window and the bottom tracks the longer one. The quota border stays hidden for identified API and third-party connections.

</details>

<p align="center"><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/demo.en.gif"><img src="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/demo.en.gif" width="580" alt="TokenWink follows the chat, switches totals, layouts and themes, then previews and exports replies as a PDF"></a><br>
<sub><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/TokenWink-en.mp4">Download 1080p MP4 · 30 s</a> · Main branch · Sample data</sub></p>

## Quick start

1. Open the downloaded DMG and drag **TokenWink.app** into **Applications**. Unsure which chip you have? Choose Universal.
2. Launch TokenWink and return to Codex. In a new chat, usage appears after the first model call.

This build is not notarized. [Apple’s guidance](https://support.apple.com/en-us/102445) · [Upgrade from TokenBar](README.en.md#upgrading-from-tokenbar)

**Privacy** · No chat uploads, model calls or telemetry. For eligible chats, TokenWink checks online for free resets through Codex by default. It never redeems one. [Turn off automatic checks](PRIVACY.md#english)

Unofficial personal project. Not affiliated with, sponsored by, or endorsed by OpenAI.

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

---

<p align="center"><strong>GPT-6.3 Astra</strong> built TokenWink from start to finish. I kept testing each version and nudging the model to improve it.</p>

<p align="center">Get in touch · <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a></p>
