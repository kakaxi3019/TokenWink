# Privacy and network access / 隐私与联网说明

## 中文

**用量统计在本机完成。** 免费额度重置次数默认通过 Codex 联网查询，可关闭。TokenWink 不探测网络，不发送遥测，不调用模型，不上传日志。无需联网即可统计已有记录。没有新日志时无法推算新用量。

下表中的会话文件位于 `CODEX_HOME`（默认 `~/.codex`）。TokenWink 只读访问这些记录。日志可能含提问、回复、工具输出和私人路径。

| 本机来源 | 用途 |
| --- | --- |
| macOS 提供的窗口位置、尺寸和可用标题 | 定位浮条，在内存中核对会话，不截屏 |
| `~/Library/Logs/com.openai.codex/` 下的桌面日志 | 跟随窗口和对话切换 |
| `state_*.sqlite`、`session_index.jsonl` | 查找会话、标题、工作目录、日志位置及接入信息 |
| `sessions/` 下的会话日志及关联历史分段 | 统计用量、调用、时间和额度，识别任务状态、分叉和上下文压缩。打开导出窗口时还会解析提问和回复 |

- **系统状态**　TokenWink 会向系统查询距上次输入的时间，以减少空闲刷新。它不监听或保存输入内容。收到锁屏、休眠或切换用户的系统通知时，浮条暂停跟踪和刷新，不保存这些事件。菜单会显示会话标题和部分路径，分享截图前请检查。
- **跟随诊断**　默认关闭。开启后仅在内存保留最近 120 条状态变化，使用临时编号。5 分钟后停止记录，开启 15 分钟后清除。仅手动复制，不自动上传。
- **本机保存**　偏好设置包含布局、位置、显示选项和锁定的会话 ID。多窗口时，系统临时目录缓存已确认的窗口编号对应关系，按 Codex 进程号和启动时间区分。Codex 重启后旧映射失效。缓存不含标题、会话 ID、对话或用量。账号与用户标识仅在内存中用于匹配。TokenWink 不把账户响应、凭据或原始会话写入偏好设置。API 费用按内置价格估算，不代表账单。
- **检查更新**　仅在点击「TokenWink → 检查更新」时访问 GitHub 的公开发布接口。GitHub 可见 IP 地址等常规请求信息。请求不附带会话、用量或账号数据。不会自动下载或安装。开启「随 Codex 启动」会写入当前用户的 LaunchAgent，关闭后移除。
- **重置次数查询**　启动后首次识别到符合条件的 OpenAI 会话时，后台查询一次免费额度重置次数。缓存失效后，再打开浮条或菜单栏菜单时刷新。同一时间只运行一个查询。TokenWink 使用桌面应用自带的 Codex CLI，通过标准输入输出请求 `account/read` 和 `account/rateLimits/read`，不传对话，不直接读取密钥，不执行重置。CLI 使用自己的登录状态和网络配置。账户响应可能包含邮箱等额外字段，TokenWink 仅解码登录类型、匹配标识和重置所需字段。查询结果（含零次）在内存中最多有效 5 分钟。确认零次后隐藏该项，到期或点击结果后清除缓存，不定时轮询。登录或工作区变化时请在官方页面核对账号。
- **离线与内网**　使用本地文件时，统计不依赖公网。查询失败时显示暂不可用，30 秒后再打开菜单时重试。无法识别的接入方式不提供查询入口，第三方代理可能复用官方标识。自动查询默认开启。右键浮条 → TokenWink → 取消勾选「自动查询免费额度重置次数」，立即清除缓存，不再发起自动查询。已发出的请求无法撤回，返回结果会被丢弃。严格隔离时请同时使用本地磁盘并避免在线操作。网络卷、云同步目录和符号链接可能触发系统网络访问。
- **导出对话内容**　打开导出窗口时在本机读取当前会话的回复和提问，即使不勾选「包含我的提问」，也需要解析提问来匹配回复。首次默认不导出提问。本机只记住此开关的状态，不把提问内容写入偏好设置。排版使用随应用提供的 Marked 和系统 WebKit，不下载图片、不调用模型、不创建对话索引。预览在本机按需生成，窗口只保留最近一份结果。更改导出选项或关闭窗口会清除缓存。确认保存后才写入目标文件。生成 PDF 会使用本地临时文件，生成结束或取消后清理。正文可能包含个人信息和本地路径，分享前请检查。其他应用打开 Markdown 时可能加载外部图片。
- **外部操作**　点击用量网页或查询结果会交给默认浏览器。配置文件交给系统默认应用，目录在 Finder 中打开，复制操作写入系统剪贴板。外部应用按各自设置运行。

