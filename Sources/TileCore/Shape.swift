import CoreGraphics

/// A layout as it is written down, to be built again after a restart: the same tree, its windows by a
/// name that outlives us (the window server's number).
public struct Shape: Codable, Equatable {
  public var window: Int?
  public var accordion = false
  public var vertical = false
  public var weight = 1.0
  public var parts: [Shape] = []

  public init(window: Int? = nil, accordion: Bool = false, vertical: Bool = false, weight: Double = 1, parts: [Shape] = []) {
    self.window = window
    self.accordion = accordion
    self.vertical = vertical
    self.weight = weight
    self.parts = parts
  }

  /// Every window in it.
  public var windows: [Int] { window.map { [$0] } ?? parts.flatMap(\.windows) }
}

extension Tree {
  /// The tree with each window named by `name`; those without one are left out.
  public func shape(_ name: (Int) -> Int?) -> Shape {
    func draw(_ n: Node) -> Shape? {
      if let w = n.window { return name(w).map { Shape(window: $0, weight: Double(n.weight)) } }
      return Shape(
        accordion: n.layout == .accordion, vertical: n.orientation == .v, weight: Double(n.weight), parts: n.children.compactMap(draw))
    }
    return draw(root)!
  }

  /// Takes on a shape drawn earlier. `find` says which window a name is now, nil for one that is gone; windows
  /// already here that it does not mention are added after the rest.
  public func take(_ shape: Shape, _ find: (Int) -> Int?) {
    let here = windows
    var met = Set<Int>()
    func build(_ s: Shape) -> Node? {
      let node: Node
      if let name = s.window {
        guard let id = find(name), met.insert(id).inserted else { return nil }
        node = Node(window: id)
      } else {
        node = Node(orientation: s.vertical ? .v : .h)
        node.layout = s.accordion ? .accordion : .tiles
        node.children = s.parts.compactMap(build)
        node.children.forEach { $0.parent = node }
      }
      node.weight = s.weight.isFinite && s.weight > 0 ? CGFloat(s.weight) : 1
      return node
    }
    guard shape.window == nil, let new = build(shape), !met.isEmpty else { return }
    adopt(new)
    here.filter { !met.contains($0) }.forEach(insert)
  }
}
