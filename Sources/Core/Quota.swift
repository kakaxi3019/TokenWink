import Foundation

package struct Quota: Equatable {
  package struct Window: Equatable {
    package let left: Double
    package let minutes: Int
    package let reset: Date
    init?(_ raw: Any?) {
      guard let d = raw as? [String: Any], let used = (d["used_percent"] as? NSNumber)?.doubleValue,
        used.isFinite, used >= 0, let length = (d["window_minutes"] as? NSNumber)?.doubleValue,
        let m = Int(exactly: length), m > 0,
        let time = (d["resets_at"] as? NSNumber)?.doubleValue, time > 0, time < 253_402_300_800
      else { return nil }
      left = max(0, 100 - used)
      minutes = m
      reset = Date(timeIntervalSince1970: time)
    }
    package var period: String {
      if minutes % 1440 == 0 { return tr("\(minutes/1440) 天", "\(minutes/1440)d") }
      if minutes % 60 == 0 { return tr("\(minutes/60) 小时", "\(minutes/60)h") }
      return tr("\(minutes) 分钟", "\(minutes)m")
    }
    package func percent(at now: Date) -> String {
      guard reset > now else { return "—" }
      return String(format: left.rounded() == left ? "%.0f%%" : "%.1f%%", left)
    }
    package func countdown(at now: Date) -> String {
      guard reset > now else { return tr("等待更新", "Awaiting update") }
      let n = Int(ceil(reset.timeIntervalSince(now) / 60))
      if n >= 1440 { return tr("\(n/1440)天 \(n%1440/60)时", "\(n/1440)d \(n%1440/60)h") }
      if n >= 60 { return tr("\(n/60)时 \(n%60)分", "\(n/60)h \(n%60)m") }
      return tr("\(n)分", "\(n)m")
    }
  }
  package let primary, secondary: Window?
  package let timestamp: Date
  // Match Codex's status labels (codex-rs/tui/src/subscription.rs).
  // Distinct wire IDs can share a label. Keep them separate in QuotaFeed.
  private static let labels = [
    "free": "Free", "go": "Go", "plus": "Plus",
    "prolite": "Pro 100", "pro": "Pro 200", "promax": "Pro 500",
    "team": "Business", "self_serve_business_usage_based": "Business",
    "self_serve_business_prolite": "Business Premium",
    "business": "Enterprise", "ent26": "Enterprise", "enterprise": "Enterprise",
    "enterprise_cbp_usage_based": "Enterprise",
    "enterprise_cbp_automation": "Enterprise (Automation)",
    "hc_consumption": "Enterprise", "law": "Enterprise", "finserv": "Enterprise",
    "edu": "Edu", "edu_plus": "Edu Plus", "edu_pro": "Edu Pro",
    "sci": "Academic Researchers", "sci_plus": "Academic Researchers Plus",
  ]
  fileprivate let planID: String?
  package var plan: String? { planID.flatMap { Self.labels[$0] } }
  // A history scan can see thousands of UTC snapshots. Keep the old
  // formatter as a compatibility fallback for alternate timestamp forms.
  private static let utcMillis = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
  private static let utcSeconds = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
  private static let wholeSeconds = ISO8601DateFormatter()
  private static let fractional: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions.insert(.withFractionalSeconds)
    return f
  }()
  package init?(_ row: [String: Any]) {
    guard let payload = row["payload"] as? [String: Any],
      payload["type"] as? String == "token_count",
      let limits = payload["rate_limits"] as? [String: Any],
      (limits["limit_id"] as? String ?? "codex") == "codex",
      let raw = row["timestamp"] as? String
    else { return nil }
    let fractional = raw.contains(".")
    let format = fractional ? Self.utcMillis : Self.utcSeconds
    let utc = raw.hasSuffix("Z") ? try? format.parse(raw) : nil
    guard let date = utc ?? (fractional ? Self.fractional : Self.wholeSeconds).date(from: raw)
    else { return nil }
    let code = (limits["plan_type"] as? String)?.lowercased()
    switch code {
    case "pro_lite": planID = "prolite"
    case "pro_max": planID = "promax"
    default: planID = code.flatMap { Self.labels[$0] == nil ? nil : $0 }
    }
    timestamp = date
    primary = Window(limits["primary"])
    secondary = Window(limits["secondary"])
  }
  // The server can place the weekly allowance in either slot. Preserve the two
  // positions until the next snapshot, even when one is waiting for a reset.
  package var windows: [Window] {
    switch (primary, secondary) {
    case let (a?, b?): return a.minutes <= b.minutes ? [a, b] : [b, a]
    case let (a?, nil), let (nil, a?): return [a]
    default: return []
    }
  }

  // Only explicit subscription tiers. Usage-based, academic and unrecognized
  // plans do not prove a paid subscription. Evaluate past calls at their own time.
  var subscriptionEvidence: Bool {
    switch planID {
    case "go", "plus", "prolite", "pro", "promax", "team", "self_serve_business_prolite":
      return (primary?.reset ?? .distantPast) > timestamp || (secondary?.reset ?? .distantPast) > timestamp
    default: return false
    }
  }

  package func supportsEstimate(at now: Date) -> Bool {
    // Expiration limits live gauges, not evidence recorded for a past call.
    subscriptionEvidence && timestamp.timeIntervalSince(now) <= 60
  }

  // The OpenAI provider alone does not establish a ChatGPT allowance (e.g. API keys).
  package func currentWindows(for source: Source, at now: Date) -> [Window] {
    guard source == .openAI, plan != nil, !isStale(at: now) else { return [] }
    return windows
  }

  package func activeWindows(for source: Source, at now: Date) -> [Window] {
    currentWindows(for: source, at: now).filter { $0.reset > now }
  }

  // History only. Never feed stale percentages into alerts or live indicators.
  package func history(at now: Date) -> String? {
    guard isStale(at: now), timestamp <= now else { return nil }
    let parts = windows.filter { $0.reset > now }
      .map { $0.period + " " + $0.percent(at: now) }
    return parts.isEmpty ? nil : parts.joined(separator: "  ·  ")
  }
  package func isStale(at now: Date) -> Bool {
    now.timeIntervalSince(timestamp) >= 900 || timestamp.timeIntervalSince(now) > 60
  }
}

