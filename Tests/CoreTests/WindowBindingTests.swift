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
}
