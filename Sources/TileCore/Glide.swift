import CoreGraphics
import Foundation

/// A window's way from one frame to another: off quickly, then easing into place. `start` and
/// `length` in seconds, on whatever clock the caller reads.
public struct Glide {
  public var from: CGRect
  public let to: CGRect
  public let start: Double
  public let length: Double

  public init(from: CGRect, to: CGRect, start: Double, length: Double) {
    (self.from, self.to, self.start, self.length) = (from, to, start, length)
  }

  public func over(at now: Double) -> Bool { now >= start + length }

  /// Whole points, as a window at rest has: a fraction blurs its text.
  public func frame(at now: Double) -> CGRect {
    if over(at: now) { return to }
    let left = 1 - min(1, max(0, (now - start) / length))
    let t = CGFloat(1 - left * left * left * left * left)
    func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { (a + (b - a) * t).rounded() }
    // by its edges, so that neighbours gliding together keep the gap between them
    let (x, y) = (mix(from.minX, to.minX), mix(from.minY, to.minY))
    return CGRect(x: x, y: y, width: mix(from.maxX, to.maxX) - x, height: mix(from.maxY, to.maxY) - y)
  }
}
