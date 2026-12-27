import Cocoa
import Core

final class ResetMenu: NSObject {
  private weak var item: NSMenuItem?
  private(set) var enabled = !defaults.bool(forKey: "disableAutomaticResetCheck")
  private lazy var checks = ResetChecks(enabled: enabled)

  private var request: Progress?

  func setEnabled(_ value: Bool) {
    guard enabled != value else { return }
    enabled = value
    defaults.set(!value, forKey: "disableAutomaticResetCheck")
    request?.cancel()
    request = nil
    item?.isHidden = true
    item = nil
    checks = ResetChecks(enabled: value)
  }

  func onStartup(_ key: Owner?) {
    if let key, checks.begin(key, menu: false) { query(key) }
  }

  func add(to menu: NSMenu, at index: Int, for record: Record) {
    guard enabled, let key = record.resetOwner else { return }
    let row = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    row.image = NSImage(systemSymbolName: "arrow.clockwise.circle", accessibilityDescription: nil)
    row.target = self
    item = row
    let start = checks.begin(key, menu: true)
    render(loading: checks.loading)
    menu.insertItem(row, at: index)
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
      item.title =
        loading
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
    let token = Progress(totalUnitCount: 1)
    request = token
    DispatchQueue.global(qos: .utility).async {
      guard !token.isCancelled else { return }
      let result = bundle.flatMap {
        ResetReader.read(bundle: $0, owner: key, cancelled: { token.isCancelled })
      }
      RunLoop.main.perform(inModes: [.eventTracking, .default]) { [self] in
        guard request === token, enabled else { return }
        request = nil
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
