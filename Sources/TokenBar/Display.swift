import Cocoa
import Core

let mint = NSColor(srgbRed: 0.42, green: 0.94, blue: 0.75, alpha: 1)
let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.44, alpha: 1)
let blue = NSColor(srgbRed: 0.55, green: 0.80, blue: 1, alpha: 1)
let lilac = NSColor(srgbRed: 0.79, green: 0.73, blue: 1, alpha: 1)
let muted = NSColor(srgbRed: 0.65, green: 0.71, blue: 0.78, alpha: 1)

let coral = NSColor(srgbRed: 1, green: 0.55, blue: 0.51, alpha: 1)
func tintForLevel(_ level: Guidance.Level, normal: NSColor) -> NSColor {
  switch level {
  case .normal: return normal
  case .watch: return NSColor(srgbRed: 1, green: 0.85, blue: 0.49, alpha: 1)
  case .warning: return gold
  case .critical: return coral
  }
}

extension Monitor {
  var fields: [Metric] {
    let selected = defaults.stringArray(forKey: "fields")?.compactMap(Metric.init(rawValue:)) ?? []
    if preview && CommandLine.arguments.contains("--all") { return Metric.allCases }
    if preview { return [.membership] + Metric.standard + [.apiValue] }
    return selected.isEmpty ? Metric.standard : selected
  }
  var mode: String {
    preview
      ? (CommandLine.arguments.contains("--turn") ? "turn" : "total")
      : defaults.string(forKey: "mode") ?? (defaults.bool(forKey: "last") ? "last" : "total")
  }
  var counts: Counts? { mode == "turn" ? data?.turn : mode == "last" ? data?.last : data?.total }
  var modeName: String {
    mode == "turn" ? tr("本轮", "Turn") : mode == "last" ? tr("单次", "Last") : tr("累计", "Total")
  }
  func summary(now: Date) -> NSAttributedString {
    let text = NSMutableAttributedString()
    overflow.removeAll(keepingCapacity: true)
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    func part(_ str: String, _ color: NSColor) -> NSAttributedString {
      NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: color])
    }
    if data == nil {
      return part(waiting.message, waiting == .lostPin || waiting == .unavailable ? gold : blue)
    }
    var parts = [NSAttributedString]()
    func add(_ str: String, _ color: NSColor) { parts.append(part(str, color)) }
    let metrics = fields
    let scoped = metrics.contains {
      [Metric.input, .miss, .hit, .output, .rate, .apiValue].contains($0)
    }
    let prefix = (pin == nil || preview ? "" : "◆ ") + (scoped ? modeName : "")
    if metrics.contains(.membership) {
      add(source.badge(quota, at: now), source == .openAI ? gold : lilac)
    }
    if !prefix.isEmpty { add(prefix, muted) }
    let advice = Guidance(context: data?.context, quota: quota, source: source, now: now)
    let valid = source == .openAI && quota?.isStale(at: now) == false
    let q = advice.quota ?? quota?.primary.flatMap { $0.reset > now ? $0 : nil } ?? quota?.secondary
    if let low = advice.quota, !metrics.contains(.quota) {
      add(low.period + tr("额度 ", " quota ") + low.percent(at: now), low.left <= 5 ? coral : gold)
    }
    let ctx = data?.context
    var ordered = metrics
    if advice.context != nil, let i = ordered.firstIndex(of: .remaining) {
      ordered.insert(ordered.remove(at: i), at: 0)
    }
    if advice.quota != nil, let i = ordered.firstIndex(of: .quota) {
      ordered.insert(ordered.remove(at: i), at: 0)
    }
    for field in ordered {
      var value: String?
      var color = NSColor.white
      switch field {
      case .membership: continue
      case .model:
        value = data?.settings?.model ?? current?.settings?.model
        color = blue
      case .effort:
        value = data?.settings?.effort ?? current?.settings?.effort
        color = lilac
      case .input: value = counts.map { compact($0.input) }
      case .hit:
        value = counts.map { compact($0.cache) }
        color = mint
      case .miss:
        value = counts.map { compact($0.missed) }
        color = gold
      case .rate:
        value = counts?.rate
        color = mint
      case .output:
        value = counts.map { compact($0.output) }
        color = blue
      case .turn:
        value = data?.turn.map { compact($0.sum) }
        color = blue
      case .turnCalls:
        value = data?.turnCalls.map { exact($0) + tr(" 次", "") }
        color = blue
      case .apiValue:
        let api = data?.api
        let amount = mode == "turn" ? api?.turn : mode == "last" ? api?.last : api?.session
        value = pricingPending ? tr("计算中…", "Estimating…") : amount.map(APIValue.dollars)
        color = mint
      case .context: value = ctx.map { compact($0.used) }
      case .remaining:
        value = ctx?.display
        let left = ctx?.percent ?? 100
        color = tintForLevel(Guidance.contextLevel(left), normal: lilac)
      case .quota:
        if let low = advice.quota {
          value = low.period + " " + low.percent(at: now)
        } else {
          value = valid ? q?.percent(at: now) : nil
        }
        color = tintForLevel(Guidance.quotaLevel(advice.quota?.left ?? 100), normal: mint)
      case .reset:
        value = valid ? q?.countdown(at: now) : nil
        color = muted
      }
      let title = field == .model && value != nil ? "" : field.name + " "
      add(title + (value ?? "—"), value == nil ? muted : color)
    }
    let gap = part("   ", muted)
    let widths = parts.map { ceil($0.size().width) }
    let layout = StripLayout(
      widths: widths, gap: ceil(gap.size().width), limit: stripLimit,
      more: ceil(part("+99", blue).size().width))
    for i in parts.indices {
      if i >= layout.visible {
        overflow.append(parts[i].string)
        continue
      }
      if i > 0 { text.append(i == layout.wrap ? part("\n", muted) : gap) }
      text.append(parts[i])
    }
    if !overflow.isEmpty {
      text.append(layout.wrap == layout.visible ? part("\n", muted) : gap)
      text.append(part("+" + String(overflow.count), blue))
    }
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    text.addAttribute(
      .paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
    return text
  }

  func fieldMenu() -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    func option(_ title: String, _ key: String) -> NSMenuItem {
      let i = menu.addItem(withTitle: title, action: #selector(select(_:)), keyEquivalent: "")
      i.target = self
      i.representedObject = key
      return i
    }
    _ = option(tr("精简布局", "Compact layout"), "compact")
    _ = option(tr("标准布局（默认）", "Standard (default)"), "standard")
    _ = option(tr("专业布局", "Pro layout"), "pro")
    menu.addItem(.separator())
    for field in Metric.allCases {
      let i = option(field.name, "field." + field.rawValue)
      i.state = fields.contains(field) ? .on : .off
      i.isEnabled = fields.count > 1 || !fields.contains(field)
    }
    return menu
  }
}

