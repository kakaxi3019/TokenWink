import Cocoa
import Core

// Main queue only. File descriptors observe changes without holding log contents.
final class ChatWatch {
  private var sources = [URL: DispatchSourceFileSystemObject]()
  private var pending: DispatchWorkItem?
  private var expiry: Timer?
  var changed: (() -> Void)?
  var active = false
  var batch = BackgroundBatch()

  func stop() {
    pending?.cancel()
    pending = nil
    expiry?.invalidate()
    expiry = nil
    for source in sources.values { source.cancel() }
    sources.removeAll()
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

  func follow(_ chats: [URL: RunningChat]) {
    guard !chats.isEmpty else { stop(); return }
    for url in sources.keys where chats[url] == nil {
      sources.removeValue(forKey: url)?.cancel()
    }
    var added = false
    for url in chats.keys where sources[url] == nil {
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
    expiry?.invalidate()
    let deadline = chats.values.compactMap(\.deadline).min() ?? Date().addingTimeInterval(300)
    expiry = Timer.scheduledTimer(withTimeInterval: max(1, deadline.timeIntervalSinceNow),
      repeats: false) { [weak self] _ in self?.enqueue() }
  }

  deinit { stop() }
}

extension Monitor {
  func setBackground(_ active: Bool) {
    guard active != watch.active else { return }
    watch.active = active
    watch.batch = BackgroundBatch()
    if active {
      watch.follow(runningChats)
      refresh(force: true)
    } else {
      watch.stop()
      // Background changes only redraw the status item. Refresh the strip before showing it.
      update()
    }
    displayStatus()
  }

  func checkBackground() {
    guard watch.active, !tracking.paused, !runningChats.isEmpty else { return }
    guard !busy else { watch.enqueue(); return }
    busy = true
    let previous = runningChats
    let activity = store.activity
    DispatchQueue.global(qos: .utility).async {
      let chats = activity.recheck(Array(previous.keys), at: Date())
      let done = activity.completions(for: previous)
      DispatchQueue.main.async {
        self.busy = false
        guard self.watch.active, !self.tracking.paused else {
          if self.panel.isVisible { self.refresh(force: true) }
          return
        }
        self.acceptChats(chats, completed: done)
      }
    }
  }

  func acceptChats(_ chats: [URL: RunningChat], completed: Set<URL>) {
    let previous = runningChats
    runningChats = chats
    if let menu = openChats { syncChats(menu) }
    guard watch.active, !tracking.paused else { return }
    watch.batch.update(previous: previous, running: chats, confirmed: completed)
    watch.follow(chats)
    displayStatus()
    if !completed.isEmpty && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      blinkMark()
    }
  }

  func displayStatus() {
    guard let button = item.button else { return }
    let count = watch.active && !tracking.paused ? runningChats.count : 0
    let done = watch.active && !tracking.paused && watch.batch.completed
    let text = count > 0 ? String(count) : (done ? "●" : "")
    guard button.title != text else { return }
    item.length = text.isEmpty ? NSStatusItem.squareLength : NSStatusItem.variableLength
    button.imagePosition = text.isEmpty ? .imageOnly : .imageLeading
    button.attributedTitle = NSAttributedString(string: text, attributes: [
      .font: NSFont.monospacedDigitSystemFont(ofSize: done ? 7 : 12, weight: .medium),
      .baselineOffset: done ? 2 : 0,
      .foregroundColor: done ? NSColor.systemGreen : NSColor.labelColor,
    ])
    let label = count > 0 ? Activity.label(count) : (done ? tr("对话已全部完成", "All chats finished") : "")
    button.setAccessibilityLabel(label.isEmpty ? "TokenWink" : "TokenWink · " + label)
  }
}
