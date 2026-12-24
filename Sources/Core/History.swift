import Foundation

// A pagination link names a segment, not necessarily the conversation UUID.
// Only follow links within the same conversation and stop at the declared byte boundary.
struct History {
  enum Failure: Error { case incomplete }
  private struct Link {
    let thread: UUID
    let limit: UInt64
    init?(_ payload: [String: Any]) throws {
      guard let raw = payload["history_base"], !(raw is NSNull) else { return nil }
      guard let base = raw as? [String: Any], let id = base["thread_id"] as? String,
        let key = UUID(uuidString: id), let limit = base["end_byte_offset"] as? UInt64
      else { throw Failure.incomplete }
      if limit == 0 { return nil }
      self.thread = key
      self.limit = limit
    }
  }

  static func load(before file: URL, root: URL, consume: (Data) throws -> Void) throws {
    let name = file.lastPathComponent
    guard name.hasPrefix("rollout-") else { return }
    let header = try FileHandle(forReadingFrom: file)
    defer { try? header.close() }
    guard let data = try header.read(upToCount: 262144),
      let end = data.firstIndex(of: 10), let meta = metadata(data[..<end]),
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
        var left = link.limit
        var fragment = Data()
        var first = true
        while left > 0 {
          try autoreleasepool {
            guard let block = try stream.read(upToCount: Int(min(left, 262144))), !block.isEmpty
            else { throw Failure.incomplete }
            left -= UInt64(block.count)
            try block.forEachRecord(fragment: &fragment) { line in
              if first {
                first = false
                guard let p = metadata(line), matches(p, id) else { throw Failure.incomplete }
                if let parent = try Link(p) { try visit(parent) }
              }
              try consume(line)
            }
          }
        }
        guard !first, fragment.isEmpty else { throw Failure.incomplete }
      }
    }
    try visit(link)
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
  // Slice whole records without copying large tool outputs. Retain at most 256 KiB across blocks.
  func forEachRecord(fragment: inout Data, _ body: (Data) throws -> Void) rethrows {
    try withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      guard let base = bytes.baseAddress else { return }
      var pos = 0
      while pos < bytes.count, let found = memchr(base.advanced(by: pos), 10, bytes.count - pos) {
        let end = base.distance(to: UnsafeRawPointer(found))
        let line = self[(startIndex + pos)..<(startIndex + end)]
        if fragment.isEmpty {
          try body(line)
        } else {
          fragment.append(line.prefix(262144 - fragment.count))
          try body(fragment)
          fragment.removeAll(keepingCapacity: true)
        }
        pos = end + 1
      }
      if pos < bytes.count {
        fragment.append(self[(startIndex + pos)...].prefix(262144 - fragment.count))
      }
    }
  }
}
