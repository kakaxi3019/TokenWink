import Cocoa
import Core

// Full and top paths start at bottom center. Reverse vertically for the lower half.
private final class QuotaArc {
  enum Span { case full, top, bottom }
  private var span: Span?
  private let stroke = CAShapeLayer()
  private var lastLeft: Double?
  private var light = false
  private var breathing = false

  func update(on host: CALayer, left: Double?, span: Span, palette: Palette, reduceMotion: Bool) {
    let pulse = left.map { $0 > 0 && Guidance.quotaLevel($0) == .critical && !reduceMotion } ?? false
    guard lastLeft != left || breathing != pulse
      || (left != nil && (self.light != palette.light || self.span != span || stroke.frame != host.bounds))
    else { return }
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    defer { CATransaction.commit() }
    lastLeft = left
    self.light = palette.light
    if breathing != pulse {
      breathing = pulse
      if pulse {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0.59
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        fade.duration = 1.9
        fade.autoreverses = true
        fade.repeatCount = .infinity
        stroke.add(fade, forKey: "quotaPulse")
      } else {
        stroke.removeAnimation(forKey: "quotaPulse")
      }
    }
    guard let left else {
      stroke.removeFromSuperlayer()
      return
    }
    if stroke.superlayer == nil {
      stroke.fillColor = nil
      host.addSublayer(stroke)
    }
    if stroke.frame != host.bounds || self.span != span {
      self.span = span
      stroke.lineCap = span == .full ? .round : .butt
      stroke.frame = host.bounds
      let box = stroke.bounds.insetBy(dx: 1, dy: 1)
      let r = min(14, box.height / 2)
      let path = CGMutablePath()
      let start = span == .bottom ? box.maxY : box.minY
      let end = span == .bottom ? box.minY : box.maxY
      path.move(to: CGPoint(x: box.midX, y: start))
      let corners = [
        CGPoint(x: box.maxX, y: start), CGPoint(x: box.maxX, y: end),
        CGPoint(x: box.minX, y: end), CGPoint(x: box.minX, y: start),
      ]
      for i in corners.indices {
        path.addArc(tangent1End: corners[i], tangent2End: corners[(i + 1) % 4], radius: r)
      }
      path.closeSubpath()
      stroke.path = path
    }
    stroke.strokeColor = palette.quotaTint(left).cgColor
    stroke.opacity = left == 0 ? 0.42 : 1
    stroke.lineWidth = left == 0 ? 1.2 : 1.85
    let extent = (left == 0 ? 100 : left) / (span == .full ? 200 : 400)
    stroke.strokeStart = 0.5 - extent
    stroke.strokeEnd = 0.5 + extent
  }
}

final class QuotaBorder {
  private let upper = QuotaArc()
  private let lower = QuotaArc()

  func update(on host: CALayer, windows: [Quota.Window], at now: Date, palette: Palette, reduceMotion: Bool) {
    let dual = windows.count == 2
    func left(_ window: Quota.Window?) -> Double? {
      guard let window, window.reset > now else { return nil }
      return window.left
    }
    upper.update(on: host, left: left(windows.first), span: dual ? .top : .full,
      palette: palette, reduceMotion: reduceMotion)
    lower.update(on: host, left: dual ? left(windows.last) : nil, span: .bottom,
      palette: palette, reduceMotion: reduceMotion)
  }
}

extension Monitor {
  func updateQuotaBorder(at now: Date) {
    guard let layer = bar.layer else { return }
    let visible = quotaBorderEnabled && data != nil && (preview || panel.isVisible)
    var windows: [Quota.Window] = []
    borderDeadline = .distantFuture
    if let quota {
      let periods = quota.currentWindows(for: source, at: now)
      for window in periods where window.reset > now {
        borderDeadline = min(borderDeadline, window.reset)
      }
      if !periods.isEmpty { borderDeadline = min(borderDeadline, quota.timestamp.addingTimeInterval(900)) }
      if visible { windows = periods }
    }
    quotaBorder.update(on: layer, windows: windows, at: now, palette: palette,
      reduceMotion: preview || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
  }
}
