import SQLite3
import XCTest

@testable import Core

final class CoreTests: XCTestCase {
  let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  var log: URL { dir.appendingPathComponent("events") }
  let id = "12345678-1234-1234-1234-123456789abc"
  override func setUpWithError() throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
  }
  override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }
  func event(_ input: Int = 12) -> Data {
    Data(
      """
      {"payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(input),"output_tokens":2,"cached_input_tokens":9},"last_token_usage":{"input_tokens":2,"output_tokens":1,"cached_input_tokens":1,"total_tokens":3},"model_context_window":12}}}

      """.utf8)
  }
  func append(_ d: Data) throws {
    let f = try FileHandle(forWritingTo: log)
    defer { try? f.close() }
    try f.seekToEnd()
    try f.write(contentsOf: d)
  }
  func testMetrics() throws {
    let u = try XCTUnwrap(Usage(event()))
    XCTAssertEqual(u.total.missed, 3)
    XCTAssertEqual(u.total.rate, "75.0%")
    XCTAssertEqual(u.last?.output, 1)
    XCTAssertEqual(u.context?.remaining, 9)
    XCTAssertEqual(ContextUsage(used: 20, limit: 10).remainingPercent, 0)
    XCTAssertNil(Usage(event(2)))
    XCTAssertEqual(
      Counts(["input_tokens": 0, "output_tokens": 0, "cached_input_tokens": 0])?.rate, "—")
  }
  func testEveryChunkBoundary() throws {
    try (event() + event(24) + Data("invalid\n".utf8)).write(to: log)
    for n in 1...280 {
      XCTAssertEqual(UsageReader(chunk: n).read(log)?.total.input, 24, "chunk \(n)")
    }
  }
  func testPartialLineAndIdleRead() throws {
    let r = UsageReader()
    try event().write(to: log)
    XCTAssertEqual(r.read(log)?.total.input, 12)
    let count = r.bytesRead
    for _ in 0..<100 { XCTAssertEqual(r.read(log)?.total.input, 12) }
    XCTAssertEqual(count, r.bytesRead)
    try append(event(20).prefix(120))
    XCTAssertEqual(r.read(log)?.total.input, 12)
    try append(event(20).dropFirst(120))
    XCTAssertEqual(r.read(log)?.total.input, 20)
    try append(Data("noise\n".utf8))
    XCTAssertEqual(r.read(log)?.total.input, 20)
  }
  func testReplacementAndTruncation() throws {
    let r = UsageReader()
    try event().write(to: log)
    XCTAssertNotNil(r.read(log))
    try Data(repeating: 65, count: 1_000_000).write(to: log, options: .atomic)
    XCTAssertNil(r.read(log))
    try event(45).write(to: log)
    XCTAssertEqual(r.read(log)?.total.input, 45)
    try FileManager.default.removeItem(at: log)
    XCTAssertNil(r.read(log))
  }
  func testRouteSwitch() throws {
    let r = Routes()
    let start = "received browser sidebar owner sync ownerRoutePath="
    try Data((start + "/local/" + id).utf8).write(to: log)
    r.consume(log)
    XCTAssertNil(r.selected)
    try append(Data(" windowId=1\n".utf8))
    r.consume(log)
    XCTAssertEqual(r.selected, id)
    try append(Data((start + "/other\n").utf8))
    r.consume(log)
    XCTAssertNil(r.selected)
  }
  func testRouteRecoveryAcrossGapsAndReplacement() throws {
    let r = Routes()
    for day in ["2025/12/30", "2025/12/31", "2026/01/03", "2026/01/09"] {
      try FileManager.default.createDirectory(at: dir.appendingPathComponent(day), withIntermediateDirectories: true)
    }
    XCTAssertEqual(r.olderDays(root: dir, since: "2025/12/31", before: "2026/01/09"),
      ["2026/01/03", "2025/12/31"])
    for key in [id, UUID().uuidString] {
      let line = "received browser sidebar owner sync ownerRoutePath=/local/\(key) windowId=1\n"
      try Data(line.utf8).write(to: log, options: .atomic)
      XCTAssertTrue(r.consume(log))
      XCTAssertEqual(r.selected, key)
    }
    try FileManager.default.removeItem(at: log)
    XCTAssertFalse(r.consume(log))
    XCTAssertNil(r.selected)
  }

  func testOlderRouteAndRotationTail() throws {
    let marker = "received browser sidebar owner sync ownerRoutePath=/local/"
    let files = (0..<4).map { dir.appendingPathComponent("test\($0).log") }
    for file in files { try Data("other\n".utf8).write(to: file) }
    try Data((marker + id + "\n").utf8).write(to: files[0])
    let routes = Routes()
    XCTAssertTrue(routes.bootstrap(files))
    XCTAssertEqual(routes.selected, id)
    let second = UUID().uuidString
    let stream = try FileHandle(forWritingTo: files[3])
    try stream.seekToEnd()
    try stream.write(contentsOf: Data((marker + second + "\n").utf8))
    try stream.close()
    try Data("other\n".utf8).write(to: log)
    routes.rotate(to: log)
    XCTAssertEqual(routes.selected, second)
    XCTAssertEqual(routes.file, log)
  }

  func testBusyIndexWaitsAndFallsBackWithoutStaleOwner() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("rollout-2026-01-01T00-00-00-\(id).jsonl")
    try event().write(to: file)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
    let sql = "CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER); BEGIN EXCLUSIVE"
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    let catalog = Catalog(home: dir), now = Date()
    for offset in [0.0, 0.5, 0.7, 1.49] {
      XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(offset)))
      XCTAssertTrue(catalog.waitingForIndex)
    }
    let fallback = try XCTUnwrap(catalog.lookup(id, now: now.addingTimeInterval(1.5)))
    XCTAssertEqual(fallback.url.lastPathComponent, file.lastPathComponent)
    XCTAssertNil(fallback.resetOwner)
    XCTAssertFalse(catalog.waitingForIndex)
    XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    XCTAssertNil(catalog.lookup(id, now: now.addingTimeInterval(4)))
    XCTAssertFalse(catalog.waitingForIndex)
  }

  func testStandardAndOverflowScopes() {
    XCTAssertEqual(Metric.standard, [.input, .output, .rate, .contextPercent])
    XCTAssertEqual(Metric.resolved(Metric.legacyStandard), Metric.legacyStandard)
    XCTAssertEqual(Metric.allCases.filter { $0.needsCardExtra(mode: "turn") }, [.input])
    XCTAssertTrue(Metric.rate.needsCardExtra(mode: "session"))
    XCTAssertTrue(Metric.apiValue.needsCardExtra(mode: "last"))
    XCTAssertFalse(Metric.contextPercent.needsCardExtra(mode: "last"))
  }

  func testCatalogFallback() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let u = folder.appendingPathComponent(
      "rollout-2026-01-01T00-00-00-" + id + "_" + UUID().uuidString + ".jsonl")
    try event().write(to: u)
    XCTAssertEqual(Catalog(home: dir).lookup(id)?.id, id)
  }
  func testIndexedLookupAndPathBoundary() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let u = folder.appendingPathComponent("indexed.jsonl")
    try event().write(to: u)
    let other = dir.appendingPathComponent("outside.jsonl")
    try event().write(to: other)
    var db: OpaquePointer?
    defer { sqlite3_close(db) }
    XCTAssertEqual(sqlite3_open(dir.appendingPathComponent("state_12.sqlite").path, &db), SQLITE_OK)
    let sql = """
      CREATE TABLE threads(id TEXT,rollout_path TEXT,archived INTEGER,updated_at INTEGER);
      INSERT INTO threads VALUES ('\(id)','\(u.path)',0,0),('bad','\(other.path)',0,2);
      """
    XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
    let catalog = Catalog(home: dir)
    XCTAssertEqual(catalog.lookup(id)?.url.lastPathComponent, "indexed.jsonl")
    XCTAssertEqual(sqlite3_exec(db, "BEGIN EXCLUSIVE", nil, nil, nil), SQLITE_OK)
    let later = Date().addingTimeInterval(12)
    XCTAssertEqual(catalog.lookup(id, now: later)?.url, u)
    XCTAssertNil(catalog.lookup("bad", now: later))
    XCTAssertNil(catalog.milestones)
    XCTAssertEqual(sqlite3_exec(db, "ROLLBACK", nil, nil, nil), SQLITE_OK)
    XCTAssertEqual(catalog.lookup(id, now: later)?.url, u)
    XCTAssertNil(catalog.lookup("bad"))
  }
}

