import Cocoa
import Core

let defaults = UserDefaults.standard
let preview = CommandLine.arguments.contains("--preview")
// Only one outstanding refresh accesses these cursors, always off the main thread.
final class Store {
  static let home =
    ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
  let catalog = Catalog(home: home)
  let routes = Routes()
  let activity = Activity()
  let prices = ValueReader(root: home.appendingPathComponent("sessions"))
  let pricingQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.qualityOfService = .utility
    queue.maxConcurrentOperationCount = 1
    return queue
  }()
  let feed = QuotaFeed()
}
final class Monitor: NSObject, NSApplicationDelegate {
  let panel = NSPanel(
    contentRect: NSRect(x: 0, y: 0, width: 580, height: 30),
    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
  let bar = Strip(), label = NSTextField(labelWithString: "")
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
  var restoreHint: NSPanel?
  var exportWindow: ReplyWindow?
  weak var openChats: ChatMenu?
  var runningChats = [URL: RunningChat]()
  var currentClock: TurnClock? { current.flatMap { runningChats[$0.url]?.clock } }
  let watch = ChatWatch()
  var blinkGeneration = 0
  var stripShowsTime = false
  private var lastClockSecond: Int?

  // Piggyback on window tracking, without polling the log or pricing again.
  private func refreshClock() {
    guard panel.isVisible, stripShowsTime || details.isVisible, let clock = currentClock else { return }
    let seconds = clock.seconds(at: Date())
    guard lastClockSecond != seconds else { return }
    lastClockSecond = seconds
    if stripShowsTime { update() } else { drawDetails() }
  }
  var recent = [Record](), current: Record?, data: Usage?, titles = [String: String]()
  var narrow = CommandLine.arguments.contains("--narrow")
  let store = Store()
  let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
  var changingStartup = false, checkingRelease = false
  let resetMenu = ResetMenu()
  var waiting = Waiting.loading
  var overflow = [String]()
  var cardExtras = [String]()
  var stripShowsPrice = false
  var stripLimit: CGFloat = 850
  var scan: Progress?
  private var nextRefresh = Date.distantPast
  private var idleCount = 0
  let tracking = TrackingGate()
  private var focusDelay: Timer?
  private var visibility = StripVisibility()
  private var transition = 0
  private var wantsPanel = false
  private var positionTimer: Timer?
  var busy = false, showing = false
  private var pricing: BlockOperation?
  private var pricedRevision = 0
  private var pricedAt = Date.distantPast
  var pricingPending: Bool { pricing != nil }
  private var windowProbe = WindowProbe()
  private var placement: Placement?
  var quota: Quota?
  var milestones: Milestones?
  var source: Source {
    if preview {
      return CommandLine.arguments.contains("--third-party") ? .external("DeepSeek") : .openAI
    }
    return current?.source ?? .unknown
  }
  var hoverTimer: Timer?
  var reactionSession: String?
  var theme: StripTheme = preview
    ? (CommandLine.arguments.contains("--light") ? .light : .dark)
    : StripTheme(rawValue: defaults.string(forKey: "stripTheme") ?? "") ?? .system
  var palette = Palette.night
  let card = DetailCard()
  let details = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: true)
  var lastMinute = -1
  let quotaBorder = QuotaBorder()
  var quotaBorderEnabled = !defaults.bool(forKey: "hideQuotaBorder")
  var borderDeadline = Date.distantFuture
  var pin: String? { defaults.string(forKey: "pin") }
  func applicationDidFinishLaunching(_ n: Notification) {
    if !preview, Bundle.main.bundleIdentifier == Installation.id, Startup.configured {
      toggleStartup(enable: true, migrating: true)
    }
    details.isOpaque = false
    details.backgroundColor = .clear
    details.ignoresMouseEvents = true
    details.hidesOnDeactivate = false
    details.level = .floating
    details.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    details.contentView = card
    bar.hover = { [weak self] inside in self?.hover(inside) }
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    panel.contentView = bar
    bar.wantsLayer = true
    bar.layer?.cornerRadius = 15
    bar.layer?.borderWidth = 0.5
    applyTheme()
    bar.appearanceChanged = { [weak self] in
      guard let self, self.theme == .system,
        self.theme.palette(for: self.bar.effectiveAppearance) !== self.palette
      else { return }
      self.applyTheme()
      self.update()
    }
    label.frame = NSRect(x: 4, y: 7, width: 572, height: 17)
    label.alignment = .center
    bar.addSubview(label)
    setLaunchMark()
    item.button?.setAccessibilityLabel("TokenWink")
    item.button?.target = self
    item.button?.action = #selector(openMenu)
    bar.click = { [weak self] in self?.toggleScope() }
    bar.contextMenu = { [weak self] event in self?.showMenu(event: event) }
    bar.dropped = { [weak self] in
      guard let self, let placement else { return }
      let offset = placement.offset(for: panel.frame)
      defaults.set(offset.x, forKey: placement.atTop ? "topX" : "x")
      defaults.set(offset.y, forKey: placement.atTop ? "topY" : "y")
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main
    ) { note in
      if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?
        .bundleIdentifier == codexID
      {
        NSApp.terminate(nil)
      }
    }
    if preview {
      loadPreview()
      update()
      return
    }
    watch.changed = { [weak self] in self?.checkBackground() }
    tracking.onChange = { [weak self] in self?.trackingChanged() }
    tracking.observe()
    update()
    refresh(force: true)
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.focusChanged() }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.updateQuotaBorder(at: Date()) }
    scheduleTracking()
  }

  private func trackingChanged() {
    if tracking.paused {
      watch.stop()
      displayStatus()
      scan?.cancel()
      if pricing != nil {
        pricing?.cancel()
        pricing = nil
        pricedAt = .distantPast
      }
      openChats?.ticker?.invalidate()
      openChats?.ticker = nil
      dismissRestoreHint()
      hidePanel()
    } else {
      idleCount = 0
      nextRefresh = .distantPast
      windowProbe = WindowProbe()
      if watch.active {
        watch.follow(runningChats)
        displayStatus()
      }
      if let menu = openChats { syncChats(menu) }
    }
    scheduleTracking()
  }

  private func focusChanged() {
    let front = NSWorkspace.shared.frontmostApplication
    guard wantsPanel, front?.bundleIdentifier != codexID, front?.processIdentifier != getpid()
    else { scheduleTracking(); return }
    // A transient activation should neither hide the strip nor start a background batch.
    focusDelay?.invalidate()
    focusDelay = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: false) {
      [weak self] _ in self?.scheduleTracking()
    }
  }

  func scheduleTracking() {
    focusDelay?.invalidate()
    focusDelay = nil
    let front = NSWorkspace.shared.frontmostApplication
    visibility.focus(codex: front?.bundleIdentifier == codexID ? front?.processIdentifier : nil,
      own: front?.processIdentifier == getpid())
    positionTimer?.invalidate()
    positionTimer = nil
    guard !tracking.paused else { return }
    position()
    guard !defaults.bool(forKey: "hidden"), visibility.pid != nil
    else { return }
    positionTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) {
      [weak self] timer in
      guard let self else { return }
      self.position()
      self.refreshClock()
      self.refresh()
      // While idle, coalesce window probes. Activation and hover still use AppKit events.
      if (self.watch.active || self.idleCount >= 10) && !self.details.isVisible && NSEvent.pressedMouseButtons == 0 {
        timer.fireDate = Date().addingTimeInterval(0.8)
      }
    }
    positionTimer?.tolerance = 0.08
  }
  private func hidePanel() { setPanel(false, immediate: true) }

  private func setPanel(_ show: Bool, immediate: Bool = false) {
    guard show != wantsPanel || (immediate && !show && panel.isVisible) else { return }
    wantsPanel = show
    transition += 1
    let ticket = transition
    panel.ignoresMouseEvents = !show
    let animate = !immediate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if show {
      if !panel.isVisible {
        panel.alphaValue = animate ? 0 : 1
        panel.orderFrontRegardless()
      }
      updateQuotaBorder(at: Date())
      refresh(force: true)
    } else { hover(false) }
    let finish = { [weak self] in
      guard let self, self.transition == ticket, !show else { return }
      self.panel.orderOut(nil)
      self.updateQuotaBorder(at: Date())
    }
    if animate {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = show ? 0.12 : 0.10
        panel.animator().alphaValue = show ? 1 : 0
      } completionHandler: { finish() }
    } else {
      panel.alphaValue = show ? 1 : 0
      finish()
    }
  }

  func obstructsDialog(_ frame: NSRect) -> Bool {
    guard NSApp.isActive else { return false }
    return NSApp.windows.contains { w in
      w !== panel && w !== details && w.isVisible && !w.isMiniaturized
        && (w.canBecomeKey || w.isSheet) && w.frame.intersects(frame)
    }
  }

  func position() {
    guard !showing, !tracking.paused, focusDelay == nil else { return }
    let hidden = defaults.bool(forKey: "hidden")
    let target = hidden ? nil : visibility.pid.flatMap { windowProbe.target(Int($0)) }
    setBackground(visibility.background(hidden: hidden, hasWindow: target != nil))
    guard let r = target else {
      setPanel(false, immediate: hidden)
      return
    }
    if NSEvent.pressedMouseButtons != 0 { return }
    guard
      let screen = NSScreen.screens.max(by: { a, b in
        let x = a.frame.intersection(r)
        let y = b.frame.intersection(r)
        return x.width * x.height < y.width * y.height
      })?.visibleFrame
    else { return }
    let small = r.width < 754 || CommandLine.arguments.contains("--narrow")
    let available = min(small ? 352 : 850, max(300, min(screen.width, r.width) - 40))
    if small != narrow || stripLimit != available {
      stripLimit = available
      narrow = small
      update()
    }
    let layout = Placement(window: r, screen: screen, size: panel.frame.size)
    placement = layout
    let yKey = layout.atTop ? "topY" : "y"
    let offset = defaults.object(forKey: yKey).map { _ in
      CGPoint(
        x: defaults.double(forKey: layout.atTop ? "topX" : "x"), y: defaults.double(forKey: yKey))
    }
    let p = layout.origin(offset: offset)
    // AppKit can round a half-point anchor. Avoid moving an already aligned
    // panel on every tick, which also cancels pending hover transitions.
    if abs(panel.frame.minX - p.x) >= 1 || abs(panel.frame.minY - p.y) >= 1 {
      hover(false)
      panel.setFrameOrigin(p)
    }
    if obstructsDialog(panel.frame) { hidePanel(); return }
    setPanel(true)
    if details.isVisible && obstructsDialog(details.frame) { hover(false) }
    // A resize or Space change can put a stationary pointer on the strip
    // without delivering a tracking-area enter or exit event.
    let inside = panel.frame.contains(NSEvent.mouseLocation)
    if inside && !details.isVisible && hoverTimer?.isValid != true { hover(true) }
    if !inside && details.isVisible { hover(false) }
  }
  func refresh(force: Bool = false) {
    guard !tracking.paused, !busy, force || (panel.isVisible && Date() >= nextRefresh) else { return }
    let token = Progress(totalUnitCount: 1)
    scan = token
    busy = true
    let previousChats = runningChats
    let background = watch.active
    let fixed = pin
    let store = self.store
    DispatchQueue.global(qos: .utility).async {
      let selected = fixed ?? store.routes.poll()
      let record = store.catalog.lookup(selected)
      let reader = record.map { store.activity.reader(for: $0.url) }
      let raw = reader.flatMap { reader -> Usage? in
        guard let record else { return nil }
        var checkAt = reader.bytesRead + 4 * 1024 * 1024
        return reader.read(record.url) {
          if token.isCancelled { return true }
          if fixed == nil && reader.bytesRead >= checkAt {
            checkAt = reader.bytesRead + 4 * 1024 * 1024
            if store.routes.poll() != selected {
              token.cancel()
              return true
            }
          }
          return false
        }
      }
      if token.isCancelled {
        DispatchQueue.main.async { self.finishCancelledScan() }
        return
      }
      let active = reader?.active(at: Date()) == true
      let status: Waiting
      if record == nil && !FileManager.default.isReadableFile(atPath: Store.home.path) {
        status = .missingHome
      } else if selected == nil {
        status = .openChat
      } else if record == nil && store.catalog.waitingForIndex {
        status = .loading
      } else if record == nil {
        status = fixed == nil ? .unavailable : .lostPin
      } else if reader?.deferredURL != nil {
        status = .loading
      } else if reader?.unavailable == true {
        status = .unavailable
      } else {
        status = active ? .working : .firstCall
      }
      let chosen = record.map { r -> Record in
        var updated = r
        if let hint = raw?.source, r.source == .unknown || hint != .openAI {
          updated.source = hint
        }
        return updated
      }
      let revision = reader?.revision ?? 0
      let list = store.catalog.recent.map { $0.id == chosen?.id ? chosen ?? $0 : $0 }
      let running = store.activity.snapshot(
        list.filter { !$0.isAgent }.map { $0.url }, selected: chosen?.url,
        active: active && chosen?.isAgent == false, usage: raw,
        now: Date(), force: background)
      let completed = store.activity.completions(for: previousChats)
      let report = store.feed.latest(list, current: chosen?.url, sample: raw?.quota)
      let index = store.catalog.titles
      let stats = store.catalog.milestones
      DispatchQueue.main.async {
        if fixed != self.pin || token.isCancelled {
          self.finishCancelledScan()
          return
        }
        self.busy = false
        self.scan = nil
        self.recent = list
        let countChanged = self.runningChats.count != running.count
        let oldClock = self.currentClock
        self.acceptChats(running, completed: completed)
        let values = self.price(raw, for: chosen, revision: revision)
        let unchanged =
          self.current == chosen && self.data == values && self.quota == report
          && self.waiting == status && !countChanged && oldClock?.start == self.currentClock?.start
        self.idleCount = unchanged ? min(10, self.idleCount + 1) : 0
        self.nextRefresh = Date().addingTimeInterval(self.idleCount >= 10 ? 1.5 : 0.65)
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard
          !unchanged || self.titles != index
            || Date() >= self.borderDeadline || self.lastMinute != minute || self.milestones != stats
        else { return }
        self.waiting = status
        self.lastMinute = minute
        self.quota = report
        self.milestones = stats
        self.current = chosen
        if !preview { self.resetMenu.onStartup(chosen?.resetOwner) }
        self.data = values
        self.titles = index
        self.update()
      }
    }
  }
  private func finishCancelledScan() {
    busy = false
    scan = nil
    if panel.isVisible || watch.active { refresh(force: true) }
  }

  // Publish counters first. Never let an old tab's pricing completion update a new tab.
  private func price(_ raw: Usage?, for record: Record?, revision: Int) -> Usage? {
    guard let record, record.source == .openAI, var usage = raw else {
      pricing?.cancel()
      pricing = nil
      return raw
    }
    let same =
      current == record && data?.total == usage.total && data?.turn == usage.turn
      && data?.last == usage.last && pricedRevision == revision
    if same
      && (pricing != nil || data?.api?.session != nil || Date().timeIntervalSince(pricedAt) < 60)
    {
      usage.api = data?.api
      return usage
    }
    // An append during a long scan should reuse that scan, not restart it.
    if pricing != nil, current == record, pricedRevision == revision { return usage }
    pricing?.cancel()
    pricedRevision = revision
    let job = BlockOperation()
    let snapshot = usage
    let reader = store.prices
    job.addExecutionBlock { [weak self, weak job] in
      guard let job, !job.isCancelled else { return }
      let result = reader.read(record.url, usage: snapshot, cancelled: { job.isCancelled })
      DispatchQueue.main.async { [weak self] in
        guard let self, self.pricing === job, self.current == record else { return }
        self.pricing = nil
        if self.data?.total != snapshot.total || self.data?.turn != snapshot.turn
          || self.data?.last != snapshot.last
        {
          self.pricedAt = .distantPast
          self.data = self.price(self.data, for: record, revision: revision)
          return
        }
        self.pricedAt = Date()
        self.data?.api = result ?? APIValue()
        self.refreshPriceDisplay()
      }
    }
    pricing = job
    store.pricingQueue.addOperation(job)
    return usage
  }

  // The standard and compact strips do not show prices. The next hover
  // reads the latest data even if the card was closed when pricing finished.
  func refreshPriceDisplay() {
    if stripShowsPrice {
      update()
    } else if details.isVisible {
      drawDetails()
    }
  }

  func update() {
    let now = Date()
    lastClockSecond = currentClock?.seconds(at: now)
    let s = summary(now: now)
    let measured = s.size()
    let width = ceil(measured.width) + 32
    let h = ceil(measured.height) + 2
    let size = NSSize(width: width, height: max(30, h + 12))
    if size != panel.frame.size { panel.setContentSize(size) }
    updateQuotaBorder(at: now)
    label.maximumNumberOfLines = 0
    label.usesSingleLineMode = false
    label.lineBreakMode = .byClipping
    label.frame = NSRect(x: 4, y: floor((size.height - h) / 2), width: width - 8, height: h)
    label.attributedStringValue = s
    let spoken = (showsPin && data != nil ? tr("已锁定会话，", "Pinned chat, ") : "")
      + s.string.replacingOccurrences(of: "\u{FFFC}", with: "")
    label.setAccessibilityLabel(([spoken] + overflow).joined(separator: ", "))
    if details.isVisible { drawDetails() }
    if preview {
      drawDetails()
      for (view, file) in [
        (bar as NSView, narrow ? "narrow.png" : "preview.png"), (card as NSView, "details.png"),
      ] {
        if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
          view.cacheDisplay(in: view.bounds, to: rep)
          try? rep.representation(using: .png, properties: [:])?.write(
            to: URL(fileURLWithPath: file))
        }
      }
      NSApp.terminate(nil)
    }
    item.button?.toolTip =
      (current.map { titles[$0.id] ?? $0.id } ?? tr("暂无会话", "No session"))
      + tr(" · 点击打开菜单", " · Click for menu")
  }
  func toggleScope() {
    if data == nil {
      if waiting == .lostPin {
        defaults.removeObject(forKey: "pin")
        waiting = .loading
        update()
      }
      refresh(force: true)
      return
    }
    hover(false)
    defaults.set(mode == "total" ? "turn" : "total", forKey: "mode")
    update()
    position()
  }

}
let app = NSApplication.shared
if !preview, Bundle.main.bundleIdentifier == Installation.id {
  if NSRunningApplication.runningApplications(withBundleIdentifier: Installation.id)
    .contains(where: { $0.processIdentifier != getpid() && !$0.isTerminated }) {
    let alert = NSAlert()
    alert.messageText = tr("请先退出已运行的 TokenBar 或 TokenWink", "Quit the running copy of TokenBar or TokenWink first")
    alert.informativeText = tr("退出后重新打开 TokenWink，原有设置会保留。", "Then reopen TokenWink. Your settings will be preserved.")
    alert.runModal()
    exit(0)
  }
  Installation.initializeLayout(defaults, domain: Installation.id, legacyAgent: Startup.configured)
}
let controller = Monitor()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
