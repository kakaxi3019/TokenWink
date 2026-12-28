import Foundation

// token_count drives the context gauge. A completed response carries a separate
// cumulative ledger which can include calls omitted from that gauge (compaction).
struct ResponseUsage: Equatable {
  let session, turnID, response: String
  let call, turn, total: Counts
  let model: String?
  private static let marker = Data(#""token_usage_record""#.utf8)

  static func read(_ line: Data) -> Self? {
    guard line.count <= 16384, line.prefix(160).range(of: marker) != nil,
      let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      row["type"] as? String == "token_usage_record", let p = row["payload"] as? [String: Any],
      let session = p["session_id"] as? String, session == p["thread_id"] as? String,
      let id = p["turn_id"] as? String, !id.isEmpty,
      let response = p["response_id"] as? String, !response.isEmpty,
      let call = Counts(p["usage"]), call.sum > 0,
      let turn = Counts(p["turn_token_usage"]), turn.minus(call) != nil,
      let total = Counts(p["thread_token_usage"]), total.minus(turn) != nil
    else { return nil }
    return Self(session: session, turnID: id, response: response, call: call, turn: turn,
      total: total, model: p["model"] as? String)
  }

  func follows(_ earlier: Self) -> Bool {
    session == earlier.session && response != earlier.response && total.minus(earlier.total) == call
      && (turnID == earlier.turnID ? turn.minus(earlier.turn) == call : turn == call)
  }
}

// Reverse scan of the current turn. Keep the two endpoints, not all responses.
struct ResponseRun {
  var latest: ResponseUsage?
  private var oldest: ResponseUsage?
  private var valid = true
  private var calls = 0
  mutating func prepend(_ sample: ResponseUsage) {
    if let oldest {
      if oldest == sample { return }
      if !oldest.follows(sample) || sample.turnID != oldest.turnID { valid = false }
    } else { latest = sample }
    oldest = sample
    calls += 1
  }

  mutating func join(_ earlier: Self) {
    guard let prior = earlier.latest else { return }
    guard let oldest else { self = earlier; return }
    guard oldest.turnID == prior.turnID else { return }
    valid = valid && earlier.valid && (oldest == prior || oldest.follows(prior))
    calls += earlier.calls - (oldest == prior ? 1 : 0)
    self.oldest = earlier.oldest
  }

  func count(after previous: ResponseUsage?, priorCalls: Int?) -> Int? {
    guard valid, let oldest else { return nil }
    if let previous, previous.turnID == oldest.turnID {
      guard let priorCalls else { return nil }
      if oldest == previous { return priorCalls + calls - 1 }
      return oldest.follows(previous) ? priorCalls + calls : nil
    }
    return oldest.turn == oldest.call ? calls : nil
  }
}

// Pricing is lazy. Only publish a price if the response sequence reconciles
// with the same scoped totals used by the strip.
struct ResponsePrices {
  private var last: ResponseUsage?
  private var base: Counts?
  private var value = APIValue(session: 0)
  private var valid = true

  mutating func consume(_ sample: ResponseUsage, provider: String?, fallbackModel: String? = nil) {
    guard valid, sample != last else { return }
    if let last {
      guard sample.follows(last) else { valid = false; return }
    } else { base = sample.total.minus(sample.call) }
    if last?.turnID != sample.turnID {
      // The first retained response can be partway through a turn.
      value.turn = sample.turn == sample.call ? 0 : nil
    }
    let cost = provider == "openai" ? (sample.model ?? fallbackModel).flatMap { APIValue.price(sample.call, model: $0) } : nil
    value.sessionCalls = value.sessionCalls.map { $0 + 1 }
    value.addCost(cost)
    last = sample
  }

  func result(_ usage: Usage) -> APIValue? {
    guard valid, let last, last == usage.response else { return nil }
    var result = value
    if let scope = usage.sessionTotal, let base, let covered = last.total.minus(base),
      covered == scope || (usage.scope == .session && last.total == scope && scope.minus(covered) != nil)
    {
      // Early log formats may predate the response ledger. Only a known
      // suffix of this session qualifies, never an inherited fork prefix.
      if covered != scope {
        result.markPartial()
        result.sessionCalls = nil
      }
    } else {
      result.session = nil
      result.partialSession = nil
      result.sessionCalls = nil
    }
    if usage.turnID != last.turnID || usage.turn != last.turn { result.turn = nil }
    if usage.last != last.call { result.last = nil }
    return result
  }
}
