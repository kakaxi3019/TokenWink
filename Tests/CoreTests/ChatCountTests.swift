import SQLite3
import XCTest

@testable import Core

extension CoreTests {
  func testExportRechecksTheRouteAfterMenuOpensAndRespectsPin() throws {
    let sessions = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    let other = UUID().uuidString
    for key in [id, other] {
      try event().write(to: sessions.appendingPathComponent("rollout-2026-12-26T17-39-50-\(key).jsonl"))
    }
    let catalog = Catalog(home: dir)
    XCTAssertEqual(catalog.lookup(id)?.id, id)
    XCTAssertEqual(catalog.exportRecord(pinned: nil) { other }?.id, other)
    XCTAssertNil(catalog.exportRecord(pinned: nil) { nil })
    var routes = [id, other].makeIterator()
    XCTAssertNil(catalog.exportRecord(pinned: nil) { routes.next() })
    XCTAssertEqual(catalog.exportRecord(pinned: id) { XCTFail("Polling a pinned chat"); return other }?.id, id)
  }

  func testNewLogCanRefreshRecentChatsWithoutChangingTheSelection() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let selected = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(id).jsonl")
    let next = folder.appendingPathComponent("rollout-2026-12-26T17-39-51-\(UUID()).jsonl")
    try event().write(to: selected)
    let catalog = Catalog(home: dir)
    let now = Date()
    XCTAssertEqual(catalog.lookup(id, now: now)?.id, id)
    let started = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}"#
    try Data((started + "\n").utf8).write(to: next)
    _ = catalog.lookup(id, now: now)
    XCTAssertEqual(catalog.recent.map(\.id), [id])
    XCTAssertEqual(catalog.lookup(id, now: now, refreshRecent: true)?.id, id)
    let running = Activity().snapshot(catalog.recent.map(\.url), selected: nil,
      active: false, usage: nil, now: now, force: true)
    XCTAssertEqual(running.keys.map(\.lastPathComponent), [next.lastPathComponent])
  }

  func testAgentsDoNotDisplaceRunningChats() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
    func sql(_ text: String) {
      XCTAssertEqual(sqlite3_exec(db, text, nil, nil, nil), SQLITE_OK)
    }
    sql("CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER,thread_source TEXT,source TEXT)")
    let keys = (0..<18).map { _ in UUID().uuidString }
    for (n, key) in keys.enumerated() {
      let url = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(key).jsonl")
      let kind = n < 3 ? "user" : n == 3 ? "guardian_review" : "subagent"
      let source = n < 3 ? #""vscode""# : #"{"subagent":{}}"#
      let fork = n == 2 ? #","forked_from_id":"parent""# : ""
      let header = """
        {"type":"session_meta","payload":{"thread_source":"\(kind)","source":\(source)\(fork)}}
        {"type":"event_msg","payload":{"type":"task_started","turn_id":"a"}}

        """
      try Data(header.utf8).write(to: url)
      let field = n == 4 || n == 0 ? "NULL" : "'\(kind)'"
      sql("INSERT INTO threads VALUES ('\(key)','\(url.path)',0,\(n),\(field),'\(source)')")
    }
    func check(_ catalog: Catalog) {
      _ = catalog.lookup(keys[0])
      XCTAssertEqual(Set(catalog.recent.map(\.id)), Set(keys.prefix(3)))
      XCTAssertEqual(catalog.lookup(keys[4])?.isAgent, true)
      XCTAssertEqual(catalog.recent.filter { !$0.isAgent }.count, 3)
    }
    check(Catalog(home: dir))
    sql("ALTER TABLE threads ADD COLUMN attached_thread_parent_id TEXT")
    sql("UPDATE threads SET attached_thread_parent_id='parent' WHERE id='\(keys[1])'")
    let indexed = Catalog(home: dir)
    _ = indexed.lookup(keys[0])
    XCTAssertEqual(indexed.recent.filter(\.isAttached).map(\.id), [keys[1]])
    XCTAssertEqual(indexed.lookup(keys[1])?.parentID, "parent")
    check(indexed)
    sql("ALTER TABLE threads DROP COLUMN thread_source")
    check(Catalog(home: dir))
    sql("ALTER TABLE threads DROP COLUMN source")
    check(Catalog(home: dir))
    sql("DROP TABLE threads")
    check(Catalog(home: dir))
  }
}
