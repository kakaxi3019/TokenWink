import Cocoa
import Core
import PDFKit
import SwiftUI
import WebKit

let suite = "TokenWink-tests-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
let scratch = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let manager = FileManager.default
setbuf(stdout, nil)

func memory(_ stage: String) {
  var info = task_vm_info_data_t()
  var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / 4)
  let status = withUnsafeMutablePointer(to: &info) { p in
    p.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
      task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
    }
  }
  precondition(status == KERN_SUCCESS)
  print(
    stage, "MiB live/peak", info.phys_footprint / 1_048_576,
    info.ledger_phys_footprint_peak / 1_048_576)
}

func fixture() throws -> URL {
  let file = scratch.appendingPathComponent("sample.jsonl")
  var data = Data()
  func add(_ type: String, _ payload: [String: String]) throws {
    data.append(try JSONSerialization.data(withJSONObject: ["type": type, "payload": payload]))
    data.append(10)
  }
  try add("session_meta", ["id": "demo"])
  for i in 1...2 {
    try add("event_msg", ["type": "task_started", "turn_id": "\(i)"])
    try add("event_msg", ["type": "user_message", "message": "Question\(i)"])
    try add(
      "event_msg",
      [
        "type": "task_complete", "turn_id": "\(i)",
        "last_agent_message": "## Answer\(i)\n\n中文 **bold**\n\n```swift\nlet a = 42\n```",
      ])
  }
  try data.write(to: file)
  return file
}

// Changing a same-width glyph in the final column must change the actual
// rasterized page too. Searchable PDF text can exist outside the clip rect.
@MainActor func checkWideTable() async throws {
  let url = scratch.appendingPathComponent("wide.jsonl")
  func rows(_ last: String) throws -> [Reply] {
    let table = [
      (1...24).map { "列\($0)" }.joined(separator: "|"),
      Array(repeating: "---", count: 24).joined(separator: "|"),
      (["行名"] + Array(repeating: "中", count: 22) + [last]).joined(separator: "|"),
    ].joined(separator: "\n")
    let end = try JSONSerialization.data(withJSONObject: [
      "type": "event_msg", "payload": ["type": "task_complete", "last_agent_message": table],
    ])
    var data = Data(
      """
      {"type":"session_meta","payload":{"id":"wide"}}
      {"type":"event_msg","payload":{"type":"task_started"}}

      """.utf8)
    data.append(end)
    data.append(10)
    try data.write(to: url)
    return try Transcript.read(url, root: scratch).replies
  }
  for format in [ExportFormat.png, .pdf] {
    var images = [Data]()
    for symbol in ["田", "口"] {
      let data = try await ReplyRenderer.render(rows(symbol), questions: false, format: format)
      if format == .pdf {
        let doc = PDFDocument(data: data)!
        precondition(doc.pageCount == 1 && doc.string?.contains(symbol) == true)
        let page = doc.page(at: 0)!
        images.append(
          page.thumbnail(of: NSSize(width: 1190, height: 1684), for: .mediaBox).tiffRepresentation!)
      } else {
        images.append(NSBitmapImageRep(data: data)!.tiffRepresentation!)
      }
    }
    precondition(images[0] != images[1], "Final column missing in \(format)")
  }
  print("Wide table visible in PDF and PNG")
}

