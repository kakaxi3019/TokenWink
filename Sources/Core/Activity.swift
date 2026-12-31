import Foundation

// A snapshot of the logged start, not a stopwatch tied to window focus.
package struct TurnClock: Equatable {
  static let freshness: TimeInterval = 5 * 60
  package let start: Date
  private let expires: Date
  package let waitDeadline: Date?

  package init?(startedAt: Int, modified: Date, deadline: Date? = nil, waitDeadline: Date? = nil) {
    self.waitDeadline = waitDeadline
    let start = Date(timeIntervalSince1970: Double(startedAt))
    // Reject missing, millisecond-scale or implausible timestamps.
    guard startedAt >= 1_600_000_000, start <= modified.addingTimeInterval(5) else { return nil }
    self.start = start
    expires = deadline ?? modified.addingTimeInterval(Self.freshness)
  }

  package func seconds(at now: Date) -> Int? {
    guard now >= start, now < expires else { return nil }
    return Int(now.timeIntervalSince(start))
  }

  package static func format(seconds: Int) -> String {
    let hours = seconds / 3600
    let tail = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
    return hours == 0 ? tail : String(format: "%02ld:", hours) + tail
  }
}

package struct RunningChat: Equatable {
  package let summary: String
  package let clock: TurnClock?

  let turnID: String?
  package let deadline: Date?
  package init(summary: String, clock: TurnClock?, turnID: String? = nil, deadline: Date? = nil) {
    self.turnID = turnID
    self.deadline = deadline
    self.summary = summary
    self.clock = clock
  }
}

