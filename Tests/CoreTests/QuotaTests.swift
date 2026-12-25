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
