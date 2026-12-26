import CoreGraphics

public enum Orientation {
  case h, v
  public var flipped: Orientation { self == .h ? .v : .h }
}

public enum Layout { case tiles, accordion }

public enum Direction: String {
  case left, down, up, right
  public var axis: Orientation { self == .left || self == .right ? .h : .v }
  public var sign: Int { self == .right || self == .down ? 1 : -1 }
}

public struct Gaps {
  public var inner: CGFloat = 5
  public var top: CGFloat = 7
  public var left: CGFloat = 5
  public var bottom: CGFloat = 5
  public var right: CGFloat = 5
  public var accordion: CGFloat = 30
  /// Maximum width of a window that is alone on its workspace. 0 for no limit.
  public var solo: CGFloat = 0
  public init() {}
}

public final class Node {
  public internal(set) var window: Int?  // nil on containers
  public var layout = Layout.tiles
  public var orientation: Orientation
  public var children: [Node] = []
  public var weight: CGFloat = 1
  public weak var parent: Node?
  public var rect = CGRect.zero  // from the last layout pass

  init(window: Int? = nil, orientation: Orientation = .h) {
    self.window = window
    self.orientation = orientation
  }

  var leaves: [Node] {
    var out: [Node] = []
    collect(&out)
    return out
  }
  private func collect(_ out: inout [Node]) {
    if window != nil { out.append(self) } else { children.forEach { $0.collect(&out) } }
  }

  func leaf(_ id: Int) -> Node? {
    if window != nil { return window == id ? self : nil }
    for c in children { if let found = c.leaf(id) { return found } }
    return nil
  }
  var index: Int? { parent?.children.firstIndex { $0 === self } }
}

/// The layout tree of one workspace. The origin is top left, as in the Accessibility API.
public final class Tree {
  public private(set) var root: Node
  public var defaultOrientation: Orientation
  public var focused: Int?
  public var zoomed: Int?
  /// Whether tiling is on for this workspace.
  public var enabled = true

  public init(orientation: Orientation) {
    defaultOrientation = orientation
    root = Node(orientation: orientation)
  }

  public var windows: [Int] { root.leaves.compactMap(\.window) }
  public func contains(_ id: Int) -> Bool { leaf(id) != nil }
  func leaf(_ id: Int) -> Node? { root.leaf(id) }

  /// Inserts after the focused window.
  public func insert(_ id: Int) {
    guard leaf(id) == nil else { return }
    let node = Node(window: id)
    if let f = focused.flatMap(leaf), let p = f.parent, let i = f.index {
      attach(node, to: p, at: i + 1)
    } else {
      attach(node, to: root, at: root.children.count)
    }
    normalize()
  }

  /// Puts `id` after `beside` along `axis`, in a new container if theirs runs the other way.
  public func split(_ beside: Int, with id: Int, _ axis: Orientation) {
    if leaf(id) != nil, id != beside { remove(id) }
    guard leaf(id) == nil, let t = leaf(beside), let p = t.parent, let i = t.index else { return insert(id) }
    let node = Node(window: id)
    if p.children.count == 1 { p.orientation = axis }
    if p.orientation == axis {
      attach(node, to: p, at: i + 1)
    } else {
      let c = Node(orientation: axis)
      c.weight = t.weight
      p.children[i] = c
      c.parent = p
      c.children = [t, node]
      for child in c.children {
        child.parent = c
        child.weight = 1
      }
    }
    normalize()
  }

  public func remove(_ id: Int) {
    guard let n = leaf(id) else { return }
    detach(n)
    if focused == id { focused = nil }
    if zoomed == id { zoomed = nil }
    normalize()
  }

  public func layout(in area: CGRect, gaps: Gaps) -> [Int: CGRect] {
    let inner = CGRect(
      x: area.minX + gaps.left, y: area.minY + gaps.top,
      width: area.width - gaps.left - gaps.right, height: area.height - gaps.top - gaps.bottom)
    var out: [Int: CGRect] = [:]
    let lone = gaps.solo > 0 && inner.width > gaps.solo && windows.count == 1
    place(root, lone ? inner.insetBy(dx: (inner.width - gaps.solo) / 2, dy: 0) : inner, gaps, &out)
    if let z = zoomed, out[z] != nil { out[z] = inner }
    return out
  }

