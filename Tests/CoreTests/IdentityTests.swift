import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testCodexStatusLabels() {
    let now = Date()
    for (code, label) in [
      "free": "Free", "go": "Go", "plus": "Plus", "prolite": "Pro 100",
      "pro": "Pro 200", "promax": "Pro 500", "PRO_LITE": "Pro 100",
      "team": "Business", "self_serve_business_prolite": "Business Premium",
      "business": "Enterprise", "edu_pro": "Edu Pro", "sci_plus": "Academic Researchers Plus",
    ] {
      XCTAssertEqual(Quota(snapshot(now, plan: code))?.plan, label, code)
    }
    XCTAssertEqual(Source.openAI.badge(Quota(snapshot(now, plan: "future")), at: now), "OpenAI")
  }

  func testPlanAndExpiry() throws {
    let now = Date()
    let quota = try XCTUnwrap(Quota(snapshot(now, plan: "prolite")))
    XCTAssertEqual(Source.openAI.badge(quota, at: now), "✦ Pro 100")
    XCTAssertEqual(Source.openAI.badge(quota, at: now.addingTimeInterval(901)), "OpenAI")
    XCTAssertEqual(Source.openAI.badge(nil, at: now), "OpenAI")
    XCTAssertEqual(Source.external("DeepSeek").badge(quota, at: now), "◇ DeepSeek")
  }

  func testProvidersAndPrivacy() {
    XCTAssertEqual(Source(provider: "openai", model: "gpt-6.3-astra"), .openAI)
    XCTAssertEqual(Source(provider: "openai", model: "deepseek-chat"), .external("DeepSeek"))
    XCTAssertEqual(Source(provider: "ollama", model: "gpt-oss"), .external("Ollama"))
    XCTAssertEqual(
      Source(provider: "private-host", model: "gpt-5"), .external(tr("自定义接入", "Custom")))
    XCTAssertEqual(Source(provider: nil, model: "gpt-5"), .unknown)
  }

  func testProviderSwitchAndQuotaIsolation() throws {
    let reader = UsageReader()
    try event().write(to: log)
    XCTAssertNil(reader.read(log)?.source)
    let setting = Data(
      #"{"payload":{"type":"thread_settings_applied","thread_settings":{"model_provider_id":"openrouter","model":"gpt-5"}}}"#
        .utf8)
    try append(setting + Data([10]))
    XCTAssertEqual(reader.read(log)?.source, .external("OpenRouter"))
    try append(event(99))
    XCTAssertEqual(reader.read(log)?.source, .external("OpenRouter"))
    let q = Quota(snapshot(Date()))
    let record = Record(id: id, url: log, source: .external("OpenRouter"))
    XCTAssertNil(QuotaFeed().latest([record], current: log, sample: q))
  }
}
