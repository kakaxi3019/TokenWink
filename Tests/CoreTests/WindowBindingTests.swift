import SQLite3
import XCTest
@testable import Core

final class WindowBindingTests: XCTestCase {
  private let index = URL(fileURLWithPath: "/dev/null")
  private let start = Date(timeIntervalSince1970: 1735732800)
  private let ids = (0..<4).map { _ in UUID().uuidString }
  private func window(_ n: Int, count: Int = 3) -> WindowFocus {
    let peers = (1...count).filter { $0 != n }.map { UInt32(40 + $0) }
    return WindowFocus(id: UInt32(40 + n), title: nil, copies: count, count: count, peers: peers)
  }
  private func route(_ n: Int, chat: Int? = nil) -> Data {
    Data("received browser sidebar owner sync ownerRoutePath=/local/\(ids[chat ?? n]) windowId=\(n)".utf8)
  }
  private func event(_ n: Int, _ sec: Int, focused: Bool = true) -> Data {
    Data("2025-01-01T12:00:0\(sec).000Z info [electron-message-handler] rendererWindowAppearance=primary rendererWindowFocused=\(focused) rendererWindowId=\(n) rendererWindowVisible=true".utf8)
  }
  private func change(_ id: Int, _ ms: String, _ focused: Bool) -> Data {
    let source = String(decoding: event(id, 0, focused: focused), as: UTF8.self)
    return Data(source.replacingOccurrences(of: ".000Z", with: ".\(ms)Z").utf8)
  }
  private func close(_ n: Int) -> Data {
    Data("[browser-session-registry] IAB_LIFECYCLE removed browser session window windowId=\(n)".utf8)
  }
  func testFocusAfterCaptureCannotRebindOldWindow() {
    var routes = WindowRoutes()
    routes.consume([route(1), route(2), event(1, 1)])
    XCTAssertEqual(routes.resolve(window(1), since: start, through: start+2, index: index), ids[1])
    routes.consume([event(2, 3)])
    XCTAssertEqual(routes.resolve(window(1), since: start, through: start+2, index: index), ids[1])
    XCTAssertEqual(routes.resolve(window(2), since: start+2, through: start+4, index: index), ids[2])
    XCTAssertEqual(routes.resolve(window(1), index: index), ids[1])
    routes.consume([event(2, 5)])
    XCTAssertEqual(routes.resolve(window(1), since: start+4, through: start+6, index: index), ids[1])
    XCTAssertEqual(routes.resolve(window(2), index: index), ids[2])
  }

