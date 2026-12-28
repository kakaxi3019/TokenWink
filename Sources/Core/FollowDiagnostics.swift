import Foundation

// Created only on request. Keep changes, never a stream of log records.
package final class FollowDiagnostics {
  private let start: TimeInterval
  private var windows = [UInt32: Int]()
  private var chats = [Int: Int]()
  private var last = ""
  private var entries = [String]()

  package init(now: TimeInterval) { start = now }
  package func recording(at now: TimeInterval) -> Bool { now >= start && now - start < 300 }

  package func sample(now: TimeInterval, window: UInt32?, count: Int, chat: String?,
    pinned: Bool, visible: Bool, top: Bool, running: Int, attached: Int, quiet: Int,
    waiting: Waiting) {
    guard recording(at: now) else { return }
    // Only session-local ordinal numbers appear in the report.
    let w = window.map { Self.number($0, in: &windows) } ?? 0
    let c = chat.map { Self.number($0.hashValue, in: &chats) } ?? 0
    let edge = visible ? (top ? "top" : "bottom") : "hidden"
    let state = "w=\(w)/\(count) chat=\(c) \(pinned ? "pinned" : "auto") \(edge) \(waiting)"
      + " running=\(running) attached=\(attached) quiet=\(quiet)"
    guard state != last else { return }
    last = state
    if entries.count == 120 { entries.removeFirst() }
    entries.append("+\(Int((now - start) * 1000))ms " + state)
  }

  private static func number<K>(_ key: K, in map: inout [K: Int]) -> Int {
    if let existing = map[key] { return existing }
    guard map.count < 120 else { return 0 }
    let next = map.count + 1
    map[key] = next
    return next
  }

  package var report: String { entries.joined(separator: "\n") }
}
