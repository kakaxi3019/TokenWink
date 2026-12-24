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
  let reader = UsageReader()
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
  var recent = [Record](), current: Record?, data: Usage?, titles = [String: String]()
  var narrow = CommandLine.arguments.contains("--narrow")
  let store = Store()
  var busy = false, showing = false
  private var pricing: BlockOperation?
  private var pricedRevision = 0
  private var pricedAt = Date.distantPast
  var pricingPending: Bool { pricing != nil }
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
  let card = DetailCard()
  let details = NSPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  var lastMinute = -1
  var pin: String? { defaults.string(forKey: "pin") }
  func applicationDidFinishLaunching(_ n: Notification) {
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
    bar.layer?.backgroundColor =
      NSColor(srgbRed: 0.075, green: 0.095, blue: 0.125, alpha: 0.82).cgColor
    bar.layer?.borderWidth = 1
    bar.layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
    label.frame = NSRect(x: 4, y: 7, width: 572, height: 17)
    label.alignment = .center
    bar.addSubview(label)
    item.button?.image = NSImage(
      systemSymbolName: "gauge.with.dots.needle.50percent", accessibilityDescription: "Codex Token")
    if item.button?.image == nil { item.button?.title = "T" }
    item.button?.target = self
    item.button?.action = #selector(openMenu)
    bar.click = { [weak self] in self?.toggleScope() }
    bar.contextMenu = { [weak self] in self?.openMenu() }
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
      let fixture = Data(
        #"{"payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"input_tokens":49000,"output_tokens":1000,"cached_input_tokens":48000,"total_tokens":50000},"total_token_usage":{"input_tokens":2500000,"output_tokens":32500,"cached_input_tokens":2400000}}}}"#
          .utf8)
      let highUsage = CommandLine.arguments.contains("--high-usage")
      data = Usage(fixture)
      if highUsage {
        data = Usage(
          Data(
            #"{"payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"input_tokens":49000,"output_tokens":1000,"cached_input_tokens":48000,"total_tokens":50000},"total_token_usage":{"input_tokens":250000000,"output_tokens":3250000,"cached_input_tokens":240000000}}}}"#
              .utf8))
      }
      data?.turn =
        Usage(
          Data(
            #"{"payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1250000,"output_tokens":3450,"cached_input_tokens":1234500},"total_token_usage":{"input_tokens":1250000,"output_tokens":3450,"cached_input_tokens":1234500}}}}"#
              .utf8))?.total
      data?.turnCalls = 8
      if source == .openAI {
        data?.api =
          CommandLine.arguments.contains("--unpriced")
          ? APIValue() : APIValue(session: highUsage ? 306 : 3.06, turn: 0.7558, last: 0.0672)
      }
      let now = Date()
      if CommandLine.arguments.contains("--pro-500") { card.visit = 3 }
      if CommandLine.arguments.contains("--weekly") { card.visit = 1 }
      if CommandLine.arguments.contains("--egg") { card.visit = 2 }
      if CommandLine.arguments.contains("--milestone") {
        data?.api?.sessionCalls = 128
        card.visit = 2
      }
      let previewPlan =
        CommandLine.arguments.contains("--free")
        ? "free" : (CommandLine.arguments.contains("--pro-500") ? "promax" : "prolite")
      quota = Quota([
        "timestamp": ISO8601DateFormatter().string(from: now),
        "payload": [
          "type": "token_count",
          "rate_limits": [
            "plan_type": previewPlan,
            "primary": [
              "window_minutes": 300, "used_percent": 28,
              "resets_at": now.timeIntervalSince1970 + 12240,
            ],
            "secondary": [
              "window_minutes": 10080, "used_percent": 45,
              "resets_at": now.timeIntervalSince1970 + 194400,
            ],
          ],
        ],
      ])
      if source != .openAI { quota = nil }
      update()
      return
    }
    update()
    position()
    refresh(force: true)
    Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in self?.position() }
      .tolerance = 0.08
    Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in self?.refresh() }
      .tolerance = 0.12
  }
  func position() {
    if showing { return }
    guard !defaults.bool(forKey: "hidden"), let r = target() else {
      if panel.isVisible {
        hover(false)
        panel.orderOut(nil)
      }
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
    if small != narrow {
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
    if !panel.isVisible {
      panel.orderFrontRegardless()
      refresh()
    }
    // A resize or Space change can put a stationary pointer on the strip
    // without delivering a tracking-area enter or exit event.
    let inside = panel.frame.contains(NSEvent.mouseLocation)
    if inside && !details.isVisible && hoverTimer?.isValid != true { hover(true) }
    if !inside && details.isVisible { hover(false) }
  }
  func refresh(force: Bool = false) {
    guard !busy, force || panel.isVisible || preview else { return }
    busy = true
    let fixed = pin
    let store = self.store
    DispatchQueue.global(qos: .utility).async {
      let record = store.catalog.lookup(fixed ?? store.routes.poll())
      let raw = record.flatMap { store.reader.read($0.url) }
      let chosen = record.map { r -> Record in
        var updated = r
        if let hint = raw?.source, r.source == .unknown || hint != .openAI {
          updated.source = hint
        }
        return updated
      }
      let revision = store.reader.revision
      let list = store.catalog.recent.map { $0.id == chosen?.id ? chosen ?? $0 : $0 }
      let report = store.feed.latest(list, current: chosen?.url, sample: raw?.quota)
      let index = store.catalog.titles
      let stats = store.catalog.milestones
      DispatchQueue.main.async {
        self.busy = false
        if fixed != self.pin {
          self.refresh(force: true)
          return
        }
        self.recent = list
        let values = self.price(raw, for: chosen, revision: revision)
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard
          self.current != chosen || self.data != values || self.titles != index
            || self.quota != report || self.lastMinute != minute || self.milestones != stats
        else { return }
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
        self.update()
      }
    }
    pricing = job
    store.pricingQueue.addOperation(job)
    return usage
  }

  func update() {
    let s = summary(now: Date())
    let width = ceil(s.size().width) + 32
    let h = ceil(s.size().height) + 2
    let size = NSSize(width: width, height: max(30, h + 12))
    if size != panel.frame.size { panel.setContentSize(size) }
    label.maximumNumberOfLines = 0
    label.usesSingleLineMode = false
    label.lineBreakMode = .byClipping
    label.frame = NSRect(x: 4, y: floor((size.height - h) / 2), width: width - 8, height: h)
    label.attributedStringValue = s
    label.setAccessibilityLabel(s.string)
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
    item.button?.toolTip = (current.map { titles[$0.id] ?? $0.id } ?? "暂无会话") + " · 点击打开菜单"
  }
  func toggleScope() {
    hover(false)
    defaults.set(mode == "total" ? "turn" : "total", forKey: "mode")
    update()
    position()
  }

  @objc func openMenu() {
    refresh(force: true)
    hover(false)
    showing = true
    defer {
      showing = false
      position()
    }
    makeMenu().popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
  }

  func makeMenu() -> NSMenu {
    let menu = NSMenu()
    func row(_ parent: NSMenu, _ text: String, _ key: String = "", _ checked: Bool = false) {
      let item = parent.addItem(
        withTitle: text, action: key.isEmpty ? nil : #selector(select(_:)), keyEquivalent: "")
      item.target = self
      item.representedObject = key
      item.state = checked ? .on : .off
    }
    func group(_ title: String, _ child: NSMenu = NSMenu()) -> NSMenu {
      menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = child
      return child
    }
    let advice = Guidance(context: data?.context, quota: quota, source: source, now: Date())
    if let title = advice.title {
      _ = group(title, tools(advice: advice))
      menu.addItem(.separator())
    }
    let scope = group("统计范围 · " + modeName)
    row(scope, "会话累计", "total", mode == "total")
    row(scope, "本轮提问", "turn", mode == "turn")
    row(scope, "最近一次调用", "last", mode == "last")
    _ = group("显示字段", fieldMenu())
    let sessions = group(pin == nil ? "会话 · 自动跟随" : "会话 · 已锁定")
    row(sessions, "自动跟随", "auto", pin == nil)
    if !recent.isEmpty { sessions.addItem(.separator()) }
    for r in recent.prefix(6) {
      row(sessions, titles[r.id] ?? String(r.id.suffix(10)), r.id, pin == r.id)
    }
    if let d = data {
      let info = group("用量明细")
      info.autoenablesItems = false
      let content = NSMenuItem()
      content.view = UsageMenu(
        title: current.flatMap { titles[$0.id] } ?? "当前会话", usage: d, quota: quota)
      info.addItem(content)
    }
    _ = group("Codex 工具箱", tools())
    menu.addItem(.separator())
    row(menu, defaults.bool(forKey: "hidden") ? "显示浮条" : "隐藏浮条", "hide")
    row(menu, "重置位置", "reset")
    menu.addItem(.separator())
    row(menu, "退出 TokenBar", "quit")
    return menu
  }
  @objc func select(_ i: NSMenuItem) {
    guard let k = i.representedObject as? String else { return }
    switch k {
    case "quit": NSApp.terminate(nil)
    case "hide": defaults.set(!defaults.bool(forKey: "hidden"), forKey: "hidden")
    case "reset":
      defaults.removeObject(forKey: "x")
      defaults.removeObject(forKey: "y")
      defaults.removeObject(forKey: "topX")
      defaults.removeObject(forKey: "topY")
    case "turn", "last", "total": defaults.set(k, forKey: "mode")
    case "standard": defaults.removeObject(forKey: "fields")
    case "compact": defaults.set(Metric.compactSet.map(\.rawValue), forKey: "fields")
    case let key where key.hasPrefix("field."):
      guard let metric = Metric(rawValue: String(key.dropFirst(6))) else { return }
      defaults.set(Metric.toggling(metric, in: fields).map(\.rawValue), forKey: "fields")
    case "auto": defaults.removeObject(forKey: "pin")
    default: defaults.set(k, forKey: "pin")
    }
    if k == "auto" || UUID(uuidString: k) != nil {
      current = nil
      data = nil
    }
    update()
    refresh(force: true)
  }
}
let app = NSApplication.shared
let controller = Monitor()
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
