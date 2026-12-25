import AppKit
import TileCore

/// How a window stands with us: what the next tab of the same window takes over.
struct Standing {
  let pid: pid_t
  let places: [CGRect]  // where it is, as far as is known
  let tree: Tree?
  let float: Bool, tile: Bool, stubborn: Bool
  let titled: Bool?
  let before: CGRect?, snappedTo: CGRect?
}

extension Manager {
  func standing(_ id: Int) -> Standing {
    let w = wins[id]
    let places = [rects[id], markAt[id], seen[id], settled[id]?.got, w.flatMap(motion.at), w.flatMap(motion.target)].compactMap { $0 }
    return Standing(
      pid: w?.pid ?? 0, places: places, tree: trees.values.first { $0.contains(id) }, float: userFloat.contains(id),
      tile: userTile.contains(id), stubborn: stubborn.contains(id), titled: titled[id], before: before[id], snappedTo: snappedTo[id])
  }

  /// Takes in what an app just said of its windows.
  func learn(_ windows: [Raw], _ app: NSRunningApplication, showing: Set<Int>? = nil) {
    let pid = app.processIdentifier, had = cache[pid] ?? [], now = adopt(windows, app)
    let showing = showing ?? Set(spaces.active().map(\.1))
    cache[pid] = now
    // on another desktop its windows are others, not other tabs
    if askedOn.updateValue(showing, forKey: pid) == showing { changeTabs(pid, from: had, to: now) }
  }

  /// A window with tabs keeps its place in the layout, or its floating, whichever of them is chosen.
  private func changeTabs(_ pid: pid_t, from had: [Seen], to now: [Seen]) {
    let (old, new) = (Set(had.map(\.id)), Set(now.map(\.id)))
    let came = now.filter { !old.contains($0.id) && $0.standard && !$0.fullscreen && ignored[$0.id] == nil }
    guard !came.isEmpty else { return }
    var left: [Int: Standing] = closed.filter { $0.value.pid == pid }
    var places = left.mapValues(\.places)
    for w in had where !new.contains(w.id) && !w.fullscreen && ignored[w.id] == nil {
      guard let win = wins[w.id], win.get(kAXMinimizedAttribute) != true else { continue }
      // a tab not chosen is on no desktop at all; this one has only gone to another
      if let n = numbers[w.id], let d = spaces.desktop(of: n), !spaces.shown.values.contains(d) { continue }
      let s = standing(w.id)
      left[w.id] = s
      places[w.id] = s.places + [w.frame] + (numbers[w.id].flatMap { ServerWindow.list(.optionIncludingWindow, $0).first }.map { [$0.frame] } ?? [])
    }
    for (from, to) in tabs(places, Dictionary(came.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })) {
      if let s = left[from] { hand(s, from, to) }
    }
  }

  private func hand(_ s: Standing, _ old: Int, _ id: Int) {
    func put(_ on: Bool, _ set: inout Set<Int>) { if on { set.insert(id) } else { set.remove(id) } }
    put(s.float, &userFloat)
    put(s.tile, &userTile)
    put(s.stubborn, &stubborn)
    (titled[id], before[id], snappedTo[id]) = (s.titled, s.before, s.snappedTo)
    for tree in trees.values where tree !== s.tree { tree.remove(id) }
    s.tree?.replace(old, with: id)
    if armed?.beside == old { armed?.beside = id }
    if let r = rects.removeValue(forKey: old) { rects[id] = r }
    markAt[old] = nil
  }
}
