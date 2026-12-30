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
  private struct Change {
    let id: String
    let turn: String?
    let until: Date?
    let output: Bool
  }
  private static let marker = Data(#""response_item""#.utf8)
  private static let call = Data("function_call".utf8)
  private static let custom = Data("custom_tool_call".utf8)
  private var changes = [Change]()
  private var reset = false
  private var pending = [String: Date]()
  var deadline: Date? { pending.values.max() }

  mutating func collect(_ line: Data, modified: Date) {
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
    var until: Date?
    if !p.type.hasSuffix("_output"), p.name != "request_user_input", p.name != "request_user_input_async",
      let stamp = event.timestamp,
      let time = try? Date.ISO8601FormatStyle(includingFractionalSeconds: stamp.contains(".")).parse(stamp),
      time <= modified.addingTimeInterval(5) {
      // Anchor to the call, never a later settings update or file touch.
      var seconds: TimeInterval = 15 * 60
      if p.namespace == "clock", p.name == "sleep", let args = p.arguments,
        let wait = try? JSONDecoder().decode(Wait.self, from: Data(args.utf8)), wait.duration_ms > 0 {
        seconds = min(30 * 60, Double(wait.duration_ms) / 1000 + 15)
      }
      until = time.addingTimeInterval(seconds)
    }
    changes.append(Change(id: id, turn: p.turn_id, until: until, output: p.type.hasSuffix("_output")))
  }

  mutating func commit(previous: Self?, turn: String?, modified: Date) -> Bool {
    var resumed = false
    if let previous, !reset { pending = previous.pending }
    guard let turn, !turn.isEmpty else { pending.removeAll(); return false }
    for change in changes.reversed() where change.turn == nil || change.turn == turn {
      if change.output && pending[change.id] != nil { resumed = true }
      pending[change.id] = change.until
    }
    changes = []
    if pending.count > 32 { pending.removeAll() }
    if !pending.isEmpty { pending = pending.filter { $0.value > modified } }
    return resumed
  }
}