// Background refresh owns all cursors. Reuse the selected chat’s existing sample.
package final class Activity {
  // Keep file watches separate from running counts, clocks and completion alerts.
  private var quietUntil = [URL: Date]()
  package var quiet: Set<URL> { Set(quietUntil.keys) }
  package var quietDeadline: Date? { quietUntil.values.min() }
  private var readers = [URL: UsageReader]()
  private var cached = [URL: RunningChat]()
  private var previous = [URL]()
  private var previousSelection: URL?
  private var checked = Date.distantPast
  private let launched: Date?
  package init(launched: Date? = nil) { self.launched = launched }

  func existingReader(for url: URL) -> UsageReader? { readers[url] }

  // Share one incremental cursor per log across foreground and background roles.
  // The next snapshot evicts everything outside the tracked group.
  package func reader(for url: URL) -> UsageReader {
    if let existing = readers[url] { return existing }
    let reader = UsageReader(launched: launched)
    readers[url] = reader
    return reader
  }

  package func snapshot(_ urls: [URL], selected: URL?, active: Bool, usage: Usage?, now: Date, force: Bool = false)
    -> [URL: RunningChat]
  {
    let siblings = urls.filter { $0 != selected }
    if force || siblings != previous || selected != previousSelection
      || cached.values.contains(where: { ($0.deadline ?? .distantFuture) <= now })
      || (quietDeadline ?? .distantFuture) <= now
      || !(0..<2).contains(now.timeIntervalSince(checked))
    {
      previousSelection = selected
      previous = siblings
      checked = now
      cached.removeAll(keepingCapacity: true)
      for (url, summary) in zip(siblings, summaries(siblings, now: now, keeping: selected)) {
        cached[url] = summary
      }
    }
    var result = cached
    if let selected {
      let reader = readers[selected]
      if active {
        result[selected] = RunningChat(
          summary: Self.description(usage), clock: reader?.clock(at: now),
          turnID: reader?.activeID, deadline: reader?.activityDeadline)
      }
      if let until = reader?.observeActivity(running: active, at: now), urls.contains(selected) {
        quietUntil[selected] = until
      } else if !quietUntil.isEmpty {
        quietUntil[selected] = nil
      }
    }
    return result
  }

  private func watchedSummary(_ url: URL, now: Date) -> RunningChat? {
    let reader = reader(for: url)
    let chat = Self.summary(url, now: now, reader: reader)
    if let until = reader.observeActivity(running: chat != nil, at: now) {
      quietUntil[url] = until
    }
    return chat
  }

  // Only revisit watched logs. Leave the foreground and pricing cursors intact.
  package func recheck(_ urls: [URL], at now: Date) -> [URL: RunningChat] {
    checked = .distantPast
    quietUntil.removeAll(keepingCapacity: true)
    var result = [URL: RunningChat]()
    for url in urls {
      result[url] = watchedSummary(url, now: now)
    }
    return result
  }

  package func completions(for previous: [URL: RunningChat]) -> Set<URL> {
    Set(previous.compactMap { url, chat in
      guard let id = chat.turnID, readers[url]?.confirmedCompletion == id else { return nil }
      return url
    })
  }

  // File watchers only know about chats that were already running. Before
  // announcing the last completion, check for work started in the meantime.
  package func backgroundResult(
    _ observed: [URL: RunningChat], previous: [URL: RunningChat], catalog: Catalog,
    currentID: String?, now: Date = Date()
  ) -> (running: [URL: RunningChat], completed: Set<URL>) {
    let done = completions(for: previous)
    guard observed.isEmpty, !previous.isEmpty, done.count == previous.count else {
      return (observed, done)
    }
    let check = verifyRecent(catalog: catalog, currentID: currentID, now: now)
    // A transient lock cannot disprove the matching terminal events. Keep the
    // single delayed verification armed. Only that second, reliable read can
    // light the indicator, and a second lock leaves it off.
    return (check.running, check.reliable || catalog.busy ? done : [])
  }

  // Also called once after the index has had time to catch up with a new log.
  package func verifyRecent(catalog: Catalog, currentID: String?, now: Date = Date())
    -> (running: [URL: RunningChat], reliable: Bool)
  {
    _ = catalog.lookup(currentID, now: now, refreshRecent: true)
    let urls = catalog.recent.filter { !$0.isAgent }.map(\.url)
    guard !catalog.busy else { return ([:], false) }
    let retained = !urls.isEmpty && quietUntil.keys.allSatisfy(urls.contains)
    let running = snapshot(urls, selected: nil, active: false, usage: nil, now: now, force: true)
    return (running, retained && quietUntil.isEmpty
      && urls.allSatisfy { readers[$0]?.activityUncertain == false })
  }

  package static func label(_ count: Int) -> String {
    tr("\(count) 个对话进行中", "\(count) chat\(count == 1 ? "" : "s") running")
  }
  func summaries(_ urls: [URL], now: Date, keeping selected: URL? = nil) -> [RunningChat?] {
    readers = readers.filter { $0.key == selected || urls.contains($0.key) }
    quietUntil.removeAll(keepingCapacity: true)
    return urls.map { watchedSummary($0, now: now) }
  }
  package static func summary(_ url: URL, now: Date, reader: UsageReader = UsageReader()) -> RunningChat?
  {
    let usage = reader.read(url, activeAt: now)
    guard reader.active(at: now) else { return nil }
    return RunningChat(summary: description(usage), clock: reader.clock(at: now),
      turnID: reader.activeID, deadline: reader.activityDeadline)
  }
  private static func description(_ usage: Usage?) -> String {
    guard let turn = usage?.turn, let calls = usage?.turnCalls, calls > 0 else {
      return tr("进行中", "Running")
    }
    let tokens = compact(turn.sum)
    return tr(
      "本轮 \(calls) 次调用 · \(tokens) Token",
      "Turn · \(calls) \(calls == 1 ? "call" : "calls") · \(tokens) \(turn.sum == 1 ? "token" : "tokens")"
    )
  }
}

// A disappearing, cancelled or stale log cannot certify an all-done batch.
package struct BackgroundBatch {
  private var incomplete = false
  package private(set) var verifying = false
  package private(set) var completed = false
  package init() {}

  package mutating func update(previous: [URL: RunningChat], running: [URL: RunningChat],
    confirmed: Set<URL>)
  {
    if previous.isEmpty && !running.isEmpty { self = Self() }
    for (url, chat) in previous where !confirmed.contains(url) {
      if running[url] == nil || running[url]?.turnID != chat.turnID { incomplete = true }
    }
    if !previous.isEmpty && running.isEmpty { verifying = !incomplete }
  }

  package mutating func verify(idle: Bool) {
    guard verifying else { return }
    verifying = false
    completed = idle
  }
}
