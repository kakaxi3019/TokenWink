import Cocoa
import SwiftUI

// Export PDFs have a uniform media box. The scrollable canvas only supplies geometry.
// Only intersecting pages have backing stores, even during a jump across thousands of pages.
final class PagedPDF: NSScrollView, ObservableObject {
  private final class Canvas: NSView {
    override var isFlipped: Bool { true }
  }

  private final class Sheet: NSView {
    let page: CGPDFPage
    private var paperFrame = CGRect.zero
    init(_ page: CGPDFPage) {
      self.page = page
      super.init(frame: .zero)
      wantsLayer = true
      layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { nil }
    // At high zoom, keep a small scrolling margin instead of a full Retina page surface.
    func place(_ paper: CGRect, visible: CGRect) {
      guard paper != paperFrame || !frame.contains(visible.intersection(paper)) else { return }
      paperFrame = paper
      frame = paper.intersection(visible.insetBy(dx: -192, dy: -240).integral)
      needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
      guard let ctx = NSGraphicsContext.current?.cgContext else { return }
      ctx.setFillColor(NSColor.white.cgColor)
      ctx.fill(bounds)
      // Canvas coordinates start at the top, PDF coordinates at the bottom.
      let target = CGRect(
        x: paperFrame.minX - frame.minX, y: frame.maxY - paperFrame.maxY,
        width: paperFrame.width, height: paperFrame.height)
      ctx.concatenate(
        page.getDrawingTransform(.mediaBox, rect: target, rotate: 0, preserveAspectRatio: true))
      ctx.drawPDFPage(page)
    }
  }

  private let pdf: CGPDFDocument
  private let paper: CGSize
  private let canvas = Canvas()
  private var sheets = [Int: Sheet]()
  private var pendingPage = 1
  private var pageWidth: CGFloat = 0
  private var strideY: CGFloat = 0
  private var factor: CGFloat = 1
  private let gap: CGFloat = 8
  @Published private(set) var current = 1
  var count: Int { pdf.numberOfPages }

  init?(_ bytes: Data) {
    guard let source = CGDataProvider(data: bytes as CFData),
      let doc = CGPDFDocument(source), doc.numberOfPages > 100,
      let size = doc.page(at: 1)?.getBoxRect(.mediaBox).size, size.width > 0, size.height > 0
    else { return nil }
    pdf = doc
    paper = size
    super.init(frame: .zero)
    backgroundColor = .windowBackgroundColor
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    documentView = canvas
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    resizePages()
  }

  func zoom(_ change: CGFloat) {
    factor = change == 0 ? 1 : min(4, max(0.5, factor * change))
    resizePages()
  }

  override func magnify(with event: NSEvent) { zoom(1 + event.magnification) }

  func move(_ delta: Int) {
    let index = min(count - 1, max(0, pendingPage - 1 + delta))
    canvas.scroll(NSPoint(x: contentView.bounds.minX, y: CGFloat(index) * strideY))
  }

  private func resizePages() {
    let viewport = contentView.bounds
    guard viewport.width > 2 * gap, viewport.height > 0 else { return }
    let width = ((viewport.width - 2 * gap) * factor).rounded()
    let step = (width * paper.height / paper.width).rounded() + gap
    let size = CGSize(
      width: max(viewport.width, width + 2 * gap), height: step * CGFloat(count) + gap)
    if size != canvas.frame.size || step != strideY || pageWidth != width {
      pageWidth = width
      let y = strideY > 0 ? viewport.minY / strideY * step : 0
      let x =
        canvas.frame.width > 0 ? viewport.midX / canvas.frame.width * size.width : size.width / 2
      strideY = step
      canvas.setFrameSize(size)
      canvas.scroll(NSPoint(x: max(0, x - viewport.width / 2), y: max(0, y)))
    }
    updateSheets()
  }

  override func reflectScrolledClipView(_ clip: NSClipView) {
    super.reflectScrolledClipView(clip)
    updateSheets()
  }

  private func updateSheets() {
    let visible = contentView.bounds.intersection(canvas.bounds)
    guard strideY > 0, !visible.isEmpty else { return }
    let first = max(0, Int(visible.minY / strideY))
    let last = min(count - 1, Int(visible.maxY / strideY))
    guard first <= last else { return }
    let range = first...last
    for key in sheets.keys where !range.contains(key) {
      sheets.removeValue(forKey: key)?.removeFromSuperview()
    }
    let width = pageWidth
    for index in range {
      let frame = CGRect(
        x: floor((canvas.frame.width - width) / 2), y: CGFloat(index) * strideY + gap,
        width: width, height: strideY - gap)
      if !visible.intersects(frame) {
        sheets.removeValue(forKey: index)?.removeFromSuperview()
      } else if let sheet = sheets[index] {
        sheet.place(frame, visible: visible)
      } else if let page = pdf.page(at: index + 1) {
        let sheet = Sheet(page)
        sheet.place(frame, visible: visible)
        sheets[index] = sheet
        canvas.addSubview(sheet)
      }
    }
    let number =
      visible.maxY >= canvas.bounds.maxY
      ? count : min(count, Int((visible.minY + min(visible.height, strideY) / 2) / strideY) + 1)
    if pendingPage != number {
      pendingPage = number
      DispatchQueue.main.async { [weak self] in
        guard let self, self.pendingPage == number, self.current != number else { return }
        self.current = number
      }
    }
  }
}
