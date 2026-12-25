import Foundation
import XCTest

@testable import Core

final class ResetCreditsTests: XCTestCase {
  let owner = Owner("a", "u")!
  let now = Date(timeIntervalSince1970: 1_800_000_000)
  func row(_ id: String, _ offset: Int, _ status: String = "available") -> [String: Any] {
    [
      "id": id, "expiresAt": Int(now.timeIntervalSince1970) + offset, "status": status,
      "resetType": "codexRateLimits",
    ]
  }
  func decode(_ raw: [String: Any]) -> ResetSummary {
    try! JSONDecoder().decode(ResetSummary.self, from: JSONSerialization.data(withJSONObject: raw))
  }
  func read(
    _ count: Int, _ credits: [[String: Any]]?, _ user: String = "u", _ account: String = "a"
  ) -> ResetCredits? {
    var summary: [String: Any] = ["availableCount": count]
    summary["credits"] = credits
    return ResetCredits(
      decode(["accountId": account, "rateLimitResetCredits": summary]), owner: owner, userID: user,
      now: now
    )
  }
  func testNextExpiryIgnoresRedeemedAndUsesAccountCount() throws {
    let c = try XCTUnwrap(
      read(2, [row("b", 500), row("old", 1, "redeemed"), row("a", 120), row("a", 120)]))
    XCTAssertEqual(c.count, 2)
    XCTAssertEqual(c.earliest, now.addingTimeInterval(120))
    XCTAssertFalse(c.partial)
    XCTAssertTrue(try XCTUnwrap(c.menuTitle).contains("2"))
    XCTAssertNil(read(1, [row("gone", 0)]))
    XCTAssertNil(read(1, [row("gone", -1)]))
  }
  func testMenuShowsLocalExpiryDateAndAvailableCount() throws {
    let date = try XCTUnwrap(
      Calendar(identifier: .gregorian).date(from: DateComponents(year: 2030, month: 12, day: 26, hour: 14)))
    let offset = Int(date.timeIntervalSince(now))
    let first = row("first", offset)
    XCTAssertEqual(
      read(1, [first])?.menuTitle,
      tr("你有 1 次免费额度重置机会 · 12月26日到期", "1 free quota reset available · Expires Dec 26"))
    XCTAssertEqual(
      read(2, [row("later", offset + 86400), first])?.menuTitle,
      tr("你有 2 次免费额度重置机会 · 最早12月26日到期", "2 free quota resets available · Next expiry Dec 26"))
  }
  func testHideOnlyConfirmedEmptyBalance() throws {
    let empty = try XCTUnwrap(read(0, []))
    XCTAssertNil(empty.menuTitle)
    XCTAssertNil(try XCTUnwrap(read(0, [row("past", -1)])).menuTitle)
    let title = try XCTUnwrap(read(1, nil)?.menuTitle)
    XCTAssertEqual(title, tr("你有 1 次免费额度重置机会", "1 free quota reset available"))
    XCTAssertNil(read(1, nil, "other"))
  }
  func testUseServerCountWithoutDoubleDeductingExpiredCredits() throws {
    let rows = [row("past", -1), row("live", 60)]
    let current = try XCTUnwrap(read(1, rows))
    XCTAssertEqual(current.count, 1)
    XCTAssertEqual(current.earliest, now.addingTimeInterval(60))
    XCTAssertNil(read(2, rows))
    XCTAssertNil(read(1, []))
    XCTAssertNil(read(1, [row("a", 60), row("b", 120)]))
    XCTAssertNil(read(1, [row("a", 60), row("a", 120)]))
    XCTAssertNil(try XCTUnwrap(read(0, rows)).menuTitle)
    XCTAssertEqual(read(12, nil)?.menuTitle, tr("你有 12 次免费额度重置机会", "12 free quota resets available"))
  }
  func testMissingAndPartialResetDetails() throws {
    XCTAssertNil(read(-1, nil))
    XCTAssertEqual(read(0, [])?.count, 0)
    XCTAssertEqual(read(4, nil)?.count, 4)
    XCTAssertNil(read(4, nil)?.earliest)
    let c = try XCTUnwrap(read(4, [row("a", 900)]))
    XCTAssertTrue(c.partial)
    XCTAssertEqual(c.count, 4)
    XCTAssertEqual(c.earliest, now.addingTimeInterval(900))
    XCTAssertNil(
      ResetCredits(
        decode(["accountId": "a", "rateLimits": ["resetsAt": 1_800_000_100]]), owner: owner,
        userID: "u",
        now: now))
  }
  func testNoResetLeakAcrossOwnersOrProviders() {
    XCTAssertNil(read(1, nil, "v"))
    XCTAssertNil(read(1, nil, "u", "b"))
    let file = URL(fileURLWithPath: "/tmp/file")
    XCTAssertNil(
      Record(id: "a", url: file, source: .external("DeepSeek"), owner: owner).resetOwner)
    XCTAssertNil(Record(id: "a", url: file, source: .openAI).resetOwner)
    XCTAssertNotNil(Record(id: "a", url: file, source: .openAI, owner: owner).resetOwner)
  }
}

