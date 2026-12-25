<h1 align="center"><img src="docs/icon.png" width="40" align="absmiddle" alt=""> TokenWink</h1>
<p align="center">
  <strong>跟随当前对话的 Token 用量悬浮条</strong><br>
  适用于 macOS 13+ 的 Codex 桌面版 · 安装包小于 1 MiB · 无需 API Key
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg"><strong>下载 Mac 版 ↓</strong></a> · <a href="GUIDE.zh-CN.md#homebrew">Homebrew</a> · <a href="GUIDE.zh-CN.md">使用指南</a> · <a href="README.md">English</a>
</p>

<p align="center"><sub>个人开发的第三方工具，非 Codex 官方项目，与 OpenAI 无隶属关系，未获其赞助或背书。</sub></p>

## 快速安装

1. 打开下载的 DMG，将 **TokenWink.app** 拖入「应用程序」。Apple 芯片与 Intel Mac 共用一个安装包。
2. 启动 TokenWink，切回 Codex 本地对话。新对话在首次模型调用完成后显示用量。

应用未经 Apple 公证。[macOS 拦截说明](https://support.apple.com/zh-cn/102445) · [从 TokenBar 保留设置升级](GUIDE.zh-CN.md#从-tokenbar-升级)

<p align="center"><a href="docs/demo.gif"><img src="docs/demo.gif" width="720" alt="TokenWink 跟随会话、切换统计、展开用量明细，并在窗口最大化时移到顶部"></a></p>

## 使用浮条

默认显示输入、输出和缓存命中。切换对话时浮条自动跟随，窗口下方空间不足时移到顶部。

- **单击**切换本轮用量和会话累计。
- **悬停**查看调用次数、上下文余量、可用额度和 API 费用估算。估算仅供参考，实际扣费以账单为准。
- **右键**固定对话、调整布局或开启「随 Codex 启动」。

**隐私与联网**　用量从本机 Codex 日志统计，不上传对话，无遥测，不调用模型。启动后首次识别到符合条件的 OpenAI 会话时，以及每次打开菜单时，通过 Codex 联网查询免费重置次数，不会消耗次数。[关闭自动查询](PRIVACY.md#中文)

[更新记录](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [MIT 许可证](LICENSE)

---

<p align="center">
  这个项目全部是用 <strong>GPT-6.3 Astra</strong> 开发的，我本人只是一直在不断通过「蹬模型」的方式迭代项目。<br>
  <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a>
</p>
