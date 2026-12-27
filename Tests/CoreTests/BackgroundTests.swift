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

  func testLastCompletionRediscoversChatsBeforeShowingGreenDot() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let a = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(id).jsonl")
    let b = folder.appendingPathComponent("rollout-2026-12-26T17-39-51-\(UUID()).jsonl")
    let catalog = Catalog(home: dir)
    let tracker = Activity()
    var batch = BackgroundBatch()
    try marker("task_started", "a").write(to: a)
    _ = catalog.lookup(id)
    XCTAssertEqual(catalog.recent.count, 1)
    let first = tracker.recheck([a], at: Date())
    try marker("task_started", "b").write(to: b)
    let unchanged = tracker.backgroundResult(first, previous: first, catalog: catalog, currentID: id)
    XCTAssertEqual(unchanged.running.count, 1)
    XCTAssertEqual(catalog.recent.count, 1, "No rediscovery on ordinary writes")
    try (marker("task_started", "a") + marker("task_complete", "a")).write(to: a)
    let seen = tracker.recheck([a], at: Date())
    XCTAssertTrue(seen.isEmpty)
    let next = tracker.backgroundResult(seen, previous: first, catalog: catalog, currentID: id)
    XCTAssertEqual(next.running.keys.map(\.lastPathComponent), [b.lastPathComponent])
    batch.update(previous: first, running: next.running, confirmed: next.completed)
    XCTAssertFalse(batch.completed)
    try (marker("task_started", "b") + marker("task_complete", "b")).write(to: b)
    let last = tracker.recheck(Array(next.running.keys), at: Date())
    let final = tracker.backgroundResult(last, previous: next.running, catalog: catalog, currentID: id)
    batch.update(previous: next.running, running: final.running, confirmed: final.completed)
    XCTAssertTrue(batch.completed)
  }

  func testNoGreenDotWhenRecentChatsCannotBeVerified() throws {
    let tracker = Activity()
    try marker("task_started", "a").write(to: log)
    let first = tracker.recheck([log], at: Date())
    try append(marker("task_complete", "a"))
    let last = tracker.recheck([log], at: Date())
    XCTAssertEqual(tracker.completions(for: first), [log])
    let checked = tracker.backgroundResult(last, previous: first, catalog: Catalog(home: dir), currentID: nil)
    XCTAssertTrue(checked.completed.isEmpty)
  }
}
