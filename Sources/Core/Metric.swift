package enum Metric: String, CaseIterable {
  case membership, model, effort, input, miss, hit, output, rate, turn, turnCalls, apiValue,
    context, remaining,
    quota, reset
  package static let standard: [Metric] = [
    .input, .miss, .hit, .output, .rate, .context, .remaining,
  ]
  package static let compactSet: [Metric] = [.turn, .rate, .remaining, .quota]
  package var name: String {
    switch self {
    case .membership: return "会员 / 接入来源"
    case .model: return "模型"
    case .effort: return "推理强度"
    case .input: return "输入"
    case .miss: return "未命中"
    case .hit: return "命中"
    case .output: return "输出"
    case .rate: return "命中率"
    case .turn: return "本轮"
    case .turnCalls: return "本轮调用"
    case .apiValue: return "API 折合"
    case .context: return "上下文"
    case .remaining: return "剩余"
    case .quota: return "额度余量"
    case .reset: return "额度重置"
    }
  }

  package static func toggling(_ metric: Metric, in fields: [Metric]) -> [Metric] {
    var selected = Set(fields)
    if selected.contains(metric) {
      if selected.count > 1 { selected.remove(metric) }
    } else {
      selected.insert(metric)
    }
    return allCases.filter { selected.contains($0) }
  }
}
