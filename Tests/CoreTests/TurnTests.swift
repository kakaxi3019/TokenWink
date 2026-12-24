import Foundation
import XCTest

@testable import Core

let startEvent = Data(#"{"payload":{"type":"task_started","turn_id":"abc"}}"#.utf8) + Data([10])

extension CoreTests {
  func testTurnStartsAtZeroAndIgnoresDuplicates() throws {
    let r = UsageReader()
    try event().write(to: log)
    XCTAssertNil(r.read(log)?.turn)
    try append(startEvent)
    XCTAssertEqual(r.read(log)?.turn?.sum, 0)
    try append(event(23) + event(23) + event(32))
    XCTAssertEqual(r.read(log)?.turn?.sum, 20)
    try append(startEvent + event(47))
    XCTAssertEqual(r.read(log)?.turn?.input, 15)
    XCTAssertEqual(UsageReader(chunk: 13).read(log), r.read(log))
    try append(event(11))
    XCTAssertNil(r.read(log)?.turn)
  }
  func testFirstTurnAndPartialStart() throws {
    let r = UsageReader()
    try (startEvent + event() + event(15)).write(to: log)
    XCTAssertEqual(r.read(log)?.turn?.input, 5)
    try append(startEvent.prefix(12))
    XCTAssertEqual(r.read(log)?.turn?.input, 5)
    try append(startEvent.dropFirst(12) + event(16))
    XCTAssertEqual(r.read(log)?.turn?.input, 1)
  }
}
