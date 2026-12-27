import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func line(_ str: String) -> Data { Data((str + "\n").utf8) }
  private var openaiHead: Data {
    line(#"{"type":"session_meta","payload":{"model_provider":"openai"}}"#)
      + line(#"{"type":"turn_context","payload":{"model":"gpt-5.4"}}"#)
  }
  private func settingsFor(_ provider: String) -> Data {
    line(
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"\#(provider)","model":"gpt-5.4"}}}"#
    )
  }
  private func sample(_ now: Date, used: Double = 98, plan: String = "plus") throws -> Data {
    try JSONSerialization.data(withJSONObject: snapshot(now, used: used, plan: plan)) + Data([10])
  }
  func testExpiredActivityDoesNotRestoreThirdPartyQuota() throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let feed = QuotaFeed()
    let activity = Activity()
    let owner = Owner("acct", "usr")
    let a = Record(id: "a", url: dir.appendingPathComponent("a"), source: .openAI, owner: owner)
    let b = Record(id: "b", url: log, source: .openAI, owner: owner)
    let q = Quota(snapshot(now.addingTimeInterval(-30), used: 10))
    func check(_ t: Double) -> Double? {
      let date = now.addingTimeInterval(t)
      _ = activity.snapshot([a.url, b.url], selected: a.url, active: false, usage: nil, now: date)
      return feed.latest([a, b], current: a.url, sample: q, activity: activity, now: date)?.primary?
        .left
    }
    try (openaiHead + event() + sample(now)).write(to: log)
    XCTAssertEqual(check(0), 2)
    try append(settingsFor("openrouter"))
    XCTAssertEqual(check(3), 90)
    XCTAssertEqual(check(17), 90)
    XCTAssertEqual(UsageReader().read(log)?.source, .external("OpenRouter"))
    XCTAssertEqual(check(303), 90)
    XCTAssertEqual(check(600), 90)
    XCTAssertEqual(
      QuotaFeed().latest([a, b], current: a.url, sample: q, now: now)?.primary?.left, 90)
    try append(settingsFor("openai") + sample(now.addingTimeInterval(601), used: 25))
    XCTAssertEqual(check(620), 75)
  }
  func testReturnToOpenAIMustWaitForNewOfficialSnapshot() throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let feed = QuotaFeed()
    let reader = UsageReader()
    let record = Record(id: "b", url: log, source: .openAI, owner: Owner("acct", "usr"))
    func read(_ r: UsageReader) -> Double? {
      let q = r.read(log)?.quota
      let selected = record.resolvingSource(r.confirmedSource)
      return feed.latest([selected], current: log, sample: q, now: now)?.primary?.left
    }
    try (openaiHead + event()).write(to: log)
    XCTAssertNil(read(reader))
    try append(settingsFor("openrouter") + event(40) + sample(now))
    XCTAssertNil(read(reader))
    try append(settingsFor("openai"))
    XCTAssertNil(read(reader))
    XCTAssertNil(read(UsageReader()))
    try append(sample(now, used: 22))
    XCTAssertEqual(read(reader), 78)
    XCTAssertEqual(read(UsageReader()), 78)
  }
  func testNewTurnCannotReattributePreviousSnapshot() throws {
    let now = Date()
    for provider in ["openrouter", "openai"] {
      let previous = try openaiHead + settingsFor(provider) + event() + sample(now)
      try previous.write(to: log, options: .atomic)
      let warm = UsageReader()
      _ = warm.read(log)
      try append(startEvent + settingsFor("openai"))
      for reader in [warm, UsageReader(chunk: 83)] {
        let row = try XCTUnwrap(reader.read(log))
        XCTAssertEqual(row.source, .openAI)
        XCTAssertEqual(row.quota?.primary?.left, provider == "openai" ? 2 : nil, provider)
        XCTAssertEqual(row.turn?.input, 0)
        XCTAssertEqual(row.turnCalls, 0)
      }
    }
  }

  func testQuotaOriginSearchDoesNotScanUnboundedToolOutput() throws {
    let reader = UsageReader(chunk: 4096)
    let filler = line(
      #"{"type":"response_item","payload":{"output":"\#(String(repeating:"x",count:500000))"}}"#)
    let previous = try openaiHead + settingsFor("openrouter") + filler + event() + sample(Date())
    try (previous + startEvent + settingsFor("openai")).write(to: log)
    let row = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(row.source, .openAI)
    XCTAssertNil(row.quota)
    XCTAssertLessThanOrEqual(reader.bytesRead, 4096 + 65536)
    try append(sample(Date(), used: 22))
    XCTAssertEqual(reader.read(log)?.quota?.primary?.left, 78)
  }

  func testReplacementRevokesNewerCachedQuota() throws {
    let now = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970))
    let feed = QuotaFeed()
    let reader = UsageReader()
    let record = Record(id: "a", url: log, source: .openAI, owner: Owner("acct", "usr"))
    func read() -> Double? {
      let q = reader.read(log)?.quota
      return feed.latest([record], current: log, sample: q, now: now)?.primary?.left
    }
    let older = try openaiHead + event() + sample(now.addingTimeInterval(-30), used: 10)
    try (older + sample(now)).write(to: log)
    XCTAssertEqual(read(), 2)
    try older.write(to: log, options: .atomic)
    XCTAssertEqual(read(), 90)
    XCTAssertEqual(reader.read(log)?.quota?.primary?.left, 90)
    XCTAssertEqual(read(), 90)
  }
  func testPartialAndLongSettingsDisableResetLookups() throws {
    let record = Record(id: "a", url: log, source: .openAI, owner: Owner("acct", "usr"))
    let patch = settingsFor("openrouter")
    let longPatch = line(
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openrouter","model":"gpt-5.4","instructions":"\#(String(repeating:"x",count:320000))"}}}"#
    )
    XCTAssertEqual(
      LogEvent.read(longPatch)?.payload.thread_settings?.model_provider_id, "openrouter")
    for (which, fragment) in [("partial", patch.dropLast(3)), ("long", longPatch)] {
      let warm = UsageReader()
      try (openaiHead + event()).write(to: log, options: .atomic)
      _ = warm.read(log)
      try append(fragment)
      for r in [warm, UsageReader()] {
        _ = r.read(log)
        var checks = ResetChecks(enabled: true)
        XCTAssertFalse(
          checks.begin(record.resolvingSource(r.confirmedSource).resetOwner, menu: true), which)
      }
      if which == "partial" {
        try append(patch.suffix(3))
        _ = warm.read(log)
        XCTAssertEqual(warm.confirmedSource, .external("OpenRouter"))
      }
    }
  }

  func testMalformedOptionalFieldsDoNotHideProviderOrRestoreOldModel() throws {
    let record = Record(
      id: "a", url: log, source: .openAI, owner: Owner("acct", "usr"),
      settings: SessionSettings(model: "gpt-5.4", effort: "medium", cwd: nil))
    let reader = UsageReader()
    try (openaiHead + event()).write(to: log)
    _ = reader.read(log)
    try append(
      line(
        #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider":"openrouter","reasoning_effort":{}}}}"#
      ))
    for r in [reader, UsageReader()] {
      let row = try XCTUnwrap(r.read(log))
      XCTAssertNil(row.settings?.model)
      let target = record.resolvingSource(r.confirmedSource)
      XCTAssertEqual(target.source, .external("OpenRouter"))
      XCTAssertNil(target.resetOwner)
      XCTAssertNil(target.settings?.model)
    }
    try append(
      line(
        #"{"payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"OpenAI"}}}"#
      ))
    _ = reader.read(log)
    XCTAssertEqual(reader.confirmedSource, .unknown)
    try append(settingsFor("openai"))
    _ = reader.read(log)
    XCTAssertNotNil(record.resolvingSource(reader.confirmedSource).resetOwner)
  }
}
