import Foundation

package struct Counts: Equatable {
  package let input, output, cache: Int
  package var sum: Int { input + output }
  func minus(_ other: Counts) -> Counts? {
    Counts([
      "input_tokens": input - other.input, "output_tokens": output - other.output,
      "cached_input_tokens": cache - other.cache,
    ])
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
      let o = d["output_tokens"] as? Int, let c = d["cached_input_tokens"] as? Int,
      i >= 0, o >= 0, i <= Int.max - o, c >= 0, c <= i
    else { return nil }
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
  package var api: APIValue?
  package var source: Source?
  package var settings: SessionSettings?
  package var quota: Quota?
  package init?(_ line: Data) {
    guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
      return nil
    }
    self.init(row: row)
  }
  init?(row: [String: Any], includeQuota: Bool = true) {
    guard let p = row["payload"] as? [String: Any], p["type"] as? String == "token_count",
      let info = p["info"] as? [String: Any], let total = Counts(info["total_token_usage"]),
      let last = Counts(info["last_token_usage"])
    else { return nil }
    quota = includeQuota ? Quota(row) : nil
    self.total = total
    // A compaction snapshot can report a new context size but no model call.
    self.last = last.sum > 0 ? last : nil
    if let limit = info["model_context_window"] as? Int, limit > 0,
      let recent = info["last_token_usage"] as? [String: Any],
      let used = recent["total_tokens"] as? Int, used >= 0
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
    let ends = withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> [Int] in
      var offsets = [Int]()
      for i in bytes.indices where bytes[i] == 10 { offsets.append(i) }
      return offsets
    }
    var rows = [Data]()
    var start = startIndex
    for end in ends {
      rows.append(self[start..<(startIndex + end)])
      start = startIndex + end + 1
    }
    rows.append(self[start..<endIndex])
    return rows
  }
}

// A single cursor follows the selected file. Revisit an unterminated last line on append.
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
  package private(set) var bytesRead = 0
  package private(set) var revision = 0
  private let chunk: Int
  package init(chunk: Int = 32768) { self.chunk = max(1, chunk) }
  package private(set) var deferredURL: URL?
  package private(set) var unavailable = false
  package func read(_ url: URL, cancelled: () -> Bool = { false }) -> Usage? {
    let resume = deferredURL == url
    deferredURL = nil
    unavailable = true
    do {
      let a = try FileManager.default.attributesOfItem(atPath: url.path)
      guard let n = a[.size] as? UInt64, let id = a[.systemFileNumber] as? UInt64,
        let date = a[.modificationDate] as? Date
      else { return nil }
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
      let settings = Data("\"thread_settings_applied\"".utf8)
      let contextKey = Data(#""turn_context""#.utf8)
      let meta = Data("\"session_meta\"".utf8)
      var start = false
      var activity: Bool?
      let completed = Data("\"task_complete\"".utf8)
      let stopped = Data("\"turn_aborted\"".utf8)
      var latestTurnID: String?
      var before: Counts?
      // In reverse order, count transitions between cumulative usage samples.
      // One final comparison joins the oldest sample to the previous read or turn.
      var earliest: Usage?
      var transitions = 0
      var monotonic = true
      var quota: Quota?
      let marker = Data("\"task_started\"".utf8)
      var end = n
      var carry = Data()
      var found: Usage?
      var next: UInt64?
      let key = Data("\"token_count\"".utf8)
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
        guard var block = try file.read(upToCount: count), block.count == count else { return nil }
        bytesRead += count
        if next == nil, let i = block.lastIndex(of: 10) { next = end + UInt64(i + 1) }
        block.append(carry)
        var lines = block.logLines()
        // Cap fragments of huge unrelated tool outputs when crossing blocks.
        if end > floor { carry = Data(lines.removeFirst().prefix(262144)) }
        for line in lines.reversed() {
          // A turn can record its actual model without a thread settings event.
          if sessionSettings == nil, line.range(of: contextKey) != nil,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            row["type"] as? String == "turn_context",
            let p = row["payload"] as? [String: Any], let model = p["model"] as? String
          {
            sessionSettings = SessionSettings(
              model: model, effort: p["effort"] as? String,
              cwd: p["cwd"] as? String)
          }
          if source == nil, line.range(of: settings) != nil || line.range(of: meta) != nil,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let p = row["payload"] as? [String: Any]
          {
            if p["type"] as? String == "thread_settings_applied",
              let d = p["thread_settings"] as? [String: Any]
            {
              sessionSettings =
                sessionSettings
                ?? SessionSettings(
                  model: d["model"] as? String, effort: d["reasoning_effort"] as? String,
                  cwd: d["cwd"] as? String)
              source = Source(
                provider: d["model_provider_id"] as? String, model: d["model"] as? String)
            } else if row["type"] as? String == "session_meta" {
              source = Source(provider: p["model_provider"] as? String, model: nil)
            }
          }
          if activity == nil, line.range(of: completed) != nil || line.range(of: stopped) != nil,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let p = row["payload"] as? [String: Any],
            let kind = p["type"] as? String, kind == "task_complete" || kind == "turn_aborted"
          {
            activity = false
          }
          if line.range(of: marker) != nil,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let p = row["payload"] as? [String: Any], p["type"] as? String == "task_started"
          {
            if activity == nil { activity = true }
            if !start {
              latestTurnID = p["turn_id"] as? String ?? row["timestamp"] as? String
            }
            start = true
            continue
          }
          guard line.range(of: key) != nil,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
          else { continue }
          if quota == nil { quota = Quota(row) }
          guard let u = Usage(row: row, includeQuota: false) else { continue }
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
      }
      if start {
        hasStart = true
        turnID = latestTurnID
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
