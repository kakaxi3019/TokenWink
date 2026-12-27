import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func quietMarker(_ type: String, _ id: String = "one") -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"\(type)","turn_id":"\(id)","started_at":1750000000}}

      """.utf8)
  }

  private func setWrite(_ url: URL, _ date: Date) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
  }

  func testQuietRequiresObservedIdentifiedTurnAndExpiresWithoutTailReads() throws {
    let now = Date(timeIntervalSince1970: 1_750_000_030)
    let legacy = dir.appendingPathComponent("legacy")
    try (quietMarker("task_started") + event()).write(to: log)
    try startEvent.write(to: legacy)
    for url in [log, legacy] { try setWrite(url, now) }
    let activity = Activity()
    func snapshot(_ seconds: Double) -> [URL: RunningChat] {
      activity.snapshot([log, legacy], selected: nil, active: false, usage: nil,
        now: now.addingTimeInterval(seconds))
    }
    let first = snapshot(299.5)
    XCTAssertEqual(first.count, 2)
    let reader = activity.reader(for: log)
    let bytes = reader.bytesRead
    XCTAssertTrue(snapshot(300).isEmpty, "A cached summary must expire on time")
    XCTAssertEqual(activity.quiet, [log])
    XCTAssertEqual(activity.quietDeadline, now.addingTimeInterval(1800))
    XCTAssertNil(reader.clock(at: now.addingTimeInterval(300)))
    XCTAssertTrue(activity.completions(for: first).isEmpty)
    XCTAssertTrue(snapshot(1799).isEmpty)
    XCTAssertEqual(activity.quiet, [log])
    XCTAssertTrue(snapshot(1800).isEmpty)
    XCTAssertTrue(activity.quiet.isEmpty)
    XCTAssertNil(activity.quietDeadline)
    XCTAssertEqual(reader.bytesRead, bytes)

    let cold = Activity()
    XCTAssertTrue(cold.recheck([log], at: now.addingTimeInterval(301)).isEmpty)
    XCTAssertTrue(cold.quiet.isEmpty)
    XCTAssertEqual(cold.reader(for: log).bytesRead, 0)
  }

  func testQuietSelectedTurnResumesOnlyWithProgress() throws {
    let now = Date(timeIntervalSince1970: 1_750_000_030)
    let activity = Activity()
    let reader = activity.reader(for: log)
    func selected(_ seconds: Double) -> [URL: RunningChat] {
      let date = now.addingTimeInterval(seconds)
      let usage = reader.read(log)
      return activity.snapshot([log], selected: log, active: reader.active(at: date),
        usage: usage, now: date)
    }
    try (quietMarker("task_started") + event()).write(to: log)
    try setWrite(log, now)
    XCTAssertEqual(selected(0).count, 1)
    XCTAssertTrue(selected(300).isEmpty)
    XCTAssertEqual(activity.quiet, [log])

    let partial = quietMarker("item_completed")
    for data in [Data(), quietMarker("thread_settings_applied"), quietMarker("item_completed", "other"),
      quietMarker("task_complete", "other"), event(), partial.dropLast(8)] {
      if !data.isEmpty { try append(data) }
      try setWrite(log, now.addingTimeInterval(390))
      XCTAssertTrue(selected(390).isEmpty)
      XCTAssertEqual(activity.quietDeadline, now.addingTimeInterval(1800))
      XCTAssertNil(reader.clock(at: now.addingTimeInterval(390)))
    }
    try append(partial.suffix(8))
    try setWrite(log, now.addingTimeInterval(400))
    let resumed = selected(400)
    XCTAssertEqual(resumed[log]?.clock?.seconds(at: now.addingTimeInterval(400)), 430)
    XCTAssertTrue(activity.quiet.isEmpty)
    XCTAssertTrue(selected(700).isEmpty)
    try append(event(25))
    try setWrite(log, now.addingTimeInterval(701))
    XCTAssertEqual(selected(701)[log]?.turnID, "one")
    XCTAssertTrue(activity.quiet.isEmpty)
  }

  func testQuietDoesNotMigrateAcrossFilesOrTurns() throws {
    let now = Date()
    let past = now.addingTimeInterval(-360)
    for change in ["removed", "link", "old-replacement", "replacement", "aborted", "completed", "next"] {
      let activity = Activity()
      try quietMarker("task_started").write(to: log, options: .atomic)
      try setWrite(log, past)
      let previous = activity.recheck([log], at: past)
      XCTAssertEqual(previous.count, 1)
      XCTAssertTrue(activity.recheck([log], at: now).isEmpty)
      XCTAssertEqual(activity.quiet, [log])
      switch change {
      case "removed": try FileManager.default.removeItem(at: log)
      case "link":
        let target = dir.appendingPathComponent("target")
        try quietMarker("task_started").write(to: target)
        try FileManager.default.removeItem(at: log)
        try FileManager.default.createSymbolicLink(at: log, withDestinationURL: target)
      case "old-replacement", "replacement":
        try quietMarker("task_started").write(to: log, options: .atomic)
        if change == "old-replacement" { try setWrite(log, past) }
      case "aborted": try append(quietMarker("turn_aborted"))
      case "completed": try append(quietMarker("task_complete"))
      default: try append(quietMarker("task_started", "two"))
      }
      let running = activity.recheck([log], at: now)
      XCTAssertTrue(activity.quiet.isEmpty, change)
      XCTAssertNil(activity.quietDeadline)
      XCTAssertEqual(running[log]?.turnID, change == "next" ? "two" : nil, change)
      XCTAssertEqual(activity.completions(for: previous), change == "completed" ? [log] : [], change)
    }
  }

  func testQuietDoesNotReplayAnOldItemWhenOnlyItsNewlineArrives() throws {
    let now = Date(), past = now.addingTimeInterval(-350)
    let activity = Activity()
    try (quietMarker("task_started") + quietMarker("item_completed").dropLast()).write(to: log)
    try setWrite(log, past)
    XCTAssertEqual(activity.recheck([log], at: past).count, 1)
    XCTAssertTrue(activity.recheck([log], at: now).isEmpty)
    try append(Data([10]))
    XCTAssertTrue(activity.recheck([log], at: now).isEmpty)
    XCTAssertEqual(activity.quiet, [log])
    try append(quietMarker("item_completed"))
    XCTAssertEqual(activity.recheck([log], at: now).count, 1)
  }

  func testQuietBlocksVerificationAndDoesNotExtendOnTouchRacingExpiry() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(id).jsonl")
    let now = Date(), past = now.addingTimeInterval(-350)
    let catalog = Catalog(home: dir), activity = Activity()
    try quietMarker("task_started").write(to: file)
    try setWrite(file, past)
    let indexed = try XCTUnwrap(catalog.lookup(id, now: past))
    XCTAssertEqual(activity.recheck([indexed.url], at: past).count, 1)
    try setWrite(file, now)
    let check = activity.verifyRecent(catalog: catalog, currentID: id, now: now)
    XCTAssertTrue(check.running.isEmpty)
    XCTAssertFalse(check.reliable)
    XCTAssertEqual(activity.quiet, [indexed.url])
    try (quietMarker("task_started") + quietMarker("task_complete")).write(to: file)
    let end = activity.verifyRecent(catalog: catalog, currentID: id, now: now)
    XCTAssertTrue(end.running.isEmpty)
    XCTAssertTrue(end.reliable)
    XCTAssertTrue(activity.quiet.isEmpty)
  }
}
