# TokenWink user guide

TokenWink is an independent personal project, not an official Codex app. It is not affiliated with, sponsored by, or endorsed by OpenAI.

[Quick start](README.md) · [简体中文](GUIDE.zh-CN.md) · [Contributing](CONTRIBUTING.md) · [Contact](mailto:jupiter3019@163.com)

This guide covers the [v0.7.2 download](https://github.com/kakaxi3019/TokenWink/releases/tag/v0.7.2).

Choose **Appearance** to match macOS or select Light or Dark for the strip and hover card. New installs follow the system. Upgrades preserve your saved theme. Older installations with no theme setting keep the dark appearance. Standard shows context usage as a ring and percentage. Hover for counts or enable **Context used** on the strip.

The interface follows your system language at launch. Hover for 250 ms to see the latest turn, totals, context and quota windows. When pinned or using multiple visible Codex windows, the card identifies the tracked chat when its title is available. If the title differs from your window, pin the intended chat. The card dismisses on pointer exit and passes clicks through. Left-click switches between session and turn. Right-click or Control-click → **Layout & fields** to choose Compact, Standard or Pro, or toggle any of 16 metrics. The menu shows the active layout or Custom. Compact is the first-run preset and shows Input, Output and Cached only. Standard shows Input, Output, Cache hit rate and Context used. Existing field selections are preserved as Custom if they no longer match a preset. The Calls field always counts model calls in the latest turn. Turn time shows elapsed wall time, including tools and waits. It follows the selected chat and uses the same timeout as the running count. Open Chat for a snapshot of active timers. On completion the card shows the duration and time to first token reported by Codex when available. The bar uses at most two lines.

A narrow bar uses an ellipsis for hidden fields. Unless **API est.** is enabled, estimates start when you hover. Active chats can read farther back to verify the turn baseline.

<p><img src="docs/english.png" width="650" alt="Dark theme with context used"><br>
<img src="docs/light.en.png" width="650" alt="Light theme with the same sample usage"></p>

<a id="export-replies"></a>

### Export conversation

Right-click the bar and choose **Export conversation…**. By default, only the latest completed reply is selected. Choose individual replies or use **Select all** for all replies in this chat. When searching, Select matches applies only to the search results. **Include my questions** starts off and remembers your choice across chats. The list shows newest first. Files use chronological order.

If tracking fails, pin the intended chat under **Chat → More chats**. Export checks the chat and reads the latest reply from the end of the log when possible. It removes recognized attachment headers from prompts but keeps paths in the message body. PDF and PNG split wide tables into groups with a repeated first column.

**Preview** shows the generated file. Page through a PDF, zoom into a long image or check the Markdown source. Press Esc to return. **Export** saves the same bytes while your choices stay unchanged. You can also export directly.

The dialog keeps the chat you were following or had pinned when it opened. With multiple windows, check the chat title first. Preview the file for prompts, attachment details and local paths before sharing. Forks include only replies after the fork point. Incomplete turns, progress messages and tool output are excluded. Export stops if the fork boundary cannot be verified.

Choose Markdown for the source, PDF for print, PNG for a single long image, HTML for the browser or TXT for plain text. PNG is typeset locally without capturing the desktop. Markdown preserves original image references. Other formats show image descriptions. For long chats, HTML keeps formatting and renders faster. PDF shows page progress and PNG shows a percentage. Cancel rendering to keep your selection, or use Show in Finder after saving.

<p><img src="scripts/demo-assets/en-select.png" width="340" alt="Selecting two replies"><img src="scripts/demo-assets/en-pdf.png" width="340" alt="Preview of the exported PDF"></p>

PDFs over 100 pages render visible pages on demand. The full file is generated before preview opens. To select text in a long PDF, open the saved file in Preview.

The strip, hover card and chat list show exact token counts below 10,000. Larger counts use decimal K, M, B and T for thousands, millions, billions and trillions. K shows up to one decimal place and the other units show up to two. Each number rounds independently. Calls and API estimates keep their own formats.

## Plans, estimates and usage

The optional Plan / provider badge shows the plan reported by recent OpenAI usage data, or a provider label. Names follow [Codex status](https://github.com/openai/codex/blob/main/codex-rs/tui/src/subscription.rs). Individual plans include Free, Go, Plus, and [Pro 100, Pro 200, and Pro 500](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers). The three Pro tiers correspond to `prolite`, `pro`, and `promax`, respectively. Detected custom, local and unidentified connections hide ChatGPT quotas. This is a log-based hint. It cannot authenticate proxies that reuse official metadata.

Within a turn, the next hover can rotate the message after two minutes if usage has increased, or five minutes otherwise. Keeping the card open never triggers a timed rotation. New turns may select another message based on provider, cache hits, model calls, long replies and remaining context. Numbers come from local usage counters. Personalized greetings for Free, Go, Plus and each Pro tier require a recent explicit plan snapshot. High-usage subscription reactions require a fresh paid personal OpenAI plan and an API estimate of at least $100 per session or $10 per turn. They do not measure actual savings.

Weekly reactions use a seven-day snapshot less than 15 minutes old and stop at its reset time. The allowance may be shared with ChatGPT. Tier-specific messages combine a verified local plan snapshot with the turn call count. Custom providers get no ChatGPT quota or tier messages.

Local milestones use a read-only SQLite aggregate over main conversations with recorded usage for the same user and account, including archived threads. They count days with new conversations, consecutive creation days, local anniversaries and session token records. Continuing a thread does not count as starting one. Missing history affects these numbers. Cross-session milestones are omitted without account identifiers. Results are reused for five minutes on the same thread and refreshed on a thread or local day change. Session call milestones reuse the verified pricing scan with no extra log traversal.

The card shows **Session** (or **Branch** after a fork) above **This turn**. Each **API ≈** amount estimates what that usage would cost at standard API rates. It does not measure actual charges or savings. Enable Layout & fields → API est. to show the selected scope on the strip.

The [bundled rates](Sources/Core/APIValue.swift) use [OpenAI Standard text prices](https://developers.openai.com/api/docs/pricing) as of 2026-12-24. Each call is priced separately for uncached input, cached input and output. Applicable long rates start above 272,000 input tokens including cache. Estimates exclude separate cache writes, tools, multimodal adjustments, speed premiums and discounts. Only verified paid subscriptions qualify.

Estimates require matching local account and session records plus a quota snapshot valid at the time of the call. The 15-minute limit for live quota does not expire historical estimates. Eligible plans include Go, Plus, Pro tiers and explicitly subscription-based team plans. Free, metered API, third-party and unconfirmed access show no prices. Estimation makes no network requests and preserves field preferences. **API subtotal** includes only verified calls in the session or branch. A missing model name can be recovered from the same turn’s configuration. A compaction with no quota record can use the next confirmed subscription call only if the account, turn and model match and the usage counters are continuous. Token counts still cover all usage. Turn prices require full coverage. Unknown branch boundaries or no verified calls leave the cumulative price blank.

In a fork, **Branch** counts only calls after the fork, including their input, output, cache hits and estimated API cost. Context usage includes inherited content. Missing branch boundaries leave totals blank. Compaction records outside Codex’s `token_count` totals are excluded.

For split sessions TokenWink follows the selected conversation’s `history_base` links and byte boundaries. It reads plain JSONL directly. Optional `zstd` in standard Homebrew or MacPorts locations enables streaming compressed history without writing decompressed files. Install it with `brew install zstd` if needed. Missing history can prevent a session estimate while leaving a complete turn available. In-memory pricing cursors for the six most recent conversations avoid rescanning unchanged history on tab switches and consume only new bytes on append.

The hover card counts increases in cumulative usage during the current task as model calls. Repeated snapshots and quota-only updates do not count. Missing boundaries or counter resets can leave the count unavailable. Calls with no recorded usage are invisible. Total processed tokens include uncached input, cached input and output, including history read across calls.

## Context, quota and shortcuts

The ring and percentage both show context usage. Cyan (40% or less) fades through yellow (70%) to amber (85%). Coral appears at 95% usage. At 85%, consider entering `/compact` in Codex. At 95%, use **Codex tools → Copy handoff prompt** to prepare a handoff. Paste the handoff prompt into the original conversation, send it and copy the resulting summary into a new conversation in the same working directory. TokenWink never sends a prompt for you.

With a weekly quota only, one continuous line around the bar shows the remaining weekly allowance. When both quotas apply, the top edge shows the remaining 5-hour quota and the bottom edge shows the remaining weekly quota. An expired half stays blank until a new snapshot arrives. The border, quota figures and hover card use mint above 10%, amber at 10% or less and coral at 5% or less. The red line pulses gently until zero, when a short, steady coral dash marks the exhausted period. Reduce Motion disables the pulse. Turn off **Quota progress border** under **Appearance**. API, third-party and unverified sessions keep the normal border.

The hover card warns at 10% quota left, with a stronger warning at 5% and reset information at zero. Optional quota and reset fields show both periods separately. Expired windows and third-party providers do not trigger quota warnings. Warnings take priority over greetings without system notifications.

**Saved resets.** To opt out, right-click → TokenWink → uncheck **Check for free quota resets automatically**. By default, TokenWink checks for free resets online through Codex when it first identifies an eligible OpenAI chat after launch and on menu open when the cached result has expired. The menu shows the available count and earliest known expiry date in your local time zone. Select the result to open [Usage settings](https://chatgpt.com/settings/usage). Check the signed-in account before redeeming. You can also use Codex Settings → Usage & billing. TokenWink never uses a reset. [How resets work](https://help.openai.com/en/articles/20001498-how-resets-work-in-codex).

Opening a menu during a check shares the pending request. See [Privacy](PRIVACY.md) to disable automatic checks. A confirmed zero hides the row. Results, including zero, are valid in memory for up to five minutes or until the first known expiry. Opening Usage from the result clears it. Missing dates are omitted and partial lists show the earliest known date. Failed or conflicting results show as unavailable and retry on menu open after 30 seconds.

Right-click → **Codex tools** to open Codex settings. The [usage page](https://chatgpt.com/settings/usage) appears for recognized ChatGPT plans. If redirected home, select Usage & billing in Codex settings.

**Settings and instructions** opens global and project `config.toml` and `AGENTS.md` files in the macOS default app. Project paths are resolved up to the Git root or in the working directory outside Git. **Open in Finder** opens the working, Codex and Skills directories. Both submenus check paths on demand and show only available items.

Choose Model and effort under Layout & fields to see both (for example, GPT-6.3 Astra · Persistent), or select Effort only. Pro shows both. In every layout, hover to see the latest available model and effort. TokenWink reads local thread settings and turn records, with the session index as a fallback. Composer changes may appear only once Codex records them.

## Upgrading from TokenBar

Quit TokenBar and use your original installation method. **Do not run the old uninstall script.** It deletes the preferences shared by both versions. Layout, position, pinned chat and privacy settings carry over.

- **DMG or ZIP** · Put TokenWink.app in the same Applications folder as TokenBar.app. Launch TokenWink once. After checking it works, move only the old TokenBar.app to the Trash.
- **Homebrew** · Keep the original `kakaxi3019/tokenbar` tap. Run `brew update` and `brew upgrade --cask kakaxi3019/tokenbar/tokenwink`. If the old name persists, run `brew migrate --cask tokenbar` first. Open TokenWink once after upgrading. No second tap is necessary.
- **Source** · Run `git pull --ff-only` and `scripts/manage.sh install` in the original checkout. Manual startup stays manual.

The standard startup service migrates on first launch. Check custom launch scripts manually. The internal ID remains `io.github.kakaxi3019.TokenBar` for compatibility.

## Download and install

[Download the universal DMG](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg) for Apple silicon and Intel Macs running macOS 13+. Open it, move TokenWink.app into Applications and open it with Codex Desktop. The download is ad hoc signed and has no Apple notarization. Review [Apple’s guidance](https://support.apple.com/en-us/102445) if blocked. Right-click → **TokenWink → Start with Codex** to enable automatic startup. **Check for Updates** queries GitHub only when clicked. Quit before replacing the app in the same folder. Disable automatic startup before removing the app. [Verify the DMG checksum](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg.sha256).

Check Apple menu → About This Mac to choose [Apple silicon](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-arm64.dmg) or [Intel](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-x86_64.dmg). If unsure, use the universal download.

Upgrade in place to keep your startup path. A previous download with no saved preferences or launch agent looks like a fresh install. Choose **Layout & fields → Standard** and enable **Uncached input**, **Cached input** and **Context used** to restore the older seven-field view.

## Homebrew

Homebrew automatically selects the matching disk image.

```bash
brew tap kakaxi3019/tokenwink https://github.com/kakaxi3019/TokenWink.git
brew install --cask kakaxi3019/tokenwink/tokenwink
```

Quit TokenWink before running `brew upgrade --cask kakaxi3019/tokenwink/tokenwink`. To remove it, turn off **Start with Codex**, quit the app and run `brew uninstall --cask kakaxi3019/tokenwink/tokenwink`.

## Build from source

Use macOS 13 or later with Swift 5.9+ and a Codex desktop installation that writes local session logs. Install Apple's developer tools with `xcode-select --install` if needed. [Marked 15.0.12](assets/Export/marked-LICENSE.md) is bundled for exports. No extra installation or elevated privileges are required.

```bash
git clone https://github.com/kakaxi3019/TokenWink.git
cd TokenWink
scripts/manage.sh install
```

The installer compiles and ad hoc signs the app locally, installs it in `~/Applications`, and loads a per-user LaunchAgent. The agent runs during your login session and opens TokenWink when Codex starts. Quitting Codex closes the bar. For manual launch only, run `scripts/manage.sh install --manual` and later `open ~/Applications/TokenWink.app`. For a build without installation run `scripts/build.sh`.

## Reading the bar

Open a local thread and wait for a model call to finish. Right-click the bar or click the T icon in the menu bar. Choose Scope to view the last model call.

The bar sits below Codex by default and moves up when space is tight. Choose **Appearance → Show bar above window** to keep it at the top. If it can’t fit above the window, it moves just inside the top edge and tries to avoid the title and buttons. **Reset position** clears drag offsets and keeps this setting.

| Label | Meaning |
| --- | --- |
| Total / Turn / Last | Conversation total, latest task or last model call. One prompt may cause several calls. |
| Input / Uncached / Cached | Input includes cache misses and hits. Do not add hits again. |
| Output | Tokens generated by the model. |
| Cache hit rate | Cached input divided by total input. |
| Context used | Latest recorded context as a share of the full reported window. The ring fills as usage grows. |

Turn totals use the change in cumulative input and output since task_started. Missing markers can leave this blank. The quota fields (Quota and Reset) use the latest local snapshot across recent OpenAI threads with the same account, user and plan. Without both identity fields in the local index, only the current chat is used. The enabled quota fields and hover card show both active windows when available. After 15 minutes, the card labels remaining amounts as historical. Each amount disappears at its scheduled reset. Snapshots describe recorded usage and may lag behind your account page.

While waiting for the first usage update, the bar can show the last verified snapshot from the same chat alongside the running timer. Context usage may have changed. Where response records reconcile, totals and API estimates include compaction calls. Older logs may omit them.

Context-only compaction records update the context gauge without replacing the last real call. The denominator is the full reported window. Codex CLI may subtract a fixed baseline before computing its percentage. Usage does not determine charges or plan limits. The gold lock indicates a pinned thread. Choose Chat → Unpin and follow active chat to follow navigation again. The first time you hide the bar, a hint appears for three seconds. Click the T icon in the menu bar and choose **Show bar** at the top to restore it. Use **Reset position** to reset placement.

## Privacy and limitations

The app reads window geometry and local files. It takes no screenshots, sends no telemetry and does not modify Codex. Local files can contain prompts and tool responses. Titles appear in the menu. Preferences store position, display options and a pinned thread ID.

On multiple displays, the strip can stay visible when you work on another screen if Codex and the strip remain unobstructed. When you open an export or preview from Codex, the strip stays with Codex. It hides temporarily if the dialog overlaps it.

The number next to the T in the menu bar shows how many tracked chats are running, whether Codex is in the foreground or background. The number disappears at zero. If you hide the strip, local file changes keep the count up to date without periodic polling.

Completion alerts appear only when Codex is minimized or in the background. The T blinks once when a turn finishes and shows a green dot when all tracked chats finish. Returning to Codex clears the dot. Reduce Motion disables the blink. Interruptions and timeouts never trigger completion alerts.

The strip shows the number of running chats. Token totals still apply only to the selected or pinned chat. Right-click → **Chat** to see **Running** tasks with per-turn calls and tokens. **Recent chats** lists up to five other main chats. Completed side chats take no slots. A pinned side chat stays accessible.

Open **More chats** to load the local index on demand. Choose a chat by project or working directory to pin it. Chats marked **No local log** cannot be pinned. Try opening them in Codex first. Archived chats and automated subagents are excluded. If the index is unavailable, only recent local chats are shown.

TokenWink normally checks 12 recent chats in addition to the tracked chat, expanding to at most 64 during bursts of activity. Background results are cached for about two seconds. A started turn counts while it has recent activity and no completion or interruption was recorded. Saved logs can remain readable after sign-out. Plan snapshots do not confirm current sign-in.

TokenWink tracks `/btw` side chats separately from the main chat. When a side chat is running, hover over the task count to see how many main and side chats are active. Automated subagents are excluded.

Clicking a side chat may leave Codex’s reported route on the main chat. To see the side chat’s usage, right-click the strip and pin the **Side chat** under **Chat**. Select **Unpin and follow active chat** to switch back. Side chats appear indented under their parent when both are listed.

Background scans extend from 16 to 32 MiB only if the turn start is missing. Unconfirmed tasks stay out of the count.

Tracked tasks normally stop counting after five minutes of silence. An outstanding tool call can extend tracking to 15 minutes from its start. During an explicit `clock.sleep` (up to 12 hours), the hover card shows **Waiting** beside the elapsed time. The timer includes the wait, with a 15-second grace period after the expected return. A matching result clears that extension. A crash without a terminal event may temporarily inflate the count. With a known turn ID, it can remain pending for up to 30 minutes after its last activity. New activity resumes counting. In the background, the green dot waits for a second check about two seconds after the last completion.

Navigation detection relies on undocumented events in `~/Library/Logs/com.openai.codex/`. One strip follows the frontmost Codex window. TokenWink uses available window titles or local Codex window events and reuses verified matches without waiting for a reply. If “Identifying chat…” changes to “Chat unconfirmed”, switch chats in that window or right-click to pin one. Pinning keeps the same chat selected across windows. Live usage comes from uncompressed session JSONL, a read-only state database and the title index in `~/.codex` or the app process's CODEX_HOME. Remote-only sessions and changed log formats may have no data. This project is unaffiliated with OpenAI.

For tracking issues, choose **TokenWink → Follow Diagnostics**. The last 120 state changes stay in memory with temporary window and chat numbers. Recording stops after five minutes. Copy or discard the report within 15 minutes of starting it. No automatic uploads.

The bar follows more closely while you drag a window. Low Power Mode or thermal pressure slows idle refreshes and pauses the border animation.

To update a source installation, run `git pull --ff-only` and repeat the installation command. To uninstall, run `scripts/manage.sh uninstall` from this checkout. This removes the user agent and preferences and moves the installed app to temporary storage. Your Codex files and source checkout are preserved.
