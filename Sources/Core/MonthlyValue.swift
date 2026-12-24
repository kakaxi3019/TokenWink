import Foundation

package struct MonthlyValue: Equatable {
  package let plan: String
  package let amount: Double
  package let partial: Bool
  package let month: DateInterval
  package init(plan: String, amount: Double, partial: Bool, month: DateInterval) {
    self.plan = plan
    self.amount = amount
    self.partial = partial
    self.month = month
  }
  package var comparison: String {
    guard let fee = APIValue.fee(plan) else { return "" }
    let ratio = amount / fee
    if ratio >= 1 { return String(format: "%.2f 倍美区月费", ratio) }
    return ratio < 0.001 ? "不足美区月费 0.1%" : String(format: "美区月费的 %.1f%%", ratio * 100)
  }
}

// One serial background worker. Keep only accounting data, never prompts or titles.
package final class MonthlyReader {
  private struct Key: Hashable {
    let time: Date
    let total: Counts
  }
  private final class Cursor {
    var ledger = Ledger()
    var offset: UInt64 = 0
    var size: UInt64 = 0
    var inode: UInt64 = 0
    var modified = Date.distantPast
    var calls = [Key: Double]()
    var partial = false
  }
  private var files = [URL: Cursor]()
  private var period: DateInterval?
  private var plan = ""
  private let fractional = ISO8601DateFormatter()
  private let seconds = ISO8601DateFormatter()
  private let home: URL
  private let zstd: String?
  private(set) var bytesRead = 0

  package init(home: URL) {
    self.home = home
    fractional.formatOptions.insert(.withFractionalSeconds)
    zstd = ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/opt/local/bin/zstd"]
      .first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  package func read(plan: String, now: Date = Date(), calendar: Calendar = .current)
    -> MonthlyValue?
  {
    guard APIValue.fee(plan) != nil, let month = calendar.dateInterval(of: .month, for: now) else {
      return nil
    }
    if period != month || self.plan != plan {
      files.removeAll()
      period = month
      self.plan = plan
    }
    var live = Set<URL>()
    var partial = false
    let fm = FileManager.default
    for directory in ["sessions", "archived_sessions"] {
      let root = home.appendingPathComponent(directory)
      guard fm.fileExists(atPath: root.path) else { continue }
      let keys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey,
      ]
      guard
        let entries = fm.enumerator(
          at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles],
          errorHandler: { _, _ in
            partial = true
            return true
          })
      else {
        partial = true
        continue
      }
      for case let url as URL in entries
      where url.pathExtension == "jsonl" || url.lastPathComponent.hasSuffix(".jsonl.zst") {
        do {
          let info = try url.resourceValues(forKeys: Set(keys))
          guard info.isRegularFile == true, info.isSymbolicLink != true,
            let date = info.contentModificationDate, date >= month.start
          else { continue }
          let attrs = try fm.attributesOfItem(atPath: url.path)
          guard let size = attrs[.size] as? UInt64, let inode = attrs[.systemFileNumber] as? UInt64
          else {
            partial = true
            continue
          }
          let compressed = url.pathExtension == "zst"
          var cursor = files[url] ?? Cursor()
          live.insert(url)
          if cursor.inode == inode && cursor.size == size && cursor.modified == date { continue }
          if compressed || cursor.inode != inode || size <= cursor.size { cursor = Cursor() }
          files[url] = nil
          let handle = try FileHandle(forReadingFrom: url)
          defer { try? handle.close() }
          if compressed {
            guard let zstd else {
              partial = true
              continue
            }
            let proc = Process()
            let pipe = Pipe()
            proc.executableURL = URL(fileURLWithPath: zstd)
            proc.arguments = ["-dcq"]
            proc.standardInput = handle
            proc.standardOutput = pipe
            proc.standardError = FileHandle.nullDevice
            try proc.run()
            do {
              defer {
                try? pipe.fileHandleForReading.close()
                proc.waitUntilExit()
              }
              try scan(pipe.fileHandleForReading, cursor, month, limit: nil)
            }
            guard proc.terminationStatus == 0 else {
              partial = true
              continue
            }
            cursor.offset = size
          } else {
            try handle.seek(toOffset: cursor.offset)
            try scan(handle, cursor, month, limit: size - cursor.offset)
          }
          cursor.size = size
          cursor.inode = inode
          cursor.modified = date
          files[url] = cursor
        } catch {
          files[url] = nil
          partial = true
        }
      }
    }
    files = files.filter { live.contains($0.key) }
    // Forks and archived copies can replay identical cumulative snapshots.
    var seen = Set<Key>()
    var nanos = 0.0
    for cursor in files.values {
      partial = partial || cursor.partial
      for (key, cost) in cursor.calls where seen.insert(key).inserted {
        nanos += (cost * 1e9).rounded()
      }
    }
    guard !seen.isEmpty || !partial else { return nil }
    return MonthlyValue(plan: plan, amount: nanos / 1e9, partial: partial, month: month)
  }

  private func scan(_ input: FileHandle, _ cursor: Cursor, _ month: DateInterval, limit: UInt64?)
    throws
  {
    var remaining = limit ?? UInt64.max
    var pending = Data()
    var length: UInt64 = 0
    while remaining > 0, let block = try input.read(upToCount: Int(min(remaining, 262144))),
      !block.isEmpty
    {
      remaining -= UInt64(block.count)
      bytesRead += block.count
      let lines = block.logLines()
      for (index, line) in lines.enumerated() {
        length += UInt64(line.count)
        pending.append(line.prefix(262144 - pending.count))
        if index == lines.count - 1 { break }
        cursor.offset += length + 1
        length = 0
        cursor.ledger.consume(pending) { row, total, cost in
          guard let stamp = row["timestamp"] as? String,
            let date = (stamp.contains(".") ? fractional : seconds).date(from: stamp)
          else {
            cursor.partial = true
            return
          }
          guard date >= month.start && date < month.end else { return }
          let p = row["payload"] as? [String: Any]
          let limits = p?["rate_limits"] as? [String: Any]
          guard (limits?["limit_id"] as? String ?? "codex") == "codex" else { return }
          guard let label = Quota.label(limits?["plan_type"] as? String) else {
            cursor.partial = true
            return
          }
          guard label == plan else { return }
          guard let cost else {
            cursor.partial = true
            return
          }
          cursor.calls[Key(time: date, total: total)] = cost
        }
        pending.removeAll(keepingCapacity: true)
      }
    }
  }
}
