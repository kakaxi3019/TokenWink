import Cocoa
import Core
import CoreServices

// Main queue only. Background completion alerts and hidden-strip tracking
// are independent: hiding the strip while Codex is frontmost must stay quiet.
final class ChatWatch {
  private var sources = [URL: DispatchSourceFileSystemObject]()
  private var stream: FSEventStreamRef?
  private var pending: DispatchWorkItem?
  private var expiry: Timer?
  private var retry: DispatchWorkItem?
  private var confirmation: DispatchWorkItem?
  private(set) var verifyNow = false
  private(set) var generation = 0
  private(set) var hidden = false
  var refreshRecent = false
  var changed: (() -> Void)?
  var active = false
  var batch = BackgroundBatch()

  // Clear the count immediately. Only the all-done indicator waits for SQLite.
  func scheduleConfirmation() {
    guard active && batch.verifying else {
      confirmation?.cancel()
      confirmation = nil
      verifyNow = false
      return
    }
    guard confirmation == nil else { return }
    let work = DispatchWorkItem { [weak self] in
      self?.verifyNow = true
      self?.changed?()
    }
    confirmation = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
  }

  func stop() {
    generation += 1
    hidden = false
    refreshRecent = false
    if let stream {
      FSEventStreamStop(stream)
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      self.stream = nil
    }
    retry?.cancel()
    retry = nil
    confirmation?.cancel()
    confirmation = nil
    verifyNow = false
    pending?.cancel()
    pending = nil
    expiry?.invalidate()
    expiry = nil
    for source in sources.values { source.cancel() }
    sources.removeAll()
  }

