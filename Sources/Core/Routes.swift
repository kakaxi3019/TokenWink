import Cocoa

package let codexID = "com.openai.codex"
package final class Routes {
  package init() {}
  var pid: pid_t = 0, offset: UInt64 = 0, file: URL?, selected: String?, pending = Data(),
    checked = Date.distantPast
  private let formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy/MM/dd"
    return f
  }()
  package func poll() -> String? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first
    else { return nil }
    if pid != app.processIdentifier {
      pid = app.processIdentifier
      file = nil
      offset = 0
      selected = nil
      pending.removeAll()
      checked = .distantPast
    }
    if Date().timeIntervalSince(checked) > 3 {
      checked = Date()
      let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Logs/com.openai.codex")
      let fmt = formatter
      var logs = [(url: URL, date: Date)]()
      for day in Set(
        [Date(), Date().addingTimeInterval(-86400), app.launchDate ?? Date()].map {
          fmt.string(from: $0)
        })
      {
        for u
          in (try? FileManager.default.contentsOfDirectory(
            at: dir.appendingPathComponent(day),
            includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        where u.lastPathComponent.contains("-\(pid)-t0-") && u.pathExtension == "log" {
          if let date = try? u.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate,
            date >= (app.launchDate ?? .distantPast).addingTimeInterval(-3)
          {
            logs.append((u, date))
          }
        }
      }
      let sorted = logs.sorted { $0.date < $1.date }
      if file == nil {
        for log in sorted.suffix(3) { consume(log.url) }
      } else if let u = sorted.last?.url {
        consume(u)
      }
    }
    if let f = file { consume(f) }
    return selected
  }
  func consume(_ url: URL) {
    guard let h = try? FileHandle(forReadingFrom: url) else { return }
    defer { try? h.close() }
    guard let end = try? h.seekToEnd() else { return }
    if url != file || end < offset {
      offset = 0
      pending.removeAll()
      file = url
    }
    if end == offset { return }
    do { try h.seek(toOffset: offset) } catch { return }
    let key = Data("received browser sidebar owner sync ".utf8)
    while offset < end {
      guard let part = try? h.read(upToCount: Int(min(262144, end - offset))) else { break }
      if part.isEmpty { break }
      offset += UInt64(part.count)
      pending.append(part)
      var lines = pending.split(separator: 10, omittingEmptySubsequences: false)
      pending = Data(lines.removeLast().prefix(8192))
      for l in lines where l.range(of: key) != nil {
        let s = String(decoding: l, as: UTF8.self)
        guard let range = s.range(of: "ownerRoutePath=") else { continue }
        let path = s[range.upperBound...].prefix { $0 != " " }
        let id = String(path.dropFirst(7).prefix(36))
        selected = path.hasPrefix("/local/") && UUID(uuidString: id) != nil ? id : nil

      }
    }
  }
}
