import Foundation

package struct SessionSettings: Equatable {
  package let model, effort: String?
  package let directory: URL?

  package init(model: String?, effort: String?, cwd: String?) {
    // Avoid rendering arbitrary URLs, control characters or unbounded provider labels.
    if let model, !model.isEmpty, model.utf8.count <= 128,
      model.utf8.allSatisfy({
        (48...57).contains($0) || (65...90).contains($0)
          || (97...122).contains($0) || "-_.:/".utf8.contains($0)
      }),
      !model.contains("://"), !model.hasPrefix("/")
    {
      let short = String(model.split(separator: "/").last ?? "")
      let label =
        short.hasPrefix("gpt-")
        ? "GPT-"
          + short.dropFirst(4).split(separator: "-").map { $0.capitalized }.joined(separator: " ")
        : short
      self.model = label.count > 26 ? String(label.prefix(25)) + "…" : label
    } else {
      self.model = nil
    }
    self.effort = effort.flatMap {
      [
        "none": tr("关闭", "Off"), "minimal": tr("最低", "Minimal"), "low": tr("低", "Low"),
        "medium": tr("中", "Medium"), "high": tr("高", "High"), "xhigh": tr("极高", "Extra high"),
        "max": tr("最高", "Max"), "ultra": "Ultra", "persistent": "Persistent",
      ][$0.lowercased()]
    }
    if let cwd, cwd.hasPrefix("/"), !cwd.contains("\0") {
      directory = URL(fileURLWithPath: cwd, isDirectory: true).standardizedFileURL
    } else {
      directory = nil
    }
  }
}

package struct Guidance {
  package enum Level {
    case normal, watch, warning, critical
    var needsAttention: Bool { self == .warning || self == .critical }
  }
  package static func contextLevel(_ left: Double) -> Level {
    left <= 5 ? .critical : left <= 15 ? .warning : left <= 30 ? .watch : .normal
  }
  package static func quotaLevel(_ left: Double) -> Level {
    left <= 5 ? .critical : left <= 10 ? .warning : .normal
  }
  package let context: ContextUsage?
  package let quota: Quota.Window?
  package let windows: [Quota.Window]
  private let now: Date
  package init(context: ContextUsage?, quota: Quota?, source: Source, now: Date) {
    self.now = now
    self.context = context.flatMap { Self.contextLevel($0.remainingPercent).needsAttention ? $0 : nil }
    windows = quota?.activeWindows(for: source, at: now) ?? []
    self.quota = windows.min(by: { $0.left < $1.left }).flatMap {
      Self.quotaLevel($0.left).needsAttention ? $0 : nil
    }
  }
  package var critical: Bool {
    Self.contextLevel(context?.remainingPercent ?? 100) == .critical
      || Self.quotaLevel(quota?.left ?? 100) == .critical
  }
  package var message: String? {
    if let quota, quota.left == 0 {
      return quota.period + tr("额度已用完", " quota used up")
    }
    if context != nil && quota != nil { return tr("上下文快满且额度偏低，先做小结", "Low context & quota · Recap") }
    if context != nil {
      return critical
        ? tr("上下文快满了，先做个小结", "Almost full · Save a recap")
        : tr("上下文快满了，可用 /compact", "Low context · Try /compact")
    }
    guard let quota else { return nil }
    if windows.count > 1 {
      return quota.period + tr("额度剩余 ", " left ") + quota.percent(at: now)
    }
    if quota.reset.timeIntervalSince(now) <= 3600 {
      return tr("额度不多了，一小时内重置", "Quota resets within an hour")
    }
    return critical
      ? tr("额度快用完了，先保存进度", "Low quota · Save your progress")
      : tr("额度不多了，按你的节奏来", "Low quota · Set your own pace")
  }
}

package enum CodexTools {
  package static let handoff =
    useEnglish
    ? """
    Write a short handoff for a new chat. Include the goal, constraints, decisions and reasons, changes and file paths, tests and results, remaining uncertainties and next steps. Include essential commands and uncommitted work. Omit secrets, credentials and personal details. Only output the summary. Do not take further actions.
    """
    : """
    请为这次任务写一份可直接粘贴到新对话的简短交接摘要。列出目标和约束、关键决策及原因、已完成的修改和相关文件路径、已运行的测试与结果、未验证项及下一步。保留必要的命令和复现步骤，标明尚未提交的改动。省略密钥、凭据和不必要的个人信息。只输出摘要，不执行新操作。
    """
  package static let settings = URL(string: "codex://settings")!
  package static let usage = URL(string: "https://chatgpt.com/settings/usage")!
  package static func showsBilling(source: Source, quota: Quota?) -> Bool {
    source == .openAI && quota?.plan != nil
  }

  // Resolve only on menu open, looking from the working directory up to the repository root.
  package static func projectFiles(at directory: URL) -> (config: URL?, instructions: URL?) {
    let fm = FileManager.default
    var folder = directory.standardizedFileURL
    var config: URL?
    var instructions: URL?
    while folder.path != "/" && folder.path != fm.homeDirectoryForCurrentUser.path {
      let file = folder.appendingPathComponent(".codex/config.toml")
      let agents = folder.appendingPathComponent("AGENTS.md")
      if config == nil && fm.isReadableFile(atPath: file.path) { config = file }
      if instructions == nil && fm.isReadableFile(atPath: agents.path) { instructions = agents }
      if fm.fileExists(atPath: folder.appendingPathComponent(".git").path) {
        return (config, instructions)
      }
      let parent = folder.deletingLastPathComponent()
      if parent == folder { break }
      folder = parent
    }
    return (
      directory.appendingPathComponent(".codex/config.toml"),
      directory.appendingPathComponent("AGENTS.md")
    )
  }
}
