import CoreGraphics

extension CGRect {
  public var centre: CGPoint { CGPoint(x: midX, y: midY) }

  /// The same place, give or take `slack` points.
  public func near(_ r: CGRect, _ slack: CGFloat) -> Bool {
    abs(minX - r.minX) <= slack && abs(minY - r.minY) <= slack && sized(r, slack)
  }

  /// The same size, give or take `slack` points, wherever it is.
  public func sized(_ r: CGRect, _ slack: CGFloat) -> Bool {
    abs(width - r.width) <= slack && abs(height - r.height) <= slack
  }
}
