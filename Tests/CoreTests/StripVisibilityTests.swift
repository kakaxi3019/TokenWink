import XCTest
import Core

final class StripVisibilityTests: XCTestCase {
  func testDialogContinuity() {
    var state = StripVisibility()
    state.focus(codex: nil, own: true)
    XCTAssertNil(state.pid)
    state.focus(codex: 42, own: false)
    state.focus(codex: nil, own: true)
    XCTAssertEqual(state.pid, 42)
    XCTAssertFalse(state.background(hidden: false, hasWindow: true))
    XCTAssertTrue(state.background(hidden: false, hasWindow: false))
    XCTAssertFalse(state.background(hidden: true, hasWindow: false))
    state.focus(codex: nil, own: false)
    state.focus(codex: nil, own: true)
    XCTAssertNil(state.pid)
    XCTAssertTrue(state.background(hidden: true, hasWindow: false))
  }
}
