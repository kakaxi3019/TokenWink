import Cocoa

extension Data {
  var containsRouteMarker: Bool {
    containsBytes("received browser sidebar owner sync ")
  }
  func windowNumber(_ field: StaticString) -> Int? {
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
  fileprivate var rendererWindow: Int? {
    guard containsBytes("rendererWindowFocused="), containsBytes("[electron-message-handler]"),
      containsBytes("rendererWindowAppearance=primary") else { return nil }
    return windowNumber("rendererWindowId=")
  }
  fileprivate var visibleFocus: Bool {
    containsBytes("rendererWindowFocused=true") && containsBytes("rendererWindowVisible=true")
  }
  func containsBytes(_ marker: StaticString) -> Bool {
    return withUnsafeBytes { bytes in
      guard bytes.count >= marker.utf8CodeUnitCount, let base = bytes.baseAddress else { return false }
      return memmem(base, bytes.count, marker.utf8Start, marker.utf8CodeUnitCount) != nil
    }
  }
}

// Window titles alone are not identities. Use only exact titles of the latest
// local routes, and require agreement across same-named windows, including hidden siblings.
struct WindowRoutes {
  private var chats = [Int: String]()
  private var titles = [String: String]()
  private var stamp: LogFileStamp?
  private var checkedTitle: (name: String, duplicate: Bool)?
  private var focused: (window: Int, date: Date)?
  private(set) var bindings = [CGWindowID: Int]()
  private var visible = [Int: Date]()
  private var created: (window: Int, date: Date)?
  private var previousCreation = Date.distantPast
  private var group = Set<CGWindowID>()
  private var groupSince = Date.distantFuture
  private var verifiedGroup: Bool?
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
    // A peer may have disappeared into another Space or been minimized
    // between snapshots. Only a close can release its confirmed pairing.
    guard id != 0, bindings[id] == nil, !bindings.values.contains(window),
      bindings.count < 64 else { return }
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
    guard id != kCGNullWindowID, bindings[id] == nil, since <= through else { return }
    var lost = Set<Int>()
    for line in lines.reversed() where line.count < 8192 {
      guard let w = line.rendererWindow, let date = timestamp(line), date <= through else { continue }
      guard date >= since else { return }
      if !line.visibleFocus { lost.insert(w); continue }
      if !lost.contains(w) { bind(id, to: w) }
      return
    }
  }

  mutating func close(_ window: Int) {
    group.removeAll()
    chats[window] = nil
    visible[window] = nil
    bindings = bindings.filter { $0.value != window }
    if focused?.window == window { focused = nil }
    if created?.window == window { created = nil }
    stamp = nil
  }

  mutating func consume(_ lines: ArraySlice<Data>, routesOnly: Bool = false,
    accept: (Int) -> Bool = { _ in true }) {
    // Retain only the last renderer state per window in a batch. In particular a
    // late "visible" from a background chat must never become a focus event.
    var latest = [Int: Data]()
    var candidate: Int?
    for line in lines where line.count < 8192 {
      if !routesOnly, let w = line.rendererWindow {
        latest[w] = line
        // An event may have arrived just after the OS snapshot. A loss of
        // focus must revoke it even when the two lines fall in different reads.
        if line.visibleFocus {
          candidate = w
          focused = nil
        } else {
          if candidate == w { candidate = nil }
          if focused?.window == w { focused = nil }
        }
      }
      guard line.containsRouteMarker || line.hasClose || (!routesOnly && line.hasCreation),
        let window = line.windowNumber("windowId="), accept(window) else { continue }
      if line.hasClose {
        close(window)
        latest[window] = nil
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
        if candidate == w { focused = (w, date) }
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
    if verifiedGroup != true {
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
      verifiedGroup = nil
    }
    if focus.title?.isEmpty != false || focus.title == "Codex" || focus.title == "ChatGPT" {
      guard focus.id != kCGNullWindowID else { return nil }
      if let event = focused, event.date >= since, event.date <= through {
        focused = nil
        bind(focus.id, to: event.window)
      }
      if let bound = bindings[focus.id] { return chats[bound] }
      return remainingChat(focus, through: through, allVisible: allVisible)
    }
    guard let name = focus.title, let current = LogFileStamp(index),
      current.size <= 4 * 1024 * 1024 else { return nil }
    // An inactive sibling may own the only matching route in both tails.
    // Check the snapshot's peer inventory just once per group. If any window
    // is hidden, require a unique title in the local index.
    let unbound = bindings[focus.id] == nil
    if unbound, !focus.peers.isEmpty, verifiedGroup == nil {
      verifiedGroup = group.count == focus.count && allVisible(group)
    }
    let verify = unbound && (focus.count == 1 || verifiedGroup == false)
    if stamp != current || (verify && checkedTitle?.name != name) {
      guard let data = try? Data(contentsOf: index, options: .mappedIfSafe) else { return nil }
      titles.removeAll(keepingCapacity: true)
      let needed = Set(chats.values)
      var indexed = Set<String>(), copies = 0
      for line in data.logLines().reversed() where !line.isEmpty {
        guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
          let id = row["id"] as? String,
          let title = row["thread_name"] as? String else { continue }
        if verify, indexed.insert(id).inserted, title == name { copies += 1 }
        guard needed.contains(id), titles[id] == nil else { continue }
        titles[id] = title
        if !verify, titles.count == needed.count { break }
      }
      checkedTitle = verify ? (name, copies > 1) : nil
      stamp = current
    }
    // Titles validate a known pair, never override it. A missing route can also
    // mean this window navigated away from a chat while its old title was visible.
    if let bound = bindings[focus.id] {
      guard let chat = chats[bound], titles[chat] == name else { return nil }
      return chat
    }
    if verify, checkedTitle?.duplicate == true { return nil }
    let matches = chats.filter { titles[$0.value] == name }
    guard matches.count == focus.copies, Set(matches.values).count == 1,
      matches.keys.contains(where: { !bindings.values.contains($0) }) else { return nil }
    return matches.values.first
  }
}
