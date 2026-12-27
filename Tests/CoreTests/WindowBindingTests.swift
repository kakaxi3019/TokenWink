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
    func change(_ id: Int, _ ms: String, _ focused: Bool) -> Data {
      let source = String(decoding: event(id, 0, focused: focused), as: UTF8.self)
      return Data(source.replacingOccurrences(of: ".000Z", with: ".\(ms)Z").utf8)
    }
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
}