## English

**Usage is calculated locally.** Online reset checks are enabled by default and can be disabled. TokenWink does not probe networks, send telemetry, invoke models or upload logs. Existing local records work offline. New usage requires new records.

Session files below are relative to `CODEX_HOME` (default `~/.codex`). TokenWink reads these records without modifying them. Logs may contain prompts, replies, tool output and private paths.

| Local source | Purpose |
| --- | --- |
| Window geometry and available titles from macOS | Position the bar and match chats in memory without screenshots |
| Desktop logs under `~/Library/Logs/com.openai.codex/` | Follow window and conversation changes |
| `state_*.sqlite` and `session_index.jsonl` | Locate sessions, titles, working directories, logs and provider metadata |
| Rollouts and linked history segments under `sessions/` | Track usage, calls, timing, quotas, task status, forks and compaction. Opening export also parses questions and replies |

- **System state.** TokenWink checks the time since the last input to reduce idle refreshes. It does not monitor or store input content. When macOS signals a lock, sleep or user switch, the bar pauses window tracking and usage updates. These events are not stored. Check visible titles and paths before sharing images.
- **Follow Diagnostics.** Off by default. Keeps up to 120 state changes in memory with temporary identifiers. Recording stops after five minutes and data clears 15 minutes after starting. Copying is manual. Nothing is uploaded.
- **Storage.** Preferences include layout, position, display options and the pinned thread ID. For multiple windows, a temporary local file stores confirmed numeric window pairs keyed by Codex process ID and launch time. Restarting Codex invalidates these pairs. This cache contains no titles, chat IDs, messages or usage. Account and user IDs are matched in memory. Credentials, account replies and raw sessions are never written to preferences. Estimates use bundled prices and may differ from bills.
- **Updates.** Only Check for Updates contacts the public GitHub releases API. GitHub sees normal connection metadata such as your IP address. No chats, usage or account details are sent. Nothing downloads or installs automatically. Start with Codex creates a per-user LaunchAgent and removes it when switched off.
- **Saved resets.** TokenWink checks for free resets online through Codex when it first identifies an eligible OpenAI chat after launch and on menu open when the cached result has expired. Concurrent checks share one CLI request for the same account. TokenWink requests `account/read` and `account/rateLimits/read` over stdio. It sends no conversation, reads no secrets directly and never redeems a reset. The CLI uses its own authentication and network settings. Replies can include email and other fields. TokenWink decodes only sign-in type, matching IDs and reset fields. Results, including zero, are valid in memory for up to five minutes. Opening the result or reaching a known expiry clears the cache. A confirmed zero hides the row until new credits are found. There is no polling. Verify the account on the official page, especially after switching workspaces.
- **Restricted networks.** Local statistics need no internet. Failed checks show as unavailable and retry when a menu is opened after 30 seconds. Unknown providers have no lookup action. Proxies can reuse official labels. Checks default to on. Right-click the bar → TokenWink → uncheck **Check for free quota resets automatically**. This clears cached results and stops new checks. Requests already sent cannot be recalled. Their results are discarded. For strict isolation, also keep files on local storage and avoid online actions. Network mounts, cloud folders and symlinks may cause OS-level network traffic.
- **Export conversation.** Opening the export dialog reads replies and questions from the current session locally. Questions are parsed to match replies even when excluded from the file, which is the initial setting. Only the toggle state is remembered locally, never the question text. Bundled Marked and system WebKit render locally without image downloads, model calls or a persistent chat index. Previews are generated locally on request. The window keeps one result and clears it when you change export options or close the window. PDF generation uses a local temporary file removed after rendering or cancellation. The destination is written only after confirmation. Review private paths and personal details before sharing. Other Markdown readers may load external images.
- **Handoffs.** Usage links and reset results open the default browser. Configuration files open in the default app and folders in Finder. Copy actions use the system clipboard. These apps follow their own settings.
