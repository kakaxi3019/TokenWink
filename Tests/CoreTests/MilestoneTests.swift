import Foundation
import SQLite3
import XCTest

@testable import Core

extension CoreTests {
  private func weeklyQuota(_ now: Date, used: Double, reset: TimeInterval, plan: String = "prolite")
    -> Quota?
  {
    Quota([
      "timestamp": ISO8601DateFormatter().string(from: now),
      "payload": [
        "type": "token_count",
        "rate_limits": [
          "plan_type": plan,
          "primary": [
            "window_minutes": 10080, "used_percent": used,
            "resets_at": now.timeIntervalSince1970 + reset,
          ],
        ],
      ],
    ])
  }

  func testWeeklyFeedbackAndReset() throws {
    let now = Date()
    let weekly = weeklyQuota(now, used: 46, reset: 450000)
    let w = try XCTUnwrap(Reaction.weekly(weekly, at: now))
    XCTAssertTrue(Reaction.weeklyLines(w, at: now)[0].contains("54%"))
    let other = try XCTUnwrap(Reaction.weekly(Quota(snapshot(now)), at: now))
    XCTAssertEqual(other.minutes, 10080)
    XCTAssertEqual(other.left, 50)
    XCTAssertNil(Reaction.weekly(weekly, at: now.addingTimeInterval(901)))
    XCTAssertNil(Reaction.weekly(weeklyQuota(now, used: 99, reset: -1), at: now))
    for (used, reset, phrase) in [
      (0, 604800, tr("满格", "Full")), (2, 400000, "98%"), (25, 400000, "75%"),
      (95, 400000, tr("自己的节奏", "own pace")),
      (100, 400000, tr("珍藏", "Save")), (65, 3000, tr("刷新", "reset")),
      (80, 80000, tr("一天内", "within a day")),
    ] {
      let v = try XCTUnwrap(
        Reaction.weekly(weeklyQuota(now, used: Double(used), reset: Double(reset)), at: now))
      XCTAssertTrue(Reaction.weeklyLines(v, at: now)[0].contains(phrase))
    }
  }

  func testPlanEasterEggsAndIsolation() throws {
    let now = Date()
    var u = try XCTUnwrap(Usage(event()))
    u.turnCalls = 13
    func lines(_ q: Quota?, _ source: Source) -> [(kind: Reaction, text: String)] {
      (0..<8).compactMap { Reaction.pick(usage: u, source: source, quota: q, now: now, visit: $0) }
    }
    let plans = ["free", "go", "plus", "prolite", "pro", "promax"]
    let eggs = plans.compactMap { code in
      lines(weeklyQuota(now, used: 46, reset: 450000, plan: code), .openAI).first {
        $0.kind == .easterEgg
      }?.text
    }
    XCTAssertEqual(Set(eggs).count, 6)
    XCTAssertTrue(eggs.allSatisfy { $0.hasPrefix(tr("本轮 13 次调用，", "13 calls this turn.")) })
    let q = weeklyQuota(now, used: 46, reset: 450000)
    for source in [Source.external("DeepSeek"), .unknown] {
      XCTAssertFalse(
        lines(q, source).contains { [.easterEgg, .weeklyQuota, .tier].contains($0.kind) })
    }
    XCTAssertFalse(
      lines(weeklyQuota(now, used: 95, reset: 400000), .openAI).contains { $0.kind == .easterEgg })
  }

  func testLocalMilestonesFilterAccountsAndBackgroundThreads() throws {
    let calendar = Calendar(identifier: .gregorian)
    let now = calendar.date(from: DateComponents(year: 2026, month: 5, day: 17, hour: 12))!
    let time = Int(now.timeIntervalSince1970)
    let year = Int(calendar.date(byAdding: .year, value: -1, to: now)!.timeIntervalSince1970)
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(":memory:", &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    XCTAssertNil(Milestones.read(db, current: "a", now: now))
    let sql = """
      CREATE TABLE threads(id TEXT PRIMARY KEY,creator_account_id TEXT,creator_user_id TEXT,thread_source TEXT,attached_thread_parent_id TEXT,tokens_used INTEGER,created_at INTEGER);
      INSERT INTO threads VALUES
      ('a','x','u','user',NULL,500,\(time)),
      ('b','x','u','user',NULL,100,\(time-1)),
      ('c','x','u','user',NULL,200,\(time-86400)),
      ('d','x','u','user',NULL,300,\(time-172800)),
      ('e','x','u','user',NULL,400,\(year)),
      ('f','y','u','user',NULL,900,\(time)),
      ('g','x','v','user',NULL,900,\(time)),
      ('h','x','u','subagent',NULL,900,\(time)),
      ('i','x','u','user','a',900,\(time)),
      ('j',NULL,NULL,'user',NULL,900,\(time)),
      ('k','x','u','user',NULL,0,\(time));
      """
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    let result = try XCTUnwrap(Milestones.read(db, current: "a", now: now))
    XCTAssertEqual(
      result,
      Milestones(
        conversations: 5, creationDays: 4, consecutiveDays: 3, anniversary: 1, otherPeak: 400))
    XCTAssertTrue(
      result.messages(total: 500).contains { $0.contains(tr("新高", "new session high")) })
    XCTAssertFalse(
      result.messages(total: 400).contains { $0.contains(tr("新高", "new session high")) })
    XCTAssertNil(Milestones.read(db, current: "j", now: now))
    XCTAssertNil(Milestones.read(db, current: "h", now: now))
    XCTAssertNil(Milestones.read(db, current: "i", now: now))
    XCTAssertEqual(
      Milestones.read(db, current: "a", now: now.addingTimeInterval(86400))?.consecutiveDays, 0)
  }

  func testMilestoneRotationAndStaleSnapshots() throws {
    let now = Date()
    let q = weeklyQuota(now, used: 46, reset: 450000)
    var usage = try XCTUnwrap(Usage(event()))
    usage.api = APIValue(session: 12)
    usage.api?.sessionCalls = 128
    let session = Reaction.pick(usage: usage, source: .openAI, quota: q, now: now, visit: 2)
    XCTAssertEqual(session?.kind, .milestone)
    XCTAssertTrue(session?.text.contains(tr("会话累计 128 次调用", "128 calls this session")) == true)
    usage.api?.sessionCalls = nil
    let history = Milestones(
      conversations: 27, creationDays: 17, consecutiveDays: 0, anniversary: 0, otherPeak: 12345)
    let options = (0..<7).compactMap {
      Reaction.pick(
        usage: usage, source: .openAI, quota: q, now: now, visit: $0, milestones: history)?.text
    }
    XCTAssertTrue(options.contains { $0.contains(tr("27 段", "27 chats")) })
    XCTAssertTrue(options.contains { $0.contains(tr("17 天", "17 days")) })
    XCTAssertNil(
      Reaction.pick(
        usage: usage, source: .openAI, quota: q, now: now.addingTimeInterval(901), visit: 1,
        keeping: .weeklyQuota))
  }
}
