import Foundation

// A pagination link names a segment, not necessarily the conversation UUID.
// Only follow links within the same conversation and stop at the declared byte boundary.
struct History {
  enum Failure: Error { case incomplete }
  // A fork starts a new ledger. Its parent can itself be a paginated thread.
  static func forkBoundary(_ meta: [String: Any]) -> Bool {
    guard let parent = meta["forked_from_id"] as? String,
      let base = meta["history_base"] as? [String: Any]
    else { return false }
    if let ordinal = meta["forked_from_ordinal_exclusive"] as? Int,
      let end = base["end_ordinal_exclusive"] as? Int
    {
      return ordinal == end
    }
    return base["thread_id"] as? String == parent
  }

  enum Scope: Equatable {
    case session
    case branch(Counts)
    case unresolved
    var offset: Counts? {
      if case .branch(let counts) = self { return counts }
      return nil
    }
  }

  // The first JSON record can contain a long instruction block. Never treat a
  // truncated header as proof that this segment has no parent.
  static let headerLimit = 16 * 1024 * 1024
  static func readHeader(_ file: FileHandle, cancelled: () -> Bool = { false }) throws
    -> Data
  {
    var data = Data()
    while data.count < headerLimit {
      if cancelled() { throw CancellationError() }
      try Task.checkCancellation()
      guard let block = try file.read(upToCount: min(32768, headerLimit - data.count)),
        !block.isEmpty
      else { return data }
      data.append(block)
      if block.contains(10) { return data }
    }
    throw Failure.incomplete
  }

