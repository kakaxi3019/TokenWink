import Cocoa
import Core

// A separate, click-through panel keeps the anchor and keyboard focus stable.
final class DetailCard: NSView {
  var palette = Palette.night
  private var extra = [(String, String?)]()
  var multiple = false
  var chatTitle: String?
  var taskBreakdown: String?
  var chatHeight: CGFloat { (chatTitle == nil ? 0 : 25) + (taskBreakdown == nil ? 0 : 25) }
  var borderLegend = false
  var modelInfo: (model: String?, effort: String?) = (nil, nil)
  var modelHeight: CGFloat { modelInfo.model == nil && modelInfo.effort == nil ? 0 : 27 }
  var extraHeight: CGFloat { extra.isEmpty ? 0 : CGFloat(extra.count) * 22 + 12 }
  func layoutExtras(_ fields: [String]) {
    extra.removeAll(keepingCapacity: true)
    let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    var space: CGFloat = 0
    for field in fields {
      let width = ceil((field as NSString).size(withAttributes: [.font: font]).width)
      if space >= width {
        extra[extra.count - 1].1 = field
        space = 0
      } else {
        extra.append((field, nil))
        space = 342 - width - 20
      }
    }
  }
  var elapsed: String?
  var waitingForTool = false
  var snapshotReduction: CGFloat { sample?.isSnapshot == true ? 99 : 0 }
  var timingHeight: CGFloat { elapsed != nil || sample?.turnDurationMS != nil ? 23 : 0 }
  var sample: Usage?
  var milestones: Milestones?
  var visit = 0
  private var reaction: (kind: Reaction, text: String)?
  private var cadence = ReactionCadence()
  func chooseReaction(newTurn: Bool, entering: Bool) {
    if newTurn {
      reaction = nil
      cadence = ReactionCadence()
    }
    guard let sample, !sample.isSnapshot else {
      reaction = nil
      return
    }
    let advice = Guidance(context: sample.context, quota: quota, source: source, now: now)
    if let message = advice.message {
      reaction = (.guidance, message)
      return
    }
    if reaction?.kind == .guidance { reaction = nil }
    if pending && source == .openAI && quota?.isStale(at: now) == false
      && reaction?.kind == .subscription
    {
      return
    }
    let advance = cadence.update(now: now, total: sample.sessionTotal?.sum ?? 0, entering: entering)
    reaction = Reaction.pick(
      usage: sample, source: source, quota: quota, now: now, visit: visit, keeping: reaction?.kind,
      milestones: milestones, rotation: cadence.rotation, advance: advance)
  }
  var pending = false
  var source: Source = .unknown
  var quota: Quota?
  var now = Date()
  override var isFlipped: Bool { true }
  override func draw(_ dirtyRect: NSRect) {
    palette.card.setFill()
    let framePath = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 17, yRadius: 17)
    framePath.fill()
    palette.line.withAlphaComponent(0.17).setStroke()
    framePath.stroke()
    let edge = bounds.width - 20
    func label(
      _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 12, _ color: NSColor? = nil,
      _ right: Bool = false
    ) {
      let attributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedDigitSystemFont(
          ofSize: size, weight: size >= 14 ? .semibold : .medium), .foregroundColor: color ?? palette.muted,
      ]
      let t = NSAttributedString(string: s, attributes: attributes)
      t.draw(at: NSPoint(x: right ? x - t.size().width : x, y: y))
    }
    func track(_ y: CGFloat, _ percent: Double?, _ color: NSColor, fade: NSColor? = nil) {
      let rect = CGRect(x: 20, y: y, width: edge - 20, height: 5)
      palette.line.withAlphaComponent(0.105).setFill()
      NSBezierPath(roundedRect: rect, xRadius: 2.5, yRadius: 2.5).fill()
      if let percent, percent > 0 {
        let fill = NSBezierPath(
          roundedRect: CGRect(x: 20, y: y, width: rect.width * min(percent, 100) / 100, height: 5),
          xRadius: 2.5, yRadius: 2.5)
        if let fade, let gradient = NSGradient(starting: fade, ending: color) {
          gradient.draw(in: fill, angle: 0)
        } else {
          color.setFill()
          fill.fill()
        }
      }
    }
    if !extra.isEmpty {
      let offset = bounds.height - extraHeight
      palette.line.withAlphaComponent(0.12).setFill()
      CGRect(x: 20, y: offset - 4, width: edge - 20, height: 1).fill()
      for (i, pair) in extra.enumerated() {
        let y = offset + CGFloat(i) * 22 + 6
        label(pair.0, 20, y, 12, palette.blue)
        if let right = pair.1 { label(right, edge, y, 12, palette.lilac, true) }
      }
    }
    let snapshot = sample?.isSnapshot == true
    let turn = snapshot ? nil : sample?.turn
    let badge = source.badge(quota, at: now)
    let color = source == .openAI ? palette.badge : palette.lilac
    let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
    let width = ceil((badge as NSString).size(withAttributes: [.font: font]).width) + 22
    color.withAlphaComponent(0.13).setFill()
    NSBezierPath(
      roundedRect: CGRect(x: 14, y: 11, width: width, height: 27), xRadius: 13.5, yRadius: 13.5
    ).fill()
    label(badge, 25, 15, 14, color)
    if snapshot {
      label(tr("上次快照", "Last snapshot"), edge, 16, 12, palette.secondary, true)
    } else if let reaction {
      let icon: String
      let tint: NSColor
      switch reaction.kind {
      case .guidance:
        icon = "exclamationmark.triangle.fill"
        tint =
          Guidance(context: sample?.context, quota: quota, source: source, now: now).critical
          ? palette.coral : palette.gold
      case .weeklyQuota:
        icon = "leaf.fill"
        tint = palette.mint
      case .milestone:
        icon = "medal.fill"
        tint = palette.gold
      case .easterEgg:
        icon = "sparkles"
        tint = palette.lilac
      case .subscription:
        icon = "crown.fill"
        tint = color
      case .tier:
        icon = "star.fill"
        tint = color
      case .session:
        icon = "flag.fill"
        tint = palette.lilac
      case .free:
        icon = "gift.fill"
        tint = palette.mint
      case .local:
        icon = "cpu"
        tint = palette.lilac
      case .custom:
        icon = "slider.horizontal.3"
        tint = palette.lilac
      case .longReply:
        icon = "pencil.line"
        tint = palette.blue
      case .flow:
        icon = "waveform"
        tint = palette.mint
      case .cache:
        icon = "bolt.fill"
        tint = palette.mint
      case .calls:
        icon = "flame.fill"
        tint = palette.gold
      case .volume:
        icon = "sparkles"
        tint = palette.lilac
      case .start:
        icon = "paperplane.fill"
        tint = palette.blue
      }
      let available = edge - 14 - width - 32
      let measured = (reaction.text as NSString).size(withAttributes: [
        .font: NSFont.systemFont(ofSize: 13, weight: .semibold)
      ]).width
      let size = max(11, min(13, floor(13 * available / max(1, measured))))
      let text = NSAttributedString(
        string: reaction.text,
        attributes: [
          .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: tint,
        ])
      let x = edge - ceil(text.size().width)
      if x < 14 + width + 32 && reaction.kind == .guidance {
        label(tr("留意下方余量", "Check limits below"), edge, 16, 12, tint, true)
      } else if x >= 14 + width + 32 {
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
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    if let chatTitle {
      let caption = multiple ? tr("多窗口 · 统计中", "Multiple windows · Tracking") : tr("已锁定", "Pinned")
      let font = NSFont.systemFont(ofSize: 12, weight: .medium)
      let x = 30 + ceil((caption as NSString).size(withAttributes: [.font: font]).width)
      label(caption, 20, 48, 12, palette.muted)
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingTail
      (chatTitle as NSString).draw(in: CGRect(x: x, y: 48, width: edge - x, height: 18),
        withAttributes: [.font: font, .foregroundColor: palette.ink, .paragraphStyle: style])
      NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: 25)
    }
    if let taskBreakdown {
      label(tr("进行中", "Running"), 20, 48)
      label(taskBreakdown, edge, 48, 12, palette.blue, true)
      NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: 25)
    }
    if modelHeight > 0 {
      let effort = tr("推理强度 ", "Effort ") + (modelInfo.effort ?? "—")
      let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      let width = ceil((effort as NSString).size(withAttributes: [.font: font]).width)
      let style = NSMutableParagraphStyle()
      style.lineBreakMode = .byTruncatingTail
      let model = tr("模型 ", "Model ") + (modelInfo.model ?? "—")
      (model as NSString).draw(
        in: CGRect(x: 20, y: 49, width: edge - 32 - width, height: 20),
        withAttributes: [.font: font, .foregroundColor: palette.blue, .paragraphStyle: style])
      label(effort, edge, 49, 12, palette.lilac, true)
      NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: modelHeight)
    }
    let api = source == .openAI ? sample?.api : nil
    func usageRow(_ title: String, _ count: Int?, _ amount: Double?, _ y: CGFloat, partial: Bool = false) {
      label(title, 20, y, 13, palette.ink)
      let showAPI = source == .openAI && (pending || amount != nil)
      label(
        count.map(compact) ?? "—", showAPI ? 213 : edge, y - 3, 16,
        palette.ink, true)
      guard showAPI else { return }
      if pending {
        label(tr("API 计算中…", "Estimating…"), edge, y, 12, palette.muted, true)
      } else if let amount {
        let text = APIValue.dollars(amount)
        let prefix = partial ? tr("API 已计", "API subtotal") : "API"
        let amountText = prefix + (text.hasPrefix("<") ? " " : " ≈ ") + text
        let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        let width = (amountText as NSString).size(withAttributes: [.font: font]).width
        label(amountText, edge, y - 2, min(14, 14 * (edge - 222) / max(1, width)), palette.mint, true)
      }
    }
    usageRow(sample?.sessionTitle ?? tr("会话累计", "Session"), sample?.sessionTotal?.sum, api?.sessionEstimate, 50,
      partial: api?.partialSession != nil)
    if snapshot {
      label(tr("本轮用量", "This turn"), 20, 79)
      label(tr("等待更新…", "Awaiting update…"), edge, 79, 12, palette.secondary, true)
    } else { usageRow(tr("本轮用量", "This turn"), turn?.sum, api?.turn, 79) }
    if snapshot {
      NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: -snapshotReduction)
    } else {
      let band = CGRect(x: 14, y: 106, width: bounds.width - 28, height: 36)
      palette.mint.withAlphaComponent(0.075).setFill()
      NSBezierPath(roundedRect: band, xRadius: 9, yRadius: 9).fill()
      label(tr("缓存输入", "Cached"), 24, 116, 12, palette.mint)
      label(turn.map { compact($0.cache) } ?? "—", 90, 114, 14, palette.mint)
      label(tr("命中率 ", "Hit rate ") + (turn?.rate ?? "—"), edge - 4, 116, 12, palette.mint, true)
      for (x, name, value, color) in [
        (CGFloat(20), tr("模型调用", "Calls"), sample?.turnCalls, palette.blue),
        (132, tr("未缓存输入", "Uncached"), turn?.missed, palette.gold),
        (267, tr("输出", "Output"), turn?.output, palette.blue),
      ] {
        label(name, x, 152)
        let count = name == tr("模型调用", "Calls")
        let text = value.map(count ? exact : compact) ?? "—"
        label(text + (count && value != nil ? tr(" 次", "") : ""), x, 170, 18, color)
      }
    }
    if let duration = elapsed ?? sample?.turnDurationLabel {
      let title = elapsed == nil ? tr("本轮耗时", "Turn time") : tr("已运行", "Running")
      label(title, 20, 202)
      label(duration, 90, 201, 13, palette.ink)
      if waitingForTool {
        label(tr("等待中", "Waiting"), edge, 202, 12, palette.secondary, true)
      } else if let first = sample?.firstTokenLabel {
        label(tr("首 Token 耗时", "First token"), 186, 202)
        label(first, edge, 201, 13, palette.ink, true)
      }
      NSGraphicsContext.current?.cgContext.translateBy(x: 0, y: timingHeight)
    }
    palette.line.withAlphaComponent(0.12).setFill()
    CGRect(x: 20, y: 207, width: edge - 20, height: 1).fill()
    let ctx = sample?.context
    let contextColor = snapshot ? palette.secondary : ctx.map { palette.contextTint($0.remainingPercent) } ?? palette.muted
    label(tr("上下文已用", "Context used"), 20, 223, 13, palette.ink)
    label(
      ctx.map { compact($0.used) + " / " + compact($0.limit) + "   " + $0.usedDisplay } ?? "—",
      edge, 223, 12, contextColor, true)
    let fade = ctx.map { context -> NSColor in
      let color = palette.contextTint(context.remainingPercent + 12)
      return NSColor(
        srgbRed: color.redComponent * 0.82, green: color.greenComponent * 0.92,
        blue: min(1, color.blueComponent * 1.13), alpha: 1)
    }
    track(248, ctx?.usedPercent, contextColor, fade: snapshot ? nil : fade)
    if source != .openAI {
      label(tr("接入方式", "Provider"), 20, 272, 13, palette.ink)
      label(
        source == .unknown ? tr("来源待确认", "Unknown") : tr("自定义服务", "Custom"), edge, 272, 12, palette.lilac,
        true)
      label(tr("此会话不显示 ChatGPT 套餐和额度", "ChatGPT plan and quota don't apply to this chat"), 20, 303)
      return
    }
    label(tr("订阅额度剩余", "Quota left"), 20, 272, 13, palette.ink)
    let stale = quota?.isStale(at: now) ?? true
    if let q = quota {
      let t = q.timestamp.formatted(date: .omitted, time: .shortened)
      label(
        (stale ? tr("快照已过期 · ", "Stale · ") : tr("快照 · ", "As of · ")) + t, edge, 273, 11, palette.muted,
        true)
    }
    let windows = quota?.windows ?? []
    if let history = quota?.history(at: now) {
      label(tr("上次剩余  ", "Last known  ") + history, 20, 305, 12, palette.muted)
      return
    }
    if windows.isEmpty || stale {
      label(tr("等待新的额度记录", "Waiting for a new quota reading"), 20, 305)
      return
    }
    for (index, w) in windows.enumerated() {
      let y = CGFloat(301 + index * 46)
      let left = w.reset > now ? w.left : nil
      let quotaColor = left.map(palette.quotaTint) ?? palette.muted
      let side = windows.count == 2 && borderLegend
        ? (index == 0 ? tr("上沿 · ", "Top · ") : tr("下沿 · ", "Bottom · ")) : ""
      let amount = left == 0 ? tr("已用尽", "Exhausted") : w.percent(at: now)
      label(side + w.period + "   " + amount, 20, y, 12, quotaColor)
      label(
        w.countdown(at: now) + (left == nil ? "" : tr("后重置", " to reset")), edge, y, 12, palette.muted, true
      )
      track(y + 21, left, quotaColor)
    }
  }
}
