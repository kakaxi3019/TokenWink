import Cocoa
import Core

let defaults = UserDefaults.standard
let preview = CommandLine.arguments.contains("--preview")
// Session cursors and the pricing ledger each have a dedicated serial queue.
final class Store {
  static let home =
    ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
  let catalog = Catalog(home: home)
  // Share the incremental cursors with explicit export lookups. Capture results
  // on this queue before handing them back to the UI.
  let sessionQueue = DispatchQueue(label: "TokenWink.sessions", qos: .utility)
  let routes = Routes(cacheURL: FileManager.default.temporaryDirectory
    .appendingPathComponent("io.github.kakaxi3019.TokenWink.windows"))
  let activity = Activity(launched: NSRunningApplication.runningApplications(withBundleIdentifier: codexID)
    .compactMap(\.launchDate).min())
  // First accessed on the main thread, only when an estimate is requested.
  lazy var prices = ValueReader(root: Self.home.appendingPathComponent("sessions"))
  lazy var pricingQueue: OperationQueue = {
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
  var quietChats = Set<URL>()
  var quietDeadline: Date?
  var currentClock: TurnClock? {
    if preview { return runningChats.values.first?.clock }
    return current.flatMap { runningChats[$0.url]?.clock }
  }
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
  var expandedStripLabel: String?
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
  private var cadence = FollowCadence()
  private(set) var conserving = false
  private var pressure: DispatchSourceMemoryPressure?
  var busy = false, showing = false
  private var pricing: BlockOperation?
  private var usageRevision = 0
  private var pricedRevision = 0
  private var pricedAt = Date.distantPast
  var pricingPending: Bool { pricing != nil }
  private var windowProbe = WindowProbe()
  var preferTop = defaults.bool(forKey: "preferTop")
  private var placement: Placement?
  private var measuredTitle: (text: String, width: CGFloat)?
  private var layoutArea: (window: CGRect, screen: CGRect)?
  private var spaceTransition = SpaceTransition()
  var diagnostics: FollowDiagnostics?
  var attachedCount = 0
  var runningLabel: String {
    let n = runningChats.count
    return attachedCount == 0 ? Activity.label(n)
      : tr("\(n) 个任务进行中", "\(n) task\(n == 1 ? "" : "s") running")
  }
  var runningDetail: String {
    guard attachedCount > 0 else { return runningLabel }
    return runningLabel + tr(" · 含 \(attachedCount) 个侧边聊天", " · \(attachedCount) side chat\(attachedCount == 1 ? "" : "s")")
  }

  func sampleDiagnostics() {
    guard let diagnostics else { return }
    let now = ProcessInfo.processInfo.systemUptime
    guard diagnostics.recording(at: now) else { return }
    diagnostics.sample(now: now, window: focus?.id, count: focus?.count ?? 0, chat: current?.id,
      pinned: pin != nil, visible: panel.isVisible,
      top: panel.frame.midY > (layoutArea?.window.midY ?? panel.frame.midY),
      running: runningChats.count, attached: attachedCount, quiet: quietChats.count, waiting: waiting)
  }

  private let traceUntil = CommandLine.arguments.contains("--trace-follow")
    ? ProcessInfo.processInfo.systemUptime + 300 : nil
  private var otherApp: pid_t?
  private var multipleDisplays = NSScreen.screens.count > 1
  private var focus: WindowFocus?
  private var observedAt = Date.distantPast
  private var focusedSince = Date.distantFuture
  private var openingWindow = false
  private var handoffUntil: TimeInterval?
  private var displayFrame: CGRect?
  var needsChatPin: Bool { waiting == .unconfirmed && pin == nil && current == nil }
  var stripScreen: NSScreen? {
    if multipleDisplays, let displayFrame, let screen = NSScreen.screens.first(where: { $0.frame == displayFrame }) {
      return screen
    }
    return panel.screen ?? NSScreen.main
  }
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
    panel.animationBehavior = .none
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
      // A drop on a different monitor must not overwrite the last good offset.
      if multipleDisplays, let display = self.displayFrame, !display.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) {
        self.position()
        return
      }
      placement.saveOffset(for: panel.frame, in: defaults)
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
    powerChanged()
    for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
        [weak self] _ in self?.powerChanged()
      }
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.displaysChanged() }
    update()
    refresh(force: true)
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.focusChanged() }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self, let timer = self.positionTimer, self.otherApp == nil else { return }
      self.windowProbe = WindowProbe()
      let now = ProcessInfo.processInfo.systemUptime
      self.spaceTransition.pause(at: now)
      self.cadence.changingSpace(at: now)
      self.hidePanel()
      timer.tolerance = 0.01
      timer.fireDate = Date()
    }
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in self?.updateQuotaBorder(at: Date()) }
    scheduleTracking()
  }

  private func powerChanged() {
    let process = ProcessInfo.processInfo
    let hot = process.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    let next = hot || process.isLowPowerModeEnabled
    guard next != conserving else { return }
    conserving = next
    updateQuotaBorder(at: Date())
    if !next { positionTimer?.fireDate = Date() }
  }

  // Install only once an estimate is actually requested. Don't initialize
  // pricing or touch the export preview just to handle a pressure signal.
  private func observePriceCache() {
    guard pressure == nil else { return }
    let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    source.setEventHandler { [weak self] in
      guard let self else { return }
      let file = self.current?.url, reader = self.store.prices
      self.store.pricingQueue.addOperation { reader.trimCache(keeping: file) }
    }
    pressure = source
    source.resume()
  }

  private func displaysChanged() {
    multipleDisplays = NSScreen.screens.count > 1
    windowProbe = WindowProbe()
    displayFrame = nil
    placement = nil
    layoutArea = nil
    hover(false)
    dismissRestoreHint()
    scheduleTracking()
    guard let area = stripScreen?.visibleFrame else { return }
    for window in NSApp.windows where window.isVisible && window.canBecomeKey && !window.isSheet {
      if !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(window.frame) }) {
        window.setFrameOrigin(DisplayLayout.centered(window.frame.size, on: area).origin)
      }
    }
  }

  private func trackingChanged() {
    if tracking.paused {
      watch.stop()
      watch.batch = BackgroundBatch()
      runningChats.removeAll()
      attachedCount = 0
      quietChats.removeAll()
      quietDeadline = nil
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
      update()
      if let menu = openChats { syncChats(menu) }
    }
    scheduleTracking()
    if !tracking.paused && watch.active { refresh(force: true) }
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
    let own = front?.processIdentifier == getpid()
    otherApp = multipleDisplays && !own && front?.bundleIdentifier != codexID
      && visibility.pid != nil && wantsPanel && !defaults.bool(forKey: "hidden")
      ? front?.processIdentifier : nil
    if front?.bundleIdentifier == codexID { focusedSince = Date() }
    else { focusedSince = .distantFuture }
    visibility.focus(codex: front?.bundleIdentifier == codexID ? front?.processIdentifier : nil,
      own: own || otherApp != nil)
    positionTimer?.invalidate()
    positionTimer = nil
    cadence = FollowCadence()
    guard !tracking.paused else { return }
    // Activation can precede the sidebar's new route by a frame or more.
    // Keep the strip hidden until the first short tick samples both together.
    if watch.active, front?.bundleIdentifier == codexID, focus != nil, pin == nil,
      !defaults.bool(forKey: "hidden") {
      hidePanel()
      cadence.resumed(at: ProcessInfo.processInfo.systemUptime)
    } else {
      position()
    }
    guard !defaults.bool(forKey: "hidden"), visibility.pid != nil
    else { return }
    let timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) {
      [weak self] timer in
      guard let self else { return }
      let date = Date()
      let reuse = self.mayCoalesce && !self.busy && self.cadence.reuseGeometry(
        at: ProcessInfo.processInfo.systemUptime, age: date.timeIntervalSince(self.observedAt),
        nextReadIn: self.nextRefresh.timeIntervalSince(date), idleSeconds: self.inputIdleSeconds)
      if !reuse { self.position() }
      self.refreshClock()
      if !reuse { self.refresh() }
      self.scheduleNextProbe(timer)
    }
    positionTimer = timer
    scheduleNextProbe(timer)
  }

  // Query only elapsed system idle time. No event tap, key data or permissions.
  private var inputIdleSeconds: TimeInterval {
    guard let anyInput = CGEventType(rawValue: UInt32.max) else { return 0 }
    return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
  }

  private var mayCoalesce: Bool {
    !multipleDisplays && focus?.count == 1 && wantsPanel && !watch.active && !watch.hidden
      && !showing && !details.isVisible && !bar.pressed && !NSApp.isActive
      && handoffUntil == nil && data != nil && NSEvent.pressedMouseButtons == 0
  }

  private func scheduleNextProbe(_ timer: Timer) {
    guard timer.isValid else { return }
    let idle = (watch.active || idleCount >= 10) && !details.isVisible && NSEvent.pressedMouseButtons == 0
    let conserve = conserving && (!idle || (mayCoalesce && runningChats.isEmpty && inputIdleSeconds >= 3))
    let delay = cadence.interval(at: ProcessInfo.processInfo.systemUptime,
      idle: idle, conserving: conserve)
    timer.tolerance = delay < 0.4 ? 0.01 : 0.08
    if delay != 0.4 { timer.fireDate = Date().addingTimeInterval(delay) }
  }

  private func hidePanel() { setPanel(false, immediate: true) }

  private func setPanel(_ show: Bool, immediate: Bool = false) {
    guard show != wantsPanel || (immediate && !show && panel.isVisible) else { return }
    wantsPanel = show
    transition += 1
    let ticket = transition
    panel.ignoresMouseEvents = !show || handoffUntil != nil
    let animate = !immediate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    if show {
      if !panel.isVisible {
        panel.alphaValue = animate ? 0 : 1
        panel.orderFrontRegardless()
        if diagnostics != nil { sampleDiagnostics() }
      }
      updateQuotaBorder(at: Date())
      refresh(force: true)
    } else { hover(false) }
    let finish = { [weak self] in
      guard let self, self.transition == ticket, !show else { return }
      self.panel.orderOut(nil)
      if self.diagnostics != nil { self.sampleDiagnostics() }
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
    if otherApp != nil && windowProbe.snapshot.above.contains(where: { $0.intersects(frame) }) { return true }
    guard NSApp.isActive else { return false }
    return NSApp.windows.contains { w in
      w !== panel && w !== details && w.isVisible && !w.isMiniaturized
        && (w.canBecomeKey || w.isSheet) && w.frame.intersects(frame)
    }
  }

  private func endIndependentDisplay() {
    otherApp = nil
    visibility.focus(codex: nil, own: false)
    positionTimer?.invalidate()
    positionTimer = nil
    hidePanel()
    setBackground(true)
  }

  private func checkWindows(_ next: WindowFocus?, sampledAt: Date) {
    observedAt = sampledAt
    let old = focus
    guard old != next else {
      if let handoffUntil, ProcessInfo.processInfo.systemUptime >= handoffUntil {
        finishHandoff()
        update()
      }
      return
    }
    focus = next
    if old?.id != next?.id {
      focusedSince = otherApp == nil ? sampledAt : .distantFuture
      openingWindow = next?.appeared(after: old) == true
    }
    let multi = (next?.count ?? 0) > 1 || (old?.count ?? 0) > 1
    if otherApp == nil && multi {
      cadence.switched(at: ProcessInfo.processInfo.systemUptime, opening: openingWindow)
    }
    guard pin == nil else { return }
    let switched = old?.id != next?.id || old?.title != next?.title
    let uncertain = (next?.count ?? 0) > 1 && (old?.count == 1 || old?.copies != next?.copies)
    scan?.cancel()
    if (switched || uncertain) && (old != nil || (next?.count ?? 0) > 1) {
      beginHandoff((next?.count ?? 0) > 1 ? .identifying : .loading, deferLabel: multi && otherApp == nil)
      update()
    }
    nextRefresh = .distantPast
    refresh(force: true)
  }

  // Never carry old counters into a new foreground view. Keep the panel's
  // size while the first incremental read validates the latest route.
  private func beginHandoff(_ state: Waiting, deferLabel: Bool) {
    hover(false)
    if deferLabel && data != nil {
      handoffUntil = ProcessInfo.processInfo.systemUptime + 0.12
      bar.isHidden = true
      panel.ignoresMouseEvents = true
    }
    current = nil
    data = nil
    quota = nil
    waiting = state
  }

  private func finishHandoff() {
    handoffUntil = nil
    bar.isHidden = false
    panel.ignoresMouseEvents = !wantsPanel
  }

  // Opt-in local test stream only. No titles, messages, paths or persistent IDs.
  private func traceFollow() {
    guard let traceUntil, ProcessInfo.processInfo.systemUptime < traceUntil,
      let focus, !preview else { return }
    let frame = panel.frame
    let counts = mode == "turn" ? data?.turn : mode == "last" ? data?.last : data?.sessionTotal
    let fields = [counts?.input, counts?.output, counts?.cache, data?.context?.used, data?.context?.limit]
    let numbers = fields.map { String($0 ?? -1) }.joined(separator: " ")
    let line = "\(Date().timeIntervalSince1970) \(focus.id) \(focus.count) \(frame.midX) \(frame.minY) \(mode) \(numbers)\n"
    try? FileHandle.standardError.write(contentsOf: Data(line.utf8))
  }

  // Window metadata is optional. Never size for a pinned chat in another window.
  private var windowTitleWidth: CGFloat {
    let text: String
    if let title = focus?.title, !title.isEmpty, title != "Codex", title != "ChatGPT" {
      text = title
    } else if pin == nil, let current, let title = titles[current.id], !title.isEmpty {
      text = title
    } else {
      return 192
    }
    if let measuredTitle, measuredTitle.text == text { return measuredTitle.width }
    let width = ceil((String(text.prefix(64)) as NSString).size(withAttributes: [
      .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
    ]).width)
    measuredTitle = (text, width)
    return width
  }

  // Apply width and anchor together so asynchronous usage updates cannot leave
  // a resized strip hanging off its previous left edge for a full tracking tick.
  private func alignPanel(_ size: CGSize) {
    guard let (window, screen) = layoutArea, !bar.pressed || NSEvent.pressedMouseButtons == 0 else {
      if panel.frame.size != size { panel.setContentSize(size) }
      return
    }
    let layout = Placement(window: window, screen: screen, size: size, preferTop: preferTop)
    placement = layout
    let offset = layout.savedOffset(in: defaults)
    let p = layout.safeOrigin(offset: offset, window: window, protect: multipleDisplays,
      titleWidth: windowTitleWidth)
    let old = panel.frame
    if old.size != size || abs(old.minX - p.x) >= 1 || abs(old.minY - p.y) >= 1 {
      if old.size == size { hover(false) }
      panel.setFrame(CGRect(origin: p, size: size), display: false)
      if diagnostics != nil { sampleDiagnostics() }
    }
  }

  func position() {
    guard !showing, !tracking.paused, focusDelay == nil else { return }
    let hidden = defaults.bool(forKey: "hidden")
    let screens = NSScreen.screens
    let sampledAt = Date()
    windowProbe.stripID = wantsPanel && panel.isVisible ? CGWindowID(clamping: panel.windowNumber) : 0
    let target = hidden ? nil : visibility.pid.flatMap { pid in
      multipleDisplays
        ? windowProbe.desktop(Int(pid), other: otherApp, top: screens.first?.frame.maxY ?? 0)
        : windowProbe.target(Int(pid))
    }
    // During a slide even the target can temporarily be off every screen.
    // Hide immediately, before the missing-window path can start a fade.
    let now = ProcessInfo.processInfo.systemUptime
    if windowProbe.stripID != 0, visibility.pid != nil, !hidden,
      spaceTransition.sliding(center: windowProbe.snapshot.stripCenterX, expected: panel.frame.midX,
        dragging: NSEvent.pressedMouseButtons != 0, now: now) {
      cadence.changingSpace(at: now)
      hidePanel()
      return
    }
    let destination = target.flatMap { r -> NSScreen? in
      guard screens.count > 1 else { return screens.first }
      return DisplayLayout.index(for: r, screens: screens.map(\.frame), previous: displayFrame)
        .map { screens[$0] }
    }
    guard let r = target, let display = destination else {
      if otherApp != nil { endIndependentDisplay(); return }
      setBackground(visibility.background(hidden: hidden, hasWindow: false), hidden: hidden)
      setPanel(false, immediate: hidden)
      return
    }
    if otherApp != nil && (!windowProbe.snapshot.sameWindow || !DisplayLayout.independent(
      screen: display.frame, window: r, front: windowProbe.snapshot.foreground, above: windowProbe.snapshot.above)) {
      endIndependentDisplay()
      return
    }
    if let candidate = windowProbe.snapshot.focus {
      let placeholder = spaceTransition.deferWindow(candidate.id, previous: focus?.id,
        frame: r, screen: display.frame, now: now)
      if placeholder { spaceTransition.pause(at: now) }
      if placeholder || spaceTransition.settling(candidate.id, frame: r, now: now) {
        cadence.changingSpace(at: now)
        hidePanel()
        return
      }
    }
    displayFrame = display.frame
    let screen = display.visibleFrame
    if let previous = layoutArea?.window, previous != r, windowProbe.snapshot.sameWindow,
      otherApp == nil, !bar.pressed {
      cadence.moved(at: now)
    }
    layoutArea = (r, screen)
    // Background tracking only checks completion. Even the same window can
    // have navigated or received more tokens before it becomes visible again.
    if watch.active {
      scan?.cancel()
      beginHandoff(.loading, deferLabel: true)
      nextRefresh = .distantPast
      setBackground(false)
    }
    checkWindows(windowProbe.snapshot.focus, sampledAt: sampledAt)
    let pointer = NSEvent.mouseLocation
    if otherApp == nil { cadence.trackControls(pointer: pointer, window: r, at: now) }
    // Move with the host during a drag, but never fight a manual strip drag.
    if bar.pressed && NSEvent.pressedMouseButtons != 0 { return }
    let small = r.width < 754 || CommandLine.arguments.contains("--narrow")
    let available = min(small ? 352 : 850, max(300, min(screen.width, r.width) - 40))
    if small != narrow || stripLimit != available {
      stripLimit = available
      narrow = small
      update()
    }
    alignPanel(panel.frame.size)
    if otherApp != nil && obstructsDialog(panel.frame) {
      endIndependentDisplay()
      return
    }
    if obstructsDialog(panel.frame) {
      setBackground(false, hidden: true)
      hidePanel()
      return
    }
    if watch.hidden { setBackground(false) }
    setPanel(true)
    if details.isVisible && obstructsDialog(details.frame) { hover(false) }
    if NSEvent.pressedMouseButtons != 0 { return }
    // A resize or Space change can put a stationary pointer on the strip
    // without delivering a tracking-area enter or exit event.
    let inside = panel.frame.contains(pointer)
    if inside && !details.isVisible && hoverTimer?.isValid != true { hover(true) }
    if !inside && details.isVisible { hover(false) }
  }
  func refresh(force: Bool = false) {
    guard !tracking.paused, !busy, force || panel.isVisible else { return }
    let routeOnly = !force && Date() < nextRefresh
    let now = ProcessInfo.processInfo.systemUptime
    let resuming = cadence.resuming(at: now)
    let identifying = (waiting == .identifying || waiting == .unconfirmed) && cadence.probing(at: now)
    if routeOnly {
      guard !watch.active, otherApp == nil, pin == nil, resuming || identifying else { return }
    }
    let token = Progress(totalUnitCount: 1)
    scan = token
    busy = true
    let previousChats = runningChats
    let background = watch.active
    let fixed = pin
    let focus = self.focus, since = focusedSince, sample = observedAt
    let opening = openingWindow
    let store = self.store
    let previousID = current?.id
    let handoff = handoffUntil != nil || (!background && fixed == nil && (resuming || identifying))
    store.sessionQueue.async(qos: handoff ? .userInitiated : .utility) {
      let selected = fixed ?? store.routes.poll(focus: focus, home: Store.home, since: since, observedAt: sample)
      // A brief route check that finds no navigation never needs SQLite,
      // activity, pricing or quota work, even when titles are unavailable.
      if routeOnly && selected == previousID {
        DispatchQueue.main.async {
          if token.isCancelled { self.finishCancelledScan(); return }
          self.busy = false
          self.scan = nil
        }
        return
      }
      if handoff, previousID != nil, selected != previousID {
        DispatchQueue.main.async {
          guard !token.isCancelled, self.scan === token, self.pin == nil else { return }
          self.beginHandoff(.loading, deferLabel: true)
        }
      }
      if token.isCancelled {
        DispatchQueue.main.async { self.finishCancelledScan() }
        return
      }
      let record = store.catalog.lookup(selected)
      let reader = record.map { store.activity.reader(for: $0.url) }
      let raw = reader.flatMap { reader -> Usage? in
        guard let record else { return nil }
        var checkAt = reader.bytesRead + 4 * 1024 * 1024
        return reader.read(record.url) {
          if token.isCancelled { return true }
          if fixed == nil && reader.bytesRead >= checkAt {
            checkAt = reader.bytesRead + 4 * 1024 * 1024
            if store.routes.poll(focus: focus, home: Store.home, since: since, observedAt: sample) != selected {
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
      let resumeRead = reader?.deferredURL != nil
      let active = reader?.active(at: Date()) == true
      let status: Waiting
      if record == nil && !FileManager.default.isReadableFile(atPath: Store.home.path) {
        status = .missingHome
      } else if selected == nil {
        status = focus?.unresolved(after: sample.timeIntervalSince(since), opening: opening) ?? .openChat
      } else if record == nil && store.catalog.waitingForIndex {
        status = .loading
      } else if record == nil {
        status = fixed == nil ? .unavailable : .lostPin
      } else if resumeRead {
        status = .loading
      } else if reader?.unavailable == true {
        status = .unavailable
      } else {
        status = active ? .working : .firstCall
      }
      let chosen = record?.resolvingSource(reader?.confirmedSource ?? .unknown)
      let revision = reader?.revision ?? 0
      let list = store.catalog.recent.map { $0.id == chosen?.id ? chosen ?? $0 : $0 }
      let observed = store.activity.snapshot(
        list.filter { !$0.isAgent }.map { $0.url }, selected: chosen?.url,
        active: active && chosen?.isAgent == false, usage: raw,
        now: Date(), force: background || (force && previousChats.isEmpty))
      let (running, completed) = background
        ? store.activity.backgroundResult(observed, previous: previousChats,
          catalog: store.catalog, currentID: selected)
        : (observed, Set<URL>())
      let report = store.feed.latest(list, current: chosen?.url, sample: raw?.quota, activity: store.activity)
      // A navigation can arrive while SQLite is busy or a branch is being read.
      // Recheck the incremental cursor before revealing a switched window.
      if handoff, !token.isCancelled, fixed == nil, selected != nil,
        store.routes.poll(focus: focus, home: Store.home, since: since, observedAt: sample) != selected {
        token.cancel()
      }
      let index = store.catalog.titles
      let stats = store.catalog.milestones
      let quiet = store.activity.quiet
      let deadline = store.activity.quietDeadline
      let recent = background && observed.isEmpty ? store.catalog.recent : list
      DispatchQueue.main.async {
        if fixed != self.pin || token.isCancelled {
          self.finishCancelledScan()
          return
        }
        self.busy = false
        self.scan = nil
        let switching = self.handoffUntil != nil
        if switching { self.finishHandoff() }
        if chosen != nil { self.openingWindow = false }
        // A foreground scan can finish after the user minimizes Codex.
        // Let the watcher confirm a pending last completion before clearing it.
        if !background, self.watch.active, !previousChats.isEmpty, running.isEmpty {
          self.checkBackground()
          return
        }
        self.recent = recent
        let oldAttached = self.attachedCount
        let countChanged = self.runningChats.count != running.count
        let oldClock = self.currentClock
        self.acceptChats(running, quiet: quiet, deadline: deadline, completed: completed)
        self.usageRevision = revision
        let values = self.price(raw, for: chosen, revision: revision)
        let unchanged =
          self.current == chosen && self.data == values && self.quota == report
          && self.waiting == status && !countChanged && oldAttached == self.attachedCount
          && oldClock?.start == self.currentClock?.start
          && oldClock?.waitDeadline == self.currentClock?.waitDeadline
        self.idleCount = unchanged ? min(10, self.idleCount + 1) : 0
        self.nextRefresh = resumeRead ? .distantPast
          : Date().addingTimeInterval(self.idleCount >= 10 ? 1.5 : 0.65)
        if !preview, !self.watch.hidden, !self.watch.active, !self.showing {
          self.resetMenu.onStartup(chosen?.resetOwner)
        }
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard
          switching || !unchanged || self.titles != index
            || Date() >= self.borderDeadline || self.lastMinute != minute || self.milestones != stats
        else { return }
        self.waiting = status
        self.lastMinute = minute
        self.quota = report
        self.milestones = stats
        self.current = chosen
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

  // The strip and the hover card can become visible without another file event.
  func requestEstimate() {
    guard !preview, !tracking.paused, !pricingPending, data?.api == nil else { return }
    data = price(data, for: current, revision: usageRevision, requested: true)
  }

  // Publish counters first. Never let an old tab's pricing completion update a new tab.
  private func price(_ raw: Usage?, for record: Record?, revision: Int, requested: Bool = false) -> Usage? {
    guard let record, record.canEstimate(raw, at: Date()), var usage = raw else {
      pricing?.cancel()
      pricing = nil
      var unpriced = raw
      unpriced?.api = nil
      return unpriced
    }
    // The quota confirmation can arrive seconds after its usage record,
    // without a change to token totals. Retry on that event, not on a timer.
    let same =
      data?.quota == usage.quota && current == record && data?.total == usage.total && data?.sessionTotal == usage.sessionTotal && data?.turn == usage.turn
      && data?.last == usage.last && data?.turnID == usage.turnID && pricedRevision == revision
    if same
      && (pricing != nil || data?.api?.session != nil
        || (data?.api != nil && Date().timeIntervalSince(pricedAt) < 60))
    {
      usage.api = data?.api
      return usage
    }
    // An append during a long scan should reuse that scan, not restart it.
    if pricing != nil, current == record, pricedRevision == revision { return usage }
    pricing?.cancel()
    pricing = nil
    guard requested || details.isVisible || (stripShowsPrice && panel.isVisible) else { return usage }
    pricedRevision = revision
    let job = BlockOperation()
    let snapshot = usage
    let reader = store.prices
    observePriceCache()
    job.addExecutionBlock { [weak self, weak job] in
      guard let job, !job.isCancelled else { return }
      let result = reader.read(record, usage: snapshot, cancelled: { job.isCancelled })
      DispatchQueue.main.async { [weak self] in
        guard let self, self.pricing === job, self.current == record else { return }
        self.pricing = nil
        if self.data?.quota != snapshot.quota || self.data?.total != snapshot.total || self.data?.sessionTotal != snapshot.sessionTotal
          || self.data?.turn != snapshot.turn
          || self.data?.last != snapshot.last || self.data?.turnID != snapshot.turnID
        {
          self.pricedAt = .distantPast
          self.data = self.price(self.data, for: record, revision: revision)
          return
        }
        self.pricedAt = Date()
        let eligible = record.canEstimate(self.data, at: Date())
        self.data?.api = eligible ? (result ?? APIValue()) : nil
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
    guard handoffUntil == nil else { return }
    let now = Date()
    lastClockSecond = currentClock?.seconds(at: now)
    let s = summary(now: now)
    let measured = s.size()
    let width = ceil(measured.width) + 32
    let h = ceil(measured.height) + 2
    let size = NSSize(width: width, height: max(30, h + 12))
    if size != panel.frame.size { alignPanel(size) }
    updateQuotaBorder(at: now)
    label.maximumNumberOfLines = 0
    label.usesSingleLineMode = false
    label.lineBreakMode = .byClipping
    label.frame = NSRect(x: 4, y: floor((size.height - h) / 2), width: width - 8, height: h)
    label.attributedStringValue = s
    if diagnostics != nil { sampleDiagnostics() }
    if traceUntil != nil { traceFollow() }
    let spoken = (showsPin && data != nil ? tr("已锁定会话，", "Pinned chat, ") : "")
      + (expandedStripLabel ?? s.string).replacingOccurrences(of: "\u{FFFC}", with: "")
    label.setAccessibilityLabel(spoken)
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
    updateStatusTip()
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
