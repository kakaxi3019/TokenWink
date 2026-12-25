import Cocoa
import Core

extension Monitor {
  func dismissRestoreHint() {
    restoreHint?.orderOut(nil)
    restoreHint = nil
  }

  func showRestoreHint() {
    guard defaults.bool(forKey: "hidden"), !defaults.bool(forKey: "restoreHintShown"),
      let button = item.button, let screen = button.window?.screen ?? NSScreen.main
    else { return }

    let title = NSTextField(labelWithString: tr("浮条已隐藏", "Bar hidden"))
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    title.textColor = palette.ink
    let message = NSTextField(labelWithString: tr(
      "点击菜单栏仪表盘图标，选择「显示浮条」",
      "Click the menu bar gauge and choose “Show bar”."))
    message.font = .systemFont(ofSize: 12)
    message.textColor = palette.secondary
    title.sizeToFit()
    message.sizeToFit()
    let icon = NSImageView(frame: NSRect(x: 13, y: 20, width: 22, height: 22))
    icon.image = button.image ?? NSImage(systemSymbolName: "info.circle", accessibilityDescription: nil)
    icon.imageScaling = .scaleProportionallyUpOrDown
    icon.contentTintColor = palette.blue
    title.setFrameOrigin(NSPoint(x: 44, y: 32))
    message.setFrameOrigin(NSPoint(x: 44, y: 12))

    let area = screen.visibleFrame.insetBy(dx: 10, dy: 10)
    let width = ceil(max(title.frame.width, message.frame.width)) + 58
    let anchor = button.window?.frame ?? .zero
    let center = anchor.intersects(screen.frame) ? anchor.midX : area.maxX
    let x = max(area.minX, min(center - width / 2, area.maxX - width))
    let frame = NSRect(x: x.rounded(), y: area.maxY - 62, width: width, height: 62)
    let hint = NSPanel(
      contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    hint.isOpaque = false
    hint.backgroundColor = .clear
    hint.hasShadow = true
    hint.ignoresMouseEvents = true
    hint.hidesOnDeactivate = false
    hint.level = .statusBar
    hint.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
    let content = NSView(frame: NSRect(origin: .zero, size: frame.size))
    content.wantsLayer = true
    content.layer?.cornerRadius = 14
    content.layer?.backgroundColor = palette.card.cgColor
    content.layer?.borderColor = palette.line.withAlphaComponent(0.12).cgColor
    content.layer?.borderWidth = 1
    for view in [icon, title, message] { content.addSubview(view) }
    hint.contentView = content
    restoreHint = hint
    hint.orderFrontRegardless()
    defaults.set(true, forKey: "restoreHintShown")

    DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self, weak hint] in
      guard let self, let hint, self.restoreHint === hint else { return }
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        self.dismissRestoreHint()
        return
      }
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.18
        hint.animator().alphaValue = 0
      } completionHandler: { [weak self] in
        self?.dismissRestoreHint()
      }
    }
  }
}
