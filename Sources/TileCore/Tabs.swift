import CoreGraphics

/// macOS makes each tab of a tabbed window a window of its own, with only the chosen one showing: choosing
/// another, opening one or closing one is one window going and another coming in the same place. Given an app's
/// windows that have `gone` (each may be known at several places: where it was put, where it was last seen) and
/// those that `came`, which took over from which.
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

/// How far from the same place; nil for another place. The tab bar coming or going can move the top or bottom edge,
/// never the sides: a new window opened a step down and across from the last is not a tab.
private func apart(_ a: CGRect, _ b: CGRect) -> CGFloat? {
  let across = max(abs(a.minX - b.minX), abs(a.width - b.width))
  let down = max(abs(a.minY - b.minY), abs(a.height - b.height))
  return across <= 10 && down <= 45 ? across + down : nil
}
