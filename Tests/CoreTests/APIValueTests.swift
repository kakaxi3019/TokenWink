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
    XCTAssertEqual(APIValue(session: 120).comparison(plan: "Pro 100"), "本会话 ≈ 1.20 倍美区月费")
    XCTAssertNil(APIValue(session: 10).comparison(plan: "Free"))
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
    let reader = ValueReader()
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
    XCTAssertEqual(try XCTUnwrap(result.session), 0.575, accuracy: 1e-9)
    XCTAssertEqual(ValueReader().read(log, usage: b), result)
  }

  func testUnpricedHistoryDoesNotLeakIntoNewTurn() throws {
    let first = pricedTurn("gpt-6.3-astra", provider: "proxy", index: 1)
    try (first + pricedTurn("gpt-6.3-astra", index: 2)).write(to: log)
    let result = try XCTUnwrap(
      ValueReader().read(log, usage: try XCTUnwrap(UsageReader().read(log))))
    XCTAssertNil(result.session)
    XCTAssertEqual(result.turn, 0.46)
    try pricedTurn("gpt-6.3-astra", index: 3).write(to: log)
    XCTAssertNil(ValueReader().read(log, usage: try XCTUnwrap(UsageReader().read(log)))?.session)
  }
}
