import Cocoa

let bundle = "com.openai.codex"
let center = NSWorkspace.shared.notificationCenter
let dest = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
  .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func start() {
  if !NSRunningApplication.runningApplications(
    withBundleIdentifier: "io.github.kakaxi3019.TokenBar"
  ).isEmpty {
    return
  }
  let options = NSWorkspace.OpenConfiguration()
  options.activates = false
  NSWorkspace.shared.openApplication(at: dest, configuration: options) { _, error in
    if let e = error { NSLog("%@", e.localizedDescription) }
  }
}
let listener = center.addObserver(
  forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
) { n in
  if (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
    == bundle
  {
    start()
  }
}
if !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty { start() }
RunLoop.main.run()
