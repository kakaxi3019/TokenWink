import Foundation

package struct Counts: Equatable {
  package let input, output, cache: Int
  package var sum: Int { input + output }
  func minus(_ other: Counts) -> Counts? {
    Counts(input - other.input, output - other.output, cache - other.cache)
  }
  package var missed: Int { input - cache }
  package var rate: String {
    guard input > 0 else { return "—" }
    let percent = 100 * Double(cache) / Double(input)
    if cache > 0 && percent < 0.05 { return "<0.1%" }
    if cache < input && percent >= 99.95 { return ">99.9%" }
    return String(format: "%.1f%%", percent)
  }
  init?(_ raw: Any?) {
    guard let d = raw as? [String: Any], let i = d["input_tokens"] as? Int,
      let o = d["output_tokens"] as? Int, let c = d["cached_input_tokens"] as? Int
    else { return nil }
    self.init(i, o, c)
  }
  init?(_ i: Int, _ o: Int, _ c: Int) {
    guard i >= 0, o >= 0, i <= Int.max - o, c >= 0, c <= i else { return nil }
    input = i
    output = o
    cache = c
  }
}

package struct ContextUsage: Equatable {
  package let used, limit: Int
  package var remaining: Int { max(0, limit - used) }
  package var percent: Double { 100 * Double(remaining) / Double(limit) }
  package var display: String { String(format: "%.1f%%", percent) }
}

package struct Usage: Equatable {
  package let total: Counts
  package var last: Counts?
  package var turnID: String?
  package let context: ContextUsage?
  package var turn: Counts?
  package var turnCalls: Int?
  package var turnDurationMS: Int?
  package var turnDurationLabel: String? {
    guard let ms = turnDurationMS, ms > 0 else { return nil }
    let seconds = ms / 1000
    if seconds == 0 { return "<1s" }
    if seconds < 60 { return "\(seconds)s" }
    if seconds < 3600 { return "\(seconds / 60)m \(seconds % 60)s" }
    return "\(seconds / 3600)h \(seconds / 60 % 60)m"
  }
  package var api: APIValue?
  package var source: Source?
  package var settings: SessionSettings?
  package var quota: Quota?
  package init?(_ line: Data) {
    guard let event = try? JSONDecoder().decode(LogEvent.self, from: line) else { return nil }
    self.init(event)
    quota = event.quota(from: line)
  }
  init?(_ event: LogEvent) {
    guard event.payload.type == "token_count", let info = event.payload.info,
      let total = info.total_token_usage.counts, let last = info.last_token_usage.counts
    else { return nil }
    self.total = total
    // A compaction snapshot can report a new context size but no model call.
    self.last = last.sum > 0 ? last : nil
    if let limit = info.model_context_window, limit > 0,
      let used = info.last_token_usage.total_tokens, used >= 0
    {
      context = ContextUsage(used: used, limit: limit)
    } else {
      context = nil
    }
  }
}

// Split byte ranges, avoiding Foundation Data's per-byte collection overhead.
// Preserve the leading fragment for reverse scans and the trailing one for forward scans.
extension Data {
  func logLines() -> [Data] {
    withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
      guard let base = bytes.baseAddress else { return [self] }
      var rows = [Data]()
      var pos = 0
      while pos < count, let found = memchr(base.advanced(by: pos), 10, count - pos) {
        let end = base.distance(to: UnsafeRawPointer(found))
        rows.append(self[(startIndex + pos)..<(startIndex + end)])
        pos = end + 1
      }
      rows.append(self[(startIndex + pos)...])
      return rows
    }
  }
}

