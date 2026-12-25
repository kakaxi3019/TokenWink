import Cocoa
import Core

private enum ToolAction {
  case copy(String)
  case open(URL)
  case edit(URL)
  case reveal(URL)
}

// A slow mount may block a filesystem call. Keep it off AppKit and bound pending work.
private let fileChecks: OperationQueue = {
  let queue = OperationQueue()
  queue.maxConcurrentOperationCount = 1
  queue.qualityOfService = .utility
  return queue
}()

private enum FileTool {
  case chat, projectConfig, instructions, working
  case file(URL)
  case folder(URL)

  func resolve(_ cwd: URL?, project: (config: URL?, instructions: URL?)?) -> ToolAction? {
    let path: URL?
    let directory: Bool
    switch self {
    case .chat, .working:
      path = cwd
      directory = true
    case .projectConfig:
      path = project?.config
      directory = false
    case .instructions:
      path = project?.instructions
      directory = false
    case .file(let url):
      path = url
      directory = false
    case .folder(let url):
      path = url
      directory = true
    }
    let key: URLResourceKey = directory ? .isDirectoryKey : .isRegularFileKey
    guard let path, FileManager.default.isReadableFile(atPath: path.path),
      (try? path.resourceValues(forKeys: [key]).allValues[key] as? Bool) == true
    else { return nil }
    if case .chat = self { return CodexTools.newChat(in: path).map(ToolAction.open) }
    return directory ? .reveal(path) : .edit(path)
  }
}

extension Monitor {
  func tools(advice: Guidance? = nil, in menu: NSMenu = NSMenu()) -> NSMenu {
    menu.autoenablesItems = false
    @discardableResult func item(_ title: String, _ action: ToolAction?, in parent: NSMenu)
      -> NSMenuItem
    {
      let row = parent.addItem(
        withTitle: title, action: #selector(performTool(_:)), keyEquivalent: "")
      row.target = self
      row.representedObject = action
      row.isEnabled = action != nil
      return row
    }
    let fm = FileManager.default
    let cwd = data?.settings?.directory ?? current?.settings?.directory
    var pending = [(NSMenuItem, FileTool)]()
    func local(_ name: String, _ tool: FileTool, in parent: NSMenu) {
      let row = item(name, nil, in: parent)
      row.toolTip = tr("正在检查路径…", "Checking path…")
      pending.append((row, tool))
    }
    defer {
      if !pending.isEmpty {
        let rows = pending.map { $0.0 }
        let tools = pending.map { $0.1 }
        let full = advice == nil
        fileChecks.cancelAllOperations()
        let job = BlockOperation()
        job.addExecutionBlock { [weak job] in
          guard job?.isCancelled == false else { return }
          let project =
            full
            ? cwd.flatMap { url in
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                ? CodexTools.projectFiles(at: url) : nil
            } : nil
          for (index, tool) in tools.enumerated() {
            guard job?.isCancelled == false else { return }
            let action = tool.resolve(cwd, project: project)
            RunLoop.main.perform(inModes: [.default, .eventTracking]) {
              let row = rows[index]
              row.representedObject = action
              row.isEnabled = action != nil
              switch action {
              case .edit(let url), .reveal(let url): row.toolTip = url.path
              case nil: row.toolTip = tr("路径不可用", "Path unavailable")
              default: row.toolTip = nil
              }
            }
          }
        }
        fileChecks.addOperation(job)
      }
    }
    if let advice, let window = advice.quota {
      if let context = advice.context {
        item(tr("上下文已用 ", "Context used ") + context.usedDisplay, nil, in: menu)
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
      local(tr("在当前项目新建对话", "New chat in this project"), .chat, in: menu)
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
    let home = Store.home
    let files = group(tr("配置与指令", "Settings and instructions"))
    local(tr("项目 config.toml", "Project config.toml"), .projectConfig, in: files)
    local(tr("项目 AGENTS.md", "Project AGENTS.md"), .instructions, in: files)
    files.addItem(.separator())
    local(
      tr("全局 config.toml", "Global config.toml"),
      .file(home.appendingPathComponent("config.toml", isDirectory: false)),
      in: files)
    local(
      tr("全局 AGENTS.md", "Global AGENTS.md"),
      .file(home.appendingPathComponent("AGENTS.md", isDirectory: false)), in: files)
    let dirs = group(tr("在 Finder 中查看", "Reveal in Finder"))
    local(tr("当前工作目录", "Working directory"), .working, in: dirs)
    local(tr("Codex 目录", "Codex home"), .folder(home), in: dirs)
    local(
      "Codex Skills", .folder(home.appendingPathComponent("skills", isDirectory: true)), in: dirs)
    local(
      tr("用户 Skills", "User skills"),
      .folder(
        fm.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills", isDirectory: true)),
      in: dirs)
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
