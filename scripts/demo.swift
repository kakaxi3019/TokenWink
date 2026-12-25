// Only generic controls are in the atlas. All titles, text and metrics are fixtures.
import AppKit
import ImageIO
import UniformTypeIdentifiers

let english = CommandLine.arguments.last == "en"
let lang = english ? "en" : "zh"
func tr(_ zh: String, _ en: String) -> String { english ? en : zh }
let width = 1344
let height = 778
let output = URL(fileURLWithPath: tr("docs/demo.gif", "docs/demo.en.gif"))
let chrome = NSImage(contentsOfFile: "scripts/demo-assets/chrome.png")!
chrome.size = NSSize(width: 1480, height: 460)
let bars = ["other", "total", "turn", "standard", "session"].map {
  NSImage(contentsOfFile: ".build/demo/\(lang)-\($0)/preview.png")!
}
let detail = NSImage(contentsOfFile: ".build/demo/\(lang)-turn/details.png")!
let snapshot = try URL(fileURLWithPath: ".build/demo/\(lang)-turn/details.png").resourceValues(
  forKeys: [
    .contentModificationDateKey
  ]).contentModificationDate!
let usage = NSImage(
  contentsOfFile: tr("scripts/demo-assets/usage.png", "scripts/demo-assets/usage.en.png"))!
