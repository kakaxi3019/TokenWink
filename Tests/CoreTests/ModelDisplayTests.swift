import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testPersistentAndModelSwitch() throws {
    let reader = UsageReader(chunk: 43)
    let persistent =
      Data(
        #"{"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6.3-astra","reasoning_effort":"persistent"}}}"#
          .utf8) + Data([10])
    try (persistent + event()).write(to: log)
    XCTAssertEqual(reader.read(log)?.settings?.effort, "Persistent")
    let context =
      Data(#"{"type":"turn_context","payload":{"model":"gpt-6.1-sol","effort":"ultra"}}"#.utf8)
      + Data([10])
    try append(context)
    let fresh = try XCTUnwrap(reader.read(log)?.settings)
    XCTAssertEqual(fresh.effort, "Ultra")
    XCTAssertEqual(fresh.model, "GPT-6.1 Sol")
    XCTAssertEqual(UsageReader().read(log)?.settings, fresh)
    try append(persistent)
    XCTAssertEqual(reader.read(log)?.settings?.effort, "Persistent")
    XCTAssertEqual(UsageReader().read(log)?.settings?.effort, "Persistent")
  }

  func testEffortIsNeverDuplicated() {
    XCTAssertEqual(Metric.resolved([.model, .effort, .output]), [.model, .output])
    XCTAssertEqual(Metric.toggling(.model, in: [.effort]), [.model])
    XCTAssertEqual(Metric.toggling(.effort, in: [.model]), [.effort])
    XCTAssertEqual(Metric.resolved(Metric.pro), Metric.pro)
  }
}
