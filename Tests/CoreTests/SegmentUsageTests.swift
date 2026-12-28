import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private func meterPage(_ key: String? = nil) -> URL {
    dir.appendingPathComponent(
      "rollout-2026-01-01T00-00-00-" + id + (key.map { "_" + $0 } ?? "") + ".jsonl")
  }
  private func meterHeader(_ bytes: Int? = nil) -> Data {
    var obj: [String: Any] = ["id": id, "model_provider": "openai"]
    if let bytes {
      obj["history_base"] = [
        "thread_id": id, "end_byte_offset": bytes, "end_ordinal_exclusive": 20,
      ]
    }
    return try! JSONSerialization.data(withJSONObject: ["type": "session_meta", "payload": obj])
      + Data([10])
  }
  private func meterStart(_ turn: String, _ model: String = "gpt-6.3-astra") -> Data {
    Data(
      """
      {"type":"event_msg","payload":{"type":"task_started","turn_id":"\(turn)"}}
      {"type":"turn_context","payload":{"turn_id":"\(turn)","model":"\(model)"}}

      """.utf8)
  }
  private func meterCall(_ n: Int, reset: Bool = false) -> Data {
    let k = reset ? 0 : 1
    return Data(
      """
      {"type":"event_msg","payload":{"type":"token_count","info":{"model_context_window":200000,"total_token_usage":{"input_tokens":\(n*100000),"output_tokens":\(n*1000),"cached_input_tokens":\(n*50000)},"last_token_usage":{"input_tokens":\(k*100000),"output_tokens":\(k*1000),"cached_input_tokens":\(k*50000),"total_tokens":\(reset ? 18000 : 101000)}}}}

      """.utf8)
  }
  private func meterUpdate(_ page: URL, _ d: Data) throws {
    let f = try FileHandle(forWritingTo: page)
    defer { try? f.close() }
    try f.seekToEnd()
    try f.write(contentsOf: d)
  }
  func testForkIgnoresParentSnapshotBeforeOrAfterStart() throws {
    let parentID = "11111111-2222-3333-4444-555555555555"
    let parentFile = dir.appendingPathComponent(
      "rollout-2026-01-01T00-00-00-" + parentID + ".jsonl")
    let parentHeader = String(decoding: meterHeader(), as: UTF8.self)
      .replacingOccurrences(of: id, with: parentID)
    let data = Data(parentHeader.utf8) + meterStart("A") + meterCall(1)
    // The parent continued on its own after the fork.
    try (data + meterCall(2)).write(to: parentFile)
    let header = Data(
      """
      {"type":"session_meta","payload":{"id":"\(id)","model_provider":"openai","forked_from_id":"\(parentID)","forked_from_ordinal_exclusive":4,"history_base":{"thread_id":"\(parentID)","end_ordinal_exclusive":4,"end_byte_offset":\(data.count)}}}

      """.utf8)
    let file = meterPage()
    let start = meterStart("B", "gpt-6.2-sol")
    for prefix in [meterCall(1) + start, start + meterCall(1), start] {
      try (header + prefix).write(to: file)
      let reader = UsageReader()
      let prices = ValueReader(root: dir)
      if let initial = reader.read(file) {
        XCTAssertEqual(initial.sessionTotal?.sum, 0)
        XCTAssertEqual(initial.turnCalls, 0)
        XCTAssertEqual(prices.read(file, usage: initial)?.sessionCalls, 0)
      }
      try meterUpdate(file, meterCall(2))
      for (r, v) in [(reader, prices), (UsageReader(), ValueReader(root: dir))] {
        let usage = try XCTUnwrap(r.read(file))
        let cost = try XCTUnwrap(v.read(file, usage: usage))
        XCTAssertEqual(usage.sessionTotal?.sum, 101000)
        XCTAssertEqual(usage.turn?.sum, 101000)
        XCTAssertEqual(usage.turnCalls, 1)
        XCTAssertEqual(cost.sessionCalls, 1)
        XCTAssertEqual(cost.session, 0.115)
        XCTAssertEqual(cost.turn, 0.115)
      }
    }
    // A gap at the boundary cannot be priced as a single call.
    try (header + start + meterCall(3)).write(to: file)
    let unknown = try XCTUnwrap(UsageReader().read(file))
    XCTAssertNil(unknown.sessionTotal)
    XCTAssertNil(unknown.turnCalls)
    XCTAssertNil(ValueReader(root: dir).read(file, usage: unknown)?.session)
  }

  func testRepeatedSnapshotAtPageBoundaryMatchesUnsplitTurn() throws {
    let original = meterPage()
    let page = meterPage(UUID().uuidString)
    let old = meterHeader() + meterStart("A") + meterCall(1)
    let start = meterStart("B", "gpt-6.2-sol")
    let turn = start + meterCall(1) + meterCall(2)
    try (old + turn).write(to: original)
    let expected = try XCTUnwrap(UsageReader().read(original))
    XCTAssertEqual(expected.turnCalls, 1)
    try (meterHeader(old.count) + start).write(to: page)
    let reader = UsageReader()
    let prices = ValueReader(root: dir)
    let waiting = try XCTUnwrap(reader.read(page))
    XCTAssertTrue(waiting.isSnapshot)
    XCTAssertEqual(waiting.sessionTotal?.sum, 101000)
    XCTAssertNil(waiting.turn)
    XCTAssertNil(waiting.last)
    try meterUpdate(page, meterCall(1))
    let initial = try XCTUnwrap(reader.read(page))
    XCTAssertEqual(initial.turnCalls, 0)
    XCTAssertEqual(prices.read(page, usage: initial)?.turn, 0)
    try meterUpdate(page, meterCall(2))
    for (r, v) in [(reader, prices), (UsageReader(), ValueReader(root: dir))] {
      let actual = try XCTUnwrap(r.read(page))
      let cost = try XCTUnwrap(v.read(page, usage: actual))
      XCTAssertEqual(actual.turn, expected.turn)
      XCTAssertEqual(actual.turnCalls, expected.turnCalls)
      XCTAssertEqual(cost.sessionCalls, 2)
      XCTAssertEqual(cost.turn, 0.115)
    }
  }

  func testFirstContextOnlySnapshotDoesNotAddACall() throws {
    let file = meterPage()
    try (meterHeader() + meterStart("A") + meterCall(1, reset: true)).write(to: file)
    let reader = UsageReader()
    XCTAssertEqual(reader.read(file)?.turnCalls, 0)
    try meterUpdate(file, meterCall(2))
    let usage = try XCTUnwrap(reader.read(file))
    XCTAssertEqual(usage, UsageReader().read(file))
    XCTAssertEqual(usage.turnCalls, 1)
    let cost = try XCTUnwrap(ValueReader(root: dir).read(file, usage: usage))
    XCTAssertEqual(cost.turn, 0.46)
    XCTAssertNil(cost.session)
  }

  func testLegacyOrInvalidProviderChangeStopsPricing() throws {
    let file = meterPage()
    let start = meterHeader() + meterStart("A") + meterCall(1)
    for patch in [
      #"{"payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"proxy"}}}"#,
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":null}}"#,
    ] {
      try (start + Data((patch + "\n").utf8) + meterCall(2)).write(to: file)
      let usage = try XCTUnwrap(UsageReader().read(file))
      let cost = try XCTUnwrap(ValueReader(root: dir).read(file, usage: usage))
      XCTAssertEqual(cost.sessionCalls, 2)
      XCTAssertNil(cost.session)
      XCTAssertNil(cost.last)
    }
  }

  func testLargeHeaderBeforeFirstUsagePreservesSource() throws {
    let original = meterPage()
    let header = Data(
      """
      {"type":"session_meta","payload":{"id":"\(id)","model_provider":"openai","instructions":"\(String(repeating:"a",count:400000))"}}

      """.utf8)
    let r = UsageReader()
    try (header + meterStart("A")).write(to: original)
    _ = r.read(original)
    try meterUpdate(original, meterCall(1))
    let warm = try XCTUnwrap(r.read(original))
    let cold = try XCTUnwrap(UsageReader().read(original))
    XCTAssertEqual(warm.source, cold.source, "long header")
    XCTAssertEqual(r.confirmedSource, .openAI, "long header")
  }
  private func record(_ n: Int, turn: Int, key: String = "B", owner: String? = nil) -> Data {
    func counts(_ i: Int) -> String {
      #"{"input_tokens":\#(i*100000),"cached_input_tokens":\#(i*50000),"output_tokens":\#(i*1000)}"#
    }
    return Data("""
      {"type":"token_usage_record","payload":{"session_id":"\(owner ?? id)","thread_id":"\(owner ?? id)","turn_id":"\(key)","response_id":"r\(n)","model":"gpt-6.3-astra","usage":\(counts(1)),"turn_token_usage":\(counts(turn)),"thread_token_usage":\(counts(n))}}

      """.utf8)
  }

  func testCompactionAndOrdinaryCallsShareOneLedger() throws {
    let original = meterPage()
    let page = meterPage(UUID().uuidString)
    let prior = meterHeader() + meterStart("A") + record(1, turn: 1, key: "A") + meterCall(1)
    try (prior + meterCall(9)).write(to: original)
    try (meterHeader(prior.count) + meterStart("B")).write(to: page)
    let reader = UsageReader()
    let prices = ValueReader(root: dir)
    let waiting = try XCTUnwrap(reader.read(page))
    XCTAssertTrue(waiting.isSnapshot)
    XCTAssertEqual(waiting.sessionTotal?.sum, 101000)
    XCTAssertEqual(waiting.context?.used, 101000)
    XCTAssertNil(waiting.turnCalls)
    let bytes = reader.bytesRead
    XCTAssertEqual(reader.read(page), waiting)
    XCTAssertEqual(reader.bytesRead, bytes)
    try meterUpdate(page, record(2, turn: 1))
    XCTAssertEqual(reader.read(page), waiting)
    try meterUpdate(page, meterCall(1, reset: true))
    let compacted = try XCTUnwrap(reader.read(page))
    XCTAssertFalse(compacted.isSnapshot)
    XCTAssertEqual(compacted.turnCalls, 1)
    XCTAssertEqual(compacted.turn?.sum, 101000)
    XCTAssertEqual(compacted.sessionTotal?.sum, 202000)
    XCTAssertEqual(compacted.context?.used, 18000)
    XCTAssertEqual(prices.read(page, usage: compacted)?.turn, 0.46)
    try meterUpdate(page, record(2, turn: 1) + meterCall(1, reset: true))
    XCTAssertEqual(reader.read(page)?.turnCalls, 1)
    try meterUpdate(page, record(3, turn: 2) + meterCall(2))
    for r in [reader, UsageReader(chunk: 117)] {
      let u = try XCTUnwrap(r.read(page))
      XCTAssertEqual(u.sessionTotal?.sum, 303000)
      XCTAssertEqual(u.turn?.sum, 202000)
      XCTAssertEqual(u.turnCalls, 2)
      let cost = try XCTUnwrap(prices.read(page, usage: u))
      XCTAssertEqual(cost.sessionCalls, 3)
      XCTAssertEqual(try XCTUnwrap(cost.session), 1.38, accuracy: 1e-9)
      XCTAssertEqual(cost.turn, 0.92)
    }
  }

  func testWrongSessionCannotSupplySnapshotOrResponse() throws {
    let file = meterPage()
    let page = meterPage(UUID().uuidString)
    let wrong = UUID().uuidString
    let header = Data(String(decoding: meterHeader(), as: UTF8.self)
      .replacingOccurrences(of: id, with: wrong).utf8)
    let old = header + meterStart("A") + meterCall(9)
    try old.write(to: file)
    try (meterHeader(old.count) + meterStart("B")).write(to: page)
    XCTAssertNil(UsageReader().read(page))
    try (meterHeader() + meterStart("B") + record(8, turn: 1, owner: wrong) + meterCall(1)).write(to: file)
    XCTAssertEqual(UsageReader().read(file)?.sessionTotal?.sum, 101000)
  }
}
