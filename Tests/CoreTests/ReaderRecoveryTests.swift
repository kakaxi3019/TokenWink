import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func lifecycle(_ type: String, id: String = "long") -> Data {
    Data("""
      {"type":"event_msg","payload":{"type":"\(type)","turn_id":"\(id)","duration_ms":37000}}

      """.utf8)
  }

  func testColdSiblingWithLargeToolOutputRecoversWithoutRescanning() throws {
    try (event(100) + lifecycle("task_started") + event(105)).write(to: log)
    let file = try FileHandle(forWritingTo: log)
    try file.seek(toOffset: 17 * 1024 * 1024)
    try file.write(contentsOf: Data([10]) + event(120))
    try file.close()
    let reader = UsageReader()
    let now = Date()
    let sample = try XCTUnwrap(reader.read(log, activeAt: now))
    XCTAssertTrue(reader.active(at: now))
    XCTAssertEqual(sample.turn?.input, 20)
    XCTAssertEqual(sample.turnCalls, 2)
    let bytes = reader.bytesRead
    XCTAssertEqual(reader.read(log, activeAt: now), sample)
    XCTAssertEqual(reader.bytesRead, bytes)
    let tail = lifecycle("task_complete")
    try append(tail)
    XCTAssertNil(Activity.summary(log, now: now, reader: reader))
    XCTAssertEqual(reader.bytesRead - bytes, tail.count)
    XCTAssertEqual(reader.confirmedCompletion, "long")
    XCTAssertFalse(reader.activityUncertain)
  }

  func testSelectedChatRecoversLongTurnAfterBoundedBackgroundScan() throws {
    let warm = UsageReader()
    try (event(100) + lifecycle("task_started") + event(105)).write(to: log)
    XCTAssertEqual(warm.read(log)?.turnCalls, 1)
    // A sparse hole models a large ignored record without constructing it in memory.
    let file = try FileHandle(forWritingTo: log)
    try file.seek(toOffset: 33 * 1024 * 1024)
    try file.write(contentsOf: Data([10]) + event(120))
    try file.close()
    let expected = try XCTUnwrap(warm.read(log))
    XCTAssertEqual(expected.turn?.input, 20)
    XCTAssertEqual(expected.turnCalls, 2)

    let reader = UsageReader()
    let now = Date()
    XCTAssertNil(Activity.summary(log, now: now, reader: reader))
    XCTAssertTrue(reader.limited)
    XCTAssertEqual(reader.bytesRead, 32 * 1024 * 1024)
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

  func testSourceCanRevokeLookupsBeforeFirstUsageOrOnFailedRead() throws {
    let reader = UsageReader(chunk: 41)
    let record = Record(id: id, url: log, source: .openAI, owner: Owner("account", "user"))
    func current() -> Record { record.resolvingSource(reader.confirmedSource) }
    XCTAssertNil(record.resolvingSource(nil).resetOwner)
    XCTAssertNil(current().resetOwner)
    try (providerHeader("openai") + readerContext("gpt-5.4")).write(to: log)
    XCTAssertNil(reader.read(log))
    XCTAssertNotNil(current().resetOwner)
    try append(providerPatch("openrouter"))
    XCTAssertNil(reader.read(log))
    XCTAssertEqual(current().source, .external("OpenRouter"))
    XCTAssertNil(current().resetOwner)
    let cold = UsageReader()
    XCTAssertNil(cold.read(log))
    XCTAssertEqual(cold.confirmedSource, reader.confirmedSource)
    try append(providerPatch("openai"))
    XCTAssertNil(reader.read(log))
    XCTAssertNil(current().resetOwner)
    try append(readerContext("deepseek-chat"))
    XCTAssertNil(reader.read(log))
    XCTAssertEqual(current().source, .external("DeepSeek"))
    XCTAssertNil(current().resetOwner)
    try append(readerContext("gpt-5.4") + event())
    XCTAssertNotNil(reader.read(log))
    XCTAssertNotNil(current().resetOwner)
    try append(Data(#"{"payload":{"type":"thread_settings_applied","thread_settings":[]}}"#.utf8) + Data([10]))
    for r in [reader, UsageReader()] {
      XCTAssertEqual(r.read(log)?.total.input, 12)
      XCTAssertNil(record.resolvingSource(r.confirmedSource).resetOwner)
    }
    try append(providerPatch("openai") + readerContext("gpt-5.4"))
    XCTAssertNotNil(reader.read(log))
    XCTAssertNotNil(current().resetOwner)
    try append(providerPatch("openrouter"))
    XCTAssertNil(reader.read(log) { true })
    XCTAssertNil(current().resetOwner)
    try FileManager.default.removeItem(at: log)
    XCTAssertNil(reader.read(log))
    XCTAssertNil(current().resetOwner)
    XCTAssertTrue(reader.activityUncertain)
  }

  func testDeferredAndExpiredReadsDoNotAuthorizeCachedSource() throws {
    let reader = UsageReader()
    try (providerHeader("openai") + event()).write(to: log)
    _ = reader.read(log)
    XCTAssertEqual(reader.confirmedSource, .openAI)
    _ = reader.read(log, activeAt: Date().addingTimeInterval(301))
    XCTAssertEqual(reader.confirmedSource, .unknown)
    XCTAssertFalse(reader.activityUncertain)
    _ = reader.read(log)
    XCTAssertEqual(reader.confirmedSource, .openAI)
    let large = providerHeader("openrouter") + Data(repeating: 65, count: 2_200_000)
    try large.write(to: log, options: .atomic)
    XCTAssertNil(reader.read(log))
    XCTAssertNotNil(reader.deferredURL)
    XCTAssertEqual(reader.confirmedSource, .unknown)
    XCTAssertTrue(reader.activityUncertain)
    XCTAssertNil(reader.read(log))
    XCTAssertEqual(reader.confirmedSource, .external("OpenRouter"))
  }

  func testLateTerminalEventDoesNotEndNewTurnOrEraseItsCompletion() throws {
    for kind in ["task_complete", "turn_aborted"] {
      try (lifecycle("task_started", id: "a") + event() + lifecycle("task_started", id: "b")
        + event(15)).write(to: log)
      let warm = UsageReader(chunk: 31)
      _ = warm.read(log)
      let late = lifecycle(kind, id: "a") + lifecycle(kind, id: "")
      try append(late)
      for reader in [warm, UsageReader()] {
        XCTAssertNil(reader.read(log)?.turnDurationMS)
        XCTAssertEqual(reader.activeID, "b")
        XCTAssertNil(reader.confirmedCompletion)
      }
      try append(lifecycle("task_complete", id: "b") + late)
      for reader in [warm, UsageReader()] {
        XCTAssertEqual(reader.read(log)?.turnDurationMS, 37000)
        XCTAssertNil(reader.activeID)
        XCTAssertEqual(reader.confirmedCompletion, "b")
      }
      try append(late)
      XCTAssertEqual(warm.read(log)?.turnDurationMS, 37000)
      XCTAssertEqual(warm.confirmedCompletion, "b")
    }
  }
}
