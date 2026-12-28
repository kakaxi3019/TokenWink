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
  static func readHeader(_ file: FileHandle, limit: Int = headerLimit, cancelled: () -> Bool = { false }) throws
    -> Data
  {
    var data = Data()
    while data.count < limit {
      if cancelled() { throw CancellationError() }
      try Task.checkCancellation()
      guard let block = try file.read(upToCount: min(32768, limit - data.count)),
        !block.isEmpty
      else { return data }
      data.append(block)
      if block.contains(10) { return data }
    }
    throw Failure.incomplete
  }

  // Older indexes and log-only installations have no thread_source column.
  static func isAgent(_ url: URL) -> Bool {
    chatInfo(url).agent
  }

  static func chatInfo(_ url: URL) -> (agent: Bool, parent: String?) {
    guard let file = try? FileHandle(forReadingFrom: url) else { return (false, nil) }
    defer { try? file.close() }
    guard let data = try? readHeader(file),
      let meta = metadata(Data(data.prefix { $0 != 10 })) else { return (false, nil) }
    let kind = meta["thread_source"] as? String
    let agent = kind == "subagent" || kind == "guardian_review"
      || (meta["source"] as? [String: Any])?["subagent"] != nil
    // Ordinary forks also name a parent. Only an explicit attachment counts.
    guard !agent, meta["attached_thread"] as? Bool == true,
      let parent = meta["forked_from_id"] as? String, !parent.isEmpty else { return (agent, nil) }
    return (false, parent)
  }

  // UUIDv7 segment IDs encode the creation date. Check that directory and
  // the current one, without walking the entire sessions tree on a poll.
  private static func segment(_ thread: UUID, session: UUID, near url: URL,
    cancelled: () -> Bool) throws -> URL?
  {
    let directory = url.deletingLastPathComponent()
    var directories = [directory]
    let root = directory.deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    if root.lastPathComponent == "sessions", thread.uuidString.dropFirst(14).first == "7",
      let ms = UInt64(thread.uuidString.replacingOccurrences(of: "-", with: "").prefix(12), radix: 16)
    {
      let date = Date(timeIntervalSince1970: Double(ms) / 1000)
      let calendar = Calendar(identifier: .gregorian)
      let day = String(format: "%04d/%02d/%02d", calendar.component(.year, from: date),
        calendar.component(.month, from: date), calendar.component(.day, from: date))
      let path = root.appendingPathComponent(day)
      if path.path != directory.path,
        path.resolvingSymlinksInPath().path.hasPrefix(root.resolvingSymlinksInPath().path + "/")
      {
        directories.insert(path, at: 0)
      }
    }
    let suffix = (session.uuidString + (thread == session ? "" : "_" + thread.uuidString)
      + ".jsonl").lowercased()
    for folder in directories {
      if cancelled() { throw CancellationError() }
      guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [],
        options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants]) else { continue }
      for case let candidate as URL in files.prefix(4096) {
        let name = candidate.lastPathComponent
        if name.hasPrefix("rollout-"), name.dropFirst(28).lowercased() == suffix { return candidate }
      }
    }
    return nil
  }

  // A page can point to an archived or unavailable segment. In that case a
  // complete response record *in this turn* can independently verify the first
  // call. Never infer a new call from last_token_usage alone across a link.
  private struct FirstCall {
    var turn: String?
    var counts: Counts?

    mutating func observe(_ line: Data, in meta: [String: Any]) {
      guard let turn, !turn.isEmpty, line.count <= 16384,
        line.prefix(256).range(of: Self.marker) != nil,
        let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
        row["type"] as? String == "token_usage_record", let p = row["payload"] as? [String: Any],
        p["turn_id"] as? String == turn, let thread = meta["id"] as? String,
        p["thread_id"] as? String == thread,
        p["session_id"] as? String == (meta["session_id"] as? String ?? thread),
        (p["response_id"] as? String)?.isEmpty == false
      else { return }
      let usage = Counts(p["usage"])
      counts = usage == Counts(p["turn_token_usage"]) ? usage : nil
    }
    private static let marker = Data(#""token_usage_record""#.utf8)

    // Only needed for the first turn of a regular continuation. Forks already
    // stream the first page and collect this proof on that same pass.
    static func onPage(_ file: FileHandle, after end: Int, meta: [String: Any],
      cancelled: () -> Bool) throws -> Counts? {
      if cancelled() { throw CancellationError() }
      try file.seek(toOffset: UInt64(end + 1))
      guard let data = try file.read(upToCount: 262144) else { return nil }
      var call = FirstCall()
      for row in data.logLines() {
        if let p = LogEvent.read(row)?.payload {
          if p.type == "task_started" { call = FirstCall(turn: p.turn_id) }
          if p.type == "token_count", p.info != nil { return call.counts }
        } else {
          call.observe(row, in: meta)
        }
      }
      return nil
    }
  }

  // A replay carries a nonzero last call but no cumulative change. Read only
  // the linked header and a bounded tail ending at the declared byte offset.
  private static func baseline(_ first: Usage, meta: [String: Any], near url: URL,
    cancelled: () -> Bool, localCall: () throws -> Counts?) throws -> Counts?
  {
    guard let last = first.last else { return first.total }
    let inferred = first.total.minus(last)
    let owner = forkBoundary(meta) ? meta["forked_from_id"] : meta["session_id"] ?? meta["id"]
    guard let base = meta["history_base"] as? [String: Any],
      let raw = base["thread_id"] as? String, let thread = UUID(uuidString: raw),
      let end = base["end_byte_offset"] as? UInt64, end > 0,
      let owner = owner as? String, let session = UUID(uuidString: owner)
    else { return nil }
    // Keep the legacy estimate if the linked segment is offline or archived.
    guard let candidate = try segment(thread, session: session, near: url, cancelled: cancelled)
    else { return try localCall() == last ? inferred : nil }
    guard candidate.path != url.path, let stamp = LogFileStamp(candidate), stamp.size >= end,
      let file = try? FileHandle(forReadingFrom: candidate) else { return nil }
    defer { try? file.close() }
    do {
      let head = try readHeader(file, limit: Int(min(end, UInt64(headerLimit))), cancelled: cancelled)
      guard let newline = head.firstIndex(of: 10), let p = metadata(head[..<newline]),
        matches(p, session) else { return nil }
      let count = Int(min(end, 262144))
      try file.seek(toOffset: end - UInt64(count))
      guard let tail = try file.read(upToCount: count), tail.count == count, tail.last == 10
      else { return nil }
      for line in tail.logLines().dropFirst(end > count ? 1 : 0).reversed() {
        guard let event = LogEvent.read(line), event.type == "event_msg" || event.type == nil,
          let prior = Usage(event)?.total else { continue }
        return prior == first.total || prior == inferred ? prior : nil
      }
      return nil
    } catch is CancellationError { throw CancellationError() } catch { return nil }
  }

  // The first call on a new page can take minutes. Reuse only a confirmed
  // same-session snapshot, never the parent of a fork or bytes past the link.
  static func previousSnapshot(_ url: URL, file: FileHandle, cancelled: () -> Bool) throws -> Usage? {
    guard url.lastPathComponent.hasPrefix("rollout-") else { return nil }
    try file.seek(toOffset: 0)
    let header = try readHeader(file, cancelled: cancelled)
    guard let newline = header.firstIndex(of: 10), let meta = metadata(header[..<newline]),
      let link = try Link(meta),
      let session = UUID(uuidString: String(url.lastPathComponent.dropFirst(28).prefix(36))),
      matches(meta, session),
      let prior = try segment(link.thread, session: session, near: url, cancelled: cancelled),
      prior != url, let stamp = LogFileStamp(prior), stamp.size >= link.limit,
      let handle = try? FileHandle(forReadingFrom: prior) else { return nil }
    defer { try? handle.close() }
    let size = Int(min(link.limit, 262144))
    let head = try readHeader(handle, limit: Int(min(link.limit, UInt64(headerLimit))), cancelled: cancelled)
    guard let end = head.firstIndex(of: 10), let old = metadata(head[..<end]), matches(old, session),
      old["forked_from_id"] as? String == meta["forked_from_id"] as? String else { return nil }
    try handle.seek(toOffset: link.limit - UInt64(size))
    guard let tail = try handle.read(upToCount: size), tail.count == size, tail.last == 10 else { return nil }
    var sample: Usage?
    for line in tail.logLines().dropFirst(link.limit > size ? 1 : 0).reversed() {
      if let record = ResponseUsage.read(line), record.session.lowercased() == session.uuidString.lowercased() {
        if sample?.last == record.call || sample?.last == nil { sample?.response = record }
        break
      }
      if let event = LogEvent.read(line), let usage = Usage(event) {
        if sample != nil { break }
        sample = usage
      }
    }
    return sample
  }

  // Read only the beginning of a new fork. Never price or enumerate its parent's calls.
  static func scope(of url: URL, file: FileHandle, first: Usage?, turnBase: (Counts?) -> Void,
    provider: (String) -> Void = { _ in }, responseBase: (Counts) -> Void = { _ in },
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
    let atFork = forkBoundary(meta)
    if atFork, first != nil { turnBase(nil) }
    if !atFork, let first, meta["history_base"] is [String: Any] {
      turnBase(try baseline(first, meta: meta, near: url, cancelled: cancelled) {
        try FirstCall.onPage(file, after: end, meta: meta, cancelled: cancelled)
      })
    }
    guard meta["forked_from_id"] is String
    else { return .session }
    enum Stop: Error { case result(Scope) }
    var started = false
    var call = FirstCall()
    var scanned = 0
    var origin: [String: Any]? = atFork ? meta : nil
    func inspect(_ line: Data) throws {
      scanned += line.count
      if cancelled() { throw CancellationError() }
      guard scanned <= 16 * 1024 * 1024 else { throw Stop.result(.unresolved) }
      if origin == nil {
        guard let header = metadata(line), forkBoundary(header) else { throw Stop.result(.unresolved) }
        origin = header
        return
      }
      guard let event = LogEvent.read(line), event.type == "event_msg" || event.type == nil else {
        if let origin {
          if let record = ResponseUsage.read(line), record.session == origin["id"] as? String,
            record.turnID == call.turn, record.turn == record.call,
            let base = record.total.minus(record.call) { responseBase(base) }
          call.observe(line, in: origin)
        }
        return
      }
      if event.payload.type == "task_started" {
        started = true
        call = FirstCall(turn: event.payload.turn_id)
      }
      guard event.payload.type == "token_count", event.payload.info != nil else { return }
      guard let usage = Usage(event) else { throw Stop.result(.unresolved) }
      // A snapshot before the first task or a compaction contains no new call.
      if !started || usage.last == nil {
        if atFork { turnBase(usage.total) }
        throw Stop.result(.branch(usage.total))
      }
      guard let origin, let base = try baseline(usage, meta: origin, near: url,
        cancelled: cancelled, localCall: { call.counts }) else {
        throw Stop.result(.unresolved)
      }
      if atFork { turnBase(base) }
      throw Stop.result(.branch(base))
    }
    do {
      if !atFork {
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
    inspectPrefix: ((Data) -> Void)? = nil, onContinuation: () -> Void = {}, consume: (Data) throws -> Void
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
        // Latest-only export checks for a replay in raw blocks, without
        // decoding older messages. Never inspect bytes beyond the page link.
        var left = link.limit
        var fragment = Data()
        var first = true
        while left > 0 {
          try Task.checkCancellation()
          try autoreleasepool {
            guard let block = try stream.read(upToCount: Int(min(left, 262144))), !block.isEmpty
            else { throw Failure.incomplete }
            left -= UInt64(block.count)
            inspectPrefix?(block)
            if inspectPrefix != nil && !first {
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
              } else if inspectPrefix == nil {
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

  static func metadata(_ line: Data) -> [String: Any]? {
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
