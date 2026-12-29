<h1 align="center"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/icon.png"><img src="docs/icon.gif" width="40" height="40" align="absmiddle" alt=""></picture> TokenWink</h1>
<p align="center">
  <strong>轻量的 macOS Token 用量浮条</strong><br>
  macOS 13+ · 安装包 770&nbsp;KB 起 · 本地统计 · 无需 API Key<br>
  <sub>适用于 Codex 桌面版的独立个人项目，与 OpenAI 无隶属关系，未获其赞助或背书。</sub>
</p>

<p align="center">
  <img src="docs/turn.zh.png" width="338" alt="浅色精简布局，显示本轮输入、输出和缓存命中量"><br>
  <img src="docs/preview.png" width="490" alt="深色标准布局，显示会话累计输入、输出、缓存命中率和上下文已用比例">
</p>

<p align="center">
  <strong>下载 v0.7.2</strong>　<a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-arm64.dmg">Apple&nbsp;芯片&nbsp;·&nbsp;770&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink-x86_64.dmg">Intel&nbsp;·&nbsp;877&nbsp;KB</a> · <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg">通用版&nbsp;·&nbsp;1.51&nbsp;MB</a><br>
  <a href="GUIDE.zh-CN.md#homebrew">Homebrew</a> · <a href="GUIDE.zh-CN.md">使用指南</a> · <a href="README.md">English</a>
</p>

## 在 Codex 里看用量

多窗口、多屏幕共用一条浮条，跟随当前 Codex 窗口。默认在下方，空间不足时自动上移。菜单栏显示进行中的对话数。

- **单击**切换本轮用量和会话累计。
- **悬停**查看调用次数、上下文占用、剩余额度。确认付费订阅后还可查看 [API 估价](GUIDE.zh-CN.md#用量说明)。
- **右键**自选字段、锁定会话，或[导出对话内容](GUIDE.zh-CN.md#导出对话内容)（PDF、Markdown、长图等）。

<details>
<summary>查看悬停卡片和额度边框说明</summary>

<p align="center"><img src="docs/details.png" width="345" alt="悬停卡片展示本轮明细、累计用量、API 估价和两档额度"></p>

<p align="center">
  <strong>只有周额度 · 整圈显示剩余比例（55%）</strong><br>
  <img src="docs/one-limit.zh.png" width="490" alt="只有周额度 · 整圈显示剩余比例（55%）">
</p>

<p align="center">
  <strong>同时有 5 小时额度和周额度</strong><br>
  <sub>上沿 · 5 小时剩余 72%　下沿 · 周额度剩余 55%</sub><br>
  <img src="docs/preview.png" width="490" alt="上沿显示 5 小时额度剩余 72%，下沿显示周额度剩余 55%">
</p>

<p align="center"><sub>API 和第三方接入不显示额度进度边框。</sub></p>

</details>

<p align="center"><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/demo.gif"><img src="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/demo.gif" width="580" alt="TokenWink 自动跟随对话，切换统计、布局和深浅主题，预览并导出 PDF"></a><br>
<sub><a href="https://github.com/kakaxi3019/TokenWink/releases/download/demos-3/TokenWink-zh.mp4">下载高清 MP4 · 30 秒</a> · 示例数据</sub></p>

## 快速安装

1. 打开下载的 DMG，将 **TokenWink.app** 拖入「应用程序」。不确定芯片类型就选通用版。
2. 启动 TokenWink，切回 Codex。新对话完成首次模型调用后就能看到用量。
3. 如需自动启动，右键浮条，勾选 **TokenWink → 随 Codex 启动**。

**升级**　先退出旧版，在原位置替换应用即可保留设置。[Homebrew 升级](GUIDE.zh-CN.md#homebrew)

应用未经 Apple 公证，首次打开可能被系统拦截。[macOS 拦截说明](https://support.apple.com/zh-cn/102445) · [从 TokenBar 保留设置升级](GUIDE.zh-CN.md#从-tokenbar-升级)

**隐私**　用量统计不上传对话、不调用模型、无遥测。符合条件的会话默认通过 Codex 联网查询免费重置次数，不会自动重置。[关闭自动查询](PRIVACY.md#中文)

[更新记录](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [安全反馈](SECURITY.md) · [MIT 许可证](LICENSE)

---

<p align="center">这个项目完全由 <strong>GPT-6.3 Astra</strong> 开发，我负责不断「蹬模型」，把它迭代成了现在的样子。</p>

<p align="center">欢迎交流 · <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a></p>
