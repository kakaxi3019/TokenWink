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
    check(Metric.standard, existing: true)
    prefs.removeObject(forKey: "fields")
    prefs.set("turn", forKey: "mode")
    check(Metric.standard)
    prefs.set(["output", "hit"], forKey: "fields")
    check([.output, .hit])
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

  func testVersions() {
    XCTAssertEqual(Installation.newer("v0.10.0", than: "0.9.9"), true)
    XCTAssertEqual(Installation.newer("v0.4.0", than: "0.4.0"), false)
    XCTAssertEqual(Installation.newer("v0.3.0", than: "0.4.0"), false)
    for tag in ["", "v1.0.0-beta", "v4..5", "v1.2", "https://example.org"] {
      XCTAssertNil(Installation.newer(tag, than: "0.4.0"))
    }
  }
}
