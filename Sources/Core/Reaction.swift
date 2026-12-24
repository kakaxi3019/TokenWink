import Foundation

// Only fixed phrases and local counters reach the card. No prompt or account text.
package enum Reaction {
  case subscription, tier, free, local, custom, context, longReply, flow, cache, calls, volume,
    session, start

  private static let greetings = [
    "Go": ["灵感就位，轻快出发", "带上好奇心，出发！"],
    "Plus": ["创意加号，今天也闪亮", "好点子，再加一点光"],
    "Pro 100": ["灵感领航员，欢迎回来", "今天的主场，交给你", "为你的好点子加冕"],
    "Pro 200": ["星光领航员，欢迎回来", "灵感双翼，准备起飞", "愿每个构想都有回响"],
    "Pro 500": ["星河领航员，欢迎回来", "星辰就位，等你落笔", "为你的想象力铺开星河"],
  ]

  package static func pick(
    usage: Usage, source: Source, quota: Quota?, now: Date, visit: Int,
    keeping previous: Reaction? = nil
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
    if choices.isEmpty {
      guard let calls = usage.turnCalls, calls > 0 else { return nil }
      if calls <= 3 {
        choices.append((.start, ["好戏开场！", "灵感上线，欢迎回来", "主角就位，故事开始"]))
      } else {
        choices.append((.flow, ["渐入佳境！", "\(calls) 次调用，节奏正好", "创作正当时"]))
      }
    }
    let index = max(0, visit)
    let (kind, lines) = choices.first { $0.0 == previous } ?? choices[index % choices.count]
    return (kind, lines[(index / choices.count) % lines.count])
  }
}
