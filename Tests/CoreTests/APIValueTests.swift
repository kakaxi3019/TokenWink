import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testStandardPricesAndThreshold() throws {
    for (input, expected) in [(272000, 1.836), (272001, 3.652016)] {
      let counts = try XCTUnwrap(
        Counts(["input_tokens": input, "cached_input_tokens": 50000, "output_tokens": 1000]))
      XCTAssertEqual(
        try XCTUnwrap(APIValue.price(counts, model: "gpt-6.3-astra")), expected, accuracy: 1e-9)
      XCTAssertNil(APIValue.price(counts, model: "gpt-unknown"))
    }
    XCTAssertEqual(APIValue.dollars(0.003), "<$0.01")
  }

  private func pricedTurn(_ model: String, provider: String = "openai", index: Int) -> Data {
    Data(
      """
      {"type":"event_msg","payload":{"type":"task_started"}}
      {"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"\(model)","model_provider_id":"\(provider)"}}}
      {"type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(index*100000),"cached_input_tokens":\(index*50000),"output_tokens":\(index*1000)},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}}}}

      """.utf8)
  }

  func testPricesFollowModelChangesAndSkipDuplicateSnapshots() throws {
    let reader = ValueReader(root: dir)
    let usage = UsageReader()
    let first = pricedTurn("gpt-6.3-astra", index: 1)
    try first.write(to: log)
    let a = try XCTUnwrap(usage.read(log))
    XCTAssertEqual(reader.read(log, usage: a)?.session, 0.46)
    try append(first.logLines().dropLast().last! + Data([10]))
    let second = pricedTurn("gpt-6.2-sol", index: 2)
    try append(second.dropLast(15))
    XCTAssertEqual(reader.read(log, usage: try XCTUnwrap(usage.read(log)))?.session, 0.46)
    try append(second.suffix(15))
    let b = try XCTUnwrap(usage.read(log))
    let result = try XCTUnwrap(reader.read(log, usage: b))
    XCTAssertEqual(result.turn, 0.115)
    XCTAssertEqual(result.sessionCalls, 2)
    XCTAssertEqual(try XCTUnwrap(result.session), 0.575, accuracy: 1e-9)
    XCTAssertEqual(ValueReader(root: dir).read(log, usage: b), result)
  }

  func testPressureTrimRetainsSelectedCursorAndRebuildsOtherPrices() throws {
    let reader = ValueReader(root: dir)
    let second = dir.appendingPathComponent("other.jsonl")
    try pricedTurn("gpt-6.3-astra", index: 1).write(to: log)
    try pricedTurn("gpt-6.2-sol", index: 1).write(to: second)
    let a = try XCTUnwrap(UsageReader().read(log))
    let b = try XCTUnwrap(UsageReader().read(second))
    let priceA = try XCTUnwrap(reader.read(log, usage: a))
    let priceB = try XCTUnwrap(reader.read(second, usage: b))
    let bytes = reader.bytesRead
    reader.trimCache(keeping: log)
    XCTAssertEqual(reader.read(log, usage: a), priceA)
    XCTAssertEqual(reader.bytesRead, bytes)
    XCTAssertEqual(reader.read(second, usage: b), priceB)
    XCTAssertGreaterThan(reader.bytesRead, bytes)
  }

  func testUnpricedHistoryDoesNotLeakIntoNewTurn() throws {
    let first = pricedTurn("gpt-6.3-astra", provider: "proxy", index: 1)
    try (first + pricedTurn("gpt-6.3-astra", index: 2)).write(to: log)
    let result = try XCTUnwrap(
      ValueReader(root: dir).read(log, usage: try XCTUnwrap(UsageReader().read(log))))
    XCTAssertNil(result.session)
    XCTAssertEqual(result.turn, 0.46)
    try pricedTurn("gpt-6.3-astra", index: 3).write(to: log)
    XCTAssertNil(ValueReader(root: dir).read(log, usage: try XCTUnwrap(UsageReader().read(log)))?.session)
  }
  private func segment(_ suffix: String = "") -> URL {
    dir.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + suffix + ".jsonl")
  }
  private func header(_ parent: String? = nil, bytes: Int = 0) -> Data {
    var meta: [String: Any] = ["id": id, "model_provider": "openai"]
    if let parent { meta["history_base"] = ["thread_id": parent, "end_byte_offset": bytes] }
    return try! JSONSerialization.data(withJSONObject: ["type": "session_meta", "payload": meta])
      + Data([10])
  }

  func testHistoryUsesOnlyLinkedBytesAndExactModels() throws {
    let first = header() + pricedTurn("gpt-6.3-astra", index: 1)
    let mid = UUID().uuidString
    let second = header(id, bytes: first.count) + pricedTurn("gpt-6.2-sol", index: 2)
    let final = segment("_" + UUID().uuidString)
    try (first + pricedTurn("gpt-6.3-astra", index: 2)).write(to: segment())
    try second.write(to: segment("_" + mid))
    try (header(mid, bytes: second.count) + pricedTurn("gpt-6.3-astra", index: 3)).write(to: final)
    let u = try XCTUnwrap(UsageReader().read(final))
    let v = try XCTUnwrap(ValueReader(root: dir).read(final, usage: u))
    XCTAssertEqual(v.sessionCalls, 3)
    XCTAssertEqual(try XCTUnwrap(v.session), 1.035, accuracy: 1e-8)
    XCTAssertEqual(v.turn, 0.46)
  }

  func testMissingCyclicAndShortHistoryStayUnpriced() throws {
    let child = UUID().uuidString
    let current = segment("_" + child)
    let first = header() + pricedTurn("gpt-6.3-astra", index: 1)
    try first.write(to: segment())
    for (parent, limit) in [
      (id, first.count + 2), (child, first.count), (UUID().uuidString, first.count),
      (id, first.count - 1),
    ] {
      try
        (header(parent, bytes: limit) + pricedTurn("gpt-6.3-astra", index: 2)
        + pricedTurn("gpt-6.3-astra", index: 3)).write(to: current)
      let u = try XCTUnwrap(UsageReader().read(current))
      let result = try XCTUnwrap(ValueReader(root: dir).read(current, usage: u))
      XCTAssertNil(result.session)
      XCTAssertEqual(result.turn, 0.46)
    }
  }

  func testPriceCacheSwitchAppendAndReplace() throws {
    let r = ValueReader(root: dir)
    let a = pricedTurn("gpt-6.3-astra", index: 1)
    let other = segment()
    try a.write(to: log)
    try a.write(to: other)
    let usage = try XCTUnwrap(UsageReader().read(log))
    for url in [log, other, log] { XCTAssertEqual(r.read(url, usage: usage)?.session, 0.46) }
    for _ in 0..<100 { _ = r.read(log, usage: usage) }
    XCTAssertEqual(r.bytesRead, 2 * a.count)
    let delta = pricedTurn("gpt-6.3-astra", index: 2)
    try append(delta)
    XCTAssertEqual(r.read(log, usage: try XCTUnwrap(UsageReader().read(log)))?.session, 0.92)
    XCTAssertEqual(r.bytesRead, 2 * a.count + delta.count)
    try pricedTurn("gpt-6.2-sol", index: 1).write(to: log, options: .atomic)
    XCTAssertEqual(r.read(log, usage: usage)?.session, 0.115)
  }

  func testPriceScanDoesNotNeedTimerTicks() throws {
    var large = Data(repeating: 65, count: 9 * 1024 * 1024)
    large.append(10)
    large.append(pricedTurn("gpt-6.3-astra", index: 1))
    try large.write(to: log)
    let u = try XCTUnwrap(UsageReader().read(log))
    let r = ValueReader(root: dir)
    XCTAssertNil(r.read(log, usage: u, cancelled: { true }))
    XCTAssertEqual(r.read(log, usage: u)?.session, 0.46)
  }

  private func verifiedTurn(_ model: String, index: Int) -> Data {
    let lines = pricedTurn(model, index: index).logLines()
    let counters = #"{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}"#
    return Data("""
      {"type":"event_msg","payload":{"type":"task_started","turn_id":"next"}}
      \(String(decoding: lines[1], as: UTF8.self))
      {"type":"token_usage_record","payload":{"session_id":"\(id)","thread_id":"\(id)","turn_id":"next","response_id":"r","usage":\(counters),"turn_token_usage":\(counters)}}
      \(String(decoding: lines[2], as: UTF8.self))

      """.utf8)
  }

  func testCompressedHistoryAndInvalidArchive() throws {
    let archive = segment().appendingPathExtension("zst")
    let first = header() + pricedTurn("gpt-6.3-astra", index: 1)
    let child = segment("_" + UUID().uuidString)
    try (header(id, bytes: first.count) + verifiedTurn("gpt-6.2-sol", index: 2)).write(to: child)
    let usage = try XCTUnwrap(UsageReader().read(child))
    try Data("broken".utf8).write(to: archive)
    XCTAssertNil(ValueReader(root: dir).read(child, usage: usage)?.session)
    guard
      let exe = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd"].first(
        where: FileManager.default.isExecutableFile(atPath:))
    else {
      throw XCTSkip("Optional zstd executable unavailable")
    }
    let task = Process()
    try (first + pricedTurn("gpt-6.3-astra", index: 2)).write(to: log)
    task.executableURL = URL(fileURLWithPath: exe)
    task.arguments = ["-qf", log.path, "-o", archive.path]
    try task.run()
    task.waitUntilExit()
    XCTAssertEqual(task.terminationStatus, 0)
    let v = try XCTUnwrap(ValueReader(root: dir).read(child, usage: usage))
    XCTAssertEqual(v.sessionCalls, 2)
    XCTAssertEqual(try XCTUnwrap(v.session), 0.575, accuracy: 1e-9)
    XCTAssertEqual(v.turn, 0.115)
  }
}

