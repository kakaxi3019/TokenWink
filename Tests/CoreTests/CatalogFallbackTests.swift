import SQLite3
import XCTest

@testable import Core

extension CoreTests {
  private func rollout(_ key: String, in folder: String, at time: Date) throws -> URL {
    let root = dir.appendingPathComponent("sessions").appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let url = root.appendingPathComponent("rollout-2026-01-01T12-00-00-\(key).jsonl")
    try event().write(to: url)
    try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: url.path)
    return url.resolvingSymlinksInPath()
  }

  func testCatalogMissReusesRecentListButEventuallyRescans() throws {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let older = UUID().uuidString, newer = UUID().uuidString
    let file = try rollout(older, in: "2025/12/01", at: now.addingTimeInterval(-1))
    _ = try rollout(newer, in: "2025/12/02", at: now)
    for corrupt in [false, true] {
      if corrupt {
        try Data(repeating: 65, count: 1024).write(to: dir.appendingPathComponent("state_5.sqlite"))
      }
      let catalog = Catalog(home: dir)
      XCTAssertNil(catalog.lookup(id, now: now))
      XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(0.5)))
      XCTAssertEqual(catalog.recent.first?.id, newer)
      // An in-place write changes the sort order without changing any directory.
      try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(1)], ofItemAtPath: file.path)
      for tick in 2...12 {
        XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(Double(tick) / 2)))
        XCTAssertEqual(catalog.recent.first?.id, newer)
      }
      XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(11)))
      XCTAssertEqual(catalog.recent.first?.id, older)
      try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-1)], ofItemAtPath: file.path)
    }
  }

  func testCatalogFallbackDetectsNewDirectoriesAndOlderSegment() throws {
    let now = try XCTUnwrap(Calendar(identifier: .gregorian).date(
      from: DateComponents(year: 2026, month: 2, day: 1, hour: 12)))
    let catalog = Catalog(home: dir)
    func selected(_ offset: Double) -> URL? {
      catalog.lookup(id, now: now.addingTimeInterval(offset))?.url.resolvingSymlinksInPath()
    }
    XCTAssertNil(selected(0))
    XCTAssertNil(selected(0.5))
    try FileManager.default.createDirectory(at: dir.appendingPathComponent("sessions/2026/02"),
      withIntermediateDirectories: true)
    let old = try rollout(id, in: "2025/12/01", at: now)
    XCTAssertEqual(selected(1), old)
    let segment = try rollout(id + "_" + UUID().uuidString, in: "2025/12/01", at: now.addingTimeInterval(2))
    XCTAssertEqual(selected(12), segment)
    let today = try rollout(id, in: "2026/02/01", at: now.addingTimeInterval(13))
    XCTAssertEqual(selected(23), today)
    try FileManager.default.removeItem(at: today)
    XCTAssertEqual(selected(34), segment)
  }

  func testCatalogFallbackSwitchAndExplicitRefreshBypassBackoff() throws {
    let now = Date()
    let other = UUID().uuidString
    _ = try rollout(other, in: "2025/01/01", at: now)
    let catalog = Catalog(home: dir)
    for offset in [0.0, 0.5] { XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(offset))) }
    XCTAssertEqual(catalog.lookup(other, now: now.addingTimeInterval(0.6))?.id, other)
    let next = try rollout(other + "_" + UUID().uuidString, in: "2025/01/02", at: now.addingTimeInterval(1))
    let selected = catalog.lookup(other, now: now.addingTimeInterval(1), refreshRecent: true)
    XCTAssertEqual(selected?.url.resolvingSymlinksInPath(), next)
  }

  func testCatalogFallbackYieldsToRecoveredIndexDuringBackoff() throws {
    let now = Date()
    let file = try rollout(UUID().uuidString, in: "2025/12/01", at: now)
    let path = dir.appendingPathComponent("state_5.sqlite")
    try Data(repeating: 65, count: 1024).write(to: path)
    let catalog = Catalog(home: dir)
    for offset in [0.0, 0.5] { XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(offset))) }
    try FileManager.default.removeItem(at: path)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(path.path, &db), SQLITE_OK)
    let sql = """
      CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER);
      INSERT INTO threads VALUES ('\(id)','\(file.path)',0,0);
      """
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    XCTAssertEqual(catalog.lookup(id, now: now.addingTimeInterval(1))?.id, id)
  }
}
