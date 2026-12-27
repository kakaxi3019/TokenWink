import Cocoa

extension Data {
  var containsRouteMarker: Bool {
    containsBytes("received browser sidebar owner sync ")
  }
  fileprivate func windowNumber(_ field: StaticString) -> Int? {
    withUnsafeBytes { bytes in
      let n = field.utf8CodeUnitCount
      guard let base = bytes.baseAddress,
        let p = memmem(base, bytes.count, field.utf8Start, n) else { return nil }
      let start = base.distance(to: UnsafeRawPointer(p)) + n
      guard start > n, bytes[start - n - 1] == 32 else { return nil }
      var id = 0
      for c in bytes[start...] {
        if c == 32 || c == 13 || c == 10 || c == 9 { break }
        guard c >= 48, c <= 57, id < 1_000_000_000 else { return nil }
        id = id * 10 + Int(c - 48)
      }
      return start < bytes.count && bytes[start] >= 48 && bytes[start] <= 57 ? id : nil
    }
  }
  var hasWindowEvent: Bool {
    containsBytes("rendererWindowId=") || hasClose || hasCreation
  }
  var hasClose: Bool { containsBytes("[browser-session-registry] IAB_LIFECYCLE removed browser session window ") }
  var hasCreation: Bool { containsBytes("[window-manager] window ready-to-show appearance=primary ") }
  var hasFocusEvent: Bool { containsBytes("rendererWindowFocused=true") }
  func containsBytes(_ marker: StaticString) -> Bool {
    return withUnsafeBytes { bytes in
      guard bytes.count >= marker.utf8CodeUnitCount, let base = bytes.baseAddress else { return false }
      return memmem(base, bytes.count, marker.utf8Start, marker.utf8CodeUnitCount) != nil
    }
  }
}

// Window titles alone are not identities. Use only exact titles of the latest
// local routes, and require agreement across every same-named visible window.
struct WindowRoutes {
  private var chats = [Int: String]()
  private var titles = [String: String]()
  private var stamp: Date?
  private var focused: (window: Int, date: Date)?
  private(set) var bindings = [CGWindowID: Int]()
  private var visible = [Int: Date]()
  private var created: (window: Int, date: Date)?
  private var previousCreation = Date.distantPast
  private var group = Set<CGWindowID>()
  private var groupSince = Date.distantFuture
  private var verifiedGroup = false
  private var cache: (url: URL, process: String, saved: [CGWindowID: Int])?
  private lazy var clock: ISO8601DateFormatter = {
    let clock = ISO8601DateFormatter()
    clock.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return clock
  }()

  // Only confirmed numeric window pairs survive restarting TokenWink. Never
  // persist routes, titles or counters. A different Codex launch invalidates all pairs.
  mutating func restoreCache(_ url: URL, pid: pid_t, launch: Date) {
    let process = "\(pid)-\(launch.timeIntervalSince1970)"
    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 4096,
      let bytes = try? Data(contentsOf: url),
      let pairs = try? JSONDecoder().decode([String: [CGWindowID: Int]].self, from: bytes)[process],
      pairs.count <= 64, pairs[0] == nil, Set(pairs.values).count == pairs.count {
      bindings = pairs
    }
    cache = (url, process, bindings)
  }

  mutating func saveIfChanged() {
    guard let cache, bindings != cache.saved else { return }
    self.cache?.saved = bindings
    if let bytes = try? JSONEncoder().encode([cache.process: bindings]) {
      try? bytes.write(to: cache.url, options: .atomic)
    }
  }

  mutating func resetRoutes() {
    chats.removeAll()
    stamp = nil
    visible.removeAll()
    created = nil
    group.removeAll()
    focused = nil
  }

  private mutating func bind(_ id: CGWindowID, to window: Int) {
    guard id != 0, bindings[id] != window else { return }
    if bindings.count >= 64 { bindings.removeAll() }
    bindings = bindings.filter { $0.value != window }
    bindings[id] = window
  }

  // A single newly created front window, between adjacent snapshots. Restores,
  // concurrent opens, old log entries and Space transitions are not evidence.
  mutating func learnNewWindow(_ next: WindowFocus, after old: WindowFocus, from: Date, to: Date) {
    guard let created, previousCreation <= from, created.date > from, created.date <= to,
      to.timeIntervalSince(from) <= 1.2,
      next.count == old.count + 1, next.peers.count == old.count, bindings[next.id] == nil,
      !bindings.values.contains(created.window), !next.peers.contains(next.id),
      Set(next.peers) == Set([old.id] + old.peers) else { return }
    bind(next.id, to: created.window)
  }

  // On the first transition to multiple windows, recover the previous window
  // only from a foreground event observed within its verified time interval.
  mutating func restoreSolo(_ id: CGWindowID, since: Date, through: Date, from lines: ArraySlice<Data>) {
    guard id != kCGNullWindowID, since <= through else { return }
    for line in lines.reversed() where line.hasFocusEvent && line.count < 8192 {
      guard let event = foreground(line), event.date <= through else { continue }
      if event.date >= since { bind(id, to: event.window) }
      return
    }
  }

  private mutating func foreground(_ line: Data) -> (window: Int, date: Date)? {
    let parts = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
    if parts.contains("[electron-message-handler]"), parts.contains("rendererWindowFocused=true"),
      parts.contains("rendererWindowVisible=true"), parts.contains("rendererWindowAppearance=primary"),
      let field = parts.first(where: { $0.hasPrefix("rendererWindowId=") }),
      let id = Int(field.dropFirst("rendererWindowId=".count)),
      let date = clock.date(from: String(parts[0])) {
      return (id, date)
    }
    return nil
  }

