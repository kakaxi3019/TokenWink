# TokenBar for macOS

[中文说明](README.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

TokenBar is an independent menu bar companion for Codex Desktop. It shows token usage for the local conversation you open. It runs offline, requires no API key and has a Chinese interface.

![Example using synthetic usage data](docs/preview.png)

Hover for 250 ms to see the latest turn, total usage, context and recorded quota windows. The card dismisses on pointer exit and passes clicks through. Left-click to switch between the conversation and the latest turn. Right-click or Control-click and choose 显示字段 to toggle fifteen metrics (本轮调用 always shows the latest turn’s call count), use 精简布局 for a compact preset or 恢复默认字段 to reset.

<img src="docs/details.png" width="345" alt="Hover card with simulated usage and quota windows">
<img src="docs/custom-provider.png" width="345" alt="Custom provider example">

The optional 会员 / 接入来源 badge shows the plan reported by recent OpenAI usage data, or a provider label. Names follow [Codex status](https://github.com/openai/codex/blob/main/codex-rs/tui/src/subscription.rs). Individual plans include Free, Go, Plus, and [Pro 100, Pro 200, and Pro 500](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers). The three Pro tiers correspond to `prolite`, `pro`, and `promax`, respectively. Detected custom, local and unidentified connections hide ChatGPT quotas. This is a log-based hint. It cannot authenticate proxies that reuse official metadata or distinguish accounts with the same plan.

The card rotates short Chinese reactions on successive hovers based on provider, cache hits, model calls, long replies and remaining context. Numbers come from local usage counters. Personalized greetings for Free, Go, Plus and each Pro tier require a recent explicit plan snapshot. High-usage subscription reactions require a fresh paid personal OpenAI plan and an API estimate of at least $100 per session or $10 per turn. They do not measure actual savings.

Weekly reactions use a seven-day snapshot less than 15 minutes old and stop at its reset time. The allowance may be shared with ChatGPT. Tier-specific messages combine a verified local plan snapshot with the turn call count. Custom providers get no ChatGPT quota or tier messages.

Local milestones use a read-only SQLite aggregate over main conversations with recorded usage for the same user and account, including archived threads. They count days with new conversations, consecutive creation days, local anniversaries and session token records. Continuing a thread does not count as starting one. Missing history affects these numbers. Cross-session milestones are omitted without account identifiers. Results are reused for five minutes on the same thread and refreshed on a thread or local day change. Session call milestones reuse the verified pricing scan with no extra log traversal.

The hover card estimates API-equivalent USD for the turn and conversation. Enable 显示字段 → API 折合 to show the selected scope on the strip.

The [bundled rates](Sources/Core/APIValue.swift) use [OpenAI Standard text prices](https://developers.openai.com/api/docs/pricing) as of 2026-12-24. Each call is priced separately for uncached input, cached input and output. Applicable long rates start above 272,000 input tokens including cache. Estimates exclude separate cache writes, tools, multimodal adjustments, speed premiums and discounts. The first two rows show turn and session totals. Pricing runs in the background. 计算中… means calculation is in progress and — means the estimate is unavailable. The card omits OpenAI estimates for third-party providers.

For split sessions TokenBar follows the selected conversation’s `history_base` links and byte boundaries. It reads plain JSONL directly. Optional `zstd` in standard Homebrew or MacPorts locations enables streaming compressed history without writing decompressed files. Install it with `brew install zstd` if needed. Missing history can prevent a session estimate while leaving a complete turn available. In-memory pricing cursors for the six most recent conversations avoid rescanning unchanged history on tab switches and consume only new bytes on append.

The hover card counts increases in cumulative usage during the current task as model calls. Repeated snapshots and quota-only updates do not count. Missing boundaries or counter resets can leave the count unavailable. Calls with no recorded usage are invisible. Total processed tokens include uncached input, cached input and output, including history read across calls.

## Context, quota and shortcuts

Context turns yellow at 30% remaining. At 15% or less, right-click the warning to copy `/compact`. At 5%, consider a handoff. Paste the handoff prompt into the original conversation, send it and copy the resulting summary into a new conversation in the same working directory. TokenBar never sends a prompt for you.

Fresh OpenAI quota snapshots trigger a temporary indicator at 10%, a stronger warning at 5% and reset information at zero. Expired windows and third-party providers do not trigger quota warnings. Warnings take priority over greetings without system notifications.

Right-click → **Codex 工具箱** to copy `/status`, open settings or visit the usage page in your browser. Open existing global and project `config.toml` and `AGENTS.md` files in TextEdit or locate working, Codex and Skills directories in Finder. Project paths are resolved up to the Git root or in the working directory outside Git. Missing entries stay disabled. Enable 模型 and 推理强度 under 显示字段 to show the recorded model and reasoning effort. Missing values display as —.

## Build and install

Use macOS 13 or later with Swift 5.9+ and a Codex desktop installation that writes local session logs. Install Apple's developer tools with `xcode-select --install` if needed. No third-party packages or elevated privileges are required.

```bash
git clone https://github.com/kakaxi3019/TokenBar.git
cd TokenBar
scripts/manage.sh install
```

The installer compiles and ad hoc signs the app locally, installs it in `~/Applications`, and loads a per-user LaunchAgent. The agent runs during your login session and opens TokenBar when Codex starts. Quitting Codex closes the bar. For manual launch only, run `scripts/manage.sh install --manual` and later `open ~/Applications/TokenBar.app`. For a build without installation run `scripts/build.sh`.

## Reading the bar

Open a local thread and wait for a model call to finish. The bar appears near the frontmost Codex window. When there is no room below the window, the bar moves to the top to keep the composer clear. Drag to reposition it. Each layout remembers its own position. Right-click the bar or click the menu bar gauge. Choose 用量明细 for exact counts or 统计范围 for the last model call.

| Label | Meaning |
| --- | --- |
| 累计 / 本轮 / 单次 | Conversation total, latest task or last model call. One prompt may cause several calls. |
| 输入 / 未命中 / 命中 | Input includes cache misses and hits. Do not add hits again. |
| 输出 / 命中率 | Output tokens and cached input divided by all input |
| 上下文 / 剩余 | Last call's total tokens and estimated percentage left in the model window |

Turn totals use the change in cumulative input and output since task_started. Missing markers or tasks exceeding the 16 MiB cold lookup budget can leave this blank. The quota fields (额度余量 and 额度重置) use the latest local snapshot across recent OpenAI threads with a matching plan. The strip prefers the active primary window. During a warning it uses the lowest remaining percentage across active windows and the corresponding reset time. The card shows both when available. After 15 minutes or a reset, wait for a new sample. Check the timestamp after account switches, as local snapshots may belong to a previous account.

Context figures are estimates and can lag after compaction. Usage does not determine charges or plan limits. The ◆ mark indicates a pinned thread. Choose 会话 → 自动跟随 to follow navigation again. Use 显示浮条 to unhide or 重置位置 to reset the position.

## Privacy and limitations

The app reads window geometry and local files. It takes no screenshots, sends no telemetry and does not modify Codex. Local files can contain prompts and tool responses. Titles appear in the menu. Preferences store position, display options and a pinned thread ID.

Navigation detection relies on undocumented events in `~/Library/Logs/com.openai.codex/`. It can miss focus changes across windows. Reopen a conversation or pin it from the menu if the bar does not follow. Live usage comes from uncompressed session JSONL, a read-only state database and the title index in `~/.codex` or the app process's CODEX_HOME. Remote-only sessions and changed log formats may have no data. This project is unaffiliated with OpenAI.

To update, run `git pull --ff-only` and repeat the installation command. To uninstall, run `scripts/manage.sh uninstall` from this checkout. This removes the user agent and preferences and moves the installed app to temporary storage. Your Codex files and source checkout are preserved.
