import Foundation
import XCTest

@testable import Core

extension CoreTests {
  private var calendar: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(secondsFromGMT: 28800)!
    return c
  }
  private var january: Date { ISO8601DateFormatter().date(from: "2024-01-10T00:00:00Z")! }
  private func file(_ name: String = "sessions/2023/12/old.jsonl") throws -> URL {
    let f = dir.appendingPathComponent(name)
    try FileManager.default.createDirectory(
      at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
    return f
  }
  private func call(
    _ n: Int, _ timestamp: String, _ plan: String = "prolite", _ provider: String = "openai"
  ) -> Data {
    Data(
      """
      {"type":"event_msg","payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6.3-astra","model_provider_id":"\(provider)"}}}
      {"type":"event_msg","timestamp":"\(timestamp)","payload":{"type":"token_count","rate_limits":{"plan_type":"\(plan)"},"info":{"total_token_usage":{"input_tokens":\(100000*n),"cached_input_tokens":\(50000*n),"output_tokens":\(1000*n)},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":1000}}}}

      """.utf8)
  }

  func testLocalMonthBoundaryPlansAndHistoryCopies() throws {
    let reader = MonthlyReader(home: dir)
    let data =
      call(1, "2023-12-31T15:59:59Z") + call(2, "2023-12-31T16:00:00.000Z")
      + call(3, "2024-01-01T12:00:00Z", "plus")
      + call(4, "2024-01-02T12:00:00Z", "prolite", "proxy") + call(5, "2024-01-31T16:00:00Z")
    try data.write(to: file())
    try data.write(to: file("archived_sessions/copy.jsonl"))
    try call(1, "2024-01-08T00:00:00Z").write(to: file("sessions/other.jsonl"))
    let value = try XCTUnwrap(reader.read(plan: "Pro 100", now: january, calendar: calendar))
    XCTAssertEqual(value.amount, 0.92)
    XCTAssertFalse(value.partial)
    XCTAssertEqual(reader.read(plan: "Plus", now: january, calendar: calendar)?.amount, 0.46)
    XCTAssertNil(reader.read(plan: "Free", now: january, calendar: calendar))
    let february = calendar.date(byAdding: .month, value: 1, to: january)!
    XCTAssertEqual(reader.read(plan: "Pro 100", now: february, calendar: calendar)?.amount, 0.46)
  }

  func testMonthlyIncrementalReadAndReplacement() throws {
    let reader = MonthlyReader(home: dir)
    let url = try file()
    let first = call(1, "2024-01-01T00:00:00Z")
    let second = call(2, "2024-01-02T00:00:00Z")
    func read() -> MonthlyValue? { reader.read(plan: "Pro 100", now: january, calendar: calendar) }
    try first.write(to: url)
    XCTAssertEqual(read()?.amount, 0.46)
    for _ in 0..<100 { _ = read() }
    XCTAssertEqual(reader.bytesRead, first.count)
    let handle = try FileHandle(forWritingTo: url)
    try handle.seekToEnd()
    try handle.write(contentsOf: second)
    XCTAssertEqual(read()?.amount, 0.92)
    XCTAssertEqual(reader.bytesRead, first.count + second.count)
    let third = call(3, "2024-01-03T00:00:00Z", "unknown")
    try handle.write(contentsOf: third.dropLast(5))
    XCTAssertEqual(read()?.amount, 0.92)
    try handle.write(contentsOf: third.suffix(5))
    try handle.close()
    XCTAssertEqual(read()?.partial, true)
    try first.write(to: url, options: .atomic)
    XCTAssertEqual(read()?.amount, 0.46)
    try FileManager.default.removeItem(at: url)
    XCTAssertEqual(read()?.amount, 0)
  }

  func testMonthlyComparisonAndUnreadableArchive() throws {
    let reader = MonthlyReader(home: dir)
    try call(1, "2024-01-01T00:00:00Z").write(to: file())
    try Data("bad".utf8).write(to: file("sessions/invalid.jsonl.zst"))
    let result = try XCTUnwrap(reader.read(plan: "Pro 100", now: january, calendar: calendar))
    XCTAssertTrue(result.partial)
    XCTAssertEqual(result.comparison, "美区月费的 0.5%")
    XCTAssertEqual(
      MonthlyValue(plan: "Pro 100", amount: 328.60, partial: false, month: result.month).comparison,
      "3.29 倍美区月费")
  }
}
