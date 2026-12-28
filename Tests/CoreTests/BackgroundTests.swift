import XCTest
import SQLite3
@testable import Core

extension CoreTests {
  private func marker(_ type: String, _ turn: String) -> Data {
    Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"\(type)\",\"turn_id\":\"\(turn)\"}}\n".utf8)
  }

  func testSideChatLifecycleIndependentOfParent() throws {
    let side = dir.appendingPathComponent("side.jsonl")
    for terminal in ["task_complete", "turn_aborted", "removed"] {
      let activity = Activity()
      try marker("task_started", "side").write(to: side)
      try marker("task_started", "main").write(to: log)
      let both = activity.recheck([log, side], at: Date())
      XCTAssertEqual(both.count, 2)
      try append(marker("task_complete", "main"))
      let onlySide = activity.recheck([log, side], at: Date())
      XCTAssertEqual(Set(onlySide.keys), [side])
      XCTAssertEqual(activity.completions(for: both), [log])
      if terminal == "removed" {
        try FileManager.default.removeItem(at: side)
      } else {
        let handle = try FileHandle(forWritingTo: side)
        try handle.seekToEnd()
        try handle.write(contentsOf: marker(terminal, "side"))
        try handle.close()
      }
      XCTAssertTrue(activity.recheck([log, side], at: Date()).isEmpty)
      XCTAssertEqual(activity.completions(for: onlySide), terminal == "task_complete" ? [side] : [])
    }
  }

  func testSideChatHeaderNeedsExplicitAttachment() throws {
    for flag in ["true", "false", "null"] {
      let line = #"{"type":"session_meta","payload":{"forked_from_id":"p","attached_thread":\#(flag)}}"#
      try Data((line + "\n").utf8).write(to: log)
      XCTAssertEqual(History.chatInfo(log).parent, flag == "true" ? "p" : nil)
    }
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
    XCTAssertTrue(batch.verifying)
    XCTAssertFalse(batch.completed)
    batch.verify(idle: true)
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
    XCTAssertFalse(batch.completed)
    let check = tracker.verifyRecent(catalog: catalog, currentID: id)
    batch.verify(idle: check.reliable && check.running.isEmpty)
    XCTAssertTrue(batch.completed)
  }

  func testDelayedIndexAndLockCannotLightCompletionIndicator() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
    func sql(_ text: String) {
      XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    sql("CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER)")
    let other = UUID().uuidString
    let a = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(id).jsonl")
    let b = folder.appendingPathComponent("rollout-2026-12-26T17-39-51-\(other).jsonl")
    try marker("task_started", "a").write(to: a)
    sql("INSERT INTO threads VALUES ('\(id)','\(a.path)',0,1)")
    let catalog = Catalog(home: dir), tracker = Activity()
    let first = tracker.recheck([a], at: Date())
    try marker("task_started", "b").write(to: b)
    try (marker("task_started", "a") + marker("task_complete", "a")).write(to: a)
    let last = tracker.recheck([a], at: Date())
    let initial = tracker.backgroundResult(last, previous: first, catalog: catalog, currentID: id)
    XCTAssertTrue(initial.running.isEmpty)
    // Lock exactly the first verification, not the matching completion.
    sql("BEGIN EXCLUSIVE")
    let transient = tracker.backgroundResult(last, previous: first, catalog: catalog, currentID: id)
    XCTAssertTrue(catalog.busy)
    sql("ROLLBACK")
    var recovered = BackgroundBatch()
    recovered.update(previous: first, running: transient.running, confirmed: transient.completed)
    XCTAssertTrue(recovered.verifying)
    XCTAssertFalse(recovered.completed)
    let later = tracker.verifyRecent(catalog: catalog, currentID: id, now: Date().addingTimeInterval(2.5))
    recovered.verify(idle: later.reliable && later.running.isEmpty)
    XCTAssertTrue(recovered.completed)
    XCTAssertFalse(recovered.verifying)

    var batch = BackgroundBatch()
    batch.update(previous: first, running: initial.running, confirmed: initial.completed)
    XCTAssertTrue(batch.verifying)
    XCTAssertFalse(batch.completed)
    var locked = batch
    sql("INSERT INTO threads VALUES ('\(other)','\(b.path)',0,2)")
    let check = tracker.verifyRecent(catalog: catalog, currentID: id)
    XCTAssertEqual(check.running.values.first?.turnID, "b")
    batch.update(previous: [:], running: check.running, confirmed: [])
    batch.verify(idle: true) // A delayed callback cannot finish a new batch.
    XCTAssertFalse(batch.completed)
    sql("BEGIN EXCLUSIVE")
    let blocked = tracker.verifyRecent(catalog: catalog, currentID: id)
    sql("ROLLBACK")
    locked.verify(idle: blocked.reliable && blocked.running.isEmpty)
    XCTAssertFalse(locked.completed)
    XCTAssertFalse(locked.verifying)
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
