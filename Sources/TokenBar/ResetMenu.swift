import Cocoa
import Core

// One automatic attempt per launch, shared by the strip and status menus.
final class ResetMenu: NSObject {
  private weak var item: NSMenuItem?
  private var owner: Owner?
  private var autoCheckPending = !defaults.bool(forKey: "disableAutomaticResetCheck")
  private var loading = false
  private var last: (value: ResetCredits, until: Date)?
  private var failed = false

  func add(to menu: NSMenu, for record: Record) {
    guard let key = record.resetOwner else { return }
    if owner != key {
      owner = key
      last = nil
      failed = false
    }
    let row = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    row.image = NSImage(systemSymbolName: "arrow.clockwise.circle", accessibilityDescription: nil)
    row.target = self
    row.representedObject = key
    item = row
    if autoCheckPending {
      autoCheckPending = false
      check(row)
    } else {
      render()
    }
  }

  private func render() {
    guard let item else { return }
    if let last, last.until <= Date() { self.last = nil }
    if loading {
      item.title = tr("正在查询重置次数…", "Checking saved resets…")
      item.action = nil
      item.isEnabled = false
      item.toolTip = tr("通过 Codex 联网查询，不消耗重置次数。", "Online check via Codex. No reset will be used.")
    } else if let value = last?.value {
      guard let title = value.menuTitle else {
        item.action = nil
        item.isEnabled = false
        item.isHidden = true
        return
      }
      item.title = title + " ↗"
      item.action = #selector(openUsage)
      item.toolTip = tr(
        "灵感来了，多一份余量。时间为本地时间，点击只打开用量网页，是否重置由你决定。",
        "Local time. Open Usage to verify your account and decide whether to reset.")
    } else {
      item.title =
        !failed
        ? tr("查询可用重置次数（联网）", "Check saved resets (online)")
        : tr("重置次数暂不可用 · 联网重试", "Resets unavailable · Retry online")
      item.action = #selector(check(_:))
      item.toolTip = tr(
        "通过 Codex 只读查询。再次打开菜单查看结果，不会使用重置次数。",
        "Read-only check via Codex. Reopen this menu for results. No reset will be used.")
    }
    item.isEnabled = !loading
  }

  @objc private func check(_ sender: NSMenuItem) {
    guard !loading, let key = sender.representedObject as? Owner, key == owner else { return }
    loading = true
    render()
    let bundle = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first?
      .bundleURL
    DispatchQueue.global(qos: .utility).async {
      let result = bundle.flatMap { ResetReader.read(bundle: $0, owner: key) }
      RunLoop.main.perform(inModes: [.eventTracking, .default]) { [self] in
        loading = false
        if owner == key {
          failed = result == nil
          last = result.map { value in
            // Keep a confirmed zero quiet until relaunch or a change of owner.
            let until = value.count == 0 ? Date.distantFuture : Date().addingTimeInterval(300)
            return (value, min(until, value.earliest ?? until))
          }
        }
        render()
      }
    }
  }

  @objc private func openUsage() {
    last = nil
    if !NSWorkspace.shared.open(CodexTools.usage) {
      NSWorkspace.shared.open(CodexTools.settings)
    }
  }
}
