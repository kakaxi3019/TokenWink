import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testPlanCallLabels() throws {
    let week = try XCTUnwrap(Quota(snapshot(Date()))?.secondary)
    var usage = try XCTUnwrap(Usage(event()))
    for plan in ["Free", "Go", "Plus", "Pro 100", "Pro 200", "Pro 500"] {
      for calls in [1, 2] {
        usage.turnCalls = calls
        let text = try XCTUnwrap(Reaction.special(plan, week: week, usage: usage))
        let prefix = calls == 1 ? "1 call this turn." : "2 calls this turn."
        XCTAssertTrue(text.hasPrefix(tr("本轮 \(calls) 次调用，", prefix)), text)
      }
    }
  }

  func testHighUsageRotation() throws {
    let now = Date()
    let quota = Quota(snapshot(now, plan: "prolite"))
    var u = try XCTUnwrap(Usage(event()))
    u.turn = Counts([
      "input_tokens": 2_000_000, "cached_input_tokens": 1_990_000, "output_tokens": 1000,
    ])
    u.turnCalls = 13
    u.api = APIValue(session: 306)
    let picks = (0..<7).compactMap {
      Reaction.pick(usage: u, source: .openAI, quota: quota, now: now, visit: $0)
    }
    XCTAssertEqual(picks.first?.text, tr("这波灵感，赚麻了！", "Putting your plan to work!"))
    XCTAssertEqual(
      picks.map(\.kind), [.subscription, .weeklyQuota, .easterEgg, .cache, .tier, .calls, .volume])
    XCTAssertEqual(Set(picks.map(\.text)).count, 7)
    XCTAssertTrue(picks[3].text.contains(tr("缓存命中 99.5%", "99.5% cached")))
    XCTAssertTrue(picks[5].text.contains(tr("本轮 13 次调用", "13 calls this turn")))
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
    XCTAssertEqual(kind(.openAI, Quota(snapshot(now, plan: "free"))), .free)
    XCTAssertNil(kind(.openAI, Quota(snapshot(now.addingTimeInterval(-901)))))
    u.api = APIValue(session: 99, turn: 9)
    XCTAssertEqual(kind(.openAI, paid), .tier)
    u.api = APIValue(turn: 10)
    XCTAssertEqual(kind(.openAI, paid), .subscription)
    u.api = nil
    u.turnCalls = 1
    XCTAssertEqual(kind(.openAI, paid), .tier)
    u.turnCalls = 10
    XCTAssertEqual(kind(.external("DeepSeek"), nil), .calls)
  }

  func testFreeReactionsRequireConfirmedPlan() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event()))
    u.turnCalls = 6
    let q = Quota(snapshot(now, plan: "free"))
    let lines = (0..<5).compactMap {
      Reaction.pick(usage: u, source: .openAI, quota: q, now: now, visit: $0)?.text
    }
    XCTAssertEqual(Set(lines).count, 5)
    XCTAssertEqual(
      Reaction.pick(
        usage: u, source: .openAI, quota: q, now: now.addingTimeInterval(901), visit: 0)?.kind,
      .flow)
    XCTAssertEqual(
      Reaction.pick(usage: u, source: .unknown, quota: q, now: now, visit: 0)?.kind, .flow)
    XCTAssertEqual(
      Reaction.pick(usage: u, source: .external("Ollama"), quota: q, now: now, visit: 0)?.kind,
      .local)
    XCTAssertEqual(
      Reaction.pick(usage: u, source: .external("DeepSeek"), quota: q, now: now, visit: 0)?.kind,
      .custom)
  }

  func testLongReplyAndContextLimit() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event()))
    u.turnCalls = 1
    u.turn = Counts(["input_tokens": 100, "cached_input_tokens": 0, "output_tokens": 2000])
    XCTAssertEqual(
      Reaction.pick(usage: u, source: .openAI, quota: nil, now: now, visit: 0)?.kind, .longReply)
    let full = try XCTUnwrap(
      Usage(
        Data(
          String(decoding: event(), as: UTF8.self).replacingOccurrences(
            of: "model_context_window\":12", with: "model_context_window\":3"
          ).utf8)))
    XCTAssertEqual(
      Reaction.pick(usage: full, source: .openAI, quota: nil, now: now, visit: 0)?.kind, .guidance)
  }

  func testTierGreetingsAndLiveStatistics() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event()))
    let greetings = ["go", "plus", "prolite", "pro", "promax"].compactMap { code in
      Reaction.pick(
        usage: u, source: .openAI, quota: Quota(snapshot(now, plan: code)), now: now, visit: 0)?
        .text
    }
    XCTAssertEqual(Set(greetings).count, 5)
    u.turnCalls = 17
    let paid = Quota(snapshot(now, plan: "promax"))
    let live = Reaction.pick(
      usage: u, source: .openAI, quota: paid, now: now, visit: 0, keeping: .calls)
    XCTAssertTrue(live?.text.contains(tr("17 次", "17 calls")) == true)
    let expired = Reaction.pick(
      usage: u, source: .openAI, quota: paid, now: now.addingTimeInterval(901), visit: 0,
      keeping: .tier)
    XCTAssertEqual(expired?.kind, .calls)
  }

  func testTurnAndSessionWording() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event(25_000_000)))
    u.turn = Counts([
      "input_tokens": 2_857_882, "cached_input_tokens": 2_838_639, "output_tokens": 10_453,
    ])
    u.turnCalls = 13
    func text(_ kind: Reaction, visit: Int = 0) -> String? {
      Reaction.pick(usage: u, source: .openAI, quota: nil, now: now, visit: visit, keeping: kind)?
        .text
    }
    XCTAssertEqual(text(.volume), tr("本轮已达 286 万 Token！", "2.86M tokens this turn!"))
    XCTAssertEqual(text(.session), tr("本会话已达 2500 万 Token！", "25.00M tokens this session!"))
    XCTAssertEqual(text(.cache), tr("缓存命中 99.3%，真给力！", "99.3% cached. Nice!"))
    for visit in [0, 4, 8] {
      XCTAssertTrue(
        text(.calls, visit: visit)?.hasPrefix(tr("本轮 13 次调用", "13 calls this turn")) == true)
    }
    u = try XCTUnwrap(Usage(event(597_482_594)))
    XCTAssertEqual(text(.session), tr("本会话已达 5.97 亿 Token！", "597.48M tokens this session!"))
  }
}
