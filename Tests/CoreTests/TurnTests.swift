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

extension CoreTests {
  func testCallCountAcrossColdReadAndAppends() throws {
    let reader = UsageReader(chunk: 31)
    try (event() + startEvent + event()).write(to: log)
    XCTAssertEqual(reader.read(log)?.turnCalls, 0)
    try append(event(21) + event(21) + event(33))
    XCTAssertEqual(reader.read(log)?.turnCalls, 2)
    let before = reader.bytesRead
    for _ in 0..<100 { XCTAssertEqual(reader.read(log)?.turnCalls, 2) }
    XCTAssertEqual(reader.bytesRead, before)
    try append(event(33) + event(34).prefix(21))
    XCTAssertEqual(reader.read(log)?.turnCalls, 2)
    try append(event(34).dropFirst(21))
    XCTAssertEqual(reader.read(log)?.turnCalls, 3)
    XCTAssertEqual(UsageReader().read(log), reader.read(log))
    try append(startEvent + event(35) + startEvent + event(36))
    XCTAssertEqual(reader.read(log)?.turnCalls, 1)
    XCTAssertEqual(reader.read(log), UsageReader().read(log))
  }

  func testFirstTurnElevenCallsAndMetadataOnlyEvents() throws {
    let r = UsageReader()
    try startEvent.write(to: log)
    XCTAssertNil(r.read(log))
    for i in 1...11 {
      try append(event(12 + i))
      XCTAssertEqual(r.read(log)?.turnCalls, i)
    }
    try append(Data(#"{"payload":{"type":"token_count","info":null}}"#.utf8) + Data([10]))
    XCTAssertEqual(r.read(log)?.turnCalls, 11)
    XCTAssertEqual(UsageReader(chunk: 7).read(log), r.read(log))
    try append(startEvent)
    XCTAssertEqual(r.read(log)?.turnCalls, 0)
  }
  func testMissingBoundaryOrCounterResetDoesNotInventCalls() throws {
    try event().write(to: log)
    XCTAssertNil(UsageReader().read(log)?.turnCalls)
    try append(startEvent + event(40) + event(21))
    XCTAssertNil(UsageReader().read(log)?.turnCalls)
  }
}
