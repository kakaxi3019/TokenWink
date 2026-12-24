import Cocoa
import Core

let mint = NSColor(srgbRed: 0.42, green: 0.94, blue: 0.75, alpha: 1)
let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.44, alpha: 1)
let blue = NSColor(srgbRed: 0.55, green: 0.80, blue: 1, alpha: 1)
let lilac = NSColor(srgbRed: 0.79, green: 0.73, blue: 1, alpha: 1)
let muted = NSColor(srgbRed: 0.65, green: 0.71, blue: 0.78, alpha: 1)

private let coral = NSColor(srgbRed: 1, green: 0.55, blue: 0.51, alpha: 1)
private func tintForLevel(_ level: Guidance.Level, normal: NSColor) -> NSColor {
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
    if preview { return [.membership] + Metric.standard + [.apiValue] }
    return selected.isEmpty ? Metric.standard : selected
  }
  var mode: String {
    preview
      ? "total"
      : defaults.string(forKey: "mode") ?? (defaults.bool(forKey: "last") ? "last" : "total")
  }
  var counts: Counts? { mode == "turn" ? data?.turn : mode == "last" ? data?.last : data?.total }
  var modeName: String { mode == "turn" ? "本轮" : mode == "last" ? "单次" : "累计" }
  func summary(now: Date) -> NSAttributedString {
    let text = NSMutableAttributedString()
    let limit: CGFloat = narrow ? 352 : 850
    var line: CGFloat = 0
    func add(_ str: String, _ color: NSColor) {
      let a = NSAttributedString(
        string: str,
        attributes: [
          .foregroundColor: color,
          .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
        ])
      if line > 0 {
        let wrap = line + a.size().width + 16 > limit
        text.append(
          NSAttributedString(
            string: wrap ? "\n" : "    ", attributes: [.font: NSFont.systemFont(ofSize: 12)]))
        line = wrap ? 0 : line + 16
      }
      line += a.size().width
      text.append(a)
    }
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
      add(low.period + "额度 " + low.percent(at: now), low.left <= 5 ? coral : gold)
    }
    let ctx = data?.context
    for field in metrics {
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
        value = data?.turnCalls.map { exact($0) + " 次" }
        color = blue
      case .apiValue:
        let api = data?.api
        let amount = mode == "turn" ? api?.turn : mode == "last" ? api?.last : api?.session
        value = pricingPending ? "计算中…" : amount.map(APIValue.dollars)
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
      add(field.name + " " + (value ?? "—"), value == nil ? muted : color)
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
    _ = option("精简布局", "compact")
    _ = option("恢复默认字段", "standard")
    menu.addItem(.separator())
    for field in Metric.allCases {
      let i = option(field.name, "field." + field.rawValue)
      i.state = fields.contains(field) ? .on : .off
      i.isEnabled = fields.count > 1 || !fields.contains(field)
    }
    return menu
  }
}

