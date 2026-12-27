import Cocoa
import Core
import PDFKit
import SwiftUI
import WebKit

// IDs are local to the immutable transcript held by this window. Reload clears the cache.
final class ExportFile {
  struct Key: Equatable {
    let ids: [Int]
    let questions: Bool
    let format: ExportFormat
    init(_ rows: [Reply], _ questions: Bool, _ format: ExportFormat) {
      ids = rows.map(\.id)
      self.questions = questions
      self.format = format
    }
  }
  let key: Key
  let bytes: Data
  func save(to url: URL) throws {
    try bytes.write(to: url, options: .atomic)
  }

  init(key: Key, bytes: Data) {
    self.key = key
    self.bytes = bytes
  }
}

struct ReplyPreview: View {
  let file: ExportFile
  var body: some View {
    Group {
      switch file.key.format {
      case .pdf: DocumentPreview(bytes: file.bytes)
      case .png: ImagePreview(bytes: file.bytes)
      case .html: WebPreview(bytes: file.bytes)
      case .txt, .md: TextPreview(bytes: file.bytes, mono: file.key.format == .md)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(Color(nsColor: .textBackgroundColor))
    .clipShape(RoundedRectangle(cornerRadius: 9))
    .overlay(RoundedRectangle(cornerRadius: 9).stroke(.primary.opacity(0.12)))
  }
}

private struct ZoomControls: View {
  var less: () -> Void
  var fit: () -> Void
  var more: () -> Void
  var body: some View {
    HStack(spacing: 12) {
      Button(action: less) { Image(systemName: "minus.magnifyingglass") }.accessibilityLabel(
        tr("缩小", "Zoom out"))
      Button(tr("适应宽度", "Fit width"), action: fit)
      Button(action: more) { Image(systemName: "plus.magnifyingglass") }.accessibilityLabel(
        tr("放大", "Zoom in"))
    }.buttonStyle(.borderless)
  }
}

private struct DocumentPreview: View {
  let bytes: Data
  @StateObject private var reader: Reader
  init(bytes: Data) {
    self.bytes = bytes
    _reader = StateObject(wrappedValue: Reader(bytes))
  }
  @State private var page = 1
  @State private var count = 0
  private final class Reader: NSObject, ObservableObject, PDFViewDelegate {
    lazy var view = PDFView()
    let paged: PagedPDF?
    init(_ bytes: Data) { paged = PagedPDF(bytes) }
    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {}
  }

  private struct PDFHost: NSViewRepresentable {
    let reader: Reader
    let bytes: Data
    func makeNSView(context: Context) -> PDFView {
      let view = reader.view
      view.delegate = reader
      view.displayMode = .singlePageContinuous
      view.backgroundColor = .windowBackgroundColor
      view.document = PDFDocument(data: bytes)
      view.autoScales = true
      return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
    static func dismantleNSView(_ view: PDFView, coordinator: ()) {
      view.delegate = nil
      view.document = nil
    }
  }

  private struct CanvasHost: NSViewRepresentable {
    let viewer: PagedPDF
    func makeNSView(context: Context) -> PagedPDF { viewer }
    func updateNSView(_ view: PagedPDF, context: Context) {}
  }

  var body: some View {
    if let viewer = reader.paged {
      content(page: page, count: viewer.count, move: viewer.move, zoom: viewer.zoom) {
        CanvasHost(viewer: viewer).onReceive(viewer.$current) { page = $0 }
      }
    } else {
      let view = reader.view
      content(
        page: page, count: count,
        move: { delta in
          if delta < 0 { view.goToPreviousPage(nil) } else { view.goToNextPage(nil) }
        },
        zoom: { factor in
          if factor == 0 {
            view.autoScales = true
          } else if factor < 1 {
            view.zoomOut(nil)
          } else {
            view.zoomIn(nil)
          }
        }
      ) {
        PDFHost(reader: reader, bytes: bytes)
          .onAppear { count = view.document?.pageCount ?? 0 }
          .onReceive(NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: view)) {
            _ in
            if let current = view.currentPage, let doc = view.document {
              page = doc.index(for: current) + 1
            }
          }
      }
    }
  }

  private func content<V: View>(
    page: Int, count: Int, move: @escaping (Int) -> Void,
    zoom: @escaping (CGFloat) -> Void, @ViewBuilder host: () -> V
  ) -> some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button {
          move(-1)
        } label: {
          Image(systemName: "chevron.left")
        }
        .disabled(page <= 1).accessibilityLabel(tr("上一页", "Previous page"))
        Text(tr("\(page) / \(count) 页", "\(page) / \(count)")).monospacedDigit()
        Button {
          move(1)
        } label: {
          Image(systemName: "chevron.right")
        }
        .disabled(page >= count).accessibilityLabel(tr("下一页", "Next page"))
        Spacer()
        ZoomControls(
          less: { zoom(0.8) }, fit: { zoom(0) }, more: { zoom(1.25) })
      }.buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 34)
      Divider()
      host()
    }
  }
}

private struct ImagePreview: View {
  private let strips: ImageStrips?
  @State private var zoom: CGFloat = 1
  init(bytes: Data) { strips = ImageStrips(bytes) }

