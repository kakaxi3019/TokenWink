import Cocoa
import Core

enum Startup {
  static let home = FileManager.default.homeDirectoryForCurrentUser
  static let file = home.appendingPathComponent("Library/LaunchAgents/\(Installation.label).plist")
  static var configured: Bool { FileManager.default.fileExists(atPath: file.path) }

  static func change(enable: Bool) throws {
    let fm = FileManager.default
    let domain = "gui/\(getuid())"
    let service = domain + "/" + Installation.label
    func launch(_ args: String...) throws -> Bool {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
      process.arguments = args
      process.standardOutput = FileHandle.nullDevice
      try process.run()
      process.waitUntilExit()
      return process.terminationStatus == 0
    }
    guard (try? fm.destinationOfSymbolicLink(atPath: file.path)) == nil,
      enable != configured
    else { throw CocoaError(.fileWriteFileExists) }
    if enable {
      guard let tool = Installation.watcher(app: Bundle.main.bundleURL, home: home),
        fm.isExecutableFile(atPath: tool.path), try !launch("print", service)
      else { throw CocoaError(.fileNoSuchFile) }
      try fm.createDirectory(
        at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
      let data = try Installation.agent(tool)
      try data.write(to: file, options: .withoutOverwriting)
      do {
        guard try launch("bootstrap", domain, file.path) else { throw CocoaError(.executableLoad) }
      } catch {
        if (try? Data(contentsOf: file)) == data { try? fm.removeItem(at: file) }
        throw error
      }
    } else {
      guard Installation.owns(try Data(contentsOf: file), home: home) else {
        throw CocoaError(.fileReadCorruptFile)
      }
      let running = try launch("print", service)
      if running, try !launch("bootout", service) { throw CocoaError(.executableLoad) }
      do { try fm.removeItem(at: file) } catch {
        if running { _ = try? launch("bootstrap", domain, file.path) }
        throw error
      }
    }
  }
}

extension Monitor {
  private func notice(_ title: String, _ detail: String, release: Bool = false) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    if release { alert.addButton(withTitle: tr("查看 GitHub 发布页", "View GitHub release")) }
    alert.addButton(withTitle: tr("关闭", "Close"))
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn, release {
      NSWorkspace.shared.open(
        URL(string: "https://github.com/kakaxi3019/TokenBar/releases/latest")!)
    }
  }

  func toggleStartup(enable: Bool) {
    guard !changingStartup else { return }
    changingStartup = true
    DispatchQueue.global(qos: .utility).async {
      let success = (try? Startup.change(enable: enable)) != nil
      DispatchQueue.main.async {
        self.changingStartup = false
        if !success {
          self.notice(
            tr("无法更改随启设置", "Couldn’t change startup settings"),
            tr(
              "请确认 TokenBar.app 位于应用程序文件夹，并检查系统的登录项与后台活动设置。",
              "Keep TokenBar.app in Applications and check Login Items & Background Activity."))
        }
      }
    }
  }

  func checkRelease() {
    guard !checkingRelease else { return }
    checkingRelease = true
    let config = URLSessionConfiguration.ephemeral
    config.timeoutIntervalForResource = 10
    config.httpShouldSetCookies = false
    config.urlCredentialStorage = nil
    let session = URLSession(configuration: config)
    let url = URL(string: "https://api.github.com/repos/kakaxi3019/TokenBar/releases/latest")!
    session.dataTask(with: url) { data, response, _ in
      struct Release: Decodable { let tag_name: String }
      let tag =
        (response as? HTTPURLResponse)?.statusCode == 200
        ? data.flatMap { try? JSONDecoder().decode(Release.self, from: $0).tag_name } : nil
      DispatchQueue.main.async {
        self.checkingRelease = false
        let version = self.version
        guard let tag, let newer = Installation.newer(tag, than: version) else {
          self.notice(
            tr("无法检查更新", "Couldn’t check for updates"),
            tr("请稍后重试，或直接访问 GitHub。", "Try again later or visit GitHub."), release: true)
          return
        }
        self.notice(
          newer
            ? tr("发现新版本 ", "Update available ") + tag
            : tr("已是最新版本", "You’re up to date"), "TokenBar \(version)", release: newer)
      }
    }.resume()
    session.finishTasksAndInvalidate()
  }
}