extension Monitor {
  func hover(_ entered: Bool) {
    hoverTimer?.invalidate()
    if entered && data == nil { return }
    if !entered {
      details.orderOut(nil)
      return
    }
    hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: false) { [weak self] _ in
      guard let self, self.panel.isVisible, !self.showing, NSEvent.pressedMouseButtons == 0,
        self.panel.frame.contains(NSEvent.mouseLocation)
      else { return }
      self.drawDetails()
    }
  }
  func drawDetails() {
    if data == nil && !preview {
      hover(false)
      return
    }
    card.layoutExtras(overflow)
    let now = Date()
    let newVisit = !details.isVisible || reactionSession != current?.id || card.source != source
    if newVisit && !preview {
      if reactionSession == current?.id {
        card.visit &+= 1
      } else {
        reactionSession = current?.id
        card.visit = 0
      }
    }
    card.now = now
    card.sample = data
    card.milestones = milestones
    card.pending = pricingPending || (preview && CommandLine.arguments.contains("--pending"))
    card.source = source
    card.quota = quota
    card.chooseReaction(newVisit: newVisit)
    let two = quota?.secondary != nil && quota?.primary != nil && quota?.isStale(at: now) == false
    let size = NSSize(width: 382, height: (two ? 393 : 347) + card.extraHeight)
    details.setContentSize(size)
    guard let screen = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
    let r = panel.frame
    let y = r.minY - screen.minY >= size.height + 8 ? r.minY - size.height - 8 : r.maxY + 8
    details.setFrameOrigin(
      NSPoint(
        x: max(screen.minX, min(screen.maxX - size.width, r.midX - size.width / 2)),
        y: max(screen.minY, min(screen.maxY - size.height, y))))
    card.needsDisplay = true
    if !preview { details.orderFrontRegardless() }
  }
}
