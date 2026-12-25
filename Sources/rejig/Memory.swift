import AppKit
import TileCore

/// What is kept of the desktops while Rejig is not running, an update being the usual reason: each one's
/// layout, and whether tiling was off there. Spaces and windows go by the window server's numbers, which stay
/// the same until the next login; a window's owner is kept too, for telling a number that was given out again.
struct Memory: Codable, Equatable {
  struct Desk: Codable, Equatable {
    var enabled = true
    var shape = Shape()
  }
  var desks: [Int: Desk] = [:]
  var owners: [Int: Int32] = [:]  // window number -> the process it belongs to
  var forced: Set<Int> = []  // put in the layout by hand, whatever the rules say

  private static let key = "layouts"

  static func load() -> Memory {
    guard let data = UserDefaults.standard.data(forKey: key), var m = try? JSONDecoder().decode(Memory.self, from: data) else { return Memory() }
    let there = Dictionary(ServerWindow.list().map { (Int($0.number), $0.pid) }, uniquingKeysWith: { a, _ in a })
    m.owners = m.owners.filter { there[$0.key] == $0.value }
    m.forced = m.forced.filter { m.owners[$0] != nil }
    m.desks = m.desks.filter { !$0.value.enabled || $0.value.shape.windows.contains { m.owners[$0] != nil } }
    return m
  }

  func save() {
    if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Memory.key) }
  }
}

extension Manager {
  /// A Space met for the first time since launch gets back what it had: whether it tiles at once, its layout
  /// as soon as its windows are known.
  func recall(_ tree: Tree, _ space: Int) {
    guard let desk = remembered.desks.removeValue(forKey: space) else { return }
    tree.enabled = desk.enabled
    let windows = desk.shape.windows.filter { remembered.owners[$0] != nil }
    if !windows.isEmpty { returning.append((tree, desk.shape, windows, 0, Date() + 6)) }
  }

  /// Lays the returning Spaces out as they were. An app slow to answer brings its windows late, so each is
  /// looked at again for a few seconds, and only when more of its windows have been met.
  func restore(_ home: [Int: Tree]) {
    guard !returning.isEmpty else { return }
    let known = windowNumbers()
    for i in returning.indices {
      let r = returning[i]
      func find(_ n: Int) -> Int? {
        guard remembered.owners[n] != nil, let id = known[CGWindowID(n)] else { return nil }
        return home[id] === r.tree ? id : nil  // not one that floats, or has gone to another desktop since
      }
      let met = r.windows.filter { find($0) != nil }.count
      guard met > r.met else { continue }
      returning[i].met = met
      r.tree.take(r.shape, find)
    }
    returning.removeAll { $0.met == $0.windows.count || $0.until < Date() }
  }

  /// Written down a moment after a change, not at quit: an update may end us without a goodbye.
  func remember() {
    guard started, !remembering else { return }
    remembering = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      self.remembering = false
      self.writeDown()
    }
  }

  func writeDown() {
    // half way through coming back, what is here is less than what was kept
    returning.removeAll { $0.until < Date() }
    guard started, returning.isEmpty else { return remember() }
    var now = remembered  // Spaces not visited since launch are still owed theirs
    now.desks = now.desks.filter { spaces.has($0.key) }
    func number(_ id: Int) -> Int? {
      guard id != Manager.hole, let w = wins[id], w.pid != getpid(), let n = numbers[id] else { return nil }
      now.owners[Int(n)] = w.pid
      return Int(n)
    }
    // markers of our own (negative) mean nothing to the next launch
    for (space, tree) in trees where space > 0 && spaces.has(space) {
      let shape = tree.shape(number)
      now.desks[space] = shape.windows.isEmpty && tree.enabled ? nil : .init(enabled: tree.enabled, shape: shape)
    }
    now.forced.formUnion(userTile.compactMap(number))
    let kept = Set(now.desks.values.flatMap(\.shape.windows)).union(now.forced)
    now.owners = now.owners.filter { kept.contains($0.key) }
    guard now != written else { return }
    written = now
    now.save()
  }
}