// A separate, click-through panel keeps the anchor and keyboard focus stable.
final class DetailCard: NSView {
  var sample: Usage?
  var milestones: Milestones?
  var visit = 0
  private var reaction: (kind: Reaction, text: String)?
  func chooseReaction(newVisit: Bool) {
    if newVisit { reaction = nil }
    guard let sample else {
      reaction = nil
      return
    }
    if pending {
      let advice = Guidance(context: sample.context, quota: quota, source: source, now: now)
      if let message = advice.message {
        reaction = (.guidance, message)
        return
      }
      if let kind = reaction?.kind,
        [.guidance, .free, .subscription, .tier, .weeklyQuota, .easterEgg, .milestone].contains(
          kind)
      {
        reaction = nil
      }
      return
    }
    reaction = Reaction.pick(
      usage: sample, source: source, quota: quota, now: now, visit: visit, keeping: reaction?.kind,
      milestones: milestones)
  }
  var pending = false
  var source: Source = .unknown
  var quota: Quota?
  var now = Date()
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    let bg = NSColor(srgbRed: 0.068, green: 0.082, blue: 0.109, alpha: 0.99)
    bg.setFill()
    let framePath = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 17, yRadius: 17)
    framePath.fill()
    NSColor.white.withAlphaComponent(0.17).setStroke()
    framePath.stroke()
    let edge = bounds.width - 20
    func label(
      _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 12, _ color: NSColor = muted,
      _ right: Bool = false
    ) {
      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(
          ofSize: size, weight: size >= 14 ? .semibold : .medium), .foregroundColor: color,
      ]
      let t = NSAttributedString(string: s, attributes: attributes)
      t.draw(at: NSPoint(x: right ? x - t.size().width : x, y: y))
    }
    func track(_ y: CGFloat, _ percent: Double?, _ color: NSColor) {
      let rect = CGRect(x: 20, y: y, width: edge - 20, height: 5)
      NSColor.white.withAlphaComponent(0.105).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5).fill()
      if let percent, percent > 0 {
        color.setFill()
        NSBezierPath(
          roundedRect: CGRect(x: 20, y: y, width: rect.width * min(percent, 100) / 100, height: 5),
          xRadius: 2.5, yRadius: 2.5
        ).fill()
      }
    }
    let turn = sample?.turn
    func number(_ n: Int?, maxWidth: CGFloat, size: CGFloat) -> String {
      guard let n else { return "—" }
      let value = exact(n)
      let font = NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
      if (value as NSString).size(withAttributes: [.font: font]).width <= maxWidth { return value }
      return String(format: "%.1fM", Double(n) / 1_000_000)
    }
    let badge = source.badge(quota, at: now)
    let color = source == .openAI ? NSColor(srgbRed: 1, green: 0.82, blue: 0.46, alpha: 1) : lilac
    let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    let width = ceil((badge as NSString).size(withAttributes: [.font: font]).width) + 22
    color.withAlphaComponent(0.13).setFill()
    NSBezierPath(
      roundedRect: CGRect(x: 14, y: 11, width: width, height: 27), xRadius: 13.5, yRadius: 13.5
    ).fill()
    label(badge, 25, 15, 14, color)
    if let reaction {
      let icon: String
      let tint: NSColor
      switch reaction.kind {
      case .guidance:
        icon = "exclamationmark.triangle.fill"
        tint =
          Guidance(context: sample?.context, quota: quota, source: source, now: now).critical
          ? coral : gold
      case .weeklyQuota:
        icon = "leaf.fill"
        tint = mint
      case .milestone:
        icon = "medal.fill"
        tint = gold
      case .easterEgg:
        icon = "sparkles"
        tint = lilac
      case .subscription:
        icon = "crown.fill"
        tint = color
      case .tier:
        icon = "star.fill"
        tint = color
      case .session:
        icon = "flag.fill"
        tint = lilac
      case .free:
        icon = "gift.fill"
        tint = mint
      case .local:
        icon = "cpu"
        tint = lilac
      case .custom:
        icon = "slider.horizontal.3"
        tint = lilac
      case .longReply:
        icon = "pencil.line"
        tint = blue
      case .flow:
        icon = "waveform"
        tint = mint
      case .cache:
        icon = "bolt.fill"
        tint = mint
      case .calls:
        icon = "flame.fill"
        tint = gold
      case .volume:
        icon = "sparkles"
        tint = lilac
      case .start:
        icon = "paperplane.fill"
        tint = blue
      }
      let text = NSAttributedString(
        string: reaction.text,
        attributes: [
          .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: tint,
        ])
      let x = edge - ceil(text.size().width)
      if x >= 14 + width + 32 {
        text.draw(at: NSPoint(x: x, y: floor(24.5 - text.size().height / 2)))
        let config = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
          .applying(.init(paletteColors: [tint]))
        if let symbol = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
          .withSymbolConfiguration(config)
        {
          symbol.draw(
            in: CGRect(
              x: x - symbol.size.width - 5, y: floor(24.5 - symbol.size.height / 2),
              width: symbol.size.width, height: symbol.size.height), from: .zero,
            operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
      }
    }
    let api = source == .openAI ? sample?.api : nil
    func usageRow(_ title: String, _ count: Int?, _ amount: Double?, _ y: CGFloat) {
      label(title, 20, y, 13, .white)
      let showAPI = source == .openAI
      label(
        number(count, maxWidth: showAPI ? 127 : 210, size: 16), showAPI ? 213 : edge, y - 3, 16,
        .white, true)
      guard showAPI else { return }
      if pending {
        label("API 计算中…", edge, y, 12, muted, true)
      } else if let amount {
        let text = APIValue.dollars(amount)
        label((text.hasPrefix("<") ? "API " : "API ≈ ") + text, edge, y - 2, 14, mint, true)
      } else {
        label("API —", edge, y, 13, muted, true)
      }
    }
    usageRow("本轮用量", turn?.sum, api?.turn, 50)
    usageRow("会话累计", sample?.total.sum, api?.session, 79)
    let band = CGRect(x: 14, y: 106, width: bounds.width - 28, height: 36)
    mint.withAlphaComponent(0.075).setFill()
    NSBezierPath(roundedRect: band, xRadius: 9, yRadius: 9).fill()
    label("缓存输入", 24, 116, 12, mint)
    label(number(turn?.cache, maxWidth: 140, size: 14), 90, 114, 14, mint)
    label("命中率 " + (turn?.rate ?? "—"), edge - 4, 116, 12, mint, true)
    for (x, name, value, color) in [
      (CGFloat(20), "模型调用", sample?.turnCalls, blue),
      (132, "未缓存输入", turn?.missed, gold),
      (267, "输出", turn?.output, blue),
    ] {
      label(name, x, 152)
      let count = name == "模型调用"
      let text = number(value, maxWidth: count ? 76 : (x == 132 ? 128 : 98), size: 18)
      label(text + (count && value != nil ? " 次" : ""), x, 170, 18, color)
    }
    NSColor.white.withAlphaComponent(0.12).setFill()
    CGRect(x: 20, y: 207, width: edge - 20, height: 1).fill()
    let ctx = sample?.context
    let contextColor = tintForLevel(Guidance.contextLevel(ctx?.percent ?? 100), normal: lilac)
    label("上下文剩余", 20, 223, 13, .white)
    label(
      ctx.map { compact($0.remaining) + " / " + compact($0.limit) + "   " + $0.display } ?? "—",
      edge, 223, 12, contextColor, true)
    track(248, ctx?.percent, contextColor)
    if source != .openAI {
      label("接入方式", 20, 272, 13, .white)
      label(source == .unknown ? "来源待确认" : "自定义服务", edge, 272, 12, lilac, true)
      label("此会话不显示 ChatGPT 套餐和额度", 20, 303)
      return
    }
    label("订阅额度剩余", 20, 272, 13, .white)
    let stale = quota?.isStale(at: now) ?? true
    if let q = quota {
      let t = q.timestamp.formatted(date: .omitted, time: .shortened)
      label((stale ? "已过期 · " : "快照 · ") + t, edge, 273, 11, muted, true)
    }
    let windows = [quota?.primary, quota?.secondary].compactMap { $0 }
    if windows.isEmpty || stale {
      label("等待新的额度记录", 20, 305)
      return
    }
    for (index, w) in windows.enumerated() {
      let y = CGFloat(301 + index * 46)
      let left = w.reset > now ? w.left : nil
      let quotaColor = tintForLevel(Guidance.quotaLevel(left ?? 100), normal: mint)
      label(w.period + "   " + w.percent(at: now), 20, y, 12, quotaColor)
      label(w.countdown(at: now) + (left == nil ? "" : "后重置"), edge, y, 12, muted, true)
      track(y + 21, left, quotaColor)
    }
  }
}

extension Monitor {
  func hover(_ entered: Bool) {
    hoverTimer?.invalidate()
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
    let size = NSSize(width: 382, height: two ? 393 : 347)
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
