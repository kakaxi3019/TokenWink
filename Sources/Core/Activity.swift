import Foundation

// Background refresh owns all cursors. Reuse the selected chat’s existing sample.
package final class Activity {
  private var readers = [URL: UsageReader]()
  private var cached = [URL: String]()
  private var previous = [URL]()
  private var previousSelection: URL?
  private var checked = Date.distantPast
  package init() {}

  // Share one incremental cursor per log across foreground and background roles.
  // The next snapshot evicts everything outside the tracked group.
  package func reader(for url: URL) -> UsageReader {
    if let existing = readers[url] { return existing }
    let reader = UsageReader()
    readers[url] = reader
    return reader
  }

  package func snapshot(_ urls: [URL], selected: URL?, active: Bool, usage: Usage?, now: Date)
    -> [URL: String]
  {
    let siblings = urls.filter { $0 != selected }
    if siblings != previous || selected != previousSelection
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
    if active, let selected { result[selected] = Self.description(usage) }
    return result
  }

  package static func label(_ count: Int) -> String {
    tr("\(count) 个对话进行中", "\(count) chat\(count == 1 ? "" : "s") running")
  }
  func summaries(_ urls: [URL], now: Date, keeping selected: URL? = nil) -> [String?] {
    readers = readers.filter { $0.key == selected || urls.contains($0.key) }
    return urls.map { Self.summary($0, now: now, reader: reader(for: $0)) }
  }
  package static func summary(_ url: URL, now: Date, reader: UsageReader = UsageReader()) -> String?
  {
    let initial = reader.bytesRead
    let limit = 16 * 1024 * 1024
    let cancel = { reader.bytesRead - initial >= limit }
    var usage = reader.read(url, activeAt: now, cancelled: cancel)
    if reader.deferredURL != nil {
      usage = reader.read(url, activeAt: now, cancelled: cancel)
    }
    guard reader.active(at: now) else { return nil }
    return description(usage)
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
