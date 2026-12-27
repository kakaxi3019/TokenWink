/// A TokenWink dialog can continue an existing Codex workspace, never create one.
public struct StripVisibility {
  public private(set) var pid: Int32?
  public init() {}

  public mutating func focus(codex: Int32?, own: Bool) {
    if !own || codex != nil { pid = codex }
  }

  public func background(hidden: Bool, hasWindow: Bool) -> Bool {
    pid == nil || (!hidden && !hasWindow)
  }
}
