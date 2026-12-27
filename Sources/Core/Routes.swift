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
  private var routeWindow: Int?
  private var windowConflict = false
  private var priorTail: (url: URL, end: UInt64?)?
  private var closedWindows = Set<Int>()

  // Only competing windows need history. Use the same complete lines as the
  // regular cursor. A minimized sibling may own the newest segment's only route.
  package func poll(focus: WindowFocus?, home: URL, since: Date = .distantFuture, observedAt: Date = Date()) -> String? {
    let latest = poll()
    guard let focus else { return latest }
    guard let app = running else { return nil }
    return resolve(focus, home: home, since: since, observedAt: observedAt,
      launch: app.launchDate) { [pid] ids in
        DesktopSnapshot.allWindowsVisible(pid: Int(pid), ids: ids)
      }
  }

  func resolve(_ focus: WindowFocus, home: URL, since: Date, observedAt: Date,
    launch: @autoclosure () -> Date?, allVisible: (Set<CGWindowID>) -> Bool) -> String? {
    defer { previous = (focus, observedAt) }
    if windows == nil, !windowConflict, focus.count == 1, solo?.id == focus.id {
      solo = (focus.id, since, observedAt)
      return selected
    }
    if windows == nil {
      var routes = WindowRoutes()
      if let cacheURL, let launch = launch() {
        routes.restoreCache(cacheURL, pid: pid, launch: launch)
      }
      // One *visible* window does not rule out a minimized sibling. Check the
      // inventory only on first entry, never on a steady single-window poll.
      if focus.count == 1, solo == nil, !windowConflict, routes.bindings.isEmpty,
        allVisible([focus.id]) {
        solo = (focus.id, since, observedAt)
        return selected
      }
      windows = routes
      if let priorTail, priorTail.end == nil, let file {
        var seen = Set<Int>()
        seed(file, through: offset) { seen.insert($0); return true }
        // Only fill gaps. Newer closes and non-chat routes are evidence too.
        if routes.bindings[focus.id] == nil || focus.peers.contains(where: { routes.bindings[$0] == nil })
          || !routes.bindings.values.allSatisfy(seen.contains) {
          seed(priorTail.url, through: nil) { !seen.contains($0) }
        }
      } else {
        if let priorTail { seed(priorTail.url, through: priorTail.end) }
        for id in closedWindows { windows?.close(id) }
        if let file { seed(file, through: offset) }
      }
      priorTail = nil
      closedWindows.removeAll()
    }
    // A single visible window can mean full screen, a different Space or
    // minimized siblings. Retain the process-scoped bindings across all three.
    if let previous, since != .distantFuture {
      windows?.learnNewWindow(focus, after: previous.window, from: previous.at, to: observedAt)
    }
    let result = windows?.resolve(focus, since: since, through: observedAt,
      index: home.appendingPathComponent("session_index.jsonl"), allVisible: allVisible)
    windows?.saveIfChanged()
    return result
  }

  private func seed(_ url: URL, through cursor: UInt64?, accept: (Int) -> Bool = { _ in true }) {
    guard let h = try? FileHandle(forReadingFrom: url) else { return }
    defer { try? h.close() }
    guard let end = cursor ?? (try? h.seekToEnd()) else { return }
    // Inactive siblings can go a whole log segment without another route.
    // Stream older sync/close blocks, retaining only the recent focus history.
    let size = min(end, 10 * 1024 * 1024)
    // A historical segment added only to recover missing owners needs no focus events.
    let tail = cursor == nil ? 0 : min(size, 2 * 1024 * 1024)
    guard (try? h.seek(toOffset: end - size)) != nil else { return }
    var prefix = size - tail
    var skip = size < end
    var buffer = Data()
    while prefix > 0 {
      guard let chunk = try? h.read(upToCount: Int(min(prefix, 65536))), !chunk.isEmpty else { return }
      prefix -= UInt64(chunk.count)
      buffer.append(chunk)
      if let cut = buffer.lastIndex(of: 10) {
        let complete = buffer[..<cut]
        if complete.containsRouteMarker || complete.hasClose {
          windows?.consume(complete.logLines().dropFirst(skip ? 1 : 0), routesOnly: true, accept: accept)
        }
        buffer = Data(buffer[(cut + 1)...].prefix(8192))
        skip = false
      } else if buffer.count > 8192 {
        buffer.removeAll()
        skip = true
      }
    }
    guard tail > 0, let bytes = try? h.read(upToCount: Int(tail)) else { return }
    buffer.append(bytes)
    let lines = buffer.logLines().dropFirst(skip ? 1 : 0).dropLast()
    if let solo { windows?.restoreSolo(solo.id, since: solo.since, through: solo.through, from: lines) }
    windows?.consume(lines, accept: accept)
  }

  private func resetWindows() {
    windows = nil
    solo = nil
    previous = nil
    routeWindow = nil
    windowConflict = false
    priorTail = nil
    closedWindows.removeAll()
  }

  package func poll() -> String? {
    if running?.isTerminated != false {
      running = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first
    }
    guard let app = running else { return nil }
    if pid != app.processIdentifier {
      resetWindows()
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
    if let old = file {
      consume(old)
      if windows == nil, file == old { priorTail = (old, offset) }
    }
    consume(next)
  }

  @discardableResult
  func bootstrap(_ files: [URL]) -> Bool {
    for i in files.indices.reversed() {
      let url = files[i]
      let reader = file == nil ? self : Routes()
      guard reader.consume(url) else {
        // Route-free segments can still revoke older owners. Carry the
        // numeric IDs forward without retaining or rereading those logs.
        if reader !== self, reader.windowConflict {
          windowConflict = true
          closedWindows.formUnion(reader.closedWindows)
        }
        continue
      }
      selected = reader.selected
      if reader !== self {
        routeWindow = reader.routeWindow
        windowConflict = windowConflict || reader.windowConflict
        priorTail = (url, reader.offset)
      } else if i > 0 {
        // Remember a path, not an open file. Single-window startup never reads it.
        priorTail = (files[i - 1], nil)
      }
      return true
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
        resetWindows()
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
      if pending.containsRouteMarker || (windows != nil ? pending.hasWindowEvent : pending.hasClose) {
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
    for line in lines.reversed() {
      if windows == nil, line.hasClose {
        windowConflict = true
        if let owner = line.windowNumber("windowId=") { closedWindows.insert(owner) }
      }
      guard line.containsRouteMarker else { continue }
      let s = String(decoding: line, as: UTF8.self)
      guard let range = s.range(of: "ownerRoutePath=") else { continue }
      if windows == nil, let owner = line.windowNumber("windowId=") {
        if let routeWindow, routeWindow != owner { windowConflict = true }
        routeWindow = owner
      }
      let path = s[range.upperBound...].prefix { $0 != " " }
      let id = String(path.dropFirst(7).prefix(36))
      selected = path.hasPrefix("/local/") && UUID(uuidString: id) != nil ? id : nil
      return true
    }
    return false
  }
}
