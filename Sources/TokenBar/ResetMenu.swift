import Cocoa
import Core

// Opening a menu only renders state. Only the explicit online action can launch Codex.
final class ResetMenu: NSObject {
  private weak var item: NSMenuItem?
  private var owner: Owner?
  private var loading = false
  private var last: (value: ResetCredits?, until: Date)?

  func add(to menu: NSMenu, for record: Record) {
    guard let key = record.resetOwner else { return }
    if owner != key {
      owner = key
      last = nil
    }
    let row = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    row.image = NSImage(systemSymbolName: "arrow.clockwise.circle", accessibilityDescription: nil)
    row.target = self
    row.representedObject = key
    item = row
    render()
  }

  private func render() {
    guard let item else { return }
    if let last, last.until <= Date() { self.last = nil }
    if loading {
      item.title = tr("正在查询重置次数…", "Checking saved resets…")
      item.action = nil
      item.isEnabled = false
      item.toolTip = nil
    } else if let value = last?.value {
      item.title = value.title + " ↗"
      item.action = #selector(openUsage)
      item.toolTip = tr(
        "本地时间。打开用量网页，核对账号后自行决定是否重置。",
        "Local time. Open Usage to verify your account and decide whether to reset.")
    } else {
      item.title =
        last == nil
        ? tr("查询可用重置次数（联网）", "Check saved resets (online)")
        : tr("查询未成功 · 联网重试", "Check failed · Retry online")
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
          let until = Date().addingTimeInterval(result == nil ? 30 : 300)
          last = (result, min(until, result?.earliest ?? until))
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
