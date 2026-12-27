import XCTest
@testable import Core

final class DisplayLayoutTests: XCTestCase {
  let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
  let size = CGSize(width: 362, height: 30)

  func testBoundaryAndUnplug() {
    let right = screen.offsetBy(dx: 1470, dy: 0)
    let both = [screen, right]
    let seam = CGRect(x: 970, y: 140, width: 1000, height: 700)
    for dx in [-1.0, 1.0] {
      let window = seam.offsetBy(dx: dx, dy: 0)
      XCTAssertEqual(DisplayLayout.index(for: window, screens: both, previous: screen), 0)
      XCTAssertEqual(DisplayLayout.index(for: window, screens: both, previous: right), 1)
    }
    XCTAssertEqual(DisplayLayout.index(for: seam.offsetBy(dx: 80, dy: 0), screens: both, previous: screen), 1)
    XCTAssertEqual(DisplayLayout.index(for: seam, screens: [screen], previous: right), 0)
    XCTAssertNil(DisplayLayout.index(for: right, screens: [screen], previous: right))
  }

  func testVerticalPortraitNegativeAndMixedSizes() {
    for area in [CGRect(x: -900, y: -280, width: 900, height: 1440),
      CGRect(x: 0, y: 980, width: 2560, height: 1400),
      CGRect(x: 20, y: -870, width: 1280, height: 800), screen.offsetBy(dx: 1470, dy: 0)] {
      XCTAssertEqual(DisplayLayout.index(for: area, screens: [screen,area], previous: screen), 1)
      let layout = Placement(window: area, screen: area, size: size)
      let bar = CGRect(origin: layout.origin(offset: nil), size: size)
      XCTAssertTrue(area.contains(bar))
      let card = DisplayLayout.card(CGSize(width: 382, height: 540), near: bar, in: area)
      XCTAssertTrue(area.contains(card))
      XCTAssertFalse(card.intersects(bar))
      let export = DisplayLayout.centered(CGSize(width: 548, height: 480), on: area)
      XCTAssertTrue(area.contains(export))
      XCTAssertEqual(export.midX, area.midX)
    }
  }

  func testOffsetDoesNotDetach() {
    let window = CGRect(x: 100, y: 160, width: 900, height: 650)
    let layout = Placement(window: window, screen: screen, size: size)
    let bad = CGPoint(x: 1470, y: -34)
    XCTAssertEqual(layout.safeOrigin(offset: bad, window: window, protect: true), layout.origin(offset: nil))
    XCTAssertEqual(layout.safeOrigin(offset: bad, window: window, protect: false), layout.origin(offset: bad))
    let good = CGPoint(x: 84, y: -34)
    XCTAssertEqual(layout.safeOrigin(offset: good, window: window, protect: true), layout.origin(offset: good))
  }

  func testOnlyUnobstructedOtherDisplay() {
    let other = screen.offsetBy(dx: 1470, dy: 0)
    let window = screen.insetBy(dx: 20, dy: 20)
    func visible(_ front: CGRect?, _ above: [CGRect]) -> Bool {
      DisplayLayout.independent(screen: screen, window: window, front: front, above: above)
    }
    XCTAssertTrue(visible(other, [other]))
    XCTAssertFalse(visible(nil, []))
    XCTAssertFalse(visible(other, [window]))
    XCTAssertFalse(visible(other.offsetBy(dx: -2, dy: 0), []))
    XCTAssertFalse(DisplayLayout.independent(screen: screen, window: screen.offsetBy(dx: 1, dy: 0),
      front: other, above: []))
  }

  func testOrderedWindowSnapshot() {
    func row(_ id: Int, _ pid: Int, _ rect: CGRect) -> NSDictionary {
      ["kCGWindowOwnerPID": pid, "kCGWindowLayer": 0, "kCGWindowIsOnscreen": true,
        "kCGWindowNumber": id, "kCGWindowBounds": rect.dictionaryRepresentation]
    }
    let first = row(1, 999999, screen), second = row(2, 999999, screen.offsetBy(dx: -1470, dy: 0))
    let browser = row(3, 999998, screen.offsetBy(dx: 1470, dy: 0))
    let tiny = row(4, 999999, CGRect(x: 0, y: 0, width: 180, height: 50))
    var state = DesktopSnapshot()
    XCTAssertEqual(state.read([first, tiny], pid: 999999, other: nil, top: 956), screen)
    XCTAssertFalse(state.multiple)
    XCTAssertEqual(state.read([browser,first,second], pid: 999999, other: 999998, top: 956), screen)
    XCTAssertTrue(state.multiple && state.sameWindow)
    XCTAssertEqual(state.foreground, screen.offsetBy(dx: 1470, dy: 0))
    XCTAssertEqual(state.above.count, 1)
    XCTAssertEqual(state.read([second, first], pid: 999999, other: nil, top: 956)?.minX, -1470)
    XCTAssertTrue(state.multiple)
    XCTAssertFalse(state.sameWindow)
    XCTAssertNil(state.read([browser], pid: 999999, other: 999998, top: 956))
    XCTAssertFalse(state.multiple)
  }
}

