import Foundation
import XCTest

@testable import Core

extension CoreTests {
  func testContextUsedAndLegacySelection() {
    XCTAssertEqual(Metric(rawValue: "remaining"), .contextPercent)
    for (used, expected) in [(0, 0), (25, 25), (95, 95), (100, 100), (105, 100)] {
      let context = ContextUsage(used: used, limit: 100)
      XCTAssertEqual(context.usedPercent, Double(expected))
      XCTAssertEqual(context.usedDisplay, "\(expected).0%")
      XCTAssertEqual(context.remainingPercent, Double(100 - expected))
    }
    XCTAssertEqual(ContextUsage(used: 235788, limit: 258400).usedDisplay, "91.2%")
  }

  func testContextLevelsAndRecovery() {
    for (left, level) in [
      (31, Guidance.Level.normal), (30, .watch), (15, .warning), (5, .critical), (0, .critical),
    ] {
      let context = ContextUsage(used: 100 - left, limit: 100)
      let advice = Guidance(context: context, quota: nil, source: .unknown, now: Date())
      XCTAssertEqual(Guidance.contextLevel(context.remainingPercent), level)
      XCTAssertEqual(advice.message != nil, left <= 15)
      if level == .warning { XCTAssertTrue(advice.message?.contains("/compact") == true) }
      XCTAssertEqual(advice.critical, left <= 5)
    }
  }

  func testQuotaAdviceRequiresFreshMatchingSource() throws {
    let now = Date()
    let q = try XCTUnwrap(Quota(snapshot(now, used: 90)))
    for source in [Source.unknown, .external("Other")] {
      XCTAssertNil(Guidance(context: nil, quota: q, source: source, now: now).message)
    }
    XCTAssertNil(
      Guidance(context: nil, quota: q, source: .openAI, now: now.addingTimeInterval(901)).message)
    XCTAssertEqual(Guidance(context: nil, quota: q, source: .openAI, now: now).quota?.left, 10)
    XCTAssertEqual(Guidance.quotaLevel(10.1), .normal)
    XCTAssertEqual(Guidance.quotaLevel(10), .warning)
    XCTAssertEqual(Guidance.quotaLevel(5), .critical)
    let empty = Guidance(
      context: nil, quota: Quota(snapshot(now, used: 100)), source: .openAI, now: now)
    XCTAssertTrue(empty.message?.contains(tr("用完", "used up")) == true)
  }

  func testLowQuotaOverridesCelebrationUntilReset() throws {
    let now = Date()
    let usage = try XCTUnwrap(Usage(event()))
    let quota = try XCTUnwrap(Quota(snapshot(now, used: 98)))
    XCTAssertEqual(
      Reaction.pick(
        usage: usage, source: .openAI, quota: quota, now: now, visit: 0, keeping: .tier)?.kind,
      .guidance)
    XCTAssertNotEqual(
      Reaction.pick(
        usage: usage, source: .openAI, quota: quota, now: now.addingTimeInterval(901), visit: 0,
        keeping: .guidance)?.kind, .guidance)
  }

  func testMostDepletedActiveWindowWins() throws {
    let now = Date()
    var row = snapshot(now, used: 91)
    var payload = try XCTUnwrap(row["payload"] as? [String: Any])
    var limits = try XCTUnwrap(payload["rate_limits"] as? [String: Any])
    limits["secondary"] = [
      "used_percent": 96, "window_minutes": 10080, "resets_at": now.timeIntervalSince1970 + 120,
    ]
    payload["rate_limits"] = limits
    row["payload"] = payload
    let q = try XCTUnwrap(Quota(row))
    let both = Guidance(
      context: ContextUsage(used: 90, limit: 100), quota: q, source: .openAI, now: now)
    XCTAssertTrue(both.critical)
    XCTAssertEqual(both.quota?.left, 4)
    XCTAssertTrue(both.message?.contains(tr("上下文快满且额度偏低", "Low context & quota")) == true)
    XCTAssertEqual(
      Guidance(context: nil, quota: q, source: .openAI, now: now.addingTimeInterval(121)).quota?
        .left, 9)
  }

  func testToolPaths() throws {
    let nested = dir.appendingPathComponent("项目 + & #?")
    let fm = FileManager.default
    for folder in [
      nested, dir.appendingPathComponent(".git"), dir.appendingPathComponent(".codex"),
    ] {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    let config = dir.appendingPathComponent(".codex/config.toml")
    let agents = nested.appendingPathComponent("AGENTS.md")
    try Data().write(to: config)
    try Data().write(to: agents)
    let files = CodexTools.projectFiles(at: nested)
    XCTAssertEqual(files.config?.path, config.path)
    XCTAssertEqual(files.instructions?.path, agents.path)
  }

  func testBillingRequiresChatGPTPlanAndProvider() throws {
    func sample(_ plan: String) throws -> Quota {
      try XCTUnwrap(Quota([
        "timestamp": "2026-12-25T00:00:00Z",
        "payload": ["type": "token_count", "rate_limits": ["plan_type": plan]] as [String: Any],
      ]))
    }
    let pro = try sample("pro")
    XCTAssertTrue(CodexTools.showsBilling(source: .openAI, quota: pro))
    XCTAssertTrue(CodexTools.showsBilling(source: .openAI, quota: try sample("free")))
    XCTAssertFalse(CodexTools.showsBilling(source: .openAI, quota: nil))
    XCTAssertFalse(CodexTools.showsBilling(source: .openAI, quota: try sample("api")))
    XCTAssertFalse(CodexTools.showsBilling(source: .external("DeepSeek"), quota: pro))
    XCTAssertFalse(CodexTools.showsBilling(source: .unknown, quota: pro))
  }

  func testSessionSettingsOnAppendAndSwitch() throws {
    let settings =
      Data(
        #"{"payload":{"type":"thread_settings_applied","thread_settings":{"model":"gpt-6.3-astra","reasoning_effort":"medium","cwd":"/tmp"}}}"#
          .utf8) + Data([10])
    try (settings + event()).write(to: log)
    let reader = UsageReader()
    let first = try XCTUnwrap(reader.read(log)?.settings)
    XCTAssertEqual(first.model, "GPT-6.3 Astra")
    XCTAssertEqual(first.effort, tr("中", "Medium"))
    let before = reader.bytesRead
    try append(event(23))
    XCTAssertEqual(reader.read(log)?.settings, first)
    XCTAssertEqual(reader.bytesRead - before, event(23).count)
    let other = dir.appendingPathComponent("other")
    try event().write(to: other)
    XCTAssertNil(reader.read(other)?.settings)
    let invalid = SessionSettings(model: "https://invalid.example", effort: "?", cwd: "relative")
    XCTAssertNil(invalid.model)
    XCTAssertNil(invalid.effort)
    XCTAssertNil(invalid.directory)
  }
}
