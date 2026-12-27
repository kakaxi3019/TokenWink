import Cocoa

package let codexID = "com.openai.codex"
package final class Routes {
  private let cacheURL: URL?
  package init(cacheURL: URL? = nil) { self.cacheURL = cacheURL }
  var pid: pid_t = 0, offset: UInt64 = 0, file: URL?, selected: String?, pending = Data(),
    checked = Date.distantPast
  private lazy var formatter: DateFormatter = {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy/MM/dd"
    return f
  }()
  private var inode: ino_t?
  private var searchedHistory = false

  // Only on cold start or recovery. Visit dated folders newest first, skipping empty days.
  func olderDays(root: URL, since: String, before: String) -> [String] {
    func names(_ folder: URL, width: Int) -> [String] {
      ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        .filter { $0.count == width && $0.allSatisfy(\.isNumber) }
    }
    var days = [String]()
    for year in names(root, width: 4) where year >= since.prefix(4) && year <= before.prefix(4) {
      for month in names(root.appendingPathComponent(year), width: 2) {
        let ym = year + "/" + month
        guard ym >= since.prefix(7), ym <= before.prefix(7) else { continue }
        for day in names(root.appendingPathComponent(ym), width: 2) {
          let date = ym + "/" + day
          if date >= since && date < before { days.append(date) }
        }
      }
    }
    return days.sorted(by: >)
  }

  private var running: NSRunningApplication?
  private var windows: WindowRoutes?
  private var previous: (window: WindowFocus, at: Date)?
  private var solo: (id: CGWindowID, since: Date, through: Date)?

  // Only multi-window use needs the per-window history. Seed it once from a
  // bounded tail, then feed it the same complete lines as the regular cursor.
  package func poll(focus: WindowFocus?, home: URL, since: Date = .distantFuture, observedAt: Date = Date()) -> String? {
    let latest = poll()
    guard let focus else { return latest }
    defer { previous = (focus, observedAt) }
    if focus.count == 1 && windows == nil {
      // Save only a time interval. Parse no extra log records on the single-window path.
      solo = (focus.id, since, observedAt)
      return latest
    }
    if windows == nil {
      windows = WindowRoutes()
      if let cacheURL, let launch = running?.launchDate {
        windows?.restoreCache(cacheURL, pid: pid, launch: launch)
      }
      if let file, let h = try? FileHandle(forReadingFrom: file) {
        defer { try? h.close() }
        let size = min(offset, 2 * 1024 * 1024)
        if (try? h.seek(toOffset: offset - size)) != nil,
          let tail = try? h.read(upToCount: Int(size)) {
          let lines = tail.logLines().dropFirst(size < offset ? 1 : 0).dropLast()
          if let solo {
            windows?.restoreSolo(solo.id, since: solo.since, through: solo.through, from: lines)
          }
          windows?.consume(lines)
        }
      }
    }
    // A single visible window can mean full screen, a different Space or
    // minimized siblings. Retain the process-scoped bindings across all three.
    if let previous, since != .distantFuture {
      windows?.learnNewWindow(focus, after: previous.window, from: previous.at, to: observedAt)
    }
    let result = windows?.resolve(focus, since: since, through: observedAt,
      index: home.appendingPathComponent("session_index.jsonl")) { [pid] ids in
        DesktopSnapshot.allWindowsVisible(pid: Int(pid), ids: ids)
      }
    windows?.saveIfChanged()
    return result
  }

  package func poll() -> String? {
    if running?.isTerminated != false {
      running = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first
    }
    guard let app = running else { return nil }
    if pid != app.processIdentifier {
      windows = nil
      solo = nil
      previous = nil
      pid = app.processIdentifier
      searchedHistory = false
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
      let launch = app.launchDate
      let earliest = (launch ?? .distantPast).addingTimeInterval(-3)
      let pattern = "-\(pid)-t0-"
      var logs = [(url: URL, date: Date)]()
      func collect(_ day: String) {
        let folder = dir.appendingPathComponent(day, isDirectory: true)
        // Filter names before fetching attributes for the current process only.
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in names where name.hasSuffix(".log") && name.contains(pattern) {
          let u = folder.appendingPathComponent(name, isDirectory: false)
          if let date = try? u.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate, date >= earliest
          {
            logs.append((u, date))
          }
        }
      }
      let today = fmt.string(from: checked)
      let yesterday = fmt.string(from: Calendar.current.date(byAdding: .day, value: -1, to: checked) ?? checked)
      collect(today)
      if yesterday != today { collect(yesterday) }
      let sorted = logs.sorted { $0.date < $1.date }.map(\.url)
      if file == nil {
        // Don't walk older directories if today's tail already identifies the chat.
        let recent = sorted.suffix(8)
        if !bootstrap(Array(recent)), !searchedHistory, let launch, recent.count < 8 {
          searchedHistory = true
          let first = fmt.string(from: launch.addingTimeInterval(-3))
          if first < yesterday {
            var left = 8 - recent.count
            for day in olderDays(root: dir, since: first, before: yesterday) {
              logs.removeAll(keepingCapacity: true)
              collect(day)
              let urls = logs.sorted { $0.date < $1.date }.suffix(left).map(\.url)
              if bootstrap(urls) { break }
              left -= urls.count
              if left == 0 { break }
            }
          }
        }
      } else if let u = sorted.last, u != file {
        rotate(to: u)
      }
    }
    if let f = file { consume(f) }
    return selected
  }

  // Keep the live cursor on the newest readable file, including partial lines.
  // A complete non-chat route is authoritative and must stop the search too.
  func rotate(to next: URL) {
    if let old = file { consume(old) }
    consume(next)
  }

  @discardableResult
  func bootstrap(_ files: [URL]) -> Bool {
    for url in files.reversed() {
      let reader = file == nil ? self : Routes()
      if reader.consume(url) {
        selected = reader.selected
        return true
      }
    }
    return false
  }

  @discardableResult
  func consume(_ url: URL) -> Bool {
    if file == url {
      var info = stat()
      guard url.withUnsafeFileSystemRepresentation({ p in p.map { stat($0, &info) == 0 } ?? false })
      else {
        file = nil
        windows = nil
        solo = nil
        selected = nil
        checked = .distantPast
        searchedHistory = false
        return false
      }
      if info.st_ino == inode, info.st_size >= 0, UInt64(info.st_size) == offset { return false }
    }
    guard let h = try? FileHandle(forReadingFrom: url) else { return false }
    defer { try? h.close() }
    var opened = stat()
    guard fstat(h.fileDescriptor, &opened) == 0, opened.st_size >= 0 else { return false }
    let end = UInt64(opened.st_size)
    if url != file || end < offset || opened.st_ino != inode {
      if file == url { selected = nil; windows?.resetRoutes() }
      inode = opened.st_ino
      offset = 0
      pending.removeAll()
      file = url
    }
    if end == offset { return false }
    // Only the newest complete route matters. Try the tail first on startup
    // and after rotation, then fall back to streaming if the route is older.
    if windows == nil, offset == 0, end > 65536, (try? h.seek(toOffset: end - 65536)) != nil,
      let tail = try? h.read(upToCount: 65536), tail.count == 65536
    {
      let lines = tail.logLines()
      if selectLatest(lines.dropFirst().dropLast()) {
        pending = Data(lines.last!.prefix(8192))
        offset = end
        return true
      }
    }
    do { try h.seek(toOffset: offset) } catch { return false }
    var matched = false
    while offset < end {
      guard let part = try? autoreleasepool(invoking: {
        try h.read(upToCount: Int(min(65536, end - offset)))
      }), !part.isEmpty
      else { return matched }
      offset += UInt64(part.count)
      pending.append(part)
      // Most blocks contain no navigation. Only split a block with a possible
      // match, keeping the incomplete last line for the next append.
      if pending.containsRouteMarker || (windows != nil && pending.hasWindowEvent) {
        var lines = pending.logLines()
        pending = Data(lines.removeLast().prefix(8192))
        if selectLatest(lines[...]) { matched = true }
      } else {
        let start = pending.lastIndex(of: 10).map { $0 + 1 } ?? pending.startIndex
        pending = Data(pending[start...].prefix(8192))
      }
    }
    return matched
  }

  private func selectLatest(_ lines: ArraySlice<Data>) -> Bool {
    windows?.consume(lines)
    for line in lines.reversed() where line.containsRouteMarker {
      let s = String(decoding: line, as: UTF8.self)
      guard let range = s.range(of: "ownerRoutePath=") else { continue }
      let path = s[range.upperBound...].prefix { $0 != " " }
      let id = String(path.dropFirst(7).prefix(36))
      selected = path.hasPrefix("/local/") && UUID(uuidString: id) != nil ? id : nil
      return true
    }
    return false
  }
}
