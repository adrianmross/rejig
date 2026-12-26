import CoreGraphics

/// Matches windows that disappeared with ones that appeared in the same place. macOS makes each tab a
/// separate window and shows only the selected one, so this is what a tab change looks like. A window in
/// `gone` can have several known frames.
public func tabs(_ gone: [Int: [CGRect]], _ came: [Int: CGRect]) -> [Int: Int] {
  var out: [Int: Int] = [:], left = came
  for (old, places) in gone.sorted(by: { $0.key < $1.key }) {
    let off = left.compactMap { id, now in places.compactMap { apart($0, now) }.min().map { (id, $0) } }
    guard let best = off.min(by: { ($0.1, $0.0) < ($1.1, $1.0) }) else { continue }
    out[old] = best.0
    left[best.0] = nil
  }
  return out
}

/// Distance between two frames, or nil if they aren't the same window. The tab bar can change the height but
/// never the sides, unlike a new window that opens offset from the last.
private func apart(_ a: CGRect, _ b: CGRect) -> CGFloat? {
  let across = max(abs(a.minX - b.minX), abs(a.width - b.width))
  let down = max(abs(a.minY - b.minY), abs(a.height - b.height))
  return across <= 10 && down <= 45 ? across + down : nil
}
