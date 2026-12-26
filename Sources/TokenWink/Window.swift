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
  private var anchor = kCGNullWindowID

  static func multipleWindows() -> Bool {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first?.processIdentifier,
      let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], 0) as NSArray?
    else { return false }
    var found = false
    for case let w as NSDictionary in windows where bounds(w, pid: Int(pid)) != nil {
      if found { return true }
      found = true
    }
    return false
  }

  private static func bounds(_ w: NSDictionary, pid: Int) -> CGRect? {
    guard w["kCGWindowOwnerPID"] as? Int == pid, w["kCGWindowLayer"] as? Int == 0,
      w["kCGWindowIsOnscreen"] as? Bool == true, let b = w["kCGWindowBounds"] as? [String: Any],
      let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 380, r.height > 260
    else { return nil }
    return r
  }

  mutating func target() -> NSRect? {
    guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == codexID
    else { return nil }
    let pid = Int(app.processIdentifier)
    if anchor != kCGNullWindowID, let rect = find(pid, above: anchor) { return rect }
    anchor = kCGNullWindowID
    return find(pid, above: kCGNullWindowID)
  }

  private mutating func find(_ pid: Int, above id: CGWindowID) -> NSRect? {
    let options: CGWindowListOption =
      id == kCGNullWindowID
      ? [.optionOnScreenOnly, .excludeDesktopElements]
      : [.optionOnScreenAboveWindow, .optionIncludingWindow, .excludeDesktopElements]
    guard let windows = CGWindowListCopyWindowInfo(options, id) as NSArray? else { return nil }
    for case let w as NSDictionary in windows {
      guard let r = Self.bounds(w, pid: pid) else { continue }
      anchor = w["kCGWindowNumber"] as? CGWindowID ?? kCGNullWindowID
      return NSRect(
        x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width,
        height: r.height)
    }
    return nil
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
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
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
