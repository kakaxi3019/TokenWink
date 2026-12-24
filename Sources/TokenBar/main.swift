import Cocoa
import Core

let defaults = UserDefaults.standard
private let preview = CommandLine.arguments.contains("--preview")
// Only one outstanding refresh accesses these cursors, always off the main thread.
final class Store {
  let catalog = Catalog(
    home: ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex"))
  let routes = Routes()
  let reader = UsageReader()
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
  var last: Bool { defaults.bool(forKey: "last") }
  var pin: String? { defaults.string(forKey: "pin") }
  func applicationDidFinishLaunching(_ n: Notification) {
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
      if panel.isVisible { panel.orderOut(nil) }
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
    if panel.frame.origin != p { panel.setFrameOrigin(p) }
    if !panel.isVisible {
      panel.orderFrontRegardless()
      refresh()
    }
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
      let index = store.catalog.titles
      DispatchQueue.main.async {
        self.busy = false
        if fixed != self.pin {
          self.refresh(force: true)
          return
        }
        self.recent = list
        guard self.current != chosen || self.data != values || self.titles != index || preview
        else { return }
        self.current = chosen
        self.data = values
        self.titles = index
        self.update()
      }
    }
  }
  func update() {
    let s = NSMutableAttributedString()
    func add(_ t: String, _ c: NSColor) {
      s.append(
        NSAttributedString(
          string: t,
          attributes: [
            .foregroundColor: c,
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
          ]))
    }
    if let v = last ? data?.last : data?.total {
      add((pin == nil ? "" : "◆ ") + (last ? "单次" : "累计") + "   ", .lightGray)
      let mint = NSColor(srgbRed: 0.42, green: 0.94, blue: 0.75, alpha: 1)
      add("输入 " + compact(v.input), .white)
      add("（", .lightGray)
      add("未命中 " + compact(v.missed), NSColor(srgbRed: 1, green: 0.74, blue: 0.44, alpha: 1))
      add("  ·  ", .lightGray)
      add("命中 " + compact(v.cache), mint)
      add("）", .lightGray)
      add(narrow ? "\n" : " │   ", .gray)
      add("输出 " + compact(v.output), NSColor(srgbRed: 0.55, green: 0.80, blue: 1, alpha: 1))
      add("   │   ", .gray)
      add("命中率 " + v.rate, mint)
      add("   │   ", .gray)
      if let ctx = data?.context {
        add("上下文 " + compact(ctx.used) + "   ", .white)
        add(
          "剩余 " + ctx.display,
          ctx.percent <= 10
            ? .systemRed
            : (ctx.percent <= 25
              ? .systemOrange : NSColor(srgbRed: 0.79, green: 0.73, blue: 1, alpha: 1)))
      } else {
        add("上下文 —   剩余 —", .lightGray)
      }
    } else {
      add("当前页面暂无可用的会话用量", .white)
    }
    let width: CGFloat = narrow ? 378 : 742
    let height: CGFloat = narrow ? 48 : 30
    if panel.frame.width != width { panel.setContentSize(NSSize(width: width, height: height)) }
    label.maximumNumberOfLines = 2
    label.usesSingleLineMode = false
    label.lineBreakMode = .byWordWrapping
    for pt: CGFloat in [11.5, 11, 10.5, 10, 9.5] where s.size().width > width - 18 {
      s.addAttribute(
        .font, value: NSFont.monospacedDigitSystemFont(ofSize: pt, weight: .medium),
        range: NSRange(location: 0, length: s.length))
    }
    let h = ceil(s.size().height) + 1
    label.frame = NSRect(x: 4, y: floor((height - h) / 2), width: width - 8, height: h)
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    s.addAttribute(.paragraphStyle, value: para, range: NSRange(location: 0, length: s.length))
    label.attributedStringValue = s
    if preview && data != nil, let rep = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) {
      bar.cacheDisplay(in: bar.bounds, to: rep)
      try? rep.representation(using: .png, properties: [:])?.write(
        to: URL(fileURLWithPath: narrow ? "narrow.png" : "preview.png"))
      NSApp.terminate(nil)
    }
    let tip = (current.map { titles[$0.id] ?? $0.id } ?? "暂无会话") + " · 点击查看明细，拖动调整位置"
    bar.toolTip = tip
    item.button?.toolTip = tip
  }
  @objc func openMenu() {
    refresh(force: true)
    showing = true
    defer { showing = false }
    let m = NSMenu()
    func row(_ text: String, _ key: String = "", _ checked: Bool = false) {
      let i = m.addItem(
        withTitle: text, action: key.isEmpty ? nil : #selector(select(_:)), keyEquivalent: "")
      i.target = self
      i.representedObject = key
      i.state = checked ? .on : .off
    }
    row(current.map { titles[$0.id] ?? $0.id } ?? "暂无会话")
    if let d = data {
      if let ctx = d.context {
        m.addItem(.separator())
        row("上下文估算    ·    剩余 " + ctx.display)
        row("已用 " + exact(ctx.used) + " / " + exact(ctx.limit) + "    剩余 " + exact(ctx.remaining))
        row("根据最近一次模型调用的总 Token 数估算")
      }
      for (name, v) in [("会话累计", d.total), ("最近一次模型调用", d.last)] {
        m.addItem(.separator())
        row(name + "    ·    命中率 " + v.rate)
        row("输入 " + exact(v.input) + "    输出 " + exact(v.output))
        row("缓存命中 " + exact(v.cache) + "    未命中 " + exact(v.missed))
      }
    }
    m.addItem(.separator())
    row("浮条显示会话累计", "total", !last)
    row("浮条显示最近一次调用", "last", last)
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
    case "last", "total": defaults.set(k == "last", forKey: "last")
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
