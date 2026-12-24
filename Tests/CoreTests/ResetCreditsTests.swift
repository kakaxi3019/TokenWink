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
    XCTAssertEqual(read(1, [row("gone", 0)])?.count, 0)
    XCTAssertNil(read(1, [row("gone", -1)])?.earliest)
  }
  func testHideOnlyConfirmedEmptyBalance() throws {
    let empty = try XCTUnwrap(read(0, []))
    XCTAssertNil(empty.menuTitle)
    XCTAssertNil(try XCTUnwrap(read(1, [row("past", -1)])).menuTitle)
    let title = try XCTUnwrap(read(1, nil)?.menuTitle)
    XCTAssertEqual(title, tr("恭喜，你有 1 次免费重置机会", "1 reset in reserve"))
    XCTAssertNil(read(1, nil, "other"))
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
