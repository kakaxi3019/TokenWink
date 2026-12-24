// An illustrative chat window with real AppKit previews and synthetic counters.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let width = 1200
let height = 650
let output = URL(fileURLWithPath: "docs/demo.gif")
let mint = NSColor(srgbRed: 0.39, green: 0.94, blue: 0.78, alpha: 1)
let dim = NSColor(srgbRed: 0.65, green: 0.72, blue: 0.81, alpha: 1)
let ink = NSColor(srgbRed: 0.075, green: 0.10, blue: 0.15, alpha: 1)
let bars = ["other", "total", "turn"].map {
  NSImage(contentsOfFile: ".build/demo/\($0)/preview.png")!
}
let detail = NSImage(contentsOfFile: ".build/demo/turn/details.png")!
let icon = NSImage(contentsOfFile: "docs/icon.png")!
let frames: [(Int, CGFloat, CGFloat, Double)] = [
  // Action, pointer x/y, hold in seconds. Coordinates start at the bottom left.
  (0, 247, 340, 1.3), (0, 220, 320, 0.09), (0, 205, 291, 0.1),
  (1, 205, 291, 0.18), (2, 205, 291, 1.75),
  (3, 205, 291, 0.55), (3, 220, 225, 0.08), (3, 239, 132, 0.08),
  (3, 202, 61, 0.1), (4, 202, 61, 0.2), (5, 277, 27, 1.9),
  (6, 277, 27, 0.45), (6, 416, 31, 0.08), (6, 565, 43, 0.08),
  (6, 735, 60, 0.27), (7, 735, 60, 3.6), (6, 790, 19, 0.4),
]
let dest = CGImageDestinationCreateWithURL(
  output as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(
  dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: NSColor) {
  color.setFill()
  NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).fill()
}
func label(
  _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
  _ color: NSColor = .white, _ weight: NSFont.Weight = .medium
) {
  (text as NSString).draw(
    at: NSPoint(x: x, y: y),
    withAttributes: [
      .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
    ])
}
func image(_ img: NSImage, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat) {
  img.draw(in: NSRect(x: x, y: y, width: w, height: w * img.size.height / img.size.width))
}
for (index, frame) in frames.enumerated() {
  let (action, x, y, hold) = frame
  let shot = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: shot)!
  box(0, 0, 1200, 650, 0, NSColor(srgbRed: 0.09, green: 0.20, blue: 0.24, alpha: 1))
  image(icon, 48, 564, 64)
  label("TokenBar", 120, 578, 31, .white, .bold)
  let step = action < 3 ? 0 : action < 6 ? 1 : 2
  for (i, text) in ["Follow chat", "Click to switch", "Hover for details"].enumerated() {
    let left = CGFloat([410, 639, 884][i])
    let active = step == i
    box(
      left, 572, CGFloat([210, 226, 264][i]), 48, 24,
      active ? mint : NSColor.white.withAlphaComponent(0.07))
    label("\(i + 1)   " + text, left + 24, 583, 21, active ? ink : dim, .semibold)
  }
  // Window and sidebar
  box(48, 104, 1104, 438, 24, ink)
  box(49, 105, 1102, 436, 23, NSColor.white.withAlphaComponent(0.025))
  for (i, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
    box(78 + CGFloat(i * 25), 502, 14, 14, 7, color)
  }
  label("Codex", 180, 493, 24, .white, .semibold)
  box(352, 105, 1, 436, 0, NSColor.white.withAlphaComponent(0.12))
  label("Recent chats", 86, 410, 20, dim)
  let first = action == 0
  let chats = ["Review the API", "Build a dashboard"]
  for (i, text) in chats.enumerated() {
    let selected = (i == 0) == first
    let base = CGFloat(340 - 58 * i)
    if selected { box(68, base - 11, 264, 49, 12, mint.withAlphaComponent(0.13)) }
    label(text, 86, base, 22, selected ? mint : dim, .semibold)
  }
  label("Sample data", 86, 140, 18, dim)
  if action != 7 {
    label(chats[first ? 0 : 1], 393, 491, 23, .white, .semibold)
    box(601, 379, 503, 58, 20, NSColor.white.withAlphaComponent(0.08))
    label(
      first ? "Check the API for pagination bugs." : "Add a weekly chart to the dashboard.",
      624, 395, 23)
    label(
      first
        ? "Fixed an off-by-one error on the last page." : "Added a chart with a weekly breakdown.",
      395, 303, 25)
    label(first ? "6 tests passed" : "12 tests passed", 395, 258, 21, mint)
    box(390, 132, 718, 79, 19, NSColor.white.withAlphaComponent(0.065))
    label("Ask for a follow-up", 416, 159, 22, dim)
    label("↑", 1052, 158, 26, .white, .bold)
  }
  let bar = bars[first ? 0 : action < 4 ? 1 : 2]
  let w = 1050 * bar.size.width / bars[2].size.width
  image(bar, (1200 - w) / 2, 44, w)
  if action == 7 { image(detail, 550, 94, 402) }
  if action == 1 || action == 4 {
    let pulse = NSBezierPath(ovalIn: NSRect(x: x - 24, y: y - 24, width: 48, height: 48))
    mint.setStroke()
    pulse.lineWidth = 4
    pulse.stroke()
  }
  let pointer = NSBezierPath()
  pointer.move(to: CGPoint(x: x, y: y))
  for (dx, dy) in [(2, -28), (9, -21), (15, -33), (21, -30), (15, -18), (25, -18)] {
    pointer.line(to: CGPoint(x: x + CGFloat(dx), y: y + CGFloat(dy)))
  }
  pointer.close()
  NSColor.black.setStroke()
  pointer.lineWidth = 3
  pointer.stroke()
  NSColor.white.setFill()
  pointer.fill()
  NSGraphicsContext.restoreGraphicsState()
  if [0, 4, 10, 15].contains(index) {
    try shot.representation(using: .png, properties: [:])!.write(
      to: URL(fileURLWithPath: ".build/demo/frame-\(index).png"))
  }
  CGImageDestinationAddImage(
    dest, shot.cgImage!,
    [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: hold]] as CFDictionary)
}
precondition(CGImageDestinationFinalize(dest))
