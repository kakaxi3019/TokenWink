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
  package var remainingPercent: Double { 100 * Double(remaining) / Double(limit) }
  package var usedPercent: Double { 100 * Double(min(used, limit)) / Double(limit) }
  package var usedDisplay: String { String(format: "%.1f%%", usedPercent) }
}

package struct Usage: Equatable {
  // Keep raw cumulative counters for turn deltas and ledger reconciliation.
  package let total: Counts
  var scope = History.Scope.session
  package var isBranch: Bool { scope != .session }
  var response: ResponseUsage?
  var responseBase: Counts?
  var responseCalls: Int?
  package var isSnapshot = false
  var measuredTotal: Counts? {
    guard let response else { return nil }
    switch scope {
    case .session: return response.total
    case .branch: return responseBase.flatMap { response.total.minus($0) }
    case .unresolved: return nil
    }
  }
  package var sessionTotal: Counts? {
    if let measuredTotal, let rawSession, measuredTotal.minus(rawSession) != nil { return measuredTotal }
    return rawSession
  }
  private var rawSession: Counts? {
    switch scope {
    case .session: return total
    case .branch(let base): return total.minus(base)
    case .unresolved: return nil
    }
  }
  package var sessionTitle: String {
    isBranch ? tr("分支累计", "Branch") : tr("会话累计", "Session")
  }
  package var last: Counts?
  package var turnID: String?
  package let context: ContextUsage?
  package var turn: Counts?
  package var turnCalls: Int?
  package var turnDurationMS: Int?
  package var firstTokenMS: Int?
  package var firstTokenLabel: String? {
    guard let ms = firstTokenMS else { return nil }
    return ms < 1000 ? "\(ms) ms" : String(format: "%.3f s", Double(ms) / 1000)
  }
  package var turnDurationLabel: String? {
    guard let ms = turnDurationMS, ms > 0 else { return nil }
    return ms < 1000 ? "<1s" : TurnClock.format(seconds: ms / 1000)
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

// Read patches newest first. A model found *before* an effort-only patch
// can only fill the gap if its own provider matches the newer one.
struct SettingsScan {
  struct State {
    var provider, model, effort, cwd: String?
    var patched = false

    var source: Source? {
      if patched && model == nil && provider?.lowercased() == "openai" { return .unknown }
      let hint = Source(provider: provider, model: model)
      return provider == nil && hint == .unknown ? nil : hint
    }

    func apply(to usage: inout Usage?) {
      if model != nil || patched {
        usage?.settings = SessionSettings(model: model, effort: effort, cwd: cwd)
      } else {
        usage?.settings = nil
      }
      usage?.source = source
    }
  }
  var state = State()
  private var anchor: State?
  private(set) var resolved = false

  mutating func consume(_ event: LogEvent) {
    guard !resolved else { return }
    let p = event.payload
    if event.type == "session_meta" {
      finish(with: State(provider: p.model_provider?.lowercased()))
    } else if event.type == "turn_context", state.model == nil, let model = p.model {
      state.model = model
      state.effort = state.effort ?? p.effort
      state.cwd = state.cwd ?? p.cwd
    } else if p.type == "thread_settings_applied" {
      guard let patch = p.thread_settings else {
        // A settings event in an unfamiliar format is a source boundary.
        // Keep only newer evidence, never a prior account's lookup permission.
        invalidate()
        return
      }
      if state.model == nil {
        state.patched = true
        state.model = patch.model
        state.effort = state.effort ?? patch.reasoning_effort
        state.cwd = state.cwd ?? patch.cwd
      }
      guard let provider = patch.model_provider_id else { return }
      if let anchor, anchor.provider != provider {
        state = anchor
        resolved = true
      } else {
        state.provider = provider
        if state.model != nil { resolved = true }
        else if anchor == nil { anchor = state }
      }
    }
  }

  mutating func invalidate() {
    guard !resolved else { return }
    state = anchor ?? State(patched: true)
    resolved = true
  }

  mutating func finish(with prior: State) {
    guard !resolved else { return }
    resolved = true
    if let anchor, anchor.provider != prior.provider {
      state = anchor
      return
    }
    state.provider = state.provider ?? prior.provider
    if state.model == nil {
      state.model = prior.model
      state.effort = state.effort ?? prior.effort
      state.patched = state.patched || prior.patched
    }
    state.cwd = state.cwd ?? prior.cwd
  }
}

// Reverse scans must distinguish the current provider from the one that
// produced a snapshot. A switch back to OpenAI cannot re-label older data.
struct QuotaScan {
  private(set) var sample: Quota?
  private(set) var cleared = false
  private var origin = SettingsScan()
  var complete: Bool { cleared || (sample != nil && origin.resolved) }
  var needsOrigin: Bool { sample != nil && !origin.resolved }

  mutating func clear() {
    cleared = true
    sample = nil
  }

  mutating func consume(_ event: LogEvent, line: Data) {
    guard !complete else { return }
    let p = event.payload
    if sample != nil {
      origin.consume(event)
    } else if p.type == "token_count" {
      if p.clearsQuota { clear() }
      else { sample = event.quota(from: line) }
    } else if p.type == "thread_settings_applied" || event.type == "turn_context" {
      let patch = p.thread_settings
      if p.type == "thread_settings_applied" && patch == nil { clear(); return }
      // Any intervening non-official route breaks continuity, even for
      // identical model names or multiple switches in a single append.
      if Source(provider: patch?.model_provider_id ?? "openai", model: patch?.model ?? p.model) != .openAI {
        clear()
      }
    }
  }

  mutating func finish(with prior: SettingsScan.State, requireOrigin: Bool = false) {
    guard sample != nil else { return }
    origin.finish(with: prior)
    if let source = origin.state.source {
      if source != .openAI { clear() }
    } else if requireOrigin || origin.state.patched {
      clear()
    }
  }
}

// One cursor per monitored file. Revisit an unterminated last line on append.
package final class UsageReader {
  private var path: URL?, boundary: UInt64 = 0
  private var modified: Date? { lastStamp?.modified }
  private var value: Usage?
  private var settings = SettingsScan.State()
  private var revokedQuota = false
  private var pendingSettings = false
  private(set) var lastStamp: LogFileStamp?
  private var snapshot: Usage?
  private var pendingRun = ResponseRun()
  private var visibleValue: Usage? {
    guard var row = value ?? snapshot else { return nil }
    if let response = row.response, response.turnID == row.turnID, !row.isSnapshot,
      row.turn.map({ response.turn.minus($0) != nil }) ?? true {
      row.turn = response.turn
      row.turnCalls = row.responseCalls
      row.last = response.call
    }
    if !running { row.isSnapshot = false }
    if snapshot != nil { row.last = nil }
    guard pendingSettings else { return row }
    row.source = .unknown
    row.quota = nil
    row.settings = nil
    return row
  }
  // A partial background read can follow appends but never seed the selected chat.
  private var backgroundOnly = false
  private var unknownActivity = false
  private var expired = false
  var limited: Bool { !unavailable && unknownActivity }
  var activityUncertain: Bool { (unavailable && !expired) || limited || deferredURL != nil }
  // Route changes can precede the first usage sample. Never authorize a lookup
  // from a cached record while the current log is unavailable or incomplete.
  package var confirmedSource: Source {
    guard !unavailable, !pendingSettings, deferredURL == nil, !backgroundOnly else { return .unknown }
    return value?.source ?? settings.source ?? .unknown
  }
  // Reuse the sibling activity scan to invalidate shared quota between polls.
  // A skipped or incomplete scan says nothing about a separate tail read.
  func invalidatesSharedQuota(_ stamp: LogFileStamp?) -> Bool {
    // An expired activity cursor can veto the exact version it read, but
    // never a newer snapshot from a later, confirmed switch back to OpenAI.
    guard !unavailable || (expired && lastStamp != nil && lastStamp == stamp),
      deferredURL == nil, !backgroundOnly else { return false }
    return revokedQuota || pendingSettings || (value?.source ?? settings.source) != .openAI
  }
  func sharedQuota(at stamp: LogFileStamp) -> Quota? {
    guard lastStamp == stamp, !backgroundOnly, deferredURL == nil,
      !invalidatesSharedQuota(stamp), !unavailable || expired else { return nil }
    return value?.quota
  }
  private var baseline: Counts?
  private var running = false
  private var completedID: String?
  var activeID: String? { running ? startedID : nil }
  var confirmedCompletion: String? {
    guard !unavailable, deferredURL == nil, !running, completedID == startedID else { return nil }
    return completedID
  }
  private var tools = ToolActivity()
  var activityDeadline: Date? {
    guard let modified else { return nil }
    let ordinary = modified.addingTimeInterval(TurnClock.freshness)
    return max(ordinary, tools.deadline ?? ordinary)
  }
  package func active(at now: Date) -> Bool {
    guard running, !needsProgress, !unavailable, deferredURL == nil, let modified else { return false }
    return now.timeIntervalSince(modified) >= -5 && now < (activityDeadline ?? .distantPast)
  }

  // Only a turn we actually counted can become quiet. Stale files discovered
  // at startup remain unopened. A quiet watch expires even if metadata changes.
  private var observedWrite: Date?
  private var needsProgress = false
  private static let itemCompleted = Data(#""item_completed""#.utf8)
  func observeActivity(running counted: Bool, at now: Date) -> Date? {
    if counted {
      observedWrite = activeID?.isEmpty == false ? modified : nil
      return nil
    }
    guard let write = observedWrite, running, !unavailable || expired, deferredURL == nil,
      now.timeIntervalSince(write) >= TurnClock.freshness else {
      observedWrite = nil
      return nil
    }
    needsProgress = true
    let until = write.addingTimeInterval(30 * 60)
    guard now < until else { observedWrite = nil; return nil }
    return until
  }
  private var hasStart = false
  private var turnID: String?
  private var startedID: String?
  private var startedAt: Int?
  func clock(at now: Date) -> TurnClock? {
    guard active(at: now), let modified, let startedAt else { return nil }
    return TurnClock(startedAt: startedAt, modified: modified, deadline: activityDeadline,
      waitDeadline: tools.waitDeadline)
  }
  package private(set) var bytesRead = 0
  package private(set) var revision = 0
  private let chunk: Int
  private let launched: Date?
  private var checkedTail: LogFileStamp?
  package init(chunk: Int = 32768, launched: Date? = nil) {
    self.chunk = max(1, chunk)
    self.launched = launched
  }

  // After a TokenWink restart, probe each eligible stale rollout once.
  // Never walk an entire old chat just to look for a possible wait.
  private func mayBeWaiting(_ url: URL, stamp: LogFileStamp, now: Date) -> Bool {
    guard checkedTail != stamp, url.lastPathComponent.hasPrefix("rollout-"),
      stamp.modified >= (launched ?? .distantPast),
      now.timeIntervalSince(stamp.modified) < Double(ToolActivity.maxWaitMS) / 1000 + ToolActivity.grace,
      let file = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? file.close() }
    let count = min(8192, Int(stamp.size))
    guard (try? file.seek(toOffset: stamp.size - UInt64(count))) != nil,
      let tail = try? file.read(upToCount: count), tail.count == count else { return false }
    bytesRead += count
    checkedTail = stamp
    var probe = ToolActivity()
    for line in tail.logLines().dropFirst(stamp.size > count ? 1 : 0).reversed() {
      probe.collect(line, modified: stamp.modified, launched: launched)
    }
    return probe.hasWaitCandidate(at: now)
  }
  package private(set) var deferredURL: URL?
  package private(set) var unavailable = false
  package func read(_ url: URL, activeAt now: Date? = nil, cancelled: () -> Bool = { false })
    -> Usage?
  {
    let resume = deferredURL == url
    deferredURL = nil
    unavailable = true
    expired = false
    do {
      guard let stamp = LogFileStamp(url) else { return nil }
      let n = stamp.size, id = stamp.inode, date = stamp.modified
      // The background activity check shares this lstat with the incremental reader.
      if let now {
        let age = now.timeIntervalSince(date)
        // Reuse confirmed waits without reading any bytes on idle checks.
        let retained = age >= TurnClock.freshness && url == path && stamp == lastStamp
          && running && !needsProgress && now < (tools.deadline ?? .distantPast)
        expired = age >= TurnClock.freshness && !retained
        if expired && (url != path || stamp != lastStamp) { observedWrite = nil }
        if expired && lastStamp == nil && mayBeWaiting(url, stamp: stamp, now: now) {
          expired = false
        }
        guard age >= -5 && !expired else { return nil }
      }
      let same = url == path && id == lastStamp?.inode && (now != nil || !backgroundOnly)
      if same && stamp == lastStamp {
        unavailable = false
        return visibleValue
      }
      let append = same && n > (lastStamp?.size ?? 0)
      // A write can race the expiry timer. Neither touching a file nor
      // changing session settings is evidence that an old turn resumed.
      let checkProgress = needsProgress
        || observedWrite.map { date.timeIntervalSince($0) >= TurnClock.freshness } == true
      var progressed = false
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let floor = append ? boundary : 0
      var hints = SettingsScan()
      var metadataOnly = false
      var originLimit = Int.max
      var start = false
      // The latest start is not known until we pass its terminal events in
      // reverse. Keep only the newest end per ID after that start.
      var endings = [String: LogEvent]()
      var latestTurnID: String?
      var latestStartedID: String?
      var latestStart: Int?
      var toolScan = ToolActivity()
      var before: Counts?
      // In reverse order, count transitions between cumulative usage samples.
      // One final comparison joins the oldest sample to the previous read or turn.
      var responses = ResponseRun()
      var olderResponse: ResponseUsage?
      var seekingResponse = false
      var previousSample = false
      var earliest: Usage?
      var transitions = 0
      var monotonic = true
      var quota = QuotaScan()
      var atEnd = true
      var pending = false
      var end = n
      var carry = Data()
      var carryBytes = 0
      var found: Usage?
      var next: UInt64?
      // Cap background work, not the selected chat. The foreground caller
      // checks cancellation each block and revalidates the route every 4 MiB.
      let lookback = 16 * 1024 * 1024
      let initialLimit = now == nil ? Int.max : bytesRead + lookback
      var budget = initialLimit
      var truncated = false
      scan: while end > floor {
        if cancelled() { return nil }
        if bytesRead >= originLimit {
          quota.clear()
          break
        }
        if bytesRead >= budget {
          // A cold sibling can land in the middle of a large tool output.
          // Continue from this exact cursor once, including the split record.
          // Never widen a metadata-only search or rescan on each append.
          guard now != nil, !start, budget == initialLimit else {
            truncated = true
            break
          }
          budget += lookback
        }
        if !append && now == nil && !resume && found == nil && n - end >= 2 * 1024 * 1024 {
          // Yield before a deep search so navigation can supersede it.
          deferredURL = url
          unavailable = false
          return nil
        }
        let remaining = min(budget, originLimit) - bytesRead
        let count = Int(min(end - floor, UInt64(min(chunk, remaining))))
        end -= UInt64(count)
        try file.seek(toOffset: end)
        guard let block = try autoreleasepool(invoking: { try file.read(upToCount: count) }),
          block.count == count else { return nil }
        bytesRead += count
        var lines = block.logLines()
        if next == nil, lines.count > 1 {
          next = end + UInt64(count - lines[lines.count - 1].count)
        }
        // Join only the split record. Do not copy or scan the rest of the block again.
        let last = lines.count - 1
        let length = lines[last].count + carryBytes
        if !carry.isEmpty { lines[last].append(carry) }
        // Re-read only plausible metadata, never buffer a whole tool result.
        if (last > 0 || end == floor), length > lines[last].count,
          length <= History.headerLimit, length <= min(budget, originLimit) - bytesRead,
          lines[last].hasContextHeader
        {
          let offset = end + UInt64(count + carryBytes - length)
          try file.seek(toOffset: offset)
          guard let full = try file.read(upToCount: length), full.count == length else { return nil }
          bytesRead += length
          lines[last] = full
        }
        if end > floor {
          carryBytes = last == 0 ? length : lines[0].count
          carry = Data(lines[0].prefix(262144))
        }
        for line in lines.dropFirst(end > floor ? 1 : 0).reversed() {
          let tail = atEnd
          atEnd = false
          if !start || seekingResponse, let record = ResponseUsage.read(line) {
            if seekingResponse {
              olderResponse = record
              seekingResponse = false
              if metadataOnly && hints.resolved && !quota.needsOrigin { break scan }
            } else { responses.prepend(record) }
            continue
          }
          if !start && n - end <= UInt64(65536 + chunk) {
            toolScan.collect(line, modified: date, launched: launched)
          }
          guard line.mayAffectUsage || (checkProgress && append && !progressed
            && line.prefix(512).range(of: Self.itemCompleted) != nil) else { continue }
          guard let event = try? JSONDecoder().decode(LogEvent.self, from: line) else {
            if line.hasSettingsHeader {
              // Revisit an unfinished settings write on append. Keep the last
              // committed state for effort-only patches, but hide it meanwhile.
              if tail { pending = true }
              else {
                hints.invalidate()
                if !quota.complete { quota.clear() }
              }
            }
            continue
          }
          let p = event.payload
          // The cursor revisits a last line without a newline. Its JSON
          // object must actually finish in the newly appended bytes.
          if checkProgress, append, event.type == "event_msg", p.type == "item_completed",
            p.turn_id == startedID, startedID?.isEmpty == false,
            let close = line.lastIndex(of: UInt8(ascii: "}")),
            end + UInt64(close) >= (lastStamp?.size ?? n) {
            progressed = true
          }
          hints.consume(event)
          quota.consume(event, line: line)
          if metadataOnly {
            if hints.resolved {
              if seekingResponse && originLimit != Int.max { continue }
              guard quota.needsOrigin else { break scan }
              if originLimit == Int.max { originLimit = bytesRead + 65536 }
            }
            continue
          }
          switch p.type {
          case "task_complete", "turn_aborted":
            if !start {
              let id = p.turn_id ?? ""
              if endings[id] == nil { endings[id] = event }
            }
            continue
          case "task_started":
            if !start {
              latestTurnID = p.turn_id ?? event.timestamp
              latestStartedID = event.type == "event_msg" ? p.turn_id : nil
              if latestStartedID?.isEmpty == false { latestStart = p.started_at }
            }
            start = true
            continue
          case "token_count": break
          default: continue
          }
          guard let u = Usage(event) else { continue }
          if checkProgress, append, u.last != nil, event.type == nil || event.type == "event_msg",
            p.turn_id == nil || p.turn_id == startedID,
            value.map({ u.total.sum > $0.total.sum && u.total.minus($0.total) != nil }) ?? true {
            progressed = true
          }
          if found == nil && start {
            previousSample = true
            seekingResponse = !append && responses.latest == nil && url.lastPathComponent.hasPrefix("rollout-")
          }
          if found == nil { found = u }
          if found?.last == nil && found?.total == u.total { found?.last = u.last }
          if start {
            if before == nil { before = u.total }
            // Look past a context-only boundary for the previous real call.
            if found?.last != nil || found?.total != u.total {
              // A new turn's settings cannot authenticate the previous turn's
              // quota. Bound any extra lookback and never count earlier calls.
              let seekSettings = !hints.resolved && (hints.state.patched
                || hints.state.model != nil || url.lastPathComponent.hasPrefix("rollout-"))
              if !seekSettings {
                guard quota.needsOrigin || seekingResponse else { break scan }
                originLimit = bytesRead + 65536
              }
              metadataOnly = true
            }
            continue
          }
          if let newer = earliest?.total {
            if newer.sum > u.total.sum { transitions += 1 }
            if newer.minus(u.total) == nil { monotonic = false }
          }
          earliest = u
        }
      }
      let first = end == floor && before == nil && (start || (append && hasStart)) ? earliest : nil
      var initialBase = first.flatMap { sample -> Counts? in
        guard let last = sample.last else { return sample.total }
        return sample.total.minus(last)
      }
      var headerProvider: String?
      var inherited = append ? snapshot : nil
      if now == nil, start, found == nil, (!append || value == nil), latestStartedID != nil,
        endings.isEmpty {
        inherited = try? History.previousSnapshot(url, file: file, cancelled: cancelled)
        if cancelled() { return nil }
        inherited?.isSnapshot = true
        inherited?.turnID = latestTurnID
      }
      var offset = append ? (value ?? inherited)?.responseBase : nil
      if (found != nil || (start && inherited != nil)) && !truncated {
        let scope: History.Scope
        if append, let value { scope = value.scope }
        else {
          scope = try History.scope(of: url, file: file, first: first,
            turnBase: { initialBase = $0 }, provider: { name in
              headerProvider = name
            }, responseBase: { offset = $0 }, cancelled: cancelled)
        }
        found?.scope = scope
        inherited?.scope = scope
        inherited?.responseBase = offset
        if scope == .unresolved { inherited = nil }
      }
      backgroundOnly = truncated || (append && backgroundOnly)
        || (now != nil && start && found == nil && (!append || value == nil))
      let previousID = startedID
      if !append || truncated {
        revision += 1
        // Do not carry a baseline across replacement, truncation or a skipped gap.
        value = nil
        completedID = nil
        running = false
        baseline = nil
        hasStart = false
        turnID = nil
        startedID = nil
        startedAt = nil
      }
      if start {
        hasStart = true
        turnID = latestTurnID
        startedID = latestStartedID
        startedAt = latestStart
        baseline = before ?? (append ? value?.total : nil)
      }
      // An untagged legacy end may stop a legacy timer, but cannot confirm
      // completion of an identified turn. Ignore late ends from older turns.
      let ending = endings[startedID ?? ""]
      let endPayload = ending?.payload
      let ended = hasStart && ending != nil &&
        (endPayload?.started_at == nil || startedAt == nil || endPayload?.started_at == startedAt)
      let completion = ended && ending?.type == "event_msg" && endPayload?.type == "task_complete"
        && startedID?.isEmpty == false ? endPayload : nil
      unknownActivity = !start && (truncated || (append && unknownActivity))
      if hasStart && baseline == nil && (!append || value == nil) && !truncated {
        baseline = initialBase
      }
      var result = found ?? (append ? value : nil)
      if append, result?.last == nil, result?.total == value?.total { result?.last = value?.last }
      result?.turnID = turnID
      // Keep the timestamp fallback for identity only. Timing requires an explicit ID pair.
      if let completion, let duration = completion.duration_ms, duration > 0 {
        result?.turnDurationMS = duration
        result?.firstTokenMS = completion.time_to_first_token_ms.flatMap {
          $0 > 0 && $0 <= duration ? $0 : nil
        }
      } else {
        let keep = append && !start && !ended
        result?.turnDurationMS = keep ? value?.turnDurationMS : nil
        result?.firstTokenMS = keep ? value?.firstTokenMS : nil
      }
      var priorSettings = append && !truncated ? settings : SettingsScan.State()
      if priorSettings.provider == nil && !priorSettings.patched {
        priorSettings.provider = headerProvider?.lowercased()
      }
      quota.finish(with: priorSettings)
      if !append || truncated || quota.cleared || quota.sample != nil { revokedQuota = quota.cleared }
      let report = quota.sample ?? (append && !revokedQuota ? value?.quota : nil)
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
      if append && !truncated && !hints.resolved && !hints.state.patched
        && hints.state.model == nil && value != nil
      {
        result?.settings = value?.settings
        result?.source = value?.source
      } else {
        hints.finish(with: priorSettings)
        settings = hints.state
        settings.apply(to: &result)
      }
      // Never sum the two streams. Use the independently validated response
      // counters for display and keep raw gauge totals for incremental deltas.
      let previous = append && !truncated ? value : nil
      result?.responseBase = offset
      if append && !start && !truncated { responses.join(pendingRun) }
      pendingRun = result == nil && !ended ? responses : ResponseRun()
      if let latest = responses.latest, latest.turnID == startedID, monotonic, !truncated,
        url.lastPathComponent.hasPrefix("rollout-"),
        url.lastPathComponent.dropFirst(28).prefix(36).lowercased() == latest.session.lowercased(),
        let count = responses.count(after: previous?.response, priorCalls: previous?.responseCalls) {
        result?.response = latest
        result?.responseCalls = count
      } else if let olderResponse, olderResponse.call == result?.last,
        url.lastPathComponent.dropFirst(28).prefix(36).lowercased() == olderResponse.session.lowercased() {
        result?.response = olderResponse
      } else if result?.total == previous?.total || (found?.last != nil && found?.last == previous?.response?.call) {
        result?.response = previous?.response
        result?.responseCalls = previous?.responseCalls
      }
      if start || found != nil {
        let waiting = start && (previousSample || found == nil) && result?.response?.turnID != startedID
        result?.isSnapshot = waiting
      }
      result?.turnCalls = calls
      result?.turn = turn
      result?.quota = report
      if start || ended {
        completedID = completion?.turn_id
        running = !ended
      }
      if running {
        let priorTools = append && !start && !truncated && n - floor <= 65536 ? tools : nil
        if toolScan.commit(previous: priorTools, turn: startedID, modified: date), append {
          progressed = true
        }
        tools = toolScan
      } else { tools = ToolActivity() }
      snapshot = result == nil && running ? inherited : nil
      needsProgress = checkProgress && running && startedID == previousID && !progressed
      if !same || !running || startedID != previousID { observedWrite = nil }
      path = url
      boundary = next ?? (truncated ? n : floor)
      unavailable = false
      pendingSettings = pending
      lastStamp = stamp
      value = result
      return visibleValue
    } catch { return nil }
  }
}
