import Foundation

// Lighthearted milestones for the current conversation, never a billing calculation.
package enum Reaction: CaseIterable {
  case subscription, cache, calls, volume, start

  var lines: [String] {
    switch self {
    case .subscription:
      return ["这波赚麻了！", "这订阅，真香！", "这波，会员上大分！", "开会员的我真有远见"]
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
    if let turn = usage.turn, turn.input >= 10_000, Double(turn.cache) / Double(turn.input) >= 0.95
    {
      choices.append(.cache)
    }
    if (usage.turnCalls ?? 0) >= 10 { choices.append(.calls) }
    if (usage.turn?.sum ?? 0) >= 1_000_000 { choices.append(.volume) }
    if choices.isEmpty {
      guard let calls = usage.turnCalls, (1...3).contains(calls) else { return nil }
      choices.append(.start)
    }
    // Alternate subscription quips with other milestones on repeat visits.
    let index = max(0, visit)
    let kind: Reaction
    let variant: Int
    if choices.first == .subscription && choices.count > 1 {
      let otherCount = choices.count - 1
      kind = index.isMultiple(of: 2) ? .subscription : choices[1 + (index / 2) % otherCount]
      variant = index.isMultiple(of: 2) ? index / 2 : index / 2 / otherCount
    } else {
      kind = choices[index % choices.count]
      variant = index / choices.count
    }
    let lines = kind.lines
    return (kind, lines[variant % lines.count])
  }
}
