import Cocoa

package enum DisplayLayout {
  // Keep the previous display through a narrow band around the halfway point.
  package static func index(for window: CGRect, screens: [CGRect], previous: CGRect?) -> Int? {
    func area(_ i: Int) -> CGFloat {
      let overlap = screens[i].intersection(window)
      return overlap.width * overlap.height
    }
    guard let best = screens.indices.max(by: { area($0) < area($1) }), area(best) > 0 else { return nil }
    if let previous, let old = screens.firstIndex(of: previous), area(old) >= 0.8 * area(best) {
      return old
    }
    return best
  }

  package static func fit(_ rect: CGRect, in area: CGRect) -> CGRect {
    CGRect(x: max(area.minX, min(rect.minX, area.maxX - rect.width)),
      y: max(area.minY, min(rect.minY, area.maxY - rect.height)),
      width: rect.width, height: rect.height)
  }

  package static func centered(_ size: CGSize, on area: CGRect) -> CGRect {
    fit(CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2,
      width: size.width, height: size.height), in: area)
  }

  package static func card(_ size: CGSize, near bar: CGRect, in area: CGRect) -> CGRect {
    let below = bar.minY - area.minY, above = area.maxY - bar.maxY
    let y = below >= size.height + 8 || below > above ? bar.minY - size.height - 8 : bar.maxY + 8
    return fit(CGRect(origin: CGPoint(x: bar.midX - size.width / 2, y: y), size: size), in: area)
  }

  // Only extend foreground visibility when another display clearly has focus.
  package static func independent(screen: CGRect, window: CGRect, front: CGRect?, above: [CGRect]) -> Bool {
    guard let front, !front.intersects(screen), screen.contains(window) else { return false }
    return !above.contains { $0.intersects(window) }
  }
}

package struct WindowFocus: Equatable {
  package let id: CGWindowID
  package let title: String?
  package let copies: Int
  package let count: Int
  // Empty on the single-window path. Only compare peers from the same snapshot.
  package var peers: [CGWindowID] = []

  // A new foreground sibling can appear seconds before its first local route.
  // This affects the hint only, never which chat is selected.
  package func appeared(after old: WindowFocus?) -> Bool {
    guard let old else { return false }
    return id != 0 && old.id != id && count > old.count
      && !old.peers.contains(id) && peers.contains(old.id)
  }

  package func unresolved(after elapsed: TimeInterval, opening: Bool) -> Waiting {
    guard count > 1 else { return .openChat }
    return elapsed < (opening ? FollowCadence.openingGrace : 2) ? .identifying : .unconfirmed
  }
}

package struct DesktopSnapshot {
  package private(set) var focus: WindowFocus?
  package var boundary: CGWindowID { multiple ? kCGNullWindowID : anchor }
  package init() {}
  private var anchor = kCGNullWindowID
  package private(set) var multiple = false
  package private(set) var above = [CGRect]()
  package private(set) var foreground: CGRect?
  package private(set) var sameWindow = false
  package private(set) var stripCenterX: CGFloat?

  // One ordered snapshot supplies the target, competing windows and occlusion checks.
  // Electron window IDs in route logs are not CGWindowIDs.
  package mutating func read(_ list: NSArray, pid: Int, other: pid_t?, top: CGFloat,
    stripID: CGWindowID = 0) -> CGRect? {
    stripCenterX = nil
    above.removeAll(keepingCapacity: true)
    foreground = nil
    multiple = false
    var target: CGRect?
    var title: String?
    var copies = 0, count = 0
    var peers = [CGWindowID]()
    let own = Int(getpid())
    for case let w as NSDictionary in list {
      guard let owner = w["kCGWindowOwnerPID"] as? Int else { continue }
      if owner == own {
        if stripID != 0, w["kCGWindowNumber"] as? CGWindowID == stripID,
          let b = w["kCGWindowBounds"] as? [String: Any] {
          stripCenterX = CGRect(dictionaryRepresentation: b as CFDictionary)?.midX
        }
        continue
      }
      guard let layer = w["kCGWindowLayer"] as? Int, layer >= 0,
        w["kCGWindowIsOnscreen"] as? Bool == true else { continue }
      if owner == pid, let r = Self.bounds(w, pid: pid) {
        count += 1
        let name = w["kCGWindowName"] as? String
        if target != nil {
          peers.append(w["kCGWindowNumber"] as? CGWindowID ?? kCGNullWindowID)
          multiple = true
          if title == name { copies += 1 }
          continue
        }
        title = name
        copies = 1
        let id = w["kCGWindowNumber"] as? CGWindowID ?? kCGNullWindowID
        sameWindow = anchor != kCGNullWindowID && id == anchor
        anchor = id
        target = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
      } else if other != nil, target == nil, layer < CGWindowLevelForKey(.dockWindow),
        let b = w["kCGWindowBounds"] as? [String: Any],
        let r = CGRect(dictionaryRepresentation: b as CFDictionary), !r.isEmpty,
        (w["kCGWindowAlpha"] as? Double ?? 1) > 0 {
        let frame = CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height)
        if layer == 0 && other == pid_t(owner) && foreground == nil { foreground = frame }
        above.append(frame)
      }
    }
    focus = target == nil ? nil : WindowFocus(id: anchor, title: title, copies: copies, count: count, peers: peers)
    return target
  }

  static func allWindowsVisible(pid: Int, ids: Set<CGWindowID>) -> Bool {
    guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], 0) as NSArray?
    else { return false }
    var seen = 0
    for case let w as NSDictionary in list where w["kCGWindowOwnerPID"] as? Int == pid
      && w["kCGWindowLayer"] as? Int == 0 {
      guard let b = w["kCGWindowBounds"] as? [String: Any],
        let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 380, r.height > 260 else { continue }
      guard w["kCGWindowIsOnscreen"] as? Bool == true,
        let id = w["kCGWindowNumber"] as? CGWindowID, ids.contains(id) else { return false }
      seen += 1
    }
    return seen == ids.count
  }

  package static func bounds(_ w: NSDictionary, pid: Int) -> CGRect? {
    guard w["kCGWindowOwnerPID"] as? Int == pid, w["kCGWindowLayer"] as? Int == 0,
      w["kCGWindowIsOnscreen"] as? Bool == true, let b = w["kCGWindowBounds"] as? [String: Any],
      let r = CGRect(dictionaryRepresentation: b as CFDictionary), r.width > 380, r.height > 260
    else { return nil }
    return r
  }
}

