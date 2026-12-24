import Foundation

// Lighthearted milestones for the current conversation, never a billing calculation.
package enum Reaction: CaseIterable {
  case subscription, free, local, custom, context, longReply, flow, cache, calls, volume, start

  var lines: [String] {
    switch self {
    case .subscription:
      return ["这波赚麻了！", "这订阅，真香！", "这波，会员上大分！", "开会员的我真有远见"]
    case .free:
      return ["免费档，高手局！", "月费为零，脑洞无价", "这波，钱包也点赞！", "省钱这块，你是专业的", "免费版也能玩出花"]
    case .local:
      return ["显卡，轮到你上场了！", "今天的主角是这台电脑", "算力小灶，开张！"]
    case .custom:
      return ["模型任选，你来掌舵", "这套装备，有点东西", "自选外援已就位！"]
    case .context:
      return ["这聊天框快装不下了", "上下文快满啦，记得收尾", "脑洞太大，窗口太小"]
    case .longReply:
      return ["一开口就是长篇！", "这笔一落，洋洋洒洒", "这一轮，键盘放假"]
    case .flow:
      return ["渐入佳境！", "搭档上线，配合默契", "这节奏，稳了！"]
    case .cache:
      return ["缓存 MVP，实至名归", "这把缓存带飞了！", "缓存：这题我会！"]
    case .calls:
      return ["你一句话，模型跑断腿", "这套连招，漂亮！", "一个提问，一支施工队"]
    case .volume:
      return ["百万 Token，大场面！", "这一轮，信息量爆表！", "这段对话能出书了"]
    case .start:
      return ["好戏开场！", "开工，灵感上线！", "主角就位，开干！"]
    }
  }

  package static func pick(usage: Usage, source: Source, quota: Quota?, now: Date, visit: Int)
    -> (kind: Reaction, text: String)?
  {
    var choices = [Reaction]()
    if source == .openAI, let quota, !quota.isStale(at: now),
      let plan = quota.plan, ["Go", "Plus", "Pro 100", "Pro 200", "Pro 500"].contains(plan),
      let api = usage.api, (api.session ?? 0) >= 100 || (api.turn ?? 0) >= 10
    {
      choices.append(.subscription)
    }
    if source == .openAI, let quota, !quota.isStale(at: now), quota.plan == "Free" {
      choices.append(.free)
    }
    if let context = usage.context, context.percent <= 10 { choices.append(.context) }
    if usage.turnCalls == 1, (usage.turn?.output ?? 0) >= 2_000 { choices.append(.longReply) }
    if let turn = usage.turn, turn.input >= 10_000, Double(turn.cache) / Double(turn.input) >= 0.95
    {
      choices.append(.cache)
    }
    if (usage.turnCalls ?? 0) >= 10 { choices.append(.calls) }
    if (usage.turn?.sum ?? 0) >= 1_000_000 { choices.append(.volume) }
    if case .external(let provider) = source, usage.turnCalls != nil {
      choices.append(["Ollama", "LM Studio"].contains(provider) ? .local : .custom)
    }
    if choices.isEmpty {
      guard let calls = usage.turnCalls, calls > 0 else { return nil }
      choices.append(calls <= 3 ? .start : .flow)
    }
    // Alternate plan-specific quips with other milestones on repeat visits.
    let index = max(0, visit)
    let kind: Reaction
    let variant: Int
    if (choices.first == .subscription || choices.first == .free) && choices.count > 1 {
      let otherCount = choices.count - 1
      kind = index.isMultiple(of: 2) ? choices[0] : choices[1 + (index / 2) % otherCount]
      variant = index.isMultiple(of: 2) ? index / 2 : index / 2 / otherCount
    } else {
      kind = choices[index % choices.count]
      variant = index / choices.count
    }
    let lines = kind.lines
    return (kind, lines[variant % lines.count])
  }
}
