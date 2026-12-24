// Run from the repository root with "swift scripts/icon.swift".
import AppKit

func color(_ rgb: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func icon(_ size: Int) throws -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  let ctx = NSGraphicsContext(bitmapImageRep: rep)!
  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  NSGraphicsContext.current = ctx
  ctx.cgContext.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
  let tile = NSBezierPath(
    roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
  NSGradient(starting: color(0x0b1122), ending: color(0x223656))!.draw(in: tile, angle: 75)
  NSColor.white.withAlphaComponent(0.12).setStroke()
  tile.lineWidth = 6
  tile.stroke()
  func capsule(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ a: Int, _ b: Int) {
    let r = min(w, h) / 2
    let path = NSBezierPath(
      roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    NSGradient(starting: color(a), ending: color(b))!.draw(in: path, angle: 65)
  }
  capsule(216, 638, 592, 132, 0x48dfca, 0x95f9df)
  capsule(272, 382, 124, 208, 0x488fe9, 0x86dafa)
  capsule(450, 246, 124, 344, 0x34c3ac, 0x7af5cf)
  capsule(628, 466, 124, 124, 0xa191fa, 0xd5caff)
  return rep.representation(using: .png, properties: [:])!
}
let folder = URL(fileURLWithPath: ".build/TokenBar.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
  for scale in 1...2 {
    let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
    let data = try icon(size * scale)
    try data.write(to: folder.appendingPathComponent(name))
    if size == 128 && scale == 2 { try data.write(to: URL(fileURLWithPath: "docs/icon.png")) }
  }
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", folder.path, "-o", "assets/TokenBar.icns"]
try task.run()
task.waitUntilExit()
exit(task.terminationStatus)
