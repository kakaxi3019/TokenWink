import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private var paidRecord: Record {
    Record(id: id, url: dir.appendingPathComponent("rollout-2026-12-24T10-00-00-" + id + ".jsonl"), source: .openAI, owner: Owner("account", "user"))
  }

  func testEstimateRequiresIndependentCurrentChatProof() throws {
    let now = Date(timeIntervalSince1970: 1800000000)
    var u = try XCTUnwrap(Usage(event()))
    let reader = ValueReader(root: dir)
    u.source = .openAI
    try event().write(to: paidRecord.url)
    XCTAssertNil(reader.read(paidRecord, usage: u, at: now))
    for plan in ["free", "enterprise_cbp_usage_based", "unknown", "sci", "edu"] {
      u.quota = Quota(snapshot(now, plan: plan))
      XCTAssertNil(reader.read(paidRecord, usage: u, at: now))
    }
    for plan in ["plus", "go", "pro", "pro_lite", "pro_max", "team"] {
      u.quota = Quota(snapshot(now, plan: plan))
      XCTAssertTrue(paidRecord.canEstimate(u, at: now))
      XCTAssertTrue(paidRecord.canEstimate(u, at: now.addingTimeInterval(900)))
      XCTAssertFalse(paidRecord.canEstimate(u, at: now.addingTimeInterval(-61)))
    }
    var r = paidRecord
    r.owner = nil
    XCTAssertNil(reader.read(r, usage: u, at: now))
    r = paidRecord
    r.source = .external("OpenRouter")
    XCTAssertNil(reader.read(r, usage: u, at: now))
    u.source = .unknown
    XCTAssertNil(reader.read(paidRecord, usage: u, at: now))
    XCTAssertEqual(reader.bytesRead, 0)
  }

  private var paidHeader: Data {
    Data(#"{"type":"session_meta","payload":{"id":"\#(id)","model_provider":"openai","creator_account_id":"account","creator_user_id":"user","account_scoped":true}}"#.utf8) + Data([10])
  }

  private func paidCall(_ n: Int, plan: String, response: Bool, compact: Bool = false) -> Data {
    let count = #"{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}"#
    let total = #"{"input_tokens":\#(n*100000),"cached_input_tokens":\#(n*50000),"output_tokens":\#(n*1000)}"#
    let zero = #"{"input_tokens":0,"cached_input_tokens":0,"output_tokens":0,"total_tokens":1000}"#
    var rows = [
      #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t\#(n)"}}"#,
      #"{"type":"turn_context","payload":{"model":"gpt-6.3-astra","turn_id":"t\#(n)"}}"#,
    ]
    if response {
      rows.append(#"{"type":"token_usage_record","payload":{"session_id":"\#(id)","thread_id":"\#(id)","turn_id":"t\#(n)","response_id":"r\#(n)","model":"gpt-6.3-astra","usage":\#(count),"turn_token_usage":\#(count),"thread_token_usage":\#(total)}}"#)
    }
    if compact {
      rows.append(#"{"type":"compacted","payload":{}}"#)
      rows.append(#"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openai","model":"gpt-6.3-astra"}}}"#)
    }
    rows.append(#"{"timestamp":"2026-12-24T10:00:0\#(n)Z","type":"event_msg","payload":{"type":"token_count","rate_limits":{"limit_id":"codex","plan_type":"\#(plan)","primary":{"used_percent":10,"window_minutes":300,"resets_at":1800000000}},"info":{"total_token_usage":\#(compact ? count : total),"last_token_usage":\#(compact ? zero : count)}}}"#)
    return Data((rows.joined(separator: "\n") + "\n").utf8)
  }

  func testMixedSubscriptionHistoryAndAccountChange() throws {
    for modern in [false, true] {
      let prices = ValueReader(root: dir)
      try (paidHeader + paidCall(1, plan: "free", response: modern)
        + paidCall(2, plan: "plus", response: modern)).write(to: paidRecord.url)
      let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
      let now = try XCTUnwrap(usage.quota?.timestamp)
      let value = try XCTUnwrap(prices.read(paidRecord, usage: usage, at: now))
      XCTAssertNil(value.session)
      XCTAssertEqual(value.partialSession, 0.46)
      XCTAssertEqual(value.turn, 0.46)
      XCTAssertEqual(value.last, 0.46)
      var other = paidRecord
      other.owner = Owner("other", "user")
      XCTAssertNil(prices.read(other, usage: usage, at: now))
    }
  }

  func testHistoricalEstimatesSurviveQuotaExpiryButNotSourceChanges() throws {
    for modern in [false, true] {
      let prices = ValueReader(root: dir)
      try (paidHeader + paidCall(1, plan: "plus", response: modern)).write(to: paidRecord.url)
      let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
      let old = try XCTUnwrap(usage.quota)
      let later = Date(timeIntervalSince1970: 1800000100)
      XCTAssertTrue(old.isStale(at: later))
      XCTAssertTrue(old.currentWindows(for: .openAI, at: later).isEmpty)
      let result = try XCTUnwrap(prices.read(paidRecord, usage: usage, at: later))
      XCTAssertEqual(result.turn, 0.46)
      XCTAssertEqual(result.sessionEstimate, 0.46)
      XCTAssertNil(result.partialSession)
      let bytes = prices.bytesRead
      var other = usage
      other.quota = nil
      XCTAssertNil(prices.read(paidRecord, usage: other, at: later))
      other.quota = Quota(snapshot(later, plan: "free"))
      XCTAssertNil(prices.read(paidRecord, usage: other, at: later))
      other = usage
      other.source = .external("Proxy")
      XCTAssertNil(prices.read(paidRecord, usage: other, at: later))
      XCTAssertEqual(prices.bytesRead, bytes)
    }
  }

  func testVerifiedSubtotalAcrossUnpricedCall() throws {
    for modern in [false, true] {
      let prices = ValueReader(root: dir)
      let missing = paidCall(2, plan: "unknown", response: modern)
      let rows = paidHeader + paidCall(1, plan: "plus", response: modern)
        + missing + paidCall(3, plan: "pro", response: modern)
      try rows.write(to: paidRecord.url)
      let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
      let now = Date(timeIntervalSince1970: 1800000100)
      let value = try XCTUnwrap(prices.read(paidRecord, usage: usage, at: now))
      XCTAssertNil(value.session)
      XCTAssertEqual(value.sessionEstimate, 0.92)
      XCTAssertEqual(value.partialSession, 0.92)
      XCTAssertEqual(value.turn, 0.46)
      XCTAssertEqual(value.last, 0.46)
      let bytes = prices.bytesRead
      XCTAssertEqual(prices.read(paidRecord, usage: usage, at: now), value)
      XCTAssertEqual(prices.bytesRead, bytes)
    }
  }

  func testMissingModelNeedsMatchingTurnContext() throws {
    let rows = String(decoding: paidCall(1, plan: "plus", response: true), as: UTF8.self)
      .replacingOccurrences(of: #""model":"gpt-6.3-astra","usage""#, with: #""usage""#)
    for context in ["t1","other"] {
      let edited = rows.replacingOccurrences(of: #""model":"gpt-6.3-astra","turn_id":"t1""#,
        with: #""model":"gpt-6.3-astra","turn_id":"\#(context)""#)
      XCTAssertEqual(edited != rows, context != "t1")
      try (paidHeader + Data(edited.utf8)).write(to: paidRecord.url)
      let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
      let prices = ValueReader(root: dir)
      let value = try XCTUnwrap(prices.read(paidRecord, usage: usage, at: Date(timeIntervalSince1970: 1800000000)))
      XCTAssertEqual(value.session, context == "t1" ? 0.46 : nil)
      XCTAssertEqual(value.turn, context == "t1" ? 0.46 : nil)
    }
  }

  func testCompactionNeedsAdjacentSameTurnPaidConfirmation() throws {
    let first = String(decoding: paidCall(1, plan: "free", response: true, compact: true), as: UTF8.self)
    let range = try XCTUnwrap(first.range(of: #""rate_limits":.*?,"info":"#, options: .regularExpression))
    let missing = first.replacingCharacters(in: range, with: #""rate_limits":null,"info":"#)
    let second = String(decoding: paidCall(2, plan: "plus", response: true), as: UTF8.self)
    let same = second.split(separator: "\n").dropFirst(2).joined(separator: "\n")
      .replacingOccurrences(of: #""turn_id":"t2""#, with: #""turn_id":"t1""#)
      .replacingOccurrences(of: #""turn_token_usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}"#,
        with: #""turn_token_usage":{"input_tokens":200000,"cached_input_tokens":100000,"output_tokens":2000}"#) + "\n"
    for (start, end, full) in [(missing, same, true), (first, same, false), (missing, second, false)] {
      try (paidHeader + Data((start + end).utf8)).write(to: paidRecord.url)
      let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
      let value = try XCTUnwrap(ValueReader(root: dir).read(paidRecord, usage: usage,
        at: Date(timeIntervalSince1970: 1800000000)))
      XCTAssertEqual(value.sessionEstimate, full ? 0.92 : 0.46)
      XCTAssertEqual(value.partialSession, full ? nil : 0.46)
    }
  }

  func testMidTurnLedgerDoesNotQuoteEntireTurn() throws {
    let rows = String(decoding: paidCall(2, plan: "plus", response: true), as: UTF8.self)
    let line = try XCTUnwrap(rows.split(separator: "\n").first { $0.contains("token_usage_record") })
    let changed = line.replacingOccurrences(of: #""turn_token_usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}"#,
      with: #""turn_token_usage":{"input_tokens":200000,"cached_input_tokens":100000,"output_tokens":2000}"#)
    let sample = try XCTUnwrap(ResponseUsage.read(Data(changed.utf8)))
    XCTAssertNotEqual(sample.turn, sample.call)
    var u = try XCTUnwrap(Usage(event()))
    u.response = sample
    u.turnID = sample.turnID
    u.turn = sample.turn
    u.last = sample.call
    var prices = ResponsePrices()
    prices.consume(sample, provider: "openai")
    let result = try XCTUnwrap(prices.result(u))
    XCTAssertNil(result.turn)
    XCTAssertEqual(result.last, 0.46)
    XCTAssertEqual(result.partialSession, 0.46)
  }

  func testConflictingResponseInvalidatesModelFallback() throws {
    let first = String(decoding: paidCall(1, plan: "plus", response: true), as: UTF8.self)
      .replacingOccurrences(of: #""model":"gpt-6.3-astra","usage""#, with: #""model":"unknown","usage""#)
    let second = String(decoding: paidCall(2, plan: "plus", response: true), as: UTF8.self)
      .split(separator: "\n").dropFirst(2).joined(separator: "\n")
      .replacingOccurrences(of: #""turn_id":"t2""#, with: #""turn_id":"t1""#)
      .replacingOccurrences(of: #""model":"gpt-6.3-astra","usage""#, with: #""usage""#)
      .replacingOccurrences(of: #""turn_token_usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}"#,
        with: #""turn_token_usage":{"input_tokens":200000,"cached_input_tokens":100000,"output_tokens":2000}"#)
    try (paidHeader + Data((first + second + "\n").utf8)).write(to: paidRecord.url)
    let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
    XCTAssertEqual(usage.response?.response, "r2")
    let result = try XCTUnwrap(ValueReader(root: dir).read(paidRecord, usage: usage,
      at: Date(timeIntervalSince1970: 1800000000)))
    XCTAssertNil(result.sessionEstimate)
    XCTAssertNil(result.last)
  }

  func testDelayedSubscriptionConfirmation() throws {
    let reader = UsageReader()
    let prices = ValueReader(root: dir)
    let call = paidCall(2, plan: "plus", response: true)
    let split = try XCTUnwrap(call.dropLast().lastIndex(of: 10)) + 1
    let initial = paidHeader + paidCall(1, plan: "plus", response: true) + call.prefix(split)
    try initial.write(to: paidRecord.url)
    let pending = try XCTUnwrap(reader.read(paidRecord.url))
    let now = try XCTUnwrap(pending.quota?.timestamp)
    XCTAssertNil(prices.read(paidRecord, usage: pending, at: now)?.turn)
    let file = try FileHandle(forWritingTo: paidRecord.url)
    try file.seekToEnd()
    try file.write(contentsOf: call.suffix(from: split))
    try file.close()
    let confirmed = try XCTUnwrap(reader.read(paidRecord.url))
    XCTAssertEqual(confirmed.total.minus(pending.total), confirmed.last)
    XCTAssertNotEqual(pending.quota, confirmed.quota)
    XCTAssertEqual(prices.read(paidRecord, usage: confirmed, at: now)?.turn, 0.46)
  }

  func testSubscriptionCompactionAndWarmRead() throws {
    let prices = ValueReader(root: dir)
    try (paidHeader + paidCall(1, plan: "plus", response: true)
      + paidCall(2, plan: "plus", response: true, compact: true)).write(to: paidRecord.url)
    let usage = try XCTUnwrap(UsageReader().read(paidRecord.url))
    let now = try XCTUnwrap(usage.quota?.timestamp)
    let result = try XCTUnwrap(prices.read(paidRecord, usage: usage, at: now))
    XCTAssertEqual(result.session, 0.92)
    XCTAssertEqual(result.turn, 0.46)
    let bytes = prices.bytesRead
    XCTAssertEqual(prices.read(paidRecord, usage: usage, at: now), result)
    XCTAssertEqual(bytes, prices.bytesRead)
  }
}
