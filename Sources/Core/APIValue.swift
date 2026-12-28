import Foundation

package struct APIValue: Equatable {
  package var session, turn, last: Double?
  package var sessionCalls: Int?
  // Keep incomplete amounts out of full-session consumers such as milestones.
  package var partialSession: Double?
  package var sessionEstimate: Double? { session ?? partialSession }

  mutating func addCost(_ cost: Double?) {
    if let cost {
      if let sum = session { session = sum + cost }
      else { partialSession = (partialSession ?? 0) + cost }
    } else { markPartial() }
    turn = turn.flatMap { sum in cost.map { sum + $0 } }
    last = cost
  }

  mutating func markPartial() {
    if let sum = session, sum > 0 { partialSession = sum }
    session = nil
  }

  package init(session: Double? = nil, turn: Double? = nil, last: Double? = nil) {
    self.session = session
    sessionCalls = session == 0 ? 0 : nil
    self.turn = turn
    self.last = last
  }

  // USD per million tokens, Standard text, 2026-12-24.
  // https://developers.openai.com/api/docs/pricing
  static func price(_ c: Counts, model: String) -> Double? {
    let rates: (input: Double, cached: Double, output: Double, longContext: Bool)
    switch model {
    case "gpt-6.3-astra", "gpt-6.2-astra": rates = (8, 0.4, 40, true)
    case "gpt-6.2-sol", "gpt-6.1-sol": rates = (2, 0.1, 10, true)
    case "gpt-6.1-terra": rates = (1, 0.05, 5, true)
    case "gpt-6-luna": rates = (0.1, 0.01, 0.5, true)
    case "gpt-6-astra": rates = (10, 1, 50, true)
    case "gpt-5.5", "gpt-5.5-2026-04-23": rates = (5, 0.5, 30, true)
    case "gpt-5.4", "gpt-5.4-2026-03-05": rates = (2.5, 0.25, 15, true)
    case "gpt-5.4-mini", "gpt-5.4-mini-2026-03-17": rates = (0.75, 0.075, 4.5, false)
    case "gpt-5.1-codex": rates = (1.25, 0.125, 10, false)
    case "o3", "o3-2025-04-16": rates = (2, 0.5, 8, false)
    case "o4-mini", "o4-mini-2025-04-16": rates = (1.1, 0.275, 4.4, false)
    case "gpt-5.2-codex", "gpt-5.3-codex": rates = (1.75, 0.175, 14, false)
    default: return nil
    }
    let long = rates.longContext && c.input > 272_000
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
  // A rollout may only be the final page. Require the sessions root even for replay tools.
  private let root: URL
  private(set) var bytesRead = 0
  package init(root: URL) { self.root = root }

  // Called on the same serial queue as read(). Other tabs can be rebuilt
  // from the local ledger without dropping the selected tab's progress.
  package func trimCache(keeping file: URL?) {
    recent.removeAll { $0.0 != file }
  }

  package func read(_ record: Record, usage: Usage, at now: Date = Date(),
    cancelled: () -> Bool = { false }) -> APIValue?
  {
    guard record.canEstimate(usage, at: now), let owner = record.owner else { return nil }
    return read(record.url, usage: usage, identity: PricingIdentity(id: record.id, owner: owner),
      cancelled: cancelled)
  }

  // Internal ledger replay for arithmetic tests. The app must supply a Record.
  func read(_ file: URL, usage: Usage, identity: PricingIdentity? = nil,
    cancelled: () -> Bool = { false }) -> APIValue?
  {
    do {
      let attr = try FileManager.default.attributesOfItem(atPath: file.path)
      guard let n = attr[.size] as? UInt64, let id = attr[.systemFileNumber] as? UInt64,
        let date = attr[.modificationDate] as? Date
      else { return nil }
      let cached = recent.firstIndex { $0.0 == file }.map { recent.remove(at: $0).1 }
      let c: Cursor
      if let cached, cached.state.identity == identity, cached.inode == id, cached.scope == usage.scope, n >= cached.size,
        n != cached.size || date == cached.modified,
        cached.retry.map({ $0 > Date() }) ?? true
      {
        c = cached
      } else {
        c = Cursor()
        c.state.identity = identity
        c.scope = usage.scope
        c.state.previous = usage.scope.offset
        if usage.scope == .unresolved { c.state.value = APIValue() }
        do {
          try History.load(before: file, root: root, onContinuation: {
            c.state.continuation = true
          }) { line in
            if cancelled() { throw CancellationError() }
            c.state.consume(line)
          }
        } catch is CancellationError { return nil } catch {
          c.state = Ledger(identity: identity)
          c.state.value = APIValue()
          c.retry = Date().addingTimeInterval(60)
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
            let first = c.offset == UInt64(c.pending.count + block.count)
            block.forEachRecord(fragment: &c.pending, limit: first ? History.headerLimit : 262144) {
              c.state.consume($0)
            }
          }
        }
      }
      recent.append((file, c))
      if recent.count > 6 { recent.removeFirst() }
      var snapshot = c.state
      if !c.pending.isEmpty { snapshot.consume(c.pending) }
      if identity != nil && !snapshot.verified { return nil }
      if usage.response != nil {
        // A read may end between compaction and its confirmation. Only
        // finalize the snapshot, leaving the cursor available for an append.
        snapshot.flushCompaction()
        return snapshot.responses.result(usage)
      }
      guard snapshot.previous == usage.total else { return nil }
      if usage.sessionTotal == nil {
        snapshot.value.session = nil
        snapshot.value.partialSession = nil
        snapshot.value.sessionCalls = nil
      }
      if usage.turn == nil || usage.turn != snapshot.turnCounts || (identity != nil && usage.turn?.sum == 0) {
        snapshot.value.turn = nil
      }
      if usage.last == nil { snapshot.value.last = nil }
      return snapshot.value
    } catch { return nil }
  }
}