  private struct CanvasHost: NSViewRepresentable {
    let strips: ImageStrips
    let zoom: CGFloat
    func makeNSView(context: Context) -> ImageCanvas { ImageCanvas(strips) }
    func updateNSView(_ view: ImageCanvas, context: Context) { view.zoom = zoom }
  }

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        if let strips {
          Text("\(strips.width) × \(strips.height) px").monospacedDigit()
            .foregroundStyle(.secondary)
        }
        Spacer()
        ZoomControls(
          less: { zoom = max(0.25, zoom / 1.25) }, fit: { zoom = 1 },
          more: { zoom = min(4, zoom * 1.25) })
      }.padding(.horizontal, 12).frame(height: 34)
      Divider()
      if let strips {
        CanvasHost(strips: strips, zoom: zoom)
      } else {
        Text(tr("未能预览长图", "Image preview unavailable"))
      }
    }
  }
}

// The document view supplies geometry only. Releasing a strip when it leaves
// the viewport keeps memory proportional to the window even at high zoom.
final class ImageCanvas: NSScrollView {
  private final class Canvas: NSView {
    override var isFlipped: Bool { true }
  }

  private let canvas = Canvas()
  private let strips: ImageStrips
  private var visible = [Int: NSView]()
  private var imageWidth: CGFloat = 0
  var zoom: CGFloat = 1 {
    didSet { if oldValue != zoom { needsLayout = true } }
  }

  init(_ strips: ImageStrips) {
    self.strips = strips
    super.init(frame: .zero)
    hasVerticalScroller = true
    hasHorizontalScroller = true
    autohidesScrollers = true
    drawsBackground = false
    documentView = canvas
  }
  required init?(coder: NSCoder) { nil }

  override func layout() {
    super.layout()
    let viewport = contentView.bounds
    // Ignore provisional SwiftUI sizes before the window has its real frame.
    guard viewport.width > 100, viewport.height > 0 else { return }
    let width = max(1, (viewport.width * zoom).rounded())
    let size = CGSize(
      width: max(viewport.width, width),
      height: ceil(width * CGFloat(strips.height) / CGFloat(strips.width)))
    if size != canvas.frame.size || imageWidth != width {
      let oldWidth = imageWidth
      let center = canvas.frame.width / 2
      imageWidth = width
      canvas.setFrameSize(size)
      if oldWidth > 0 {
        let x = (viewport.midX - center) * width / oldWidth + (size.width - viewport.width) / 2
        canvas.scroll(NSPoint(x: max(0, x), y: viewport.minY * width / oldWidth))
      }
    }
    updateStrips()
  }

  override func reflectScrolledClipView(_ clip: NSClipView) {
    super.reflectScrolledClipView(clip)
    updateStrips()
  }

  private func updateStrips() {
    let viewport = contentView.bounds.intersection(canvas.bounds)
    guard imageWidth > 0, !viewport.isEmpty else { return }
    let step = imageWidth * CGFloat(strips.rowsPerStrip) / CGFloat(strips.width)
    let first = max(0, Int((viewport.minY - 0.5) / step))
    let last = min((strips.height - 1) / strips.rowsPerStrip, Int((viewport.maxY + 0.5) / step))
    guard first <= last else { return }
    let indices = first...last
    for key in visible.keys where !indices.contains(key) {
      let view = visible.removeValue(forKey: key)
      view?.layer?.contents = nil
      view?.removeFromSuperview()
    }
    let x = floor((canvas.frame.width - imageWidth) / 2)
    for index in indices {
      let y = (CGFloat(index) * step).rounded()
      let end = min(canvas.frame.height, (CGFloat(index + 1) * step).rounded())
      let frame = CGRect(x: x, y: y, width: imageWidth, height: end - y)
      if let view = visible[index] {
        view.frame = frame
      } else if let image = strips.image(index) {
        let view = NSView(frame: frame)
        let layer = CALayer()
        layer.contents = image
        view.layer = layer
        view.wantsLayer = true
        canvas.addSubview(view)
        visible[index] = view
      }
    }
  }
}

private struct TextPreview: NSViewRepresentable {
  let bytes: Data
  let mono: Bool
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = NSTextView.scrollableTextView()
    if let text = scroll.documentView as? NSTextView {
      text.isEditable = false
      text.isSelectable = true
      text.isRichText = false
      text.textContainerInset = NSSize(width: 12, height: 12)
      text.font =
        mono ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 14)
      text.layoutManager?.allowsNonContiguousLayout = true
      text.string = String(decoding: bytes, as: UTF8.self)
    }
    return scroll
  }
  func updateNSView(_ view: NSScrollView, context: Context) {}
}

private struct WebPreview: NSViewRepresentable {
  let bytes: Data
  final class LocalOnly: NSObject, WKNavigationDelegate {
    func webView(
      _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
      decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
      decisionHandler(
        action.navigationType == .other && action.request.url?.scheme == "about" ? .allow : .cancel)
    }
  }
  func makeCoordinator() -> LocalOnly { LocalOnly() }
  func makeNSView(context: Context) -> WKWebView {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()
    config.defaultWebpagePreferences.allowsContentJavaScript = false
    let web = WKWebView(frame: .zero, configuration: config)
    web.navigationDelegate = context.coordinator
    web.load(
      bytes, mimeType: "text/html", characterEncodingName: "utf-8",
      baseURL: URL(string: "about:blank")!)
    return web
  }
  func updateNSView(_ view: WKWebView, context: Context) {}
  static func dismantleNSView(_ view: WKWebView, coordinator: LocalOnly) {
    view.stopLoading()
    view.navigationDelegate = nil
  }
}
