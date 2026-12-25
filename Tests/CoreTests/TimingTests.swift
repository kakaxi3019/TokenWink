import XCTest

@testable import Core

extension CoreTests {
  private func timing(_ type: String, _ id: String, _ duration: String = "null") -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"\(type)","turn_id":"\(id)","duration_ms":\(duration)}}

      """.utf8)
  }

  func testTurnTimingAcrossAppends() throws {
    let reader = UsageReader(chunk: 37)
    try (timing("task_started", "a") + event()).write(to: log)
    XCTAssertNil(reader.read(log)?.turnDurationMS)
    try append(timing("task_complete", "a", "83120"))
    XCTAssertEqual(reader.read(log)?.turnDurationLabel, "01:23")
    let bytes = reader.bytesRead
    XCTAssertEqual(reader.read(log)?.turnDurationMS, 83120)
    XCTAssertEqual(reader.bytesRead, bytes)
    try append(event())
    XCTAssertEqual(reader.read(log)?.turnDurationMS, 83120)
    XCTAssertEqual(UsageReader().read(log)?.turnDurationMS, 83120)
    try append(timing("task_started", "b"))
    XCTAssertNil(reader.read(log)?.turnDurationMS)
    try append(event(16) + timing("turn_aborted", "b", "9500"))
    XCTAssertNil(reader.read(log)?.turnDurationMS)
    XCTAssertNil(UsageReader().read(log)?.turnDurationMS)
  }

  func testTimingRequiresMatchedCompletion() throws {
    for (id, ms) in [("other", "42"), ("a", "-1"), ("a", "0"), ("a", "null"), ("a", "false")] {
      try (timing("task_started", "a") + event() + timing("task_complete", id, ms)).write(to: log)
      let sample = try XCTUnwrap(UsageReader().read(log))
      XCTAssertNil(sample.turnDurationLabel)
      XCTAssertEqual(sample.total.input, 12)
    }
    for (ms, label) in [(999, "<1s"), (1000, "00:01"), (60000, "01:00"), (3900000, "01:05:00")] {
      try (timing("task_started", "a") + event() + timing("task_complete", "a", String(ms)))
        .write(to: log)
      XCTAssertEqual(UsageReader().read(log)?.turnDurationLabel, label)
    }
    for fields in [Metric.compactSet, Metric.standard, Metric.pro] {
      XCTAssertFalse(fields.contains(.turnDuration))
      let custom = Metric.toggling(.turnDuration, in: fields)
      XCTAssertEqual(Set(custom), Set(fields + [.turnDuration]))
      XCTAssertEqual(Metric.Layout(custom), .custom)
    }
  }
}

extension CoreTests {
  private func clockEvent(_ type: String, start: Int, first: Int = 3210) -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"\(type)","turn_id":"a","started_at":\(start),"duration_ms":75250,"time_to_first_token_ms":\(first)}}

      """.utf8)
  }

  func testLiveClockBeforeFirstUsageAndAfterCompletion() throws {
    let start = Int(Date().timeIntervalSince1970) - 21
    let now = Date(timeIntervalSince1970: Double(start + 21))
    let r = UsageReader(chunk: 37)
    try clockEvent("task_started", start: start).write(to: log)
    XCTAssertNil(r.read(log))
    let clock = try XCTUnwrap(r.clock(at: now))
    XCTAssertEqual(clock.seconds(at: now), 21)
    XCTAssertNil(clock.seconds(at: now.addingTimeInterval(-22)))
    XCTAssertNil(clock.seconds(at: now.addingTimeInterval(301)))
    try append(event())
    XCTAssertNil(r.read(log)?.firstTokenMS)
    try append(clockEvent("task_complete", start: start))
    let final = try XCTUnwrap(r.read(log))
    XCTAssertNil(r.clock(at: now))
    XCTAssertEqual(final.turnDurationLabel, "01:15")
    XCTAssertEqual(final.firstTokenMS, 3210)
    XCTAssertEqual(final.firstTokenLabel, "3.210 s")
    try append(event())
    XCTAssertEqual(r.read(log)?.firstTokenMS, 3210)
    try append(clockEvent("task_started", start: start + 20))
    XCTAssertNil(r.read(log)?.firstTokenMS)
    XCTAssertEqual(r.clock(at: now)?.seconds(at: now), 1)
    try append(clockEvent("turn_aborted", start: start + 20))
    XCTAssertNil(r.read(log)?.firstTokenMS)
    XCTAssertNil(r.clock(at: now))
  }

  func testRejectInvalidFirstTokenAndMismatchedStart() throws {
    let start = Int(Date().timeIntervalSince1970) - 90
    let prefix = clockEvent("task_started", start: start) + event()
    for first in [-1, 0, 75251] {
      try (prefix + clockEvent("task_complete", start: start, first: first)).write(to: log)
      let sample = try XCTUnwrap(UsageReader().read(log))
      XCTAssertNil(sample.firstTokenMS)
      XCTAssertEqual(sample.turnDurationMS, 75250)
    }
    try (prefix + clockEvent("task_complete", start: start + 1)).write(to: log)
    let bad = try XCTUnwrap(UsageReader().read(log))
    XCTAssertNil(bad.firstTokenMS)
    XCTAssertNil(bad.turnDurationMS)
    XCTAssertNil(TurnClock(startedAt: start * 1000, modified: Date()))
    XCTAssertNil(TurnClock(startedAt: 0, modified: Date()))
  }

  func testSwitchingChatsKeepsIndependentClocks() throws {
    let other = dir.appendingPathComponent("second")
    let epoch = Int(Date().timeIntervalSince1970)
    let now = Date(timeIntervalSince1970: Double(epoch))
    try (clockEvent("task_started", start: epoch - 3599) + event()).write(to: log)
    try clockEvent("task_started", start: epoch - 4).write(to: other)
    let activity = Activity()
    for selected in [log, other, log] {
      let usage = activity.reader(for: selected).read(selected)
      let chats = activity.snapshot([log, other], selected: selected, active: true, usage: usage, now: now)
      let clock = try XCTUnwrap(chats[log]?.clock)
      XCTAssertEqual(clock.seconds(at: now).map(TurnClock.format), "59:59")
      XCTAssertEqual(clock.seconds(at: now.addingTimeInterval(1)).map(TurnClock.format), "01:00:00")
      XCTAssertEqual(chats[other]?.clock?.seconds(at: now).map(TurnClock.format), "00:04")
    }
  }
}