extension CoreTests {
  private func forkHeader(parent: String = UUID().uuidString, end: Int = 10, bytes: Int = 123) -> Data {
    Data("""
      {"type":"session_meta","payload":{"id":"\(id)","model_provider":"openai","forked_from_id":"\(UUID().uuidString)","forked_from_ordinal_exclusive":10,"history_base":{"thread_id":"\(parent)","end_ordinal_exclusive":\(end),"end_byte_offset":\(bytes)}}}

      """.utf8)
  }

  func testHeaderAndEarlyContextWithoutSettings() throws {
    let url = segment()
    var bytes = Data("""
      {"type":"session_meta","payload":{"id":"\(id)","instructions":"\(String(repeating:"a",count:560000))","model_provider":"openai"}}

      """.utf8)
    for i in 1...3 {
      bytes += Data("""
        {"type":"turn_context","payload":{"turn_id":"\(i)","model":"gpt-5.4-mini-2026-03-17"}}
        {"type":"event_msg","payload":{"type":"task_started","turn_id":"\(i == 3 ? 4 : i)"}}

        """.utf8)
      bytes += pricedTurn("unused", index: i).logLines()[2] + Data([10])
      try bytes.write(to: url)
      let usage = try XCTUnwrap(UsageReader().read(url))
      XCTAssertEqual(usage.source, .openAI)
      let costs = try XCTUnwrap(ValueReader(root: dir).read(url, usage: usage))
      XCTAssertEqual(costs.sessionCalls, i)
      if i == 3 { XCTAssertNil(costs.session) }
      else { XCTAssertEqual(try XCTUnwrap(costs.session), 0.04575 * Double(i), accuracy: 1e-9) }
    }
  }

