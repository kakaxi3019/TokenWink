import XCTest
@testable import Core

extension CoreTests {
  func testDiagnosticsOnlyKeepBoundedAnonymousChanges() {
    let session = FollowDiagnostics(now: 10)
    func capture(_ time: Double, _ id: String, _ running: Int) {
      session.sample(now: time, window: 987654, count: 2, chat: id, pinned: false,
        visible: true, top: true, running: running, attached: 1, quiet: 0, waiting: .working)
    }
    capture(10, "private-id", 3)
    capture(11, "private-id", 3)
    XCTAssertEqual(session.report, "+0ms w=1/2 chat=1 auto top working running=3 attached=1 quiet=0")
    capture(12, "another", 3)
    XCTAssertTrue(session.report.contains("chat=2"))
    for i in 1...150 { capture(Double(i + 12), "private-id", i % 2 + 1) }
    XCTAssertEqual(session.report.split(separator: "\n").count, 120)
    XCTAssertFalse(session.report.contains("private-id"))
    XCTAssertFalse(session.report.contains("987654"))
    let last = session.report
    capture(310, "later", 9)
    XCTAssertEqual(session.report, last)
    XCTAssertFalse(session.recording(at: 310))
  }
}
