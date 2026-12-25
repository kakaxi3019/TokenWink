import XCTest

@testable import Core

final class InstallationTests: XCTestCase {
  func testLayoutMigration() {
    let id = "TokenBar.Tests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: id)!
    defer { prefs.removePersistentDomain(forName: id) }
    func check(_ expected: [Metric], existing: Bool = false) {
      Installation.initializeLayout(prefs, domain: id, legacyAgent: existing)
      XCTAssertEqual(prefs.stringArray(forKey: "fields"), expected.map(\.rawValue))
    }
    check(Metric.compactSet)
    check(Metric.compactSet, existing: true)
    prefs.removeObject(forKey: "fields")
    check(Metric.legacyStandard, existing: true)
    prefs.removeObject(forKey: "fields")
    prefs.set("turn", forKey: "mode")
    check(Metric.legacyStandard)
    prefs.set("saved-thread", forKey: "pin")
    prefs.set(true, forKey: "disableAutomaticResetCheck")
    prefs.set(true, forKey: "hidden")
    prefs.set(42.5, forKey: "topX")
    prefs.set(["output", "hit"], forKey: "fields")
    let before = prefs.persistentDomain(forName: id)!
    check([.output, .hit])
    check([.output, .hit], existing: true)
    XCTAssertTrue(NSDictionary(dictionary: before).isEqual(to: prefs.persistentDomain(forName: id)!))
    XCTAssertEqual(prefs.string(forKey: "mode"), "turn")
  }

  func testWatcher() throws {
    let home = URL(fileURLWithPath: "/Users/Test User")
    for path in ["/Applications", home.path + "/Applications"] {
      let app = URL(fileURLWithPath: path + "/TokenBar.app")
      let tool = try XCTUnwrap(Installation.watcher(app: app, home: home))
      XCTAssertEqual(tool.path, app.path + "/Contents/MacOS/Watcher")
      XCTAssertTrue(Installation.owns(try Installation.agent(tool), home: home))
    }
    XCTAssertNil(
      Installation.watcher(app: URL(fileURLWithPath: "/Volumes/TokenBar/TokenBar.app"), home: home))
    XCTAssertFalse(Installation.owns(try Installation.agent(home), home: home))
    XCTAssertFalse(Installation.owns(Data(), home: home))
  }

  func testRenamePreservesPreferencesAndOnlyMigratesKnownAgents() throws {
    XCTAssertEqual(Installation.id, "io.github.kakaxi3019.TokenBar")
    XCTAssertEqual(Installation.label, "io.github.kakaxi3019.TokenBar.Watcher")
    let home = URL(fileURLWithPath: "/Users/Test User")
    for dir in ["/Applications", home.path + "/Applications"] {
      let old = URL(fileURLWithPath: dir + "/TokenBar.app/Contents/MacOS/Watcher")
      let app = URL(fileURLWithPath: dir + "/TokenWink.app")
      let legacy = try Installation.agent(old)
      let updated = try XCTUnwrap(Installation.renamedAgent(legacy, app: app, home: home))
      XCTAssertEqual(
        updated, try Installation.agent(app.appendingPathComponent("Contents/MacOS/Watcher")))
      XCTAssertTrue(Installation.owns(updated, home: home))
      XCTAssertNil(try Installation.renamedAgent(updated, app: app, home: home))
      XCTAssertNil(
        try Installation.renamedAgent(
          legacy, app: home.appendingPathComponent("Downloads/TokenWink.app"), home: home))
      var custom = try XCTUnwrap(
        PropertyListSerialization.propertyList(from: legacy, format: nil) as? [String: Any])
      custom["KeepAlive"] = false
      let data = try PropertyListSerialization.data(
        fromPropertyList: custom, format: .xml, options: 0)
      XCTAssertNil(try Installation.renamedAgent(data, app: app, home: home))
    }
  }

  func testVersions() {
    XCTAssertEqual(Installation.newer("v0.10.0", than: "0.9.9"), true)
    XCTAssertEqual(Installation.newer("v0.4.0", than: "0.4.0"), false)
    XCTAssertEqual(Installation.newer("v0.3.0", than: "0.4.0"), false)
    for tag in ["", "v1.0.0-beta", "v4..5", "v1.2", "https://example.org"] {
      XCTAssertNil(Installation.newer(tag, than: "0.4.0"))
    }
  }
}

extension InstallationTests {
  func testThemeAndStandardMigration() {
    let domain = "ThemeTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName: domain)!
    defer { prefs.removePersistentDomain(forName: domain) }
    func launch() { Installation.initializeLayout(prefs, domain: domain, legacyAgent: false) }
    launch()
    XCTAssertEqual(prefs.string(forKey: "stripTheme"), "system")
    XCTAssertEqual(prefs.stringArray(forKey: "fields"), Metric.compactSet.map(\.rawValue))
    let legacy = ["input", "miss", "hit", "output", "rate", "context", "remaining"]
    prefs.setPersistentDomain(["fields": legacy, "mode": "turn"], forName: domain)
    launch()
    XCTAssertEqual(prefs.string(forKey: "stripTheme"), "dark")
    XCTAssertEqual(prefs.string(forKey: "mode"), "turn")
    XCTAssertEqual(prefs.stringArray(forKey: "fields"), legacy.filter { $0 != "context" })
    prefs.set("light", forKey: "stripTheme")
    prefs.set(legacy, forKey: "fields")
    launch()
    XCTAssertEqual(prefs.string(forKey: "stripTheme"), "light")
    XCTAssertEqual(prefs.stringArray(forKey: "fields"), legacy)
    let custom = ["input", "remaining", "context"]
    prefs.setPersistentDomain(["fields": custom], forName: domain)
    launch()
    XCTAssertEqual(prefs.stringArray(forKey: "fields"), custom)
  }
}
