import Foundation

// Resolve once per launch. The preview renderer can request either language.
package let useEnglish: Bool = {
  let args = CommandLine.arguments
  let env = ProcessInfo.processInfo.environment
  if let locale = env["TOKENWINK_LANGUAGE"] ?? env["TOKENBAR_LANGUAGE"],
    ["en", "zh"].contains(locale)
  {
    return locale == "en"
  }
  if args.contains("--english") { return true }
  if args.contains("--chinese") { return false }
  return !(Locale.preferredLanguages.first ?? "en").hasPrefix("zh")
}()

package func tr(_ chinese: String, _ english: String) -> String {
  useEnglish ? english : chinese
}

package enum Waiting: Equatable {
  case loading, identifying, unconfirmed, missingHome, working, openChat, firstCall, unavailable, lostPin
  package var message: String {
    switch self {
    case .identifying: return tr("正在识别会话…", "Identifying chat…")
    case .unconfirmed: return tr("未确认会话 · 右键选择", "Chat unconfirmed · Right-click to select")
    case .missingHome:
      return tr("无法读取 Codex 目录 · 右键查看帮助", "Codex folder unavailable · Right-click for help")
    case .working: return tr("进行中 · 等待用量数据", "In progress · Waiting for usage")
    case .loading: return tr("正在读取会话…", "Reading session…")
    case .openChat: return tr("打开一个本地 Codex 对话，开始记录用量", "Open a local Codex chat to see usage")
    case .firstCall: return tr("等待第一次模型调用", "Waiting for the first model call")
    case .unavailable: return tr("未找到用量记录 · 右键查看帮助", "Usage unavailable · Right-click for help")
    case .lostPin: return tr("锁定会话不可用 · 点击恢复自动跟随", "Pinned chat unavailable · Click to follow")
    }
  }
}