  func testSurvivingCacheNeverStoresChatOrCounters() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    var routes = WindowRoutes()
    routes.restoreCache(file, pid: 9, launch: start)
    routes.consume([route(1), event(1, 1)])
    XCTAssertEqual(routes.resolve(window(1), since: start, index: index), ids[1])
    routes.saveIfChanged()
    XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains(ids[1]))
    var again = WindowRoutes()
    again.restoreCache(file, pid: 9, launch: start)
    XCTAssertNil(again.resolve(window(1), index: index))
    again.consume([route(1, chat: 2)])
    XCTAssertEqual(again.resolve(window(1), index: index), ids[2])
    var restarted = WindowRoutes()
    restarted.restoreCache(file, pid: 9, launch: start+1)
    restarted.consume([route(1)])
    XCTAssertNil(restarted.resolve(window(1), index: index))
    again.consume([close(1), route(1)])
    XCTAssertNil(again.resolve(window(1), index: index))
  }

  func testOnlyOneRemainingRequiresLiveEvidenceAndCompleteInventory() {
    var routes = WindowRoutes()
    routes.consume([route(0), close(0), route(1), route(2), route(3), event(1, 1), event(3, 0, focused: false)])
    XCTAssertEqual(routes.resolve(window(1), since: start, through: start+2, index: index), ids[1])
    routes.consume([event(2, 3)])
    XCTAssertEqual(routes.resolve(window(2), since: start+2, through: start+4, index: index), ids[2])
    func last(_ complete: Bool) -> String? {
      routes.resolve(window(3), since: start+4, through: start+7, index: index) {
        complete && $0 == [41,42,43]
      }
    }
    XCTAssertNil(last(true))
    routes.consume([event(3, 1, focused: false)])
    XCTAssertNil(last(true))
    routes.consume([event(3, 5, focused: false)])
    XCTAssertNil(last(false))
    XCTAssertEqual(last(true), ids[3])
    XCTAssertNil(routes.bindings[43])
    routes.consume([close(3)])
    XCTAssertNil(last(true))
  }

  func testOnlyAdjacentUniqueWindowCreationCanBind() {
    func created(_ n: Int) -> Data {
      Data("2025-01-01T12:00:00.250Z info [window-manager] window ready-to-show appearance=primary hostId=local webContentsId=88 windowId=\(n)".utf8)
    }
    var routes = WindowRoutes()
    routes.consume([created(2), route(2)])
    routes.learnNewWindow(window(2, count: 2), after: window(1, count: 1), from: start, to: start+5)
    XCTAssertNil(routes.resolve(window(2, count: 2), index: index))
    routes.learnNewWindow(window(2, count: 2), after: window(1, count: 1), from: start, to: start+0.4)
    XCTAssertEqual(routes.resolve(window(2, count: 2), index: index), ids[2])
    routes.consume([created(3), route(3)])
    routes.learnNewWindow(window(3), after: window(2, count: 2), from: start, to: start+0.4)
    XCTAssertNil(routes.resolve(window(3), index: index))
  }
}

extension WindowBindingTests {
  func testMomentaryFocusOnUnboundPeerCannotReplaceVerifiedWindow() {
    var routes = WindowRoutes()
    routes.consume([route(1), route(2), event(1, 1)])
    XCTAssertEqual(routes.resolve(window(1), since: start, through: start+2, index: index), ids[1])
    routes.consume([event(2, 3)])
    XCTAssertEqual(routes.resolve(window(1), since: start, through: start+4, index: index), ids[1])
    XCTAssertNil(routes.resolve(window(2), since: start+4, through: start+5, index: index))
    routes.consume([event(2, 6)])
    XCTAssertEqual(routes.resolve(window(2), since: start+4, through: start+7, index: index), ids[2])
  }

