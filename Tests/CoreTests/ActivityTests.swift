import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testActivityLifecycle() throws {
    let reader = UsageReader(chunk: 23)
    try startEvent.write(to: log)
    XCTAssertNil(reader.read(log))
    XCTAssertTrue(reader.active(at: Date()))
    try append(event())
    let usage = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(usage.turnCalls, 1)
    XCTAssertTrue(reader.active(at: Date()))
    XCTAssertFalse(reader.active(at: Date().addingTimeInterval(310)))
    XCTAssertTrue(Activity.summary(log, now: Date())?.contains("3") == true)
    for kind in ["task_complete", "turn_aborted"] {
      try append(Data("{\"type\":\"event_msg\",\"payload\":{\"type\":\"\(kind)\"}}\n".utf8))
      XCTAssertEqual(reader.read(log)?.total, usage.total)
      XCTAssertFalse(reader.active(at: Date()))
      XCTAssertNil(Activity.summary(log, now: Date()))
      try append(startEvent)
      XCTAssertEqual(reader.read(log)?.turnCalls, 0)
      XCTAssertTrue(reader.active(at: Date()))
    }
    try FileManager.default.removeItem(at: log)
    XCTAssertNil(reader.read(log))
    XCTAssertFalse(reader.active(at: Date()))
  }

  func testLongRunningMenuSnapshot() throws {
    let activity = Activity()
    let filler = Data(repeating: 32, count: 2_300_000) + Data([10])
    try (startEvent + filler + event()).write(to: log)
    let status = activity.summaries([log], now: Date())
    XCTAssertNotNil(status.first ?? nil)
    XCTAssertEqual(status, activity.summaries([log], now: Date()))
    try append(Data("{\"payload\":{\"type\":\"task_complete\"}}\n".utf8))
    XCTAssertEqual(activity.summaries([log], now: Date()), [nil])
  }

  func testConcurrentChatsIndependentOfSelection() throws {
    let other = dir.appendingPathComponent("other")
    try (startEvent + event()).write(to: log)
    try (startEvent + event()).write(to: other)
    let activity = Activity()
    let now = Date()
    func check(_ selected: URL?, _ active: Bool, _ seconds: Double = 0) -> [URL: String] {
      activity.snapshot(
        [log, other], selected: selected, active: active, usage: nil,
        now: now.addingTimeInterval(seconds))
    }
    XCTAssertEqual(check(log, true).count, 2)
    XCTAssertEqual(check(log, false).count, 1)
    XCTAssertEqual(check(other, true).count, 2)
    XCTAssertEqual(check(nil, false).count, 2)
    try append(Data("{\"payload\":{\"type\":\"task_complete\"}}\n".utf8))
    XCTAssertEqual(Set(check(nil, false, 3).keys), [other])
    XCTAssertTrue(check(nil, false, 310).isEmpty)
  }

  func testNoCredentialsOrConfiguration() throws {
    let home = dir.appendingPathComponent("empty")
    let catalog = Catalog(home: home)
    XCTAssertNil(catalog.lookup(id))
    XCTAssertNil(Activity.summary(log, now: Date()))
    let root = home.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("rollout-2026-12-24T10-20-30-\(id).jsonl")
    try (startEvent + event()).write(to: url)
    let record = try XCTUnwrap(catalog.lookup(id, now: Date().addingTimeInterval(12)))
    XCTAssertEqual(record.source, .unknown)
    XCTAssertEqual(UsageReader().read(record.url)?.total.sum, 14)
    XCTAssertNil(QuotaFeed().latest([record], current: record.url, sample: nil))
  }
}
