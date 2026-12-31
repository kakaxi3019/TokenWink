import Cocoa
import Core

private enum FieldGroup {
  case status, model, tokens, cache, turn, limits
  init(_ metric: Metric) {
    switch metric {
    case .membership: self = .status
    case .model, .effort: self = .model
    case .input, .output: self = .tokens
    case .miss, .hit, .rate: self = .cache
    case .turn, .turnCalls, .turnDuration, .apiValue: self = .turn
    case .context, .contextPercent, .quota, .reset: self = .limits
    }
  }
}

private enum StripTypography {
  static let caption = NSFont.systemFont(ofSize: 12)
  static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
  static let gap = NSAttributedString(
    string: "   ", attributes: [.font: font])
  static let spacing = ceil(max(gap.size().width, Palette.night.divider.size().width))
  static let more = ceil(("…" as NSString).size(withAttributes: [.font: font]).width)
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
    // A provider-only change explicitly clears the old model.
    let model = recent == nil ? indexed?.model : recent?.model
    let fallback = model != nil && model == indexed?.model ? indexed?.effort : nil
    return (model, recent?.effort ?? fallback)
  }
  var fields: [Metric] {
    let selected = defaults.stringArray(forKey: "fields")?.compactMap(Metric.init(rawValue:)) ?? []
    if preview && CommandLine.arguments.contains("--all") {
      return Metric.resolved(Metric.allCases)
    }
    if preview && CommandLine.arguments.contains("--timing") {
      return Metric.compactSet + [.turnDuration, .contextPercent]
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
    mode == "turn" ? tr("本轮", "Turn") : mode == "last" ? tr("单次", "Last")
      : data?.isBranch == true ? tr("分支", "Branch") : tr("累计", "Total")
  }
  private func canShowPrice(at now: Date) -> Bool {
    preview ? source == .openAI && quota?.supportsEstimate(at: now) == true
      : current?.canEstimate(data, at: now) == true
  }

  func summary(now: Date) -> NSAttributedString {
    let text = NSMutableAttributedString()
    expandedStripLabel = nil
    cardExtras.removeAll(keepingCapacity: true)
    let font = StripTypography.font
    func part(_ str: String, _ color: NSColor) -> NSAttributedString {
      NSAttributedString(string: str, attributes: [.font: font, .foregroundColor: color])
    }
    if needsChatPin || waiting == .identifying {
      return part(waiting.message, palette.ink)
    }
    let activity = runningChats.isEmpty ? nil : "● " + runningLabel
    let selectedFields = fields
    let awaiting = data?.isSnapshot == true
    stripShowsTime = selectedFields.contains(.turnDuration) || awaiting || (data == nil && waiting == .working)
    let elapsed = stripShowsTime ? currentClock?.seconds(at: now).map(TurnClock.format) : nil
    if data == nil {
      if let activity { text.append(part(activity + "   ", palette.blue)) }
      if let elapsed { text.append(part(Metric.turnDuration.name + " " + elapsed + "   ", palette.ink)) }
      text.append(
        part(waiting.message, waiting == .lostPin || waiting == .unavailable ? palette.gold : palette.blue))
      return text
    }
    if awaiting, let data {
      stripShowsPrice = false
      if let activity { text.append(part(activity + "   ", palette.blue)) }
      if let elapsed { text.append(part(elapsed + "   ", palette.ink)) }
      if showsPin, let icon = palette.pinIcon { text.append(icon) }
      text.append(part(tr("上次快照", "Last snapshot"), palette.secondary))
      if let total = data.sessionTotal {
        text.append(part("   " + data.sessionTitle + " ", palette.secondary))
        text.append(part(compact(total.sum), palette.ink))
      }
      if let ctx = data.context, selectedFields.contains(.contextPercent) || selectedFields.contains(.context) {
        text.append(part("   " + tr("上下文已用 ", "Context used "), palette.secondary))
        text.append(part(ctx.usedDisplay, palette.ink))
      }
      if text.size().width > stripLimit {
        expandedStripLabel = text.string
        return part(tr("上次快照", "Last snapshot") + "  " + (elapsed ?? "")
          + (data.sessionTotal.map { "  " + data.sessionTitle + " " + compact($0.sum) } ?? ""), palette.ink)
      }
      return text
    }
    var parts = [(text: NSAttributedString, group: FieldGroup, field: Metric?)]()
    func add(_ str: String, _ color: NSColor) { parts.append((part(str, color), .status, nil)) }
    let mode = self.mode
    let counts = mode == "turn" ? data?.turn : mode == "last" ? data?.last : data?.sessionTotal
    var metrics = selectedFields
    // Keep input/output together in canonical field lists without rewriting preferences.
    if let index = metrics.firstIndex(of: .input), let output = metrics.firstIndex(of: .output),
      output > index + 1, metrics[(index + 1)..<output].allSatisfy({ $0 == .hit || $0 == .miss })
    {
      metrics.insert(metrics.remove(at: output), at: index + 1)
    }
    stripShowsPrice = metrics.contains(.apiValue) && canShowPrice(at: now)
    if stripShowsPrice && !watch.active && !watch.hidden { requestEstimate() }
    let api = stripShowsPrice ? data?.api : nil
    let amount = mode == "turn" ? api?.turn : mode == "last" ? api?.last : api?.sessionEstimate
    if metrics.contains(.apiValue) && (!stripShowsPrice || (amount == nil && !pricingPending)) {
      metrics.removeAll { $0 == .apiValue }
      if metrics.isEmpty { metrics = [.input, .output] }
    }
    let minimal = metrics == Metric.compactSet
    let scoped = metrics.contains {
      [Metric.input, .miss, .hit, .output, .rate, .apiValue].contains($0)
    }
    let prefix = scoped ? modeName : ""
    if let activity { add(activity, palette.blue) }
    let sharedModel: Bool
    if case .external(let name) = source, metrics.contains(.membership), metrics.contains(.model) {
      sharedModel = modelInfo.model?.caseInsensitiveCompare(name) == .orderedSame
    } else { sharedModel = false }
    if metrics.contains(.membership) && !sharedModel {
      let badge = part(source.badge(quota, at: now), source == .openAI ? palette.gold : palette.lilac)
      parts.append((badge, .status, .membership))
    }
    if showsPin {
      let badge = NSMutableAttributedString(
        attributedString: palette.pinIcon ?? part(tr("锁定", "Pinned"), palette.gold))
      if !prefix.isEmpty { badge.append(part(" " + prefix, palette.muted)) }
      parts.append((badge, .status, nil))
    } else if !prefix.isEmpty {
      add(prefix, palette.muted)
    }
    let advice = Guidance(context: data?.context, quota: quota, source: source, now: now)
    let q = advice.windows.first
    let ctx = data?.context
    let contextColor = ctx.map { palette.contextTint($0.remainingPercent) } ?? palette.muted
    for field in metrics {
      var value: String?
      var color = palette.ink
      switch field {
      case .membership: continue
      case .model:
        let info = modelInfo
        let title = info.model ?? tr("模型 —", "Model —")
        let combined = NSMutableAttributedString(
          attributedString: sharedModel ? part("◇ " + title, palette.lilac)
            : part(title, info.model == nil ? palette.muted : palette.ink))
        if let effort = info.effort { combined.append(part(" · " + effort, palette.secondary)) }
        parts.append((combined, .model, field))
        continue
      case .effort:
        value = modelInfo.effort
      case .input: value = counts.map { compact($0.input) }
      case .hit:
        value = counts.map { compact($0.cache) }
        if !metrics.contains(.rate) { color = palette.mint }
      case .miss:
        value = counts.map { compact($0.missed) }
      case .rate:
        value = counts?.rate
        color = palette.mint
      case .output:
        value = counts.map { compact($0.output) }
      case .turn:
        value = data?.turn.map { compact($0.sum) }
      case .turnCalls:
        value = data?.turnCalls.map { exact($0) + tr(" 次", "") }
      case .turnDuration: value = elapsed ?? data?.turnDurationLabel
      case .apiValue:
        let partial = mode == "total" && api?.partialSession != nil
        value = pricingPending ? tr("计算中…", "Estimating…") : amount.map {
          (partial ? tr("已计 ", "Subtotal ") : "") + APIValue.dollars($0)
        }
      case .context:
        value = ctx.map { compact($0.used) }
        if advice.context != nil { color = contextColor }
      case .contextPercent:
        value = ctx?.usedDisplay
        color = contextColor
      case .quota, .reset:
        if advice.windows.count == 2 {
          let pair = NSMutableAttributedString()
          let caption = field == .quota ? tr("余量 ", "Left ") : tr("重置 ", "Reset ")
          pair.append(NSAttributedString(string: caption,
            attributes: [.font: StripTypography.caption, .foregroundColor: palette.secondary]))
          for (index, window) in advice.windows.enumerated() {
            if index > 0 { pair.append(part(" · ", palette.muted)) }
            let period = window.period.replacingOccurrences(of: " ", with: "")
            pair.append(NSAttributedString(string: period + " ",
              attributes: [.font: StripTypography.caption, .foregroundColor: palette.secondary]))
            if field == .quota {
              pair.append(part(window.percent(at: now), palette.quotaTint(window.left)))
            } else {
              pair.append(part(window.countdown(at: now), palette.muted))
            }
          }
          parts.append((pair, .limits, field))
          continue
        }
        if field == .reset {
          value = q.map { (quota?.windows.count == 2 ? $0.period + " " : "") + $0.countdown(at: now) }
          color = palette.muted
        } else if let q, advice.quota != nil || quota?.windows.count == 2 {
          value = q.period + " " + q.percent(at: now)
        } else {
          value = q?.percent(at: now)
        }
        if field == .quota, let q { color = palette.quotaTint(q.left) }
      }
      let name = minimal && field == .hit ? tr("缓存命中", "Cached") : field.name
      let item = NSMutableAttributedString()
      let title = field == .contextPercent && (!metrics.contains(.context) || advice.context != nil)
        ? tr("上下文已用", "Context used") : name
      item.append(NSAttributedString(string: title + " ",
        attributes: [.font: StripTypography.caption, .foregroundColor: palette.secondary]))
      if field == .contextPercent, let ctx {
        item.append(palette.ring(ctx))
        item.append(part(" ", palette.muted))
      }
      item.append(part(value ?? "—", value == nil ? palette.muted : color))
      parts.append((item, FieldGroup(field), field))
    }
    let gap = StripTypography.gap
    let spacing = StripTypography.spacing
    let more = StripTypography.more
    func separatesGroups(_ i: Int) -> Bool {
      i > 0 && i < parts.count && parts[i - 1].group != .status && parts[i - 1].group != parts[i].group
    }
    func fit() -> StripLayout {
      StripLayout(
        widths: parts.map { ceil($0.text.size().width) }, gap: spacing, limit: stripLimit,
        more: more, separatesGroups: separatesGroups)
    }
    var layout = fit()
    // Compress only on overflow. Keep scope, urgent limits and the user's
    // input/output selection ahead of secondary fields without changing defaults.
    if layout.visible < parts.count {
      expandedStripLabel = parts.map { $0.text.string }.joined(separator: ", ")
      if activity != nil {
        let count = runningChats.count
        parts[0].text = part(tr("● \(count) 个进行中", "● \(count) running"), palette.blue)
      }
      let order = StripLayout.compactOrder(parts.map(\.field),
        contextWarning: advice.context != nil, quotaWarning: advice.quota != nil)
      parts = order.map { parts[$0] }
      layout = fit()
    }
    for i in parts.indices {
      if i >= layout.visible {
        if let field = parts[i].field, field.needsCardExtra(mode: mode) {
          let hidden = parts[i].text.string.replacingOccurrences(of: "\u{FFFC} ", with: "")
          cardExtras.append(modeName + " · " + hidden)
        }
        continue
      }
      if i > 0 {
        let separator = separatesGroups(i) ? palette.divider : gap
        text.append(i == layout.wrap ? part("\n", palette.muted) : separator)
      }
      text.append(parts[i].text)
    }
    if layout.visible < parts.count {
      text.append(layout.wrap == layout.visible ? part("\n", palette.muted) : gap)
      text.append(part("…", palette.secondary))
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
      case .contextPercent: name = tr("上下文已用比例", "Context used (%)")
      case .context: name = tr("上下文已用量", "Context used")
      case .turn: name = tr("本轮总用量", "Turn total")
      case .hit: name = tr("缓存命中量", "Cached input")
      case .miss: name = tr("未缓存输入", "Uncached input")
      default: name = field.name
      }
      let i = option(name, "field." + field.rawValue)
      if field == .apiValue {
        i.toolTip = tr("仅在能确认付费订阅时显示，按标准 API 价格估算。",
          "Shown for verified paid subscriptions at estimated standard API rates.")
      }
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
      guard let self, self.panel.isVisible, !self.panel.ignoresMouseEvents, !self.showing, NSEvent.pressedMouseButtons == 0,
        self.panel.frame.contains(NSEvent.mouseLocation)
      else { return }
      self.requestEstimate()
      self.drawDetails()
    }
  }
  func drawDetails() {
    if data == nil && !preview {
      hover(false)
      return
    }
    card.modelInfo = modelInfo
    card.layoutExtras(cardExtras)
    if !details.isVisible || preview {
      card.multiple = preview ? CommandLine.arguments.contains("--multi-window")
        : !showsPin && WindowProbe.multipleWindows()
    }
    card.borderLegend = quotaBorderEnabled
    let mainCount = runningChats.count - attachedCount
    card.taskBreakdown = attachedCount > 0
      ? tr("主对话 \(mainCount) 个 · 侧边聊天 \(attachedCount) 个",
        "Main chats \(mainCount) · Side chats \(attachedCount)") : nil
    if showsPin || card.multiple {
      let title = preview
        ? (CommandLine.arguments.contains("--blank-title") ? "  " : tr("整理本周开发记录", "Review weekly changes"))
        : current.flatMap { titles[$0.id] }
      let clean = title?.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") ?? ""
      let name = clean.isEmpty ? tr("会话标题不可用", "Chat title unavailable") : clean
      card.chatTitle = current?.isAttached == true ? tr("侧边聊天 · ", "Side chat · ") + name : name
    } else {
      card.chatTitle = nil
    }
    let now = Date()
    let changed =
      reactionSession != current?.id || card.source != source || card.sample?.turnID != data?.turnID
    if !preview {
      reactionSession = current?.id
      card.visit = Reaction.seed(session: current?.id, turn: data?.turnID)
    }
    card.elapsed = currentClock?.seconds(at: now).map(TurnClock.format)
    card.waitingForTool = card.elapsed != nil && (currentClock?.waitDeadline ?? .distantPast) > now
    card.now = now
    card.sample = data
    card.milestones = milestones
    let allowed = canShowPrice(at: now)
    if !allowed { card.sample?.api = nil }
    card.pending = allowed && (pricingPending || (preview && CommandLine.arguments.contains("--pending")))
    card.source = source
    card.quota = source == .openAI && quota?.plan != nil ? quota : nil
    card.chooseReaction(newTurn: changed, entering: !details.isVisible && !preview)
    let two = card.quota?.windows.count == 2 && card.quota?.isStale(at: now) == false
    let size = NSSize(width: 382, height: (two ? 393 : 347) + card.extraHeight + card.modelHeight + card.timingHeight + card.chatHeight - card.snapshotReduction)
    details.setContentSize(size)
    guard let screen = stripScreen?.visibleFrame else { return }
    let r = panel.frame
    details.setFrameOrigin(DisplayLayout.card(size, near: r, in: screen).origin)
    card.needsDisplay = true
    if !preview && !obstructsDialog(details.frame) { details.orderFrontRegardless() }
  }
}
