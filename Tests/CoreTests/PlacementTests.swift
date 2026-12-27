import XCTest

@testable import Core

final class PlacementTests: XCTestCase {
  let screen = CGRect(x: 0, y: 54, width: 1470, height: 869)
  let bar = CGSize(width: 742, height: 30)

  func testTopPreferenceUsesWindowExteriorWhenItFits() {
    let window = screen.insetBy(dx: 120, dy: 100)
    let automatic = Placement(window: window, screen: screen, size: bar)
    let upper = Placement(window: window, screen: screen, size: bar, preferTop: true)
    XCTAssertEqual(automatic.origin(offset: nil).y + bar.height, window.minY - 4)
    let frame = CGRect(origin: upper.origin(offset: nil), size: bar)
    XCTAssertEqual(frame.minY, window.maxY + 4)
    XCTAssertEqual(frame.midX, window.midX)
    XCTAssertFalse(window.intersects(frame))
    let card = DisplayLayout.card(CGSize(width: 382, height: 340), near: frame, in: screen)
    XCTAssertLessThan(card.maxY, frame.minY)
    XCTAssertTrue(screen.contains(card))
    // If only the top has clearance, use it before covering the title bar.
    let low = window.offsetBy(dx: 0, dy: -100)
    let fallback = Placement(window: low, screen: screen, size: bar)
    XCTAssertEqual(fallback.origin(offset: nil).y, low.maxY + 4)
  }

  func testLowWindowUsesAvailableSpaceWithoutMeasuringTitle() {
    let window = CGRect(x: 74, y: 83, width: 1284, height: 780)
    let size = CGSize(width: 560, height: 30)
    let layout = Placement(window: window, screen: screen, size: size)
    var measured = false
    func measure() -> CGFloat { measured = true; return 160 }
    let p = layout.safeOrigin(offset: nil, window: window, protect: false, titleWidth: measure())
    XCTAssertEqual(p, CGPoint(x: 436, y: 867))
    XCTAssertFalse(measured)
  }

  func testInsetMovesOnlyAsFarAsTheTitleRequires() {
    let size = CGSize(width: 580, height: 30)
    for area in [screen, screen.offsetBy(dx: -1470, dy: 120)] {
      let layout = Placement(window: area, screen: area, size: size)
      let centered = layout.safeOrigin(offset: nil, window: area, protect: true, titleWidth: 60)
      XCTAssertEqual(centered.x + size.width / 2, area.midX)
      let moved = layout.safeOrigin(offset: nil, window: area, protect: true, titleWidth: 160)
      XCTAssertEqual(moved.x, area.minX + 480)
      XCTAssertEqual(moved.y, centered.y)
      XCTAssertLessThanOrEqual(moved.x + size.width, area.maxX - 144)
      let drag = CGPoint(x: 14, y: -12)
      XCTAssertEqual(layout.safeOrigin(offset: drag, window: area, protect: true, titleWidth: 160),
        layout.origin(offset: drag))
      let side = CGRect(origin: area.origin, size: CGSize(width: 880, height: area.height))
      let compact = Placement(window: side, screen: area, size: CGSize(width: 230, height: 30))
      let detached = CGPoint(x: 1500, y: -12)
      XCTAssertEqual(compact.safeOrigin(offset: detached, window: side, protect: true, titleWidth: 160), moved)
    }
  }

  func testNarrowInsetLeavesTheTitleAndActionsClear() {
    let window = CGRect(x: 130, y: screen.minY, width: 760, height: screen.height)
    let layout = Placement(window: window, screen: screen, size: bar)
    let p = layout.safeOrigin(offset: nil, window: window, protect: false, titleWidth: 250)
    let frame = CGRect(origin: p, size: bar)
    XCTAssertTrue(window.contains(frame))
    XCTAssertEqual(frame.midX, window.midX)
    XCTAssertLessThanOrEqual(frame.maxY, window.maxY - 48)
  }

