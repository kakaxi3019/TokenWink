# Changelog

## 0.7.2

- Track main chats and `/btw` side chats separately. Hover for a breakdown or pin a side chat from the Chat menu.
- Browse More chats by project or folder. The local index loads only when you open the submenu.
- API estimates now require a verified paid subscription. When history is incomplete, API subtotal includes only verified calls. Token totals stay intact. Estimates incur no charges.
- Preserve existing preferences, pinned chats and startup settings.

## 0.7.1

- Keep the last verified snapshot visible while waiting for new usage. Include compaction calls when response records can be reconciled.
- Recover long-running tasks after large log entries, distinguish attached chats and add optional in-memory tracking diagnostics.

- Recheck window and chat matches before exporting. Improve usage attribution across forks, rotated logs and third-party connections.
- Keep quiet turns separate from confirmed completions. Recheck recent chats before showing the green dot.
- Defer estimates until needed, limit fallback scans and adjust refreshes during dragging, idle periods and power or thermal constraints.
- Load the latest reply from the end of the log when possible. Remove recognized attachment headers from exported prompts and split wide tables in PDF and PNG.

## 0.7.0

- Follow the active Codex window across displays. When a chat cannot be identified, hide the previous window’s numbers until the match is confirmed.
- Keep the bar below the window by default or move it above from Appearance. Keep it visible during conversation exports when space allows.
- See the running chat count in the menu bar, even with the floating bar hidden. When Codex is in the background, a wink marks a completed turn and a green dot marks the last completion.
- Simplify Standard to input, output, cache hit rate and context usage. Preserve existing layouts and preferences on upgrade.
- Show weekly quota on one continuous border. With both limits, the top edge tracks five hours and the bottom edge tracks the week.
- Improve attribution across long sessions, log rotation and third-party models. Exclude subagents and background reviews from the running chat count.
- Reduce memory use during log scans, cache free-reset checks and pause monitoring during lock and sleep.

## 0.6.0

- Offer smaller Apple silicon and Intel disk images alongside the universal DMG and ZIP. Homebrew selects the appropriate image.
- Choose Light, Dark or System for the bar and hover card. The context ring shows usage and the optional border shows quota remaining.
- Export completed replies as PDF, Markdown, PNG, HTML or TXT. Select replies, optionally include questions and preview the file before saving.
- Keep active chats in view and handle long history headers and interrupted turns during export.
- Turn off automatic free-reset checks from the TokenWink submenu.

## 0.5.0

- TokenBar is now **TokenWink**. The bundle ID and launchd label stay unchanged to preserve preferences and avoid duplicate startup services.
- Migrate the original startup path on first launch. Keep manual startup and existing custom layouts.
- Rename the Homebrew cask to `tokenwink` and preserve existing download URLs. [Upgrade guide](README.en.md#upgrading-from-tokenbar) · [中文升级指南](GUIDE.zh-CN.md#从-tokenbar-升级)

## 0.4.1

- Fix English singular and plural labels in running chats and plan messages.
- Clarify free quota resets, their expiry and the link to ChatGPT. Opening the link never redeems a reset.
- Shorten English usage labels and refresh both guides with practical examples and contact information.

## 0.4.0

- Install from a universal DMG or ZIP. Enable **Start with Codex** from the TokenBar submenu in either build.
- Start with Input, Output and Cached on fresh installs. Preserve saved layouts and manual startup on upgrades.
- Check for updates explicitly from the same submenu. No background checks, automatic downloads or installs.

## 0.3.0

- Download a universal macOS ZIP for Apple silicon and Intel. The app starts manually and requires no development tools.

- Check saved resets once per launch on the first eligible menu open. Allow manual retry and opt-out. Show the nearest known expiry and leave redemption to the user. See [Privacy](PRIVACY.md).
- Show the available reset count and local expiry date. Opening Usage never redeems a reset. Ask for a retry when the balance and expiry details conflict.
- Reuse log readers when switching chats, skip unrelated events and reduce window tracking work.
- Mark old quota readings as historical and resolve toolbox paths off the main thread.
- Scope quota sharing to matching account, user and plan. Unknown identities use the current chat only.
- Add English and Simplified Chinese UI, actionable waiting states, a two-line strip with hover overflow, and three layouts.
- Pause tracking away from Codex, back off during idle periods and yield before deep log searches.
- Add a native app icon, bilingual guides, macOS checks and a tag-driven draft release workflow. The demo shows chat tracking, scope switching and hover details.

## Earlier development builds

- Added automatic chat tracking, usage breakdowns, API estimates, quota snapshots, handoff tools and local milestones.
