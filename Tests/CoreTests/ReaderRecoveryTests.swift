import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func lifecycle(_ type: String, id: String = "long") -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"\(type)","turn_id":"\(id)","duration_ms":37000}}

      """.utf8)
  }

  func testSelectedChatRecoversLongTurnAfterBoundedBackgroundScan() throws {
    let warm = UsageReader()
    try (event(100) + lifecycle("task_started") + event(105)).write(to: log)
    XCTAssertEqual(warm.read(log)?.turnCalls, 1)
    // A sparse hole models a large ignored record without constructing it in memory.
    let file = try FileHandle(forWritingTo: log)
    try file.seek(toOffset: 17 * 1024 * 1024)
    try file.write(contentsOf: Data([10]) + event(120))
    try file.close()
    let expected = try XCTUnwrap(warm.read(log))
    XCTAssertEqual(expected.turn?.input, 20)
    XCTAssertEqual(expected.turnCalls, 2)

    let reader = UsageReader()
    let now = Date()
    XCTAssertNil(Activity.summary(log, now: now, reader: reader))
    XCTAssertTrue(reader.limited)
    XCTAssertEqual(reader.bytesRead, 16 * 1024 * 1024)
    let bytes = reader.bytesRead
    XCTAssertNil(Activity.summary(log, now: now, reader: reader))
    XCTAssertEqual(reader.bytesRead, bytes)
    XCTAssertNil(Activity.summary(log, now: now.addingTimeInterval(301), reader: reader))
    XCTAssertFalse(reader.limited)
    XCTAssertEqual(reader.read(log), expected)
    XCTAssertTrue(reader.active(at: now))
    XCTAssertFalse(reader.limited)
    let recovered = reader.bytesRead
    XCTAssertEqual(reader.read(log), expected)
    XCTAssertEqual(reader.bytesRead, recovered)

    let end = lifecycle("task_complete")
    try append(end)
    let finished = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(reader.bytesRead - recovered, end.count)
    XCTAssertEqual(finished.turnDurationMS, 37000)
    XCTAssertEqual(UsageReader().read(log), finished)
    XCTAssertFalse(reader.active(at: now))
    XCTAssertEqual(reader.confirmedCompletion, "long")
    let interrupted = UsageReader()
    XCTAssertNil(interrupted.read(log) { interrupted.bytesRead >= 256 * 1024 })
    XCTAssertEqual(interrupted.bytesRead, 256 * 1024)
    XCTAssertEqual(interrupted.read(log), finished)
  }

  private func providerHeader(_ provider: String) -> Data {
    Data("""
      {"type":"session_meta","payload":{"model_provider":"\(provider)"}}

      """.utf8)
  }

  private func providerPatch(_ provider: String) -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"\(provider)","reasoning_effort":"high"}}}

      """.utf8)
  }

  private func readerContext(_ model: String) -> Data {
    Data("""
      {"type":"turn_context","payload":{"model":"\(model)"}}

      """.utf8)
  }

  func testPreviousTurnProviderTakesPrecedenceOverInitialHeader() throws {
    let reader = UsageReader()
    let context = readerContext("gpt-5.4")
    try (providerHeader("openai") + providerPatch("openrouter") + context + event()).write(to: log)
    XCTAssertEqual(reader.read(log)?.source, .external("OpenRouter"))
    try append(startEvent + context + event(30))
    let updated = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(updated.source, .external("OpenRouter"))
    XCTAssertEqual(updated.turnCalls, 1)
    XCTAssertEqual(updated.turn?.input, 18)
    XCTAssertEqual(UsageReader(chunk: 83).read(log), updated)
    for source in [Source.unknown, .openAI, .external("OpenRouter")] {
      let record = Record(id: id, url: log, source: source, owner: Owner("account", "user"))
        .resolvingSource(updated.source)
      XCTAssertEqual(record.source, .external("OpenRouter"))
      XCTAssertNil(record.resetOwner)
      XCTAssertNil(record.resolvingSource(.openAI).resetOwner)
    }
  }

  func testProviderOnlyChangeCannotInheritOlderThirdPartyModel() throws {
    let first = providerHeader("openrouter") + readerContext("deepseek-chat")
    let next = startEvent + providerPatch("openai")
    for initial in [first, first + event()] {
      let reader = UsageReader()
      try initial.write(to: log)
      _ = reader.read(log)
      try append(next)
      _ = reader.read(log)
      try append(event(32))
      let switched = try XCTUnwrap(reader.read(log))
      XCTAssertEqual(switched.source, .unknown)
      XCTAssertNil(switched.settings?.model)
      XCTAssertEqual(switched.settings?.effort, tr("高", "High"))
      XCTAssertEqual(UsageReader(chunk: 63).read(log), switched)
      try append(readerContext("gpt-5.4") + event(42))
      XCTAssertEqual(reader.read(log)?.source, .openAI)
      XCTAssertEqual(UsageReader(chunk: 63).read(log), reader.read(log))
    }
  }
}
