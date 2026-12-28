import Cocoa
import Core

private final class ProjectMenu: NSMenu {
  var project: ChatProject?
}

final class ChatMenu: NSMenu {
  var rows = [(item: NSMenuItem, url: URL, title: String)]()
  var ticker: Timer?
  var activeURLs = Set<URL>()

  func render(_ chats: [URL: RunningChat], quiet: Set<URL>, at now: Date) {
    for (item, url, title) in rows {
      let running = chats[url]
      let elapsed = running?.clock?.seconds(at: now).map(TurnClock.format)
      let text = running.map {
        "● " + (elapsed.map { $0 + "  " } ?? "") + title + "  ·  " + $0.summary
      } ?? (quiet.contains(url) ? title + tr("  ·  状态待确认", "  ·  Status unconfirmed") : title)
      guard item.title != text else { continue }
      item.title = text
      guard let elapsed else {
        item.attributedTitle = nil
        continue
      }
      let label = NSMutableAttributedString(string: text)
      let font = NSFont.monospacedDigitSystemFont(
        ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .medium)
      label.addAttribute(.font, value: font, range: (text as NSString).range(of: elapsed))
      item.attributedTitle = label
    }
  }
}

extension Monitor: NSMenuDelegate {
  // One template for the menu bar and restore hint, drawn at the display scale.
  static let brandMark = makeMark(1)

  private static func makeMark(_ wink: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
      func capsule(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        let radius = min(width, height) / 2
        NSBezierPath(
          roundedRect: NSRect(x: x, y: y, width: width, height: height),
          xRadius: radius, yRadius: radius
        ).fill()
      }
      NSColor.black.setFill()
      capsule(1, 12.5, 16, 3.5)
      capsule(2.5, 5.5, 3, 5.5)
      capsule(7.5, 2, 3, 9)
      if wink == 0 {
        capsule(12.7, 7.75, 3, 3)
      } else {
        func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
          NSPoint(x: 14.2 + x * 0.03 * wink, y: 9.25 + y * 0.03 * wink)
        }
        let eye = NSBezierPath()
        eye.move(to: point(40, 49))
        eye.curve(to: point(-43, 0), controlPoint1: point(9, 39), controlPoint2: point(-21, 21))
        eye.curve(to: point(44, -34), controlPoint1: point(-10, 0), controlPoint2: point(19, -13))
        eye.lineWidth = 3 - 1.6 * wink
        eye.lineCapStyle = .round
        eye.lineJoinStyle = .round
        NSColor.black.setStroke()
        eye.stroke()
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = "TokenWink"
    return image
  }

