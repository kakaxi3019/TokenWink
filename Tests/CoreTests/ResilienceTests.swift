import Foundation
import SQLite3
import XCTest

@testable import Core

extension CoreTests {
  func testCatalogIsolatesSamePlanAcrossAccounts() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let now = Date()
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_1.sqlite").path, &db), SQLITE_OK)
    XCTAssertEqual(
      sqlite3_exec(
        db,
        "CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER,model_provider TEXT,creator_account_id TEXT,creator_user_id TEXT)",
        nil, nil, nil), SQLITE_OK)
    for name in ["A", "B"] {
      let file = folder.appendingPathComponent(name + ".jsonl")
      try JSONSerialization.data(withJSONObject: snapshot(now, used: 99)).write(to: file)
      XCTAssertEqual(
        sqlite3_exec(
          db,
          "INSERT INTO threads VALUES ('\(name)','\(file.path)',0,1,'openai','account-\(name)','user')",
          nil, nil, nil), SQLITE_OK)
    }
    let catalog = Catalog(home: dir)
    let a = try XCTUnwrap(catalog.lookup("A"))
    XCTAssertNotNil(a.owner)
    let sample = Quota(snapshot(now.addingTimeInterval(-20), used: 20))
    let q = QuotaFeed().latest(catalog.recent, current: a.url, sample: sample, now: now)
    XCTAssertEqual(q?.primary?.left, 80)
    XCTAssertNil(Guidance(context: nil, quota: q, source: .openAI, now: now).message)
  }

  func testQuotaIdentityAndCacheInvalidation() throws {
    let now = Date()
    let q = try XCTUnwrap(Quota(snapshot(now.addingTimeInterval(-10), used: 20)))
    try JSONSerialization.data(withJSONObject: snapshot(now, used: 99)).write(to: log)
    let feed = QuotaFeed()
    var a = Record(
      id: "A", url: dir.appendingPathComponent("a"), source: .openAI,
      owner: Owner("account", "user"))
    var b = Record(id: "B", url: log, source: .openAI, owner: Owner("other", "user"))
    func left() -> Double? {
      feed.latest([a, b], current: a.url, sample: q, now: now)?.primary?.left
    }
    XCTAssertEqual(left(), 80)
    b.owner = Owner("account", "other")
    XCTAssertEqual(left(), 80)
    b.owner = a.owner
    XCTAssertEqual(
      feed.latest([a, b], current: a.url, sample: q, now: now.addingTimeInterval(16))?.primary?
        .left, 1)
    a.owner = Owner("different", "user")
    XCTAssertEqual(left(), 80)
    a.owner = nil
    b.owner = nil
    XCTAssertEqual(left(), 80)
    XCTAssertNil(Owner("", "user"))
  }

  func testDeepLookupYieldsAndCanBeCancelled() throws {
    let reader = UsageReader()
    try (event() + Data(repeating: 65, count: 3 * 1024 * 1024)).write(to: log)
    XCTAssertNil(reader.read(log))
    XCTAssertEqual(reader.deferredURL, log)
    XCTAssertEqual(reader.bytesRead, 2 * 1024 * 1024)
    XCTAssertNil(reader.read(log, cancelled: { true }))
    XCTAssertNil(reader.read(log))
    XCTAssertEqual(reader.read(log)?.total.input, 12)
    XCTAssertNil(reader.deferredURL)
    let bytes = reader.bytesRead
    _ = reader.read(log)
    XCTAssertEqual(bytes, reader.bytesRead)
  }

  func testOverflowKeepsScopeWarningsAndSelectedCountersFirst() {
    let fields: [Metric?] = [nil, .membership, nil, .model, .input, .output, .context, .contextPercent, .quota]
    let order = StripLayout.compactOrder(fields, contextWarning: true, quotaWarning: true)
    XCTAssertEqual(order, [0, 2, 7, 8, 4, 5, 1, 3, 6])
    let custom: [Metric?] = [.rate, .model, .context, .output]
    XCTAssertEqual(StripLayout.compactOrder(custom, contextWarning: true, quotaWarning: false), [2, 3, 0, 1])
  }

  func testLayoutBalancesOrphanedLastField() {
    let layout = StripLayout(widths: [100, 100, 100, 100], gap: 12, limit: 340, more: 26)
    XCTAssertEqual(layout.wrap, 2)
    XCTAssertEqual(layout.visible, 4)
  }
  func testLayoutKeepsNearbyCacheFieldsTogether() {
    let layout = StripLayout(widths: [90, 90, 50, 70, 70, 70], gap: 12, limit: 330, more: 26) {
      $0 == 2
    }
    XCTAssertEqual(layout.wrap, 2)
    XCTAssertEqual(layout.visible, 6)
  }
  func testLayoutKeepsOverflowInsideSecondRow() {
    for limit in stride(from: 300, through: 850, by: 10) {
      for n in 1...18 {
        let widths = (0..<n).map { CGFloat(50 + ($0 * 17) % 126) }
        let layout = StripLayout(widths: widths, gap: 16, limit: CGFloat(limit), more: 26)
        var visible = Array(widths.prefix(layout.visible))
        if layout.visible < n { visible.append(26) }
        let split = layout.wrap ?? visible.count
        for row in [visible.prefix(split), visible.dropFirst(split)] {
          XCTAssertLessThanOrEqual(
            row.reduce(0, +) + CGFloat(max(0, row.count - 1) * 16), CGFloat(limit))
        }
      }
    }
  }
}
