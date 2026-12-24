import Cocoa
import Core

let mint = NSColor(srgbRed: 0.42, green: 0.94, blue: 0.75, alpha: 1)
let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.44, alpha: 1)
let blue = NSColor(srgbRed: 0.55, green: 0.80, blue: 1, alpha: 1)
let lilac = NSColor(srgbRed: 0.79, green: 0.73, blue: 1, alpha: 1)
let muted = NSColor(srgbRed: 0.65, green: 0.71, blue: 0.78, alpha: 1)

let cyanContext = NSColor(srgbRed: 0.36, green: 0.87, blue: 1, alpha: 1)
let coral = NSColor(srgbRed: 1, green: 0.55, blue: 0.51, alpha: 1)
func quotaTint(_ left: Double) -> NSColor {
  switch Guidance.quotaLevel(left) {
  case .normal, .watch: return mint
  case .warning: return gold
  case .critical: return coral
  }
}

// Context is continuous. Keep alerts discrete and readable without relying on hue.
func contextTint(_ left: Double) -> NSColor {
  let yellow = NSColor(srgbRed: 1, green: 0.87, blue: 0.48, alpha: 1)
  let from: NSColor
  let to: NSColor
  let amount: Double
  switch left {
  case 60...: return cyanContext
  case 30...: (from, to, amount) = (yellow, cyanContext, (left - 30) / 30)
  case 15...: (from, to, amount) = (gold, yellow, (left - 15) / 15)
  case 5...: (from, to, amount) = (coral, gold, (left - 5) / 10)
  default: return coral
  }
  return NSColor(
    srgbRed: from.redComponent + (to.redComponent - from.redComponent) * amount,
    green: from.greenComponent + (to.greenComponent - from.greenComponent) * amount,
    blue: from.blueComponent + (to.blueComponent - from.blueComponent) * amount, alpha: 1)
}

// Keep the symbol at text size and render it once for the dark strip.
private let pinIcon: NSAttributedString? = {
  let label = tr("已锁定会话", "Pinned chat")
  let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
    .applying(.init(paletteColors: [gold]))
  guard
    let symbol = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: label)?
      .withSymbolConfiguration(config)
  else { return nil }
  let attachment = NSTextAttachment()
  attachment.image = symbol
  attachment.bounds = NSRect(x: 0, y: -2, width: symbol.size.width, height: symbol.size.height)
  return NSAttributedString(attachment: attachment)
}()

// The strip always uses the same font, gap and two-digit overflow reservation.
private enum StripTypography {
  static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
  static let gap = NSAttributedString(
    string: "   ", attributes: [.font: font, .foregroundColor: muted])
  static let spacing = ceil(gap.size().width)
  static let more = ceil(("+99" as NSString).size(withAttributes: [.font: font]).width)
  static let paragraph: NSParagraphStyle = {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    return style
  }()
}

extension Monitor {
  var showsPin: Bool { preview ? CommandLine.arguments.contains("--pinned") : pin != nil }