  /// Returns false at the edge of the workspace.
  public func move(_ id: Int, _ dir: Direction) -> Bool {
    guard let n = leaf(id) else { return false }
    if let (anchor, sib) = adjacent(n, dir), let p = anchor.parent {
      if anchor === n, sib.window != nil {
        p.children.swapAt(n.index!, sib.index!)
      } else if anchor === n {  // enter a sibling container at the near edge
        detach(n)
        attach(n, to: sib, at: dir.sign > 0 ? 0 : sib.children.count)
      } else {  // leave the nested container
        detach(n)
        let i = anchor.index!
        attach(n, to: p, at: dir.sign > 0 ? i + 1 : i)
      }
    } else if root.orientation != dir.axis, root.children.count > 1 {
      detach(n)
      let old = root
      root = Node(orientation: dir.axis)
      root.children = [old]
      old.parent = root
      attach(n, to: root, at: dir.sign > 0 ? 1 : 0)
    } else {
      return false
    }
    normalize()
    return true
  }

  /// Groups a window with its neighbour in a new container.
  public func join(_ id: Int, _ dir: Direction) -> Bool {
    guard let n = leaf(id), let (_, sib) = adjacent(n, dir), let p = sib.parent else { return false }
    detach(n)
    let c = Node(orientation: p.orientation.flipped)
    c.weight = sib.weight
    p.children[sib.index!] = c
    c.parent = p
    c.children = dir.sign > 0 ? [n, sib] : [sib, n]
    for child in c.children {
      child.parent = c
      child.weight = 1
    }
    normalize()
    return true
  }

  /// Swaps two windows. Each slot keeps its size.
  public func swap(_ a: Int, _ b: Int) {
    guard let x = leaf(a), let y = leaf(b), let px = x.parent, let py = y.parent, let i = x.index, let j = y.index
    else { return }
    px.children[i] = y
    py.children[j] = x
    x.parent = py
    y.parent = px
    (x.weight, y.weight) = (y.weight, x.weight)
  }

  /// Resizes along the parent's orientation, or along `axis`, taking the space from siblings. Returns false
  /// if nothing changed.
  @discardableResult
  public func resize(_ id: Int, by delta: CGFloat, inner: CGFloat, axis: Orientation? = nil) -> Bool {
    guard var n = leaf(id) else { return false }
    while let p = n.parent,
      p.children.count < 2 || p.layout == .accordion || (axis != nil && p.orientation != axis)
    { n = p }
    guard let p = n.parent else { return false }
    let count = CGFloat(p.children.count)
    let total = (p.orientation == .h ? p.rect.width : p.rect.height) - inner * (count - 1)
    let sum = p.children.map(\.weight).reduce(0, +)
    guard total > 0 else { return false }
    let cur = total * n.weight / sum
    let new = min(max(cur + delta, 50), total - 50 * (count - 1))
    guard new > 0, total > cur, abs(new - cur) > 0.5 else { return false }
    for c in p.children {
      c.weight = c === n ? new : total * c.weight / sum * (total - new) / (total - cur)
    }
    return true
  }

  /// The windows in the same accordion as `id`, or empty.
  public func pile(_ id: Int) -> [Int] {
    guard let p = leaf(id)?.parent, p.layout == .accordion else { return [] }
    return p.leaves.compactMap(\.window)
  }

  /// Switches to `layout`, or flips its orientation if already set.
  public func cycle(_ id: Int, _ layout: Layout) {
    guard let p = leaf(id)?.parent else { return }
    if p.layout == layout {
      p.orientation = p.orientation.flipped
    } else {
      p.layout = layout
      p.orientation = .h
    }
    normalize()
  }

  /// Makes all tiles in each container the same size.
  public func balance() {
    func even(_ n: Node) {
      n.weight = 1
      n.children.forEach(even)
    }
    even(root)
  }

  /// Gives `old`'s tile, focus and zoom to `id`.
  public func replace(_ old: Int, with id: Int) {
    guard let n = leaf(old), old != id else { return }
    if leaf(id) != nil { remove(id) }
    n.window = id
    if focused == old { focused = id }
    if zoomed == old { zoomed = id }
  }

  public func flatten() {
    let leaves = root.leaves
    root = Node(orientation: defaultOrientation)
    root.children = leaves
    for l in leaves {
      l.parent = root
      l.weight = 1
    }
  }

  // MARK: internals

  func adopt(_ new: Node) {
    root = new
    root.weight = 1
    normalize()
  }

  private func attach(_ n: Node, to p: Node, at i: Int) {
    // Average weight, so existing proportions are kept.
    n.weight = p.children.isEmpty ? 1 : p.children.map(\.weight).reduce(0, +) / CGFloat(p.children.count)
    p.children.insert(n, at: i)
    n.parent = p
  }

  private func detach(_ n: Node) {
    n.parent?.children.removeAll { $0 === n }
    n.parent = nil
  }

