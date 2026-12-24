import Cocoa
import Core

extension Monitor {
  @objc func openMenu() {
    refresh(force: true)
    hover(false)
    showing = true
    defer {
      showing = false
      position()
    }
    makeMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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
    if data == nil {
      let help = group(tr("用量帮助", "Usage help"))
      row(help, waiting.message)
      row(help, tr("打开本地会话并完成一次调用", "Finish one call in a local chat"))
      row(help, tr("恢复自动跟随并重试", "Follow active chat and retry"), "auto")
    }
    let advice = Guidance(context: data?.context, quota: quota, source: source, now: Date())
    if let title = advice.title {
      _ = group(title, tools(advice: advice))
      menu.addItem(.separator())
    }
    let scope = group(tr("统计范围 · ", "Scope · ") + modeName)
    row(scope, tr("会话累计", "Session"), "total", mode == "total")
    row(scope, tr("本轮提问", "Latest turn"), "turn", mode == "turn")
    row(scope, tr("最近一次调用", "Last call"), "last", mode == "last")
    _ = group(tr("显示字段", "Fields"), fieldMenu())
    let sessions = group(
      pin == nil ? tr("会话 · 自动跟随", "Chat · Following") : tr("会话 · 已锁定", "Chat · Pinned"))
    row(sessions, tr("自动跟随", "Follow active chat"), "auto", pin == nil)
    if !recent.isEmpty { sessions.addItem(.separator()) }
    for r in recent.prefix(6) {
      row(sessions, titles[r.id] ?? String(r.id.suffix(10)), r.id, pin == r.id)
    }
    if let d = data {
      let info = group(tr("用量明细", "Usage details"))
      info.autoenablesItems = false
      let content = NSMenuItem()
      content.view = UsageMenu(
        title: current.flatMap { titles[$0.id] } ?? tr("当前会话", "Current chat"), usage: d,
        quota: quota)
      info.addItem(content)
    }
    _ = group(tr("Codex 工具箱", "Codex tools"), tools())
    menu.addItem(.separator())
    row(
      menu, defaults.bool(forKey: "hidden") ? tr("显示浮条", "Show bar") : tr("隐藏浮条", "Hide bar"),
      "hide")
    row(menu, tr("重置位置", "Reset position"), "reset")
    menu.addItem(.separator())
    row(menu, tr("退出 TokenBar", "Quit TokenBar"), "quit")
    return menu
  }
  @objc func select(_ i: NSMenuItem) {
    guard let k = i.representedObject as? String else { return }
    switch k {
    case "quit": NSApp.terminate(nil)
    case "hide": defaults.set(!defaults.bool(forKey: "hidden"), forKey: "hidden")
    case "reset":
      defaults.removeObject(forKey: "x")
      defaults.removeObject(forKey: "y")
      defaults.removeObject(forKey: "topX")
      defaults.removeObject(forKey: "topY")
    case "turn", "last", "total": defaults.set(k, forKey: "mode")
    case "standard": defaults.removeObject(forKey: "fields")
    case "pro": defaults.set(Metric.pro.map(\.rawValue), forKey: "fields")
    case "compact": defaults.set(Metric.compactSet.map(\.rawValue), forKey: "fields")
    case let key where key.hasPrefix("field."):
      guard let metric = Metric(rawValue: String(key.dropFirst(6))) else { return }
      defaults.set(Metric.toggling(metric, in: fields).map(\.rawValue), forKey: "fields")
    case "auto": defaults.removeObject(forKey: "pin")
    default: defaults.set(k, forKey: "pin")
    }
    if k == "auto" || UUID(uuidString: k) != nil {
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