  func testFocusThenBlurIsIndependentOfPollBoundaries() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let log = dir.appendingPathComponent("window.log")
    let first = window(1, count: 2)
    let enter = change(2, "105", true)
    let exit = change(2, "150", false)
    for split in [false, true] {
      let r = Routes()
      try Data().write(to: log)
      let h = try FileHandle(forWritingTo: log)
      defer { try? h.close() }
      func sample(_ ms: Int, _ batch: [Data]) throws -> String? {
        for line in batch { try h.write(contentsOf: line + Data([10])) }
        r.consume(log)
        return r.resolve(first, home: dir, since: start, observedAt: start+Double(ms)/1000,
          launch: start) { _ in false }
      }
      XCTAssertNil(try sample(0, [route(1), route(2)]))
      XCTAssertNil(try sample(100, split ? [enter] : []))
      XCTAssertNil(try sample(400, split ? [exit] : [enter, exit]))
      XCTAssertEqual(try sample(800, [change(1, "500", true)]), ids[1])
    }
    var routes = WindowRoutes()
    routes.restoreSolo(first.id, since: start, through: start+1, from: [enter, exit])
    XCTAssertNil(routes.bindings[first.id])
  }

  func testColdSingleWindowRejectsClosedAndMinimizedLatestOwner() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let log = dir.appendingPathComponent("windows.log")
    let cache = dir.appendingPathComponent("windows")
    let index = dir.appendingPathComponent("session_index.jsonl")
    let rows = ids.indices.map { "{\"id\":\"\(ids[$0])\",\"thread_name\":\"Title \($0)\"}" }
    try Data(rows.joined(separator: "\n").utf8).write(to: index)
    let key = "9-\(start.timeIntervalSince1970)"
    try JSONEncoder().encode([key: [UInt32(41): 1, UInt32(42): 2]]).write(to: cache)
    for closed in [false, true] {
      let records = [route(1), route(2)] + (closed ? [close(2)] : [])
      try Data(records.flatMap { $0 + Data([10]) }).write(to: log)
      for title in [nil, "Title 1"] {
        let first = WindowFocus(id: 41, title: title, copies: 1, count: 1)
        let r = Routes(cacheURL: cache)
        r.pid = 9
        r.consume(log)
        XCTAssertEqual(r.resolve(first, home: dir, since: start, observedAt: start+1,
          launch: start) { _ in closed }, ids[1])
      }
      let noCache = Routes()
      noCache.consume(log)
      let titled = WindowFocus(id: 41, title: "Title 1", copies: 1, count: 1)
      XCTAssertEqual(noCache.resolve(titled, home: dir, since: start, observedAt: start+1,
        launch: start) { _ in closed }, ids[1])
    }
    // The close may be in a new segment with no sidebar sync of its own.
    let current = dir.appendingPathComponent("current.log")
    try (route(1) + Data([10]) + route(2) + Data([10])).write(to: log)
    try (close(2) + Data([10])).write(to: current)
    let rotated = Routes(cacheURL: cache)
    rotated.pid = 9
    XCTAssertTrue(rotated.bootstrap([log, current]))
    XCTAssertEqual(rotated.resolve(window(1, count: 1), home: dir, since: start,
      observedAt: start+1, launch: start) { _ in true }, ids[1])
    // An idle sibling's latest route may precede the recent focus history.
    var idle = route(1) + Data([10])
    idle.append(Data(repeating: 32, count: 2 * 1024 * 1024 + 500))
    idle.append(Data([10]) + route(2) + Data([10]))
    try idle.write(to: log)
    let reader = Routes()
    reader.consume(log)
    let a = WindowFocus(id: 41, title: "Title 1", copies: 1, count: 2, peers: [42])
    XCTAssertEqual(reader.resolve(a, home: dir, since: start, observedAt: start+1,
      launch: start) { _ in true }, ids[1])
  }

  func testSingleWindowFastPathChecksInventoryOnce() throws {
    let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: log) }
    try (route(1) + Data([10])).write(to: log)
    let r = Routes()
    r.consume(log)
    var checks = 0
    for n in 0..<100 {
      XCTAssertEqual(r.resolve(window(1, count: 1), home: index, since: start,
        observedAt: start+Double(n), launch: start) { seen in
          checks += 1
          return seen == [41]
        }, ids[1])
    }
    XCTAssertEqual(checks, 1)
  }

  private func makeCatalog(in dir: URL) throws -> Catalog {
    let sessions = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
    var db: OpaquePointer?
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
    defer { sqlite3_close(db) }
    var sql = "CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER);"
    for id in ids.dropFirst() {
      let url = sessions.appendingPathComponent(id + ".jsonl")
      try Data().write(to: url)
      sql += "INSERT INTO threads VALUES ('\(id)','\(url.path)',0,1);"
    }
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    return Catalog(home: dir)
  }

  func testConfirmedWindowOwnsStatsAndExportAcrossRotations() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cache = dir.appendingPathComponent("windows")
    let index = dir.appendingPathComponent("session_index.jsonl")
    let old = dir.appendingPathComponent("old.log")
    let live = dir.appendingPathComponent("new.log")
    let pairs: [UInt32: Int] = [41: 1, 42: 2]
    let data = try JSONEncoder().encode(["9-\(start.timeIntervalSince1970)": pairs])
    let catalog = try makeCatalog(in: dir)
    let first = WindowFocus(id: 41, title: "Alpha", copies: 1, count: 1)
    let newline = Data([10])
    let firstRoute = route(1) + newline
    for other in ["Alpha", "Beta"] {
      let rows = ["{\"id\":\"\(ids[1])\",\"thread_name\":\"Alpha\"}",
        "{\"id\":\"\(ids[2])\",\"thread_name\":\"\(other)\"}"]
      try Data(rows.joined(separator: "\n").utf8).write(to: index)
      for closed in [false, true] {
        let last = route(2) + newline + (closed ? close(2) + newline : Data())
        for split in 0...2 {
          try data.write(to: cache)
          let reader = Routes(cacheURL: cache)
          reader.pid = 9
          try firstRoute.write(to: old)
          try (split == 0 ? firstRoute + last : last).write(to: live)
          switch split {
          case 0: reader.bootstrap([live])
          case 1: reader.bootstrap([old, live])
          default: reader.consume(old); reader.rotate(to: live)
          }
          func active() -> String? {
            reader.resolve(first, home: dir, since: start, observedAt: start + 1,
              launch: start) { _ in closed }
          }
          XCTAssertEqual(active(), ids[1])
          var checks = 0
          XCTAssertEqual(catalog.exportRecord(pinned: nil) { checks += 1; return active() }?.id, ids[1])
          XCTAssertEqual(checks, 2)
          XCTAssertEqual(catalog.exportRecord(pinned: ids[2]) { XCTFail(); return nil }?.id, ids[2])
          // The second lookup must stop an export if the owner left the chat.
          let handle = try FileHandle(forWritingTo: live)
          try handle.seekToEnd()
          try handle.write(contentsOf: Data("received browser sidebar owner sync ownerRoutePath=/settings windowId=1\n".utf8))
          try handle.close()
          checks = 0
          XCTAssertNil(catalog.exportRecord(pinned: nil) {
            checks += 1
            if checks == 2 { reader.consume(live) }
            return active()
          })
          XCTAssertEqual(checks, 2)
          XCTAssertNil(active())
        }
      }
    }
  }

  func testTitleCannotSubstituteForMissingOrConflictingBinding() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let rows = ids.indices.map { "{\"id\":\"\(ids[$0])\",\"thread_name\":\"Title \($0)\"}" }
    try Data(rows.joined(separator: "\n").utf8).write(to: file)
    var routes = WindowRoutes()
    routes.consume([route(2), event(2, 1)])
    XCTAssertEqual(routes.resolve(window(2), since: start, index: index), ids[2])
    let stale = WindowFocus(id: 41, title: "Title 2", copies: 1, count: 1)
    XCTAssertNil(routes.resolve(stale, index: file))
    routes.consume([event(1, 2)])
    XCTAssertNil(routes.resolve(window(1), since: start, index: index))
    XCTAssertNil(routes.resolve(stale, index: file))
    routes.consume([route(1)])
    XCTAssertNil(routes.resolve(stale, index: file))
    let valid = WindowFocus(id: 41, title: "Title 1", copies: 1, count: 1)
    XCTAssertEqual(routes.resolve(valid, index: file), ids[1])
    routes.consume([close(1)])
    XCTAssertNil(routes.resolve(stale, index: file))
    XCTAssertNil(routes.resolve(valid, index: file))
  }

  func testOneVisibleUnboundWindowRejectsOnlyRouteWithSharedName() throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let rows = ids[1...2].map { "{\"id\":\"\($0)\",\"thread_name\":\"Shared\"}" }
    let focus = WindowFocus(id: 41, title: "Shared", copies: 1, count: 1)
    var cached = WindowRoutes()
    cached.consume([route(2)])
    try Data(rows[1].utf8).write(to: file)
    let stamp = try XCTUnwrap(LogFileStamp(file))
    XCTAssertEqual(cached.resolve(focus, index: file), ids[2])
    try Data(rows.joined(separator: "\n").utf8).write(to: file, options: .atomic)
    try FileManager.default.setAttributes([.modificationDate: stamp.modified], ofItemAtPath: file.path)
    XCTAssertNil(cached.resolve(focus, index: file))
    for renamed in [false, true] {
      let edits = renamed ? ["{\"id\":\"\(ids[1])\",\"thread_name\":\"Changed\"}"] : []
      try Data((rows + edits).joined(separator: "\n").utf8).write(to: file)
      var routes = WindowRoutes()
      routes.consume([route(2)])
      for _ in 0...1 {
        XCTAssertEqual(routes.resolve(focus, index: file), renamed ? ids[2] : nil)
      }
    }
  }
}
extension WindowBindingTests {
  private func assertStripAndExport(_ expected: String?, catalog: Catalog,
    file: StaticString = #filePath, line: UInt = #line, resolve: (Date) -> String?) {
    XCTAssertEqual(resolve(start), expected, file: file, line: line)
    var checks = 0
    let record = catalog.exportRecord(pinned: nil) {
      checks += 1
      return resolve(.distantFuture)
    }
    XCTAssertEqual(record?.id, expected, file: file, line: line)
    // An unresolved target must stop before the lookup and second validation.
    XCTAssertEqual(checks, expected == nil ? 1 : 2, file: file, line: line)
  }