struct PricingIdentity: Equatable {
  let id: String
  let owner: Owner

  func matches(_ line: Data) -> Bool {
    guard let p = History.metadata(line), (p["session_id"] as? String ?? p["id"] as? String) == id,
      p["account_scoped"] as? Bool != false else { return false }
    return Owner(p["creator_account_id"] as? String, p["creator_user_id"] as? String) == owner
  }
}

private struct Ledger {
  var identity: PricingIdentity?
  var verified = false
  // In paginated logs the response precedes its token_count. Keep at most one
  // pending call and never use a subsequent chat's or turn's plan for it.
  var pending: ResponseUsage?
  static let compacted = Data(#""type":"compacted""#.utf8)
  var compacting = false
  var contextModel: (turn: String, model: String)?
  var deferredCompaction: ResponseUsage?

  mutating func flushCompaction(confirmedBy next: ResponseUsage? = nil) {
    guard let prior = deferredCompaction else { return }
    let matched = next.map {
      $0.turnID == prior.turnID && $0.model == prior.model && $0.follows(prior)
    } ?? false
    responses.consume(prior, provider: matched ? "openai" : nil)
    deferredCompaction = nil
  }

  mutating func finishResponse(paid: Bool = false) {
    flushCompaction(confirmedBy: paid ? pending : nil)
    guard let pending else { return }
    let fallback = contextModel?.turn == pending.turnID ? contextModel?.model : nil
    responses.consume(pending, provider: paid ? provider : nil, fallbackModel: fallback)
    self.pending = nil
    compacting = false
  }

  var responses = ResponsePrices()
  var previous: Counts?
  var baseline: Counts?
  var turnCounts: Counts? { baseline.flatMap { previous?.minus($0) } ?? previous }
  var provider: String?
  var model: String?
  var continuation = false
  var contextID: String?
  var value = APIValue(session: 0)
  mutating func consume(_ line: Data) {
    let verifiedHeader = continuation
    continuation = false
    if let record = ResponseUsage.read(line) {
      if let identity {
        guard pending != record else { return }
        if pending != nil { finishResponse() }
        if verified && record.session == identity.id && provider == "openai" {
          if let name = record.model, name != contextModel?.model { contextModel = nil }
          pending = record
        } else {
          flushCompaction()
          responses.consume(record, provider: nil)
        }
      } else { responses.consume(record, provider: provider) }
      return
    }
    if pending != nil, line.prefix(160).range(of: Self.compacted) != nil {
      compacting = true
      return
    }
    guard let event = LogEvent.read(line) else {
      if line.hasSettingsHeader || verifiedHeader {
        contextModel = nil
        finishResponse()
        if verifiedHeader { verified = false }
        provider = nil
        contextID = nil
        model = nil
      } else if line.count >= 262144 && line.hasContextHeader {
        contextModel = nil
        contextID = nil
        model = nil
      }
      return
    }
    let p = event.payload
    switch event.type {
    case "session_meta":
      finishResponse()
      contextModel = nil
      verified = identity?.matches(line) ?? true
      // History.load verifies segment identity, fork boundaries and byte limits.
      // A verified continuation can start in the middle of an existing turn.
      if !verifiedHeader || provider == nil || provider != p.model_provider {
        contextID = nil
        model = nil
      }
      provider = p.model_provider
    case "turn_context":
      contextModel = nil
      if verified, provider == "openai", let turn = p.turn_id, !turn.isEmpty, let name = p.model {
        contextModel = (turn, name)
      }
      contextID = p.turn_id
      model = p.model
    case "event_msg", nil:
      switch p.type {
      case "task_started":
        finishResponse()
        if contextModel?.turn != p.turn_id { contextModel = nil }
        baseline = previous
        value.turn = 0
        if contextID?.isEmpty != false || contextID != p.turn_id { model = nil }
        contextID = nil
      case "thread_settings_applied":
        guard let d = p.thread_settings else {
          contextModel = nil
          finishResponse()
          provider = nil
          model = nil
          contextID = nil
          return
        }
        if let name = d.model, name != contextModel?.model { contextModel = nil }
        if let prior = deferredCompaction, let name = d.model, name != prior.model {
          flushCompaction()
        }
        if let next = d.model_provider_id, next != provider {
          contextModel = nil
          finishResponse()
          model = nil
        }
        provider = d.model_provider_id ?? provider
        model = d.model ?? model
      case "token_count":
        guard let info = p.info, let total = info.total_token_usage.counts,
          let last = info.last_token_usage.counts
        else { return }
        let paid = identity == nil || (verified && event.quota(from: line)?.subscriptionEvidence == true)
        if let pending {
          // A compaction emits a zero context marker. Price the paired
          // response once, never the marker or a subsequent unrelated call.
          let paired = compacting ? last.sum == 0 : last == pending.call
          // Some older compactions have a zero marker without rate_limits.
          // Only the very next confirmed call in this same turn can corroborate it.
          if !paid, paired, compacting, pending.model != nil, verified,
            let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let payload = row["payload"] as? [String: Any],
            payload["rate_limits"] == nil || payload["rate_limits"] is NSNull
          {
            flushCompaction()
            deferredCompaction = pending
            self.pending = nil
            compacting = false
          } else {
            finishResponse(paid: paid && paired)
          }
        }
        guard total != previous else { return }
        let delta: Counts? = previous == nil ? total : previous.flatMap { total.minus($0) }
        if previous == nil && last.sum == 0 {
          // An initial compaction supplies a baseline, not a billable call.
          if total.sum > 0 {
            value.session = nil
            value.sessionCalls = nil
          }
          baseline = total
          previous = total
          return
        }
        previous = total
        contextID = nil
        guard last.sum > 0, delta == last else {
          value = APIValue()
          return
        }
        value.sessionCalls = value.sessionCalls.map { $0 + 1 }
        let cost = paid && provider == "openai" ? model.flatMap { APIValue.price(last, model: $0) } : nil
        value.addCost(cost)
      default: break
      }
    default: break
    }
  }
}
