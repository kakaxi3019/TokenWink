import Cocoa
import Core

// A read-only view avoids the disabled appearance AppKit gives actionless menu rows.
final class UsageMenu: NSView {
  override var isFlipped: Bool { true }

  init(title: String, usage: Usage, quota: Quota?, now: Date = Date()) {
    let samples = [usage.turn, usage.sessionTotal, usage.last]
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
    let calls =
      usage.turnCalls.map { tr("本轮调用 ", "Turn calls ") + exact($0) + tr(" 次", "") }
      ?? tr("本轮调用 —", "Turn calls —")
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
    line(
      tr("Token", "Tokens"), [tr("本轮", "Turn"), usage.sessionTitle, tr("单次调用", "Last call")],
      bold: true)
    func numbers(_ key: KeyPath<Counts, Int>) -> [String] {
      samples.map { sample in sample.map { exact($0[keyPath: key]) } ?? "—" }
    }
    line(tr("总处理量", "Total"), numbers(\.sum), bold: true)
    line(tr("输入", "Input"), numbers(\.input))
    line(tr("　未命中", "  Uncached"), numbers(\.missed))
    line(tr("　缓存命中", "  Cached"), numbers(\.cache))
    line(tr("输出", "Output"), numbers(\.output))
    line(tr("命中率", "Hit rate"), samples.map { $0?.rate ?? "—" })
    if let ctx = usage.context {
      rule()
      pair(
        tr("上下文", "Context"),
        exact(ctx.used) + " / " + exact(ctx.limit) + tr("   剩余 ", "   Left ") + exact(ctx.remaining)
      )
    }
    if let q = quota {
      rule()
      pair(
        q.isStale(at: now) ? tr("快照已过期", "Out of date") : tr("额度快照", "As of"),
        q.timestamp.formatted(date: .abbreviated, time: .shortened))
      let windows = [q.primary, q.secondary].compactMap { $0 }
      if let history = q.history(at: now) {
        pair(tr("上次剩余", "Last known"), history)
      } else if q.isStale(at: now) || windows.isEmpty {
        pair(tr("订阅额度", "Quota"), tr("等待新的额度记录", "Waiting for a new quota reading"))
      } else {
        for w in windows {
          pair(
            w.period,
            tr("剩余 ", "Left ") + w.percent(at: now) + "    " + w.countdown(at: now)
              + (w.reset > now ? tr("后重置", " to reset") : ""))
        }
      }
    }
    setFrameSize(NSSize(width: width, height: y + 5))
  }

  required init?(coder: NSCoder) { nil }
}
