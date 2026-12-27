import Cocoa
import Core
import WebKit

enum ExportFormat: String, CaseIterable {
  case pdf, md, png, html, txt
  var title: String {
    switch self {
    case .png: return tr("长截图 (PNG)", "Long image (PNG)")
    case .md: return "Markdown"
    case .txt: return tr("纯文本 (TXT)", "Plain text (TXT)")
    default: return rawValue.uppercased()
    }
  }
}

@MainActor
enum ReplyRenderer {
  enum Failure: Error { case render, imageTooLarge, tooWide }
  nonisolated private static func markdown(_ replies: [Reply], questions: Bool) async throws -> Data
  {
    var result = Data()
    result.reserveCapacity(
      replies.reduce(0) { $0 + $1.answer.utf8.count + (questions ? $1.question.utf8.count : 0) })
    for (i, reply) in replies.enumerated() {
      try Task.checkCancellation()
      if i > 0 { result.append(contentsOf: "\n\n---\n\n".utf8) }
      result.append(contentsOf: reply.markdown(includeQuestion: questions).utf8)
    }
    return result
  }

  static func render(
    _ replies: [Reply], questions: Bool, format: ExportFormat,
    temporaryDirectory: URL = FileManager.default.temporaryDirectory,
    preparing: ((Int, Int) -> Void)? = nil,
    progress: (Int, Int) -> Void = { _, _ in }
  ) async throws -> Data {
    guard !replies.isEmpty else { throw Failure.render }
    if format == .md { return try await markdown(replies, questions: questions) }
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.preferences.javaScriptCanOpenWindowsAutomatically = false
    let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 640), configuration: config)
    let folder = Bundle.main.resourceURL!.appendingPathComponent("Export")
    func resource(_ name: String) throws -> String {
      try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8)
    }
    let script = try resource("marked.min.js") + "\n" + resource("render.js")
    func layout(_ batch: ArraySlice<Reply>) async throws -> Any? {
      let arguments: [String: Any] = [
        "firstBatch": batch.startIndex == 0, "lastBatch": batch.endIndex == replies.count,
        "entries": batch.map { [questions ? $0.question : "", $0.answer] },
        "questionLabel": tr("提问", "Question"), "replyLabel": tr("回复", "Reply"),
        "imageLabel": tr("图片", "Image"), "kind": format.rawValue,
      ]
      let result: Any? = try await withCheckedThrowingContinuation { completion in
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { result in
          completion.resume(with: result)
        }
      }
      try Task.checkCancellation()
      return result
    }
    // Only split between replies. Smaller DOMs also bound the wait before cancellation.
    let isText = format == .html || format == .txt
    let budget = (isText ? 4096 : 192) * 1024
    var output = Data()
    var first = 0
    var pages = [String]()
    var height = 0
    while first < replies.count {
      var end = first
      var bytes = 0
      repeat {
        let row = replies[end]
        bytes += row.answer.utf8.count + (questions ? row.question.utf8.count : 0)
        end += 1
      } while end < replies.count && (format == .png || bytes < budget)
      let value = try await layout(replies[first..<end])
      if isText {
        guard let text = value as? String else { throw Failure.render }
        if first > 0 && format == .txt { output.append(contentsOf: "\n\n────────\n\n".utf8) }
        output.append(Data(text.utf8))
      } else {
        if value as? String == "tooWide" { throw Failure.tooWide }
        guard var batch = value as? [String],
          let size = batch.popLast(), let h = Int(size), h > 0
        else { throw Failure.render }
        if format == .png && h > 250_000 { throw Failure.imageTooLarge }
        guard !batch.isEmpty else { throw Failure.render }
        height += h
        pages.append(contentsOf: batch)
      }
      first = end
      if end < replies.count { preparing?(end, replies.count) }
    }
    if isText { return output }
    if format == .pdf {
      let file = temporaryDirectory.appendingPathComponent(UUID().uuidString)
      defer { try? FileManager.default.removeItem(at: file) }
      let writer = try PageWriter(file)

      for (index, page) in pages.enumerated() {
        try Task.checkCancellation()
        try await writer.append(page)
        progress(index + 1, pages.count)
      }
      try Task.checkCancellation()
      return try await writer.finish(file, pages: pages.count)
    }

    let image = LongImage(height: height)
    for page in pages {
      try Task.checkCancellation()
      let written = try await image.append(page)
      progress(written, height)
    }
    return try await image.result()
  }
}

