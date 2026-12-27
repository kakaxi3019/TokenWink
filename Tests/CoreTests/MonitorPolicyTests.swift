import Foundation
import XCTest
@testable import Core

final class MonitorPolicyTests: XCTestCase {
  func testRecoveryShowsOnlyRemainingRowsAndNeverHidesRunningChats() {
    let recent = (1...12).map { Record(id: String($0), url: URL(fileURLWithPath: "/test/\($0)")) }
    let live = RunningChat(summary: "Running", clock: nil)
    let many = Dictionary(uniqueKeysWithValues: recent.prefix(8).map { ($0.url, live) })
    for waiting in [Waiting.working, .firstCall, .openChat] {
      let normal = ChatChoices(recent, current: "12", running: [:], quiet: [recent[9].url], waiting: waiting)
      XCTAssertEqual(normal.visible.map(\.id), ["12", "10", "1", "2", "3", "4"])
      XCTAssertTrue(normal.more.isEmpty)
    }
    for waiting in [Waiting.unconfirmed, .identifying, .lostPin, .unavailable] {
      let choices = ChatChoices(recent, current: nil, running: [:], quiet: [], waiting: waiting)
      XCTAssertEqual(choices.visible.count, 6)
      XCTAssertEqual(choices.more.first?.id, "7")
      XCTAssertEqual(choices.visible + choices.more, recent)
      let busy = ChatChoices(recent, current: nil, running: many, quiet: [], waiting: waiting)
      XCTAssertEqual(busy.visible.count, 8)
      XCTAssertEqual(busy.visible + busy.more, recent)
      let short = ChatChoices(Array(recent.prefix(5)), current: nil, running: [:], quiet: [], waiting: waiting)
      XCTAssertTrue(short.more.isEmpty)
    }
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
