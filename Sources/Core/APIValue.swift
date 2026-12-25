import Foundation

package struct APIValue: Equatable {
  package var session, turn, last: Double?
  package var sessionCalls: Int?
  package init(session: Double? = nil, turn: Double? = nil, last: Double? = nil) {
    self.session = session
    sessionCalls = session == 0 ? 0 : nil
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

}

// Accessed only on the pricing queue. Keep six bounded cursors for tab switches.
package final class ValueReader {
  private final class Cursor {
    var inode: UInt64 = 0, offset: UInt64 = 0, size: UInt64 = 0
    var modified: Date?
    var pending = Data()
    var state = Ledger()
    var scope = History.Scope.session
    var retry: Date?
  }
  private var recent = [(URL, Cursor)]()
  private let root: URL?
  private(set) var bytesRead = 0
  package init(root: URL? = nil) { self.root = root }

  package func read(_ file: URL, usage: Usage, cancelled: () -> Bool = { false }) -> APIValue? {
    do {
      let attr = try FileManager.default.attributesOfItem(atPath: file.path)
      guard let n = attr[.size] as? UInt64, let id = attr[.systemFileNumber] as? UInt64,
        let date = attr[.modificationDate] as? Date
      else { return nil }
      let cached = recent.firstIndex { $0.0 == file }.map { recent.remove(at: $0).1 }
      let c: Cursor
      if let cached, cached.inode == id, cached.scope == usage.scope, n >= cached.size,
        n != cached.size || date == cached.modified,
        cached.retry.map({ $0 > Date() }) ?? true
      {
        c = cached
      } else {
        c = Cursor()
        c.scope = usage.scope
        c.state.previous = usage.scope.offset
        if usage.scope == .unresolved { c.state.value = APIValue() }
        if let root {
          do {
            try History.load(before: file, root: root) { line in
              if cancelled() { throw CancellationError() }
              c.state.consume(line)
            }
          } catch is CancellationError { return nil } catch {
            c.state = Ledger()
            c.state.value = APIValue()
            c.retry = Date().addingTimeInterval(60)
          }
        }
      }
      c.inode = id
      c.size = n
      c.modified = date
      if c.offset < n {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        try handle.seek(toOffset: c.offset)
        while c.offset < n {
          if cancelled() { return nil }
          try autoreleasepool {
            guard
              let block = try handle.read(upToCount: Int(min(262144, n - c.offset))),
              !block.isEmpty
            else { throw CancellationError() }
            c.offset += UInt64(block.count)
            bytesRead += block.count
            block.forEachRecord(fragment: &c.pending) { c.state.consume($0) }
          }
        }
      }
      recent.append((file, c))
      if recent.count > 6 { recent.removeFirst() }
      var snapshot = c.state
      if !c.pending.isEmpty { snapshot.consume(c.pending) }
      guard snapshot.previous == usage.total else { return nil }
      if usage.sessionTotal == nil {
        snapshot.value.session = nil
        snapshot.value.sessionCalls = nil
      }
      if usage.turn == nil || usage.turn != snapshot.turnCounts { snapshot.value.turn = nil }
      if usage.last == nil { snapshot.value.last = nil }
      return snapshot.value
    } catch { return nil }
  }
}

private struct Ledger {
  var previous: Counts?
  var baseline: Counts?
  var turnCounts: Counts? { baseline.flatMap { previous?.minus($0) } ?? previous }
  var provider: String?
  var model: String?
  var value = APIValue(session: 0)
  mutating func consume(_ line: Data) {
    guard line.count <= 262144, let event = LogEvent.read(line)
    else { return }
    let p = event.payload
    switch event.type {
    case "session_meta": provider = p.model_provider
    case "turn_context": model = p.model
    case "event_msg":
      switch p.type {
      case "task_started":
        baseline = previous
        value.turn = 0
        model = nil
      case "thread_settings_applied":
        guard let d = p.thread_settings else { return }
        provider = d.model_provider_id ?? provider
        model = d.model ?? model
      case "token_count":
        guard let info = p.info, let total = info.total_token_usage.counts,
          let last = info.last_token_usage.counts, total != previous
        else { return }
        let delta: Counts? = previous == nil ? total : previous.flatMap { total.minus($0) }
        previous = total
        guard last.sum > 0, delta == last, provider == "openai", let model,
          let cost = APIValue.price(last, model: model)
        else {
          value = APIValue()
          return
        }
        value.sessionCalls = value.sessionCalls.map { $0 + 1 }
        value.last = cost
        value.session = value.session.map { $0 + cost }
        value.turn = value.turn.map { $0 + cost }
      default: break
      }
    default: break
    }
  }
}