  func testHiddenDuplicateCannotSupplyMissingRouteWithTwoVisibleWindows() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let catalog = try makeCatalog(in: dir)
    let titles = ["None", "Shared", "Beta", "Shared"]
    let rows = ids.indices.map { "{\"id\":\"\(ids[$0])\",\"thread_name\":\"\(titles[$0])\"}" }
    try Data(rows.joined(separator: "\n").utf8).write(to: dir.appendingPathComponent("session_index.jsonl"))
    let logs = (1...3).map { dir.appendingPathComponent("\($0).log") }
    for (i, log) in logs.enumerated() { try (route(i+1) + Data([10])).write(to: log) }
    let reader = Routes()
    XCTAssertTrue(reader.bootstrap(logs))
    var inventories = 0
    for (front, peer, expected) in [(1, 2, nil), (2, 1, ids[2]), (1, 2, nil)] {
      let focus = WindowFocus(id: UInt32(40 + front), title: titles[front], copies: 1,
        count: 2, peers: [UInt32(40 + peer)])
      assertStripAndExport(expected, catalog: catalog) { since in
        reader.resolve(focus, home: dir, since: since, observedAt: start+1, launch: start) { group in
          inventories += 1
          XCTAssertEqual(group, [41, 42])
          return false
        }
      }
    }
    XCTAssertEqual(inventories, 1)