  // Older indexes and log-only installations have no thread_source column.
  static func isAgent(_ url: URL) -> Bool {
    guard let file = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? file.close() }
    guard let data = try? readHeader(file),
      let meta = metadata(Data(data.prefix { $0 != 10 })) else { return false }
    let kind = meta["thread_source"] as? String
    return kind == "subagent" || kind == "guardian_review"
      || (meta["source"] as? [String: Any])?["subagent"] != nil
  }

  // Read only the beginning of a new fork. Never price or enumerate its parent's calls.
  static func scope(of url: URL, file: FileHandle, provider: (String) -> Void = { _ in },
    cancelled: () -> Bool) throws -> Scope {
    guard url.lastPathComponent.hasPrefix("rollout-") else { return .session }
    try file.seek(toOffset: 0)
    let header: Data
    do { header = try readHeader(file, cancelled: cancelled) } catch Failure.incomplete {
      return .unresolved
    }
    guard let end = header.firstIndex(of: 10),
      let meta = metadata(header[..<end]) else { return .session }
    if let name = meta["model_provider"] as? String { provider(name) }
    guard meta["forked_from_id"] is String
    else { return .session }
    enum Stop: Error { case result(Scope) }
    var started = false
    var scanned = 0
    func inspect(_ line: Data) throws {
      scanned += line.count
      if cancelled() { throw CancellationError() }
      guard scanned <= 16 * 1024 * 1024 else { throw Stop.result(.unresolved) }
      guard let event = LogEvent.read(line), event.type == "event_msg" else { return }
      if event.payload.type == "task_started" { started = true }
      guard event.payload.type == "token_count", event.payload.info != nil else { return }
      guard let usage = Usage(event) else { throw Stop.result(.unresolved) }
      // A snapshot before the first task or a compaction contains no new call.
      if !started || usage.last == nil { throw Stop.result(.branch(usage.total)) }
      guard let last = usage.last, let base = usage.total.minus(last) else {
        throw Stop.result(.unresolved)
      }
      throw Stop.result(.branch(base))
    }
    do {
      if !forkBoundary(meta) {
        // Later pages must start at the fork's first page, not their own first call.
        guard meta["history_base"] is [String: Any] else { return .unresolved }
        var root = url.deletingLastPathComponent()
        let sessions = root.deletingLastPathComponent().deletingLastPathComponent()
          .deletingLastPathComponent()
        if sessions.lastPathComponent == "sessions" { root = sessions }
        try load(before: url, root: root, consume: inspect)
      }
      var fragment = Data()
      try header.forEachRecord(fragment: &fragment, inspect)
      var budget = 16 * 1024 * 1024 - header.count
      while budget > 0, let block = try file.read(upToCount: min(budget, 32768)), !block.isEmpty {
        budget -= block.count
        if cancelled() { throw CancellationError() }
        try block.forEachRecord(fragment: &fragment, inspect)
      }
      if budget > 0, !fragment.isEmpty { try inspect(fragment) }
    } catch Stop.result(let scope) { return scope } catch is CancellationError {
      throw CancellationError()
    } catch { return .unresolved }
    return .unresolved
  }

  private struct Link {
    let thread: UUID
    let limit: UInt64
    init?(_ payload: [String: Any]) throws {
      guard let raw = payload["history_base"], !(raw is NSNull) else { return nil }
      guard let base = raw as? [String: Any], let id = base["thread_id"] as? String,
        let key = UUID(uuidString: id), let limit = base["end_byte_offset"] as? UInt64
      else { throw Failure.incomplete }
      if History.forkBoundary(payload) || limit == 0 { return nil }
      self.thread = key
      self.limit = limit
    }
  }

  static func load(
    before file: URL, root: URL, recordLimit: Int = 262144, skip: ((Data) -> Bool)? = nil,
    headersOnly: Bool = false, onContinuation: () -> Void = {}, consume: (Data) throws -> Void
  ) throws {
    let name = file.lastPathComponent
    guard name.hasPrefix("rollout-") else { return }
    let header = try FileHandle(forReadingFrom: file)
    defer { try? header.close() }
    let data = try readHeader(header)
    guard let end = data.firstIndex(of: 10), let meta = metadata(data[..<end]),
      let link = try Link(meta)
    else { return }
    guard let id = UUID(uuidString: String(name.dropFirst(28).prefix(36))),
      matches(meta, id)
    else { throw Failure.incomplete }
    let root = root.resolvingSymlinksInPath()
    let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
    guard
      let entries = FileManager.default.enumerator(
        at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
    else { throw Failure.incomplete }
    var paths = [UUID: URL]()
    for case let u as URL in entries {
      let n = u.lastPathComponent
      guard n.hasPrefix("rollout-"), n.hasSuffix(".jsonl") || n.hasSuffix(".jsonl.zst"),
        UUID(uuidString: String(n.dropFirst(28).prefix(36))) == id,
        let key = UUID(uuidString: String(n.prefix(while: { $0 != "." }).suffix(36))),
        let info = try? u.resourceValues(forKeys: Set(keys)),
        info.isRegularFile == true, info.isSymbolicLink != true
      else { continue }
      if paths[key] == nil || u.pathExtension == "jsonl" { paths[key] = u }
    }
    var visited = Set<UUID>()
    func visit(_ link: Link) throws {
      guard visited.count < 32, visited.insert(link.thread).inserted,
        let url = paths[link.thread], url != file
      else { throw Failure.incomplete }
      try withStream(url) { stream in
        func begin(_ line: Data) throws {
          guard let p = metadata(line), matches(p, id) else { throw Failure.incomplete }
          if let parent = try Link(p) {
            try visit(parent)
            onContinuation()
          }
          try consume(line)
        }
        // A self-contained latest turn needs proof of ancestry, not every older message.
        // Verify the declared boundary as well. Compressed streams cannot seek.
        if headersOnly, url.pathExtension != "zst" {
          let head = try readHeader(stream)
          guard let end = head.firstIndex(of: 10), UInt64(end) < link.limit else {
            throw Failure.incomplete
          }
          try stream.seek(toOffset: link.limit - 1)
          guard try stream.read(upToCount: 1)?.first == 10 else { throw Failure.incomplete }
          try begin(head[..<end])
          return
        }
        var left = link.limit
        var fragment = Data()
        var first = true
        while left > 0 {
          try Task.checkCancellation()
          try autoreleasepool {
            guard let block = try stream.read(upToCount: Int(min(left, 262144))), !block.isEmpty
            else { throw Failure.incomplete }
            left -= UInt64(block.count)
            if headersOnly && !first {
              if left == 0 && block.last != 10 { throw Failure.incomplete }
              fragment = Data()
              return
            }
            try block.forEachRecord(
              fragment: &fragment, limit: first ? max(recordLimit, headerLimit) : recordLimit,
              skip: first ? nil : skip
            ) { line in
              if first {
                first = false
                try begin(line)
              } else if !headersOnly {
                try consume(line)
              }
            }
          }
        }
        guard !first, fragment.isEmpty else { throw Failure.incomplete }
      }
    }
    try visit(link)
    onContinuation()
  }

  private static func metadata(_ line: Data) -> [String: Any]? {
    guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      row["type"] as? String == "session_meta"
    else { return nil }
    return row["payload"] as? [String: Any]
  }
  private static func matches(_ p: [String: Any], _ id: UUID) -> Bool {
    (p["session_id"] as? String ?? p["id"] as? String).flatMap(UUID.init(uuidString:)) == id
  }

  private static func withStream(_ url: URL, _ body: (FileHandle) throws -> Void) throws {
    let input = try FileHandle(forReadingFrom: url)
    defer { try? input.close() }
    guard url.pathExtension == "zst" else { return try body(input) }
    guard
      let exe = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd"]
        .first(where: FileManager.default.isExecutableFile(atPath:))
    else { throw Failure.incomplete }
    let task = Process()
    let pipe = Pipe()
    task.executableURL = URL(fileURLWithPath: exe)
    task.arguments = ["-dcq"]
    task.standardInput = input
    task.standardOutput = pipe
    task.standardError = FileHandle.nullDevice
    try task.run()
    let stream = pipe.fileHandleForReading
    defer {
      try? stream.close()
      if task.isRunning { task.terminate() }
      task.waitUntilExit()
    }
    try body(stream)
    // Drain any unreferenced tail without parsing it, to verify the decoder exit status.
    while try autoreleasepool(invoking: { try stream.read(upToCount: 262144)?.isEmpty == false }) {}
    task.waitUntilExit()
    guard task.terminationStatus == 0 else { throw Failure.incomplete }
  }
}