  func testKnownSnapshotsAndNoMiniSurcharge() throws {
    let counts = try XCTUnwrap(Counts(["input_tokens": 300000, "cached_input_tokens": 0, "output_tokens": 0]))
    XCTAssertEqual(APIValue.price(counts, model: "gpt-5.4-mini"), 0.225)
    XCTAssertEqual(APIValue.price(counts, model: "gpt-5.4-2026-03-05"), 1.5)
    XCTAssertNil(APIValue.price(counts, model: "gpt-5.4-2099-03-05"))
  }

  private func context(_ model: String, padding: Int = 0) -> Data {
    Data("""
      {"type":"turn_context","payload":{"instructions":"\(String(repeating: "x", count: padding))","model":"\(model)"}}

      """.utf8)
  }

  private func sample(_ index: Int) -> Data {
    pricedTurn("unused", index: index).logLines()[2] + Data([10])
  }

  func testVerifiedContinuationRetainsModelOnlyWithinSameProviderAndTurn() throws {
    let first = header() + pricedTurn("gpt-6.3-astra", index: 1)
    try first.write(to: segment())
    let next = segment("_" + UUID().uuidString)
    let continued = header(id, bytes: first.count)
    let changed = Data(String(decoding: continued, as: UTF8.self)
      .replacingOccurrences(of: "openai", with: "proxy").utf8)
    let start = Data(#"{"type":"event_msg","payload":{"type":"task_started"}}"#.utf8) + Data([10])
    let cases: [(Data, Double?)] = [
      (continued, 0.92), (continued + start, nil), (changed, nil), (continued + continued, nil),
    ]
    for (prefix, expected) in cases {
      try (prefix + sample(2)).write(to: next)
      let usage = try XCTUnwrap(UsageReader().read(next))
      let result = try XCTUnwrap(ValueReader(root: dir).read(next, usage: usage))
      XCTAssertEqual(result.session, expected)
      XCTAssertEqual(result.sessionCalls, 2)
    }
  }

  func testEffortOnlyUpdateKeepsThirdPartyModel() throws {
    try (header() + context("deepseek-chat") + sample(1)).write(to: log)
    let reader = UsageReader()
    XCTAssertEqual(reader.read(log)?.source, .external("DeepSeek"))
    let effort = Data(
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openai","reasoning_effort":"high"}}}"#.utf8
    ) + Data([10])
    try append(startEvent + effort + sample(2))
    for r in [reader, UsageReader(chunk: 91)] {
      let u = try XCTUnwrap(r.read(log))
      XCTAssertEqual(u.source, .external("DeepSeek"))
      XCTAssertEqual(u.settings?.model, "deepseek-chat")
      XCTAssertEqual(u.settings?.effort, tr("高", "High"))
      XCTAssertEqual(u.turnCalls, 1)
      XCTAssertNil(ValueReader(root: dir).read(log, usage: u)?.session)
    }
    try append(context("gpt-5.4") + sample(3))
    XCTAssertEqual(reader.read(log)?.source, .openAI)
    XCTAssertEqual(UsageReader().read(log)?.source, .openAI)
  }

  func testProviderChangeWithoutModelDoesNotReusePricingOrIdentity() throws {
    let reader = UsageReader()
    try (header() + context("deepseek-chat")).write(to: log)
    XCTAssertNil(reader.read(log))
    try append(sample(1))
    XCTAssertEqual(reader.read(log)?.source, .external("DeepSeek"))
    let patch = Data(
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openrouter","reasoning_effort":"high"}}}"#.utf8
    ) + Data([10])
    try append(patch + sample(2))
    XCTAssertEqual(reader.read(log)?.source, .external("OpenRouter"))
    XCTAssertNil(reader.read(log)?.settings?.model)
    let switchBack = Data(
      #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openai","reasoning_effort":"low"}}}"#.utf8
    ) + Data([10])
    try append(switchBack + sample(3))
    for r in [reader, UsageReader()] {
      let u = try XCTUnwrap(r.read(log))
      XCTAssertEqual(u.source, .unknown)
      XCTAssertNil(u.settings?.model)
      XCTAssertNil(ValueReader(root: dir).read(log, usage: u)?.session)
    }
  }

  func testPayloadFirstLongContext() throws {
    let block = String(repeating: "z", count: 600000)
    let record = Data(
      #"{"payload":{"instructions":"\#(block)","model":"gpt-6.3-astra"},"type":"turn_context"}"#.utf8
    ) + Data([10])
    try (header() + record + sample(1)).write(to: log)
    let u = try XCTUnwrap(UsageReader().read(log))
    XCTAssertEqual(u.settings?.model, "GPT-6.3 Astra")
    XCTAssertEqual(ValueReader(root: dir).read(log, usage: u)?.session, 0.46)
  }

  func testLongTurnContextColdAndAppended() throws {
    let file = segment()
    let first = header() + startEvent + context("gpt-6.3-astra", padding: 600000) + sample(1)
    try first.write(to: file)
    let reader = UsageReader(), prices = ValueReader(root: dir)
    let a = try XCTUnwrap(reader.read(file))
    XCTAssertEqual(a.source, .openAI)
    XCTAssertNotNil(a.settings?.model)
    XCTAssertEqual(prices.read(file, usage: a)?.session, 0.46)
    let handle = try FileHandle(forWritingTo: file)
    try handle.seekToEnd()
    try handle.write(contentsOf: startEvent + context("deepseek-chat", padding: 700000) + sample(2))
    try handle.close()
    for r in [reader, UsageReader()] {
      let b = try XCTUnwrap(r.read(file))
      XCTAssertEqual(b.source, .external("DeepSeek"))
      XCTAssertNil(prices.read(file, usage: b)?.session)
    }
  }

  func testFallbackProviderFollowsRawModelAcrossAppends() throws {
    let file = segment()
    let r = UsageReader()
    var bytes = header()
    for (index, model) in ["gpt-6.3-astra", "deepseek-chat", "gpt-5.4"].enumerated() {
      bytes += startEvent + context(model) + sample(index + 1)
      try bytes.write(to: file)
      for reader in [r, UsageReader()] {
        let u = try XCTUnwrap(reader.read(file))
        XCTAssertEqual(u.source, index == 1 ? .external("DeepSeek") : .openAI)
      }
    }
  }

  func testUnverifiedFirstSnapshotDoesNotInheritMissingParentCall() throws {
    let file = segment()
    let meta = forkHeader()
    let first = pricedTurn("gpt-6.3-astra", index: 10)
    try (meta + first).write(to: file)
    let child = try XCTUnwrap(UsageReader().read(file))
    XCTAssertNil(child.sessionTotal)
    XCTAssertNil(child.turnCalls)
    XCTAssertNil(ValueReader(root:dir).read(file, usage:child)?.session)
    let wrong = String(decoding: verifiedTurn("gpt-6.3-astra", index: 10), as: UTF8.self)
      .replacingOccurrences(of: #""thread_id":""#, with: #""thread_id":"different-"#)
    try (meta + Data(wrong.utf8)).write(to: file)
    XCTAssertNil(UsageReader().read(file)?.sessionTotal)
    try (meta + first + pricedTurn("gpt-6.2-sol", index: 11)).write(to: file)
    let next = try XCTUnwrap(UsageReader().read(file))
    XCTAssertNil(next.sessionTotal)
    XCTAssertEqual(next.turnCalls, 1)
    XCTAssertEqual(next.turn, next.last)
  }

  func testLargeForkHeaderKeepsChildBaseline() throws {
    let url = segment()
    var data = forkHeader()
    data.insert(contentsOf: Data(repeating:32,count:300000), at:1)
    try (data + verifiedTurn("gpt-6.3-astra", index:10)).write(to:url)
    let usage = try XCTUnwrap(UsageReader().read(url))
    XCTAssertTrue(usage.isBranch)
    XCTAssertEqual(usage.sessionTotal,usage.last)
    XCTAssertEqual(ValueReader(root:dir).read(url,usage:usage)?.session,0.46)
  }

  func testForkUsesOnlyChildCallsAcrossAppendsAndColdReads() throws {
    let url = segment()
    let first = forkHeader() + verifiedTurn("gpt-6.3-astra", index: 10)
    try first.write(to: url)
    let reader = UsageReader(), prices = ValueReader(root: dir)
    let one = try XCTUnwrap(reader.read(url))
    XCTAssertTrue(one.isBranch)
    XCTAssertEqual(one.sessionTotal, one.last)
    XCTAssertEqual(one.turn, one.last)
    XCTAssertEqual(prices.read(url, usage: one)?.session, 0.46)
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: pricedTurn("gpt-6.2-sol", index: 11))
    try handle.close()
    let two = try XCTUnwrap(reader.read(url))
    XCTAssertEqual(two.sessionTotal, Counts(200000, 2000, 100000))
    XCTAssertEqual(two.turn, one.last)
    XCTAssertEqual(two.sessionTotal, UsageReader().read(url)?.sessionTotal)
    let value = try XCTUnwrap(prices.read(url, usage: two))
    XCTAssertEqual(value.sessionCalls, 2)
    XCTAssertEqual(try XCTUnwrap(value.session), 0.575, accuracy: 1e-9)
    XCTAssertEqual(value.turn, 0.115)
  }

  func testPaginatedForkStopsAtBranchBoundary() throws {
    let first = forkHeader() + verifiedTurn("gpt-6.3-astra", index: 10)
    try (first + pricedTurn("unknown", index: 11)).write(to: segment())
    let page = segment("_" + UUID().uuidString)
    try (forkHeader(parent: id, end: 20, bytes: first.count)
      + pricedTurn("gpt-6.2-sol", index: 11)).write(to: page)
    let u = try XCTUnwrap(UsageReader().read(page))
    XCTAssertEqual(u.sessionTotal?.sum, 202000)
    let v = try XCTUnwrap(ValueReader(root: dir).read(page, usage: u))
    XCTAssertEqual(v.sessionCalls, 2)
    XCTAssertEqual(try XCTUnwrap(v.session), 0.575, accuracy: 1e-9)
  }

  func testForkWithMissingPageDoesNotDisplayParentTotal() throws {
    let page = segment("_" + UUID().uuidString)
    try (forkHeader(end: 20) + pricedTurn("gpt-6.3-astra", index: 10)
      + pricedTurn("gpt-6.2-sol", index: 11)).write(to: page)
    let u = try XCTUnwrap(UsageReader().read(page))
    XCTAssertTrue(u.isBranch)
    XCTAssertNil(u.sessionTotal)
    let v = try XCTUnwrap(ValueReader(root: dir).read(page, usage: u))
    XCTAssertNil(v.session)
    XCTAssertEqual(v.turn, 0.115)
  }
}