  mutating func consume(_ lines: ArraySlice<Data>) {
    // Retain only the last renderer state per window in a batch. In particular a
    // late "visible" from a background chat must never become a focus event.
    var latest = [Int: Data]()
    for line in lines where line.count < 8192 {
      if line.hasFocusEvent || line.containsBytes("rendererWindowFocused=false") {
        guard line.containsBytes("[electron-message-handler]"),
          line.containsBytes("rendererWindowAppearance=primary"),
          let w = line.windowNumber("rendererWindowId=") else { continue }
        latest[w] = line
      }
      guard line.containsRouteMarker || line.hasClose || line.hasCreation,
        let window = line.windowNumber("windowId=") else { continue }
      if line.hasClose {
        group.removeAll()
        chats[window] = nil
        latest[window] = nil
        visible[window] = nil
        bindings = bindings.filter { $0.value != window }
        if focused?.window == window { focused = nil }
        if created?.window == window { created = nil }
        stamp = nil
      } else if line.hasCreation {
        group.removeAll()
        if let date = timestamp(line) {
          previousCreation = created?.date ?? .distantPast
          created = (window, date)
        }
      } else {
        let fields = String(decoding: line, as: UTF8.self).split(whereSeparator: \.isWhitespace)
        guard let path = fields.first(where: { $0.hasPrefix("ownerRoutePath=") }) else { continue }
        let id = String(path.dropFirst("ownerRoutePath=/local/".count))
        let local = path.hasPrefix("ownerRoutePath=/local/") && UUID(uuidString: id) != nil
        if chats.count >= 64 && chats[window] == nil { resetRoutes() }
        if chats[window] != (local ? id : nil) { stamp = nil }
        chats[window] = local ? id : nil
      }
    }
    for (w, line) in latest {
      if let date = timestamp(line), line.containsBytes("rendererWindowVisible=true") {
        if visible.count >= 64 && visible[w] == nil { visible.removeAll() }
        visible[w] = date
        if line.hasFocusEvent, date > (focused?.date ?? .distantPast) { focused = (w, date) }
      } else {
        visible[w] = nil
      }
    }
  }

  private mutating func timestamp(_ line: Data) -> Date? {
    clock.date(from: String(decoding: line.prefix(32).prefix { $0 != 32 }, as: UTF8.self))
  }

  // A visible renderer on its own says nothing about focus. Use it only when
  // every other window in the same snapshot already has a confirmed binding.
  // This result is provisional, never written to the binding cache.
  private mutating func remainingChat(_ focus: WindowFocus, through: Date,
    allVisible: (Set<CGWindowID>) -> Bool) -> String? {
    guard focus.count > 1, focus.peers.count == focus.count - 1,
      chats.count == focus.count, group.count == focus.count,
      visible.count == focus.count, chats.keys.allSatisfy({ visible[$0] != nil }),
      !focus.peers.contains(focus.id), !focus.peers.contains(0) else { return nil }
    let other = Set(focus.peers.compactMap { bindings[$0] })
    guard other.count == focus.peers.count, other.isSubset(of: chats.keys),
      let w = chats.keys.first(where: { !other.contains($0) }),
      !bindings.values.contains(w), let at = visible[w], at <= through,
      at >= groupSince else { return nil }
    // Check for hidden/minimized siblings only for this fallback, once per stable group.
    if !verifiedGroup {
      guard allVisible(group) else { return nil }
      verifiedGroup = true
    }
    return chats[w]
  }

  mutating func resolve(_ focus: WindowFocus, since: Date = .distantFuture,
    through: Date = Date(), index: URL, allVisible: (Set<CGWindowID>) -> Bool = { _ in false }) -> String? {
    if group.count != focus.count || !group.contains(focus.id) || !focus.peers.allSatisfy(group.contains) {
      group = Set(focus.peers)
      group.insert(focus.id)
      groupSince = through
      verifiedGroup = false
    }
    if focus.title?.isEmpty != false || focus.title == "Codex" || focus.title == "ChatGPT" {
      guard focus.id != kCGNullWindowID else { return nil }
      if let event = focused, event.date >= since, event.date <= through {
        focused = nil
        // Switching away and back between probes can leave a stray event for
        // a peer. Never let it steal an already verified, still visible pair.
        if bindings[focus.id] == nil, !focus.peers.contains(where: { bindings[$0] == event.window }) {
          bind(focus.id, to: event.window)
        }
      }
      if let bound = bindings[focus.id] { return chats[bound] }
      return remainingChat(focus, through: through, allVisible: allVisible)
    }
    guard let name = focus.title,
      let attributes = try? index.resourceValues(forKeys: [.contentModificationDateKey,.fileSizeKey]),
      let modified = attributes.contentModificationDate, let size = attributes.fileSize,
      size <= 4 * 1024 * 1024 else { return nil }
    if stamp != modified {
      guard let data = try? Data(contentsOf: index, options: .mappedIfSafe) else { return nil }
      titles.removeAll(keepingCapacity: true)
      let needed = Set(chats.values)
      for line in data.logLines().reversed() where !line.isEmpty {
        guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
          let id = row["id"] as? String, needed.contains(id), titles[id] == nil,
          let title = row["thread_name"] as? String else { continue }
        titles[id] = title
        if titles.count == needed.count { break }
      }
      stamp = modified
    }
    let matches = chats.values.filter { titles[$0] == name }
    guard matches.count == focus.copies, Set(matches).count == 1 else { return nil }
    return matches.first
  }
}
