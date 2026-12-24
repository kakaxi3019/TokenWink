import Cocoa
import Core

// A read-only view avoids the disabled appearance AppKit gives actionless menu rows.
final class UsageMenu: NSView {
  override var isFlipped: Bool { true }

  init(title: String, usage: Usage, quota: Quota?, now: Date = Date()) {
    let samples = [usage.turn, usage.total, usage.last]
    let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    let longest =
      samples.compactMap { $0 }.map { value in
        (exact(value.sum) as NSString).size(withAttributes: [.font: numberFont]).width
      }.max() ?? 0
    let column = max(100, ceil(longest) + 14)
    let width = 110 + column * 3
    super.init(frame: NSRect(x: 0, y: 0, width: width, height: 1))

    let dark = NSColor.labelColor
    let accent = NSColor(name: nil) { appearance in
      appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 0.46, green: 0.82, blue: 1, alpha: 1)
        : NSColor(srgbRed: 0.02, green: 0.33, blue: 0.64, alpha: 1)
    }
    var y: CGFloat = 10
    func text(
      _ value: String, _ x: CGFloat, _ w: CGFloat, right: Bool = false,
      bold: Bool = false, color: NSColor = .labelColor
    ) {
      let field = NSTextField(labelWithString: value)
      field.font = bold ? .monospacedDigitSystemFont(ofSize: 13, weight: .semibold) : numberFont
      field.textColor = color
      field.alignment = right ? .right : .left
      field.lineBreakMode = .byTruncatingTail
      field.maximumNumberOfLines = 1
      field.frame = NSRect(x: x, y: y, width: w, height: 19)
      addSubview(field)
    }
    func rule() {
      y += 4
      let divider = NSBox(frame: NSRect(x: 16, y: y, width: width - 32, height: 1))
      divider.boxType = .separator
      addSubview(divider)
      y += 11
    }
    func pair(_ key: String, _ value: String) {
      text(key, 16, 90, bold: true)
      text(value, 106, width - 122, right: true)
      y += 23
    }
    let calls = usage.turnCalls.map { "本轮调用 " + exact($0) + " 次" } ?? "本轮调用 —"
    let badge = ceil((calls as NSString).size(withAttributes: [.font: numberFont]).width) + 12
    text(title, 16, width - badge - 40, bold: true)
    text(calls, width - badge - 16, badge, right: true, bold: true, color: accent)
    y += 23
    rule()
    func line(_ name: String, _ values: [String], bold: Bool = false) {
      text(name, 16, 78, bold: bold)
      for (index, value) in values.enumerated() {
        text(
          value, 94 + CGFloat(index) * column, column, right: true, bold: bold,
          color: index == 0 && bold ? accent : dark)
      }
      y += 23
    }
    line("Token", ["本轮", "会话累计", "单次调用"], bold: true)
    func numbers(_ key: KeyPath<Counts, Int>) -> [String] {
      samples.map { sample in sample.map { exact($0[keyPath: key]) } ?? "—" }
    }
    line("总处理量", numbers(\.sum), bold: true)
    line("输入", numbers(\.input))
    line("　未命中", numbers(\.missed))
    line("　缓存命中", numbers(\.cache))
    line("输出", numbers(\.output))
    line("命中率", samples.map { $0?.rate ?? "—" })
    if let ctx = usage.context {
      rule()
      pair("上下文", exact(ctx.used) + " / " + exact(ctx.limit) + "   剩余 " + exact(ctx.remaining))
    }
    if let q = quota {
      rule()
      pair("额度快照", q.timestamp.formatted(date: .abbreviated, time: .shortened))
      let windows = [q.primary, q.secondary].compactMap { $0 }
      if q.isStale(at: now) || windows.isEmpty {
        pair("订阅额度", "等待新的额度记录")
      } else {
        for w in windows {
          pair(
            w.period,
            "剩余 " + w.percent(at: now) + "    " + w.countdown(at: now)
              + (w.reset > now ? "后重置" : ""))
        }
      }
    }
    setFrameSize(NSSize(width: width, height: y + 5))
  }

  required init?(coder: NSCoder) { nil }
}
