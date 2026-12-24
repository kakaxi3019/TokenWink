import Cocoa
import Core

private enum ToolAction {
  case copy(String)
  case open(URL)
  case edit(URL)
  case reveal(URL)
}

extension Monitor {
  func tools(advice: Guidance? = nil, in menu: NSMenu = NSMenu()) -> NSMenu {
    menu.autoenablesItems = false
    func item(_ title: String, _ action: ToolAction?, in parent: NSMenu) {
      let row = parent.addItem(
        withTitle: title, action: #selector(performTool(_:)), keyEquivalent: "")
      row.target = self
      row.representedObject = action
      row.isEnabled = action != nil
    }
    let fm = FileManager.default
    let cwd = data?.settings?.directory ?? current?.settings?.directory
    let folder = cwd.flatMap {
      (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true ? $0 : nil
    }
    if let advice, let window = advice.quota {
      if let context = advice.context {
        item(tr("上下文剩余 ", "Context left ") + context.display, nil, in: menu)
      }
      item(
        window.period + tr(" 额度剩余 ", " quota left ") + window.percent(at: advice.now) + " · "
          + window.countdown(at: advice.now) + tr("后重置", " to reset"), nil, in: menu)
      menu.addItem(.separator())
    }
    if advice == nil || advice?.context != nil {
      item(tr("复制 /compact 压缩命令", "Copy /compact"), .copy("/compact"), in: menu)
    }
    item(tr("复制会话交接提示词", "Copy handoff prompt"), .copy(CodexTools.handoff), in: menu)
    if advice == nil || advice?.context != nil {
      item(
        tr("在当前项目新建对话", "New chat in this project"),
        folder.flatMap(CodexTools.newChat).map(ToolAction.open), in: menu)
    }
    if advice == nil || advice?.quota != nil {
      menu.addItem(.separator())
      item(tr("复制 /status 状态命令", "Copy /status"), .copy("/status"), in: menu)
      if advice == nil {
        item(tr("打开 Codex 设置", "Open Codex settings"), .open(CodexTools.settings), in: menu)
      }
      item(tr("使用情况与计费（网页）", "Usage and billing (web)"), .open(CodexTools.usage), in: menu)
      menu.items.last?.toolTip = tr(
        "若未显示用量，请在 Codex 设置中选择「使用情况与计费」",
        "If unavailable, choose Usage & billing in Codex settings.")
    }
    guard advice == nil else { return menu }
    menu.addItem(.separator())
    func group(_ name: String) -> NSMenu {
      let sub = NSMenu()
      sub.autoenablesItems = false
      menu.addItem(withTitle: name, action: nil, keyEquivalent: "").submenu = sub
      return sub
    }
    func local(_ name: String, _ url: URL?, in parent: NSMenu, directory: Bool = false) {
      let action: ToolAction? = url.flatMap {
        guard fm.isReadableFile(atPath: $0.path) else { return nil }
        let key: URLResourceKey = directory ? .isDirectoryKey : .isRegularFileKey
        guard (try? $0.resourceValues(forKeys: [key]).allValues[key] as? Bool) == true else {
          return nil
        }
        return directory ? .reveal($0) : .edit($0)
      }
      item(name, action, in: parent)
      parent.items.last?.toolTip = url?.path ?? tr("未找到对应路径", "Path unavailable")
    }
    let home = Store.home
    let files = group(tr("配置与指令", "Settings and instructions"))
    let project = folder.map(CodexTools.projectFiles)
    local(tr("项目 config.toml", "Project config.toml"), project?.config, in: files)
    local(tr("项目 AGENTS.md", "Project AGENTS.md"), project?.instructions, in: files)
    files.addItem(.separator())
    local(
      tr("全局 config.toml", "Global config.toml"), home.appendingPathComponent("config.toml"),
      in: files)
    local(
      tr("全局 AGENTS.md", "Global AGENTS.md"), home.appendingPathComponent("AGENTS.md"), in: files)
    let dirs = group(tr("在 Finder 中查看", "Reveal in Finder"))
    local(tr("当前工作目录", "Working directory"), folder, in: dirs, directory: true)
    local(tr("Codex 目录", "Codex home"), home, in: dirs, directory: true)
    local("Codex Skills", home.appendingPathComponent("skills"), in: dirs, directory: true)
    local(
      tr("用户 Skills", "User skills"),
      fm.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills"),
      in: dirs, directory: true)
    return menu
  }

  @objc private func performTool(_ sender: NSMenuItem) {
    guard let action = sender.representedObject as? ToolAction else { return }
    let workspace = NSWorkspace.shared
    switch action {
    case .copy(let text):
      let board = NSPasteboard.general
      board.clearContents()
      if !board.setString(text, forType: .string) { NSSound.beep() }
    case .open(let url):
      if !workspace.open(url) { NSSound.beep() }
    case .reveal(let url):
      workspace.activateFileViewerSelecting([url])
    case .edit(let url):
      guard let editor = workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
      else {
        workspace.activateFileViewerSelecting([url])
        return
      }
      workspace.open([url], withApplicationAt: editor, configuration: .init()) { _, error in
        if error != nil { workspace.activateFileViewerSelecting([url]) }
      }
    }
  }
}
