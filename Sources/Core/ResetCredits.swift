import Foundation

struct ResetSummary: Decodable {
  struct Balance: Decodable {
    struct Credit: Decodable {
      let status, resetType, id: String?
      let expiresAt: Int?
    }
    let availableCount: Int
    let credits: [Credit]?
  }
  let accountId: String?
  let rateLimitResetCredits: Balance?
}

// A banked reset is separate from the automatic rate-limit window.
package struct ResetCredits: Equatable {
  package let count: Int
  package let earliest: Date?
  let partial: Bool

  init?(_ result: ResetSummary, owner: Owner, userID: String?, now: Date) {
    guard Owner(result.accountId, userID) == owner,
      let summary = result.rateLimitResetCredits, summary.availableCount >= 0
    else { return nil }
    let available = summary.availableCount
    // nil means count-only. An explicit empty list reports no available credits.
    guard available == 0 || summary.credits?.isEmpty != true else { return nil }
    let credits = summary.credits ?? []
    var seen = [String: Int]()
    var expired = 0
    var next: Date?
    for entry in credits
    where entry.status == "available"
      && entry.resetType == "codexRateLimits"
    {
      guard let id = entry.id, !id.isEmpty,
        let seconds = entry.expiresAt, seconds > 0, seconds < 253_402_300_800
      else { continue }
      if let previous = seen[id] {
        guard previous == seconds || available == 0 else { return nil }
        continue
      }
      seen[id] = seconds
      let expiry = Date(timeIntervalSince1970: TimeInterval(seconds))
      if expiry <= now {
        expired += 1
        continue
      }
      next = min(next ?? expiry, expiry)
    }
    // The service may cap the detail list. Never use its length as the balance.
    // An expired entry may already be excluded from the server count.
    // If details conflict, request a retry instead of guessing a balance.
    let live = seen.count - expired
    guard available == 0 || (live <= available && (expired == 0 || live == available))
    else { return nil }
    count = available
    earliest = count > 0 ? next : nil
    partial = live < available
  }

  package var menuTitle: String? {
    guard count > 0 else { return nil }
    let text = tr(
      "你有 \(count) 次免费额度重置机会", "\(count) free quota reset\(count == 1 ? "" : "s") available")
    guard let earliest else { return text }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = tr("M月d日", "MMM d")
    let stamp = format.string(from: earliest)
    let prefix =
      partial
      ? tr("已知最早", "Earliest known expiry ")
      : (count > 1 ? tr("最早", "Next expiry ") : tr("", "Expires "))
    return text + " · " + prefix + stamp + tr("到期", "")
  }
}

