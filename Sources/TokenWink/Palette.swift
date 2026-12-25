import Cocoa
import Core

enum StripTheme: String, CaseIterable {
  case system, light, dark

  var title: String {
    switch self {
    case .system: return tr("跟随系统", "System")
    case .light: return tr("浅色", "Light")
    case .dark: return tr("深色", "Dark")
    }
  }

  func palette(for appearance: NSAppearance) -> Palette {
    let isLight =
      self == .system
      ? appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua : self == .light
    return isLight ? .day : .night
  }
}

// Main-thread AppKit resources. Each palette keeps its own pin and last ring.
final class Palette {
  static let day = Palette(light: true)
  static let night = Palette(light: false)
  let light: Bool
  let ink, secondary, muted, line, background, card, badge: NSColor
  let mint, gold, blue, lilac, cyanContext, yellow, coral: NSColor

  private init(light: Bool) {
    self.light = light
    func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> NSColor {
      NSColor(
        srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
        blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    ink = light ? rgb(0x1a2430) : .white
    secondary = light ? rgb(0x546170) : rgb(0xbac7d6)
    muted = light ? rgb(0x596777) : rgb(0xa6b5c7)
    line = light ? .black : .white
    background = light ? rgb(0xfbfcff, 0.96) : rgb(0x131820, 0.88)
    card = light ? rgb(0xfeffff, 0.99) : rgb(0x11151c, 0.99)
    badge = light ? rgb(0x8f570f) : rgb(0xffd175)
    mint = light ? rgb(0x00765e) : rgb(0x6bf0bf)
    gold = light ? rgb(0xa35413) : rgb(0xffbd70)
    blue = light ? rgb(0x2069ac) : rgb(0x8cccff)
    lilac = light ? rgb(0x7053a6) : rgb(0xc9baff)
    cyanContext = light ? rgb(0x05719d) : rgb(0x5cdeff)
    yellow = light ? rgb(0x85600a) : rgb(0xffde7a)
    coral = light ? rgb(0xba3942) : rgb(0xff8c82)
  }

  func quotaTint(_ left: Double) -> NSColor {
    switch Guidance.quotaLevel(left) {
    case .normal, .watch: return mint
    case .warning: return gold
    case .critical: return coral
    }
  }

  // Reserve coral for the same critical threshold as the menu and card.
  func contextTint(_ left: Double) -> NSColor {
    let from: NSColor
    let to: NSColor
    let amount: Double
    switch left {
    case 60...: return cyanContext
    case 30...: (from, to, amount) = (yellow, cyanContext, (left - 30) / 30)
    case 15...: (from, to, amount) = (gold, yellow, (left - 15) / 15)
    default: return Guidance.contextLevel(left) == .critical ? coral : gold
    }
    return NSColor(
      srgbRed: from.redComponent + (to.redComponent - from.redComponent) * amount,
      green: from.greenComponent + (to.greenComponent - from.greenComponent) * amount,
      blue: from.blueComponent + (to.blueComponent - from.blueComponent) * amount, alpha: 1)
  }

  lazy var pinIcon: NSAttributedString? = {
    let label = tr("已锁定会话", "Pinned chat")
    let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
      .applying(.init(paletteColors: [gold]))
    guard
      let symbol = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: label)?
        .withSymbolConfiguration(config)
    else { return nil }
    let attachment = NSTextAttachment()
    attachment.image = symbol
    attachment.bounds = NSRect(x: 0, y: -2, width: symbol.size.width, height: symbol.size.height)
    return NSAttributedString(attachment: attachment)
  }()

  lazy var divider = NSAttributedString(
    string: "  │  ",
    attributes: [
      .font: NSFont.systemFont(ofSize: 10),
      .foregroundColor: line.withAlphaComponent(light ? 0.2 : 0.28),
    ])

  // One cached decorative ring. The adjacent text carries the precise percentage.
  private var lastRing: (percent: Int, critical: Bool, icon: NSAttributedString)?
  func ring(_ context: ContextUsage) -> NSAttributedString {
    let remaining = context.remainingPercent
    let percent = Int(context.usedPercent.rounded())
    // The arc is pixel-limited, but rounding 5.4% to 5 must never trigger a red ring.
    let critical = Guidance.contextLevel(remaining) == .critical
    if let lastRing, lastRing.percent == percent, lastRing.critical == critical {
      return lastRing.icon
    }
    let trackColor = line.withAlphaComponent(light ? 0.11 : 0.2)
    let fill = contextTint(remaining)
    let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { _ in
      let track = NSBezierPath(ovalIn: NSRect(x: 1.5, y: 1.5, width: 9, height: 9))
      track.lineWidth = 2
      trackColor.setStroke()
      track.stroke()
      if percent == 100 {
        fill.setStroke()
        track.stroke()
      } else if percent > 0 {
        let arc = NSBezierPath()
        arc.appendArc(
          withCenter: NSPoint(x: 6, y: 6), radius: 4.5, startAngle: 90,
          endAngle: 90 - CGFloat(percent) * 3.6, clockwise: true)
        arc.lineWidth = 2
        fill.setStroke()
        arc.stroke()
      }
      return true
    }
    let attachment = NSTextAttachment()
    attachment.image = image
    attachment.bounds = NSRect(x: 0, y: -1.5, width: 12, height: 12)
    let icon = NSAttributedString(attachment: attachment)
    lastRing = (percent, critical, icon)
    return icon
  }
}

extension Monitor {
  func applyTheme() {
    palette = theme.palette(for: bar.effectiveAppearance)
    bar.layer?.backgroundColor = palette.background.cgColor
    bar.layer?.borderColor = palette.line.withAlphaComponent(0.16).cgColor
    card.palette = palette
    card.needsDisplay = true
  }
}
