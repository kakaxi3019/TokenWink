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
    XCTAssertEqual(reader.read(log)?.turnDurationLabel, "1m 23s")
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
    for (ms, label) in [(999, "<1s"), (1000, "1s"), (60000, "1m 0s"), (3900000, "1h 5m")] {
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
