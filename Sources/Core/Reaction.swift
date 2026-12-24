import Foundation

// Only fixed phrases and local counters reach the card. No prompt or account text.
package enum Reaction {
  case subscription, tier, free, local, custom, context, longReply, flow, cache, calls, volume,
    session, start, weeklyQuota, milestone, easterEgg

  private static let greetings = [
    "Go": ["灵感就位，轻快出发", "带上好奇心，出发！"],
    "Plus": ["创意加号，今天也闪亮", "好点子，再加一点光"],
    "Pro 100": ["灵感领航员，欢迎回来", "今天的主场，交给你", "为你的好点子加冕"],
    "Pro 200": ["星光领航员，欢迎回来", "灵感双翼，准备起飞", "愿每个构想都有回响"],
    "Pro 500": ["星河领航员，欢迎回来", "星辰就位，等你落笔", "为你的想象力铺开星河"],
  ]

  package static func pick(
    usage: Usage, source: Source, quota: Quota?, now: Date, visit: Int,
    keeping previous: Reaction? = nil, milestones: Milestones? = nil
  ) -> (kind: Reaction, text: String)? {
    var choices = [(Reaction, [String])]()
    let plan = source == .openAI && quota?.isStale(at: now) == false ? quota?.plan : nil
    let welcome = plan.flatMap { greetings[$0] }
    if welcome != nil, let api = usage.api, (api.session ?? 0) >= 100 || (api.turn ?? 0) >= 10 {
      choices.append((.subscription, ["这波灵感，赚麻了！", "灵感满格，创意尽兴！", "这场创作，酣畅淋漓！"]))
    }
    if plan == "Free" {
      choices.append((.free, ["灵感无价，尽情发挥！", "好奇心，自带无限可能", "一个点子，万种可能", "今天也有灵感相伴", "小小开场，大大想象"]))
    }
    if let turn = usage.turn, turn.input >= 10_000, Double(turn.cache) / Double(turn.input) >= 0.95
    {
      choices.append((.cache, ["\(turn.rate) 命中，默契拉满！", "缓存接力，灵感继续", "命中率 \(turn.rate)，好配合！"]))
    }
    if let welcome { choices.append((.tier, welcome)) }
    if let calls = usage.turnCalls, calls >= 10 {
      choices.append((.calls, ["\(calls) 次调用，一气呵成！", "\(calls) 次接力，灵感不停", "这套连招，漂亮！"]))
    }
    if let turn = usage.turn, turn.sum >= 1_000_000 {
      choices.append(
        (.volume, ["本轮 \(turn.sum / 1_000_000)M+，精彩！", "百万 Token，大场面！", "这一轮，灵感如泉涌"]))
    }
    if usage.total.sum >= 10_000_000 {
      let millions = usage.total.sum / 1_000_000
      choices.append((.session, ["累计 \(millions)M+，一路生花", "长篇对话，精彩还在继续"]))
    }
    if let context = usage.context, context.percent <= 10 {
      choices.append((.context, ["上下文余 \(context.display)，留个小结吧", "聊了这么多，值得收藏", "给这段灵感留个书签"]))
    }
    if usage.turnCalls == 1, let output = usage.turn?.output, output >= 2_000 {
      choices.append((.longReply, ["一气呵成，输出 \(output) Token", "一开篇就洋洋洒洒", "灵感落笔，长卷展开"]))
    }
    if case .external(let provider) = source, usage.turnCalls != nil {
      if ["Ollama", "LM Studio"].contains(provider) {
        choices.append((.local, ["专属工作台，灵感就位", "你的创意小天地", "小小工作台，大大想象"]))
      } else {
        choices.append((.custom, ["模型任选，你来掌舵", "专属搭档，默契开场", "创作搭档已就位！"]))
      }
    }
    if choices.isEmpty, let calls = usage.turnCalls, calls > 0 {
      if calls <= 3 {
        choices.append((.start, ["好戏开场！", "灵感上线，欢迎回来", "主角就位，故事开始"]))
      } else {
        choices.append((.flow, ["渐入佳境！", "\(calls) 次调用，节奏正好", "创作正当时"]))
      }
    }
    if let plan, let week = weekly(quota, at: now) {
      choices.insert((.weeklyQuota, weeklyLines(week, at: now)), at: min(1, choices.count))
      if let egg = special(plan, week: week, usage: usage) {
        choices.insert((.easterEgg, [egg]), at: min(2, choices.count))
      }
    }
    var personal = milestones?.messages(total: usage.total.sum) ?? []
    if let calls = usage.api?.sessionCalls, calls >= 100 {
      personal.append("本会话 \(calls) 次调用，点滴成篇")
    }
    if !personal.isEmpty {
      choices.insert((.milestone, personal), at: min(2, choices.count))
    }
    guard !choices.isEmpty else { return nil }
    let index = max(0, visit)
    let (kind, lines) = choices.first { $0.0 == previous } ?? choices[index % choices.count]
    return (kind, lines[(index / choices.count) % lines.count])
  }
}

extension Reaction {
  // Use the reported seven-day window, regardless of its primary/secondary slot.
  // A reset in the past is not evidence of a refill.
  static func weekly(_ quota: Quota?, at now: Date) -> Quota.Window? {
    guard let quota, !quota.isStale(at: now) else { return nil }
    return [quota.primary, quota.secondary].compactMap { $0 }.first {
      $0.minutes == 10080 && $0.reset > now && $0.reset.timeIntervalSince(now) <= 7 * 86400 + 60
    }
  }

  static func weeklyLines(_ window: Quota.Window, at now: Date) -> [String] {
    let percent = window.percent(at: now)
    let remaining = window.reset.timeIntervalSince(now)
    if remaining <= 3600 { return ["周额度即将刷新，灵感待续", "周额度一小时内刷新"] }
    if remaining <= 86400 {
      return ["周额度将在一天内刷新", "下一轮灵感，就在前方"]
    }
    switch window.left {
    case 100: return ["周额度满格，灵感启程！", "新一页，等你落笔"]
    case 90...: return ["周额度还剩 \(percent)，轻快出发", "灵感的画布还很宽"]
    case 70...: return ["周额度还剩 \(percent)，从容创作", "创意空间，依然宽广"]
    case 20...: return ["周额度还剩 \(percent)，精彩继续", "灵感有自己的节奏"]
    case 0: return ["好点子值得珍藏", "给今天的灵感留个书签"]
    default: return ["按自己的节奏，慢慢来", "小小灵感，也值得收藏"]
    }
  }

  static func special(_ plan: String, week: Quota.Window, usage: Usage) -> String? {
    guard week.left >= 20, let calls = usage.turnCalls, calls > 0 else { return nil }
    switch plan {
    case "Free": return "灵感无价，第 \(calls) 次接力"
    case "Go": return "轻快出发，\(calls) 次灵感接力"
    case "Plus": return "给这 \(calls) 次接力加颗星"
    case "Pro 100": return "灵感领航，\(calls) 次接力"
    case "Pro 200": return "星光相伴，\(calls) 次接力"
    case "Pro 500": return "星河闪耀，\(calls) 次接力"
    default: return nil
    }
  }
}
