import Cocoa
import Core

extension Monitor {
  func loadPreview() {
    if CommandLine.arguments.contains("--demo-running") {
      runningChats = [URL(fileURLWithPath: "/demo"): RunningChat(summary: Activity.label(1), clock: nil)]
    }
    let fixture = Data(
      #"{"payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"input_tokens":49000,"output_tokens":1000,"cached_input_tokens":48000,"total_tokens":50000},"total_token_usage":{"input_tokens":2500000,"output_tokens":32500,"cached_input_tokens":2400000}}}}"#
        .utf8)
    let highUsage = CommandLine.arguments.contains("--high-usage")
    let warning = CommandLine.arguments.contains("--warning")
    data =
      warning
      ? Usage(
        Data(
          String(decoding: fixture, as: UTF8.self)
            .replacingOccurrences(of: "50000}", with: "176000}")
            .replacingOccurrences(of: "49000,", with: "175000,").utf8)) : Usage(fixture)
    if highUsage {
      data = Usage(
        Data(
          #"{"payload":{"type":"token_count","info":{"model_context_window":200000,"last_token_usage":{"input_tokens":49000,"output_tokens":1000,"cached_input_tokens":48000,"total_tokens":50000},"total_token_usage":{"input_tokens":250000000,"output_tokens":3250000,"cached_input_tokens":240000000}}}}"#
            .utf8))
    }
    data?.turn =
      Usage(
        Data(
          #"{"payload":{"type":"token_count","info":{"last_token_usage":{"input_tokens":1250000,"output_tokens":3450,"cached_input_tokens":1234500},"total_token_usage":{"input_tokens":1250000,"output_tokens":3450,"cached_input_tokens":1234500}}}}"#
            .utf8))?.total
    data?.turnCalls = 8
    data?.turnDurationMS = 83120
    data?.firstTokenMS = 3210
    if source == .openAI {
      data?.api =
        CommandLine.arguments.contains("--unpriced")
        ? APIValue() : APIValue(session: highUsage ? 306 : 3.06, turn: 0.7558, last: 0.0672)
    }
    if CommandLine.arguments.contains("--partial-price") {
      data?.api?.session = nil
      data?.api?.partialSession = 1234.56
    }
    let now = Date()
    if CommandLine.arguments.contains("--pro-500") { card.visit = 3 }
    if CommandLine.arguments.contains("--weekly") { card.visit = 1 }
    if CommandLine.arguments.contains("--egg") { card.visit = 2 }
    if CommandLine.arguments.contains("--milestone") {
      data?.api?.sessionCalls = 128
      card.visit = 2
    }
    let previewPlan =
      CommandLine.arguments.contains("--free")
      ? "free" : (CommandLine.arguments.contains("--pro-500") ? "promax" : "prolite")
    let dual = CommandLine.arguments.contains("--dual-quota")
    let week: [String: Any] = [
      "window_minutes": 10080, "used_percent": CommandLine.arguments.contains("--exhausted") ? 100 : (CommandLine.arguments.contains("--low-quota") ? 90 : 45),
      "resets_at": now.timeIntervalSince1970 + 194400,
    ]
    var limits: [String: Any] = ["plan_type": dual ? "plus" : previewPlan, "primary": week]
    if dual {
      limits["primary"] = [
        "window_minutes": 300, "used_percent": 28, "resets_at": now.timeIntervalSince1970 + 12240,
      ]
      limits["secondary"] = week
    }
    quota = Quota([
      "timestamp": ISO8601DateFormatter().string(from: now),
      "payload": ["type": "token_count", "rate_limits": limits],
    ])
    if source != .openAI { quota = nil }
    if CommandLine.arguments.contains("--empty") {
      data = nil
      waiting = .openChat
      quota = nil
    }
    if CommandLine.arguments.contains("--snapshot") {
      let url = URL(fileURLWithPath: "/demo")
      runningChats = [url: RunningChat(summary: Activity.label(1),
        clock: TurnClock(startedAt: Int(now.timeIntervalSince1970) - 42, modified: now))]
      data?.isSnapshot = true
      data?.firstTokenMS = nil
      data?.turnDurationMS = nil
    }
    if CommandLine.arguments.contains("--tool-wait") {
      let clock = TurnClock(startedAt: Int(now.timeIntervalSince1970) - 9370, modified: now,
        waitDeadline: now.addingTimeInterval(600))
      runningChats = [URL(fileURLWithPath: "/demo"): RunningChat(summary: Activity.label(1), clock: clock)]
      data?.firstTokenMS = nil
      data?.turnDurationMS = nil
    }
    if CommandLine.arguments.contains("--side-chat") {
      runningChats[URL(fileURLWithPath: "/side")] = RunningChat(summary: Activity.label(1), clock: nil)
      attachedCount = 1
    }
    if narrow { stripLimit = 352 }
    data?.settings = SessionSettings(
      model: source == .openAI ? "gpt-6.3-astra" : "DeepSeek",
      effort: CommandLine.arguments.contains("--persistent") ? "persistent" : "medium", cwd: nil)
  }
}
