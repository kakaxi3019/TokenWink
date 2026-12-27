import Foundation

// Keep the longest ordered prefix that fits, including a measured overflow marker.
package struct StripLayout {
  package let visible: Int
  package let wrap: Int?

  // A nil field is a scope, pin or activity indicator. Use a single warning
  // for context when both its absolute value and percentage are selected.
  package static func compactOrder(_ fields: [Metric?], contextWarning: Bool, quotaWarning: Bool) -> [Int] {
    let context: Metric = fields.contains(.contextPercent) ? .contextPercent : .context
    func priority(_ field: Metric?) -> Int {
      guard let field else { return 0 }
      if (field == context && contextWarning) || (field == .quota && quotaWarning) { return 1 }
      if field == .input || field == .output { return 2 }
      return 3
    }
    return fields.indices.sorted { priority(fields[$0]) < priority(fields[$1]) }
  }

  package init(
    widths: [CGFloat], gap: CGFloat, limit: CGFloat, more: CGFloat,
    separatesGroups: (Int) -> Bool = { _ in false }
  ) {
    var line: CGFloat = 0
    var split: Int?
    var best = 0
    var bestSplit: Int?
    for (index, width) in widths.enumerated() {
      let next = line == 0 ? width : line + gap + width
      if next > limit {
        if split != nil { break }
        split = index
        line = width
      } else {
        line = next
      }
      if index + 1 == widths.count || line + gap + more <= limit {
        best = index + 1
        bestSplit = split
      } else if split == nil {
        best = index + 1
        bestSplit = best
      }
    }
    visible = best
    // Once the field count is fixed, balance rows without changing their order.
    if let split = bestSplit {
      let total =
        widths.prefix(best).reduce(0, +) + CGFloat(best - 1) * gap
        + (best < widths.count ? gap + more : 0)
      var left: CGFloat = 0
      var difference = CGFloat.infinity
      for i in 0..<split {
        left += widths[i] + (i == 0 ? 0 : gap)
        let right = total - left - gap
        // Prefer a nearby group boundary, but do not orphan a field to reach one.
        let score = abs(left - right) - (separatesGroups(i + 1) ? total * 0.25 : 0)
        if right <= limit && score < difference {
          bestSplit = i + 1
          difference = score
        }
      }
    }
    wrap = bestSplit
  }
}