// Use ImageIO as an independent reference on the small fixture. Compare all
// pixels, including text straddling strip boundaries and the partial last strip.
func checkPixels(_ bytes: Data) {
  let strips = ImageStrips(bytes)!
  let src = CGImageSourceCreateWithData(bytes as CFData, nil)!
  let full = CGImageSourceCreateImageAtIndex(src, 0, nil)!
  let width = full.width
  let height = full.height
  precondition(strips.width == width && strips.height == height)
  func draw(_ tiled: Bool) -> Data {
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    if tiled {
      for y in stride(from: 0, to: height, by: strips.rowsPerStrip) {
        let tile = strips.image(y / strips.rowsPerStrip)!
        ctx.draw(
          tile, in: CGRect(x: 0, y: height - y - tile.height, width: width, height: tile.height))
      }
    } else {
      ctx.draw(full, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return Data(bytes: ctx.data!, count: ctx.bytesPerRow * height)
  }
  precondition(draw(false) == draw(true), "PNG preview pixels differ from the saved image")
}

@MainActor func checkImagePreview(_ file: ExportFile) async throws {
  let strips = ImageStrips(file.bytes)!
  let scroll = ImageCanvas(strips)
  let window = NSWindow(
    contentRect: NSRect(x: 0, y: 0, width: 500, height: 335), styleMask: [.borderless],
    backing: .buffered, defer: false)
  window.contentView = scroll
  window.layoutIfNeeded()
  let doc = scroll.documentView!
  let clip = scroll.contentView
  for scale in [CGFloat(1), 4, 0.25, 1] {
    scroll.zoom = scale
    scroll.layoutSubtreeIfNeeded()
    for position in [CGFloat(0), 0.5, 1] {
      clip.scroll(to: NSPoint(x: 0, y: position * max(0, doc.frame.height - clip.frame.height)))
      scroll.reflectScrolledClipView(clip)
      window.displayIfNeeded()
      let shown = doc.subviews.sorted { $0.frame.minY < $1.frame.minY }
      let area = clip.bounds.intersection(doc.bounds)
      precondition(
        !shown.isEmpty && shown.first!.frame.minY <= area.minY
          && shown.last!.frame.maxY >= area.maxY)
      for view in shown {
        precondition(
          view.frame.intersects(area.insetBy(dx: 0, dy: -1)) && view.layer?.contents != nil)
      }
      for (previous, next) in zip(shown, shown.dropFirst()) {
        precondition(previous.frame.maxY == next.frame.minY)
      }
      await Task.yield()
    }
  }
  memory("PNG preview \(strips.width)x\(strips.height)")
  window.contentView = nil
  let target = scratch.appendingPathComponent("preview.png")
  try file.save(to: target)
  let saved = try Data(contentsOf: target, options: .alwaysMapped)
  precondition(saved == file.bytes)
  try manager.removeItem(at: target)
}

@MainActor func check() async throws {
  let reset = ResetMenu()
  precondition(reset.enabled)
  reset.setEnabled(false)
  precondition(!ResetMenu().enabled)
  reset.setEnabled(true)
  precondition(ResetMenu().enabled)
  defaults.removePersistentDomain(forName: suite)
  let real = CommandLine.arguments.count > 2
  let file = try real ? URL(fileURLWithPath: CommandLine.arguments[2]) : fixture()
  let root =
    real
    ? file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent() : scratch
  let tracker = Activity()
  let catalog = Catalog(home: root.deletingLastPathComponent())
  if real {
    _ = catalog.lookup(nil)
    let urls = catalog.recent.map(\.url)
    let start = CACurrentMediaTime()
    let now = Date()
    var latest = [URL: RunningChat]()
    for i in 0...50 {
      latest = tracker.snapshot(
        urls, selected: nil, active: false, usage: nil, now: now.addingTimeInterval(Double(i) * 2))
    }
    print(
      "activity candidates", urls.count, "last active", latest.count, "51 polls ms",
      (CACurrentMediaTime() - start) * 1000)
  }
  let start = CACurrentMediaTime()
  let transcript = try await Task.detached { try Transcript.read(file, root: root) }.value
  let rows = Array(transcript.replies.prefix(277))
  precondition(!rows.isEmpty)
  print("read", rows.count, "replies in", CACurrentMediaTime() - start, "s")
  memory("loaded")
  let target = scratch.appendingPathComponent("saved")
  for format in ExportFormat.allCases {
    let sample = Array(rows.prefix(2))
    let bytes = try await ReplyRenderer.render(sample, questions: true, format: format)
    let preview = ExportFile(key: .init(sample, true, format), bytes: bytes)
    try preview.save(to: target)
    let saved = try Data(contentsOf: target)
    precondition(!saved.isEmpty && preview.bytes == saved)
    switch format {
    case .pdf:
      let doc = PDFDocument(data: saved)!
      precondition(doc.pageCount > 0)
      if !real { precondition(doc.string?.contains("Answer2") == true) }
    case .png:
      if !real { checkPixels(saved) }
      try await checkImagePreview(preview)
    default:
      let text = String(decoding: saved, as: UTF8.self)
      if !real { precondition(text.contains("Question1") && text.contains("Answer2")) }
    }
    print(format.rawValue, "matched", saved.count, "bytes")
    try manager.removeItem(at: target)
  }
  if !real {
    let many = Array(repeating: rows[0], count: 90)
    let png = try await ReplyRenderer.render(many, questions: false, format: .png)
    precondition(ImageStrips(png)!.height > 8000)
    try await checkImagePreview(ExportFile(key: .init(many, false, .png), bytes: png))
  }
  let long = real ? rows : Array(repeating: rows[0], count: 1600)
  let begin = CACurrentMediaTime()
  let bytes = try await ReplyRenderer.render(long, questions: false, format: .pdf)
  print("PDF seconds", CACurrentMediaTime() - begin)
  let preview = ExportFile(key: .init(long, false, .pdf), bytes: bytes)
  try preview.save(to: target)
  let saved = try Data(contentsOf: target, options: .alwaysMapped)
  precondition(saved == bytes)
  try manager.removeItem(at: target)
  memory("generated")
  if let scroll = PagedPDF(bytes) {
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 508, height: 291), styleMask: [.borderless],
      backing: .buffered, defer: false)
    window.contentView = scroll
    window.layoutIfNeeded()
    scroll.layoutSubtreeIfNeeded()
    let doc = scroll.documentView!
    let clip = scroll.contentView
    var timings = [Double]()
    let steps = min(180, scroll.count)
    for step in 0..<steps {
      let t = CACurrentMediaTime()
      clip.scroll(
        to: NSPoint(
          x: 0, y: CGFloat(step) / CGFloat(steps - 1) * (doc.frame.height - clip.frame.height)))
      scroll.reflectScrolledClipView(clip)
      precondition((1...2).contains(doc.subviews.count))
      window.displayIfNeeded()
      timings.append((CACurrentMediaTime() - t) * 1000)
      await Task.yield()
    }
    print("pages", scroll.count, "viewport update p95 ms", timings.sorted()[steps * 95 / 100])
    scroll.zoom(4)
    scroll.zoom(0)
    memory("scrolled")
    window.contentView = nil
  } else {
    precondition(real, "Expected a long test PDF")
  }
  let work = scratch.appendingPathComponent("cancel-test")
  try manager.createDirectory(at: work, withIntermediateDirectories: false)
  for format in [ExportFormat.pdf, .png] {
    let cancel = Task {
      try await ReplyRenderer.render(
        format == .png ? Array(rows.prefix(2)) : rows, questions: false, format: format,
        temporaryDirectory: work,
        progress: { _, _ in
          withUnsafeCurrentTask { $0?.cancel() }
        })
    }
    do {
      _ = try await cancel.value
      fatalError("Cancellation ignored for \(format)")
    } catch is CancellationError {}
  }
  let residue = try manager.contentsOfDirectory(atPath: work.path)
  precondition(residue.isEmpty, "Cancelled export left a temporary file")
  if !real { try await checkWideTable() }
  print("PASS")
}
let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
Task { @MainActor in
  do {
    try await check()
    exit(0)
  } catch {
    print("Export check failed:", type(of: error))
    exit(1)
  }
}
DispatchQueue.main.asyncAfter(deadline: .now() + 240) { exit(2) }
app.run()