  func setLaunchMark() {
    guard let button = item.button else { return }
    guard !preview, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      button.image = Self.brandMark
      return
    }
    blinkMark(delay: 0.52)
  }

  func blinkMark(delay: Double = 0) {
    guard let button = item.button else { return }
    blinkGeneration += 1
    let generation = blinkGeneration
    // One 600 ms blink. Only the small status item animates, never the app icon.
    let openEye = Self.makeMark(0)
    button.image = openEye
    let start = DispatchTime.now() + delay
    let poses = [1, 3, 5, 6, 7, 8, 7, 6, 5, 4, 2, 1, 0]
    var offset = 0
    for pose in poses {
      DispatchQueue.main.asyncAfter(deadline: start + .milliseconds(offset)) { [weak self, weak button] in
        guard let button, self?.blinkGeneration == generation else { return }
        if pose == 8 || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
          button.image = Self.brandMark
        } else {
          let t = CGFloat(pose) / 8
          button.image = pose == 0 ? openEye : Self.makeMark(t * t * (3 - 2 * t))
        }
      }
      offset += pose == 8 ? 160 : 40
    }
  }


  func menuWillOpen(_ menu: NSMenu) {
    guard let menu = menu as? ChatMenu else { return }
    openChats = menu
    syncChats(menu)
  }

  func menuDidClose(_ menu: NSMenu) {
    guard let menu = menu as? ChatMenu else { return }
    menu.ticker?.invalidate()
    menu.ticker = nil
    openChats = nil
  }

  func syncChats(_ menu: ChatMenu) {
    if menu.rows.isEmpty || menu.activeURLs != Set(runningChats.keys) {
      buildChatRows(menu)
      menu.activeURLs = Set(runningChats.keys)
    }
    menu.render(runningChats, quiet: quietChats, at: Date())
    guard !tracking.paused, menu.rows.contains(where: { runningChats[$0.url] != nil }) else {
      menu.ticker?.invalidate()
      menu.ticker = nil
      return
    }
    guard menu.ticker == nil else { return }
    // Menu tracking suspends the normal window timer. Reuse the throttled reader for completions.
    let ticker = Timer(timeInterval: 1, repeats: true) { [weak self, weak menu] timer in
      guard let self, let menu else {
        timer.invalidate()
        return
      }
      menu.render(self.runningChats, quiet: self.quietChats, at: Date())
      if !preview { self.refresh(force: !self.panel.isVisible) }
    }
    ticker.fireDate = Date().addingTimeInterval(1)
    menu.ticker = ticker
    RunLoop.main.add(ticker, forMode: .common)
  }

  private func buildChatRows(_ menu: ChatMenu) {
    while menu.numberOfItems > 1 { menu.removeItem(at: menu.numberOfItems - 1) }
    menu.rows.removeAll(keepingCapacity: true)
    let choices = ChatChoices(recent, current: current?.id, running: runningChats, quiet: quietChats)
    func section(_ caption: String, _ rows: [Record]) {
      guard !rows.isEmpty else { return }
      menu.addItem(.separator())
      if #available(macOS 14.0, *) { menu.addItem(.sectionHeader(title: caption)) }
      else { menu.addItem(withTitle: caption, action: nil, keyEquivalent: "").isEnabled = false }
      for record in rows {
        let name = titles[record.id] ?? String(record.id.suffix(10))
        let nested = record.parentID.map { id in rows.contains { $0.id == id && !$0.isAttached } } ?? false
        let item = chatItem(in: menu, id: record.id, name: name, side: record.isAttached, nested: nested)
        menu.rows.append((item, record.url, item.title))
      }
    }
    section(tr("正在进行", "Running"), choices.active)
    section(needsChatPin ? tr("最近会话 · 点击锁定", "Recent chats · Click to pin")
      : tr("最近会话", "Recent chats"), choices.recent)
    let more = NSMenu()
    more.identifier = NSUserInterfaceItemIdentifier("history")
    more.delegate = self
    more.addItem(withTitle: tr("正在读取…", "Loading…"), action: nil, keyEquivalent: "").isEnabled = false
    menu.addItem(.separator())
    menu.addItem(withTitle: tr("更多会话", "More chats"), action: nil, keyEquivalent: "").submenu = more
  }

  @discardableResult
  private func chatItem(in menu: NSMenu, id: String, name: String, side: Bool, nested: Bool) -> NSMenuItem {
    let title = side ? tr("侧边聊天 · ", "Side chat · ") + name : name
    let item = menu.addItem(withTitle: title, action: #selector(select(_:)), keyEquivalent: "")
    item.target = self
    item.representedObject = id
    item.state = pin == id ? .on : .off
    item.indentationLevel = nested ? 1 : 0
    if current?.id == id {
      item.image = NSImage(systemSymbolName: pin == id ? "lock.fill" : "location.fill",
        accessibilityDescription: tr("当前统计会话", "Tracked chat"))
    }
    item.toolTip = pin == id ? tr("已锁定此会话", "Pinned chat")
      : tr("点击锁定此会话的用量", "Click to pin usage for this chat")
    return item
  }

  private func loadHistory(in menu: NSMenu) {
    menu.delegate = nil
    let store = self.store
    store.sessionQueue.async { [weak self, weak menu] in
      guard menu != nil else { return }
      let projects = store.catalog.projects()
      RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self, weak menu] in
        guard let self, let menu, self.showing else { return }
        menu.removeAllItems()
        guard let projects, !projects.isEmpty else {
          for row in self.recent where !row.isAgent {
            self.chatItem(in: menu, id: row.id, name: self.titles[row.id] ?? String(row.id.suffix(10)),
              side: row.isAttached, nested: false)
          }
          if menu.numberOfItems == 0 {
            menu.addItem(withTitle: tr("暂无可用会话", "No chats available"),
              action: nil, keyEquivalent: "").isEnabled = false
          }
          return
        }
        for project in projects {
          let child = ProjectMenu()
          child.project = project
          child.delegate = self
          child.addItem(withTitle: tr("正在读取…", "Loading…"), action: nil, keyEquivalent: "").isEnabled = false
          menu.addItem(withTitle: project.name, action: nil, keyEquivalent: "").submenu = child
        }
      }
    }
  }

  // AppKit asks for a submenu's contents only when the user navigates into it.
  func menuNeedsUpdate(_ menu: NSMenu) {
    if let chats = menu as? ChatMenu {
      buildChatRows(chats)
      chats.activeURLs = Set(runningChats.keys)
      return
    }
    if let child = menu as? ProjectMenu, let project = child.project {
      child.delegate = nil
      DispatchQueue.global(qos: .userInitiated).async { [weak child, weak self] in
        guard child != nil else { return }
        let available = project.availableIDs(home: Store.home)
        RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self, weak child] in
          guard let self, let child, self.showing else { return }
          child.removeAllItems()
          for chat in project.chats {
            let item = self.chatItem(in: child, id: chat.id, name: chat.name,
              side: chat.parent != nil, nested: chat.nested)
            if !available.contains(chat.id) {
              item.action = nil
              item.isEnabled = false
              item.title += tr(" · 暂无本地记录", " · No local log")
              item.toolTip = tr("请先在 Codex 中打开此会话", "Open this chat in Codex first")
            }
          }
        }
      }
      return
    }
    switch menu.identifier?.rawValue {
    case "history": loadHistory(in: menu)
    case "tools":
      menu.removeAllItems()
      tools(in: menu)
    case "configs", "folders":
      loadToolPaths(in: menu)
    default: break
    }
  }

  @objc func openMenu() { showMenu(event: nil) }

  func showMenu(event: NSEvent?) {
    guard !tracking.paused, !showing else { return }
    dismissRestoreHint()
    refresh(force: true)
    hover(false)
    showing = true
    defer {
      showing = false
      position()
    }
    let menu = makeMenu()
    if let event {
      NSMenu.popUpContextMenu(menu, with: event, for: bar)
    } else if let button = item.button {
      let bounds = button.bounds
      let anchor = NSPoint(x: bounds.minX, y: button.isFlipped ? bounds.maxY : bounds.minY)
      menu.popUp(positioning: nil, at: anchor, in: button)
    }
  }

  func makeMenu() -> NSMenu {
    let menu = NSMenu()
    func row(_ parent: NSMenu, _ text: String, _ key: String = "", _ checked: Bool = false) {
      let item = parent.addItem(
        withTitle: text, action: key.isEmpty ? nil : #selector(select(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = key
      item.state = checked ? .on : .off
    }
    func group(_ title: String, _ child: NSMenu = NSMenu()) -> NSMenu {
      menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
      return child
    }
    let hidden = defaults.bool(forKey: "hidden")
    if hidden {
      row(menu, tr("显示浮条", "Show bar"), "hide")
      menu.addItem(.separator())
    }
    if data == nil && !needsChatPin && waiting != .identifying {
      let help = group(tr("用量帮助", "Usage help"))
      row(help, waiting.message)
      if waiting == .missingHome {
        row(help, tr("检查 CODEX_HOME 路径和读取权限", "Check CODEX_HOME and read permissions"))
      } else {
        row(
          help, tr("确认已登录或已配置模型，再打开本地会话", "Check sign-in or provider setup, then open a local chat")
        )
      }
      row(help, tr("恢复自动跟随并重试", "Follow active chat and retry"), "auto")
    }
    if !preview, resetMenu.enabled {
      let slot = menu.numberOfItems
      resolveTarget(readSettings: true) { [weak self, weak menu] record, _, _ in
        guard let self, let menu, self.showing, let record else { return }
        self.resetMenu.add(to: menu, at: slot, for: record)
      }
    }
    let scope = group(tr("统计范围 · ", "Scope · ") + modeName)
    row(scope, data?.sessionTitle ?? tr("会话累计", "Session"), "total", mode == "total")
    row(scope, tr("本轮对话", "Latest turn"), "turn", mode == "turn")
    row(scope, tr("最近一次调用", "Last call"), "last", mode == "last")
    _ = group(tr("布局与字段 · ", "Layout & fields · ") + Metric.Layout(fields).name, fieldMenu())
    let appearance = group(tr("外观 · ", "Appearance · ") + theme.title)
    for choice in StripTheme.allCases {
      row(appearance, choice.title, "theme." + choice.rawValue, theme == choice)
    }
    appearance.addItem(.separator())
    row(appearance, tr("浮条显示在窗口上方", "Show bar above window"), "preferTop", preferTop)
    appearance.items.last?.toolTip = tr(
      "取消勾选后，浮条默认显示在窗口下方，空间不足时自动上移。",
      "When unchecked, the bar sits below Codex unless there isn’t enough room.")
    row(appearance, tr("额度进度边框", "Quota progress border"), "quotaBorder", quotaBorderEnabled)
    appearance.items.last?.toolTip = tr(
      "边框显示订阅剩余额度，额度较低时轻微呼吸提醒。",
      "The border shows your remaining plan quota and gently pulses when it’s low.")
    let following =
      pin == nil ? tr("会话 · 自动跟随", "Chat · Following") : tr("会话 · 已锁定", "Chat · Pinned")
    let sessions = ChatMenu()
    sessions.delegate = self
    _ = group(
      following + (runningChats.isEmpty ? "" : " · " + runningDetail), sessions)
    let follow =
      pin == nil
      ? tr("自动跟随", "Follow active chat") : tr("取消锁定，自动跟随", "Unpin and follow active chat")
    row(sessions, follow, "auto", pin == nil)
    if pin != nil {
      sessions.items.last?.image = NSImage(
        systemSymbolName: "lock.open", accessibilityDescription: nil)
    }
    sessions.addItem(withTitle: "…", action: nil, keyEquivalent: "")
    menu.addItem(.separator())
    let export = menu.addItem(
      withTitle: ReplyWindow.exportTitle + "…",
      action: current != nil || hidden ? #selector(openExport) : nil, keyEquivalent: "")
    export.target = self
    let toolboxTitle = tr("Codex 工具箱", "Codex tools")
    let toolbox = group(toolboxTitle)
    toolbox.identifier = NSUserInterfaceItemIdentifier("tools")
    toolbox.delegate = self
    toolbox.addItem(withTitle: toolboxTitle, action: nil, keyEquivalent: "").isEnabled = false
    if !hidden { row(menu, tr("隐藏浮条", "Hide bar"), "hide") }
    row(menu, tr("重置位置", "Reset position"), "reset")
    menu.addItem(.separator())
    let settings = group("TokenWink · " + version)
    settings.autoenablesItems = false
    row(settings, tr("随 Codex 启动", "Start with Codex"), "startup", Startup.configured)
    settings.items.last?.isEnabled = !changingStartup
    row(settings, tr("自动查询免费额度重置次数", "Check for free quota resets automatically"),
      "automaticResets", resetMenu.enabled)
    settings.items.last?.toolTip = tr("通过 Codex 联网查询，不消耗模型额度，不会自动重置。",
      "Checks online via Codex. No model usage or automatic reset.")
    row(settings, checkingRelease ? tr("正在检查…", "Checking…") : tr("检查更新…", "Check for Updates…"), "updates")
    settings.items.last?.isEnabled = !checkingRelease
    if let diagnostics {
      let active = diagnostics.recording(at: ProcessInfo.processInfo.systemUptime)
      row(settings, active ? tr("结束并复制诊断", "Stop and Copy Diagnostics")
        : tr("复制诊断结果", "Copy Diagnostics"), "copyDiagnostics")
      row(settings, tr("丢弃诊断记录", "Discard Diagnostics"), "discardDiagnostics")
    } else {
      row(settings, tr("跟随诊断（5 分钟）", "Follow Diagnostics (5 min)"), "diagnostics")
      settings.items.last?.toolTip = tr("仅在内存中记录窗口切换和任务状态，不含标题和对话内容。",
        "Records window changes and task states in memory. No titles or messages.")
    }
    row(menu, tr("退出 TokenWink", "Quit TokenWink"), "quit")
    return menu
  }
  @objc func select(_ i: NSMenuItem) {
    guard let k = i.representedObject as? String else { return }
    switch k {
    case let key where key.hasPrefix("theme."):
      guard let choice = StripTheme(rawValue: String(key.dropFirst(6))) else { return }
      theme = choice
      defaults.set(choice.rawValue, forKey: "stripTheme")
      applyTheme()
      update()
      return
    case "preferTop":
      preferTop.toggle()
      defaults.set(preferTop, forKey: "preferTop")
      // Closing the menu already repositions the strip without a usage refresh.
      return
    case "quotaBorder":
      quotaBorderEnabled.toggle()
      defaults.set(!quotaBorderEnabled, forKey: "hideQuotaBorder")
      updateQuotaBorder(at: Date())
      return
    case "diagnostics":
      let session = FollowDiagnostics(now: ProcessInfo.processInfo.systemUptime)
      diagnostics = session
      sampleDiagnostics()
      DispatchQueue.main.asyncAfter(deadline: .now() + 900) { [weak self, weak session] in
        if let session, self?.diagnostics === session { self?.diagnostics = nil }
      }
      return
    case "copyDiagnostics":
      guard let session = diagnostics else { return }
      let board = NSPasteboard.general
      board.clearContents()
      if board.setString(session.report, forType: .string) { diagnostics = nil }
      return
    case "discardDiagnostics":
      diagnostics = nil
      return
    case "automaticResets":
      resetMenu.setEnabled(i.state != .on)
      return
    case "startup": toggleStartup(enable: i.state != .on); return
    case "updates": checkRelease(); return
    case "quit": NSApp.terminate(nil)
    case "hide":
      let hide = !defaults.bool(forKey: "hidden")
      defaults.set(hide, forKey: "hidden")
      if hide {
        // Wait for menu tracking to end and the strip to disappear.
        DispatchQueue.main.async { [weak self] in self?.showRestoreHint() }
      } else {
        dismissRestoreHint()
      }
    case "reset":
      Placement.resetOffsets(in: defaults)
    case "turn", "last", "total": defaults.set(k, forKey: "mode")
    case "standard": defaults.set(Metric.standard.map(\.rawValue), forKey: "fields")
    case "pro": defaults.set(Metric.pro.map(\.rawValue), forKey: "fields")
    case "compact": defaults.set(Metric.compactSet.map(\.rawValue), forKey: "fields")
    case let key where key.hasPrefix("field."):
      guard let metric = Metric(rawValue: String(key.dropFirst(6))) else { return }
      defaults.set(Metric.toggling(metric, in: fields).map(\.rawValue), forKey: "fields")
    case "auto": defaults.removeObject(forKey: "pin")
    default: defaults.set(k, forKey: "pin")
    }
    if k == "auto" || (UUID(uuidString: k) != nil && current?.id != k) {
      scan?.cancel()
      current = nil
      data = nil
      quota = nil
      waiting = .loading
    }
    update()
    if k == "hide" { scheduleTracking() }
    refresh(force: true)
  }
}
