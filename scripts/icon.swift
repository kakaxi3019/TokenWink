// Run from the repository root with "swift scripts/icon.swift".
import AppKit

func color(_ rgb: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
    blue: CGFloat(rgb & 255) / 255, alpha: 1)
}

func icon(_ size: Int, wink: CGFloat = 1) throws -> Data {
  let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: size >= 512 ? 16 : 8,
    samplesPerPixel: 4,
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
  // Collapse the two rounded strokes to a dot for the open-eye pose.
  let eye = NSBezierPath()
  func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
    NSPoint(x: 692 + x * wink, y: 524 + y * wink)
  }
  eye.move(to: point(40, 49))
  eye.curve(to: point(-43, 0), controlPoint1: point(9, 39), controlPoint2: point(-21, 21))
  eye.curve(to: point(44, -34), controlPoint1: point(-10, 0), controlPoint2: point(19, -13))
  eye.lineWidth = 124 - 80 * wink
  eye.lineCapStyle = .round
  eye.lineJoinStyle = .round
  color(0xbcaaff).set()
  if wink == 0 {
    NSBezierPath(ovalIn: NSRect(x: 630, y: 462, width: 124, height: 124)).fill()
  } else {
    eye.stroke()
  }
  if size < 512 { return rep.representation(using: .png, properties: [:])! }
  // Render large gradients at higher precision, then round once to avoid random
  // 8-bit dithering that compresses poorly. This runs only when rebuilding artwork.
  ctx.flushGraphics()
  let output = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
  for y in 0..<size {
    let src = UnsafeRawPointer(rep.bitmapData! + y * rep.bytesPerRow).assumingMemoryBound(
      to: UInt16.self)
    let dest = output.bitmapData! + y * output.bytesPerRow
    for x in 0..<(size * 4) {
      dest[x] = UInt8((Int(src[x]) + 128) / 257)
    }
  }
  return output.representation(using: .png, properties: [:])!
}

func run(_ executable: String, _ arguments: [String]) throws {
  let task = Process()
  task.executableURL = URL(fileURLWithPath: executable)
  task.arguments = arguments
  try task.run()
  task.waitUntilExit()
  if task.terminationStatus != 0 { exit(task.terminationStatus) }
}

func generate() throws {
  let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  let folder = temp.appendingPathComponent("TokenWink.iconset")
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: temp) }
  for size in [16, 32, 128, 256] {
    for scale in 1...2 where size * scale < 512 {
      let name = "icon_\(size)x\(size)" + (scale == 1 ? "" : "@2x") + ".png"
      let data = try icon(size * scale)
      try data.write(to: folder.appendingPathComponent(name))
      if size == 128 && scale == 2 { try data.write(to: URL(fileURLWithPath: "docs/icon.png")) }
    }
  }
  let base = temp.appendingPathComponent("base.icns")
  try run("/usr/bin/iconutil", ["-c", "icns", folder.path, "-o", base.path])
  // iconutil re-encodes PNGs. Store the optimized large representations directly.
  func chunk(_ type: String, _ payload: Data) -> Data {
    var length = UInt32(payload.count + 8).bigEndian
    return Data(type.utf8) + Data(bytes: &length, count: 4) + payload
  }
  var contents = Data(try Data(contentsOf: base).dropFirst(8))
  for size in [512, 1024] {
    let input = temp.appendingPathComponent("\(size).png")
    let output = temp.appendingPathComponent("\(size)-optimized.png")
    try icon(size).write(to: input)
    try run("/usr/bin/xcrun", ["pngcrush", "-q", input.path, output.path])
    let png = try Data(contentsOf: output)
    for type in size == 512 ? ["ic09", "ic14"] : ["ic10"] { contents.append(chunk(type, png)) }
  }
  try chunk("icns", contents).write(
    to: URL(fileURLWithPath: "assets/TokenWink.icns"), options: .atomic)
}
if CommandLine.arguments.contains("--wink-frames") {
  let folder = URL(fileURLWithPath: ".build/demo/wink", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  // One timing source for the README, standalone animations and both demo endings.
  let poses = [1, 3, 5, 6, 7, 8, 7, 6, 5, 4, 2, 1]
  let data = try JSONEncoder().encode(poses)
  try data.write(to: folder.appendingPathComponent("poses.json"))
  var timing = "file wink/0.png\nduration 0.52\n"
  for pose in poses {
    timing += "file wink/\(pose).png\nduration \(pose == 8 ? 0.16 : 0.04)\n"
  }
  try timing.write(to: folder.deletingLastPathComponent().appendingPathComponent("blink.txt"),
    atomically: true, encoding: .utf8)
  for i in 0...8 {
    let t = CGFloat(i) / 8
    try icon(512, wink: t * t * (3 - 2 * t)).write(to: folder.appendingPathComponent("\(i).png"))
  }
} else {
  try generate()
}
