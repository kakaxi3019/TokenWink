import Foundation

package struct Counts: Equatable {
  package let input, output, cache: Int
  package var missed: Int { input - cache }
  package var rate: String {
    input == 0 ? "—" : String(format: "%.1f%%", 100 * Double(cache) / Double(input))
  }
  init?(_ raw: Any?) {
    guard let d = raw as? [String: Any], let i = d["input_tokens"] as? Int,
      let o = d["output_tokens"] as? Int, let c = d["cached_input_tokens"] as? Int,
      i >= 0, o >= 0, c >= 0, c <= i
    else { return nil }
    input = i
    output = o
    cache = c
  }
}

package struct ContextUsage: Equatable {
  package let used, limit: Int
  package var remaining: Int { max(0, limit - used) }
  package var percent: Double { 100 * Double(remaining) / Double(limit) }
  package var display: String { String(format: "%.1f%%", percent) }
}

package struct Usage: Equatable {
  package let total, last: Counts
  package let context: ContextUsage?
  package init?(_ line: Data) {
    guard let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      let p = row["payload"] as? [String: Any], p["type"] as? String == "token_count",
      let info = p["info"] as? [String: Any], let total = Counts(info["total_token_usage"]),
      let last = Counts(info["last_token_usage"])
    else { return nil }
    self.total = total
    self.last = last
    if let limit = info["model_context_window"] as? Int, limit > 0,
      let recent = info["last_token_usage"] as? [String: Any],
      let used = recent["total_tokens"] as? Int, used >= 0
    {
      context = ContextUsage(used: used, limit: limit)
    } else {
      context = nil
    }
  }
}

// A single cursor follows the selected file. Revisit an unterminated last line on append.
package final class UsageReader {
  private var path: URL?, inode: UInt64 = 0, size: UInt64 = 0, modified: Date?, boundary: UInt64 = 0
  private var value: Usage?
  package private(set) var bytesRead = 0
  private let chunk: Int
  package init(chunk: Int = 32768) { self.chunk = max(1, chunk) }
  package func read(_ url: URL) -> Usage? {
    do {
      let a = try FileManager.default.attributesOfItem(atPath: url.path)
      guard let n = a[.size] as? UInt64, let id = a[.systemFileNumber] as? UInt64,
        let date = a[.modificationDate] as? Date
      else { return nil }
      let same = url == path && id == inode
      if same && n == size && date == modified { return value }
      let append = same && n > size
      let file = try FileHandle(forReadingFrom: url)
      defer { try? file.close() }
      let floor = append ? boundary : 0
      var end = n
      var carry = Data()
      var found: Usage?
      var next: UInt64?
      let key = Data("\"token_count\"".utf8)
      while end > floor && found == nil {
        let count = Int(min(end - floor, UInt64(chunk)))
        end -= UInt64(count)
        try file.seek(toOffset: end)
        guard var block = try file.read(upToCount: count), block.count == count else { return nil }
        bytesRead += count
        if next == nil, let i = block.lastIndex(of: 10) { next = end + UInt64(i + 1) }
        block.append(carry)
        var lines = block.split(separator: 10, omittingEmptySubsequences: false)
        // Cap fragments of huge unrelated tool outputs when crossing blocks.
        if end > floor { carry = Data(lines.removeFirst().prefix(262144)) }
        for line in lines.reversed() where line.range(of: key) != nil {
          if let u = Usage(line) {
            found = u
            break
          }
        }
      }
      path = url
      size = n
      inode = id
      modified = date
      boundary = next ?? floor
      value = found ?? (append ? value : nil)
      return value
    } catch { return nil }
  }
}
