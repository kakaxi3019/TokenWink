import XCTest

@testable import Core

extension CoreTests {
  private func entry(_ type: String, _ payload: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["type": type, "payload": payload]) + Data([10])
  }

  private func exchange(_ turn: String, _ answer: String) throws -> Data {
    try entry("event_msg", ["type": "task_started", "turn_id": turn])
      + entry("event_msg", ["type": "user_message", "message": "Q" + turn])
      + entry(
        "event_msg", ["type": "task_complete", "turn_id": turn, "last_agent_message": answer])
  }

  func testExportSeparatesQuestionsAndCompletedFinalAnswers() throws {
    let body = "## Table\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n```swift\nlet n = 4\n```\n"
    var data = try entry("session_meta", ["id": id])
    data += try entry("event_msg", ["type": "task_started", "turn_id": "first"])
    data += try entry(
      "response_item",
      ["type": "message", "role": "user", "content": [["text": "internal prompt"]]])
    data += try entry(
      "event_msg",
      [
        "type": "item_completed", "turn_id": "first",
        "item": [
          "type": "UserMessage",
          "content": [
            [
              "type": "text",
              "text": "# Files mentioned by the user:\n/private/file\n## My request:\nQuestion",
            ]
          ],
        ] as [String: Any],
      ])
    data += try entry("event_msg", ["type": "user_message", "message": "Question"])
    for phase in ["commentary", "final_answer"] {
      data += try entry(
        "response_item",
        [
          "type": "message", "role": "assistant", "phase": phase,
          "content": [["type": "output_text", "text": phase == "commentary" ? "hidden" : body]],
        ])
    }
    data += try entry(
      "event_msg", ["type": "task_complete", "turn_id": "first", "last_agent_message": body])
    data += try entry(
      "event_msg", ["type": "task_complete", "turn_id": "first", "last_agent_message": "duplicate"])
    data += try entry("event_msg", ["type": "task_started", "turn_id": "second"])
    data += try entry("event_msg", ["type": "turn_aborted"])
    data += try entry("event_msg", ["type": "task_started", "turn_id": "third"])
    data += try entry(
      "event_msg", ["type": "task_complete", "turn_id": "other", "last_agent_message": "wrong"])
    data += Data("{\"type\":".utf8)
    try data.write(to: log)
    let result = try Transcript.read(log, root: dir)
    XCTAssertFalse(result.branch)
    XCTAssertEqual(result.replies.map(\.question), ["Question"])
    let row = try XCTUnwrap(result.replies.first)
    XCTAssertEqual(row.markdown(includeQuestion: false), body)
    XCTAssertTrue(row.markdown(includeQuestion: true).contains("Question"))
  }

  func testExportForkAcrossPagesStopsBeforeParentAndRespectsOffset() throws {
    let url = dir.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + ".jsonl")
    let page = dir.appendingPathComponent(
      "rollout-2026-01-01T01-00-00-" + id + "_" + UUID().uuidString + ".jsonl")
    let parent = UUID().uuidString
    let first =
      try entry(
        "session_meta",
        [
          "id": id, "forked_from_id": parent,
          "forked_from_ordinal_exclusive": 8,
          "history_base": ["thread_id": parent, "end_ordinal_exclusive": 8, "end_byte_offset": 122]
            as [String: Any],
        ]) + exchange("a", "One")
    try (first + exchange("outside", "Ignore")).write(to: url)
    let header = try entry(
      "session_meta",
      [
        "id": id, "forked_from_id": parent, "forked_from_ordinal_exclusive": 8,
        "history_base": [
          "thread_id": id, "end_ordinal_exclusive": 42, "end_byte_offset": first.count,
        ] as [String: Any],
      ])
    try (header + exchange("b", "Two")).write(to: page)
    let result = try Transcript.read(page, root: dir)
    XCTAssertTrue(result.branch)
    XCTAssertEqual(result.replies.map(\.answer), ["One", "Two"])
    XCTAssertEqual(result.replies.map(\.question), ["Qa", "Qb"])
    try FileManager.default.removeItem(at: url)
    XCTAssertThrowsError(try Transcript.read(page, root: dir))
  }

  func testExportDiscardsSplitToolRecordsWithoutSkippingAdjacentAnswers() throws {
    var data = try entry("session_meta", ["id": id]) + exchange("a", "first")
    data += Data(
      #"{"type":"response_item","payload":{"type":"function_call_output","output":""#.utf8)
    data += Data(repeating: 97, count: 2_000_000)
    data += Data("\"}}\n".utf8)
    let answer = String(repeating: "正文", count: 120000)
    data += try exchange("b", answer)
    try data.write(to: log)
    let result = try Transcript.read(log, root: dir)
    XCTAssertEqual(result.replies.map(\.answer), ["first", answer])
  }

  func testExportUnclearForkFailsClosed() throws {
    try
      (entry("session_meta", ["id": id, "forked_from_id": UUID().uuidString])
      + exchange("a", "parent")).write(to: log)
    XCTAssertThrowsError(try Transcript.read(log, root: dir))
  }

  func testExportRollbackAndLargeMultibyteAnswer() throws {
    let answer = String(repeating: "中文🙂", count: 50000)
    var data = try entry("session_meta", ["id": id]) + exchange("a", answer) + exchange("b", "undo")
    data += try entry("event_msg", ["type": "thread_rolled_back", "num_turns": 1])
    data += try exchange("c", "new")
    try data.write(to: log)
    let result = try Transcript.read(log, root: dir)
    XCTAssertEqual(result.replies.map(\.answer), [answer, "new"])
    XCTAssertEqual(result.replies.map(\.id), [0, 1])
  }

  func testLongPaginationHeaderLoadsPreviousPageAndFailsClosedIfMissing() throws {
    let first = dir.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + ".jsonl")
    let page = dir.appendingPathComponent(
      "rollout-2026-01-01T01-00-00-" + id + "_" + UUID().uuidString + ".jsonl")
    let large = String(repeating: "i", count: 280000)
    let base = try entry("session_meta", ["id": id, "instructions": large]) + exchange("1", "A")
    try base.write(to: first)
    let meta = try entry(
      "session_meta",
      [
        "session_id": id, "instructions": large,
        "history_base": ["thread_id": id, "end_byte_offset": base.count] as [String: Any],
      ])
    try (meta + exchange("2", "B")).write(to: page)
    XCTAssertEqual(try Transcript.read(page, root: dir).replies.map(\.answer), ["A", "B"])
    try FileManager.default.removeItem(at: first)
    XCTAssertThrowsError(try Transcript.read(page, root: dir))
  }

  func testInterruptedTurnConsumesRollbackWithoutDroppingPreviousReply() throws {
    var data = try entry("session_meta", ["id": id]) + exchange("a", "keep")
    data += try entry("event_msg", ["type": "task_started", "turn_id": "b"])
    data += try entry("event_msg", ["type": "user_message", "message": "interrupted"])
    data += try entry("event_msg", ["type": "turn_aborted", "turn_id": "b"])
    data += try entry("event_msg", ["type": "thread_rolled_back", "num_turns": 1])
    data += try exchange("c", "after")
    try data.write(to: log)
    let result = try Transcript.read(log, root: dir)
    XCTAssertEqual(result.replies.map(\.answer), ["keep", "after"])
    XCTAssertEqual(result.replies.map(\.question), ["Qa", "Qc"])
  }
}