extension Data {
  // Slice whole records without copying large tool outputs. Usage scans retain at most 256 KiB across blocks by default.
  func forEachRecord(
    fragment: inout Data, limit: Int = 262144, skip: ((Data) -> Bool)? = nil,
    _ body: (Data) throws -> Void
  ) rethrows {
    try withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      guard let base = bytes.baseAddress else { return }
      // For export, discard the rest of ignored records (images and tool output)
      // once the same 512-byte prefix used by the parser is available.
      func join(_ slice: Data) {
        let room = Swift.max(0, limit - fragment.count)
        fragment.append(slice.prefix(room))
        if slice.count > room, limit == 262144, fragment.hasContextHeader {
          fragment.append(slice.dropFirst(room).prefix(History.headerLimit - fragment.count))
        }
      }
      var pos = 0
      if fragment.count >= 512, let skip, skip(fragment) {
        guard let newline = memchr(base, 10, bytes.count) else { return }
        pos = base.distance(to: UnsafeRawPointer(newline)) + 1
        fragment = Data()
      }
      while pos < bytes.count, let found = memchr(base.advanced(by: pos), 10, bytes.count - pos) {
        let end = base.distance(to: UnsafeRawPointer(found))
        let line = self[(startIndex + pos)..<(startIndex + end)]
        if fragment.isEmpty {
          try body(line)
        } else {
          join(line)
          try body(fragment)
          fragment.removeAll(keepingCapacity: fragment.count <= 262144)
        }
        pos = end + 1
      }
      if pos < bytes.count {
        join(self[(startIndex + pos)...])
      }
    }
  }
}