extension DisplayLayoutTests {
  func testThreeWindowRoutesAndCollisions() throws {
    let ids = (0..<3).map { _ in UUID().uuidString }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: file) }
    let rows = zip(ids, ["Alpha","Beta","Alpha"]).map { id, name in
      "{\"id\":\"\(id)\",\"thread_name\":\"\(name)\"}"
    }
    try Data(rows.joined(separator: "\n").utf8).write(to: file)
    var routes = WindowRoutes()
    func visit(_ window: Int, _ index: Int?) {
      let path = index.map { "/local/" + ids[$0] } ?? "/settings"
      routes.consume([Data("received browser sidebar owner sync ownerRoutePath=\(path) windowId=\(window)".utf8)])
    }
    func match(_ title: String?, _ copies: Int = 1) -> String? {
      routes.resolve(WindowFocus(id: 24501, title: title, copies: copies, count: 3), index: file)
    }
    visit(1, 0)
    visit(6, 1)
    visit(7, 0)
    XCTAssertEqual(match("Alpha", 2), ids[0])
    XCTAssertEqual(match("Beta"), ids[1])
    XCTAssertNil(match(nil))
    XCTAssertNil(match("Alph"))
    XCTAssertNil(match("Alpha"))
    visit(7, 2)
    XCTAssertNil(match("Alpha", 2))
    visit(7, nil)
    XCTAssertEqual(match("Alpha"), ids[0])
  }
}

extension DisplayLayoutTests {
  func testNoTitleRequiresFreshForegroundEvidence() {
    let id = UUID().uuidString
    let missing = URL(fileURLWithPath: "/dev/null")
    var routes = WindowRoutes()
    let first = WindowFocus(id: 40, title: nil, copies: 2, count: 2)
    let second = WindowFocus(id: 41, title: "", copies: 2, count: 2)
    let event = Data("2025-01-01T12:00:00.000Z info [electron-message-handler] rendererWindowAppearance=primary rendererWindowFocused=true rendererWindowId=6 rendererWindowVisible=true".utf8)
    routes.consume([Data("received browser sidebar owner sync ownerRoutePath=/local/\(id) windowId=6".utf8), event])
    XCTAssertNil(routes.resolve(first, since: Date(), index: missing))
    XCTAssertEqual(routes.resolve(first, since: .distantPast, index: missing), id)
    XCTAssertNil(routes.resolve(second, since: .distantPast, index: missing))
    XCTAssertEqual(routes.resolve(first, since: Date(), index: missing), id)
    routes.consume([Data("received browser sidebar owner sync ownerRoutePath=/settings windowId=6".utf8)])
    XCTAssertNil(routes.resolve(first, since: Date(), index: missing))
  }
}

extension DisplayLayoutTests {
  func testFullScreenAnimationDoesNotReplaceRealWindow() {
    var transition = SpaceTransition()
    let normal = CGRect(x: 126, y: 153, width: 1344, height: 742)
    for (id, time) in [(24803, 0.0), (24812, 11.0)] {
      XCTAssertTrue(transition.deferWindow(CGWindowID(id), previous: 24716,
        frame: screen, screen: screen, now: time))
      XCTAssertTrue(transition.deferWindow(CGWindowID(id), previous: 24716,
        frame: screen, screen: screen, now: time + 0.4))
      XCTAssertFalse(transition.deferWindow(24716, previous: 24716,
        frame: id == 24803 ? screen : normal, screen: screen, now: time + 0.6))
    }
    XCTAssertFalse(transition.deferWindow(3967, previous: 24716, frame: normal, screen: screen, now: 12))
    XCTAssertTrue(transition.deferWindow(4, previous: 3967, frame: screen, screen: screen, now: 13))
    XCTAssertFalse(transition.deferWindow(4, previous: 3967, frame: screen, screen: screen, now: 13.8))
  }

  func testBindingsSurviveVisibleCountChange() {
    var routes = WindowRoutes()
    let index = URL(fileURLWithPath: "/dev/null")
    let ids = (0..<3).map { _ in UUID().uuidString }
    func match(_ i: Int, _ count: Int, fresh: Bool = false) -> String? {
      routes.resolve(WindowFocus(id: UInt32(40+i), title: nil, copies: count, count: count),
        since: fresh ? .distantPast : Date(), index: index)
    }
    for i in ids.indices {
      routes.consume([Data("received browser sidebar owner sync ownerRoutePath=/local/\(ids[i]) windowId=\(i)".utf8),
        Data("2025-01-01T12:00:00.000Z info [electron-message-handler] rendererWindowAppearance=primary rendererWindowFocused=true rendererWindowId=\(i) rendererWindowVisible=true".utf8)])
      XCTAssertEqual(match(i, 3, fresh: true), ids[i])
    }
    for i in ids.indices {
      XCTAssertEqual(match(i, 1), ids[i])
      XCTAssertEqual(match(i, 3), ids[i])
    }
  }
}

