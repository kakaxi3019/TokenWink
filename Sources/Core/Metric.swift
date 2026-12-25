package enum Metric: String, CaseIterable {
  case membership, model, effort, input, miss, hit, output, rate, turn, turnCalls, turnDuration, apiValue,
    context, contextPercent = "remaining",  // Preserve saved field selections.
    quota, reset
  package static let standard: [Metric] = [
    .input, .output, .rate, .contextPercent,
  ]
  static let legacyStandard: [Metric] = [.input, .miss, .hit, .output, .rate, .contextPercent]
  package static let pro: [Metric] = [
    .model, .input, .hit, .output, .rate, .turnCalls, .apiValue, .contextPercent, .quota,
  ]
  package static let compactSet: [Metric] = [.input, .output, .hit]
  package static func resolved(_ stored: [Metric]) -> [Metric] {
    if stored.isEmpty { return standard }
    // Only the original preset used this exact non-canonical order.
    if stored == [.turn, .rate, .contextPercent, .quota] || Set(stored) == Set(compactSet) {
      return compactSet
    }
    return stored.contains(.model) ? stored.filter { $0 != .effort } : stored
  }
  package enum Layout: String {
    case compact, standard, pro, custom
    package init(_ fields: [Metric]) {
      let set = Set(fields)
      if set == Set(Metric.compactSet) {
        self = .compact
      } else if set == Set(Metric.standard) {
        self = .standard
      } else if set == Set(Metric.pro) {
        self = .pro
      } else {
        self = .custom
      }
    }
    package var name: String {
      switch self {
      case .compact: return tr("精简", "Compact")
      case .standard: return tr("标准", "Standard")
      case .pro: return tr("专业", "Pro")
      case .custom: return tr("自定义", "Custom")
      }
    }
  }
  package var name: String {
    switch self {
    case .membership: return tr("会员 / 接入来源", "Plan / provider")
    case .model: return tr("模型", "Model")
    case .effort: return tr("推理强度", "Effort")
    case .input: return tr("输入", "Input")
    case .miss: return tr("未命中", "Uncached")
    case .hit: return tr("命中", "Cached")
    case .output: return tr("输出", "Output")
    case .rate: return tr("缓存命中率", "Cache hit rate")
    case .turn: return tr("本轮", "Turn")
    case .turnCalls: return tr("本轮调用", "Calls")
    case .turnDuration: return tr("本轮耗时", "Turn time")
    case .apiValue: return tr("API 折合", "API est.")
    case .context: return tr("上下文", "Context")
    case .contextPercent: return tr("已用比例", "Used %")
    case .quota: return tr("额度余量", "Quota")
    case .reset: return tr("额度重置", "Reset")
    }
  }

  // The card already shows turn details and both turn and session estimates.
  package func needsCardExtra(mode: String) -> Bool {
    switch self {
    case .input: return true
    case .miss, .hit, .output, .rate: return mode != "turn"
    case .apiValue: return mode == "last"
    default: return false
    }
  }

  package static func toggling(_ metric: Metric, in fields: [Metric]) -> [Metric] {
    var selected = Set(fields)
    if selected.contains(metric) {
      if selected.count > 1 { selected.remove(metric) }
    } else {
      if metric == .model { selected.remove(.effort) }
      if metric == .effort { selected.remove(.model) }
      selected.insert(metric)
    }
    return allCases.filter { selected.contains($0) }
  }
}
