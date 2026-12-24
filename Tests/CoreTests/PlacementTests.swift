import XCTest

@testable import Core

final class PlacementTests: XCTestCase {
  let screen = CGRect(x: 0, y: 54, width: 1470, height: 869)
  let bar = CGSize(width: 742, height: 30)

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
