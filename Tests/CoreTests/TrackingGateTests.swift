import AppKit
import XCTest
@testable import Core

final class TrackingGateTests: XCTestCase {
  func testWakeWhileLockedAndDuplicateNotifications() {
    let gate = TrackingGate()
    var transitions = [Bool]()
    gate.onChange = { [unowned gate] in transitions.append(gate.paused) }
    let events: [Notification.Name] = [
      .init("com.apple.screenIsLocked"), .init("com.apple.screenIsLocked"),
      NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
      NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification
    ]
    for name in events { gate.receive(Notification(name: name)) }
    XCTAssertEqual(transitions, [true])
    gate.receive(Notification(name: .init("com.apple.screenIsUnlocked")))
    gate.receive(Notification(name: .init("com.apple.screenIsUnlocked")))
    XCTAssertEqual(transitions, [true, false])
  }

  func testDisplayWakeDoesNotResumeAnotherUserSession() {
    let gate = TrackingGate()
    gate.receive(Notification(name: NSWorkspace.sessionDidResignActiveNotification))
    gate.receive(Notification(name: NSWorkspace.screensDidSleepNotification))
    gate.receive(Notification(name: NSWorkspace.screensDidWakeNotification))
    XCTAssertTrue(gate.paused)
    gate.receive(Notification(name: NSWorkspace.sessionDidBecomeActiveNotification))
    XCTAssertFalse(gate.paused)
  }
}
