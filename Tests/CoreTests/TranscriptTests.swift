import XCTest

@testable import Core

extension CoreTests {
  private func entry(_ type: String, _ payload: [String: Any]) throws -> Data {
    try JSONSerialization.data(withJSONObject: ["type": type, "payload": payload]) + Data([10])
  }

  private func exchange(_ turn: String, _ answer: String, question: String? = nil) throws -> Data {
    try entry("event_msg", ["type": "task_started", "turn_id": turn])
      + entry("event_msg", ["type": "user_message", "message": question ?? "Q" + turn])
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

  func testExportRollbackCountsAReplayedTurnOnlyOnce() throws {
    let header = try entry("session_meta", ["id": id]) + exchange("a", "keep")
    let turn = try exchange("b", "undo")
    let replayWithLateID =
      try entry("event_msg", ["type": "task_started"])
      + entry("event_msg", ["type": "user_message", "message": "Qb"])
      + entry("event_msg", ["type": "task_complete", "turn_id": "b", "last_agent_message": "undo"])
    let rollback = try entry("event_msg", ["type": "thread_rolled_back", "num_turns": 1])
    for turns in [turn, turn + turn, turn + replayWithLateID] {
      try (header + turns + rollback).write(to: log)
      XCTAssertEqual(try Transcript.read(log, root: dir).replies.map(\.answer), ["keep"])
      XCTAssertEqual(try Transcript.latest(log, root: dir).replies.last?.answer, "keep")
    }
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

  func testExportKeepsFollowUpQuestionsAndAnswersWithoutCodexMetadata() throws {
    let reply = """
      <send_user_message_question_reply>
      [{"questionItemId":"internal1","question":"Which color?","answer":"Blue"},
       {"questionItemId":"internal2","question":"What size?","answer":"Large"}]
      </send_user_message_question_reply>
      """
    var data =
      try entry("session_meta", ["id": id]) + exchange("old", String(repeating: "x", count: 70_000))
    data += try entry("event_msg", ["type": "task_started", "turn_id": "next"])
    data += try entry("event_msg", ["type": "user_message", "message": "Make a banner."])
    data += try entry("event_msg", [
      "type": "item_completed", "turn_id": "next",
      "item": ["type": "UserMessage", "content": [["type": "text", "text": reply]]] as [String: Any],
    ])
    data += try entry(
      "event_msg", ["type": "task_complete", "turn_id": "next", "last_agent_message": "Done"])
    try data.write(to: log)

    let latest = try Transcript.latest(log, root: dir)
    XCTAssertTrue(latest.isPartial)
    let row = try XCTUnwrap(latest.replies.last)
    XCTAssertEqual(row.question, "Make a banner.\n\nWhich color?\n\nBlue\n\nWhat size?\n\nLarge")
    XCTAssertTrue(row.markdown(includeQuestion: true).contains(row.question))
    XCTAssertEqual(row.markdown(includeQuestion: false), "Done")
    XCTAssertEqual(try latest.expanded(log, root: dir).replies.last?.question, row.question)
  }

  func testExportPreservesQuotedAndIncompleteQuestionReplyExamples() throws {
    let pair = #"{"questionItemId":"example","question":"Which color?","answer":"Blue"}"#
    let wrapper = "<send_user_message_question_reply>[\(pair)]</send_user_message_question_reply>"
    let prompts = [
      "Explain this\n\(wrapper)", "\(wrapper)\nDid this work?", "> \(wrapper)",
      "~~~xml\n\(wrapper)\n~~~", "    \(wrapper)",
      "<send_user_message_question_reply>[\(pair),{}]</send_user_message_question_reply>",
      #"<send_user_message_question_reply>[{"question":"Q","answer":"A"}]</send_user_message_question_reply>"#,
    ]
    var data = try entry("session_meta", ["id": id])
    for (i, prompt) in prompts.enumerated() {
      data += try exchange(String(i), "Done", question: prompt)
    }
    try data.write(to: log)
    XCTAssertEqual(try Transcript.read(log, root: dir).replies.map(\.question), prompts)
  }

  func testAttachmentHeadersNeverExportPastedPathsOrStripOrdinaryProse() throws {
    let path = "/Users/example/.codex/attachments/sample/private.txt"
    let pasted =
      "\n# Files pasted by the user:\n\n## Note: \(path)\n\nPasted text contains the user's request.\n"
    let mentioned =
      "# Files mentioned by the user:\n\n## Photo: /tmp/example.png\nImage attachment: true\n"
    let body = "Please compare /tmp/me.txt with this sample.\n\n## My request:\nKeep this line."
    let quoted = "Example\n\n```text\n\(mentioned)\n## My request:\nend\n```"
    let ordinary =
      "# Files mentioned by the user:\nThis is documentation.\n## My request:\nKeep all of it."
    var data = try entry("session_meta", ["id": id])
    let code = "    print(42)  \n    print(7)"
    let prompts = [
      pasted + "\n## My request:\n" + body,
      mentioned + pasted + "\n## My request:\n", quoted, ordinary, path,
      pasted + "\n## My request:\r\n" + code,
    ]
    for (i, q) in prompts.enumerated() {
      data += try exchange(String(i), "done", question: q)
    }
    try data.write(to: log)
    let rows = try Transcript.read(log, root: dir).replies
    XCTAssertEqual(rows.map(\.question), [body, "", quoted, ordinary, path, code])
    for row in rows.prefix(2) {
      XCTAssertFalse(row.markdown(includeQuestion: true).contains(path))
      XCTAssertEqual(row.markdown(includeQuestion: false), "done")
    }
  }

  func testLatestExpandsTheOriginalSnapshotAfterAppend() throws {
    var data =
      try entry("session_meta", ["id": id]) + exchange("old", String(repeating: "x", count: 90_000))
    data += try exchange("next", "recent")
    data += try entry("event_msg", ["type": "task_started", "turn_id": "pending"])
    data += try entry("event_msg", ["type": "user_message", "message": "not completed"])
    let completion = try entry(
      "event_msg", ["type": "task_complete", "turn_id": "pending", "last_agent_message": "later"])
    try (data + completion.dropLast(16)).write(to: log)
    let t = try Transcript.latest(log, root: dir)
    XCTAssertTrue(t.isPartial)
    XCTAssertEqual(t.replies.map(\.answer), ["recent"])
    XCTAssertEqual(t.replies.map(\.question), ["Qnext"])
    try append(Data(completion.suffix(16)))
    let expanded = try t.expanded(log, root: dir)
    XCTAssertFalse(expanded.isPartial)
    XCTAssertEqual(expanded.replies.map(\.id), [0, 1])
    XCTAssertEqual(expanded.replies.last?.answer, "recent")
    XCTAssertEqual(try Transcript.latest(log, root: dir).replies.last?.answer, "later")
    try data.write(to: log, options: .atomic)
    XCTAssertThrowsError(try t.expanded(log, root: dir))
  }

  func testLatestDoesNotUseRolledBackOrDelayedAnswers() throws {
    var data =
      try entry("session_meta", ["id": id]) + exchange("old", String(repeating: "x", count: 90_000))
    data += try entry("event_msg", ["type": "task_started", "turn_id": "next"])
    data += try entry("event_msg", ["type": "user_message", "message": "Qnext"])
    data += try entry(
      "response_item",
      [
        "type": "message", "role": "assistant", "turn_id": "old",
        "phase": "final_answer", "content": [["type": "output_text", "text": "delayed"]],
      ])
    data += try entry(
      "event_msg", ["type": "task_complete", "turn_id": "next", "last_agent_message": "kept"])
    try data.write(to: log)
    XCTAssertEqual(try Transcript.latest(log, root: dir).replies.last?.answer, "kept")
    try append(exchange("undo", "remove me"))
    try append(entry("event_msg", ["type": "thread_rolled_back", "num_turns": 1]))
    let result = try Transcript.latest(log, root: dir)
    XCTAssertFalse(result.isPartial)
    XCTAssertEqual(result.replies.last?.answer, "kept")
  }

  func testExportUsesBoundAnswerOverDelayedUnidentifiedFinal() throws {
    var data = try entry("session_meta", ["id": id]) + exchange("old", String(repeating: "x", count: 90_000))
    data += try entry("event_msg", ["type": "task_started", "turn_id": "next"])
    data += try entry("event_msg", ["type": "user_message", "message": "new question"])
    data += try entry("event_msg", ["type": "agent_message", "phase": "final_answer", "message": "late"])
    data += try entry("event_msg", ["type": "task_complete", "turn_id": "next", "last_agent_message": "correct"])
    try data.write(to: log)
    let latest = try Transcript.latest(log, root: dir)
    XCTAssertTrue(latest.isPartial)
    XCTAssertEqual(latest.replies.last?.answer, "correct")
    XCTAssertEqual(try latest.expanded(log, root: dir).replies.last?.answer, "correct")
    try append(entry("event_msg", ["type": "task_started", "turn_id": "third"]))
    try append(entry("event_msg", ["type": "user_message", "message": "third question"]))
    try append(entry("event_msg", ["type": "agent_message", "phase": "final_answer", "message": "one"]))
    try append(entry("event_msg", ["type": "task_complete", "last_agent_message": "two"]))
    XCTAssertThrowsError(try Transcript.latest(log, root: dir)) {
      XCTAssertEqual($0 as? Transcript.Failure, .ambiguousAnswer)
    }
    XCTAssertThrowsError(try Transcript.read(log, root: dir))
  }

  func testLatestAfterLargePendingTurnDoesNotDecodeOlderHistory() throws {
    var data = try entry("session_meta", ["id": id]) + exchange("old", String(repeating: "x", count: 80_000))
    data += try exchange("kept", "Complete")
    data += try entry("event_msg", ["type": "task_started", "turn_id": "pending"])
    data += try entry("response_item", ["type": "function_call_output", "output": String(repeating: "x", count: 4_300_000)])
    try data.write(to: log)
    let result = try Transcript.latest(log, root: dir)
    XCTAssertEqual(result.replies.last?.answer, "Complete")
    XCTAssertEqual(try result.expanded(log, root: dir).replies.last?.question, "Qkept")
  }

  func testLatestRejectsReplayBeforeTailIncludingAcrossPages() throws {
    let original = dir.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + ".jsonl")
    let page = dir.appendingPathComponent("rollout-2026-01-01T01-00-00-" + id + "_" + UUID().uuidString + ".jsonl")
    let head = try entry("session_meta", ["id": id])
    let prior = try head + exchange("a", "original") + exchange("b", "latest")
    let tail = try entry("response_item", ["type": "function_call_output", "output": String(repeating: "x", count: 70_000)])
      + exchange("a", "replay")
    try (prior + tail).write(to: log)
    try prior.write(to: original)
    try (entry("session_meta", [
      "id": id, "history_base": ["thread_id": id, "end_byte_offset": prior.count] as [String: Any],
    ]) + tail).write(to: page)
    for file in [log, page] {
      let latest = try Transcript.latest(file, root: dir)
      XCTAssertEqual(latest.replies.last?.answer, "latest")
      XCTAssertEqual(try latest.expanded(file, root: dir).replies.map(\.answer), ["original", "latest"])
    }
  }

  func testLatestValidatesForkAcrossPagesBeforeShowingAnswer() throws {
    let original = dir.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + ".jsonl")
    let page = dir.appendingPathComponent(
      "rollout-2026-01-01T01-00-00-" + id + "_" + UUID().uuidString + ".jsonl")
    let parent = UUID().uuidString
    let first =
      try entry(
        "session_meta",
        [
          "id": id, "forked_from_id": parent,
          "history_base": ["thread_id": parent, "end_byte_offset": 123] as [String: Any],
        ]) + exchange("a", "first")
    try first.write(to: original)
    let head = try entry(
      "session_meta",
      [
        "id": id, "forked_from_id": parent,
        "history_base": ["thread_id": id, "end_byte_offset": first.count] as [String: Any],
      ])
    let filler = try entry(
      "response_item",
      ["type": "function_call_output", "output": String(repeating: "x", count: 90_000)])
    try (head + filler + exchange("b", "second")).write(to: page)
    let tail = try Transcript.latest(page, root: dir)
    XCTAssertTrue(tail.isPartial)
    XCTAssertTrue(tail.branch)
    XCTAssertEqual(tail.replies.map(\.answer), ["second"])
    XCTAssertEqual(try tail.expanded(page, root: dir).replies.map(\.answer), ["first", "second"])
    try first.dropLast().write(to: original)
    XCTAssertThrowsError(try Transcript.latest(page, root: dir))
    try FileManager.default.removeItem(at: original)
    XCTAssertThrowsError(try Transcript.latest(page, root: dir))
  }
}
