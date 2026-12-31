import Foundation

// Collect just the newest tool transitions while UsageReader walks backwards.
// Match by call ID, not order: concurrent tools can finish independently.
struct ToolActivity {
  private struct Item: Decodable {
    struct Payload: Decodable {
      let type: String
      let call_id, turn_id, name, namespace, arguments: String?
    }
    let type: String
    let timestamp: String?
    let payload: Payload
  }
  private struct Wait: Decodable { let duration_ms: Int }
  private struct Pending {
    let until: Date
    let waiting: Bool
  }
  private struct Change {
    let id: String
    let turn: String?
    let pending: Pending?
    let output: Bool
  }
  private static let marker = Data(#""response_item""#.utf8)
  private static let call = Data("function_call".utf8)
  private static let custom = Data("custom_tool_call".utf8)
  private var changes = [Change]()
  private var reset = false
  private var pending = [String: Pending]()
  var deadline: Date? { pending.values.lazy.map(\.until).max() }
  var waitDeadline: Date? { pending.values.lazy.filter(\.waiting).map(\.until).max() }
  // clock.sleep accepts at most twelve hours. Reject corrupt durations.
  static let maxWaitMS = 43_200_000
  static let grace: TimeInterval = 15

  mutating func collect(_ line: Data, modified: Date, launched: Date?) {
    guard !reset else { return }
    let head = line.prefix(256)
    guard head.range(of: Self.marker) != nil,
      head.range(of: Self.call) != nil || head.range(of: Self.custom) != nil else { return }
    // Never decode large arguments/results. Ambiguous output cancels the
    // extension for older calls, leaving normal five-minute tracking intact.
    guard changes.count < 32, line.count <= 65536,
      let event = try? JSONDecoder().decode(Item.self, from: line) else { reset = true; return }
    let p = event.payload
    guard event.type == "response_item",
      ["function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output"].contains(p.type)
    else { return }
    guard let id = p.call_id, !id.isEmpty, id.utf8.count <= 256 else { reset = true; return }
    var entry: Pending?
    if !p.type.hasSuffix("_output"), p.name != "request_user_input", p.name != "request_user_input_async",
      let stamp = event.timestamp,
      let time = try? Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains(".")).parse(stamp),
      time <= modified.addingTimeInterval(5), time >= (launched ?? .distantPast) {
      // Anchor to the call, never a later settings update or file touch.
      entry = Pending(until: time.addingTimeInterval(15 * 60), waiting: false)
      if p.type == "function_call", p.namespace == "clock", p.name == "sleep", let args = p.arguments,
        let wait = try? JSONDecoder().decode(Wait.self, from: Data(args.utf8)), (1...Self.maxWaitMS).contains(wait.duration_ms) {
        entry = Pending(until: time.addingTimeInterval(Double(wait.duration_ms) / 1000 + Self.grace), waiting: true)
      }
    }
    changes.append(Change(id: id, turn: p.turn_id, pending: entry, output: p.type.hasSuffix("_output")))
  }

  // A cold background read needs only a hint. The normal turn scan must
  // still confirm the call, its matching result and any terminal events.
  func hasWaitCandidate(at now: Date) -> Bool {
    var returned = Set<String>()
    for change in changes {
      if change.output { returned.insert(change.id) }
      if let entry = change.pending, entry.waiting, entry.until > now,
        !returned.contains(change.id) { return true }
    }
    return false
  }

  mutating func commit(previous: Self?, turn: String?, modified: Date) -> Bool {
    var resumed = false
    if let previous, !reset { pending = previous.pending }
    guard let turn, !turn.isEmpty else { pending.removeAll(); return false }
    for change in changes.reversed() where change.turn == nil || change.turn == turn {
      if change.output && pending[change.id] != nil { resumed = true }
      pending[change.id] = change.pending
    }
    changes = []
    if pending.count > 32 { pending.removeAll() }
    if !pending.isEmpty { pending = pending.filter { $0.value.until > modified } }
    return resumed
  }
}