let ink = NSColor(srgbRed: 0.10, green: 0.11, blue: 0.12, alpha: 1)
func gray(_ v: CGFloat) -> NSColor { NSColor(srgbRed: v, green: v, blue: v, alpha: 1) }
// The reference window uses 2688 × 1556 pixels, measured from the top left.
func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> NSRect {
  NSRect(x: x, y: 1556 - y - h, width: w, height: h)
}
func tile(_ sx: CGFloat, _ sy: CGFloat, _ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) {
  chrome.draw(
    in: rect(x, y, w, h), from: NSRect(x: sx, y: 460 - sy - h, width: w, height: h),
    operation: .sourceOver, fraction: 1)
}
func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ c: NSColor) {
  c.setFill()
  NSBezierPath(roundedRect: rect(x, y, w, h), xRadius: r, yRadius: r).fill()
}
func label(
  _ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat = 28, _ bold: Bool = false,
  _ color: NSColor = ink
) {
  let font =
    english
    ? NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    : NSFont(name: bold ? "PingFangSC-Semibold" : "PingFangSC-Regular", size: size)!
  let string = text as NSString
  let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
  string.draw(
    at: CGPoint(x: x, y: 1556 - y - string.size(withAttributes: attrs).height / 2),
    withAttributes: attrs)
}
func shadow(_ radius: CGFloat, _ alpha: CGFloat, _ body: () -> Void) {
  NSGraphicsContext.saveGraphicsState()
  let s = NSShadow()
  s.shadowOffset = NSSize(width: 0, height: -5)
  s.shadowBlurRadius = radius
  s.shadowColor = NSColor.black.withAlphaComponent(alpha)
  s.set()
  body()
  NSGraphicsContext.restoreGraphicsState()
}
let titles = [
  tr("优化图片加载", "Load photos"), tr("周报", "Stats"), tr("添加键盘快捷键", "Add keyboard shortcuts"),
  tr("整理组件文档", "Document components"), tr("实现深色模式", "Build dark mode"), tr("检查链接状态", "Check links"),
  tr("添加导出功能", "Add export options"), tr("更新示例数据", "Refresh sample data"),
  tr("调整卡片间距", "Adjust card spacing"),
  tr("修复滚动位置", "Fix scroll position"), tr("优化搜索体验", "Improve search"),
]
// Coordinates are in Retina pixels. Reflow the window without scaling its controls.
struct Window {
  var inset: CGFloat = 0
  var expanded: CGFloat = 0
  var x: CGFloat { 112 * inset }
  var y: CGFloat { 42 * inset }
  var width: CGFloat { 2688 - 368 * inset }
  var height: CGFloat { 1484 - 150 * inset + 72 * expanded }
  var bottomSpace: CGFloat { 1556 - y - height }
  var barY: CGFloat { bottomSpace < 68 ? y + 12 : y + height + 8 }
}
func chat(_ second: Bool, _ window: Window) {
  box(0, 0, 2688, 1556, 0, gray(0.87))
  let ctx = NSGraphicsContext.current!.cgContext
  ctx.saveGState()
  defer { ctx.restoreGState() }
  ctx.translateBy(x: window.x, y: -window.y)
  let h = window.height
  let w = window.width
  shadow(28, 0.27) { box(0, 0, w, h, 32, gray(0.975)) }
  NSBezierPath(roundedRect: rect(0, 0, w, h), xRadius: 32, yRadius: 32).addClip()
  box(519, 0, w - 519, h, 27, gray(0.88))
  box(520, 0, w - 520, h - 1, 26, .white)
  tile(0, 0, 541, 266, 0, 0)
  if english {
    box(74, 204, 110, 54, 0, gray(0.975))
    label("New chat", 80, 230, 28, false, gray(0.28))
  }
  tile(0, 266, 72, 64, 0, 266)
  label(tr("助手", "Assistant"), 80, 292, 28, false, gray(0.28))
  box(0, 329, 498, 1, 0, gray(0.91))
  tile(548, 0, 228, 94, w - 228, 0)
  tile(1090, 12, 17, 169, 501, 384)
  for (i, project) in ["Gallery", "Dashboard", "Desktop", "DesignKit", "Playground"].enumerated() {
    let y = CGFloat(368 + i * 140)
    tile(90, 270, 43, 42, 26, y - 21)
    label(project, 80, y, 28, false, gray(0.28))
  }
  for (i, title) in titles.enumerated() {
    let y = CGFloat(i < 5 ? 430 + i * 140 : 990 + (i - 4) * 62)
    if y > h - 92 { break }
    let selected = i == (second ? 1 : 0)
    if selected {
      box(16, y - 30, 466, 60, 21, gray(0.93))
      tile(145, 270, 88, 36, 375, y - 18)
    }
    label(title, 80, y, 28, true, selected ? ink : gray(0.29))
  }
  box(32, h - 64, 36, 36, 18, .systemTeal)
  label("D", 43, h - 46, 18, true, .white)
  label("Demo", 80, h - 46, 28, false, gray(0.52))
  for i in 0..<52 {
    let y = CGFloat(229 + i * 20)
    box(
      553, y, i % 7 == 0 ? 18 : 12, 4, 0,
      gray(i < 5 ? 0.98 - CGFloat(i) * 0.03 : i == 51 ? 0.6 : 0.82))
  }
  label(titles[second ? 1 : 0], 550, 46, 26, true)
  tile(850, 120, 40, 42, second ? (english ? 620 : 612) : (english ? 714 : 725), 25)
  ctx.translateBy(x: (w - 2688) / 2, y: 0)
  ctx.saveGState()
  rect(780, 89, 1650, h - 325).clip()
  ctx.translateBy(x: 0, y: 1484 - h)
  label(
    second
      ? tr("周报页面已经接入了示例数据，可以切换最近四周的记录。", "The weekly report now shows four weeks of sample data.")
      : tr(
        "图片列表现在只加载可视区域附近的内容，首屏可以更快显示。",
        "The gallery loads images near the viewport first, so the first screen appears sooner."),
    869, 123, 28, true)
  label(second ? tr("这次调整了三个地方", "Three changes") : tr("主要改动", "What changed"), 869, 197, 29, true)
  let list =
    second
    ? [
      tr("图表按周展示访问量，鼠标悬停时显示当天的数值。", "Hover over the weekly chart to see daily visits."),
      tr("列表按日期排序，切换周次后保留当前筛选条件。", "The list keeps your filters as you switch weeks."),
      tr(
        "空白日期显示短横线，避免和实际为零的数据混淆。", "A dash marks missing data so you can tell it apart from zero."),
    ]
    : [
      tr("缩略图按实际显示尺寸加载，减少传输的数据量。", "Thumbnails match their display size to reduce downloads."),
      tr(
        "为图片预留固定宽高，加载完成后列表不会跳动。", "Each image has a reserved space to keep the list from jumping."),
      tr("滚动到下一行之前，提前加载附近的图片。", "The next row loads just before you scroll to it."),
    ]
  for (i, s) in list.enumerated() {
    let y = CGFloat(269 + 46 * i)
    label("\(i+1).", 891, y, 28, true)
    label(s, 935, y)
  }
  label(
    second
      ? tr(
        "桌面和窄窗口布局都已检查，图表与表格使用同一组数据。",
        "I checked both layouts. The chart and table use the same data.")
      : tr(
        "重复访问时会直接复用缓存，原图仍然可以在详情页查看。",
        "Repeat visits use cached thumbnails. Open a photo to see the original."), 869, 422, 28,
    true)
  label(
    second
      ? tr("可以在预览里切换日期，查看每周的变化。", "Try switching weeks in the preview.")
      : tr(
        "已补充首次加载、快速滚动和加载失败的测试。", "I added tests for first load, fast scrolling and failed requests."
      ), 869, 495)
  let prompt =
    second
    ? tr("再加一个和上周对比的数字。", "Can you add a comparison with last week?")
    : tr("如果图片加载失败呢？", "What if an image fails to load?")
  let bubbleWidth =
    english
    ? (prompt as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 28)]).width + 64
    : CGFloat(prompt.count * 28 + 64)
  box(2341 - bubbleWidth, 647, bubbleWidth, 86, 43, gray(0.953))
  label(prompt, 2373 - bubbleWidth, 690, 28, true)
  label(
    second ? tr("用时 30 秒  ›", "Worked for 30s  ›") : tr("用时 18 秒  ›", "Worked for 18s  ›"), 869,
    846, 27, false, gray(0.56))
  label(
    second
      ? tr("已在本周访问量旁边加上环比变化。", "The weekly total now includes the change from last week.")
      : tr("图片加载失败时会显示一个占位框。", "A placeholder now appears if an image fails to load."), 869, 922,
    28, true)
  label(
    second
      ? tr(
        "•   上周 1,200 次，本周 1,380 次，显示增长 15%。",
        "•   Visits rose 15%, from 1,200 last week to 1,380 this week.")
      : tr(
        "•   点击占位框即可重新加载，不用刷新整个页面。",
        "•   Click the placeholder to retry without refreshing the page."), 889, 974)
  label(
    second
      ? tr(
        "•   上周没有记录时，显示「暂无对比数据」。",
        "•   If last week has no data, the report says “No comparison available”.")
      : tr("•   重试成功后，图片会直接替换占位框。", "•   The photo replaces the placeholder as soon as it loads."),
    889, 1020)
  label(
    second
      ? tr(
        "已验证增长、下降和上周为零的情况，测试全部通过。", "Tests passed for increases, decreases and a baseline of zero.")
      : tr("断网后恢复连接的测试也通过了。", "The test for reconnecting after going offline also passed."), 869,
    1080)
  tile(554, 120, 275, 55, 864, 1114)
  ctx.restoreGState()
  ctx.translateBy(x: 0, y: 1484 - h)
  shadow(35, 0.07) { box(867, 1254, 1476, 200, 46, gray(0.93)) }
  box(869, 1256, 1472, 196, 44, .white)
  label(
    second
      ? tr("把周报导出为 PDF，保留图表和对比数据。", "Export the report as a PDF with charts and comparisons.")
      : tr("继续完善图片预览。", "Keep refining the image preview."), 893, 1306, 28, false, gray(0.76))
  tile(12, 365, 1468, 73, 870, 1372)
  if english {
    box(950, 1380, 180, 54, 0, .white)
    label("Full access", 958, 1408, 26, false, NSColor.systemBrown)
    box(2134, 1384, 57, 46, 0, .white)
    label("Med", 2137, 1408, 23, false, gray(0.55))
  }
}
enum Overlay { case none, card, menu, usage, layouts, standard }
func layouts(_ highlight: Bool) {
  let groups = [
    [tr("精简", "Compact"), tr("标准", "Standard"), tr("专业", "Pro")],
    [
      tr("会员 / 接入来源", "Plan / provider"), tr("模型与推理强度", "Model and effort"),
      tr("仅显示推理强度", "Effort only"),
    ],
    [
      tr("输入", "Input"), tr("未缓存输入", "Uncached input"), tr("缓存命中量", "Cached input"),
      tr("输出", "Output"), tr("命中率", "Hit rate"), tr("本轮总用量", "Turn total"), tr("本轮调用", "Calls"),
      tr("本轮耗时", "Turn time"), tr("API 折合", "API est."),
    ],
    [tr("上下文已用量", "Context used"), tr("上下文已用比例", "Context used (%)")],
    [tr("额度余量", "Quota"), tr("额度重置", "Reset")],
  ]
  let checked = [
    tr("精简", "Compact"), tr("输入", "Input"), tr("缓存命中量", "Cached input"), tr("输出", "Output"),
  ]
  let top: CGFloat = 497
  shadow(28, 0.26) { box(1344, top, 352, 980, 24, gray(0.968)) }
  var y = top + 34
  for (index, group) in groups.enumerated() {
    if index > 0 {
      box(1366, y - 13, 308, 2, 0, gray(0.86))
      y += 24
    }
    for title in group {
      let active = title == tr("标准", "Standard") && highlight
      if active { box(1350, y - 24, 340, 48, 12, .systemBlue) }
      if checked.contains(title) { label("✓", 1362, y, 25, true) }
      label(title, 1400, y, 26, true, active ? .white : ink)
      y += 45
    }
  }
}
func menu(_ overlay: Overlay) {
  let showLayouts = overlay == .layouts || overlay == .standard
  let left: CGFloat = 792
  let top: CGFloat = 977
  shadow(28, 0.28) { box(left, top, 548, 500, 24, gray(0.968)) }
  let labels = [
    tr("用量明细", "Usage details"), tr("统计范围 · 本轮", "Scope · Turn"),
    tr("布局与字段 · 精简", "Layout & fields · Compact"),
    tr("会话 · 自动跟随 · 1 个对话进行中", "Chat · Following · 1 active chat"), tr("Codex 工具箱", "Codex tools"),
    tr("隐藏浮条", "Hide bar"), tr("重置位置", "Reset position"),
    "TokenWink · 0.5.0", tr("退出 TokenWink", "Quit TokenWink"),
  ]
  for (i, text) in labels.enumerated() {
    let y = top + CGFloat(34 + i * 48 + (i >= 4 ? 24 : 0) + (i >= 7 ? 24 : 0))
    if i == 4 || i == 7 { box(left + 25, y - 37, 498, 2, 0, gray(0.86)) }
    let active = (i == 0 && overlay == .usage) || (i == 2 && showLayouts)
    let tint: NSColor = active ? .white : ink
    if active { box(left + 6, y - 24, 536, 48, 12, .systemBlue) }
    label(text, left + 26, y, 26, true, tint)
    if i <= 4 || i == 7 { label("›", left + 508, y - 1, 38, true, tint) }
  }
  if showLayouts { layouts(overlay == .standard) }
  if overlay == .usage {
    let h = CGFloat(usage.representations[0].pixelsHigh)
    shadow(30, 0.25) { box(1344, 1477 - h, 820, h, 26, gray(0.98)) }
    usage.draw(in: rect(1344, 1477 - h, 820, h))
    // The native menu fixture and the freshly rendered hover card share a snapshot time.
    let stamp = DateFormatter()
    stamp.locale = Locale(identifier: tr("zh_CN", "en_US"))
    stamp.dateFormat = tr("yyyy年M月d日 HH:mm", "MMM d, yyyy HH:mm")
    let value = stamp.string(from: snapshot) as NSString
    let attrs: [NSAttributedString.Key: Any] = [
      .font: NSFont.monospacedDigitSystemFont(ofSize: 26, weight: .medium), .foregroundColor: ink,
    ]
    let size = value.size(withAttributes: attrs)
    box(1660, 1477 - h + 518, 488, 44, 0, gray(0.98))
    value.draw(
      at: CGPoint(x: 2129 - size.width, y: 1556 - (1477 - h + 540) - size.height / 2),
      withAttributes: attrs)
  }
}
struct Frame {
  var window = Window()
  var x: CGFloat = 316, y: CGFloat = 440, zoom: CGFloat = 1, hold: Double = 1.35
  var bar = 0, mode: Overlay = .none, click = false
}
var f = Frame()
var frames = [f]
func pause(_ seconds: Double, _ click: Bool = false) {
  f.hold = seconds
  f.click = click
  frames.append(f)
  f.click = false
}
func move(_ x: CGFloat, _ y: CGFloat, _ n: Int, _ zoom: CGFloat? = nil) {
  let start = f
  for i in 1...n {
    let t = (1 - cos(CGFloat.pi * CGFloat(i) / CGFloat(n))) / 2
    f.x = start.x + (x - start.x) * t
    f.y = start.y + (y - start.y) * t
    f.zoom = start.zoom + ((zoom ?? start.zoom) - start.zoom) * t
    pause(0.075)
  }
}
move(257, 574, 4)
f.bar = 1
pause(0.13, true)
pause(1.55)
move(805, 1212, 5)
move(980, 1518, 6, 1.42)
pause(0.15)
f.bar = 2
pause(0.12, true)
move(1100, 1467, 3)
pause(1.35)
move(1298, 1515, 4)
pause(0.26)
f.mode = .card
pause(3.3)
f.mode = .none
move(1120, 1468, 2)
move(1098, 1515, 3)
f.mode = .menu
pause(0.15, true)
pause(1.4)
move(1080, 1012, 6)
f.mode = .usage
pause(2.95)
f.mode = .menu
move(1200, 1107, 3)
f.mode = .layouts
pause(1.45)
move(1430, 1107, 3)
move(1475, 579, 6)
f.mode = .standard
pause(0.7)
pause(0.14, true)
f.mode = .none
f.bar = 3
move(1310, 1390, 5)
pause(2.0)
move(710, 1518, 5)
f.bar = 4
pause(0.12, true)
move(788, 1395, 2)
pause(0.85)
move(640, 1150, 4, 1)
// Show a smaller window, click the green control, then restore the same window.
func resize(to end: Window, steps: Int) {
  let start = f.window
  for i in 1...steps {
    let t = (1 - cos(CGFloat.pi * CGFloat(i) / CGFloat(steps))) / 2
    f.window = Window(
      inset: start.inset + (end.inset - start.inset) * t,
      expanded: start.expanded + (end.expanded - start.expanded) * t)
    pause(0.075)
  }
}
resize(to: Window(inset: 1), steps: 3)
move(250, 86, 6)
pause(1.15)
pause(0.14, true)
resize(to: Window(expanded: 1), steps: 6)
pause(2.15)
move(138, 44, 3)
pause(0.14, true)
resize(to: Window(inset: 1), steps: 6)
pause(1.55)
// Loop back to the initial compact demonstration.
let dest = CGImageDestinationCreateWithURL(
  output as CFURL, UTType.gif.identifier as CFString, frames.count, nil)!