    // A duplicate in the index alone is harmless with all windows accounted for.
    let complete = Routes()
    XCTAssertTrue(complete.bootstrap(Array(logs.prefix(2))))
    let first = WindowFocus(id: 41, title: titles[1], copies: 1, count: 2, peers: [42])
    assertStripAndExport(ids[1], catalog: catalog) { since in
      complete.resolve(first, home: dir, since: since, observedAt: start+1,
        launch: start) { $0 == [41, 42] }
    }
  }

  func testMinimizedPeerKeepsBindingAcrossTransientFocusAndRestart() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let catalog = try makeCatalog(in: dir)
    let cache = dir.appendingPathComponent("cache")
    let log = dir.appendingPathComponent("log")
    let pairs: [UInt32: Int] = [42: 2]
    try JSONEncoder().encode(["9-\(start.timeIntervalSince1970)": pairs]).write(to: cache)
    let reader = Routes(cacheURL: cache)
    reader.pid = 9
    try (route(1) + Data([10]) + route(2) + Data([10])).write(to: log)
    reader.consume(log)
    XCTAssertNil(reader.resolve(window(1, count: 2), home: dir, since: start,
      observedAt: start, launch: start) { _ in true })
    let handle = try FileHandle(forWritingTo: log)
    defer { try? handle.close() }
    try handle.seekToEnd()
    let first = window(1, count: 1)
    func sample(_ lines: [Data], at seconds: Double, expected: String?) throws {
      for line in lines { try handle.write(contentsOf: line + Data([10])) }
      reader.consume(log)
      assertStripAndExport(expected, catalog: catalog) { since in
        reader.resolve(first, home: dir, since: since, observedAt: start+seconds,
          launch: start) { _ in false }
      }
    }
    try sample([change(2, "105", true)], at: 0.4, expected: nil)
    try sample([change(2, "150", false), change(1, "505", true)], at: 0.8, expected: ids[1])
    let fresh = Routes(cacheURL: cache)
    fresh.pid = 9
    fresh.consume(log)
    for front in 1...2 {
      let focus = front == 1 ? first : window(2, count: 2)
      assertStripAndExport(ids[front], catalog: catalog) { since in
        fresh.resolve(focus, home: dir, since: max(since, start+1), observedAt: start+1,
          launch: start) { _ in front == 2 }
      }
    }
  }

  func testCloseInIntermediateSegmentSurvivesUnrelatedRotation() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let catalog = try makeCatalog(in: dir)
    let titles = ["None", "Alpha", "Beta", "Gamma"]
    let rows = ids.indices.map { "{\"id\":\"\(ids[$0])\",\"thread_name\":\"\(titles[$0])\"}" }
    try Data(rows.joined(separator: "\n").utf8).write(to: dir.appendingPathComponent("session_index.jsonl"))
    let logs = (1...3).map { dir.appendingPathComponent("\($0).log") }
    let nl = Data([10])
    try (route(1) + nl + route(2) + nl).write(to: logs[0])
    try (close(2) + nl).write(to: logs[1])
    try Data("more unrelated activity\n".utf8).write(to: logs[2])
    // Bootstrap visits older dates in separate batches, newest date first.
    for batches in [[Array(logs.prefix(2))], [logs], logs.reversed().map { [$0] }] {
      let reader = Routes()
      for batch in batches.dropLast() { XCTAssertFalse(reader.bootstrap(batch)) }
      XCTAssertTrue(reader.bootstrap(try XCTUnwrap(batches.last)))
      for front in [1, 2] {
        let focus = WindowFocus(id: UInt32(40 + front), title: titles[front], copies: 1, count: 1)
        assertStripAndExport(front == 1 ? ids[1] : nil, catalog: catalog) { since in
          reader.resolve(focus, home: dir, since: since, observedAt: start+1,
            launch: start) { $0 == [41] }
        }
      }
    }
  }

  func testNonChatInIntermediateSegmentBlocksOlderChatAndAllowsReturn() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let catalog = try makeCatalog(in: dir)
    let logs = (1...3).map { dir.appendingPathComponent("\($0).log") }
    try (route(1) + Data([10])).write(to: logs[0])
    try Data("received browser sidebar owner sync ownerRoutePath=/settings windowId=1\n".utf8)
      .write(to: logs[1])
    try Data("another segment\n".utf8).write(to: logs[2])
    let reader = Routes()
    XCTAssertTrue(reader.bootstrap(logs))
    func active(_ since: Date) -> String? {
      reader.resolve(window(1, count: 1), home: dir, since: since, observedAt: start+1,
        launch: start) { $0 == [41] }
    }
    assertStripAndExport(nil, catalog: catalog, resolve: active)
    let handle = try FileHandle(forWritingTo: logs[2])
    defer { try? handle.close() }
    try handle.seekToEnd()
    try handle.write(contentsOf: route(1, chat: 2) + Data([10]))
    XCTAssertTrue(reader.consume(logs[2]))
    assertStripAndExport(ids[2], catalog: catalog, resolve: active)
  }
}
