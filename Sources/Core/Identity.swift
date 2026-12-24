import Foundation

// Only fixed labels reach the UI. Provider IDs can contain private hostnames.
package enum Source: Equatable {
  case openAI
  case external(String)
  case unknown

  init(provider: String?, model: String?) {
    let p = provider?.lowercased() ?? ""
    let m = model?.lowercased() ?? ""
    let labels = [
      "deepseek": "DeepSeek", "anthropic": "Anthropic", "openrouter": "OpenRouter",
      "ollama": "Ollama", "lmstudio": "LM Studio", "lm_studio": "LM Studio",
      "azure": "Azure", "google": "Google", "gemini": "Gemini", "qwen": "Qwen",
      "dashscope": "DashScope", "moonshot": "Moonshot", "zhipu": tr("智谱", "Zhipu"),
    ]
    if let name = labels[p] {
      self = .external(name)
      return
    }
    if !p.isEmpty && p != "openai" {
      self = .external(tr("自定义接入", "Custom"))
      return
    }
    if let family = ["deepseek", "claude", "gemini", "qwen", "llama", "glm", "kimi", "mistral"]
      .first(where: { m.hasPrefix($0) })
    {
      self = .external(labels[family] ?? family.uppercased())
      return
    }
    guard p == "openai" else {
      self = .unknown
      return
    }
    if !m.isEmpty
      && !["gpt-", "codex", "o1", "o3", "o4", "chatgpt-"].contains(where: { m.hasPrefix($0) })
    {
      self = .unknown
      return
    }
    self = .openAI
  }

  package func badge(_ quota: Quota?, at now: Date) -> String {
    switch self {
    case .external(let name): return "◇ " + name
    case .unknown: return tr("◇ 来源待确认", "◇ Unknown source")
    case .openAI:
      guard let quota, !quota.isStale(at: now), let plan = quota.plan else { return "OpenAI" }
      return "✦ " + plan
    }
  }
}