extension ResetCreditsTests {
  // A local stdio double records only synthetic protocol requests, never a real account.
  func testReadOnlyProtocolAndSignInGuards() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cli = dir.appendingPathComponent("codex")
    let calls = dir.appendingPathComponent("codex.calls")
    for (type, user, account, expected) in [
      ("apiKey", "u", "a", false), ("chatgpt", "v", "a", false),
      ("chatgpt", "u", "b", false), ("chatgpt", "u", "a", true),
    ] {
      let script = """
        #!/bin/sh
        receive() { read -r line || exit 0; echo "$line" >> "$0.calls"; }
        : > "$0.calls"
        receive
        echo '{"id":1,"result":{}}'
        receive
        receive
        echo '{"id":2,"result":{"account":{"type":"\(type)","email":"ignored"},"userId":"\(user)"}}'
        receive
        echo '{"id":3,"result":{"accountId":"\(account)","rateLimitResetCredits":{"availableCount":1}}}'
        """
      try script.write(to: cli, atomically: true, encoding: .utf8)
      try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
      if expected {
        try? FileManager.default.removeItem(at:calls)
        XCTAssertNil(ResetReader.read(executable:cli,owner:owner,cancelled:{ true }))
        XCTAssertFalse(FileManager.default.fileExists(atPath:calls.path))
        XCTAssertNil(ResetReader.read(executable: cli, owner: owner, cancelled: {
          (try? String(contentsOf: calls, encoding: .utf8).contains("account/read")) == true
        }))
        let sent = try String(contentsOf:calls,encoding:.utf8)
        XCTAssertTrue(sent.contains("account/read"))
        XCTAssertFalse(sent.contains("account/rateLimits/read"))
      }
      let value = ResetReader.read(executable: cli, owner: owner)
      XCTAssertEqual(value?.count, expected ? 1 : nil)
      let lines = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n")
      let requests = try lines.map {
        try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
      }
      var methods = ["initialize", "initialized", "account/read"]
      if type == "chatgpt", user == "u" { methods.append("account/rateLimits/read") }
      XCTAssertEqual(requests.compactMap { $0?["method"] as? String }, methods)
      XCTAssertEqual(
        (requests.last(where: { $0?["method"] as? String == "account/read" })??["params"]
          as? [String: Bool]), ["refreshToken": false])
    }
  }
}

extension ResetCreditsTests {
  func testSilentProcessCancellation() throws {
    let cli = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: cli) }
    try "#!/bin/sh\nread -r line\nread -r line\n".write(to: cli, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
    let start = ProcessInfo.processInfo.systemUptime
    XCTAssertNil(ResetReader.read(executable: cli, owner: owner) {
      ProcessInfo.processInfo.systemUptime - start > 0.15
    })
    XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 2)
  }

  func testStartupAndMenuChecks() {
    var checks = ResetChecks(enabled: true)
    XCTAssertFalse(checks.begin(nil, menu: false))
    XCTAssertTrue(checks.begin(owner, menu: false))
    XCTAssertFalse(checks.begin(owner, menu: true))
    XCTAssertNil(checks.finish(read(0, []), now: now))
    XCTAssertEqual(checks.snapshot(at: now)?.count, 0)
    for i in 1...10 {
      XCTAssertFalse(checks.begin(owner, menu: true, now: now.addingTimeInterval(Double(i))))
      XCTAssertFalse(checks.loading)
    }
    XCTAssertFalse(checks.begin(owner, menu: false))
    XCTAssertFalse(checks.begin(owner, menu: true, now: now.addingTimeInterval(299)))
    XCTAssertTrue(checks.begin(owner, menu: true, now: now.addingTimeInterval(300)))
    XCTAssertNil(checks.finish(read(2, [row("a", 90), row("b", 120)]), now: now))
    XCTAssertEqual(checks.snapshot(at: now)?.count, 2)
    var clicked = checks
    clicked.invalidate()
    XCTAssertTrue(clicked.begin(owner, menu: true, now: now))
    XCTAssertNil(checks.snapshot(at: now.addingTimeInterval(90)))
    XCTAssertFalse(checks.begin(owner, menu: true, now: now.addingTimeInterval(89)))
    XCTAssertTrue(checks.begin(owner, menu: true, now: now.addingTimeInterval(90)))
    XCTAssertNil(checks.finish(nil, now: now))
    XCTAssertNil(checks.snapshot(at: now))
    XCTAssertFalse(checks.begin(owner, menu: false))
    XCTAssertFalse(checks.begin(owner, menu: true, now: now.addingTimeInterval(29)))
    XCTAssertTrue(checks.begin(owner, menu: true, now: now.addingTimeInterval(30)))
  }

  func testResetCheckIsolationAndOptOut() {
    var disabled = ResetChecks(enabled: false)
    XCTAssertFalse(disabled.begin(owner, menu: false))
    XCTAssertFalse(disabled.begin(owner, menu: true))
    var checks = ResetChecks(enabled: true)
    let other = Owner("b", "u")!
    XCTAssertTrue(checks.begin(owner, menu: true))
    XCTAssertFalse(checks.begin(other, menu: false))
    XCTAssertFalse(checks.begin(other, menu: true))
    XCTAssertEqual(checks.finish(read(1, nil), now: now), other)
    XCTAssertNil(checks.snapshot(at: now))
    let reply = decode(["accountId": "b", "rateLimitResetCredits": ["availableCount": 3]])
    let credits = ResetCredits(reply, owner: other, userID: "u", now: now)
    XCTAssertNil(checks.finish(credits, now: now))
    XCTAssertEqual(checks.snapshot(at: now)?.count, 3)
    XCTAssertNil(checks.snapshot(at: now.addingTimeInterval(300)))
    XCTAssertTrue(checks.begin(owner, menu: true))
    XCTAssertNil(checks.snapshot(at: now))
  }
}
