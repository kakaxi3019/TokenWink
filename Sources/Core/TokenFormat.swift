// Decimal token counts only. Round once, without converting large Int values to Double.
package func compact(_ count: Int) -> String {
  guard count >= 1_000 else { return String(count) }
  if count < 10_000 {
    let digits = String(count)
    return "\(digits.prefix(1)),\(digits.suffix(3))"
  }
  let step: Int
  let scale: Int
  let suffix: String
  // Promote at the first count that would round to 1000 of the smaller unit.
  switch count {
  case ..<999_950: (step, scale, suffix) = (100, 10, "K")
  case ..<999_995_000: (step, scale, suffix) = (10_000, 100, "M")
  case ..<999_995_000_000: (step, scale, suffix) = (10_000_000, 100, "B")
  default: (step, scale, suffix) = (10_000_000_000, 100, "T")
  }
  let rounded = count / step + (count % step >= step / 2 ? 1 : 0)
  let whole = rounded / scale
  let fraction = rounded % scale
  if fraction == 0 { return "\(whole)\(suffix)" }
  if scale == 10 { return "\(whole).\(fraction)\(suffix)" }
  if fraction % 10 == 0 { return "\(whole).\(fraction / 10)\(suffix)" }
  return "\(whole).\(fraction / 10)\(fraction % 10)\(suffix)"
}
