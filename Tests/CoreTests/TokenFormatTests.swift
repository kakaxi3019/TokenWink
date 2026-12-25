import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testReadableTokenAmounts() {
    let examples: [(Int, String)] = [
      (0, "0"), (999, "999"), (1000, "1,000"), (2809, "2,809"), (9999, "9,999"),
      (10000, "10K"), (16853, "16.9K"), (104_885_307, "104.89M"), (1_778_213, "1.78M"),
      (1_758_551, "1.76M"), (1_050_000, "1.05M"), (1_200_000, "1.2M"), (25_000_000, "25M"),
      (1_234_567_890, "1.23B"), (1_234_567_890_123, "1.23T"), (Int.max, "9223372.04T"),
    ]
    for (n, expected) in examples { XCTAssertEqual(compact(n), expected, "count: \(n)") }
  }

  func testDecimalRoundingAndPromotion() {
    for (threshold, before, after) in [
      (10_050, "10K", "10.1K"), (999_950, "999.9K", "1M"),
      (1_005_000, "1M", "1.01M"), (999_995_000, "999.99M", "1B"),
      (999_995_000_000, "999.99B", "1T"), (1_005_000_000_000, "1T", "1.01T"),
    ] {
      XCTAssertEqual(compact(threshold - 1), before)
      XCTAssertEqual(compact(threshold), after)
      XCTAssertEqual(compact(threshold + 1), after)
    }
  }

  func testActivityUsesAbbreviationsWithoutChangingCounters() throws {
    let counts = #"{"input_tokens":1775404,"cached_input_tokens":1758551,"output_tokens":2809}"#
    let line =
      #"{"payload":{"type":"token_count","info":{"total_token_usage":\#(counts),"last_token_usage":\#(counts)}}}"#
    try (startEvent + Data((line + "\n").utf8)).write(to: log)
    let summary = try XCTUnwrap(Activity.summary(log, now: Date())?.summary)
    XCTAssertTrue(summary.contains("1.78M"))
    let usage = try XCTUnwrap(UsageReader().read(log))
    XCTAssertEqual(usage.turn?.sum, 1_778_213)
    XCTAssertEqual(usage.turn?.missed, 16_853)
    XCTAssertEqual(usage.turnCalls, 1)
  }
}
