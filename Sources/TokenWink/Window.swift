import Cocoa
import Core

// Reuse the formatter across the strip and detail card.
private let decimal: NumberFormatter = {
  let formatter = NumberFormatter()
  formatter.locale = .autoupdatingCurrent
  formatter.numberStyle = .decimal
  return formatter
}()
func exact(_ n: Int) -> String {
  decimal.string(from: NSNumber(value: n)) ?? String(n)
}
// Keep the previous window as a search boundary, never as cached geometry.
// Include everything above it so another Codex window can take focus immediately.
struct WindowProbe {
  var stripID: CGWindowID = 0
  private(set) var snapshot = DesktopSnapshot()

  mutating func desktop(_ pid: Int, other: pid_t?, top: CGFloat) -> CGRect? {
    guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0)
      as NSArray? else { snapshot = DesktopSnapshot(); return nil }
    return snapshot.read(list, pid: pid, other: other, top: top, stripID: stripID)
  }

  static func multipleWindows() -> Bool {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first?.processIdentifier,
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as NSArray?
    else { return false }
    var found = false
    for case let w as NSDictionary in windows where DesktopSnapshot.bounds(w, pid: Int(pid)) != nil {
      if found { return true }
      found = true
    }
    return false
  }

  mutating func target(_ pid: Int) -> NSRect? {
    let id = snapshot.boundary
    let top = NSScreen.screens.first?.frame.maxY ?? 0
    if id != kCGNullWindowID, let windows = CGWindowListCopyWindowInfo(
      [.optionOnScreenAboveWindow, .optionIncludingWindow, .excludeDesktopElements], id) as NSArray?,
      let r = snapshot.read(windows, pid: pid, other: nil, top: top, stripID: stripID) { return r }
    return desktop(pid, other: nil, top: top)
  }
}
class Strip: NSView {
  var appearanceChanged: (() -> Void)?
  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    appearanceChanged?()
  }
  var hover: ((Bool) -> Void)?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
    addTrackingArea(
      NSTrackingArea(
        rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self,
        userInfo: nil))
  }
  override func mouseEntered(with event: NSEvent) { hover?(true) }
  override func mouseExited(with event: NSEvent) { hover?(false) }
  var click: (() -> Void)?
  var contextMenu: ((NSEvent) -> Void)?
  var dropped: (() -> Void)?
  var origin = NSPoint.zero, start = NSPoint.zero
  var dragged = false
  private(set) var pressed = false
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    pressed = true
    hover?(false)
    origin = window.frame.origin
    start = NSEvent.mouseLocation
    dragged = false
  }
  override func mouseDragged(with event: NSEvent) {
    let p = NSEvent.mouseLocation
    let dx = p.x - start.x
    let dy = p.y - start.y
    if abs(dx) + abs(dy) > 3 {
      dragged = true
      window?.setFrameOrigin(NSPoint(x: origin.x + dx, y: origin.y + dy))
    }
  }
  override func mouseUp(with event: NSEvent) {
    pressed = false
    defer { dragged = false }
    if dragged {
      dropped?()
    } else if event.modifierFlags.contains(.control) {
      contextMenu?(event)
    } else {
      click?()
    }
  }
  override func rightMouseDown(with event: NSEvent) { contextMenu?(event) }
  override func hitTest(_ p: NSPoint) -> NSView? { self }
}
