import CoreGraphics
import Foundation

/// An eased animation between two frames. Times are in seconds.
public struct Glide {
  public var from: CGRect
  public let to: CGRect
  public let start: Double
  public let length: Double

  public init(from: CGRect, to: CGRect, start: Double, length: Double) {
    (self.from, self.to, self.start, self.length) = (from, to, start, length)
  }

  public func over(at now: Double) -> Bool { now >= start + length }

  /// Rounded to whole points, because fractions blur text.
  public func frame(at now: Double) -> CGRect {
    if over(at: now) { return to }
    let left = 1 - min(1, max(0, (now - start) / length))
    let t = CGFloat(1 - left * left * left * left * left)
    func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * t).rounded() }
    // Interpolate edges rather than sizes, which keeps the gaps between neighbours constant.
    let (x, y) = (mix(from.minX, to.minX), mix(from.minY, to.minY))
    return CGRect(x: x, y: y, width: mix(from.maxX, to.maxX) - x, height: mix(from.maxY, to.maxY) - y)
  }
}
