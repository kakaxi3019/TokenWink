import Foundation
import SQLite3

// Only aggregate columns leave SQLite. Older databases without identity fields
// cannot safely group conversations, so they get session-only milestones.
package struct Milestones: Equatable {
  package let conversations, creationDays, consecutiveDays, anniversary, otherPeak: Int

  static func read(_ db: OpaquePointer?, current: String, now: Date) -> Self? {
    let sql = """
      SELECT min(t.created_at), count(*), max(CASE WHEN t.id != ?1 THEN t.tokens_used ELSE 0 END)
      FROM threads AS t JOIN threads AS active ON active.id = ?1
        AND t.creator_account_id = active.creator_account_id
        AND t.creator_user_id = active.creator_user_id
      WHERE active.creator_account_id != '' AND active.creator_user_id != ''
        AND active.thread_source = 'user' AND active.attached_thread_parent_id IS NULL
        AND t.thread_source = 'user' AND t.attached_thread_parent_id IS NULL
        AND t.tokens_used > 0 AND t.created_at > 0 AND t.created_at <= ?2
      GROUP BY date(t.created_at, 'unixepoch', 'localtime')
      """
    var q: OpaquePointer?
    defer { sqlite3_finalize(q) }
    guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK,
      sqlite3_bind_text(q, 1, current, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        == SQLITE_OK,
      sqlite3_bind_double(q, 2, now.timeIntervalSince1970) == SQLITE_OK
    else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    var days = Set<Date>()
    var total = 0
    var peak = 0
    while true {
      let result = sqlite3_step(q)
      if result == SQLITE_DONE { break }
      guard result == SQLITE_ROW else { return nil }
      let date = Date(timeIntervalSince1970: sqlite3_column_double(q, 0))
      days.insert(calendar.startOfDay(for: date))
      total += Int(sqlite3_column_int64(q, 1))
      peak = max(peak, Int(sqlite3_column_int64(q, 2)))
    }
    guard let first = days.min() else { return nil }
    let today = calendar.startOfDay(for: now)
    var day = today
    var streak = 0
    while days.contains(day), let previous = calendar.date(byAdding: .day, value: -1, to: day) {
      streak += 1
      day = previous
    }
    let years = calendar.component(.year, from: today) - calendar.component(.year, from: first)
    let anniversary = calendar.date(byAdding: .year, value: years, to: first) == today ? years : 0
    return Self(
      conversations: total, creationDays: days.count, consecutiveDays: streak,
      anniversary: anniversary, otherPeak: peak)
  }

  func messages(total: Int) -> [String] {
    var lines = [String]()
    if anniversary > 0 { lines.append("本地首段对话 \(anniversary) 周年，纪念这一刻") }
    if conversations >= 5, otherPeak > 0, total > otherPeak {
      lines.append("本地会话用量新高，留个纪念")
    }
    if consecutiveDays >= 3 { lines.append("连续 \(consecutiveDays) 天，新对话新灵感") }
    if conversations >= 5 { lines.append("本地 \(conversations) 段对话，灵感成集") }
    if creationDays >= 3 { lines.append("已有 \(creationDays) 天开启新对话") }
    return lines
  }
}