extension DisplayLayoutTests {
  func testSoloRestoreRejectsStaleAndLaterFocus() {
    let chat = UUID().uuidString
    let index = URL(fileURLWithPath: "/dev/null")
    let first = WindowFocus(id: 40, title: nil, copies: 3, count: 3)
    let t = Date(timeIntervalSince1970: 1735732800)
    func event(_ sec: Int, _ id: Int) -> Data {
      Data("2025-01-01T12:00:0\(sec).000Z info [electron-message-handler] rendererWindowAppearance=primary rendererWindowFocused=true rendererWindowId=\(id) rendererWindowVisible=true".utf8)
    }
    var routes = WindowRoutes()
    routes.consume([Data("received browser sidebar owner sync ownerRoutePath=/local/\(chat) windowId=6".utf8)])
    routes.restoreSolo(40, since: t, through: t+2, from: [event(3, 6)])
    XCTAssertNil(routes.resolve(first, index: index))
    routes.restoreSolo(40, since: t+2, through: t+4, from: [event(1, 6)])
    XCTAssertNil(routes.resolve(first, index: index))
    routes.restoreSolo(40, since: t, through: t+2, from: [event(1, 6), event(3, 7)])
    XCTAssertEqual(routes.resolve(first, index: index), chat)
  }
}

extension DisplayLayoutTests {
  func testBriefWindowBoostDoesNotChangeSteadyPolling() {
    var cadence = FollowCadence()
    XCTAssertEqual(cadence.interval(at: 0, idle: false), 0.4)
    XCTAssertEqual(cadence.interval(at: 0, idle: true), 0.8)
    cadence.switched(at: 1)
    XCTAssertTrue(cadence.probing(at: 2.75))
    XCTAssertEqual(cadence.interval(at: 2.75, idle: true), 0.12)
    cadence.changingSpace(at: 3)
    XCTAssertEqual(cadence.interval(at: 3.25, idle: false), 0.06)
    XCTAssertEqual(cadence.interval(at: 4, idle: false), 0.12)
    XCTAssertFalse(cadence.probing(at: 4.5))
    XCTAssertEqual(cadence.interval(at: 4.5, idle: true), 0.8)
    cadence.changingSpace(at: 8)
    XCTAssertFalse(cadence.probing(at: 8.1))
    XCTAssertEqual(cadence.interval(at: 9, idle: false), 0.4)
  }

  func testSlidingSpacePlaceholderDoesNotStealFocus() {
    var animation = SpaceTransition()
    for (i, x) in [0.0, -566, -1444, 1082].enumerated() {
      XCTAssertTrue(animation.deferWindow(25192, previous: 24650,
        frame: screen.offsetBy(dx: x, dy: 0), screen: screen, now: Double(i) * 0.12))
    }
    XCTAssertFalse(animation.deferWindow(24650, previous: 24650,
      frame: screen, screen: screen, now: 0.48))
    XCTAssertFalse(animation.deferWindow(25220, previous: 24650,
      frame: screen.insetBy(dx: 20, dy: 20), screen: screen, now: 0.6))
  }
}

extension DisplayLayoutTests {
  func testOnlyTheCurrentStripCanSignalACompositorSlide() {
    func row(_ owner: Int, _ id: Int, x: CGFloat) -> NSDictionary {
      let frame = CGRect(x: x, y: 39, width: 560, height: 30)
      return ["kCGWindowOwnerPID": owner, "kCGWindowNumber": id,
        "kCGWindowLayer": 3, "kCGWindowBounds": frame.dictionaryRepresentation]
    }
    let own = Int(getpid())
    var snapshot = DesktopSnapshot()
    let strip = row(own, 44, x: 194)
    let unrelated = [row(own, 45, x: 90), row(999999, 44, x: 590)]
    _ = snapshot.read(([strip] + unrelated) as NSArray, pid: 999999, other: nil, top: 956, stripID: 44)
    XCTAssertEqual(snapshot.stripCenterX, 474)
    _ = snapshot.read(unrelated as NSArray, pid: 999999, other: nil, top: 956, stripID: 44)
    XCTAssertNil(snapshot.stripCenterX)
  }

