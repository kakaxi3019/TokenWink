import Foundation
import SQLite3

// Ephemeral identity for matching quota snapshots. Never printed or persisted.
package struct Owner: Equatable {
  private let account, user: String
  func matches(user: String) -> Bool { self.user == user }
  init?(_ account: String?, _ user: String?) {
    guard let account, let user, !account.isEmpty, !user.isEmpty else { return nil }
    self.account = account
    self.user = user
  }
}

package struct Record: Equatable {
  package let id: String, url: URL
  package var source: Source = .unknown
  package var isAgent = false
  package var parentID: String?
  package var isAttached: Bool { parentID != nil }
  var owner: Owner?
  package var resetOwner: Owner? { source == .openAI ? owner : nil }
  package var settings: SessionSettings?

  // Never borrow a newer quota from another chat to enable pricing.
  package func canEstimate(_ usage: Usage?, at now: Date) -> Bool {
    source == .openAI && owner != nil && usage?.source == .openAI
      && usage?.quota?.supportsEstimate(at: now) == true
  }

  // A third-party route can reuse an OpenAI model name. Do not enable plan
  // lookups over contrary evidence from either the index or the log.
  package func resolvingSource(_ hint: Source?) -> Self {
    let hint = hint ?? .unknown
    if case .external = source, hint == .openAI || hint == .unknown { return self }
    var resolved = self
    if source != hint { resolved.settings = nil }
    resolved.source = hint
    return resolved
  }
}
package final class Catalog {
  private let home: URL
  private(set) var historyDatabase: URL?
  private var previous = Date.distantPast, cachedID: String?
  package private(set) var recent = [Record](), titles = [String: String]()
  private var current: Record?
  var currentHistoryID: String? { current?.id }
  private(set) var busy = false
  private var lockAttempts = 0
  private var retryAt = Date.distantPast
  private var fallbackAt = Date.distantPast
  private var waitingForWAL: (file: URL, modified: Date?)?
  private var fallbackDates = [Date?]()
  package var waitingForIndex: Bool { busy && current == nil && lockAttempts < 3 }
  package private(set) var milestones: Milestones?
  private var statsID: String?
  private var statsDate = Date.distantPast
  private var titleIDs = Set<String>()
  private var indexDate: Date?
  package init(home: URL) { self.home = home }
  // Resolve at click time. A menu item may have been built with the previous
  // chat while the strip was hidden, or before a window switch was observed.
  package func exportRecord(pinned: String?, route: () -> String?) -> Record? {
    guard let target = pinned ?? route(),
      let record = lookup(target, refreshRecent: true), record.id == target, !busy,
      pinned != nil || route() == target else { return nil }
    return record
  }

  package func lookup(_ id: String?, now: Date = Date(), refreshRecent: Bool = false) -> Record? {
    if cachedID != id {
      lockAttempts = 0
      fallbackAt = .distantPast
    } else if busy {
      if now < retryAt { return current }
    } else if !refreshRecent && now.timeIntervalSince(previous) < (current == nil && id != nil ? 0.5 : 10) {
      return current
    }
    previous = now
    cachedID = id
    let index = home.appendingPathComponent("session_index.jsonl")
    let stamp = modified(index)
    let files = (try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []
    let dbName = files.filter {
      $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") && Int($0.dropFirst(6).dropLast(7)) != nil
    }.max { $0.localizedStandardCompare($1) == .orderedAscending }
    // A cleanly closed WAL database may have no sidecar. Do not keep opening
    // that same file, or walk the entire session tree at every refresh.
    let database = dbName.map { home.appendingPathComponent($0) }
    let hasWAL = dbName.map { files.contains($0 + "-wal") } ?? false
    if let pending = waitingForWAL,
      hasWAL || pending.file != database || pending.modified != database.flatMap(modified)
    {
      waitingForWAL = nil
      fallbackAt = .distantPast
    }
    var scanned = false
    busy = false
    if let database, waitingForWAL == nil,
      let list = query(database, hasWAL: hasWAL, id: id, now: now)
    {
      historyDatabase = database
      recent = list
      lockAttempts = 0
      fallbackAt = .distantPast
    } else if busy {
      if lockAttempts == 0 { fallbackAt = .distantPast }
      lockAttempts = min(6, lockAttempts + 1)
      retryAt = now.addingTimeInterval(min(10, 0.5 * Double(1 << (lockAttempts - 1))))
      // Only walk the tree for an uncached chat after sustained contention.
      if let id, lockAttempts >= 3, now >= fallbackAt, !recent.contains(where: { $0.id == id }) {
        fallbackAt = now.addingTimeInterval(30)
        if let hit = fallback(id, now: now).first(where: { $0.id == id }) {
          recent = [hit] + recent.prefix(12)
        }
      }
      if current?.id != id {
        statsID = nil
        milestones = nil
      }
    } else {
      // Only reuse a log-only result after checking for a recovered index.
      // Structural events and explicit verification must still see old folders.
      if !refreshRecent, lockAttempts == 0, now < fallbackAt, stamp == indexDate,
        folderDates(now) == fallbackDates,
        current.map({ FileManager.default.fileExists(atPath: $0.url.path) }) ?? true
      {
        return current
      }
      milestones = nil
      statsID = nil
      lockAttempts = 0
      historyDatabase = nil
      recent = fallback(id, now: now)
      scanned = true
    }
    current = recent.first { $0.id == id }
    if scanned {
      fallbackDates = folderDates(now)
      if current == nil, id != nil {
        // Retry a first miss promptly in case the log arrived during the scan.
        let retry = waitingForWAL == nil ? 10.0 : 5.0
        fallbackAt = now.addingTimeInterval(fallbackAt == .distantPast ? 0.5 : retry)
      } else {
        fallbackAt = now.addingTimeInterval(waitingForWAL == nil ? 30 : 120)
      }
    }
    if current == nil {
      statsID = nil
      milestones = nil
    }
    let ids = Set(recent.map(\.id))
    if ids == titleIDs && stamp == indexDate { return current }
    titles = [:]
    titleIDs = ids
    indexDate = stamp
    // Titles are optional. Seek backwards and stop as soon as all menu entries are known.
    guard !ids.isEmpty, let file = try? FileHandle(forReadingFrom: index) else { return current }
    defer { try? file.close() }
    var end = (try? file.seekToEnd()) ?? 0
    var carry = Data()
    while end > 0 && titles.count < ids.count {
      let count = Int(min(65536, end))
      end -= UInt64(count)
      guard (try? file.seek(toOffset: end)) != nil,
        var block = try? file.read(upToCount: count), block.count == count
      else { break }
      block.append(carry)
      var rows = block.logLines()
      if end > 0 { carry = Data(rows.removeFirst().prefix(65536)) }
      for row in rows.reversed() {
        if let d = try? JSONSerialization.jsonObject(with: row) as? [String: Any],
          let key = d["id"] as? String, ids.contains(key), titles[key] == nil,
          let name = d["thread_name"] as? String
        {
          titles[key] = String(name.prefix(28))
          if titles.count == ids.count { break }
        }
      }
    }
    return current
  }
  private func modified(_ url: URL) -> Date? {
    try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
  }

  // A chat started on a previous date can roll into a new segment today.
  private func folderDates(_ now: Date) -> [Date?] {
    let calendar = Calendar(identifier: .gregorian)
    let day = String(format: "sessions/%04d/%02d/%02d", calendar.component(.year, from: now),
      calendar.component(.month, from: now), calendar.component(.day, from: now))
    return [modified(home.appendingPathComponent("sessions")), modified(home.appendingPathComponent(day)),
      current.flatMap { modified($0.url.deletingLastPathComponent()) }]
  }

  // Check SQLite header bytes 18/19 via its own file handle. Opening and
  // closing a separate descriptor can release another connection's POSIX locks.
  func usesWAL(_ db: OpaquePointer?) -> Bool {
    var file: UnsafeMutablePointer<sqlite3_file>?
    var mode: UInt16 = 0
    guard sqlite3_file_control(db, nil, SQLITE_FCNTL_FILE_POINTER, &file) == SQLITE_OK,
      let file, let read = file.pointee.pMethods?.pointee.xRead,
      read(file, &mode, 2, 18) == SQLITE_OK
    else { return false }
    return mode == 0x0202
  }

  private func query(_ url: URL, hasWAL: Bool, id: String?, now: Date) -> [Record]? {
    var db: OpaquePointer?
    var q: OpaquePointer?
    defer {
      sqlite3_finalize(q)
      sqlite3_close(db)
    }
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
    if !hasWAL && usesWAL(db) {
      waitingForWAL = (url, modified(url))
      return nil
    }
    sqlite3_busy_timeout(db, 80)
    defer {
      let code = sqlite3_errcode(db) & 255
      busy = code == SQLITE_BUSY || code == SQLITE_LOCKED
    }
    // Read the schema once before probing optional columns.
    guard sqlite3_exec(db, "SELECT 1 FROM threads LIMIT 0", nil, nil, nil) == SQLITE_OK else {
      return nil
    }
    func hasColumn(_ name: String) -> Bool {
      sqlite3_table_column_metadata(db, nil, "threads", name, nil, nil, nil, nil, nil) == SQLITE_OK
    }
    let columns = [
      "model_provider", "model", "reasoning_effort", "cwd", "creator_account_id", "creator_user_id",
    ].map { hasColumn($0) ? $0 : "NULL" }.joined(separator: ",")
    // Exclude helpers before limiting recent chats. An explicitly opened helper
    // can still show its own usage, but never adds another running conversation.
    var checks = [String]()
    if hasColumn("thread_source") {
      checks.append("thread_source IN ('subagent','guardian_review')")
    }
    if hasColumn("source") {
      checks.append(#"source LIKE '%"subagent"%' OR source='subagent'"#)
    }
    let agent = checks.isEmpty ? "NULL" : "COALESCE((" + checks.joined(separator: " OR ") + "),0)"
    let filter = checks.isEmpty ? "" : "AND NOT (\(agent))"
    let limit = checks.isEmpty ? "" : "LIMIT 64"
    let attached = hasColumn("attached_thread_parent_id")
      ? "NULLIF(attached_thread_parent_id, '')" : "NULL"
    let sql = """
      SELECT id,rollout_path,\(columns),\(agent),\(attached),updated_at FROM threads WHERE archived=0 AND id=?1
      UNION ALL SELECT * FROM (SELECT id,rollout_path,\(columns),0,\(attached),updated_at FROM threads
      WHERE archived=0 AND id<>?1 \(filter) ORDER BY updated_at DESC \(limit))
      """
    guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK,
      sqlite3_bind_text(q, 1, id ?? "", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        == SQLITE_OK
    else { return nil }
    var list = [Record]()
    let root = home.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
    let cutoff = Int64(now.timeIntervalSince1970 - TurnClock.freshness)
    var ordinary = 0
    while true {
      let result = sqlite3_step(q)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else { return nil }
      // Keep the usual budget on quiet machines. A burst of side chats
      // must not displace recently updated work beyond the first twelve.
      if list.count >= (list.first?.id == id ? 13 : 12), ordinary >= 5,
        sqlite3_column_int64(q, 10) < cutoff { break }
      guard let i = sqlite3_column_text(q, 0), let p = sqlite3_column_text(q, 1) else { continue }
      let u = URL(fileURLWithPath: String(cString: p)).standardizedFileURL.resolvingSymlinksInPath()
      guard u.path.hasPrefix(root), u.pathExtension == "jsonl",
        FileManager.default.fileExists(atPath: u.path)
      else { continue }
      let key = String(cString: i)
      let isAgent = checks.isEmpty ? History.isAgent(u) : sqlite3_column_int(q, 8) != 0
      if isAgent && key != id { continue }
      let source = Source(
        provider: sqlite3_column_text(q, 2).map { String(cString: $0) },
        model: sqlite3_column_text(q, 3).map { String(cString: $0) })
      let settings = SessionSettings(
        model: sqlite3_column_text(q, 3).map { String(cString: $0) },
        effort: sqlite3_column_text(q, 4).map { String(cString: $0) },
        cwd: sqlite3_column_text(q, 5).map { String(cString: $0) })
      let owner =
        source == .openAI
        ? Owner(
          sqlite3_column_text(q, 6).map { String(cString: $0) },
          sqlite3_column_text(q, 7).map { String(cString: $0) }) : nil
      list.append(
        Record(id: key, url: u, source: source, isAgent: isAgent,
          parentID: isAgent ? nil : sqlite3_column_text(q, 9).map { String(cString: $0) },
          owner: owner, settings: settings))
      if !isAgent && sqlite3_column_type(q, 9) == SQLITE_NULL { ordinary += 1 }
      if list.count >= 65 { break }
    }
    if let id, list.contains(where: { $0.id == id }) {
      if current?.owner != list.first(where: { $0.id == id })?.owner || id != statsID
        || now.timeIntervalSince(statsDate) >= 300
        || !Calendar.current.isDate(now, inSameDayAs: statsDate)
      {
        statsID = id
        statsDate = now
        milestones = Milestones.read(db, current: id, now: now)
      }
    }
    return list
  }
  private func fallback(_ id: String?, now: Date) -> [Record] {
    let keys: [URLResourceKey] = [
      .contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey,
    ]
    guard
      let e = FileManager.default.enumerator(
        at: home.appendingPathComponent("sessions"), includingPropertiesForKeys: keys)
    else { return [] }
    var latest = [String: (URL, Date)]()
    for case let u as URL in e
    where u.pathExtension == "jsonl" && u.lastPathComponent.hasPrefix("rollout-") {
      let key = String(u.lastPathComponent.dropFirst(28).prefix(36))
      guard UUID(uuidString: key) != nil, let v = try? u.resourceValues(forKeys: Set(keys)),
        v.isRegularFile == true, v.isSymbolicLink == false, let d = v.contentModificationDate,
        d > (latest[key]?.1 ?? .distantPast)
      else { continue }
      latest[key] = (u, d)
    }
    var list = [Record]()
    for (key, entry) in latest.sorted(by: { $0.value.1 > $1.value.1 }) {
      if list.count >= 12 && key != id &&
        (list.count >= 64 || now.timeIntervalSince(entry.1) > TurnClock.freshness) { continue }
      let info = History.chatInfo(entry.0)
      if !info.agent || key == id {
        list.append(Record(id: key, url: entry.0, isAgent: info.agent, parentID: info.parent))
      }
    }
    return list
  }
}
