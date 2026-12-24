// Native preview snapshots only. Never read session data or the user's screen.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let frames = [
  ("total", "Follow your chat", "See input, cache hits and output.", "Hover for a breakdown."),
  (
    "turn", "Focus on one turn", "Click to switch from session totals",
    "to the latest prompt and its calls."
  ),
  (
    "other", "Switch providers", "Local and custom models keep",
    "their own usage, without plan data."
  ),
  ("warn", "Keep your place", "Running low on context?", "Right-click for handoff tools."),
]
let output = URL(fileURLWithPath: "docs/demo.gif")
let dest = CGImageDestinationCreateWithURL(
  output as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(
  dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (index, frame) in frames.enumerated() {
  let (name, title, first, second) = frame
  let bitmap = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1160, pixelsHigh: 580, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
  let canvas = CGRect(x: 0, y: 0, width: 1160, height: 580)
  NSGradient(
    starting: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.17, alpha: 1),
    ending: NSColor(srgbRed: 0.11, green: 0.20, blue: 0.26, alpha: 1))!.draw(in: canvas, angle: 25)
  let accent = NSColor(srgbRed: 0.45, green: 0.95, blue: 0.79, alpha: 1)
  func label(
    _ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor,
    _ weight: NSFont.Weight
  ) {
    (string as NSString).draw(
      at: CGPoint(x: x, y: y),
      withAttributes: [
        .foregroundColor: color, .font: NSFont.systemFont(ofSize: size, weight: weight),
      ])
  }
  func display(_ path: String, x: CGFloat?, y: CGFloat, maxWidth: CGFloat, maxHeight: CGFloat) {
    let image = NSImage(contentsOfFile: path)!
    let ratio = min(maxWidth / image.size.width, maxHeight / image.size.height)
    let width = image.size.width * ratio
    image.draw(
      in: CGRect(x: x ?? (1160 - width) / 2, y: y, width: width, height: image.size.height * ratio))
  }
  display("docs/icon.png", x: 55, y: 434, maxWidth: 74, maxHeight: 74)
  label("TokenBar", 137, 452, 30, accent, .semibold)
  label(title, 60, 315, 44, .white, .bold)
  for (i, line) in [first, second].enumerated() {
    label(line, 62, 260 - CGFloat(i) * 34, 25, NSColor.white.withAlphaComponent(0.8), .regular)
  }
  for i in frames.indices {
    (i == index ? accent : NSColor.white.withAlphaComponent(0.18)).setFill()
    NSBezierPath(
      roundedRect: NSRect(x: 64 + CGFloat(i) * 46, y: 160, width: 36, height: 6), xRadius: 3,
      yRadius: 3
    ).fill()
  }
  let folder = ".build/demo/" + name + "/"
  display(folder + "details.png", x: 655, y: 111, maxWidth: 440, maxHeight: 448)
  display(folder + "preview.png", x: nil, y: 32, maxWidth: 1090, maxHeight: 48)
  NSGraphicsContext.restoreGraphicsState()
  CGImageDestinationAddImage(
    dest, bitmap.cgImage!,
    [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 3.2]] as CFDictionary)
}
precondition(CGImageDestinationFinalize(dest))