// One cursor per monitored file. Revisit an unterminated last line on append.
package final class UsageReader {
  private var path: URL?, inode: UInt64 = 0, size: UInt64 = 0, modified: Date?, boundary: UInt64 = 0
  private var value: Usage?
  private var baseline: Counts?
  private var running = false
  package func active(at now: Date) -> Bool {
    guard running, !unavailable, deferredURL == nil, let modified else { return false }
    return (-5..<300).contains(now.timeIntervalSince(modified))
  }
  private var hasStart = false
  private var turnID: String?
  private var startedID: String?
  package private(set) var bytesRead = 0
  package private(set) var revision = 0
  private let chunk: Int
  package init(chunk: Int = 32768) { self.chunk = max(1, chunk) }
  package private(set) var deferredURL: URL?
  package private(set) var unavailable = false
  package func read(_ url: URL, activeAt now: Date? = nil, cancelled: () -> Bool = { false })
    -> Usage?
  {
    let resume = deferredURL == url
    deferredURL = nil
    unavailable = true
    do {
      var info = stat()
      guard
        url.withUnsafeFileSystemRepresentation({ path in
          path.map { lstat($0, &info) == 0 } ?? false
        }), info.st_size >= 0
      else { return nil }
      let n = UInt64(info.st_size)
      let id = info.st_ino
      let date = Date(
        timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec)
          / 1e9)
      // The background activity check shares this lstat with the incremental reader.
      if let now {
        guard (info.st_mode & S_IFMT) == S_IFREG,
          (-5..<300).contains(now.timeIntervalSince(date))
        else { return nil }
      }
      let same = url == path && id == inode
      if same && n == size && date == modified {
        unavailable = false
        return value
      }
      let append = same && n > size
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let floor = append ? boundary : 0
      var source: Source?
      var sessionSettings: SessionSettings?
      var start = false
      var activity: Bool?
      var latestTurnID: String?
      var latestStartedID: String?
      var completion: (id: String, ms: Int)?
      var before: Counts?
      // In reverse order, count transitions between cumulative usage samples.
      // One final comparison joins the oldest sample to the previous read or turn.
      var earliest: Usage?
      var transitions = 0
      var monotonic = true
      var quota: Quota?
      var end = n
      var carry = Data()
      var found: Usage?
      var next: UInt64?
      // A cold read seeks back to the last turn boundary. Bound that extra
      // work for very long tasks or older clients without task markers.
      scan: while end > floor {
        if cancelled() { return nil }
        if !append {
          if found != nil && n - end >= 16 * 1024 * 1024 { break }
          if !resume && found == nil && n - end >= 2 * 1024 * 1024 {
            // Yield before a deep search so navigation can supersede it.
            deferredURL = url
            unavailable = false
            return nil
          }
        }
        let count = Int(min(end - floor, UInt64(chunk)))
        end -= UInt64(count)
        try file.seek(toOffset: end)
        guard let block = try file.read(upToCount: count), block.count == count else { return nil }
        bytesRead += count
        var lines = block.logLines()
        if next == nil, lines.count > 1 {
          next = end + UInt64(count - lines[lines.count - 1].count)
        }
        // Join only the split record. Do not copy or scan the rest of the block again.
        if !carry.isEmpty { lines[lines.count - 1].append(carry) }
        if end > floor { carry = Data(lines[0].prefix(262144)) }
        for line in lines.dropFirst(end > floor ? 1 : 0).reversed() {
          guard let event = LogEvent.read(line) else { continue }
          let p = event.payload
          if sessionSettings == nil, event.type == "turn_context", let model = p.model {
            sessionSettings = SessionSettings(model: model, effort: p.effort, cwd: p.cwd)
          }
          if source == nil, event.type == "session_meta" {
            source = Source(provider: p.model_provider, model: nil)
          }
          switch p.type {
          case "thread_settings_applied":
            if source == nil, let d = p.thread_settings {
              sessionSettings =
                sessionSettings
                ?? SessionSettings(
                  model: d.model, effort: d.reasoning_effort, cwd: d.cwd)
              source = Source(provider: d.model_provider_id, model: d.model)
            }
            continue
          case "task_complete", "turn_aborted":
            if activity == nil {
              activity = false
              if event.type == "event_msg", let id = p.turn_id, !id.isEmpty,
                let ms = p.duration_ms, ms > 0
              {
                completion = (id, ms)
              }
            }
            continue
          case "task_started":
            if activity == nil { activity = true }
            if !start {
              latestTurnID = p.turn_id ?? event.timestamp
              latestStartedID = event.type == "event_msg" ? p.turn_id : nil
            }
            start = true
            continue
          case "token_count": break
          default: continue
          }
          if quota == nil { quota = event.quota(from: line) }
          guard let u = Usage(event) else { continue }
          if found == nil { found = u }
          if found?.last == nil && found?.total == u.total { found?.last = u.last }
          if start {
            if before == nil { before = u.total }
            // Look past a context-only boundary for the previous real call.
            if found?.last != nil || found?.total != u.total { break scan }
            continue
          }
          if let newer = earliest?.total {
            if newer.sum > u.total.sum { transitions += 1 }
            if newer.minus(u.total) == nil { monotonic = false }
          }
          earliest = u
        }
      }
      if !append {
        revision += 1
        baseline = nil
        hasStart = false
        turnID = nil
        startedID = nil
      }
      if start {
        hasStart = true
        turnID = latestTurnID
        startedID = latestStartedID
        baseline = before ?? (append ? value?.total : nil)
      }
      if hasStart && baseline == nil && end == floor && (!append || value == nil),
        let first = earliest, let last = first.last
      {
        baseline = first.total.minus(last)
      }
      var result = found ?? (append ? value : nil)
      if append, result?.last == nil, result?.total == value?.total { result?.last = value?.last }
      result?.turnID = turnID
      // Keep the timestamp fallback for identity only. Timing requires an explicit ID pair.
      if let completion, completion.id == startedID {
        result?.turnDurationMS = completion.ms
      } else {
        result?.turnDurationMS = append && activity == nil ? value?.turnDurationMS : nil
      }
      let report = quota ?? (append ? value?.quota : nil)
      let continuing = append && !start && value != nil
      let prior = continuing ? value?.total : baseline
      let priorCalls: Int? = continuing ? value?.turnCalls : 0
      if let prior, let oldest = earliest?.total, oldest.minus(prior) == nil { monotonic = false }
      // A component can reset even when the sum grows. Do not silently recover
      // a partial turn on the next append; require a fresh task boundary.
      if !monotonic { baseline = nil }
      let turn = baseline.flatMap { result?.total.minus($0) }
      var calls: Int?
      if turn != nil, let prior, let priorCalls {
        calls = priorCalls + transitions + ((earliest?.total.sum ?? prior.sum) > prior.sum ? 1 : 0)
      }
      result?.settings = sessionSettings ?? (append ? value?.settings : nil)
      result?.source = source ?? (append ? value?.source : nil)
      result?.turnCalls = calls
      result?.turn = turn
      result?.quota = report
      running = activity ?? (append && running)
      path = url
      size = n
      inode = id
      modified = date
      boundary = next ?? floor
      unavailable = false
      value = result
      return value
    } catch { return nil }
  }
}