// Confined to a utility queue. Use the desktop client's own authentication and
// provider handling. Do not read credentials or pass conversation content.
package enum ResetReader {
  package static func read(bundle: URL, owner: Owner, cancelled: () -> Bool = { false }) -> ResetCredits? {
    let paths = ["codex-cli/CodexCLI.app/Contents/MacOS/codex", "codex"]
    guard
      let executable = paths.map({ bundle.appendingPathComponent("Contents/Resources/" + $0) })
        .first(where: { FileManager.default.isExecutableFile(atPath: $0.path) })
    else { return nil }
    return read(executable: executable, owner: owner, cancelled: cancelled)
  }

  private struct Account: Decodable {
    struct Info: Decodable { let type: String }
    let account: Info?
    let userId: String?
  }
  private struct Reply<T: Decodable>: Decodable {
    let id: Int
    let result: T?
  }
  private struct Ready: Decodable {}

  static func read(executable: URL, owner: Owner, cancelled: () -> Bool = { false }) -> ResetCredits? {
    let task = Process()
    let input = Pipe()
    let output = Pipe()
    task.executableURL = executable
    task.arguments = ["app-server", "--listen", "stdio://"]
    task.currentDirectoryURL = URL(fileURLWithPath: "/")
    task.standardInput = input
    task.standardOutput = output
    task.standardError = FileHandle.nullDevice
    let writer = input.fileHandleForWriting
    let reader = output.fileHandleForReading
    _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
    do {
      guard !cancelled() else { return nil }
      let exited = DispatchSemaphore(value: 0)
      task.terminationHandler = { _ in exited.signal() }
      try task.run()
      let deadline = ProcessInfo.processInfo.systemUptime + 12
      var bytes = [UInt8](repeating: 0, count: 16384)
      defer {
        try? writer.close()
        try? reader.close()
        if task.isRunning {
          task.terminate()
          if exited.wait(timeout: .now() + 0.3) == .timedOut, task.isRunning {
            _ = Darwin.kill(task.processIdentifier, SIGKILL)
            _ = exited.wait(timeout: .now() + 0.3)
          }
        }
      }
      var buffer = Data()
      var remaining = 512 * 1024
      func request<T: Decodable>(_ lines: String, id: Int, as: T.Type) throws -> T? {
        guard !cancelled() else { return nil }
        try writer.write(contentsOf: Data((lines + "\n").utf8))
        while true {
          if let i = buffer.firstIndex(of: 10) {
            let line = buffer[..<i]
            buffer.removeSubrange(...i)
            guard let row = try? JSONDecoder().decode(Reply<T>.self, from: line),
              row.id == id
            else { continue }
            return row.result
          }
          let left = deadline - ProcessInfo.processInfo.systemUptime
          var fd = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
          guard left > 0, remaining > 0, !cancelled() else { return nil }
          let ready = poll(&fd, 1, min(100, max(1, Int32(left * 1000))))
          if ready == 0 || (ready < 0 && errno == EINTR) { continue }
          guard ready > 0 else { return nil }
          let n = Darwin.read(fd.fd, &bytes, min(16384, remaining))
          guard n > 0 else { return nil }
          remaining -= n
          buffer.append(contentsOf: bytes.prefix(n))
        }
      }
      guard
        try request(
          #"{"id":1,"method":"initialize","params":{"clientInfo":{"name":"tokenwink","version":"1"}}}"#,
          id: 1, as: Ready.self) != nil,
        let account = try request(
          """
          {"method":"initialized","params":{}}
          {"id":2,"method":"account/read","params":{"refreshToken":false}}
          """, id: 2, as: Account.self),
        account.account?.type == "chatgpt",
        let user = account.userId, owner.matches(user: user),
        let result = try request(
          #"{"id":3,"method":"account/rateLimits/read","params":{"excludeResetCreditDetails":false}}"#,
          id: 3, as: ResetSummary.self)
      else { return nil }
      return ResetCredits(result, owner: owner, userID: user, now: Date())
    } catch { return nil }
  }
}

// Driven only by the first eligible session and explicit menu opens, never by a timer.
package struct ResetChecks {
  private let enabled: Bool
  private var started = false
  private var owner: Owner?
  private var pending: Owner?
  private var cached: (credits: ResetCredits, until: Date)?

  private var retryAfter = Date.distantPast
  package var loading: Bool { pending != nil }

  package init(enabled: Bool) { self.enabled = enabled }

  package mutating func begin(_ key: Owner?, menu: Bool, now: Date = Date()) -> Bool {
    guard enabled, let key, menu || !started else { return false }
    started = true
    if owner != key {
      owner = key
      invalidate()
    }
    guard pending == nil, snapshot(at: now) == nil, now >= retryAfter else { return false }
    pending = key
    return true
  }

  // If a different account opened the menu mid-request, serve only the latest one.
  package mutating func finish(_ result: ResetCredits?, now: Date) -> Owner? {
    guard pending == owner else {
      pending = owner
      return owner
    }
    pending = nil
    retryAfter = result == nil ? now.addingTimeInterval(30) : .distantPast
    cached = result.map {
      let limit = now.addingTimeInterval(300)
      return ($0, min(limit, $0.earliest ?? limit))
    }
    return nil
  }

  package func snapshot(at now: Date) -> ResetCredits? {
    guard let cached, cached.until > now else { return nil }
    return cached.credits
  }

  package mutating func invalidate() {
    cached = nil
    retryAfter = .distantPast
  }
}
