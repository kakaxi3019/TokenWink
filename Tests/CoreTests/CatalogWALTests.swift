import SQLite3
import XCTest

@testable import Core

extension CoreTests {
  // Use a checkpointed copy so this test never deletes sidecars from an open DB.
  private func checkpointedIndex() throws -> URL {
    let source = dir.appendingPathComponent("source.sqlite")
    let copy = dir.appendingPathComponent("state_5.sqlite")
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let target = folder.appendingPathComponent("indexed.jsonl")
    try event().write(to: target)
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(source.path, &db), SQLITE_OK)
    let sql = """
      PRAGMA journal_mode=WAL;
      CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER);
      INSERT INTO threads VALUES ('\(id)','\(target.path)',0,1);
      PRAGMA wal_checkpoint(TRUNCATE);
      """
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
    try FileManager.default.copyItem(at: source, to: copy)
    return copy
  }

  func testMissingWALFallsBackAndReturnsToLiveIndex() throws {
    let file = try checkpointedIndex()
    let folder = dir.appendingPathComponent("sessions")
    let fallback = folder.appendingPathComponent("rollout-2026-01-01T00-00-00-\(id).jsonl")
    try event().write(to: fallback)
    let catalog = Catalog(home: dir), now = Date()
    for t in [0.0, 11, 22, 33] {
      XCTAssertEqual(catalog.lookup(id, now: now.addingTimeInterval(t))?.url.lastPathComponent,
        fallback.lastPathComponent)
      XCTAssertFalse(catalog.waitingForIndex)
    }
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + "-wal"))
    let second = UUID().uuidString
    let newer = folder.appendingPathComponent("rollout-2026-01-02T00-00-00-\(second).jsonl")
    try event().write(to: newer)
    XCTAssertEqual(catalog.lookup(second, now: now.addingTimeInterval(34))?.id, second)
    XCTAssertEqual(catalog.lookup(id, now: now.addingTimeInterval(35))?.id, id)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
    let live = folder.appendingPathComponent("live.jsonl")
    try event().write(to: live)
    XCTAssertEqual(sqlite3_exec(db, "UPDATE threads SET rollout_path='\(live.path)'",
      nil, nil, nil), SQLITE_OK)
    XCTAssertEqual(catalog.lookup(id, now: now.addingTimeInterval(46))?.url.lastPathComponent,
      "live.jsonl")
  }

  func testMissingWALFindsNewSegmentAfterMidnight() throws {
    _ = try checkpointedIndex()
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 2, day: 1)))
    func createSegment(_ day: String, _ date: String, _ time: Date) throws -> URL {
      let folder = dir.appendingPathComponent("sessions/" + day)
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      let segment = folder.appendingPathComponent("rollout-\(date)T12-00-00-\(id).jsonl")
      try event().write(to: segment)
      try FileManager.default.setAttributes([.modificationDate: time], ofItemAtPath: segment.path)
      return segment
    }
    let old = try createSegment("2026/01/30", "2026-01-30", midnight.addingTimeInterval(-86400))
    let catalog = Catalog(home: dir)
    XCTAssertEqual(catalog.lookup(id, now: midnight.addingTimeInterval(-5))?.url.lastPathComponent,
      old.lastPathComponent)
    let new = try createSegment("2026/02/01", "2026-02-01", midnight.addingTimeInterval(1))
    XCTAssertEqual(catalog.lookup(id, now: midnight.addingTimeInterval(6))?.url.lastPathComponent,
      new.lastPathComponent)
  }

  func testMissingWALDoesNotHideReplacementRollbackDatabase() throws {
    let file = try checkpointedIndex()
    let catalog = Catalog(home: dir), now = Date()
    XCTAssertNil(catalog.lookup(id, now: now))
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
    XCTAssertEqual(sqlite3_exec(db, "PRAGMA journal_mode=DELETE", nil, nil, nil), SQLITE_OK)
    XCTAssertEqual(sqlite3_close(db), SQLITE_OK)
    XCTAssertFalse(FileManager.default.fileExists(atPath: file.path + "-wal"))
    XCTAssertEqual(catalog.lookup(id, now: now.addingTimeInterval(1))?.url.lastPathComponent,
      "indexed.jsonl")
  }
}
