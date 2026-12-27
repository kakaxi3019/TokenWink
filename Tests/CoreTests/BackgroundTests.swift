import XCTest
@testable import Core

extension CoreTests {
  private func marker(_ type: String, _ turn: String) -> Data {
    Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"\(type)\",\"turn_id\":\"\(turn)\"}}\n".utf8)
  }

  func testBackgroundCountsRequireMatchingCompletion() throws {
    let a = Activity()
    let other = dir.appendingPathComponent("other")
    try marker("task_started", "a").write(to: log)
    try marker("task_started", "b").write(to: other)
    let first = a.recheck([log, other], at: Date())
    XCTAssertEqual(first.count, 2)
    try append(marker("task_complete", "a"))
    let next = a.recheck([log, other], at: Date())
    XCTAssertEqual(Set(next.keys), [other])
    XCTAssertEqual(a.completions(for: first), [log])
    XCTAssertTrue(a.completions(for: next).isEmpty)
    try (marker("task_started", "b") + marker("task_complete", "b")).write(to: other)
    XCTAssertTrue(a.recheck([other], at: Date()).isEmpty)
    XCTAssertEqual(a.completions(for: next), [other])
  }

  func testMissingAbortedExpiredAndUnrelatedAreNotCompletions() throws {
    for kind in ["abort", "expired", "missing", "unrelated", "no-id", "new-turn"] {
      let a = Activity()
      try marker("task_started", "a").write(to: log)
      let running = a.recheck([log], at: Date())
      XCTAssertEqual(running.count, 1)
      switch kind {
      case "abort": try append(marker("turn_aborted", "a"))
      case "missing": try FileManager.default.removeItem(at: log)
      case "unrelated": try append(marker("task_complete", "b"))
      case "no-id": try append(marker("task_complete", ""))
      case "new-turn": try append(marker("task_complete", "a") + marker("task_started", "b"))
      default: break
      }
      let now = Date().addingTimeInterval(kind == "expired" ? 301 : 0)
      let next = a.recheck([log], at: now)
      XCTAssertTrue(a.completions(for: running).isEmpty, kind)
      if kind == "new-turn" { XCTAssertEqual(next.count, 1) }
    }
  }

  func testPartialCompletionAndForegroundResume() throws {
    let a = Activity()
    try marker("task_started", "a").write(to: log)
    let first = a.snapshot([log], selected: nil, active: false, usage: nil, now: Date())
    let end = marker("task_complete", "a")
    try append(end.dropLast(9))
    XCTAssertEqual(a.recheck([log], at: Date()).count, 1)
    XCTAssertTrue(a.completions(for: first).isEmpty)
    try append(end.suffix(9))
    XCTAssertTrue(a.recheck([log], at: Date()).isEmpty)
    XCTAssertEqual(a.completions(for: first), [log])
    XCTAssertTrue(a.snapshot([log], selected: nil, active: false, usage: nil, now: Date()).isEmpty)
  }

  func testAllDoneRequiresEveryTurnEvenAcrossSeparateEvents() {
    let other = dir.appendingPathComponent("other")
    let chat = RunningChat(summary: "", clock: nil, turnID: "a")
    let both = [log: chat, other: chat], remaining = [other: chat]
    var batch = BackgroundBatch()
    batch.update(previous: both, running: remaining, confirmed: [])
    batch.update(previous: remaining, running: [:], confirmed: [other])
    XCTAssertFalse(batch.completed)
    batch.update(previous: [:], running: both, confirmed: [])
    batch.update(previous: both, running: remaining, confirmed: [log])
    XCTAssertFalse(batch.completed)
    batch.update(previous: remaining, running: [:], confirmed: [other])
    XCTAssertTrue(batch.completed)
    batch.update(previous: [:], running: [:], confirmed: [])
    XCTAssertTrue(batch.completed)
    batch.update(previous: [:], running: both, confirmed: [])
    XCTAssertFalse(batch.completed)
  }
}