  var modelInfo: (model: String?, effort: String?) {
    let recent = data?.settings
    let indexed = current?.settings
    let model = recent?.model ?? indexed?.model
    let fallback = model == indexed?.model ? indexed?.effort : nil
    return (model, recent?.effort ?? fallback)
  }
  var fields: [Metric] {
    let selected = defaults.stringArray(forKey: "fields")?.compactMap(Metric.init(rawValue:)) ?? []
    if preview && CommandLine.arguments.contains("--all") {
      return Metric.resolved(Metric.allCases)
    }
    if preview && CommandLine.arguments.contains("--compact") { return Metric.compactSet }
    if preview && CommandLine.arguments.contains("--standard") { return Metric.standard }
    if preview && CommandLine.arguments.contains("--persistent") { return Metric.pro }
    if preview { return [.membership] + Metric.standard + [.apiValue] }
    return Metric.resolved(selected)
  }
  var mode: String {
    preview
      ? (CommandLine.arguments.contains("--turn") ? "turn" : "total")
      : defaults.string(forKey: "mode") ?? (defaults.bool(forKey: "last") ? "last" : "total")
  }
  var modeName: String {
    mode == "turn" ? tr("本轮", "Turn") : mode == "last" ? tr("单次", "Last") : tr("累计", "Total")
  }
  func summary(now: Date) -> NSAttributedString {
    let text = NSMutableAttributedString()
    overflow.removeAll(keepingCapacity: true)
    let font = StripTypography.font
    func part(_ str: String, _ color: NSColor) -> NSAttributedString {
      NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: color])
    }
    let activity = runningChats.isEmpty ? nil : "● " + Activity.label(runningChats.count)
    if data == nil {
      if let activity { text.append(part(activity + "   ", blue)) }
      text.append(
        part(waiting.message, waiting == .lostPin || waiting == .unavailable ? gold : blue))
      return text
    }
    var parts = [NSAttributedString]()
    func add(_ str: String, _ color: NSColor) { parts.append(part(str, color)) }
    let mode = self.mode
    let counts = mode == "turn" ? data?.turn : mode == "last" ? data?.last : data?.total
    let metrics = fields
    stripShowsPrice = metrics.contains(.apiValue)
    let minimal = metrics == Metric.compactSet
    let scoped = metrics.contains {
      [Metric.input, .miss, .hit, .output, .rate, .apiValue].contains($0)
    }
    let prefix = scoped ? modeName : ""
    if let activity { add(activity, blue) }
    if metrics.contains(.membership) {
      add(source.badge(quota, at: now), source == .openAI ? gold : lilac)
    }
    if showsPin {
      let badge = NSMutableAttributedString(
        attributedString: pinIcon ?? part(tr("锁定", "Pinned"), gold))
      if !prefix.isEmpty { badge.append(part(" " + prefix, muted)) }
      parts.append(badge)
    } else if !prefix.isEmpty {
      add(prefix, muted)
    }
    let advice = Guidance(context: data?.context, quota: quota, source: source, now: now)
    let valid = source == .openAI && quota?.isStale(at: now) == false
    let q = advice.quota ?? quota?.primary.flatMap { $0.reset > now ? $0 : nil } ?? quota?.secondary
    if !minimal, let low = advice.quota, !metrics.contains(.quota) {
      add(low.period + tr("额度 ", " quota ") + low.percent(at: now), quotaTint(low.left))
    }
    let ctx = data?.context
    let contextColor = ctx.map { contextTint($0.percent) } ?? muted
    let firstMetric = parts.count
    var priority = [Int]()
    for field in metrics {
      var value: String?
      var color = NSColor.white
      switch field {
      case .membership: continue
      case .model:
        let info = modelInfo
        let title = info.model ?? tr("模型 —", "Model —")
        let combined = NSMutableAttributedString(
          attributedString: part(title, info.model == nil ? muted : blue))
        if let effort = info.effort { combined.append(part(" · " + effort, lilac)) }
        parts.append(combined)
        continue
      case .effort:
        value = modelInfo.effort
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
      case .context:
        value = ctx.map { compact($0.used) }
        color = contextColor
      case .remaining:
        value = ctx?.display
        color = contextColor
      case .quota:
        if let low = advice.quota {
          value = low.period + " " + low.percent(at: now)
        } else {
          value = valid ? q?.percent(at: now) : nil
        }
        color = quotaTint(advice.quota?.left ?? 100)
      case .reset:
        value = valid ? q?.countdown(at: now) : nil
        color = muted
      }
      if (advice.context != nil && (field == .context || field == .remaining))
        || (advice.quota != nil && field == .quota)
      {
        priority.append(parts.count)
      }
      let name = minimal && field == .hit ? tr("缓存命中", "Cached") : field.name
      let title = name + " "
      add(title + (value ?? "—"), value == nil ? muted : color)
    }
    let gap = StripTypography.gap
    let spacing = StripTypography.spacing
    let more = StripTypography.more
    func fit() -> StripLayout {
      StripLayout(
        widths: parts.map { ceil($0.size().width) }, gap: spacing, limit: stripLimit, more: more)
    }
    var layout = fit()
    // Preserve muscle memory. Only move a warning if it would otherwise be hidden.
    if priority.contains(where: { $0 >= layout.visible }) {
      let items = priority.map { parts[$0] }
      for i in priority.reversed() { parts.remove(at: i) }
      parts.insert(contentsOf: items, at: firstMetric)
      layout = fit()
    }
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
    text.addAttribute(
      .paragraphStyle, value: StripTypography.paragraph,
      range: NSRange(location: 0, length: text.length))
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
    let fields = self.fields
    let current = Metric.Layout(fields)
    for preset in [Metric.Layout.compact, .standard, .pro] {
      let item = option(preset.name, preset.rawValue)
      item.state = current == preset ? .on : .off
    }
    menu.addItem(.separator())
    for field in Metric.allCases {
      if field == .input || field == .context || field == .quota { menu.addItem(.separator()) }
      let name: String
      switch field {
      case .model: name = tr("模型与推理强度", "Model and effort")
      case .effort: name = tr("仅显示推理强度", "Effort only")
      case .remaining: name = tr("上下文剩余比例", "Context remaining")
      case .context: name = tr("上下文已用量", "Context used")
      case .turn: name = tr("本轮总用量", "Turn total")
      case .hit: name = tr("缓存命中量", "Cached input")
      case .miss: name = tr("未缓存输入", "Uncached input")
      default: name = field.name
      }
      let i = option(name, "field." + field.rawValue)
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
    card.modelInfo = modelInfo
    card.layoutExtras(overflow)
    let now = Date()
    let changed =
      reactionSession != current?.id || card.source != source || card.sample?.turnID != data?.turnID
    if !preview {
      reactionSession = current?.id
      card.visit = Reaction.seed(session: current?.id, turn: data?.turnID)
    }
    card.now = now
    card.sample = data
    card.milestones = milestones
    card.pending = pricingPending || (preview && CommandLine.arguments.contains("--pending"))
    card.source = source
    card.quota = quota
    card.chooseReaction(newTurn: changed, entering: !details.isVisible && !preview)
    let two = quota?.secondary != nil && quota?.primary != nil && quota?.isStale(at: now) == false
    let size = NSSize(width: 382, height: (two ? 393 : 347) + card.extraHeight + card.modelHeight)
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
