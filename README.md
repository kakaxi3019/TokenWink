<h1 align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/icon.png"><img src="docs/icon.gif" width="40" height="40" align="absmiddle" alt=""></picture> TokenWink</h1>
<p align="center">
  <strong>A lightweight token monitor for macOS</strong><br>
  macOS 13+ · Downloads from 770&nbsp;KB · Local stats · No API key<br>
  <sub>Independent project for Codex Desktop. No affiliation with, sponsorship by or endorsement from OpenAI.</sub>
</p>

<p align="center">
  <img src="docs/turn.en.png" width="360" alt="Light compact bar with input, output and cached tokens for this turn"><br>
  <img src="docs/english.png" width="557" alt="Dark Standard layout with session totals, cache hit rate and context usage">
</p>

<p align="center">
  <strong>Download v0.7.2</strong>　<a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-arm64.dmg">Apple&nbsp;silicon&nbsp;·&nbsp;770&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-x86_64.dmg">Intel&nbsp;·&nbsp;877&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg">Universal&nbsp;·&nbsp;1.51&nbsp;MB</a><br>
  <a href="README.en.md#homebrew">Homebrew</a> · <a href="README.en.md">User guide</a> · <a href="README.zh-CN.md">简体中文</a>
</p>

## See usage as you work

One bar follows the active Codex window across displays. It sits below the window by default and moves up when space is tight. The menu bar shows how many chats are running.

- **Click** to switch between the latest turn and session totals.
- **Hover** to see model calls, context usage, remaining quota and, for verified paid subscriptions, [estimated API cost](README.en.md#plans-estimates-and-usage).
- **Right-click** to choose fields, pin a chat or [export the conversation](README.en.md#export-conversation) as PDF, Markdown, PNG and more.

<details>
<summary>Preview the hover card and quota border</summary>

<p align="center"><img src="docs/details.en.png" width="345" alt="Hover card with turn details, session totals, API estimates and two quota windows"></p>

<p align="center">
  <strong>Weekly quota only · 55% of the full border lit</strong><br>
  <img src="docs/one-limit.en.png" width="557" alt="Weekly quota only · 55% of the full border lit">
</p>

<p align="center">
  <strong>5-hour and weekly quotas</strong><br>
  <sub>Top · 5-hour quota, 72% left &nbsp; Bottom · Weekly quota, 55% left</sub><br>
  <img src="docs/english.png" width="557" alt="Top edge shows 72% of the 5-hour quota left, bottom edge shows 55% of the weekly quota left">
</p>

<p align="center"><sub>The quota border stays hidden for API and third-party connections.</sub></p>

</details>

<p align="center"><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/demo.en.gif"><img src="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/demo.en.gif" width="580" alt="TokenWink follows the chat, switches totals, layouts and themes, then previews and exports the conversation as a PDF"></a><br>
<sub><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/TokenWink-en.mp4">Download 1080p MP4 · 30 s</a> · Sample data</sub></p>

## Quick start

1. Open the downloaded DMG and drag **TokenWink.app** into **Applications**. Unsure which chip you have? Choose Universal.
2. Launch TokenWink and return to Codex. In a new chat, usage appears after the first model call.
3. To start automatically, right-click the bar and select **TokenWink → Start with Codex**.

**Updating?** Quit TokenWink and replace the app in place to keep your settings. [Homebrew upgrade](README.en.md#homebrew)

This build is not notarized. macOS may block the first launch. [Apple’s guidance](https://support.apple.com/en-us/102445) · [Upgrade from TokenBar](README.en.md#upgrading-from-tokenbar)

**Privacy** · No chat uploads, model calls or telemetry. For eligible chats, TokenWink checks online for free resets through Codex by default. It never redeems one. [Turn off automatic checks](PRIVACY.md#english)

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT license](LICENSE)

---

<p align="center"><strong>GPT-6.3 Astra</strong> built TokenWink from start to finish. I kept testing each version and nudging the model to improve it.</p>

<p align="center">Get in touch · <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a></p>
