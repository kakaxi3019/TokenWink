import Cocoa
import Core

private enum ToolAction {
  case handoff
  case open(URL)
  case edit(URL)
  case folder(URL)
}

// A slow mount may block a filesystem call. Never probe paths on the menu thread.
private let fileChecks: OperationQueue = {
  let queue = OperationQueue()
  queue.maxConcurrentOperationCount = 1
  queue.qualityOfService = .utility
  return queue
}()

extension Monitor {
  @discardableResult
  private func tool(_ title: String, _ action: ToolAction, in menu: NSMenu) -> NSMenuItem {
    let row = menu.addItem(withTitle: title, action: #selector(performTool(_:)), keyEquivalent: "")
    row.target = self
    row.representedObject = action
    return row
  }

  func tools(in menu: NSMenu) {
    fileChecks.cancelAllOperations()
    menu.autoenablesItems = false
    tool(tr("复制会话交接提示词", "Copy handoff prompt"), .handoff, in: menu)
    menu.addItem(.separator())
    tool(tr("打开 Codex 设置", "Open Codex settings"), .open(CodexTools.settings), in: menu)
    if CodexTools.showsBilling(source: source, quota: quota) {
      tool(tr("使用情况与计费 ↗", "Usage and billing ↗"), .open(CodexTools.usage), in: menu)
        .toolTip = tr("在浏览器中查看 ChatGPT 官方用量页", "Open ChatGPT usage in your browser")
    }
    menu.addItem(.separator())
    func group(_ title: String, _ id: String) {
      let sub = NSMenu()
      sub.identifier = NSUserInterfaceItemIdentifier(id)
      sub.autoenablesItems = false
      sub.delegate = self
      sub.addItem(withTitle: tr("正在检查…", "Checking…"), action: nil, keyEquivalent: "").isEnabled = false
      menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = sub
    }
    group(tr("配置与指令", "Settings and instructions"), "configs")
    group(tr("在 Finder 中打开", "Open in Finder"), "folders")
  }

  func loadToolPaths(in menu: NSMenu) {
    // Resolve each group once per toolbox opening, only when the user enters it.
    menu.delegate = nil
    resolveTarget(readSettings: true) { [weak self, weak menu] _, _, cwd in
      guard let self, let menu, self.showing else { return }
      self.checkToolPaths(in: menu, cwd: cwd)
    }
  }

  private func checkToolPaths(in menu: NSMenu, cwd: URL?) {
    let configs = menu.identifier?.rawValue == "configs"
    let job = BlockOperation()
    job.addExecutionBlock { [weak job, weak menu, weak self] in
      guard job?.isCancelled == false else { return }
      let home = Store.home
      let fm = FileManager.default
      var rows = [(String, URL)]()
      func add(_ title: String, _ path: URL?) {
        guard job?.isCancelled == false, let path, fm.isReadableFile(atPath: path.path),
          let type = try? path.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType,
          type == (configs ? .regular : .directory)
        else { return }
        rows.append((title, path))
      }
      if configs {
        let project = cwd.flatMap { url in
          (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            ? CodexTools.projectFiles(at: url) : nil
        }
        add(tr("项目 config.toml", "Project config.toml"), project?.config)
        add(tr("项目 AGENTS.md", "Project AGENTS.md"), project?.instructions)
        add(tr("全局 config.toml", "Global config.toml"), home.appendingPathComponent("config.toml"))
        add(tr("全局 AGENTS.md", "Global AGENTS.md"), home.appendingPathComponent("AGENTS.md"))
      } else {
        add(tr("当前工作目录", "Working directory"), cwd)
        add(tr("Codex 目录", "Codex home"), home)
        add("Codex Skills", home.appendingPathComponent("skills"))
        add(tr("用户 Skills", "User skills"), fm.homeDirectoryForCurrentUser.appendingPathComponent(".agents/skills"))
      }
      guard job?.isCancelled == false else { return }
      let results = rows
      RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self, weak menu] in
        guard let self, let menu else { return }
        if results.isEmpty {
          menu.items.first?.title = configs
            ? tr("未找到可用配置或指令", "No settings or instructions found")
            : tr("暂无可用目录", "No folders available")
          return
        }
        menu.removeAllItems()
        for (title, url) in results {
          self.tool(title, configs ? .edit(url) : .folder(url), in: menu).toolTip = url.path
        }
      }
    }
    fileChecks.addOperation(job)
  }

  @objc private func performTool(_ sender: NSMenuItem) {
    guard let action = sender.representedObject as? ToolAction else { return }
    let workspace = NSWorkspace.shared
    switch action {
    case .handoff:
      let board = NSPasteboard.general
      board.clearContents()
      if !board.setString(CodexTools.handoff, forType: .string) { NSSound.beep() }
    case .open(let url):
      if !workspace.open(url) { NSSound.beep() }
    case .folder(let url):
      guard let finder = workspace.urlForApplication(withBundleIdentifier: "com.apple.finder") else {
        NSSound.beep()
        return
      }
      workspace.open([url], withApplicationAt: finder, configuration: .init()) { _, error in
        if error != nil { NSSound.beep() }
      }
    case .edit(let url):
      guard let editor = workspace.urlForApplication(toOpen: url)
        ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.TextEdit")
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
