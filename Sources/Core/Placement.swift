import Foundation

/// Use separate drag offsets so a saved position below a normal window
/// cannot be clamped onto the composer when the window fills the screen.
package struct Placement {
  package let atTop: Bool
  private let anchor: CGPoint
  private let screen: CGRect
  private let size: CGSize

  package init(window: CGRect, screen: CGRect, size: CGSize) {
    self.screen = screen
    self.size = size
    atTop = window.minY - screen.minY < size.height + 4
    anchor = CGPoint(
      x: window.midX,
      y: atTop ? min(window.maxY, screen.maxY) : window.minY)
  }

  package func offset(for frame: CGRect) -> CGPoint {
    CGPoint(x: frame.midX - anchor.x, y: (atTop ? frame.maxY : frame.minY) - anchor.y)
  }

  package func origin(offset: CGPoint?) -> CGPoint {
    let x = anchor.x + (offset?.x ?? 0) - size.width / 2
    let y = anchor.y + (offset?.y ?? (atTop ? -6 : -size.height - 4)) - (atTop ? size.height : 0)
    return CGPoint(
      x: max(screen.minX, min(x, screen.maxX - size.width)),
      y: max(screen.minY, min(y, screen.maxY - size.height)))
  }
}
