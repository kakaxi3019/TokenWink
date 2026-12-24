import Foundation

// Background refresh owns all cursors. Reuse the selected chat’s existing sample.
package final class Activity {
  private var readers = [URL: UsageReader]()
  private var cached = [URL: String]()
  private var previous = [URL]()
  private var checked = Date.distantPast
  package init() {}

  package func snapshot(_ urls: [URL], selected: URL?, active: Bool, usage: Usage?, now: Date)
    -> [URL: String]
  {
    let siblings = urls.filter { $0 != selected }
    if siblings != previous || !(0..<2).contains(now.timeIntervalSince(checked)) {
      previous = siblings
      checked = now
      cached.removeAll(keepingCapacity: true)
      for (url, summary) in zip(siblings, summaries(siblings, now: now)) {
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
  package func summaries(_ urls: [URL], now: Date) -> [String?] {
    readers = readers.filter { urls.contains($0.key) }
    return urls.map { url in
      let reader = readers[url] ?? UsageReader()
      readers[url] = reader
      return Self.summary(url, now: now, reader: reader)
    }
  }
  package static func summary(_ url: URL, now: Date, reader: UsageReader = UsageReader()) -> String?
  {
    guard
      let info = try? url.resourceValues(forKeys: [
        .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
      ]),
      info.isRegularFile == true, info.isSymbolicLink == false,
      let date = info.contentModificationDate,
      (-5..<300).contains(now.timeIntervalSince(date))
    else { return nil }
    let initial = reader.bytesRead
    let limit = 16 * 1024 * 1024
    let cancel = { reader.bytesRead - initial >= limit }
    var usage = reader.read(url, cancelled: cancel)
    if reader.deferredURL != nil {
      usage = reader.read(url, cancelled: cancel)
    }
    guard reader.active(at: now) else { return nil }
    return description(usage)
  }
  private static func description(_ usage: Usage?) -> String {
    guard let turn = usage?.turn, let calls = usage?.turnCalls, calls > 0 else {
      return tr("进行中", "Running")
    }
    let tokens = NumberFormatter.localizedString(from: NSNumber(value: turn.sum), number: .decimal)
    return tr("本轮 \(calls) 次调用 · \(tokens) Token", "Turn · \(calls) calls · \(tokens) tokens")
  }
}