  // With the strip hidden, its normal foreground refresh is stopped. Observe
  // just the sessions tree, including new chats when the running count is zero.
  // Events are wakeups only. Never read a path supplied by a filesystem event.
  func observeSessions() {
    hidden = true
    refreshRecent = true
    enqueue()
    let root = Store.home.appendingPathComponent("sessions").resolvingSymlinksInPath().path
    var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
      retain: nil, release: nil, copyDescription: nil)
    let callback: FSEventStreamCallback = { stream, info, count, _, flags, _ in
      guard let info else { return }
      let watch = Unmanaged<ChatWatch>.fromOpaque(info).takeUnretainedValue()
      guard watch.stream == stream else { return }
      let structural = UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRemoved
        | kFSEventStreamEventFlagItemRenamed | kFSEventStreamEventFlagMustScanSubDirs)
      if (0..<count).contains(where: { flags[$0] & structural != 0 }) { watch.discover() }
      watch.enqueue()
    }
    guard let stream = FSEventStreamCreate(nil, callback, &context, [root] as CFArray,
      FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.35,
      FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf))
    else { return }
    FSEventStreamSetDispatchQueue(stream, .main)
    if FSEventStreamStart(stream) { self.stream = stream }
    else {
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
    }
  }

  private func discover() {
    refreshRecent = true
    // The rollout can appear before its row in the local index. Retry once.
    retry?.cancel()
    let work = DispatchWorkItem { [weak self] in
      self?.retry = nil
      self?.refreshRecent = true
      self?.enqueue()
    }
    retry = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
  }

  func enqueue() {
    guard pending == nil else { return }
    let work = DispatchWorkItem { [weak self] in
      self?.pending = nil
      self?.changed?()
    }
    pending = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
  }

  func follow(_ chats: [URL: RunningChat], quiet: Set<URL>, until quietDeadline: Date?) {
    expiry?.invalidate()
    expiry = nil
    for url in sources.keys where chats[url] == nil && !quiet.contains(url) {
      sources.removeValue(forKey: url)?.cancel()
    }
    guard !chats.isEmpty || !quiet.isEmpty else { return }
    var added = false
    // Keep the original descriptor across a quiet period. A write can
    // resume tracking without a recurring timer or a speculative count.
    for url in Set(chats.keys).union(quiet) where stream == nil && sources[url] == nil {
      let fd = open(url.path, O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
      guard fd >= 0 else { continue }
      let source = DispatchSource.makeFileSystemObjectSource(
        fileDescriptor: fd, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
      source.setCancelHandler { close(fd) }
      source.setEventHandler { [weak self] in
        guard let self, let current = self.sources[url], current.handle == fd else { return }
        if !current.data.isDisjoint(with: [.delete, .rename, .revoke]) {
          self.sources.removeValue(forKey: url)?.cancel()
        }
        self.enqueue()
      }
      sources[url] = source
      source.resume()
      added = true
    }
    if added { enqueue() } // Close the race between the last read and attaching the watcher.
    let runningDeadline = chats.values.compactMap(\.deadline).min()
    guard let deadline = [runningDeadline, quietDeadline].compactMap({ $0 }).min() else { return }
    expiry = Timer.scheduledTimer(withTimeInterval: max(1, deadline.timeIntervalSinceNow),
      repeats: false) { [weak self] _ in self?.enqueue() }
  }

  deinit { stop() }
}

extension Monitor {
  func setBackground(_ active: Bool, hidden: Bool = false) {
    guard active != watch.active || hidden != watch.hidden else { return }
    let changed = active != watch.active
    if changed { watch.batch = BackgroundBatch() }
    watch.active = active
    if !hidden || !watch.hidden {
      watch.stop()
      if hidden { watch.observeSessions() }
    }
    if active || hidden { watch.follow(runningChats, quiet: quietChats, until: quietDeadline) }
    watch.scheduleConfirmation()
    if active && changed { refresh(force: true) }
    // Hidden changes only redraw the status item. Refresh the strip before showing it.
    if !active && !hidden { update() }
    displayStatus()
  }

  func checkBackground() {
    guard !tracking.paused, watch.hidden || (watch.active &&
      (!runningChats.isEmpty || !quietChats.isEmpty || watch.verifyNow)) else { return }
    guard !busy else { watch.enqueue(); return }
    busy = true
    let previous = runningChats
    let quiet = quietChats
    let store = self.store, generation = watch.generation
    let hidden = watch.hidden, discover = watch.refreshRecent
    let verifying = watch.verifyNow
    watch.refreshRecent = false
    let id = pin ?? current?.id
    store.sessionQueue.async {
      let chats: [URL: RunningChat]
      let verified: Bool?
      if verifying {
        let result = store.activity.verifyRecent(catalog: store.catalog, currentID: id)
        chats = result.running
        verified = result.reliable && chats.isEmpty
      } else if hidden {
        verified = nil
        _ = store.catalog.lookup(id, refreshRecent: discover)
        let urls = store.catalog.recent.filter { !$0.isAgent }.map(\.url)
        chats = store.activity.snapshot(urls, selected: nil, active: false,
          usage: nil, now: Date(), force: true)
      } else {
        verified = nil
        chats = store.activity.recheck(Array(previous.keys) + quiet, at: Date())
      }
      let checked = store.activity.backgroundResult(chats, previous: previous,
        catalog: store.catalog, currentID: id)
      let recent = store.catalog.recent, titles = store.catalog.titles
      let pending = store.activity.quiet, deadline = store.activity.quietDeadline
      DispatchQueue.main.async {
        self.busy = false
        guard generation == self.watch.generation, !self.tracking.paused else {
          if self.panel.isVisible || self.watch.active { self.refresh(force: true) }
          return
        }
        if hidden || chats.isEmpty {
          self.recent = recent
          self.titles = titles
        }
        self.acceptChats(checked.running, quiet: pending, deadline: deadline,
          completed: checked.completed, verified: verified)
      }
    }
  }

  func acceptChats(_ chats: [URL: RunningChat], quiet: Set<URL>, deadline: Date?,
    completed: Set<URL>, verified: Bool? = nil) {
    let previous = runningChats
    let oldAttached = attachedCount
    attachedCount = chats.isEmpty ? 0 : recent.reduce(0) {
      $0 + ($1.isAttached && chats[$1.url] != nil ? 1 : 0)
    }
    runningChats = chats
    quietChats = quiet
    quietDeadline = deadline
    if let menu = openChats { syncChats(menu) }
    guard !tracking.paused else { return }
    if watch.active {
      watch.batch.update(previous: previous, running: chats, confirmed: completed)
      if let verified { watch.batch.verify(idle: verified && quiet.isEmpty) }
      watch.scheduleConfirmation()
    }
    if watch.active || watch.hidden { watch.follow(chats, quiet: quiet, until: deadline) }
    if previous.count != chats.count || verified != nil || oldAttached != attachedCount {
      displayStatus(refreshLabel: oldAttached != attachedCount)
    }
    if diagnostics != nil && (watch.active || watch.hidden) { sampleDiagnostics() }
    let finished = (verified == true && watch.batch.completed) || (!chats.isEmpty && !completed.isEmpty)
    if watch.active && finished && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      blinkMark()
    }
  }

  func displayStatus(refreshLabel: Bool = false) {
    guard let button = item.button else { return }
    let count = tracking.paused ? 0 : runningChats.count
    let done = watch.active && !tracking.paused && watch.batch.completed
    let text = count > 0 ? String(count) : (done ? "●" : "")
    guard refreshLabel || button.title != text else { return }
    item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
    button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
    button.attributedTitle = NSAttributedString(string: text, attributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: done ? 7 : 12, weight: .medium),
      .baselineOffset: done ? 2 : 0,
      .foregroundColor: done ? NSColor.systemGreen : NSColor.labelColor,
    ])
    let label = count > 0 ? runningDetail : (done ? tr("已跟踪的对话已完成", "Tracked chats finished") : "")
    button.setAccessibilityLabel(label.isEmpty ? "TokenWink" : "TokenWink · " + label)
    updateStatusTip()
  }

  func updateStatusTip() {
    let session = current.map { titles[$0.id] ?? $0.id } ?? tr("暂无会话", "No session")
    let activity = runningChats.isEmpty ? "" : runningDetail + "\n"
    item.button?.toolTip = activity + session + tr(" · 点击打开菜单", " · Click for menu")
  }
}
