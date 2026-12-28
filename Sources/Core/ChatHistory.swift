import Foundation
import SQLite3

package struct ChatProject {
  package struct Chat {
    package let id, name: String
    package let parent: String?
    let path: String
    package var nested = false
  }
  package let name: String
  package var chats: [Chat]

  // Only probe the chosen project's files, off the main thread. A cloud
  // index entry can exist long before its local rollout is downloaded.
  package func availableIDs(home: URL) -> Set<String> {
    let folder = home.appendingPathComponent("sessions").standardizedFileURL
    let root = folder.resolvingSymlinksInPath().path + "/"
    return Set(chats.compactMap { chat in
      guard chat.path.hasPrefix(folder.path + "/"), chat.path.hasSuffix(".jsonl") else { return nil }
      let file = URL(fileURLWithPath: chat.path).standardizedFileURL
      guard file.path.hasPrefix(folder.path + "/"),
        file.resolvingSymlinksInPath().path.hasPrefix(root),
        FileManager.default.isReadableFile(atPath: file.path),
        (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
      return chat.id
    })
  }
}

extension Catalog {
  // Called only on the serial session queue when More Chats opens. Never
  // hydrate UsageReaders, scan rollout bodies or replace the live selection.
  package func projects() -> [ChatProject]? {
    guard let url = historyDatabase else { return nil }
    var db: OpaquePointer?
    var q: OpaquePointer?
    defer { sqlite3_finalize(q); sqlite3_close(db) }
    guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
      FileManager.default.fileExists(atPath: url.path + "-wal") || !usesWAL(db)
    else { return nil }
    sqlite3_busy_timeout(db, 80)
    func has(_ name: String, _ table: String = "threads") -> Bool {
      sqlite3_table_column_metadata(db, nil, table, name, nil, nil, nil, nil, nil) == SQLITE_OK
    }
    func column(_ name: String) -> String { has(name) ? "t." + name : "NULL" }
    let cwd = column("cwd")
    let parent = column("attached_thread_parent_id")
    var project = column("project_id")
    if has("path", "project_roots") && has("project_id", "project_roots") {
      project = "COALESCE(\(project), (SELECT MIN(project_id) FROM project_roots WHERE path=\(cwd) HAVING count(DISTINCT project_id)=1))"
    }
    let named = has("id", "projects") && has("name", "projects")
    let join = named ? "LEFT JOIN projects p ON p.id=\(project)" : ""
    var filters = ["t.archived=0"]
    if has("thread_source") { filters.append("COALESCE(t.thread_source,'user')='user'") }
    if has("source") { filters.append(#"COALESCE(t.source,'') NOT LIKE '%subagent%'"#) }
    guard has("thread_source") || has("source") else { return nil }
    for key in ["creator_account_id","creator_user_id"] where has(key) {
      filters.append("(t.\(key) IS NULL OR t.\(key)=(SELECT \(key) FROM threads WHERE id=?1))")
    }
    let sql = """
      SELECT t.id,substr(\(column("name")),1,80),\(cwd),\(parent),
        \(named ? "p.id,p.name" : "NULL,NULL"),t.rollout_path,
        strftime('%Y-%m-%d %H:%M', t.updated_at, 'unixepoch', 'localtime')
      FROM threads t \(join) WHERE \(filters.joined(separator: " AND "))
      ORDER BY t.updated_at DESC,t.id
      """
    guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK else { return nil }
    if sqlite3_bind_parameter_count(q) > 0 {
      guard sqlite3_bind_text(q, 1, currentHistoryID ?? "", -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK else { return nil }
    }
    func field(_ index: Int32) -> String? {
      guard let text = sqlite3_column_text(q, index), text.pointee != 0 else { return nil }
      return String(cString: text)
    }
    var rows = [(key: String, label: String, chat: ChatProject.Chat)]()
    while true {
      let result = sqlite3_step(q)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else { return nil }
      guard let id = field(0), UUID(uuidString: id) != nil else { continue }
      let directory = field(2) ?? ""
      let key = field(4).map { "project:" + $0 } ?? directory
      let folder = (directory as NSString).lastPathComponent
      let label = field(5) ?? (folder.isEmpty ? tr("其他", "Other") : folder)
      let raw = titles[id] ?? field(1) ?? field(7) ?? String(id.suffix(10))
      let name = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
      rows.append((key, label, .init(id: id, name: String(name.prefix(40)), parent: field(3), path: field(6) ?? "")))
    }
    // Side chats can inherit a different cwd. Keep them with the parent
    // when available, otherwise expose them as standalone labelled entries.
    let roots = Set(rows.compactMap { $0.chat.parent == nil ? $0.chat.id : nil })
    var children = [String: [ChatProject.Chat]]()
    for row in rows {
      if let parent = row.chat.parent, roots.contains(parent) {
        var child = row.chat
        child.nested = true
        children[parent, default: []].append(child)
      }
    }
    var positions = [String: Int]()
    var groups = [ChatProject]()
    for row in rows {
      if let parent = row.chat.parent, roots.contains(parent) { continue }
      let index = positions[row.key] ?? groups.count
      if index == groups.count {
        positions[row.key] = index
        groups.append(ChatProject(name: row.label, chats: []))
      }
      groups[index].chats.append(row.chat)
      if let sides = children[row.chat.id] { groups[index].chats += sides }
    }
    return groups
  }
}
