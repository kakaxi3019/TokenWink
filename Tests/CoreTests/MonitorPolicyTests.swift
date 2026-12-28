import Foundation
import XCTest
@testable import Core

final class MonitorPolicyTests: XCTestCase {
  func testSectionsKeepAllRunningAndFiveOrdinaryChats() {
    var rows = (1...16).map { Record(id: String($0), url: URL(fileURLWithPath: "/test/\($0)")) }
    rows[0].parentID = "6"
    rows[2].parentID = "6"
    rows[3].parentID = "missing"
    rows[8].parentID = "10"
    let live = RunningChat(summary: "Running", clock: nil)
    let running = Dictionary(uniqueKeysWithValues: rows.prefix(8).map { ($0.url, live) })
    let menu = ChatChoices(rows, current: "1", running: running, quiet: [])
    XCTAssertEqual(menu.active.map(\.id), ["2","4","5","6","1","3","7","8"])
    XCTAssertEqual(menu.recent.map(\.id), ["10","11","12","13","14"])
    let pinned = ChatChoices(rows, current: "9", running: running, quiet: [])
    XCTAssertEqual(pinned.recent.map(\.id), ["9","10","11","12","13","14"])
    let idle = ChatChoices(rows, current: "16", running: [:], quiet: [rows[9].url])
    XCTAssertEqual(idle.recent.map(\.id), ["16","10","2","5","6"])
    XCTAssertTrue(idle.active.isEmpty)
  }

  func testIdleSkippingNeverSkipsADueReadOrTransition() {
    var c = FollowCadence()
    func reuse(age: Double = 0.79, read: Double = 0.7, idle: Double = 10) -> Bool {
      c.reuseGeometry(at: 10, age: age, nextReadIn: read, idleSeconds: idle)
    }
    XCTAssertTrue(reuse())
    XCTAssertFalse(reuse(age: -1))
    XCTAssertFalse(reuse(age: 1.5))
    XCTAssertFalse(reuse(read: 0))
    XCTAssertFalse(reuse(idle: 0))
    XCTAssertFalse(reuse(idle: .nan))
    XCTAssertFalse(reuse(idle: .infinity))
    c.resumed(at: 9.6)
    XCTAssertFalse(reuse())
    c = FollowCadence()
    c.switched(at: 9)
    XCTAssertFalse(reuse())
    c = FollowCadence()
    c.changingSpace(at: 9.6)
    XCTAssertFalse(reuse())
    c = FollowCadence()
    c.moved(at: 9.85)
    XCTAssertFalse(reuse())
  }

  func testPowerBudgetAndWindowMotionHaveSeparateDeadlines() {
    var c = FollowCadence()
    XCTAssertEqual(c.interval(at: 1, idle: false, conserving: true), 0.4)
    XCTAssertEqual(c.interval(at: 1, idle: true, conserving: true), 1.6)
    c.moved(at: 2)
    XCTAssertEqual(c.interval(at: 2, idle: true), 0.05)
    XCTAssertEqual(c.interval(at: 2, idle: true, conserving: true), 0.08)
    XCTAssertFalse(c.probing(at: 2))
    c.moved(at: 2.15)
    XCTAssertEqual(c.interval(at: 2.30, idle: false), 0.05)
    XCTAssertEqual(c.interval(at: 2.36, idle: false), 0.4)
    c.switched(at: 3)
    XCTAssertEqual(c.interval(at: 3, idle: true, conserving: true), 0.12)
    c.changingSpace(at: 4)
    XCTAssertEqual(c.interval(at: 4, idle: true, conserving: true), 0.06)
    XCTAssertEqual(c.interval(at: 7, idle: true), 0.8)
  }
}
