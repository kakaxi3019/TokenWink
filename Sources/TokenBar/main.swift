import Cocoa
import Core

let defaults = UserDefaults.standard
let preview = CommandLine.arguments.contains("--preview")
// Only one outstanding refresh accesses these cursors, always off the main thread.
final class Store {
  let catalog = Catalog(
    home: ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"))
  let routes = Routes()
  let reader = UsageReader()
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
  private var placement: Placement?
  var quota: Quota?
  var hoverTimer: Timer?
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
      NSColor(srgbRed: 0.075, green: 0.095, blue: 0.125, alpha: 0.96).cgColor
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
    bar.click = { [weak self] in self?.openMenu() }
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
      data = Usage(fixture)
      data?.turn = Usage(fixture)?.last
      let now = Date()
      quota = Quota([
        "timestamp": ISO8601DateFormatter().string(from: now),
        "payload": [
          "type": "token_count",
          "rate_limits": [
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
      let chosen = store.catalog.lookup(fixed ?? store.routes.poll())
      let values = chosen.flatMap { store.reader.read($0.url) }
      let list = store.catalog.recent
      let report = store.feed.latest(list, current: chosen?.url, sample: values?.quota)
      let index = store.catalog.titles
      DispatchQueue.main.async {
        self.busy = false
        if fixed != self.pin {
          self.refresh(force: true)
          return
        }
        self.recent = list
        let minute = Int(Date().timeIntervalSince1970 / 60)
        guard
          self.current != chosen || self.data != values || self.titles != index
            || self.quota != report || self.lastMinute != minute
        else { return }
        self.lastMinute = minute
        self.quota = report
        self.current = chosen
        self.data = values
        self.titles = index
        self.update()
      }
    }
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
    item.button?.toolTip = (current.map { titles[$0.id] ?? $0.id } ?? "暂无会话") + " · 点击查看明细"
  }
  @objc func openMenu() {
    refresh(force: true)
    hover(false)
    showing = true
    defer {
      showing = false
      position()
    }
    let m = NSMenu()
    func row(_ text: String, _ key: String = "", _ checked: Bool = false) {
      let i = m.addItem(
        withTitle: text, action: key.isEmpty ? nil : #selector(select(_:)), keyEquivalent: "")
      i.target = self
      i.representedObject = key
      i.state = checked ? .on : .off
    }
    row(current.map { titles[$0.id] ?? $0.id } ?? "暂无会话")
    let options = m.addItem(withTitle: "自定义显示字段", action: nil, keyEquivalent: "")
    options.submenu = fieldMenu()
    if let q = quota {
      let now = Date()
      row("额度快照 · " + q.timestamp.formatted(date: .abbreviated, time: .shortened))
      if q.isStale(at: now) {
        row("快照已过期，等待更新")
      } else {
        for w in [q.primary, q.secondary].compactMap({ $0 }) {
          row(
            w.period + " 剩余 " + w.percent(at: now) + "    "
              + (w.reset > now ? w.countdown(at: now) + "后重置" : "等待更新"))
        }
      }
    }
    if let d = data {
      if let ctx = d.context {
        m.addItem(.separator())
        row("上下文估算    ·    剩余 " + ctx.display)
        row("已用 " + exact(ctx.used) + " / " + exact(ctx.limit) + "    剩余 " + exact(ctx.remaining))
        row("根据最近一次模型调用的总 Token 数估算")
      }
      for (name, sample) in [("本轮", d.turn), ("会话累计", d.total), ("最近一次模型调用", d.last)] {
        guard let v = sample else { continue }
        m.addItem(.separator())
        row(name + " " + exact(v.sum) + "    ·    命中率 " + v.rate)
        row("输入 " + exact(v.input) + "    输出 " + exact(v.output))
        row("缓存命中 " + exact(v.cache) + "    未命中 " + exact(v.missed))
      }
    }
    m.addItem(.separator())
    row("浮条显示本轮消耗", "turn", mode == "turn")
    row("浮条显示会话累计", "total", mode == "total")
    row("浮条显示最近一次调用", "last", mode == "last")
    m.addItem(.separator())
    row("自动跟随当前查看的会话", "auto", pin == nil)
    for r in recent.prefix(6) {
      row("锁定 · " + (titles[r.id] ?? String(r.id.suffix(10))), r.id, pin == r.id)
    }
    m.addItem(.separator())
    row(defaults.bool(forKey: "hidden") ? "显示浮条" : "隐藏浮条", "hide")
    row("重置位置", "reset")
    row("退出 TokenBar", "quit")
    m.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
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
