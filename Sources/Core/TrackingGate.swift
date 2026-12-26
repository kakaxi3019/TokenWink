import AppKit

// Sleep, display power and user sessions can overlap. A wake notification alone
// must not restart a scan while the screen is still locked.
package final class TrackingGate: NSObject {
  private static let workspaceEvents: [(pause: Notification.Name, resume: Notification.Name)] = [
    (NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification),
    (NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification),
    (NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification),
  ]
  // Extra signals for a lock that doesn't switch users or put the displays to sleep.
  private static let lock = Notification.Name("com.apple.screenIsLocked")
  private static let unlock = Notification.Name("com.apple.screenIsUnlocked")
  private var reasons = Set<Notification.Name>()
  package var paused: Bool { !reasons.isEmpty }
  package override init() { super.init() }
  package var onChange: (() -> Void)?

  package func observe() {
    let workspace = NSWorkspace.shared.notificationCenter
    for pair in Self.workspaceEvents {
      for name in [pair.pause, pair.resume] {
        workspace.addObserver(self, selector: #selector(receive), name: name, object: nil)
      }
    }
    for name in [Self.lock, Self.unlock] {
      DistributedNotificationCenter.default().addObserver(
        self, selector: #selector(receive), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }
    if CGDisplayIsAsleep(CGMainDisplayID()) != 0 {
      reasons.insert(NSWorkspace.screensDidSleepNotification)
    }
  }

  @objc func receive(_ note: Notification) {
    let wasPaused = paused
    if note.name == Self.lock {
      reasons.insert(Self.lock)
    } else if note.name == Self.unlock {
      reasons.remove(Self.lock)
    } else {
      for pair in Self.workspaceEvents {
        if note.name == pair.pause { reasons.insert(pair.pause) }
        if note.name == pair.resume { reasons.remove(pair.pause) }
      }
    }
    if wasPaused != paused { onChange?() }
  }
}
