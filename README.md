# TokenBar

[English guide](README.en.md) · [贡献指南](CONTRIBUTING.md) · [MIT](LICENSE)

TokenBar 是一个独立的 macOS 菜单栏应用。它在 Codex 桌面窗口下方显示当前会话的 Token 用量，切换对话时跟随本地导航记录。无需 API Key，运行时不联网。

![宽窗口，累计输入 250 万，其中 240 万缓存命中，命中率 96%](docs/preview.png)

窗口变窄时自动分两行。两张图均使用模拟数据。

![窄窗口双行显示](docs/narrow.png)

## 安装

需要 macOS 13 或更高版本、Swift 5.9+ 和带本地会话日志的 Codex 桌面应用。首次使用可运行 `xcode-select --install` 安装 Apple 命令行工具，再用 `swift --version` 检查版本。项目没有第三方依赖。

```bash
git clone https://github.com/kakaxi3019/TokenBar.git
cd TokenBar
scripts/manage.sh install
```

安装脚本在本机编译并临时签名，将应用放在 `~/Applications/TokenBar.app`。无需 sudo。默认安装用户级 LaunchAgent，在登录期间监听 Codex 启动事件。Codex 已运行时，TokenBar 会立即启动。退出 Codex 时浮条退出，监听器留在后台等待下一次启动。

只想手动启动可改用 `scripts/manage.sh install --manual`，这也会关闭本项目之前安装的随启服务。之后用 `open ~/Applications/TokenBar.app` 打开。若只想编译，运行 `scripts/build.sh`，产物在 `.build/TokenBar.app`。

## 使用

1. 打开 Codex 的一个本地对话，等一次模型调用结束。浮条在 Codex 位于前台时出现。
2. 点击浮条或 macOS 菜单栏的仪表盘图标，查看原始数值，切换「会话累计」和「最近一次调用」。一次提问可能触发多次模型调用。
3. 窗口下方放不下浮条时（如全屏或最大化），浮条自动移到窗口顶部。拖动可分别保存两种布局的位置。菜单可重置位置、隐藏或恢复浮条。
4. 并行工作时可锁定最近的会话，◆ 表示已锁定。选择「自动跟随当前查看的会话」恢复自动切换。

| 显示 | 含义 |
| --- | --- |
| 输入 | 含缓存命中的输入总量。未命中 = 输入 − 命中 |
| 输出 | 日志中的输出 Token，不与输入合并 |
| 命中率 | 命中 ÷ 输入。输入为零时显示 — |
| 上下文 | 按最近一次调用的 total_tokens 估算，两种显示模式下相同 |
| 剩余 | 按模型窗口上限估算，≤25% 橙色，≤10% 红色。缺少窗口信息时显示 — |

K 和 M 分别按千和百万取整显示，明细保留精确值。缓存命中已计入总输入。多次调用会反复计入历史上下文，累计输入可能远超窗口上限。压缩、推理和未完成的调用都会让上下文估算有偏差。这里显示的是本地用量，无法据此直接确定 API 账单或订阅余额。

## 数据与兼容性

独立社区项目，与 OpenAI 无隶属关系。应用读取本地文件，使用系统窗口元数据确定位置，不截屏、不修改 Codex、没有遥测。

- 从 `~/Library/Logs/com.openai.codex/` 中的导航事件识别最近打开的本地会话。多个窗口同时使用时，切换焦点可能没有新事件，可手动锁定。
- 在 `~/.codex` 下以只读方式查询 `state_*.sqlite`，从 `session_index.jsonl` 获取标题，从 `sessions/` 的 JSONL 文件末尾查找 token_count。索引不可用时按文件名查找。传给 TokenBar 进程的 CODEX_HOME 可更改数据目录，Finder 启动的应用通常不继承 shell 配置。
- 日志可能包含提示词和工具输出。程序会在内存中读取部分原文，菜单可见会话标题。偏好设置保存浮条位置、显示选项及手动锁定的会话 ID。分享截图前请遮挡敏感内容。

若浮条不见，先从菜单栏选择「显示浮条」或「重置位置」。若显示暂无数据，重新进入会话并完成一次调用，或手动锁定会话。仅支持能在本机找到未压缩日志的会话。Codex 更新可能改变内部格式或应用标识，自动跟随依赖这些非公开接口。遇到问题请提供系统版本、Codex 版本及脱敏复现步骤，勿上传原始日志。

## 更新与卸载

在仓库目录执行 `git pull --ff-only`，再重复原安装命令。卸载执行以下命令。

```bash
scripts/manage.sh uninstall
```

卸载会停用并移除 `~/Library/LaunchAgents/io.github.kakaxi3019.TokenBar.Watcher.plist`、清除应用偏好，将应用移到系统临时目录。保留源码及所有 Codex 数据。安装和卸载都只针对当前 macOS 用户。
