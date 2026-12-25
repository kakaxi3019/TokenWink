import Cocoa
import Core

final class ResetMenu: NSObject {
  private weak var item: NSMenuItem?
  private let enabled = !defaults.bool(forKey: "disableAutomaticResetCheck")
  private lazy var checks = ResetChecks(enabled: enabled)

  func onStartup(_ key: Owner?) {
    if let key, checks.begin(key, menu: false) { query(key) }
  }

  func add(to menu: NSMenu, for record: Record) {
    guard enabled, let key = record.resetOwner else { return }
    let row = menu.addItem(withTitle: "", action: nil, keyEquivalent: "")
    row.image = NSImage(systemSymbolName: "arrow.clockwise.circle", accessibilityDescription: nil)
    row.target = self
    item = row
    let start = checks.begin(key, menu: true)
    render(loading: true)
    if start { query(key) }
  }

  private func render(loading: Bool) {
    guard let item else { return }
    let value = checks.snapshot(at: Date())
    item.isHidden = value?.count == 0
    if let title = value?.menuTitle {
      item.title = title + " ↗"
      item.action = #selector(openUsage)
      item.isEnabled = true
      item.toolTip = tr(
        "前往 ChatGPT 官网查看，不会自动重置。",
        "View usage on ChatGPT.com. No reset will be used.")
    } else {
      item.title = loading
        ? tr("正在查询重置次数…", "Checking saved resets…")
        : tr("重置次数暂不可用", "Saved resets unavailable")
      item.action = nil
      item.isEnabled = false
      item.toolTip = nil
    }
  }

  private func query(_ key: Owner) {
    let bundle = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first?
      .bundleURL
    DispatchQueue.global(qos: .utility).async {
      let result = bundle.flatMap { ResetReader.read(bundle: $0, owner: key) }
      RunLoop.main.perform(inModes: [.eventTracking, .default]) { [self] in
        if let next = checks.finish(result, now: Date()) {
          query(next)
        } else {
          render(loading: false)
        }
      }
    }
  }

  @objc private func openUsage() {
    checks.invalidate()
    if !NSWorkspace.shared.open(CodexTools.usage) {
      NSWorkspace.shared.open(CodexTools.settings)
    }
  }
}