  func testSpaceChangeWaitsForStableGeometryAndRecovers() {
    var t = SpaceTransition()
    let normal = CGRect(x: 156, y: 190, width: 1206, height: 716)
    XCTAssertFalse(t.sliding(center: 734.5, expected: 735, dragging: false, now: 0))
    // The strip's center moved from 735 to 474 before the temporary window appeared.
    XCTAssertTrue(t.sliding(center: 474, expected: 735, dragging: false, now: 1))
    XCTAssertTrue(t.settling(2, frame: normal, now: 1.12))
    XCTAssertTrue(t.settling(2, frame: normal, now: 1.18))
    XCTAssertFalse(t.settling(2, frame: normal, now: 1.24))
    XCTAssertFalse(t.settling(1, frame: screen, now: 1.25))
    t.pause(at: 2)
    XCTAssertTrue(t.settling(1, frame: screen, now: 2.02))
    XCTAssertTrue(t.settling(1, frame: normal, now: 2.14))
    XCTAssertFalse(t.settling(1, frame: screen, now: 2.7))
  }

  func testOnlyNewForegroundWindowGetsExtraTimeToIdentify() {
    let before = WindowFocus(id: 10, title: nil, copies: 2, count: 2, peers: [20])
    let added = WindowFocus(id: 30, title: nil, copies: 3, count: 3, peers: [20, 10])
    let known = WindowFocus(id: 20, title: nil, copies: 3, count: 3, peers: [10, 30])
    XCTAssertTrue(added.appeared(after: before))
    XCTAssertFalse(known.appeared(after: before))
    XCTAssertFalse(before.appeared(after: added))
    XCTAssertFalse(added.appeared(after: nil))
    XCTAssertEqual(added.unresolved(after: 2.892, opening: true), .identifying)
    XCTAssertEqual(added.unresolved(after: 4.233, opening: true), .identifying)
    XCTAssertEqual(added.unresolved(after: 5, opening: true), .unconfirmed)
    XCTAssertEqual(known.unresolved(after: 2, opening: false), .unconfirmed)
    let solo = WindowFocus(id: 10, title: nil, copies: 1, count: 1)
    XCTAssertEqual(solo.unresolved(after: 1, opening: false), .openChat)
    var c = FollowCadence()
    c.switched(at: 10, opening: true)
    XCTAssertTrue(c.probing(at: 13.99))
    XCTAssertTrue(c.probing(at: 14.233))
    XCTAssertEqual(c.interval(at: 14.233, idle: true), 0.12)
    XCTAssertEqual(c.interval(at: 15, idle: true), 0.8)
  }

  func testResumeGetsShortRechecksWithoutExtendingOtherDeadlines() {
    var c = FollowCadence()
    c.resumed(at: 20)
    XCTAssertEqual(c.interval(at: 20, idle: true), 0.12)
    XCTAssertTrue(c.resuming(at: 20.12))
    XCTAssertFalse(c.probing(at: 20.12))
    XCTAssertFalse(c.resuming(at: 20.71))
    XCTAssertEqual(c.interval(at: 20.71, idle: false), 0.4)
    XCTAssertEqual(c.interval(at: 21, idle: true), 0.8)
  }

  func testControlHoverBoostsGeometryOnceAndNeverHidesOnItsOwn() {
    var c = FollowCadence()
    let panel = CGRect(x: -1470, y: 130, width: 1206, height: 716)
    let button = CGPoint(x: panel.minX + 68, y: panel.maxY - 20)
    c.trackControls(pointer: CGPoint(x: 68, y: 826), window: panel, at: 1)
    XCTAssertEqual(c.interval(at: 1, idle: false), 0.4)
    c.trackControls(pointer: button, window: panel, at: 2)
    XCTAssertEqual(c.interval(at: 2, idle: true), 0.06)
    XCTAssertFalse(c.probing(at: 2))
    XCTAssertFalse(c.resuming(at: 2))
    c.trackControls(pointer: button, window: panel, at: 2.6)
    XCTAssertEqual(c.interval(at: 2.8, idle: true), 0.8)
    c.trackControls(pointer: .zero, window: panel, at: 3)
    c.trackControls(pointer: button, window: panel, at: 4)
    XCTAssertEqual(c.interval(at: 4, idle: false), 0.06)
  }

  func testSlideWithoutVisibleTargetSkipsDragAndMissingPanel() {
    var transition = SpaceTransition()
    XCTAssertFalse(transition.sliding(center: nil, expected: 735, dragging: false, now: 1))
    XCTAssertFalse(transition.sliding(center: 103, expected: 735, dragging: true, now: 1))
    XCTAssertFalse(transition.settling(5, frame: screen, now: 1.01))
    XCTAssertTrue(transition.sliding(center: 103, expected: 735, dragging: false, now: 2))
    XCTAssertTrue(transition.settling(5, frame: screen, now: 2.1))
    XCTAssertFalse(transition.settling(5, frame: screen, now: 2.21))
  }
}
