import AppKit
import TileCore

/// Layouts and tiling state, kept across restarts. Uses window server ids, which are stable until logout. The
/// owner's pid guards against reused window numbers.
struct Memory: Codable, Equatable {
  struct Desk: Codable, Equatable {
    var enabled = true
    var shape = Shape()
  }
  var desks: [Int: Desk] = [:]
  var owners: [Int: Int32] = [:]  // window number -> pid
  var forced: Set<Int> = []  // tiled by hand, regardless of rules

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
  /// Restores a Space's state when it is first seen after launch. Its layout follows in `restore`.
  func recall(_ tree: Tree, _ space: Int) {
    guard let desk = remembered.desks.removeValue(forKey: space) else { return }
    tree.enabled = desk.enabled
    let windows = desk.shape.windows.filter { remembered.owners[$0] != nil }
    if !windows.isEmpty { pendingRestores.append((tree, desk.shape, windows, 0, Date() + 6)) }
  }

  /// Rebuilds saved layouts. Slow apps report their windows late, so this repeats for a few seconds as more
  /// turn up.
  func restore(_ home: [Int: Tree]) {
    guard !pendingRestores.isEmpty else { return }
    let known = windowNumbers()
    for i in pendingRestores.indices {
      let r = pendingRestores[i]
      func find(_ n: Int) -> Int? {
        guard remembered.owners[n] != nil, let id = known[CGWindowID(n)] else { return nil }
        return home[id] === r.tree ? id : nil  // skip windows that float or have moved
      }
      let met = r.windows.filter { find($0) != nil }.count
      guard met > r.met else { continue }
      pendingRestores[i].met = met
      r.tree.take(r.shape, find)
    }
    pendingRestores.removeAll { $0.met == $0.windows.count || $0.until < Date() }
  }

  /// Debounced. Saved on change because an update can kill us without notice.
  func remember() {
    guard started, !saveScheduled else { return }
    saveScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
      self.saveScheduled = false
      self.writeDown()
    }
  }

  func writeDown() {
    // Don't overwrite a layout that is still being restored.
    pendingRestores.removeAll { $0.until < Date() }
    guard started, pendingRestores.isEmpty else { return remember() }
    var now = remembered  // keep Spaces not visited since launch
    now.desks = now.desks.filter { spaces.has($0.key) }
    func number(_ id: Int) -> Int? {
      guard id != Manager.placeholder, let w = wins[id], w.pid != getpid(), let n = numbers[id] else { return nil }
      now.owners[Int(n)] = w.pid
      return Int(n)
    }
    // Negative ids are our own markers, which don't outlive the process.
    for (space, tree) in trees where space > 0 && spaces.has(space) {
      let shape = tree.shape(number)
      now.desks[space] = shape.windows.isEmpty && tree.enabled ? nil : .init(enabled: tree.enabled, shape: shape)
    }
    now.forced.formUnion(userTile.compactMap(number))
    let kept = Set(now.desks.values.flatMap(\.shape.windows)).union(now.forced)
    now.owners = now.owners.filter { kept.contains($0.key) }
    guard now != lastSavedMemory else { return }
    lastSavedMemory = now
    now.save()
  }
}
