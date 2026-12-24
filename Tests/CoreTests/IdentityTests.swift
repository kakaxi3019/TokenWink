import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testPlanAndExpiry() throws {
    let now = Date()
    var row = snapshot(now)
    var payload = row["payload"] as! [String: Any]
    var limits = payload["rate_limits"] as! [String: Any]
    limits["plan_type"] = "prolite"
    payload["rate_limits"] = limits
    row["payload"] = payload
    let quota = try XCTUnwrap(Quota(row))
    XCTAssertEqual(Source.openAI.badge(quota, at: now), "✦ Pro Lite")
    XCTAssertEqual(Source.openAI.badge(quota, at: now.addingTimeInterval(901)), "OpenAI")
    XCTAssertEqual(Source.openAI.badge(nil, at: now), "OpenAI")
    XCTAssertEqual(Source.external("DeepSeek").badge(quota, at: now), "◇ DeepSeek")
  }

  func testProvidersAndPrivacy() {
    XCTAssertEqual(Source(provider: "openai", model: "gpt-6.3-astra"), .openAI)
    XCTAssertEqual(Source(provider: "openai", model: "deepseek-chat"), .external("DeepSeek"))
    XCTAssertEqual(Source(provider: "ollama", model: "gpt-oss"), .external("Ollama"))
    XCTAssertEqual(Source(provider: "private-host", model: "gpt-5"), .external("自定义接入"))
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
