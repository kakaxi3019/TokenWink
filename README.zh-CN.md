<h1 align="center"><img src="docs/icon.png" width="40" align="absmiddle" alt=""> TokenWink</h1>
<p align="center">
  为 Codex 打造的轻量级 Token 悬浮条，眨眼之间，用量尽在眼前。<br>
  <strong>&lt; 1 MiB</strong> · macOS 13+ · 离线统计 · 无需 API Key
</p>
<p align="center">
  <a href="https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg"><strong>下载 Mac 版 ↓</strong></a>　·　<a href="GUIDE.zh-CN.md">使用指南</a>　·　<a href="README.md">English</a>
</p>

## 快速安装与使用

**TokenBar 已更名为 TokenWink。** [老用户保留设置升级](GUIDE.zh-CN.md#从-tokenbar-升级)

1. **[下载 Mac 安装包（DMG）](https://github.com/kakaxi3019/TokenWink/releases/latest/download/TokenWink.dmg)**　Apple 芯片和 Intel Mac 共用一个安装包。
2. **安装**　双击打开 DMG，将 **TokenWink.app** 拖到 **应用程序** 文件夹。
3. **查看用量**　启动 TokenWink，切回 Codex 的本地对话。新对话在首次模型调用完成后显示用量。

应用未经 Apple 公证。如遇系统拦截，请先阅读 [Apple 安全说明](https://support.apple.com/zh-cn/102445)。

<p align="center"><a href="docs/demo.gif"><img src="docs/demo.gif" width="720" alt="TokenWink 跟随会话、切换统计、展开用量明细，并在窗口最大化时移到顶部"></a></p>

## 浮条操作

- 浮条跟随当前对话，显示输入、输出和缓存命中。**单击**切换本轮与累计用量，**悬停**查看调用次数、API 估价、上下文和剩余额度。
- **右键**锁定对话、切换布局或勾选「TokenWink → 随 Codex 启动」。窗口下方空间不足时，浮条自动移到顶部。

本地统计，无遥测，不调用模型。符合条件的会话首次打开菜单时会联网查询免费重置机会。[关闭查询](PRIVACY.md#中文)

[Homebrew 安装](GUIDE.zh-CN.md#安装) · [更新记录](CHANGELOG.md) · [贡献指南](CONTRIBUTING.md) · [MIT](LICENSE)

---

<p align="center">
  这个项目全部是用 <strong>GPT-6.3 Astra</strong> 开发的，我本人只是一直在不断通过「蹬模型」的方式迭代项目。<br>
  <a href="mailto:jupiter3019@163.com">jupiter3019@163.com</a>
</p>
