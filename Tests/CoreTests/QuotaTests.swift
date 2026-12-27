import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func snapshot(_ date: Date, used: Double = 25, plan: String = "plus") -> [String: Any] {
    [
      "timestamp": ISO8601DateFormatter().string(from: date),
      "payload": [
        "type": "token_count",
        "rate_limits": [
          "limit_id": "codex", "plan_type": plan,
          "primary": [
            "used_percent": used, "window_minutes": 300,
            "resets_at": date.timeIntervalSince1970 + 5400,
          ],
          "secondary": [
            "window_minutes": 10080, "used_percent": 50,
            "resets_at": date.timeIntervalSince1970 + 172800,
          ],
        ],
      ],
    ]
  }
  func testQuotaExpirationAndTimeWindows() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let q = try XCTUnwrap(Quota(snapshot(now)))
    XCTAssertEqual(q.primary?.percent(at: now), "75%")
    XCTAssertEqual(q.secondary?.period, tr("7 天", "7d"))
    XCTAssertEqual(q.primary?.period, tr("5 小时", "5h"))
    XCTAssertEqual(q.primary?.countdown(at: now), tr("1时 30分", "1h 30m"))
    XCTAssertEqual(q.secondary?.countdown(at: now), tr("2天 0时", "2d 0h"))
    XCTAssertEqual(q.primary?.percent(at: now.addingTimeInterval(5400)), "—")
    XCTAssertFalse(q.isStale(at: now))
    XCTAssertTrue(q.isStale(at: now.addingTimeInterval(900)))
    XCTAssertEqual(Quota(snapshot(now, used: 110))?.primary?.left, 0)
    XCTAssertNil(Quota(snapshot(now, used: -10))?.primary)
  }
  func testDistinctEnterprisePlansDoNotShareQuota() throws {
    let now = Date()
    let active = Record(
      id: "active", url: dir.appendingPathComponent("active"), source: .openAI,
      owner: Owner("a", "u"))
    let other = Record(id: id, url: log, source: .openAI, owner: Owner("a", "u"))
    let q = try XCTUnwrap(Quota(snapshot(now.addingTimeInterval(-30), plan: "business")))
    let row = snapshot(now, used: 95, plan: "enterprise")
    try JSONSerialization.data(withJSONObject: row).write(to: log)
    XCTAssertEqual(q.plan, Quota(row)?.plan)
    XCTAssertEqual(
      QuotaFeed().latest([active, other], current: active.url, sample: q, now: now), q)
  }

  func testLatestQuotaAcrossThreads() throws {
    let now = Date()
    let q = Quota(snapshot(now.addingTimeInterval(-30)))
    let feed = QuotaFeed()
    let other = Record(id: id, url: log, source: .openAI, owner: Owner("a", "u"))
    let active = Record(
      id: "active", url: dir.appendingPathComponent("active"), source: .openAI,
      owner: Owner("a", "u"))
    try JSONSerialization.data(withJSONObject: snapshot(now, used: 80)).write(to: log)
    XCTAssertEqual(
      feed.latest([active, other], current: active.url, sample: q, now: now)?.primary?.left, 20)
    let newest = Quota(snapshot(now.addingTimeInterval(10), used: 90))
    XCTAssertEqual(
      feed.latest([active, other], current: active.url, sample: newest, now: now)?.primary?.left, 10
    )
  }
  func testClearedPeerQuotaCannotSurviveInCacheOrReappearAfterSwitching() throws {
    let now = Date()
    let owner = Owner("a", "u")
    let a = Record(id: "a", url: dir.appendingPathComponent("a"), source: .openAI, owner: owner)
    let b = Record(id: "b", url: log, source: .openAI, owner: owner)
    let sample = try XCTUnwrap(Quota(snapshot(now.addingTimeInterval(-30), used: 10)))
    let low = try JSONSerialization.data(withJSONObject: snapshot(now, used: 98)) + Data([10])
    let clear = Data(#"{"payload":{"type":"token_count","rate_limits":null}}"#.utf8) + Data([10])
    for withdrawal in [clear, event(50)] {
      let feed = QuotaFeed()
      func latest(_ f: QuotaFeed, seconds: Double) -> Quota? {
        f.latest([a, b], current: a.url, sample: sample, now: now.addingTimeInterval(seconds))
      }
      try (event() + low).write(to: log)
      XCTAssertEqual(latest(feed, seconds: 0)?.primary?.left, 2)
      try append(withdrawal)
      XCTAssertEqual(latest(QuotaFeed(), seconds: 1), sample)
      XCTAssertEqual(latest(feed, seconds: 16), sample)
      XCTAssertEqual(latest(feed, seconds: 32), sample)
      try append(low)
      XCTAssertEqual(latest(feed, seconds: 48)?.primary?.left, 2)
      try append(withdrawal)
      XCTAssertNil(feed.latest([a, b], current: b.url, sample: UsageReader().read(log)?.quota,
        now: now.addingTimeInterval(49)))
      XCTAssertEqual(latest(feed, seconds: 50), sample)
    }
  }

  func testSiblingActivityInvalidatesCachedQuotaWithoutAnotherTailRead() throws {
    let now = Date()
    let owner = Owner("a", "u")
    let a = Record(id: "a", url: dir.appendingPathComponent("a"), source: .openAI, owner: owner)
    let b = Record(id: "b", url: log, source: .openAI, owner: owner)
    let sample = try XCTUnwrap(Quota(snapshot(now.addingTimeInterval(-30), used: 10)))
    let header = Data(#"{"type":"session_meta","payload":{"model_provider":"openai"}}"#.utf8)
    let low = try JSONSerialization.data(withJSONObject: snapshot(now, used: 98)) + Data([10])
    try (header + Data([10]) + event() + low).write(to: log)
    let feed = QuotaFeed(), activity = Activity()
    let reader = activity.reader(for: log)
    XCTAssertNotNil(reader.read(log, activeAt: now)?.quota)
    XCTAssertEqual(feed.latest([a, b], current: a.url, sample: sample, activity: activity,
      now: now)?.primary?.left, 2)
    try append(event(30))
    XCTAssertNil(reader.read(log, activeAt: now)?.quota)
    let scanned = reader.bytesRead
    let result = feed.latest([a, b], current: a.url, sample: sample, activity: activity,
      now: now.addingTimeInterval(1))
    XCTAssertEqual(reader.bytesRead, scanned)
    XCTAssertEqual(result, sample)
    XCTAssertNil(Guidance(context: nil, quota: result, source: .openAI, now: now).quota)
    XCTAssertEqual(feed.latest([a, b], current: a.url, sample: sample, now: now), sample)
  }
  func testOfflineSnapshotIsHistoricalOnly() throws {
    let now = Date()
    let q = try XCTUnwrap(Quota(snapshot(now, used: 98)))
    let later = now.addingTimeInterval(901)
    XCTAssertNil(q.history(at: now))
    XCTAssertTrue(q.history(at: later)?.contains("2%") == true)
    XCTAssertFalse(q.history(at: now.addingTimeInterval(5401))!.contains("2%"))
    XCTAssertNil(q.history(at: now.addingTimeInterval(172801)))
    XCTAssertNil(q.history(at: now.addingTimeInterval(-100)))
    XCTAssertNil(Guidance(context: nil, quota: q, source: .openAI, now: later).quota)
    let feed = QuotaFeed()
    var active = Record(id: id, url: log, source: .openAI, owner: Owner("a", "u"))
    let older = Quota(snapshot(now.addingTimeInterval(-60)))
    XCTAssertEqual(feed.latest([active], current: log, sample: q, now: now), q)
    XCTAssertEqual(feed.latest([active], current: log, sample: older, now: later), q)
    active.owner = Owner("b", "u")
    XCTAssertEqual(feed.latest([active], current: log, sample: older, now: later), older)
  }
  func testQuotaOnlyUpdateDoesNotChangeTokenUsage() throws {
    let reader = UsageReader()
    try event().write(to: log)
    XCTAssertNil(reader.read(log)?.quota)
    try append(JSONSerialization.data(withJSONObject: snapshot(Date())) + Data([10]))
    let result = reader.read(log)
    XCTAssertEqual(result?.quota?.primary?.left, 75)
    XCTAssertEqual(result?.total.input, 12)
  }
}

extension CoreTests {
  func testFieldsStayOrderedAndNeverEmpty() {
    XCTAssertEqual(Metric.toggling(.quota, in: [.quota]), [.quota])
    XCTAssertEqual(Metric.toggling(.input, in: [.quota]), [.input, .quota])
    XCTAssertEqual(
      Metric.toggling(.contextPercent, in: Metric.compactSet), [.input, .hit, .output, .contextPercent])
    XCTAssertEqual(Set(Metric.allCases.map(\.rawValue)).count, 16)
  }

  func testTurnCallsAreOptionalAndPersistByName() {
    let enabled = Metric.toggling(.turnCalls, in: Metric.standard)
    XCTAssertEqual(enabled.map(\.rawValue).compactMap(Metric.init(rawValue:)), enabled)
    XCTAssertTrue(enabled.contains(.turnCalls))
    XCTAssertEqual(Metric.toggling(.turnCalls, in: enabled), Metric.standard)
  }

  func testSingleWindowWithIntegerTimestamp() throws {
    let row = Data(
      #"{"timestamp":"2026-03-01T12:00:00.123Z","payload":{"type":"token_count","rate_limits":{"primary":{"window_minutes":10080,"used_percent":12.5,"resets_at":1800000000},"secondary":null}}}"#
        .utf8)
    let q = try XCTUnwrap(
      Quota(try XCTUnwrap(JSONSerialization.jsonObject(with: row) as? [String: Any])))
    XCTAssertNil(q.secondary)
    XCTAssertEqual(q.primary?.percent(at: q.timestamp), "87.5%")
  }
}

extension CoreTests {
  func testQuotaBorderRequiresCurrentPlanAndProvider() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let q = try XCTUnwrap(Quota(snapshot(now, used: 97)))
    for source in [Source.external("Ollama"), .external("DeepSeek"), .unknown] {
      XCTAssertNil(q.activeWindows(for: source, at: now).first)
    }
    for plan in ["api", "", "unrecognized"] {
      let other = try XCTUnwrap(Quota(snapshot(now, used: 98, plan: plan)))
      XCTAssertNil(other.activeWindows(for: .openAI, at: now).first)
      XCTAssertNil(Guidance(context: nil, quota: other, source: .openAI, now: now).quota)
    }
    XCTAssertNil(q.activeWindows(for: .openAI, at: now.addingTimeInterval(900)).first)
    XCTAssertNil(q.activeWindows(for: .openAI, at: now.addingTimeInterval(-61)).first)
    XCTAssertEqual(q.activeWindows(for: .openAI, at: now).first?.left, 3)
    XCTAssertEqual(Quota(snapshot(now, used: 100))?.activeWindows(for: .openAI, at: now).first?.left, 0)
    XCTAssertEqual(Quota(snapshot(now))?.activeWindows(for: .openAI, at: now).map(\.minutes), [300, 10080])
  }

  func testBorderReevaluatesWindowsAtReset() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    var row = snapshot(now, used: 96)
    var payload = try XCTUnwrap(row["payload"] as? [String: Any])
    var limits = try XCTUnwrap(payload["rate_limits"] as? [String: Any])
    limits["primary"] = ["used_percent": 96, "window_minutes": 300,
      "resets_at": now.timeIntervalSince1970 + 10]
    limits["secondary"] = ["used_percent": 81, "window_minutes": 10080,
      "resets_at": now.timeIntervalSince1970 + 20]
    payload["rate_limits"] = limits
    row["payload"] = payload
    let q = try XCTUnwrap(Quota(row))
    XCTAssertEqual(q.activeWindows(for: .openAI, at: now).first?.left, 4)
    XCTAssertEqual(q.activeWindows(for: .openAI, at: now.addingTimeInterval(10)).first?.left, 19)
    XCTAssertNil(q.activeWindows(for: .openAI, at: now.addingTimeInterval(20)).first)
  }

  func testExplicitNullClearsPreviousPlanOnAppendAndColdRead() throws {
    let reader = UsageReader()
    let report = try JSONSerialization.data(withJSONObject: snapshot(Date(), used: 96)) + Data([10])
    try (event() + report).write(to: log)
    XCTAssertNotNil(reader.read(log)?.quota)
    try append(Data(#"{"type":"event_msg","payload":{"type":"token_count","rate_limits":null}}"#.utf8) + Data([10]))
    XCTAssertNil(reader.read(log)?.quota)
    XCTAssertNil(UsageReader().read(log)?.quota)
    try append(report)
    XCTAssertEqual(reader.read(log)?.quota?.primary?.left, 4)
    try append(event(50))
    XCTAssertNil(reader.read(log)?.quota)
    XCTAssertNil(UsageReader().read(log)?.quota)
  }
}

extension CoreTests {
  func testSingleAndReversedQuotaSlotsFollowLoggedPeriods() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    for plan in ["plus", "team", "prolite", "pro", "promax", "self_serve_business_prolite",
                 "free", "go", "enterprise", "edu"] {
      var row = snapshot(now, used: 97, plan: plan)
      var payload = try XCTUnwrap(row["payload"] as? [String: Any])
      var limits = try XCTUnwrap(payload["rate_limits"] as? [String: Any])
      let short = limits["primary"], week = limits["secondary"]
      for (a, b, expected) in [(week, short, [300, 10080]), (week, nil, [10080]),
                              (nil, week, [10080]), (short, nil, [300])] {
        limits["primary"] = a
        limits["secondary"] = b
        payload["rate_limits"] = limits
        row["payload"] = payload
        let q = try XCTUnwrap(Quota(row))
        XCTAssertEqual(q.currentWindows(for: .openAI, at: now).map(\.minutes), expected)
        XCTAssertEqual(q.activeWindows(for: .openAI, at: now).map(\.minutes), expected)
        XCTAssertTrue(q.currentWindows(for: .external("DeepSeek"), at: now).isEmpty)
        let advice = Guidance(context: nil, quota: q, source: .openAI, now: now)
        XCTAssertEqual(advice.windows.map(\.minutes), expected)
        XCTAssertEqual(advice.quota?.left, expected.contains(300) ? 3 : nil)
      }
    }
  }

  func testApiSessionCannotInheritSubscriptionFromFeed() throws {
    let now = Date()
    let rec = Record(id: id, url: log, source: .openAI, owner: Owner("a", "u"))
    let feed = QuotaFeed()
    for plan in ["plus", "api", "prolite", ""] {
      let q = Quota(snapshot(now, used: 99, plan: plan))
      let result = feed.latest([rec], current: log, sample: q, now: now)
      XCTAssertEqual(result != nil, plan == "plus" || plan == "prolite")
    }
  }
}