  /// The neighbour in `dir`, and the ancestor of `n` that is its sibling.
  private func adjacent(_ n: Node, _ dir: Direction) -> (anchor: Node, sibling: Node)? {
    var a = n
    while let p = a.parent, let i = a.index {
      let t = i + dir.sign
      if p.orientation == dir.axis, p.children.indices.contains(t) { return (a, p.children[t]) }
      a = p
    }
    return nil
  }

  /// Removes single-child containers and alternates orientations between levels.
  private func normalize() {
    flatten(root)
    while root.children.count == 1, root.children[0].window == nil {
      root = root.children[0]
      root.parent = nil
    }
    if root.children.count <= 1 { root.orientation = defaultOrientation }
    if root.children.isEmpty { root.layout = .tiles }
    alternate(root)
  }

  private func flatten(_ n: Node) {
    n.children.forEach(flatten)
    n.children = n.children.flatMap { c -> [Node] in
      if c.window != nil || c.children.count > 1 { return [c] }
      c.children.first?.weight = c.weight
      return c.children
    }
    n.children.forEach { $0.parent = n }
  }

  private func alternate(_ n: Node) {
    for c in n.children where c.window == nil {
      if c.orientation == n.orientation { c.orientation = n.orientation.flipped }
      alternate(c)
    }
  }

  private func place(_ n: Node, _ r: CGRect, _ g: Gaps, _ out: inout [Int: CGRect]) {
    n.rect = r
    if let w = n.window {
      out[w] = r
      return
    }
    let count = n.children.count
    let horizontal = n.orientation == .h
    switch n.layout {
    case .tiles:
      let total = (horizontal ? r.width : r.height) - g.inner * CGFloat(count - 1)
      let sum = n.children.map(\.weight).reduce(0, +)
      var offset = horizontal ? r.minX : r.minY
      for c in n.children {
        let len = total * c.weight / sum
        place(
          c,
          horizontal
            ? CGRect(x: offset, y: r.minY, width: len, height: r.height)
            : CGRect(x: r.minX, y: offset, width: r.width, height: len), g, &out)
        offset += len + g.inner
      }
    case .accordion:
      for (i, c) in n.children.enumerated() {
        let before = i > 0 ? g.accordion : 0
        let after = i < count - 1 ? g.accordion : 0
        place(
          c,
          horizontal
            ? CGRect(x: r.minX + before, y: r.minY, width: r.width - before - after, height: r.height)
            : CGRect(x: r.minX, y: r.minY + before, width: r.width, height: r.height - before - after),
          g, &out)
      }
    }
  }
}

/// The nearest rect in `dir`, by centre, with sideways distance counted double.
public func nearest(from: CGRect, _ dir: Direction, in rects: [Int: CGRect]) -> Int? {
  rects.compactMap { id, r -> (Int, CGFloat)? in
    let dx = r.midX - from.midX, dy = r.midY - from.midY
    let (along, across) = dir.axis == .h ? (dx * CGFloat(dir.sign), dy) : (dy * CGFloat(dir.sign), dx)
    return along > 1 ? (id, along + 2 * abs(across)) : nil
  }.min { $0.1 < $1.1 }?.0
}

/// The next position for a floating window. Each axis steps through near half, full and far half, then on to
/// `next`, the display on that side.
/// A window that can't shrink to half always reads as full, so it never reaches the next display.
public func snap(_ frame: CGRect, in area: CGRect, _ dir: Direction, inner: CGFloat, next: CGRect? = nil) -> CGRect {
  // 0 near half, 1 full (or neither), 2 far half
  func slot(_ lo: CGFloat, _ len: CGFloat, _ from: CGFloat, _ span: CGFloat) -> Int {
    guard abs(len - (span - inner) / 2) < 20 else { return 1 }
    return abs(lo - from) < 20 ? 0 : abs(lo + len - from - span) < 20 ? 2 : 1
  }
  func place(_ slot: Int, _ from: CGFloat, _ span: CGFloat) -> (CGFloat, CGFloat) {
    let half = (span - inner) / 2
    return slot == 1 ? (from, span) : (slot == 0 ? from : from + half + inner, half)
  }
  var h = slot(frame.minX, frame.width, area.minX, area.width)
  var v = slot(frame.minY, frame.height, area.minY, area.height)
  var area = area
  if dir.axis == .h { h += dir.sign } else { v += dir.sign }
  if !(0...2).contains(h) || !(0...2).contains(v) {
    guard let next else { return frame }
    area = next
    if dir.axis == .h { h = dir.sign > 0 ? 0 : 2 } else { v = dir.sign > 0 ? 0 : 2 }
  }
  let (x, w) = place(h, area.minX, area.width)
  let (y, height) = place(v, area.minY, area.height)
  return CGRect(x: x, y: y, width: w, height: height)
}

