import Foundation

/// Each position keeps its own drag offset. In particular, dragging above a
/// normal window must not move the strip inside a maximized window.
package struct Placement {
  private enum Edge: CaseIterable {
    case below, above, inset

    var keys: (x: String, y: String) {
      switch self {
      case .below: return ("x", "y")
      case .above: return ("aboveX", "aboveY")
      case .inset: return ("topX", "topY")
      }
    }
  }

  private let edge: Edge
  package var atTop: Bool { edge != .below }
  private let anchor: CGPoint
  private let screen: CGRect
  private let size: CGSize

  package init(window: CGRect, screen: CGRect, size: CGSize, preferTop: Bool = false) {
    self.screen = screen
    self.size = size
    let clearance = size.height + 4
    if !preferTop && window.minY - screen.minY >= clearance {
      edge = .below
    } else if screen.maxY - window.maxY >= clearance {
      edge = .above
    } else {
      edge = .inset
    }
    anchor = CGPoint(
      x: window.midX,
      y: edge == .below ? window.minY : min(window.maxY, screen.maxY))
  }

  package func savedOffset(in prefs: UserDefaults) -> CGPoint? {
    let keys = edge.keys
    guard prefs.object(forKey: keys.y) != nil else { return nil }
    return CGPoint(x: prefs.double(forKey: keys.x), y: prefs.double(forKey: keys.y))
  }

  package func saveOffset(for frame: CGRect, in prefs: UserDefaults) {
    let point = offset(for: frame)
    prefs.set(point.x, forKey: edge.keys.x)
    prefs.set(point.y, forKey: edge.keys.y)
  }

  package static func resetOffsets(in prefs: UserDefaults) {
    for edge in Edge.allCases {
      prefs.removeObject(forKey: edge.keys.x)
      prefs.removeObject(forKey: edge.keys.y)
    }
  }

  package func offset(for frame: CGRect) -> CGPoint {
    CGPoint(x: frame.midX - anchor.x, y: (edge == .inset ? frame.maxY : frame.minY) - anchor.y)
  }

  package func safeOrigin(offset: CGPoint?, window: CGRect, protect: Bool,
    titleWidth: @autoclosure () -> CGFloat = 192) -> CGPoint
  {
    if let offset {
      let p = origin(offset: offset)
      // Respect a manual drag unless it detached the strip after a screen change.
      if !protect { return p }
      let visible = window.intersection(screen)
      if visible.minX < p.x + size.width && visible.maxX > p.x { return p }
    }
    let center = origin(offset: nil)
    let toolbarBottom = window.maxY - 48
    guard edge == .inset, center.y + size.height > toolbarBottom else { return center }
    // Codex doesn't expose control bounds. Allow for the sidebar, title padding
    // and disclosure arrow on the left, and the action buttons on the right.
    let left = max(screen.minX, window.minX + 320 + titleWidth())
    let right = min(screen.maxX, window.maxX - 144) - size.width
    if left <= right {
      return CGPoint(x: max(left, min(center.x, right)), y: center.y)
    }
    // A narrow window has no free span in its title bar.
    return CGPoint(x: center.x, y: max(screen.minY, toolbarBottom - size.height))
  }

  package func origin(offset: CGPoint?) -> CGPoint {
    let x = anchor.x + (offset?.x ?? 0) - size.width / 2
    let y: CGFloat
    switch edge {
    case .below: y = anchor.y + (offset?.y ?? (-size.height - 4))
    case .above: y = anchor.y + (offset?.y ?? 4)
    case .inset: y = anchor.y + (offset?.y ?? -6) - size.height
    }
    return CGPoint(
      x: max(screen.minX, min(x, screen.maxX - size.width)),
      y: max(screen.minY, min(y, screen.maxY - size.height)))
  }
}
