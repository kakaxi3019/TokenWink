import Foundation

// Only fixed phrases and local counters reach the card. No prompt or account text.
package enum Reaction {
  case guidance, subscription, tier, free, local, custom, longReply, flow, cache, calls, volume,
    session, start, weeklyQuota, milestone, easterEgg

  private static let greetings = [
    "Go": [tr("准备好了，开始吧！", "Ready when you are!"), tr("带上好奇心，出发！", "Stay curious!")],
    "Plus": [
      tr("欢迎回来，给创意加分！", "Welcome back, creator!"), tr("好点子，值得试一试", "An idea worth exploring"),
    ],
    "Pro 100": [
      tr("欢迎回来，今天你来主创！", "Welcome back! Take the lead."),
      tr("今天也为你的创意喝彩", "Your ideas shine today"), tr("好点子，咱们一起实现", "Let's bring it to life"),
    ],
    "Pro 200": [
      tr("欢迎回来，期待你的新作！", "What will you make today?"), tr("放手去试，我来帮忙", "Room to experiment"),
      tr("愿你的想法都能实现", "Here's to your next idea"),
    ],
    "Pro 500": [
      tr("欢迎回来，今天的主角是你！", "Your moment to shine"), tr("你来想象，我们一起创造", "Let's build it together"),
      tr("再大的想法，也能从这里开始", "Big ideas start here"),
    ],
  ]

  private static func tokenAmount(_ count: Int) -> String {
    if useEnglish { return String(format: "%.2fM", Double(count / 10_000) / 100) }
    if count >= 100_000_000 {
      return String(format: "%.2f 亿", Double(count / 1_000_000) / 100)
    }
    return "\(count / 10_000) 万"
  }

  // The initial choice stays stable across repeated hovers.
  package static func seed(session: String?, turn: String?) -> Int {
    (turn ?? session ?? "").hashValue & Int.max
  }

  package static func pick(
    usage: Usage, source: Source, quota: Quota?, now: Date, visit: Int,
    keeping previous: Reaction? = nil, milestones: Milestones? = nil, rotation: Int = 0,
    advance: Bool = false
  ) -> (kind: Reaction, text: String)? {
    let advice = Guidance(context: usage.context, quota: quota, source: source, now: now)
    if let message = advice.message { return (.guidance, message) }
    var choices = [(Reaction, [String])]()
    let plan = source == .openAI && quota?.isStale(at: now) == false ? quota?.plan : nil
    let welcome = plan.flatMap { greetings[$0] }
    if welcome != nil, let api = usage.api, (api.session ?? 0) >= 100 || (api.turn ?? 0) >= 10 {
      choices.append(
        (
          .subscription,
          [
            tr("这波灵感，赚麻了！", "Putting your plan to work!"),
            tr("这订阅，用得真尽兴！", "Making the most of your plan"), tr("这一轮，灵感真多！", "Ideas are flowing!"),
          ]
        ))
    }
    if plan == "Free" {
      choices.append(
        (
          .free,
          [
            tr("灵感无价，尽情发挥！", "Creativity is priceless"), tr("好奇就问，随时欢迎！", "Stay curious!"),
            tr("一个点子，万种可能", "One idea, endless possibilities"),
            tr("今天也有灵感相伴", "Here's to fresh ideas"), tr("好故事，从一个问题开始", "It starts with a question"),
          ]
        ))
    }
    if let turn = usage.turn, turn.input >= 10_000, Double(turn.cache) / Double(turn.input) >= 0.95
    {
      choices.append(
        (
          .cache,
          [
            tr("缓存命中 \(turn.rate)，真给力！", "\(turn.rate) cached. Nice!"),
            tr("大部分输入都命中缓存啦！", "Most input was reused!"),
            tr("缓存命中率 \(turn.rate)，漂亮！", "\(turn.rate) hit rate. Great!"),
          ]
        ))
    }
    if let welcome { choices.append((.tier, welcome)) }
    if let calls = usage.turnCalls, calls >= 10 {
      choices.append(
        (
          .calls,
          [
            tr("本轮 \(calls) 次调用，一气呵成！", "\(calls) calls this turn. Nice!"),
            tr("本轮 \(calls) 次调用，灵感不停！", "\(calls) calls this turn. In flow!"),
            tr("本轮 \(calls) 次调用，真给力！", "\(calls) calls this turn. Bravo!"),
          ]
        ))
    }
    if let turn = usage.turn, turn.sum >= 1_000_000 {
      choices.append(
        (
          .volume,
          [
            tr(
              "本轮已达 \(tokenAmount(turn.sum)) Token！", "\(tokenAmount(turn.sum)) tokens this turn!"),
            tr("本轮用量已达百万 Token！", "A million tokens this turn!"),
            tr("这一轮，灵感真丰富！", "Ideas in motion"),
          ]
        ))
    }
    if let total = usage.sessionTotal, total.sum >= 10_000_000 {
      choices.append(
        (
          .session,
          [
            tr(
              "本会话已达 \(tokenAmount(total.sum)) Token！",
              "\(tokenAmount(total.sum)) tokens this session!"),
            tr("这段对话，越聊越精彩！", "What a conversation!"),
          ]
        ))
    }
    if usage.turnCalls == 1, let output = usage.turn?.output, output >= 2_000 {
      choices.append(
        (
          .longReply,
          [
            tr("一次调用，输出 \(output) Token！", "\(output) tokens in one reply!"),
            tr("一次调用，写了这么多！", "One call, plenty to explore"),
            tr("这次输出，内容真丰富！", "Lots to work with here"),
          ]
        ))
    }
    if case .external(let provider) = source, usage.turnCalls != nil {
      if ["Ollama", "LM Studio"].contains(provider) {
        choices.append(
          (
            .local,
            [
              tr("你的模型已就位！", "Your local model is ready"),
              tr("你的创作搭档上线啦！", "Your creative partner is here"),
              tr("准备好了，尽情创作吧！", "Ready to create!"),
            ]
          ))
      } else {
        choices.append(
          (
            .custom,
            [
              tr("选好模型，开工啦！", "Your model, your way"), tr("搭档已就位，你来出主意", "You bring the ideas"),
              tr("一起把想法变成作品！", "Let's build something"),
            ]
          ))
      }
    }
    if choices.isEmpty, let calls = usage.turnCalls, calls > 0 {
      if calls <= 3 {
        choices.append(
          (
            .start,
            [
              tr("好戏开场！", "Off to a great start!"), tr("灵感上线，欢迎回来", "Welcome back!"),
              tr("有了开头，就有了可能！", "Every idea starts somewhere"),
            ]
          ))
      } else {
        choices.append(
          (
            .flow,
            [
              tr("渐入佳境！", "Finding your rhythm!"),
              tr("本轮 \(calls) 次调用，节奏正好！", "\(calls) calls this turn. Nice pace!"),
              tr("创作正当时", "A good time to create"),
            ]
          ))
      }
    }
    if let plan, let week = weekly(quota, at: now) {
      choices.insert((.weeklyQuota, weeklyLines(week, at: now)), at: min(1, choices.count))
      if let egg = special(plan, week: week, usage: usage) {
        choices.insert((.easterEgg, [egg]), at: min(2, choices.count))
      }
    }
    var personal = usage.sessionTotal.flatMap { milestones?.messages(total: $0.sum) } ?? []
    if let calls = usage.api?.sessionCalls, calls >= 100 {
      personal.append(tr("会话累计 \(calls) 次调用，精彩！", "\(calls) calls this session. Bravo!"))
    }
    if !personal.isEmpty {
      choices.insert((.milestone, personal), at: min(2, choices.count))
    }
    guard !choices.isEmpty else { return nil }
    let index = max(0, visit)
    let selected: Int
    if let current = choices.firstIndex(where: { $0.0 == previous }) {
      selected = (current + (advance ? 1 : 0)) % choices.count
    } else {
      selected = (index % choices.count + rotation % choices.count) % choices.count
    }
    let (kind, lines) = choices[selected]
    let variant = usage.turnID == nil ? index / choices.count : index / 16
    return (kind, lines[(variant % lines.count + rotation % lines.count) % lines.count])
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
    if remaining <= 3600 {
      return [
        tr("周额度快刷新啦！", "Weekly reset coming up!"), tr("周额度一小时内刷新", "Weekly reset within an hour"),
      ]
    }
    if remaining <= 86400 {
      return [
        tr("周额度将在一天内刷新", "Weekly reset within a day"),
        tr("周额度会在 24 小时内刷新", "Weekly reset within 24 hours"),
      ]
    }
    switch window.left {
    case 100:
      return [
        tr("周额度满格，尽情创作！", "Full weekly quota. Enjoy!"),
        tr("本周额度满满，开个好头！", "A fresh week of possibilities"),
      ]
    case 90...:
      return [
        tr("周额度还剩 \(percent)，尽情发挥！", "\(percent) left this week. Enjoy!"),
        tr("周额度很充足，尽情发挥！", "Plenty of weekly quota left"),
      ]
    case 70...:
      return [
        tr("周额度还剩 \(percent)，从容创作", "\(percent) left this week. Looking good!"),
        tr("周额度还很充足，慢慢来", "Room to explore this week"),
      ]
    case 20...:
      return [
        tr("周额度还剩 \(percent)，精彩继续", "\(percent) left this week. Onward!"),
        tr("按你的节奏，继续创作吧", "At your own pace"),
      ]
    case 0:
      return [
        tr("周额度已用完，灵感先珍藏", "Weekly quota used. Save your ideas"),
        tr("周额度已用完，先记下想法吧", "Weekly quota used. Keep notes"),
      ]
    default:
      return [
        tr("周额度剩 \(percent)，按自己的节奏来", "\(percent) left. At your own pace"),
        tr("周额度剩 \(percent)，慢慢来", "\(percent) left. Take your time"),
      ]
    }
  }

  static func special(_ plan: String, week: Quota.Window, usage: Usage) -> String? {
    guard week.left >= 20, let calls = usage.turnCalls, calls > 0 else { return nil }
    let prefix = calls == 1 ? "1 call this turn." : "\(calls) calls this turn."
    switch plan {
    case "Free": return tr("本轮 \(calls) 次调用，好点子！", "\(prefix) Great idea!")
    case "Go": return tr("本轮 \(calls) 次调用，节奏真好！", "\(prefix) Nice pace!")
    case "Plus": return tr("本轮 \(calls) 次调用，给你加颗星！", "\(prefix) Nicely done!")
    case "Pro 100": return tr("本轮 \(calls) 次调用，默契十足！", "\(prefix) Great teamwork!")
    case "Pro 200": return tr("本轮 \(calls) 次调用，精彩不断！", "\(prefix) On a roll!")
    case "Pro 500": return tr("本轮 \(calls) 次调用，为你喝彩！", "\(prefix) Bravo!")
    default: return nil
    }
  }
}

// Measured from the last change, not the last hover. No background timer.
package struct ReactionCadence {
  private var since: Date?
  private var baseline = 0
  package private(set) var rotation = 0
  package init() {}
  package mutating func update(now: Date, total: Int, entering: Bool) -> Bool {
    if let since, now >= since {
      let delay: TimeInterval = total > baseline ? 120 : 300
      guard entering, now.timeIntervalSince(since) >= delay else { return false }
      rotation += 1
    }
    since = now
    baseline = total
    return rotation > 0
  }
}
