import Foundation

// URL resource values can be cached across appends. Check the file itself so
// a quota withdrawal (or an atomic replacement) invalidates both readers.
struct LogFileStamp: Equatable {
  let inode, size: UInt64
  let modified: Date

  init?(_ url: URL) {
    var info = stat()
    guard url.withUnsafeFileSystemRepresentation({ path in
      path.map { lstat($0, &info) == 0 } ?? false
    }), (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0 else { return nil }
    inode = info.st_ino
    size = UInt64(info.st_size)
    modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec)
      + Double(info.st_mtimespec.tv_nsec) / 1e9)
  }
}

extension Data {
  private static let markers = [
    "token_count", "turn_context", "session_meta", "thread_settings_applied", "task_started",
    "task_complete", "turn_aborted",
  ].map { Data("\"\($0)\"".utf8) }

  private static let contextMarker = Data(#""turn_context""#.utf8)
  private static let settingsMarker = Data(#""thread_settings_applied""#.utf8)
  private static let sessionMarker = Data(#""session_meta""#.utf8)
  var hasSettingsHeader: Bool {
    prefix(512).range(of: Self.settingsMarker) != nil && prefix(512).mayAffectUsage
  }
  private static let payloadFirst = Data(#"{"payload":"#.utf8)
  private static let contextKeys = ["instructions", "base_instructions", "developer_instructions",
    "user_instructions", "model", "turn_id"].map { Data("\"\($0)\"".utf8) }
  var hasContextHeader: Bool {
    let head = prefix(512)
    if head.range(of: Self.contextMarker) != nil || head.range(of: Self.settingsMarker) != nil
      || head.range(of: Self.sessionMarker) != nil { return head.mayAffectUsage }
    // Payload-first writers may put the type after a large instruction block.
    // Only widen the buffer for plausible metadata. Decode the full event as usual.
    guard head.starts(with: Self.payloadFirst) else { return false }
    return Self.contextKeys.contains { head.range(of: $0) != nil }
  }

  // Skip large messages and tool results by inspecting only the compact Codex header.
  // Never extract counters here. Reordered or unfamiliar headers use the compatibility path.
  var mayAffectUsage: Bool {
    let candidate: Bool? = withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool? in
      guard let base = bytes.baseAddress else { return false }
      var i = 0
      func take(_ text: StaticString) -> Bool {
        guard text.utf8CodeUnitCount <= bytes.count - i,
          memcmp(base.advanced(by: i), text.utf8Start, text.utf8CodeUnitCount) == 0
        else { return false }
        i += text.utf8CodeUnitCount
        return true
      }
      if take(#"{"timestamp":""#) {
        while i < Swift.min(bytes.count, 64), bytes[i] != 34 {
          if bytes[i] == 92 { return nil }
          i += 1
        }
        guard take(#"","#) else { return nil }
        if take(#""ordinal":"#) {
          while i < bytes.count, (48...57).contains(bytes[i]) { i += 1 }
          guard take(",") else { return nil }
        }
      } else if !take("{") {
        return nil
      }
      guard take(#""type":""#) else { return nil }
      if take(#"response_item""#) || take(#"world_state""#) { return false }
      if take(#"turn_context""#) || take(#"session_meta""#) { return true }
      guard take(#"event_msg","payload":{"type":""#) else { return nil }
      if take(#"token_count""#) || take(#"task_started""#) || take(#"task_complete""#)
        || take(#"turn_aborted""#) || take(#"thread_settings_applied""#)
      {
        return true
      }
      // Unknown payload types may be escaped. Fall back rather than guessing.
      while i < Swift.min(bytes.count, 192) {
        if bytes[i] == 34 { return false }
        if bytes[i] == 92 { break }
        i += 1
      }
      return nil
    }
    return candidate ?? Self.markers.contains { range(of: $0) != nil }
  }
}

// Only decode fields used by the counters and pricing ledger. A quota-only update
// may have no usage at all, and old rollouts can omit the outer event type.
struct LogEvent: Decodable {
  // A provider can send an unsupported optional field without invalidating the totals.
  struct Payload: Decodable {
    struct Settings: Decodable {
      let model_provider_id, model, reasoning_effort, cwd: String?
      private enum Keys: String, CodingKey {
        case model_provider_id, model_provider, model, reasoning_effort, cwd
      }
      init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        let provider = try fields.decodeIfPresent(String.self, forKey: .model_provider_id)
        let legacy = try fields.decodeIfPresent(String.self, forKey: .model_provider)
        if let provider, let legacy, provider.lowercased() != legacy.lowercased() {
          throw DecodingError.dataCorruptedError(forKey: .model_provider_id, in: fields,
            debugDescription: "Conflicting model providers")
        }
        model_provider_id = (provider ?? legacy)?.lowercased()
        model = try fields.decodeIfPresent(String.self, forKey: .model)
        reasoning_effort = try? fields.decode(String.self, forKey: .reasoning_effort)
        cwd = try? fields.decode(String.self, forKey: .cwd)
      }
    }
    struct Info: Decodable {
      struct Tokens: Decodable {
        let input_tokens, output_tokens, cached_input_tokens: Int
        let total_tokens: Int?
        private enum Keys: String, CodingKey {
          case input_tokens, output_tokens, cached_input_tokens, total_tokens
        }
        init(from decoder: Decoder) throws {
          let fields = try decoder.container(keyedBy: Keys.self)
          input_tokens = try fields.decode(Int.self, forKey: .input_tokens)
          output_tokens = try fields.decode(Int.self, forKey: .output_tokens)
          cached_input_tokens = try fields.decode(Int.self, forKey: .cached_input_tokens)
          total_tokens = try? fields.decodeIfPresent(Int.self, forKey: .total_tokens)
        }
        var counts: Counts? { Counts(input_tokens, output_tokens, cached_input_tokens) }
      }
      let total_token_usage, last_token_usage: Tokens
      let model_context_window: Int?
      private enum Keys: String, CodingKey {
        case total_token_usage, last_token_usage, model_context_window
      }
      init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Keys.self)
        total_token_usage = try fields.decode(Tokens.self, forKey: .total_token_usage)
        last_token_usage = try fields.decode(Tokens.self, forKey: .last_token_usage)
        model_context_window = try? fields.decodeIfPresent(Int.self, forKey: .model_context_window)
      }
    }
    let type, model_provider, model, turn_id, effort, cwd: String?
    let started_at, duration_ms, time_to_first_token_ms: Int?
    let thread_settings: Settings?
    let info: Info?
    let clearsQuota: Bool
    private enum Keys: String, CodingKey {
      case type, model_provider, model, turn_id, effort, cwd, thread_settings, info
      case started_at, duration_ms, time_to_first_token_ms, rate_limits
    }
    init(from decoder: Decoder) throws {
      let fields = try decoder.container(keyedBy: Keys.self)
      type = try? fields.decodeIfPresent(String.self, forKey: .type)
      started_at = type == "task_started" || type == "task_complete"
        ? try? fields.decode(Int.self, forKey: .started_at) : nil
      duration_ms = type == "task_complete" ? try? fields.decode(Int.self, forKey: .duration_ms) : nil
      time_to_first_token_ms = type == "task_complete"
        ? try? fields.decode(Int.self, forKey: .time_to_first_token_ms) : nil
      model_provider = try? fields.decodeIfPresent(String.self, forKey: .model_provider)
      model = try? fields.decodeIfPresent(String.self, forKey: .model)
      turn_id = try? fields.decodeIfPresent(String.self, forKey: .turn_id)
      effort = try? fields.decodeIfPresent(String.self, forKey: .effort)
      cwd = try? fields.decodeIfPresent(String.self, forKey: .cwd)
      thread_settings = try? fields.decodeIfPresent(Settings.self, forKey: .thread_settings)
      info = try? fields.decodeIfPresent(Info.self, forKey: .info)
      // A usage sample without rate limits can follow a switch to API billing.
      clearsQuota = type == "token_count" && (fields.contains(.rate_limits)
        ? (try? fields.decodeNil(forKey: .rate_limits)) == true : info != nil)
    }
  }
  let type, timestamp: String?
  let payload: Payload

  static func read(_ line: Data) -> Self? {
    guard line.mayAffectUsage else { return nil }
    return try? JSONDecoder().decode(Self.self, from: line)
  }

  private static let limits = Data("\"rate_limits\"".utf8)
  func quota(from line: Data) -> Quota? {
    guard line.range(of: Self.limits) != nil,
      let row = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
    else { return nil }
    return Quota(row)
  }
}