// Spaces briefly puts a new, screen-sized animation window ahead of the real one.
// Require stability only for that case, never for an ordinary window switch.
package struct SpaceTransition {
  private var pending: (id: CGWindowID, start: TimeInterval)?
  private var pausedAt: TimeInterval?
  private var candidate: (id: CGWindowID, frame: CGRect, since: TimeInterval)?
  package init() {}

  package mutating func pause(at now: TimeInterval) {
    pausedAt = now
    candidate = nil
  }

  // The compositor can start sliding our panel before Codex's temporary
  // window appears. Compare with the actual panel, including any drag offset.
  package mutating func sliding(center: CGFloat?, expected: CGFloat, dragging: Bool,
    now: TimeInterval) -> Bool {
    guard !dragging, let center, abs(center - expected) > 12 else { return false }
    pause(at: now)
    return true
  }

  package mutating func settling(_ id: CGWindowID, frame: CGRect, now: TimeInterval) -> Bool {
    guard let pausedAt else { return false }
    if now - pausedAt < 0.65 {
      guard let candidate, candidate.id == id, candidate.frame == frame else {
        self.candidate = (id, frame, now)
        return true
      }
      if now - candidate.since < 0.10 { return true }
    }
    self.pausedAt = nil
    candidate = nil
    return false
  }

  package mutating func deferWindow(_ id: CGWindowID, previous: CGWindowID?,
    frame: CGRect, screen: CGRect, now: TimeInterval) -> Bool {
    // macOS slides the temporary window sideways. Its origin may already
    // be off screen, even while its size still matches the display.
    let screenSized = abs(frame.width - screen.width) <= 1 && abs(frame.height - screen.height) <= 1
    guard let previous, previous != id, screenSized || frame.insetBy(dx: -1, dy: -1).contains(screen) else {
      pending = nil
      return false
    }
    if let pending, pending.id == id { return now - pending.start < 0.65 }
    pending = (id, now)
    return true
  }
}

// Monotonic deadlines, driven by the existing tracking timer. A change in
// geometry can briefly increase position checks without rescanning usage.
package struct FollowCadence {
  fileprivate static let openingGrace: TimeInterval = 5
  private var windowUntil: TimeInterval = 0
  private var spaceUntil: TimeInterval = 0
  private var resumeUntil: TimeInterval = 0
  private var motionUntil: TimeInterval = 0
  private var nearControls = false

  package init() {}

  package mutating func switched(at now: TimeInterval, opening: Bool = false) {
    windowUntil = now + (opening ? Self.openingGrace : 3.5)
  }

  package mutating func resumed(at now: TimeInterval) {
    resumeUntil = now + 0.7
  }

  package func resuming(at now: TimeInterval) -> Bool { now < resumeUntil }

  // The green button can start a Space slide before the workspace notification.
  // A pointer entering the window controls only speeds up geometry checks once.
  package mutating func trackControls(pointer: CGPoint, window: CGRect, at now: TimeInterval) {
    let near = (0...90).contains(pointer.x - window.minX)
      && (0...60).contains(window.maxY - pointer.y)
    if near && !nearControls { changingSpace(at: now) }
    nearControls = near
  }

  package mutating func changingSpace(at now: TimeInterval) {
    spaceUntil = now + 0.7
  }

  // Actual frame changes, not a held mouse button, sustain the short burst.
  // Selecting text or dragging the strip itself must not start it.
  package mutating func moved(at now: TimeInterval) {
    motionUntil = now + 0.20
  }

  package func interval(at now: TimeInterval, idle: Bool, conserving: Bool = false) -> TimeInterval {
    if now < spaceUntil { return 0.06 }
    if now < motionUntil { return conserving ? 0.08 : 0.05 }
    if now < windowUntil || resuming(at: now) { return 0.12 }
    if idle && conserving { return 1.6 }
    return idle ? 0.8 : 0.4
  }

  // Skip only the redundant geometry tick between two full usage checks.
  // Time jumps and a missing idle signal must fall back to a fresh probe.
  package func reuseGeometry(at now: TimeInterval, age: TimeInterval,
    nextReadIn: TimeInterval, idleSeconds: @autoclosure () -> TimeInterval) -> Bool {
    guard (0..<1.5).contains(age), nextReadIn > 0, now >= motionUntil, now >= spaceUntil,
      !probing(at: now), !resuming(at: now)
    else { return false }
    let quiet = idleSeconds()
    return quiet.isFinite && quiet >= 3
  }

  package func probing(at now: TimeInterval) -> Bool { now < windowUntil }
}
