import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func snapshotEvent(_ input: Int, _ cached: Int, _ output: Int, context: Int? = nil)
    -> Data
  {
    let last = context == nil ? [input, cached, output, input + output] : [0, 0, 0, context!]
    return Data(
      """
      {"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":200000,"total_token_usage":{"input_tokens":\(input),"cached_input_tokens":\(cached),"output_tokens":\(output)},"last_token_usage":{"input_tokens":\(last[0]),"cached_input_tokens":\(last[1]),"output_tokens":\(last[2]),"total_tokens":\(last[3])}}}}

      """.utf8)
  }

  func testCompactionUpdatesOnlyContextEvenAcrossTaskBoundary() throws {
    let reader = UsageReader(chunk: 37)
    let meta = Data(
      """
      {"type":"session_meta","payload":{"model_provider":"openai"}}
      {"type":"event_msg","payload":{"type":"task_started","turn_id":"first"}}
      {"type":"turn_context","payload":{"model":"gpt-6.3-astra"}}

      """.utf8)
    let call = snapshotEvent(100000, 50000, 1000)
    let reset = snapshotEvent(100000, 50000, 1000, context: 18000)
    try (meta + call).write(to: log)
    let before = try XCTUnwrap(reader.read(log))
    try append(reset)
    let updated = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(updated.last, before.last)
    XCTAssertEqual(updated.turn, before.turn)
    XCTAssertEqual(updated.total, before.total)
    XCTAssertEqual(updated.turnCalls, 1)
    XCTAssertEqual(updated.context?.remainingPercent, 91)
    XCTAssertEqual(updated.turnID, "first")
    XCTAssertEqual(ValueReader(root: dir).read(log, usage: updated)?.last, 0.46)
    XCTAssertEqual(UsageReader(chunk: 19).read(log), updated)
    let settings =
      Data(
        #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openai","model":"gpt-6.3-astra"}}}"#
          .utf8) + Data([10])
    try append(startEvent + settings + reset)
    let next = try XCTUnwrap(reader.read(log))
    XCTAssertEqual(next.source, .openAI)
    XCTAssertEqual(next.turnID, "abc")
    XCTAssertEqual(next.last, before.last)
    XCTAssertEqual(next.turn?.sum, 0)
    XCTAssertEqual(next.turnCalls, 0)
    XCTAssertEqual(UsageReader(chunk: 21).read(log), next)
    try reset.write(to: log, options: .atomic)
    XCTAssertNil(reader.read(log)?.last)
  }

  func testComponentRollbackCannotBeHiddenByGrowingTotal() throws {
    let r = UsageReader()
    try (snapshotEvent(100, 50, 10) + startEvent + snapshotEvent(200, 90, 20)).write(to: log)
    XCTAssertEqual(r.read(log)?.turnCalls, 1)
    try append(snapshotEvent(300, 80, 30))
    XCTAssertNil(r.read(log)?.turn)
    try append(snapshotEvent(400, 180, 40))
    XCTAssertNil(r.read(log)?.turnCalls)
    XCTAssertEqual(r.read(log), UsageReader().read(log))
    try append(startEvent + snapshotEvent(500, 200, 50))
    XCTAssertEqual(r.read(log)?.turn?.sum, 110)
  }

  func testNearPerfectHitRateIsNotRoundedToPerfect() {
    XCTAssertEqual(Usage(snapshotEvent(100000, 99999, 10))?.total.rate, ">99.9%")
    XCTAssertEqual(Usage(snapshotEvent(100000, 100000, 10))?.total.rate, "100.0%")
    XCTAssertEqual(Usage(snapshotEvent(100000, 1, 10))?.total.rate, "<0.1%")
    XCTAssertEqual(Usage(snapshotEvent(100000, 0, 10))?.total.rate, "0.0%")
  }

  func testPresetRecognitionAndMigration() {
    XCTAssertEqual(Metric.resolved([]), Metric.standard)
    XCTAssertEqual(Metric.resolved([.turn, .rate, .contextPercent, .quota]), [.input, .output, .hit])
    XCTAssertEqual(Metric.Layout([.hit, .output, .input]), .compact)
    XCTAssertEqual(Metric.Layout(Metric.standard), .standard)
    XCTAssertEqual(Metric.Layout(Metric.pro), .pro)
    XCTAssertEqual(Metric.Layout([.turn, .quota]), .custom)
  }

  func testReactionIsStableAcrossRepeatedHoversAndYieldsToWarning() throws {
    var usage = try XCTUnwrap(Usage(event()))
    usage.turnID = "first"
    usage.turnCalls = 15
    let now = Date()
    let q = Quota(snapshot(now))
    let picks = (0..<50).compactMap { _ in
      Reaction.pick(
        usage: usage, source: .openAI, quota: q, now: now,
        visit: Reaction.seed(session: "test", turn: usage.turnID))?.text
    }
    XCTAssertEqual(Set(picks).count, 1)
    let warning = Reaction.pick(
      usage: usage, source: .openAI, quota: Quota(snapshot(now, used: 99)), now: now, visit: 0,
      keeping: .tier)
    XCTAssertEqual(warning?.kind, .guidance)
  }
}

extension CoreTests {
  func testHoverCadenceOnlyAdvancesOnReturn() {
    let start = Date()
    var cadence = ReactionCadence()
    func show(_ seconds: Double, _ total: Int, _ entering: Bool = true) -> Bool {
      cadence.update(now: start.addingTimeInterval(seconds), total: total, entering: entering)
    }
    XCTAssertFalse(show(0, 100))
    XCTAssertFalse(show(119, 101))
    XCTAssertFalse(show(120, 101, false))
    XCTAssertTrue(show(121, 101))
    XCTAssertFalse(show(122, 101))
    XCTAssertFalse(show(420, 101))
    XCTAssertTrue(show(421, 101))
    XCTAssertFalse(show(421, 101))
    XCTAssertEqual(cadence.rotation, 2)
  }

  func testRotationChangesEvenASingleCategory() throws {
    var u = try XCTUnwrap(Usage(event()))
    u.turnCalls = 1
    u.turnID = "stable"
    let now = Date()
    let a = Reaction.pick(usage: u, source: .unknown, quota: nil, now: now, visit: 0)
    let b = Reaction.pick(
      usage: u, source: .unknown, quota: nil, now: now, visit: 0, keeping: a?.kind, rotation: 1,
      advance: true)
    XCTAssertNotNil(a)
    XCTAssertNotEqual(a?.text, b?.text)
    XCTAssertEqual(
      b?.text,
      Reaction.pick(
        usage: u, source: .unknown, quota: nil, now: now, visit: 0, keeping: b?.kind, rotation: 1)?
        .text)
    XCTAssertEqual(
      Reaction.pick(
        usage: u, source: .openAI, quota: Quota(snapshot(now, used: 99)), now: now, visit: 0,
        keeping: b?.kind, rotation: 2, advance: true)?.kind, .guidance)
  }

  func testUsageLinkTargetsChatGPTSettings() {
    XCTAssertEqual(CodexTools.usage.absoluteString, "https://chatgpt.com/settings/usage")
  }
}
