import Foundation

package struct Reply: Identifiable {
  package let id: Int
  package let timestamp: String
  package let question: String
  package let answer: String

  package func markdown(includeQuestion: Bool) -> String {
    guard includeQuestion, !question.isEmpty else { return answer }
    return tr("**提问**", "**Question**") + "\n\n" + question + "\n\n"
      + tr("**回复**", "**Reply**") + "\n\n" + answer
  }
}

// Only used by an explicit export. Do not consult the active chat again after opening the picker.
package struct Transcript {
  package let replies: [Reply]
  package let branch: Bool
  package enum Failure: Error { case ambiguousBranch, incomplete, tooLarge }

  package static func read(_ file: URL, root: URL) throws -> Transcript {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    var remaining = try handle.seekToEnd()
    try handle.seek(toOffset: 0)
    var parser = Parser()
    try History.load(before: file, root: root, recordLimit: Parser.limit, skip: Parser.skip) {
      try parser.consume($0)
    }
    var fragment = Data()
    while remaining > 0 {
      try Task.checkCancellation()
      try autoreleasepool {
        guard let data = try handle.read(upToCount: Int(min(remaining, 262144))), !data.isEmpty
        else { throw Failure.incomplete }
        remaining -= UInt64(data.count)
        try data.forEachRecord(fragment: &fragment, limit: Parser.limit, skip: Parser.skip) {
          try parser.consume($0)
        }
      }
    }
    // The writer may be appending an unfinished record at the snapshot boundary.
    if fragment.last == 125, (try? JSONSerialization.jsonObject(with: fragment)) != nil {
      try parser.consume(fragment)
    }
    guard parser.hasHeader else { throw Failure.incomplete }
    return Transcript(replies: parser.replies, branch: parser.branch)
  }

  private struct Parser {
    typealias Object = [String: Any]
    static let limit = 16 * 1024 * 1024
    var hasHeader = false, branch = false
    var replies = [Reply]()
    var active = false
    var turn: String?
    var questions = [String]()
    var final: String?
    var size = 0
    var completed = Set<String>()
    // A rollback counts user turns, including interrupted turns with no exported reply.
    var boundaries = [Int]()
    var recorded = false
    mutating func markTurn() {
      guard !recorded else { return }
      boundaries.append(replies.count)
      recorded = true
    }

    static func skip(_ data: Data) -> Bool {
      let prefix = String(decoding: data.prefix(512), as: UTF8.self)
      if prefix.contains(#""type":"response_item""#)
        && (!prefix.contains(#""role":"assistant""#) || !prefix.contains(#""type":"message""#))
      {
        return true
      }
      if prefix.contains(#""type":"event_msg","payload":{"type":"item_completed""#)
        && !prefix.contains(#""type":"UserMessage""#)
      {
        return true
      }
      if ["world_state", "token_usage_record", "turn_context", "compacted"].contains(where: {
        prefix.contains("\"type\":\"\($0)\"")
      }) {
        return true
      }
      return false
    }

    mutating func consume(_ data: Data) throws {
      try Task.checkCancellation()
      if data.isEmpty { return }
      if Self.skip(data) { return }
      guard data.count < Self.limit else { throw Failure.tooLarge }
      guard let row = try JSONSerialization.jsonObject(with: data) as? Object,
        let type = row["type"] as? String, let p = row["payload"] as? Object
      else { return }
      if type == "session_meta" {
        if !hasHeader && p["forked_from_id"] is String {
          guard History.forkBoundary(p) else { throw Failure.ambiguousBranch }
          branch = true
        }
        hasHeader = true
        return
      }
      guard hasHeader else { throw Failure.incomplete }
      if type == "response_item", active, p["role"] as? String == "assistant",
        p["phase"] as? String == "final_answer", let parts = p["content"] as? [Object]
      {
        final = parts.filter { $0["type"] as? String == "output_text" }
          .compactMap { $0["text"] as? String }.joined()
        return
      }
      guard type == "event_msg", let kind = p["type"] as? String else { return }
      let id = p["turn_id"] as? String
      if kind == "thread_rolled_back" {
        guard let n = p["num_turns"] as? Int, n >= 0, n <= boundaries.count else {
          throw Failure.incomplete
        }
        if n > 0 {
          let start = boundaries[boundaries.count - n]
          for row in replies[start...] { size -= row.question.utf8.count + row.answer.utf8.count }
          replies.removeSubrange(start...)
          boundaries.removeLast(n)
        }
        active = false
        return
      }
      if kind == "task_started" || kind == "turn_started" {
        recorded = false
        turn = id
        active = true
        questions = []
        final = nil
        return
      }
      guard active, id == nil || turn == nil || id == turn else { return }
      switch kind {
      case "turn_aborted": active = false
      case "user_message":
        if let text = p["message"] as? String { question(text) }
      case "item_completed":
        guard let item = p["item"] as? Object, item["type"] as? String == "UserMessage",
          let parts = item["content"] as? [Object]
        else { return }
        question(
          parts.filter { $0["type"] as? String == "text" }
            .compactMap { $0["text"] as? String }.joined(separator: "\n"))
      case "agent_message":
        if p["phase"] as? String == "final_answer", let text = p["message"] as? String {
          final = text
        }
      case "task_complete", "turn_complete":
        active = false
        if let key = id ?? turn, !completed.insert(key).inserted { return }
        guard
          let answer = (final?.isEmpty == false ? final : nil) ?? p["last_agent_message"]
            as? String,
          !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        markTurn()
        let prompt = questions.joined(separator: "\n\n")
        size += answer.utf8.count + prompt.utf8.count
        guard size <= 32 * 1024 * 1024 else { throw Failure.tooLarge }
        replies.append(
          Reply(
            id: replies.count, timestamp: row["timestamp"] as? String ?? "",
            question: prompt, answer: answer))
      default: break
      }
    }

    mutating func question(_ text: String) {
      markTurn()
      var value = text
      if let range = text.range(of: "## My request:"),
        text[..<range.lowerBound].contains("# Files mentioned by the user:")
      {
        value = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
      }
      if !value.isEmpty, value != questions.last { questions.append(value) }
    }
  }
}
