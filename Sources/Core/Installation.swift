import Foundation

package enum Installation {
  // Stable across the TokenBar → TokenWink rename for defaults and launchd.
  package static let id = "io.github.kakaxi3019.TokenBar"
  package static let label = id + ".Watcher"

  // Releases through 0.3 stored Standard by removing the fields key.
  package static func initializeLayout(_ prefs: UserDefaults, domain: String, legacyAgent: Bool) {
    let previous = prefs.persistentDomain(forName: domain) ?? [:]
    let useStandard = legacyAgent || !previous.isEmpty
    // Migrate only the old Standard preset once. Users can still opt back into both fields.
    if previous["stripTheme"] == nil {
      if let fields = previous["fields"] as? [String],
        fields == ["input", "miss", "hit", "output", "rate", "context", "remaining"]
      {
        prefs.set(Metric.legacyStandard.map(\.rawValue), forKey: "fields")
      }
      prefs.set(useStandard ? "dark" : "system", forKey: "stripTheme")
    }
    guard prefs.object(forKey: "fields") == nil else { return }
    prefs.set((useStandard ? Metric.legacyStandard : Metric.compactSet).map(\.rawValue), forKey: "fields")
  }

  package static func watcher(app: URL, home: URL) -> URL? {
    let dir = app.deletingLastPathComponent().standardizedFileURL.path
    guard ["TokenWink.app", "TokenBar.app"].contains(app.lastPathComponent),
      dir == "/Applications" || dir == home.appendingPathComponent("Applications").path
    else { return nil }
    return app.appendingPathComponent("Contents/MacOS/Watcher")
  }

  package static func agent(_ executable: URL) throws -> Data {
    try PropertyListSerialization.data(
      fromPropertyList: [
        "Label": label, "ProgramArguments": [executable.path], "RunAtLoad": true,
        "KeepAlive": true, "ProcessType": "Background",
      ], format: .xml, options: 0)
  }

  package static func owns(_ data: Data, home: URL) -> Bool {
    guard
      let plist = try? PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      plist["Label"] as? String == label, let args = plist["ProgramArguments"] as? [String],
      args.count == 1, plist["Program"] == nil
    else { return false }
    let app = URL(fileURLWithPath: args[0]).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    return watcher(app: app, home: home)?.path == args[0]
  }

  // Migrate only the unmodified LaunchAgent produced by our installer or menu.
  package static func renamedAgent(_ data: Data, app: URL, home: URL) throws -> Data? {
    guard app.lastPathComponent == "TokenWink.app", let tool = watcher(app: app, home: home),
      let old = try PropertyListSerialization.propertyList(from: data, format: nil)
        as? [String: Any],
      let args = old["ProgramArguments"] as? [String], let path = args.first,
      path.hasSuffix("/TokenBar.app/Contents/MacOS/Watcher"), owns(data, home: home),
      let expected = try PropertyListSerialization.propertyList(
        from: agent(URL(fileURLWithPath: path)), format: nil) as? [String: Any],
      NSDictionary(dictionary: old).isEqual(to: expected)
    else { return nil }
    return try agent(tool)
  }

  package static func newer(_ tag: String, than current: String) -> Bool? {
    func parts(_ string: String) -> [UInt32]? {
      let fields = string.split(separator: ".", omittingEmptySubsequences: false)
      let numbers = fields.compactMap { UInt32($0) }
      guard fields.count == 3, numbers.count == 3,
        numbers.map(String.init).joined(separator: ".") == string
      else { return nil }
      return numbers
    }
    guard tag.first == "v", let remote = parts(String(tag.dropFirst())),
      let local = parts(current)
    else { return nil }
    return local.lexicographicallyPrecedes(remote)
  }
}
