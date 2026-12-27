import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testCompactAndReorderedEventsAcrossChunks() throws {
    let header = #"{"timestamp":"2026-01-01T00:00:00Z","ordinal":27,"type":"event_msg","#
    let start = Data((header + #""payload":{"type":"task_started","turn_id":"abc"}}"# + "\n").utf8)
    let call = Data(header.utf8) + event().dropFirst()
    let reordered = Data(
      (#"{"ordinal":1, "payload":{"type":"task_complete","turn_id":"abc"},"type":"event_msg"}"# + "\n").utf8)
    let unrelated = Data(
      (#"{"type":"response_item","payload":{"type":"message","text":"token_count"}}"# + "\n").utf8)
    XCTAssertFalse(unrelated.mayAffectUsage)
    XCTAssertTrue(call.mayAffectUsage)
    XCTAssertTrue(reordered.mayAffectUsage)
    try (start + unrelated + call + reordered).write(to: log)
    for chunk in [1, 7, 64, 32768] {
      let reader = UsageReader(chunk: chunk)
      let usage = try XCTUnwrap(reader.read(log))
      XCTAssertEqual(usage.turnID, "abc")
      XCTAssertEqual(usage.turnCalls, 1)
      XCTAssertEqual(usage.total.input, 12)
      XCTAssertFalse(reader.active(at: Date()))
    }
  }

  func testOptionalMetadataCannotInvalidateCounters() throws {
    let raw = String(decoding: event(), as: UTF8.self)
      .replacingOccurrences(
        of: #""model_context_window":12"#, with: #""model_context_window":"unknown""#
      )
      .replacingOccurrences(of: #""type":"token_count""#, with: #""type":"token_count","model":{}"#)
    let sample = try XCTUnwrap(Usage(Data(raw.utf8)))
    XCTAssertEqual(sample.total.input, 12)
    XCTAssertNil(sample.context)
  }

  func testColdRouteTailAndIncompleteSwitch() throws {
    let r = Routes()
    let marker = "received browser sidebar owner sync ownerRoutePath="
    let filler = String(repeating: "ordinary log line\n", count: 5000)
    let current = marker + "/local/" + id + "\n"
    try Data((current + filler).utf8).write(to: log)
    r.consume(log)
    XCTAssertEqual(r.selected, id)
    let fresh = Routes()
    try append(Data((marker + "/settings\n" + current + marker + "/other").utf8))
    fresh.consume(log)
    XCTAssertEqual(fresh.selected, id)
    try append(Data([10]))
    fresh.consume(log)
    XCTAssertNil(fresh.selected)
    let latest = Routes()
    latest.consume(log)
    XCTAssertNil(latest.selected)
  }
}

extension CoreTests {
  func testRouteBootstrapPreservesLiveCursorAndHonorsNonChat() throws {
    let marker = "received browser sidebar owner sync ownerRoutePath="
    let older = dir.appendingPathComponent("old.log")
    try Data((marker + "/local/" + id + "\n").utf8).write(to: older)
    try Data(("irrelevant\n" + marker + "/settings").utf8).write(to: log)
    let r = Routes()
    r.bootstrap([older, log])
    XCTAssertEqual(r.selected, id)
    XCTAssertEqual(r.file, log)
    try append(Data([10]))
    r.consume(log)
    XCTAssertNil(r.selected)
    let cold = Routes()
    cold.bootstrap([older, log])
    XCTAssertNil(cold.selected)
    XCTAssertEqual(cold.file, log)
  }

  func testRouteMarkerSpanningReadBlocksAndAppends() throws {
    let marker = "received browser sidebar owner sync ownerRoutePath="
    let filler = String(repeating: "x\n", count: 32762)
    try Data((filler + marker + "/local/" + id + "\n" + filler + "received browser").utf8)
      .write(to: log)
    let r = Routes()
    r.consume(log)
    XCTAssertEqual(r.selected, id)
    try append(Data(" sidebar owner sync ownerRoutePath=/settings\n".utf8))
    r.consume(log)
    XCTAssertNil(r.selected)
  }
}
