# Privacy and network access / 隐私与联网说明

## 中文

**默认本地运行。** 启动、切换会话和悬停均不发起在线账户查询。TokenWink 不探测网络，不发送遥测，不调用模型，不上传日志。无需联网即可统计已有记录。没有新日志时无法推算新用量。

- **读取范围**　窗口位置与尺寸、Codex 桌面日志、会话索引、SQLite 数据库、会话日志及关联的历史分段。文件可能含有对话、工具输出及私人路径。TokenWink 提取会话、用量、模型、时间、工作目录和额度等信息，不截屏。菜单会显示会话标题和部分路径，分享截图前请检查。
- **本机保存**　偏好设置包含布局、位置、显示选项和锁定的会话 ID。账号与用户标识仅在内存中用于匹配。TokenWink 不把账户响应、凭据或原始会话写入偏好设置。API 费用按内置价格估算，不代表账单。
- **检查更新**　仅在点击「TokenWink → 检查更新」时访问 GitHub 的公开发布接口。GitHub 可见 IP 地址等常规请求信息。请求不附带会话、用量或账号数据。不会自动下载或安装。开启「随 Codex 启动」会写入当前用户的 LaunchAgent，关闭后移除。
- **重置次数查询**　每次启动后，在可识别归属的 OpenAI 会话首次打开菜单时，TokenWink 会启动随桌面应用安装的 Codex CLI，自动联网查询一次。后续查询需手动点击。通过标准输入输出请求 `account/read` 和 `account/rateLimits/read`，不传对话，不直接读取密钥，不执行重置。CLI 使用自己的登录状态和网络配置。账户响应可能包含邮箱等额外字段，TokenWink 仅解码登录类型、匹配标识和重置所需字段。正数结果在内存中最多有效 5 分钟。确认零次后隐藏该项，直到重启或切换归属账号，不轮询。登录或工作区变化时请在官方页面核对账号。
- **离线与内网**　使用本地文件时，统计不依赖公网。查询失败不会显示为零次，不会自动重试。无法识别的接入方式不提供查询入口，第三方代理可能复用官方标识。如需关闭自动查询，运行 `defaults write io.github.kakaxi3019.TokenBar disableAutomaticResetCheck -bool true` 后重启 TokenWink。改用 `false` 可恢复。严格隔离时请同时使用本地磁盘并避免在线操作。网络卷、云同步目录和符号链接可能触发系统网络访问。
- **外部操作**　点击用量网页或查询结果会交给默认浏览器。新建对话会把工作目录交给 Codex。打开文件或目录使用系统应用，复制操作写入系统剪贴板。外部应用按各自设置运行。

## English

**Local by default.** Startup, navigation and hover do not issue online account requests. TokenWink does not probe networks, send telemetry, invoke models or upload logs. Existing local records work offline. New usage requires new records.

- **Local access.** TokenWink reads window geometry, Codex desktop logs, the session index, SQLite metadata, rollout files and linked history segments. These files can contain prompts, tool output and paths. It extracts session, usage, model, timing, directory and quota information. It takes no screenshots. Check visible titles and paths before sharing images.
- **Storage.** Preferences include layout, position, display options and the pinned thread ID. Account and user IDs are matched in memory. Credentials, account replies and raw sessions are never written to preferences. Estimates use bundled prices and may differ from bills.
- **Updates.** Only Check for Updates contacts the public GitHub releases API. GitHub sees normal connection metadata such as your IP address. No chats, usage or account details are sent. Nothing downloads or installs automatically. Start with Codex creates a per-user LaunchAgent and removes it when switched off.
- **Saved resets.** The first menu opened on an identified OpenAI chat starts the bundled CLI for one automatic online check per launch. Further checks require a click. TokenWink requests `account/read` and `account/rateLimits/read` over stdio. It sends no conversation, reads no secrets directly and never redeems a reset. The CLI uses its own authentication and network settings. Replies can include email and other fields. TokenWink decodes only sign-in type, matching IDs and reset fields. Positive results are valid in memory for up to five minutes. A confirmed zero hides the row until relaunch or a change of account. There is no polling. Verify the account on the official page, especially after switching workspaces.
- **Restricted networks.** Local statistics need no internet. Failed checks never imply zero resets or trigger automatic retries. Unknown providers have no lookup action. Proxies can reuse official labels. To disable automatic checks, run `defaults write io.github.kakaxi3019.TokenBar disableAutomaticResetCheck -bool true` and restart TokenWink. Use `false` to restore them. For strict isolation, also keep files on local storage and avoid online actions. Network mounts, cloud folders and symlinks may cause OS-level network traffic.
- **Handoffs.** Usage links and reset results open the default browser. New chat passes the working directory to Codex. File actions use system apps and copy actions use the system clipboard. These apps follow their own settings.