// Draw browser-positioned text into a single document so all pages share font subsets.
private actor PageWriter {
  private let painter = PagePainter()
  private let pdf: CGContext
  init(_ file: URL) throws {
    var box = CGRect(x: 0, y: 0, width: 595, height: 842)
    guard let pdf = CGContext(file as CFURL, mediaBox: &box, nil) else {
      throw ReplyRenderer.Failure.render
    }
    self.pdf = pdf
  }

  func append(_ json: String) throws {
    try Task.checkCancellation()
    try autoreleasepool {
      _ = try painter.paint(json, isPDF: true) { _ in
        pdf.beginPDFPage(nil)
        pdf.translateBy(x: 17.5, y: 785)
        pdf.scaleBy(x: 0.7, y: 0.7)
        return pdf
      }
      pdf.endPDFPage()
    }
  }

  func finish(_ file: URL, pages: Int) throws -> Data {
    pdf.closePDF()
    let data = try Data(contentsOf: file, options: .alwaysMapped)
    guard let provider = CGDataProvider(data: data as CFData),
      CGPDFDocument(provider)?.numberOfPages == pages
    else { throw ReplyRenderer.Failure.render }
    return data
  }
}

final class PagePainter {
  private struct Page: Decodable {
    struct Run: Decodable {
      let x, y, w, h, size: CGFloat
      let flags: Int
      let t: String
      let link: String?
    }
    struct Box: Decodable {
      let x, y, w, h: CGFloat
      let tag: String
    }
    let height: CGFloat
    let runs: [Run]
    let boxes: [Box]
  }

  private var fonts = [Int: NSFont]()
  private func color(_ rgb: Int) -> CGColor {
    CGColor(
      red: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
      blue: CGFloat(rgb & 255) / 255, alpha: 1)
  }

  private func draw(_ item: Page.Run, on pdf: CGContext, isPDF: Bool) {
    let traits = item.flags
    let key = Int(item.size * 100) * 4 + (traits & 3)
    let font: NSFont
    if let cached = fonts[key] {
      font = cached
    } else {
      let weight: NSFont.Weight = traits & 1 == 0 ? .regular : .bold
      font =
        traits & 2 == 0
        ? NSFont.systemFont(ofSize: item.size, weight: weight)
        : NSFont.monospacedSystemFont(ofSize: item.size, weight: weight)
      fonts[key] = font
    }
    let text = NSAttributedString(
      string: item.t,
      attributes: [
        .font: font,
        NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
      ])
    let line = CTLineCreateWithAttributedString(text)
    var a: CGFloat = 0
    var d: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &a, &d, nil))
    let marker = traits & 32 != 0
    let x = marker ? item.x + item.w - width : item.x
    let base = -item.y - (item.h + a - d) * 0.5
    let ink = color(item.link != nil ? 0x145fa8 : traits & 16 != 0 ? 0x386491 : 0x20242a)
    pdf.setFillColor(ink)
    let scale = width > 0 && !marker ? min(1.03, item.w / width) : 1
    pdf.textMatrix = CGAffineTransform(
      a: scale, b: 0, c: traits & 4 == 0 ? 0 : 0.18, d: 1, tx: x, ty: base)
    CTLineDraw(line, pdf)
    if traits & 8 != 0 { pdf.fill(CGRect(x: x, y: base + a * 0.3, width: item.w, height: 1)) }
    if isPDF, let link = item.link, let url = URL(string: link),
      ["https", "http"].contains(url.scheme?.lowercased() ?? "")
    {
      pdf.setURL(
        url as CFURL,
        for: CGRect(
          x: 17.5 + x * 0.7, y: 785 - (item.y + item.h) * 0.7, width: item.w * 0.7,
          height: item.h * 0.7))
    }
  }

  func paint(_ json: String, isPDF: Bool, on context: (Int) throws -> CGContext) throws -> Int {
    let page = try JSONDecoder().decode(Page.self, from: Data(json.utf8))
    let pdf = try context(Int(page.height))
    pdf.clip(to: CGRect(x: 0, y: -page.height, width: 800, height: page.height))
    for box in page.boxes {
      let rect = CGRect(x: box.x, y: -box.y - box.h, width: box.w, height: box.h)
      switch box.tag {
      case "td", "th":
        if box.tag == "th" {
          pdf.setFillColor(color(0xeef2f6))
          pdf.fill(rect)
        }
        pdf.setStrokeColor(color(0xd7dce1))
        pdf.stroke(rect, width: 0.8)
      case "pre", "aside", "code":
        pdf.setFillColor(color(box.tag == "aside" ? 0xf0f4f8 : 0xf3f5f8))
        let r: CGFloat = box.tag == "code" ? 4 : 10
        pdf.addPath(CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil))
        pdf.fillPath()
      case "blockquote":
        pdf.setFillColor(color(0x96b5d1))
        pdf.fill(CGRect(x: rect.minX, y: rect.minY, width: 3, height: rect.height))
      default:
        pdf.setFillColor(color(0xd7dce1))
        pdf.fill(rect)
      }
    }
    for run in page.runs { draw(run, on: pdf, isPDF: isPDF) }
    return Int(page.height)
  }
}