extension CoreTests {
  func testColdReadSkipsLargeHistoryAndAppendOnlyReadsDelta() throws {
    let reader = UsageReader()
    let history = Data(repeating: 65, count: 8 * 1024 * 1024)
    try (history + Data([10]) + event() + startEvent + event()).write(to: log)
    XCTAssertEqual(reader.read(log)?.total.input, 12)
    XCTAssertEqual(reader.bytesRead, 32768)
    let next = event(33)
    try append(next)
    XCTAssertEqual(reader.read(log)?.total.input, 33)
    XCTAssertEqual(reader.bytesRead, 32768 + next.count)
  }
  func testMalformedEventDoesNotReplaceLatestGoodSample() throws {
    let reader = UsageReader()
    try (event(44) + Data("{\"payload\":{\"type\":\"token_count\",\"info\":null}}\n".utf8)).write(
      to: log)
    XCTAssertEqual(reader.read(log)?.total.input, 44)
  }
}

extension CoreTests {
  func testMissingCatalogEntryRetriesOnNextTick() throws {
    let folder = dir.appendingPathComponent("sessions")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let catalog = Catalog(home: dir)
    let now = Date()
    XCTAssertNil(catalog.lookup(id, now: now))
    let u = folder.appendingPathComponent("rollout-2026-01-01T00-00-00-" + id + ".jsonl")
    try event().write(to: u)
    XCTAssertEqual(
      catalog.lookup(id, now: now.addingTimeInterval(0.8))?.url.resolvingSymlinksInPath(),
      u.resolvingSymlinksInPath())
  }
}
