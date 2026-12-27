import Cocoa
import Core

// Menus may open while the strip is hidden or showing an earlier selection.
// Resolve on the shared session queue and validate the window again before use.
extension Monitor {
  private func targetFocus() -> WindowFocus? {
    guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: codexID).first else { return nil }
    var probe = WindowProbe()
    _ = probe.target(Int(app.processIdentifier))
    return probe.snapshot.focus
  }

  func resolveTarget(readSettings: Bool = false,
    completion: @escaping @MainActor (Record?, String?, URL?) -> Void)
  {
    let fixed = pin
    let window = fixed == nil ? targetFocus() : nil
    let sample = Date(), store = self.store
    store.sessionQueue.async(qos: .userInitiated) { [weak self] in
      var chat = store.catalog.exportRecord(pinned: fixed) {
        guard let window else { return nil }
        return store.routes.poll(focus: window, home: Store.home, observedAt: sample)
      }
      var cwd: URL?
      if readSettings, let record = chat {
        let reader = store.activity.reader(for: record.url)
        // A menu must not resume a deferred deep scan on the tracking queue.
        let usage = reader.deferredURL == nil ? reader.read(record.url) : nil
        chat = record.resolvingSource(reader.confirmedSource)
        cwd = usage?.settings?.directory ?? record.settings?.directory
        if fixed == nil, let window,
          store.routes.poll(focus: window, home: Store.home, observedAt: sample) != record.id {
          chat = nil
        }
      }
      let result = chat, directory = cwd
      let title = result.flatMap { store.catalog.titles[$0.id] }
      RunLoop.main.perform(inModes: [.default, .eventTracking]) { [weak self] in
        MainActor.assumeIsolated {
          guard let self, !self.tracking.paused, self.pin == fixed else { return }
          guard let result, fixed != nil || self.targetFocus() == window else {
            completion(nil, nil, nil)
            return
          }
          completion(result, title, directory)
        }
      }
    }
  }
}
