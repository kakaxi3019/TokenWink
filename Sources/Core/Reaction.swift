import Foundation

// Only fixed phrases and local counters reach the card. No prompt or account text.
package enum Reaction {
  case subscription, tier, free, local, custom, context, longReply, flow, cache, calls, volume,
    session, start, weeklyQuota, milestone, easterEgg

  private static let greetings = [
    "Go": ["准备好了，开始吧！", "带上好奇心，出发！"],
    "Plus": ["欢迎回来，给创意加分！", "好点子，值得试一试"],
    "Pro 100": ["欢迎回来，今天你来主创！", "今天也为你的创意喝彩", "好点子，咱们一起实现"],
    "Pro 200": ["欢迎回来，期待你的新作！", "放手去试，我来帮忙", "愿你的想法都能实现"],
    "Pro 500": ["欢迎回来，今天的主角是你！", "你来想象，我们一起创造", "再大的想法，也能从这里开始"],
  ]

  private static func tokenAmount(_ count: Int) -> String {
    if count >= 100_000_000 {
      return String(format: "%.2f 亿", Double(count / 1_000_000) / 100)
    }
    return "\(count / 10_000) 万"
  }

  package static func pick(
    usage: Usage, source: Source, quota: Quota?, now: Date, visit: Int,
    keeping previous: Reaction? = nil, milestones: Milestones? = nil
  ) -> (kind: Reaction, text: String)? {
    var choices = [(Reaction, [String])]()
    let plan = source == .openAI && quota?.isStale(at: now) == false ? quota?.plan : nil
    let welcome = plan.flatMap { greetings[$0] }
    if welcome != nil, let api = usage.api, (api.session ?? 0) >= 100 || (api.turn ?? 0) >= 10 {
      choices.append((.subscription, ["这波灵感，赚麻了！", "这订阅，用得真尽兴！", "这一轮，灵感真多！"]))
    }
    if plan == "Free" {
      choices.append((.free, ["灵感无价，尽情发挥！", "好奇就问，随时欢迎！", "一个点子，万种可能", "今天也有灵感相伴", "好故事，从一个问题开始"]))
    }
    if let turn = usage.turn, turn.input >= 10_000, Double(turn.cache) / Double(turn.input) >= 0.95
    {
      choices.append(
        (.cache, ["缓存命中 \(turn.rate)，真给力！", "大部分输入都命中缓存啦！", "缓存命中率 \(turn.rate)，漂亮！"]))
    }
    if let welcome { choices.append((.tier, welcome)) }
    if let calls = usage.turnCalls, calls >= 10 {
      choices.append(
        (.calls, ["本轮 \(calls) 次调用，一气呵成！", "本轮 \(calls) 次调用，灵感不停！", "本轮 \(calls) 次调用，真给力！"]))
    }
    if let turn = usage.turn, turn.sum >= 1_000_000 {
      choices.append(
        (.volume, ["本轮已达 \(tokenAmount(turn.sum)) Token！", "本轮用量已达百万 Token！", "这一轮，灵感真丰富！"]))
    }
    if usage.total.sum >= 10_000_000 {
      choices.append((.session, ["本会话已达 \(tokenAmount(usage.total.sum)) Token！", "这段对话，越聊越精彩！"]))
    }
    if let context = usage.context, context.percent <= 10 {
      choices.append((.context, ["上下文剩 \(context.display)，做个小结吧", "上下文快满了，记下亮点吧", "上下文快满了，可以先总结"]))
    }
    if usage.turnCalls == 1, let output = usage.turn?.output, output >= 2_000 {
      choices.append((.longReply, ["一次调用，输出 \(output) Token！", "一次调用，写了这么多！", "这次输出，内容真丰富！"]))
    }
    if case .external(let provider) = source, usage.turnCalls != nil {
      if ["Ollama", "LM Studio"].contains(provider) {
        choices.append((.local, ["你的模型已就位！", "你的创作搭档上线啦！", "准备好了，尽情创作吧！"]))
      } else {
        choices.append((.custom, ["选好模型，开工啦！", "搭档已就位，你来出主意", "一起把想法变成作品！"]))
      }
    }
    if choices.isEmpty, let calls = usage.turnCalls, calls > 0 {
      if calls <= 3 {
        choices.append((.start, ["好戏开场！", "灵感上线，欢迎回来", "有了开头，就有了可能！"]))
      } else {
        choices.append((.flow, ["渐入佳境！", "本轮 \(calls) 次调用，节奏正好！", "创作正当时"]))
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
      personal.append("会话累计 \(calls) 次调用，精彩！")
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
    if remaining <= 3600 { return ["周额度快刷新啦！", "周额度一小时内刷新"] }
    if remaining <= 86400 {
      return ["周额度将在一天内刷新", "周额度会在 24 小时内刷新"]
    }
    switch window.left {
    case 100: return ["周额度满格，尽情创作！", "本周额度满满，开个好头！"]
    case 90...: return ["周额度还剩 \(percent)，尽情发挥！", "周额度很充足，尽情发挥！"]
    case 70...: return ["周额度还剩 \(percent)，从容创作", "周额度还很充足，慢慢来"]
    case 20...: return ["周额度还剩 \(percent)，精彩继续", "按你的节奏，继续创作吧"]
    case 0: return ["周额度已用完，灵感先珍藏", "周额度已用完，先记下想法吧"]
    default: return ["周额度剩 \(percent)，按自己的节奏来", "周额度剩 \(percent)，慢慢来"]
    }
  }

  static func special(_ plan: String, week: Quota.Window, usage: Usage) -> String? {
    guard week.left >= 20, let calls = usage.turnCalls, calls > 0 else { return nil }
    switch plan {
    case "Free": return "本轮 \(calls) 次调用，好点子！"
    case "Go": return "本轮 \(calls) 次调用，节奏真好！"
    case "Plus": return "本轮 \(calls) 次调用，给你加颗星！"
    case "Pro 100": return "本轮 \(calls) 次调用，默契十足！"
    case "Pro 200": return "本轮 \(calls) 次调用，精彩不断！"
    case "Pro 500": return "本轮 \(calls) 次调用，为你喝彩！"
    default: return nil
    }
  }
}
