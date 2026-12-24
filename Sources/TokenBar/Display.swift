import Cocoa
import Core

let mint = NSColor(srgbRed: 0.42, green: 0.94, blue: 0.75, alpha: 1)
let gold = NSColor(srgbRed: 1, green: 0.74, blue: 0.44, alpha: 1)
let blue = NSColor(srgbRed: 0.55, green: 0.80, blue: 1, alpha: 1)
let lilac = NSColor(srgbRed: 0.79, green: 0.73, blue: 1, alpha: 1)
let muted = NSColor(srgbRed: 0.65, green: 0.71, blue: 0.78, alpha: 1)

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
    let q = quota?.primary ?? quota?.secondary
    let valid = quota?.isStale(at: now) == false
    let ctx = data?.context
    for field in metrics {
      var value: String?
      var color = NSColor.white
      switch field {
      case .membership: continue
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
        value = amount.map(APIValue.dollars)
        color = mint
      case .monthly:
        if let month = month(at: now) {
          value = APIValue.dollars(month.amount) + (month.partial ? "（部分）" : "")
        }
        color = gold
      case .context: value = ctx.map { compact($0.used) }
      case .remaining:
        value = ctx?.display
        let left = ctx?.percent ?? 100
        color = left <= 10 ? .systemRed : left <= 25 ? gold : lilac
      case .quota:
        value = valid ? q?.percent(at: now) : nil
        color = mint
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
  var monthly: MonthlyValue?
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
    let api = source == .openAI ? sample?.api : nil
    let plan = quota?.isStale(at: now) == false ? quota?.plan : nil
    let message =
      monthly.map { "本月折合 " + $0.comparison } ?? api?.comparison(plan: plan)
      ?? (api?.session != nil || api?.turn != nil ? "按标准 API 价格估算" : "")
    let messageFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    if width + 26 + (message as NSString).size(withAttributes: [.font: messageFont]).width <= edge {
      label(message, edge, 17, 12, mint, true)
    }
    for (x, name, value, color) in [
      (CGFloat(20), "模型调用", sample?.turnCalls, blue),
      (132, "未缓存输入", turn?.missed, gold),
      (267, "输出", turn?.output, blue),
    ] {
      label(name, x, 49)
      let count = name == "模型调用"
      let text = number(value, maxWidth: count ? 76 : (x == 132 ? 128 : 98), size: 20)
      label(text + (count && value != nil ? " 次" : ""), x, 67, 20, color)
    }
    let band = CGRect(x: 14, y: 106, width: bounds.width - 28, height: 36)
    mint.withAlphaComponent(0.075).setFill()
    NSBezierPath(roundedRect: band, xRadius: 9, yRadius: 9).fill()
    label("缓存输入", 24, 116, 12, mint)
    label(number(turn?.cache, maxWidth: 140, size: 14), 90, 114, 14, mint)
    label("命中率 " + (turn?.rate ?? "—"), edge - 4, 116, 12, mint, true)
    func usageRow(_ title: String, _ count: Int?, _ amount: Double?, _ y: CGFloat) {
      label(title, 20, y)
      if let amount {
        label(number(count, maxWidth: 114, size: 14), 206, y - 2, 14, .white, true)
        let prefix = amount > 0 && amount < 0.01 ? "API " : "API ≈ "
        label(prefix + APIValue.dollars(amount), edge, y - 1, 13, mint, true)
      } else {
        label(number(count, maxWidth: 205, size: 14), edge, y - 2, 14, .white, true)
      }
    }
    usageRow("本轮总处理量", turn?.sum, api?.turn, 155)
    usageRow("会话累计", sample?.total.sum, api?.session, 178)
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    if let monthly, let fee = APIValue.fee(monthly.plan) {
      color.withAlphaComponent(0.085).setFill()
      NSBezierPath(
        roundedRect: CGRect(x: 14, y: 204, width: bounds.width - 28, height: 36), xRadius: 9,
        yRadius: 9
      ).fill()
      label(monthly.partial ? "本月已计（部分）" : "本月订阅价值", 23, 214, 12, color)
      label(String(format: "月费 $%.0f", fee), 206, 214, 12, muted, true)
      let amount = APIValue.dollars(monthly.amount)
      label((amount.hasPrefix("<") ? "API " : "API ≈ ") + amount, edge - 3, 212, 14, color, true)
      let shift = NSAffineTransform()
      shift.translateX(by: 0, yBy: 44)
      shift.concat()
    }
    NSColor.white.withAlphaComponent(0.12).setFill()
    CGRect(x: 20, y: 207, width: edge - 20, height: 1).fill()
    let ctx = sample?.context
    label("上下文剩余", 20, 223, 13, .white)
    label(
      ctx.map { compact($0.remaining) + " / " + compact($0.limit) + "   " + $0.display } ?? "—",
      edge, 223, 12, lilac, true)
    track(248, ctx?.percent, lilac)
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
      label(w.period + "   " + w.percent(at: now), 20, y, 12, mint)
      label(w.countdown(at: now) + (left == nil ? "" : "后重置"), edge, y, 12, muted, true)
      track(y + 21, left, mint)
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
    card.now = now
    card.sample = data
    card.monthly = month(at: now)
    card.source = source
    card.quota = quota
    let two = quota?.secondary != nil && quota?.primary != nil && quota?.isStale(at: now) == false
    let size = NSSize(width: 382, height: (two ? 393 : 347) + (card.monthly == nil ? 0 : 44))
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
