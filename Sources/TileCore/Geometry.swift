import CoreGraphics

extension CGRect {
  public var centre: CGPoint { CGPoint(x: midX, y: midY) }

  /// Equal within `slack` points.
  public func near(_ r: CGRect, _ slack: CGFloat) -> Bool {
    abs(minX - r.minX) <= slack && abs(minY - r.minY) <= slack && sized(r, slack)
  }

  /// Same size within `slack` points.
  public func sized(_ r: CGRect, _ slack: CGFloat) -> Bool {
    abs(width - r.width) <= slack && abs(height - r.height) <= slack
  }
}
