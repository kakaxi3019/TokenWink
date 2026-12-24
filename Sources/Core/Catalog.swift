import Foundation
import SQLite3

package struct Record: Equatable {
  package let id: String, url: URL
  package var source: Source = .unknown
  package var settings: SessionSettings?
}
package final class Catalog {
  private let home: URL
  private var previous = Date.distantPast, cachedID: String?
  package private(set) var recent = [Record](), titles = [String: String]()
  private var current: Record?
  package private(set) var milestones: Milestones?
  private var statsID: String?
  private var statsDate = Date.distantPast
  private var titleIDs = Set<String>()
  private var indexDate: Date?
  package init(home: URL) { self.home = home }
  package func lookup(_ id: String?, now: Date = Date()) -> Record? {
    guard
      cachedID != id || now.timeIntervalSince(previous) >= (current == nil && id != nil ? 0.5 : 10)
    else { return current }
    previous = now
    cachedID = id
    let dbName = ((try? FileManager.default.contentsOfDirectory(atPath: home.path)) ?? []).filter {
      $0.hasPrefix("state_") && $0.hasSuffix(".sqlite") && Int($0.dropFirst(6).dropLast(7)) != nil
    }.max { $0.localizedStandardCompare($1) == .orderedAscending }
    if let name = dbName, let list = query(home.appendingPathComponent(name), id: id, now: now) {
      recent = list
    } else {
      milestones = nil
      statsID = nil
      recent = fallback(id)
    }
    current = recent.first { $0.id == id }
    if current == nil {
      statsID = nil
      milestones = nil
    }
    let ids = Set(recent.map(\.id))
    let index = home.appendingPathComponent("session_index.jsonl")
    let stamp = try? index.resourceValues(forKeys: [.contentModificationDateKey])
      .contentModificationDate
    if ids == titleIDs && stamp == indexDate { return current }
    titles = [:]
    if let data = try? Data(contentsOf: index) {
      titleIDs = ids
      indexDate = stamp
      for row in data.logLines().reversed() {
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
  private func query(_ url: URL, id: String?, now: Date) -> [Record]? {
    var db: OpaquePointer?
    var q: OpaquePointer?
    defer {
      sqlite3_finalize(q)
      sqlite3_close(db)
    }
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
    let columns = ["model_provider", "model", "reasoning_effort", "cwd"].map { name in
      sqlite3_table_column_metadata(db, nil, "threads", name, nil, nil, nil, nil, nil) == SQLITE_OK
        ? name : "NULL"
    }.joined(separator: ",")
    let sql = """
      SELECT id,rollout_path,\(columns) FROM threads WHERE archived=0 AND id=?1
      UNION ALL SELECT * FROM (SELECT id,rollout_path,\(columns) FROM threads
      WHERE archived=0 AND id<>?1 ORDER BY updated_at DESC LIMIT 12)
      """
    guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK,
      sqlite3_bind_text(q, 1, id ?? "", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        == SQLITE_OK
    else { return nil }
    var list = [Record]()
    let root = home.appendingPathComponent("sessions").resolvingSymlinksInPath().path + "/"
    while true {
      let result = sqlite3_step(q)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else { return nil }
      guard let i = sqlite3_column_text(q, 0), let p = sqlite3_column_text(q, 1) else { continue }
      let u = URL(fileURLWithPath: String(cString: p)).standardizedFileURL.resolvingSymlinksInPath()
      guard u.path.hasPrefix(root), u.pathExtension == "jsonl",
        FileManager.default.fileExists(atPath: u.path)
      else { continue }
      let source = Source(
        provider: sqlite3_column_text(q, 2).map { String(cString: $0) },
        model: sqlite3_column_text(q, 3).map { String(cString: $0) })
      let settings = SessionSettings(
        model: sqlite3_column_text(q, 3).map { String(cString: $0) },
        effort: sqlite3_column_text(q, 4).map { String(cString: $0) },
        cwd: sqlite3_column_text(q, 5).map { String(cString: $0) })
      list.append(Record(id: String(cString: i), url: u, source: source, settings: settings))
    }
    if let id, list.contains(where: { $0.id == id }) {
      if id != statsID || now.timeIntervalSince(statsDate) >= 300
        || !Calendar.current.isDate(now, inSameDayAs: statsDate)
      {
        statsID = id
        statsDate = now
        milestones = Milestones.read(db, current: id, now: now)
      }
    }
    return list
  }
  private func fallback(_ id: String?) -> [Record] {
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
    return latest.sorted { $0.value.1 > $1.value.1 }.enumerated().compactMap { n, p in
      n < 12 || p.key == id ? Record(id: p.key, url: p.value.0) : nil
    }
  }
}
