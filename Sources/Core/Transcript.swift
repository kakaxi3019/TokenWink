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
  package enum Failure: Error { case ambiguousBranch, ambiguousAnswer, incomplete, tooLarge }
  private let snapshot: Snapshot?
  package var isPartial: Bool { snapshot != nil }

  // The picker can stay open while Codex appends another reply. Expand exactly
  // the same prefix, and reject a replaced, truncated or rewritten file.
  private struct Snapshot {
    let inode: ino_t
    let end: UInt64
    let modified: timespec

    init(_ handle: FileHandle) throws {
      var info = stat()
      guard fstat(handle.fileDescriptor, &info) == 0, info.st_size >= 0 else {
        throw Failure.incomplete
      }
      inode = info.st_ino
      end = UInt64(info.st_size)
      modified = info.st_mtimespec
    }

    func includes(_ prior: Snapshot) -> Bool {
      inode == prior.inode
        && (end > prior.end
          || (end == prior.end
            && modified.tv_sec == prior.modified.tv_sec
            && modified.tv_nsec == prior.modified.tv_nsec))
    }
  }

  package static func latest(_ file: URL, root: URL) throws -> Transcript {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let snapshot = try Snapshot(handle)
    // Only trust a completed turn entirely inside this segment. Use the same
    // parser for questions, final answers, interrupted turns and partial lines.
    let head = try History.readHeader(handle)
    let paged = head.range(of: Data(#""history_base""#.utf8)) != nil
    if snapshot.end > 65536 || paged, let newline = head.firstIndex(of: 10) {
      var seed = Parser()
      // Resolve the paginated ancestry once we know which turn to check.
      seed.hasHeader = paged
      try seed.consume(head[..<newline])
      guard seed.hasHeader else { throw Failure.incomplete }
      var length: UInt64 = 0
      while length < min(snapshot.end, 16 * 1024 * 1024) {
        length = min(max(65536, length * 4), snapshot.end)
        try Task.checkCancellation()
        try handle.seek(toOffset: snapshot.end - length)
        var parser = seed
        parser.tailOnly = true
        var fragment = Data()
        var left = length
        var prefix: UInt64?
        while left > 0 {
          try Task.checkCancellation()
          try autoreleasepool {
            guard var block = try handle.read(upToCount: Int(min(left, 262144))), !block.isEmpty else {
              throw Failure.incomplete
            }
            left -= UInt64(block.count)
            // Discard the first, possibly partial, record, even for large tool results.
            if prefix == nil {
              guard let first = block.firstIndex(of: 10) else { return }
              block = block[(first + 1)...]
              prefix = snapshot.end - left - UInt64(block.count)
            }
            try block.forEachRecord(fragment: &fragment, limit: Parser.limit, skip: Parser.skip) {
              try parser.consume($0)
            }
          }
        }
        try parser.finish(fragment)
        if parser.rolledBack { break }
        guard let prefix else { continue }
        if length == snapshot.end && !paged {
          return Transcript(replies: parser.replies, branch: parser.branch, snapshot: nil)
        }
        if let id = parser.verifiedLatest, let reply = parser.replies.last {
          // A replay can start and finish in the tail while the original
          // completion is many MB earlier. Deduplication must match read().
          guard var check = ReplayCheck(id) else { break }
          var ancestry = Parser()
          if paged {
            try History.load(before: file, root: root, inspectPrefix: { check.scan($0) }) {
              try ancestry.consume($0)
            }
            try ancestry.consume(head[..<newline])
            guard ancestry.hasHeader else { throw Failure.incomplete }
          }
          var remaining = prefix
          try handle.seek(toOffset: 0)
          while remaining > 0 && !check.found {
            try Task.checkCancellation()
            try autoreleasepool {
              guard let block = try handle.read(upToCount: Int(min(remaining, 512 * 1024))),
                !block.isEmpty else { throw Failure.incomplete }
              remaining -= UInt64(block.count)
              check.scan(block)
            }
          }
          if check.found { break }
          return Transcript(
            replies: [
              Reply(
                id: -1, timestamp: reply.timestamp,
                question: reply.question, answer: reply.answer)
            ], branch: paged ? ancestry.branch : parser.branch, snapshot: snapshot)
        }
      }
    }
    return try read(file, root: root, snapshot: snapshot)
  }

  // Search for a quoted ID, retaining only the overlap between adjacent
  // blocks. Any possible match is verified by the complete parser.
  private struct ReplayCheck {
    let needle: Data
    var overlap = Data()
    var found = false

    init?(_ id: String) {
      guard id.utf8.count <= 128, id.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
      }) else { return nil }
      needle = Data("\"\(id)\"".utf8)
    }

    mutating func scan(_ block: Data) {
      guard !found else { return }
      let edge = needle.count - 1
      overlap.append(block.prefix(edge))
      found = overlap.range(of: needle) != nil || block.range(of: needle) != nil
      overlap = Data((block.count >= edge ? block : overlap).suffix(edge))
    }
  }

  package func expanded(_ file: URL, root: URL) throws -> Transcript {
    guard let snapshot else { return self }
    let full = try Self.read(file, root: root, snapshot: snapshot)
    guard let row = full.replies.last, let latest = replies.last, full.branch == branch,
      row.timestamp == latest.timestamp, row.question == latest.question,
      row.answer == latest.answer
    else { throw Failure.incomplete }
    return full
  }

  package static func read(_ file: URL, root: URL) throws -> Transcript {
    try read(file, root: root, snapshot: nil)
  }

  private static func read(_ file: URL, root: URL, snapshot: Snapshot?) throws -> Transcript {
    let handle = try FileHandle(forReadingFrom: file)
    defer { try? handle.close() }
    let current = try Snapshot(handle)
    if let snapshot, !current.includes(snapshot) { throw Failure.incomplete }
    var remaining = snapshot?.end ?? current.end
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
    try parser.finish(fragment)
    guard parser.hasHeader else { throw Failure.incomplete }
    return Transcript(replies: parser.replies, branch: parser.branch, snapshot: nil)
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
    var boundFinal = false
    var size = 0
    var completed = Set<String>()
    // A rollback counts user turns, including interrupted turns with no exported reply.
    var boundaries = [Int]()
    var recorded = false
    var verifiedLatest: String?
    var tailOnly = false
    var rolledBack = false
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

    // The writer may be appending an unfinished record at the snapshot boundary.
    mutating func finish(_ fragment: Data) throws {
      if fragment.last == 125, (try? JSONSerialization.jsonObject(with: fragment)) != nil {
        try consume(fragment)
      }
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
      let id = p["turn_id"] as? String
      if type == "response_item", active, p["role"] as? String == "assistant",
        id == nil || turn == nil || id == turn,
        p["phase"] as? String == "final_answer", let parts = p["content"] as? [Object]
      {
        answer(parts.filter { $0["type"] as? String == "output_text" }
          .compactMap { $0["text"] as? String }.joined(), id: id)
        return
      }
      guard type == "event_msg", let kind = p["type"] as? String else { return }
      if kind == "thread_rolled_back" {
        if tailOnly { rolledBack = true; return }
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
        // Ignore a replay before its first user message can count as another turn.
        active = id.map { !completed.contains($0) } ?? true
        questions = []
        final = nil
        boundFinal = false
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
          answer(text, id: id)
        }
      case "task_complete", "turn_complete":
        active = false
        if let key = id ?? turn, !completed.insert(key).inserted {
          // Some logs provide the turn ID only on completion.
          if recorded { boundaries.removeLast() }
          return
        }
        let last = p["last_agent_message"] as? String
        let trim = CharacterSet.whitespacesAndNewlines
        if let last, let final, !last.trimmingCharacters(in: trim).isEmpty,
          final.trimmingCharacters(in: trim) != last.trimmingCharacters(in: trim) {
          let boundLast = id?.isEmpty == false && id == turn
          guard boundLast != boundFinal else { throw Failure.ambiguousAnswer }
          if boundLast { self.final = last }
        }
        guard let answer = final ?? last, !answer.trimmingCharacters(in: trim).isEmpty else { return }
        verifiedLatest = recorded && turn?.isEmpty == false && turn == id ? id : nil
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

    mutating func answer(_ text: String, id: String?) {
      let bound = id?.isEmpty == false && id == turn
      guard bound || !boundFinal, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
      final = text
      boundFinal = bound
    }

    mutating func question(_ text: String) {
      markTurn()
      let value = Self.prompt(text)
      if !value.isEmpty, value != questions.last { questions.append(value) }
    }

    private struct QuestionReply: Decodable {
      let questionItemId: String
      let question: String
      let answer: String

      var isComplete: Bool {
        [questionItemId, question, answer].allSatisfy { !$0.allSatisfy(\.isWhitespace) }
      }
    }

    private static func followUp(_ text: String) -> String? {
      // Only unwrap a standalone record. Indented examples can be Markdown code.
      let open = "<send_user_message_question_reply>"
      let close = "</send_user_message_question_reply>"
      guard text.drop(while: \.isNewline).hasPrefix(open) else { return nil }
      let wrapper = text.trimmingCharacters(in: .whitespacesAndNewlines)
      guard wrapper.hasSuffix(close) else { return nil }
      let body = wrapper.dropFirst(open.count).dropLast(close.count)
      guard let pairs = try? JSONDecoder().decode([QuestionReply].self, from: Data(body.utf8)),
        !pairs.isEmpty, pairs.allSatisfy(\.isComplete)
      else { return nil }
      return pairs.flatMap { [$0.question, $0.answer] }.joined(separator: "\n\n")
    }

    private static func prompt(_ text: String) -> String {
      if let followUp = followUp(text) { return followUp }
      // Codex prepends attachment metadata to the user's text. Never strip
      // headings quoted in the middle of prose or inside a code sample.
      let start = text.drop(while: { $0.isWhitespace })
      guard start.hasPrefix("# Files ") else { return text }
      let lines = start.split(whereSeparator: \.isNewline)
      guard
        lines.first == "# Files mentioned by the user:"
          || lines.first == "# Files pasted by the user:"
      else { return text }
      let marker = "## My request:"
      var hasPath = false
      for line in lines.dropFirst() {
        if line.hasPrefix(marker) {
          guard hasPath else { return text }
          // Drop the wrapper's line break, not indentation in Markdown code.
          let offset = line.index(line.startIndex, offsetBy: marker.count)
          var body = text[offset...]
          if body.first?.isWhitespace == true { body = body.dropFirst() }
          return body.allSatisfy(\.isWhitespace) ? "" : String(body)
        }
        if line.hasPrefix("/") || (line.hasPrefix("## ") && line.contains(": /")) { hasPath = true }
      }
      return text
    }
  }
}