  func testTopPreferenceAcrossScreensAndClearanceBoundary() {
    for area in [screen, screen.offsetBy(dx: -1470, dy: -210), screen.offsetBy(dx: 0, dy: 950)] {
      for size in [bar, CGSize(width: 370, height: 48)] {
        let gap = size.height + 4
        for space in [gap, gap - 1, 0, -33, gap + 1] {
          let window = CGRect(x: area.minX + 10, y: area.minY + 100,
            width: area.width - 20, height: area.height - 100 - space)
          let upper = Placement(window: window, screen: area, size: size, preferTop: true)
          let frame = CGRect(origin: upper.origin(offset: nil), size: size)
          XCTAssertTrue(area.contains(frame))
          if space >= gap {
            XCTAssertEqual(frame.minY, window.maxY + 4)
          } else {
            XCTAssertEqual(frame.maxY, min(window.maxY, area.maxY) - 6)
          }
        }
      }
    }
  }

  func testDragOffsetsSurviveSwitchingAndMaximizingUntilReset() {
    let domain = "TokenWink.Tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    prefs.set(32, forKey: "x")
    prefs.set(-38, forKey: "y")
    prefs.set(-16, forKey: "topX")
    prefs.set(-10, forKey: "topY")
    prefs.set(true, forKey: "preferTop")
    let window = screen.insetBy(dx: 120, dy: 100)
    let upper = Placement(window: window, screen: screen, size: bar, preferTop: true)
    let lower = Placement(window: window, screen: screen, size: bar)
    let full = Placement(window: screen, screen: screen, size: bar, preferTop: true)
    XCTAssertNil(upper.savedOffset(in: prefs))
    let dragged = CGRect(origin: upper.origin(offset: nil), size: bar).offsetBy(dx: 27, dy: 12)
    upper.saveOffset(for: dragged, in: prefs)
    XCTAssertEqual(lower.savedOffset(in: prefs), CGPoint(x: 32, y: -38))
    XCTAssertEqual(full.savedOffset(in: prefs), CGPoint(x: -16, y: -10))
    XCTAssertEqual(upper.origin(offset: upper.savedOffset(in: prefs)), dragged.origin)
    Placement.resetOffsets(in: prefs)
    for layout in [upper, lower, full] { XCTAssertNil(layout.savedOffset(in: prefs)) }
    XCTAssertTrue(prefs.bool(forKey: "preferTop"))
  }

  func testMaximizedAndFullScreenAvoidComposer() {
    for window in [screen, CGRect(x: 0, y: 0, width: 1470, height: 956)] {
      let layout = Placement(window: window, screen: screen, size: bar)
      let frame = CGRect(origin: layout.origin(offset: nil), size: bar)
      XCTAssertTrue(layout.atTop)
      XCTAssertEqual(frame.maxY, screen.maxY - 6)
      XCTAssertEqual(frame.midX, window.midX)
      XCTAssertTrue(screen.contains(frame))
      XCTAssertFalse(frame.intersects(CGRect(x: 0, y: window.minY, width: 1470, height: 180)))
    }
  }

  func testSavedNormalOffsetSurvivesResize() {
    let window = CGRect(x: 188, y: 115, width: 1243, height: 762)
    let layout = Placement(window: window, screen: screen, size: bar)
    XCTAssertFalse(layout.atTop)
    let saved = CGPoint(x: 84.5, y: -33)
    let frame = CGRect(origin: layout.origin(offset: saved), size: bar)
    XCTAssertEqual(frame.maxY, window.minY - 3)
    XCTAssertEqual(layout.offset(for: frame), saved)
  }

  func testNarrowWindowOnSecondaryScreen() {
    let other = screen.offsetBy(dx: -1470, dy: -100)
    let size = CGSize(width: 378, height: 48)
    let window = CGRect(x: -1200, y: other.minY + 40, width: 610, height: 600)
    let layout = Placement(window: window, screen: other, size: size)
    XCTAssertTrue(layout.atTop)
    let drag = CGPoint(x: 12, y: -25)
    let frame = CGRect(origin: layout.origin(offset: drag), size: size)
    XCTAssertEqual(layout.offset(for: frame), drag)
    XCTAssertTrue(other.contains(frame))
    XCTAssertFalse(
      Placement(window: window.offsetBy(dx: 0, dy: 12), screen: other, size: size).atTop)
  }
}