CGImageDestinationSetProperties(
  dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
for (index, frame) in frames.enumerated() {
  autoreleasepool {
    let shot = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: shot)!
    let ctx = NSGraphicsContext.current!.cgContext
    let scale = CGFloat(width) / 2688 * frame.zoom
    ctx.translateBy(x: CGFloat(width) / 2, y: 0)
    ctx.scaleBy(x: scale, y: scale)
    ctx.translateBy(x: -1344, y: 0)
    ctx.interpolationQuality = .high
    chat(frame.bar != 0, frame.window)
    let bar = bars[frame.bar]
    let w = CGFloat(bar.representations[0].pixelsWide)
    shadow(11, 0.25) {
      bar.draw(in: rect(frame.window.x + (frame.window.width - w) / 2, frame.window.barY, w, 60))
    }
    if frame.mode == .card {
      let height = 764 * detail.size.height / detail.size.width
      shadow(27, 0.26) { detail.draw(in: rect(962, 1476 - height, 764, height)) }
    }
    if frame.mode != .none && frame.mode != .card { menu(frame.mode) }
    let x = frame.x
    let y = 1556 - frame.y
    if frame.click {
      let circle = NSBezierPath(ovalIn: NSRect(x: x - 27, y: y - 27, width: 54, height: 54))
      NSColor.systemBlue.setStroke()
      circle.lineWidth = 4
      circle.stroke()
    }
    let pointer = NSBezierPath()
    pointer.move(to: CGPoint(x: x, y: y))
    for (dx, dy) in [(1, -34), (10, -25), (17, -40), (24, -36), (17, -22), (30, -22)] {
      pointer.line(to: CGPoint(x: x + CGFloat(dx), y: y + CGFloat(dy)))
    }
    pointer.close()
    pointer.lineJoinStyle = .round
    NSColor.white.setStroke()
    pointer.lineWidth = 4
    pointer.stroke()
    NSColor.black.setFill()
    pointer.fill()
    NSGraphicsContext.restoreGraphicsState()
    if frame.hold > 1 {
      try! shot.representation(using: .png, properties: [:])!.write(
        to: URL(fileURLWithPath: ".build/demo/full-\(index).png"))
    }
    CGImageDestinationAddImage(
      dest, shot.cgImage!,
      [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frame.hold]] as CFDictionary)
  }
}
precondition(CGImageDestinationFinalize(dest))
