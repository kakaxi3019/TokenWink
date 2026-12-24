# TokenBar for macOS

[中文说明](README.md) · [Contributing](CONTRIBUTING.md) · [MIT](LICENSE)

TokenBar is an independent menu bar companion for Codex Desktop. It shows token usage for the local conversation you open. It runs offline, requires no API key and has a Chinese interface.

![Example using synthetic usage data](docs/preview.png)

Hover for 250 ms to see the latest turn, total usage, context and recorded quota windows. The card dismisses on pointer exit and passes clicks through. Left-click to switch between the conversation and the latest turn. Right-click or Control-click and choose 显示字段 to toggle fourteen metrics (本轮调用 always shows the latest turn’s call count), use 精简布局 for a compact preset or 恢复默认字段 to reset.

<img src="docs/details.png" width="345" alt="Hover card with simulated usage and quota windows">
<img src="docs/custom-provider.png" width="345" alt="Custom provider example">

The optional 会员 / 接入来源 badge shows the plan reported by recent OpenAI usage data, or a provider label. Names follow [Codex status](https://github.com/openai/codex/blob/main/codex-rs/tui/src/subscription.rs). Individual plans include Free, Go, Plus, and [Pro 100, Pro 200, and Pro 500](https://help.openai.com/en/articles/9793128-about-chatgpt-pro-tiers). The three Pro tiers correspond to `prolite`, `pro`, and `promax`, respectively. Detected custom, local and unidentified connections hide ChatGPT quotas. This is a log-based hint. It cannot authenticate proxies that reuse official metadata or distinguish accounts with the same plan.

The hover card estimates API-equivalent USD for the turn and conversation. Enable 显示字段 → API 折合 to show the selected scope on the strip. Enable 本月折合 for the monthly estimate. It stays fixed when you switch scopes.

With a fresh Go, Plus or Pro snapshot, TokenBar compares this local calendar month's API equivalent across sessions on the current plan with one US list-price month. It uses call timestamps, deduplicates matching timestamps and cumulative counts, and excludes other plans. Accounts sharing the same plan and log directory cannot be distinguished. Billing periods, taxes, credits and local prices may differ. This figure does not measure actual savings or remaining quota. While unavailable, the header can show the conversation comparison labeled 本会话.

A background worker checks JSONL files modified this month in `sessions/` and `archived_sessions/`. After initial indexing it checks roughly every 30 seconds while visible, reusing in-memory cursors and reading only additions to growing plain logs. Optional `zstd` in standard Homebrew or MacPorts locations enables streaming compressed logs without writing decompressed files. 部分 indicates incomplete coverage, such as unreadable archives, missing plan data, unknown rates or gaps. Deleted or remote-only logs cannot be counted.

The [bundled rates](Sources/Core/APIValue.swift) use [OpenAI Standard text prices](https://developers.openai.com/api/docs/pricing) as of 2026-12-24. Each call is priced separately for uncached input, cached input and output. Applicable long rates start above 272,000 input tokens including cache. Estimates exclude separate cache writes, tools, multimodal adjustments, speed premiums and discounts. Turn and conversation estimates scan the selected OpenAI log, up to 8 MiB per refresh and then incrementally. Unsupported providers, missing calls and unknown rates suppress affected estimates.

The hover card counts increases in cumulative usage during the current task as model calls. Repeated snapshots and quota-only updates do not count. Missing boundaries or counter resets can leave the count unavailable. Calls with no recorded usage are invisible. Total processed tokens include uncached input, cached input and output, including history read across calls.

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

Turn totals use the change in cumulative input and output since task_started. Missing markers or tasks exceeding the 16 MiB cold lookup budget can leave this blank. The quota fields (额度余量 and 额度重置) use the latest local snapshot across recent OpenAI threads with a matching plan. The strip shows the primary window when present. The card shows both when available. After 15 minutes or a reset, wait for a new sample. Check the timestamp after account switches, as local snapshots may belong to a previous account.

Context figures are estimates and can lag after compaction. Usage does not determine charges or plan limits. The ◆ mark indicates a pinned thread. Choose 会话 → 自动跟随 to follow navigation again. Use 显示浮条 to unhide or 重置位置 to reset the position.

## Privacy and limitations

The app reads window geometry and local files. It takes no screenshots, sends no telemetry and does not modify Codex. Local files can contain prompts and tool responses. Titles appear in the menu. Preferences store position, display options and a pinned thread ID.

Navigation detection relies on undocumented events in `~/Library/Logs/com.openai.codex/`. It can miss focus changes across windows. Reopen a conversation or pin it from the menu if the bar does not follow. Live usage comes from uncompressed session JSONL, a read-only state database and the title index in `~/.codex` or the app process's CODEX_HOME. Remote-only sessions and changed log formats may have no data. This project is unaffiliated with OpenAI.

To update, run `git pull --ff-only` and repeat the installation command. To uninstall, run `scripts/manage.sh uninstall` from this checkout. This removes the user agent and preferences and moves the installed app to temporary storage. Your Codex files and source checkout are preserved.