// Quotas belong to the account. Use the newest observed report, never the sum
// of threads or a mix of windows from different reports.
package final class QuotaFeed {
  private struct Snapshot {
    let stamp: LogFileStamp?
    let quota: Quota?
  }
  private var owner: Owner?
  private var checked = Date.distantPast
  // One entry per source, including cleared samples. No separate account-wide
  // copy that could outlive a revocation in the originating log.
  private var cache = [URL: Snapshot]()
  package init() {}
  package func latest(_ recent: [Record], current: URL?, sample: Quota?, activity: Activity? = nil,
    now: Date = Date()) -> Quota?
  {
    let active = recent.first { $0.url == current && $0.source == .openAI }
    if owner != active?.owner {
      owner = active?.owner
      cache.removeAll()
      checked = .distantPast
    }
    guard let active, let sample, let planID = sample.planID else {
      if let current { cache[current] = nil }
      return nil
    }
    guard let owner else { return sample }
    let previous = cache[active.url]
    let eligible = recent.prefix(8).filter {
      $0.source == .openAI && $0.owner == owner && $0.url != active.url
    }
    if now.timeIntervalSince(checked) >= 15 {
      checked = now
      var next = [URL: Snapshot]()
      for record in eligible {
        let url = record.url
        guard let stamp = LogFileStamp(url), now.timeIntervalSince(stamp.modified) < 900
        else { continue }
        if let saved = cache[url], saved.stamp == stamp {
          next[url] = saved
          continue
        }
        if let reader = activity?.existingReader(for: url), reader.lastStamp == stamp {
          if reader.invalidatesSharedQuota(stamp) {
            next[url] = Snapshot(stamp: stamp, quota: nil)
            continue
          }
          if let sample = reader.sharedQuota(at: stamp) {
            next[url] = Snapshot(stamp: stamp, quota: sample)
            continue
          }
        }
        guard let file = try? FileHandle(forReadingFrom: url) else { continue }
        defer { try? file.close() }
        guard let n = try? file.seekToEnd() else { continue }
        do { try file.seek(toOffset: n > 65536 ? n - 65536 : 0) } catch { continue }
        guard let data = try? file.read(upToCount: 65536) else { continue }
        var scan = QuotaScan()
        for line in data.logLines().reversed() {
          guard let event = LogEvent.read(line) else {
            if line.hasSettingsHeader { scan.clear(); break }
            continue
          }
          scan.consume(event, line: line)
          if scan.complete { break }
        }
        // A clipped tail may omit a provider switch. Without the full
        // cursor's answer require independent evidence in that tail.
        scan.finish(with: .init(), requireOrigin: n > data.count)
        next[url] = Snapshot(stamp: stamp, quota: scan.sample)
      }
      cache = next
    }
    var local = sample
    // A timestamp can only settle competing reports from the same file version.
    // Normal foreground updates reuse the stamp already read by UsageReader.
    let stamp = activity?.existingReader(for: active.url)?.lastStamp ?? LogFileStamp(active.url)
    if previous?.stamp == stamp, let prior = previous?.quota, prior.planID == planID,
      prior.timestamp > sample.timestamp, prior.timestamp <= now
    {
      local = prior
    }
    cache[active.url] = local.timestamp <= now ? Snapshot(stamp: stamp, quota: local) : nil
    var best = local
    for record in eligible {
      guard let entry = cache[record.url], let candidate = entry.quota else { continue }
      if activity?.existingReader(for: record.url)?.invalidatesSharedQuota(entry.stamp) == true {
        cache[record.url] = nil
        continue
      }
      if candidate.planID == planID && candidate.timestamp > best.timestamp
        && !candidate.isStale(at: now) { best = candidate }
    }
    return best
  }
}
