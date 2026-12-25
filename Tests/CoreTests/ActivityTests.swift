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
    XCTAssertEqual(
      Activity.summary(log, now: Date())?.summary,
      tr("本轮 1 次调用 · 3 Token", "Turn · 1 call · 3 tokens"))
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
    func check(_ selected: URL?, _ active: Bool, _ seconds: Double = 0) -> [URL: RunningChat] {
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

  func testRunningChatsOutsideFirstSixAreCountedWithoutRereadingIdleFiles() throws {
    let urls = (0..<13).map { dir.appendingPathComponent("activity-\($0)") }
    let now = Date()
    for (i, url) in urls.enumerated() {
      try (startEvent + event()).write(to: url)
      if (1...9).contains(i) {
        try FileManager.default.setAttributes(
          [.modificationDate: now.addingTimeInterval(-600)], ofItemAtPath: url.path)
      }
    }
    let activity = Activity()
    for offset in [0.0, 3.0] {
      let running = activity.snapshot(
        urls, selected: urls[0], active: true, usage: nil, now: now.addingTimeInterval(offset))
      XCTAssertEqual(Set(running.keys), Set([urls[0]] + urls.suffix(3)))
      XCTAssertEqual(activity.reader(for: urls[1]).bytesRead, 0)
      XCTAssertEqual(activity.reader(for: urls[12]).bytesRead, startEvent.count + event().count)
    }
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

extension CoreTests {
  func testSwitchReusesCursorsAndOnlyReadsAppends() throws {
    let other = dir.appendingPathComponent("other")
    let now = Date()
    let activity = Activity()
    try (startEvent + event()).write(to: log)
    try (startEvent + event(25)).write(to: other)
    let current = activity.reader(for: log)
    let first = current.read(log)
    _ = activity.snapshot([log, other], selected: log, active: true, usage: first, now: now)
    let background = activity.reader(for: other)
    let bytes = background.bytesRead
    XCTAssertGreaterThan(bytes, 0)
    let next = background.read(other)
    XCTAssertEqual(next?.total.input, 25)
    XCTAssertEqual(background.bytesRead, bytes)
    let initial = current.bytesRead
    let delta = event(29)
    try append(delta)
    _ = activity.snapshot([other, log], selected: other, active: true, usage: next, now: now)
    XCTAssertTrue(activity.reader(for: log) === current)
    XCTAssertEqual(current.read(log)?.total.input, 29)
    XCTAssertEqual(current.bytesRead - initial, delta.count)
    try event(19).write(to: log, options: .atomic)
    XCTAssertEqual(current.read(log)?.total.input, 19)
    XCTAssertNil(current.read(log)?.turn)
    try Data().write(to: log)
    XCTAssertNil(current.read(log))
    _ = activity.snapshot([other], selected: other, active: true, usage: next, now: now)
    XCTAssertFalse(activity.reader(for: log) === current)
  }

  func testInactiveOrSymlinkedBackgroundLogsAreNotRead() throws {
    let alias = dir.appendingPathComponent("alias")
    try (startEvent + event()).write(to: log)
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: log)
    let r = UsageReader()
    XCTAssertNil(Activity.summary(alias, now: Date(), reader: r))
    XCTAssertNil(Activity.summary(log, now: Date().addingTimeInterval(301), reader: r))
    XCTAssertEqual(r.bytesRead, 0)
    XCTAssertNotNil(r.read(log))
  }
}
