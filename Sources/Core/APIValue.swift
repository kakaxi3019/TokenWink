import Foundation

package struct APIValue: Equatable {
  package var session, turn, last: Double?
  package init(session: Double? = nil, turn: Double? = nil, last: Double? = nil) {
    self.session = session
    self.turn = turn
    self.last = last
  }

  // USD per million tokens, Standard text, 2026-12-24.
  // https://developers.openai.com/api/docs/pricing
  static func price(_ c: Counts, model: String) -> Double? {
    let rates: (input: Double, cached: Double, output: Double)
    switch model {
    case "gpt-6.3-astra", "gpt-6.2-astra": rates = (8, 0.4, 40)
    case "gpt-6.2-sol", "gpt-6.1-sol": rates = (2, 0.1, 10)
    case "gpt-6.1-terra": rates = (1, 0.05, 5)
    case "gpt-6-luna": rates = (0.1, 0.01, 0.5)
    case "gpt-6-astra": rates = (10, 1, 50)
    case "gpt-5.5": rates = (5, 0.5, 30)
    case "gpt-5.4": rates = (2.5, 0.25, 15)
    case "gpt-5.3-codex": rates = (1.75, 0.175, 14)
    default: return nil
    }
    let long = c.input > 272_000 && model != "gpt-5.3-codex"
    let input = Double(c.missed) * rates.input + Double(c.cache) * rates.cached
    return (input * (long ? 2 : 1) + Double(c.output) * rates.output * (long ? 1.5 : 1)) / 1e6
  }

  package static func dollars(_ amount: Double) -> String {
    if amount > 0 && amount < 0.01 { return "<$0.01" }
    return String(format: "$%.2f", amount)
  }

  package static func fee(_ plan: String) -> Double? {
    ["Go": 8.0, "Plus": 20, "Pro 100": 100, "Pro 200": 200, "Pro 500": 500][plan]
  }

  package func comparison(plan: String?) -> String? {
    guard let session, session > 0, let plan, let fee = Self.fee(plan) else { return nil }
    let ratio = session / fee
    if ratio >= 1 { return String(format: "本会话 ≈ %.2f 倍美区月费", ratio) }
    let percent = ratio < 0.001 ? "<0.1%" : String(format: "%.1f%%", ratio * 100)
    return "本会话折合美区月费 " + percent
  }
}

// A forward-only cursor for the selected session. Never price historical calls
// using today's selected model. Commit only whole lines, even during appends.
package final class ValueReader {
  private var url: URL?
  private var inode: UInt64 = 0, offset: UInt64 = 0, size: UInt64 = 0
  private var modified: Date?
  private var pending = Data()
  private var state = Ledger()
  package init() {}

  package func read(_ file: URL, usage: Usage) -> APIValue? {
    do {
      let attr = try FileManager.default.attributesOfItem(atPath: file.path)
      guard let n = attr[.size] as? UInt64, let id = attr[.systemFileNumber] as? UInt64,
        let date = attr[.modificationDate] as? Date
      else { return nil }
      if url != file || inode != id || n < size || (n == size && date != modified) {
        state = Ledger()
        offset = 0
        pending = Data()
      }
      url = file
      inode = id
      size = n
      modified = date
      if offset < n {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: offset)
        let stop = min(n, offset + 8 * 1024 * 1024)
        while offset < stop {
          guard let block = try handle.read(upToCount: Int(min(262144, stop - offset))),
            !block.isEmpty
          else { return nil }
          offset += UInt64(block.count)
          let lines = block.logLines()
          for (index, line) in lines.enumerated() {
            pending.append(line.prefix(262144 - pending.count))
            if index < lines.count - 1 {
              state.consume(pending)
              pending.removeAll(keepingCapacity: true)
            }
          }
        }
      }
      guard offset == n else { return nil }
      var snapshot = state
      if !pending.isEmpty { snapshot.consume(pending) }
      guard snapshot.previous == usage.total else { return nil }
      if usage.turn == nil || usage.turn != snapshot.turnCounts { snapshot.value.turn = nil }
      return snapshot.value
    } catch { return nil }
  }
}

struct Ledger {
  var previous: Counts?
  var baseline: Counts?
  var turnCounts: Counts? { baseline.flatMap { previous?.minus($0) } ?? previous }
  var provider: String?
  var model: String?
  var value = APIValue(session: 0)
  static let keys = [
    "token_count", "turn_context", "session_meta", "thread_settings_applied", "task_started",
  ]
  .map { Data("\"\($0)\"".utf8) }

  mutating func consume(
    _ line: Data, onCall: ([String: Any], Counts, Double?) -> Void = { _, _, _ in }
  ) {
    guard Self.keys.contains(where: { line.range(of: $0) != nil }),
      let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      let p = row["payload"] as? [String: Any]
    else { return }
    switch row["type"] as? String {
    case "session_meta": provider = p["model_provider"] as? String
    case "turn_context": model = p["model"] as? String
    case "event_msg":
      switch p["type"] as? String {
      case "task_started":
        baseline = previous
        value.turn = 0
        model = nil
      case "thread_settings_applied":
        guard let d = p["thread_settings"] as? [String: Any] else { return }
        provider = d["model_provider_id"] as? String ?? provider
        model = d["model"] as? String ?? model
      case "token_count":
        guard let u = Usage(row: row, includeQuota: false), u.total != previous else { return }
        let delta: Counts? = previous == nil ? u.total : previous.flatMap { u.total.minus($0) }
        previous = u.total
        let cost =
          delta == u.last && provider == "openai"
          ? model.flatMap { APIValue.price(u.last, model: $0) } : nil
        if provider == "openai" { onCall(row, u.total, cost) }
        guard let cost else {
          value = APIValue()
          return
        }
        value.last = cost
        value.session = value.session.map { $0 + cost }
        value.turn = value.turn.map { $0 + cost }
      default: break
      }
    default: break
    }
  }
}
