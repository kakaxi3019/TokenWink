import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testHighUsageRotation() throws {
    let now = Date()
    let quota = Quota(snapshot(now, plan: "prolite"))
    var u = try XCTUnwrap(Usage(event()))
    u.turn = Counts([
      "input_tokens": 2_000_000, "cached_input_tokens": 1_990_000, "output_tokens": 1000,
    ])
    u.turnCalls = 13
    u.api = APIValue(session: 306)
    let picks = (0..<6).compactMap {
      Reaction.pick(usage: u, source: .openAI, quota: quota, now: now, visit: $0)
    }
    XCTAssertEqual(picks.first?.text, "这波赚麻了！")
    XCTAssertEqual(
      picks.map(\.kind), [.subscription, .cache, .subscription, .calls, .subscription, .volume])
    XCTAssertEqual(Set(picks.map(\.text)).count, 6)
    XCTAssertEqual(
      Reaction.pick(usage: u, source: .openAI, quota: quota, now: now, visit: 0)?.text,
      picks.first?.text)
  }

  func testSubscriptionRequiresFreshPersonalPlanAndEstimate() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event()))
    u.api = APIValue(session: 100)
    let paid = Quota(snapshot(now))
    func kind(_ source: Source, _ q: Quota?) -> Reaction? {
      Reaction.pick(usage: u, source: source, quota: q, now: now, visit: 0)?.kind
    }
    XCTAssertEqual(kind(.openAI, paid), .subscription)
    XCTAssertNil(kind(.external("DeepSeek"), paid))
    XCTAssertNil(kind(.unknown, paid))
    XCTAssertNil(kind(.openAI, nil))
    XCTAssertNil(kind(.openAI, Quota(snapshot(now, plan: "free"))))
    XCTAssertNil(kind(.openAI, Quota(snapshot(now.addingTimeInterval(-901)))))
    u.api = APIValue(session: 99, turn: 9)
    XCTAssertNil(kind(.openAI, paid))
    u.api = APIValue(turn: 10)
    XCTAssertEqual(kind(.openAI, paid), .subscription)
    u.api = nil
    u.turnCalls = 1
    XCTAssertEqual(kind(.openAI, paid), .start)
    u.turnCalls = 10
    XCTAssertEqual(kind(.external("DeepSeek"), nil), .calls)
  }
}
