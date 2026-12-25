<h1 align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/icon.png"><img src="docs/icon.gif" width="40" height="40" align="absmiddle" alt=""></picture> TokenWink</h1>
<p align="center">
  <strong>跟随当前对话的 Token 用量悬浮条</strong><br>
  适用于 macOS 13+ 的 Codex 桌面版 · v0.6.0 · 无需 API Key
</p>
<p align="center">
  <strong>下载 ↓</strong>　<a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-arm64.dmg">Apple 芯片 · 547 KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-x86_64.dmg">Intel · 626 KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg">通用版 · 998 KB</a><br>
  <a href="GUIDE.zh-CN.md#homebrew">Homebrew</a> · <a href="GUIDE.zh-CN.md">使用指南</a> · <a href="README.md">English</a>
</p>

<p align="center"><sub>个人开发的第三方工具，非 Codex 官方项目，与 OpenAI 无隶属关系，未获其赞助或背书。</sub></p>

## 快速安装

1. 打开下载的 DMG，将 **TokenWink.app** 拖入「应用程序」。不确定芯片类型就下载通用版。
2. 启动 TokenWink，切回 Codex 本地对话。新对话在首次模型调用完成后显示用量。

应用未经 Apple 公证。[macOS 拦截说明](https://support.apple.com/zh-cn/102445) · [从 TokenBar 保留设置升级](GUIDE.zh-CN.md#从-tokenbar-升级)

<p align="center"><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/demo.gif"><img src="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/demo.gif" width="720" alt="TokenWink 自动跟随对话，切换统计、布局和深浅主题，预览并导出 PDF"></a><br>
<sub><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-2/TokenWink-zh.mp4">下载高清 MP4 · 30 秒</a> · 示例数据</sub></p>

## 使用浮条

默认显示输入、输出和缓存命中。切换对话时自动跟随，窗口下方空间不足时移到顶部。

- **单击**切换本轮和会话累计。
- **悬停**查看调用次数、上下文已用比例、剩余额度和 API 估价。
- **右键**锁定会话、自选字段，或在「外观」中选择浅色、深色或跟随系统。
- **[导出回复](GUIDE.zh-CN.md#导出回复)** 可选最新一条、多条或全部，支持预览 PDF、Markdown、长图、HTML 和 TXT。

**隐私与联网**　用量在本机统计，不上传对话，无遥测，不调用模型。仅在识别到符合条件的会话时，默认通过 Codex 联网查询免费重置次数，不执行重置。[关闭自动查询](PRIVACY.md#中文)

[更新记录](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [MIT 许可证](LICENSE)

---

<p align="center">这个项目完全由 <strong>GPT-6.3 Astra</strong> 开发，我负责不断「蹬模型」，把它迭代成了现在的样子。</p>

<p align="center">欢迎交流 · <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a></p>
