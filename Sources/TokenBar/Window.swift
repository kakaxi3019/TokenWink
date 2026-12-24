import Cocoa
import Core

func compact(_ n: Int) -> String {
  n < 10000
    ? String(n)
    : n < 1_000_000
      ? String(format: "%.1fK", Double(n) / 1000) : String(format: "%.2fM", Double(n) / 1_000_000)
}
func exact(_ n: Int) -> String {
  NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal)
}
func target() -> NSRect? {
  guard let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == codexID,
    let windows = CGWindowListCopyWindowInfo(
      [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
  else { return nil }
  for w in windows
  where w["kCGWindowOwnerPID"] as? Int == Int(app.processIdentifier)
    && w["kCGWindowLayer"] as? Int == 0
  {
    if let b = w["kCGWindowBounds"] as? [String: Any],
      let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 380, r.height > 260
    {
      return NSRect(
        x: r.minX, y: (NSScreen.screens.first?.frame.maxY ?? 0) - r.maxY, width: r.width,
        height: r.height)
    }
  }
  return nil
}
class Strip: NSView {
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
  var contextMenu: (() -> Void)?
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
      contextMenu?()
    } else {
      click?()
    }
  }
  override func rightMouseDown(with event: NSEvent) { contextMenu?() }
  override func hitTest(_ p: NSPoint) -> NSView? { self }
}
