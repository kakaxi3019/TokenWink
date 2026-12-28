import SQLite3
import XCTest
@testable import Core

extension CoreTests {
  func testProjectHistoryAndBusyWindow() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
    func sql(_ sql: String) { XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK) }
    sql("CREATE TABLE threads(id TEXT, rollout_path TEXT, archived INTEGER, updated_at INTEGER, thread_source TEXT, cwd TEXT, name TEXT, attached_thread_parent_id TEXT, creator_user_id TEXT)")
    sql("CREATE TABLE projects(id TEXT,name TEXT)")
    sql("CREATE TABLE project_roots(path TEXT, project_id TEXT)")
    sql("INSERT INTO projects VALUES ('p','Example')")
    sql("INSERT INTO project_roots VALUES ('/work/project','p')")
    let ids = (0..<22).map { _ in UUID().uuidString }
    let now = Date()
    for n in ids.indices {
      let file = folder.appendingPathComponent("rollout-2026-12-26T17-39-50-\(ids[n]).jsonl")
      try (n == 15 ? startEvent : event()).write(to: file)
      let time = Int(now.timeIntervalSince1970) - (n < 16 ? n : n + 400)
      let parent = n == 1 ? "'\(ids[0])'" : "NULL"
      let cwd = n == 1 || n == 17 ? "/work/other" : "/work/project"
      let kind = n == 18 ? "subagent" : n == 19 ? "guardian_review" : "user"
      let user = n == 20 ? "another" : "user"
      sql("INSERT INTO threads VALUES ('\(ids[n])','\(file.path)',\(n == 21 ? 1 : 0),\(time),'\(kind)','\(cwd)','chat \(n)',\(parent),'\(user)')")
    }
    let catalog = Catalog(home: dir)
    XCTAssertEqual(catalog.lookup(ids[0], now: now)?.id, ids[0])
    let before = catalog.recent
    XCTAssertEqual(before.count, 16)
    let running = Activity().recheck(before.map(\.url), at: Date())
    XCTAssertNotNil(running[before[15].url])
    let projects = try XCTUnwrap(catalog.projects())
    XCTAssertEqual(projects.map(\.name), ["Example","other"])
    XCTAssertEqual(projects.flatMap(\.chats).count, 18)
    XCTAssertEqual(Array(projects[0].chats.prefix(2)).map(\.id), Array(ids.prefix(2)))
    XCTAssertTrue(projects[0].chats[1].nested)
    XCTAssertEqual(projects[1].availableIDs(home: dir), [ids[17]])
    try FileManager.default.removeItem(at: before[1].url)
    XCTAssertFalse(projects[0].availableIDs(home: dir).contains(ids[1]))
    XCTAssertEqual(catalog.recent, before)
    XCTAssertEqual(catalog.lookup(ids[17])?.id, ids[17])
    _ = catalog.lookup(ids[0], now: now.addingTimeInterval(350), refreshRecent: true)
    XCTAssertEqual(catalog.recent.count, 13)
  }
}