/// Swaps two floating windows that are side by side and equally tall (or stacked and equally wide). Returns
/// the neighbour and both new frames.
public func trade(_ frame: CGRect, _ dir: Direction, with others: [Int: CGRect], gap: CGFloat) -> (id: Int, mover: CGRect, other: CGRect)? {
  let h = dir.axis == .h
  for (id, o) in others.sorted(by: { $0.key < $1.key }) {
    let across = h ? abs(o.minY - frame.minY) + abs(o.height - frame.height) : abs(o.minX - frame.minX) + abs(o.width - frame.width)
    let meet = h ? (dir.sign > 0 ? o.minX - frame.maxX : frame.minX - o.maxX) : (dir.sign > 0 ? o.minY - frame.maxY : frame.minY - o.maxY)
    guard across < 12, meet > -12, meet < gap + 12 else { continue }
    var (mover, other) = (frame, o)
    if h {
      let (lo, hi) = (min(frame.minX, o.minX), max(frame.maxX, o.maxX))
      mover.origin.x = dir.sign > 0 ? hi - frame.width : lo
      other.origin.x = dir.sign > 0 ? lo : hi - o.width
    } else {
      let (lo, hi) = (min(frame.minY, o.minY), max(frame.maxY, o.maxY))
      mover.origin.y = dir.sign > 0 ? hi - frame.height : lo
      other.origin.y = dir.sign > 0 ? lo : hi - o.height
    }
    return (id, mover, other)
  }
  return nil
}

/// The frame for a named place, nil if unknown.
public func place(_ name: String, in area: CGRect, inner: CGFloat, size: CGSize) -> CGRect? {
  // `count` of `parts` equal slices, beginning at `start`
  func cut(_ from: CGFloat, _ span: CGFloat, _ parts: CGFloat, _ start: CGFloat, _ count: CGFloat = 1) -> (CGFloat, CGFloat) {
    let one = (span - inner * (parts - 1)) / parts
    return (from + start * (one + inner), one * count + inner * (count - 1))
  }
  var x = (area.minX, area.width), y = (area.minY, area.height)
  switch name {
  case "maximize": break
  case "almost-maximize": return area.insetBy(dx: area.width * 0.05, dy: area.height * 0.05)
  case "center":
    let w = min(size.width, area.width), h = min(size.height, area.height)
    return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
  case "reasonable-size":
    let w = min(area.width * 0.6, 1025), h = min(area.height * 0.6, 900)
    return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
  case "top-left", "top-right", "bottom-left", "bottom-right":
    x = cut(area.minX, area.width, 2, name.hasSuffix("left") ? 0 : 1)
    y = cut(area.minY, area.height, 2, name.hasPrefix("top") ? 0 : 1)
  case "left-half", "right-half": x = cut(area.minX, area.width, 2, name.hasPrefix("left") ? 0 : 1)
  case "top-half", "bottom-half": y = cut(area.minY, area.height, 2, name.hasPrefix("top") ? 0 : 1)
  case "left-third": x = cut(area.minX, area.width, 3, 0)
  case "center-third": x = cut(area.minX, area.width, 3, 1)
  case "right-third": x = cut(area.minX, area.width, 3, 2)
  case "left-two-thirds": x = cut(area.minX, area.width, 3, 0, 2)
  case "right-two-thirds": x = cut(area.minX, area.width, 3, 1, 2)
  case "first-fourth": x = cut(area.minX, area.width, 4, 0)
  case "second-fourth": x = cut(area.minX, area.width, 4, 1)
  case "third-fourth": x = cut(area.minX, area.width, 4, 2)
  case "last-fourth": x = cut(area.minX, area.width, 4, 3)
  case let n where n.hasSuffix("-sixth"):
    // "top-left-sixth" to "bottom-right-sixth", on a 3 x 2 grid
    let parts = n.dropLast(6).split(separator: "-")
    guard parts.count == 2, let row = parts.first, let col = parts.last,
      let cx = ["left": 0, "center": 1, "right": 2][String(col)],
      let cy = ["top": 0, "bottom": 1][String(row)]
    else { return nil }
    x = cut(area.minX, area.width, 3, CGFloat(cx))
    y = cut(area.minY, area.height, 2, CGFloat(cy))
  default: return nil
  }
  return CGRect(x: x.0, y: y.0, width: x.1, height: y.1)
}
