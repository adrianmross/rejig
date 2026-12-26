import AppKit
import TileCore

/// The state that a window's next tab takes over.
struct Standing {
  let pid: pid_t
  let places: [CGRect]  // known frames
  let tree: Tree?
  let float: Bool, tile: Bool, refusedTile: Bool
  let matchesTitleRule: Bool?
  let frameBeforeSnap: CGRect?, snapFrames: CGRect?
}

extension Manager {
  func standing(_ id: Int) -> Standing {
    let w = wins[id]
    let places = [tileFrames[id], actualFrames[id], visibleFrames[id], fixedSizeFrames[id]?.got, w.flatMap(motion.at), w.flatMap(motion.target)].compactMap { $0 }
    return Standing(
      pid: w?.pid ?? 0, places: places, tree: trees.values.first { $0.contains(id) }, float: userFloat.contains(id),
      tile: userTile.contains(id), refusedTile: refusedTile.contains(id), matchesTitleRule: matchesTitleRule[id], frameBeforeSnap: frameBeforeSnap[id], snapFrames: snapFrames[id])
  }

  /// Updates the cache with an app's reported windows.
  func learn(_ windows: [Raw], _ app: NSRunningApplication, showing: Set<Int>? = nil) {
    let pid = app.processIdentifier, had = cache[pid] ?? [], now = adopt(windows, app)
    let showing = showing ?? Set(spaces.active().map(\.1))
    cache[pid] = now
    // After a desktop change, different windows don't mean different tabs.
    if spacesAtLastQuery.updateValue(showing, forKey: pid) == showing { changeTabs(pid, from: had, to: now) }
  }

  /// macOS makes every tab its own window. Hand the tile or floating state to the newly selected one.
  private func changeTabs(_ pid: pid_t, from had: [Seen], to now: [Seen]) {
    let (old, new) = (Set(had.map(\.id)), Set(now.map(\.id)))
    let came = now.filter { !old.contains($0.id) && $0.standard && !$0.fullscreen && heldBy[$0.id] == nil }
    guard !came.isEmpty else { return }
    var left: [Int: Standing] = closedWindows.filter { $0.value.pid == pid }
    var places = left.mapValues(\.places)
    for w in had where !new.contains(w.id) && !w.fullscreen && heldBy[w.id] == nil {
      guard let win = wins[w.id], win.get(kAXMinimizedAttribute) != true else { continue }
      // An unselected tab isn't on any desktop. This window has just moved to another one.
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
    put(s.refusedTile, &refusedTile)
    (matchesTitleRule[id], frameBeforeSnap[id], snapFrames[id]) = (s.matchesTitleRule, s.frameBeforeSnap, s.snapFrames)
    for tree in trees.values where tree !== s.tree { tree.remove(id) }
    s.tree?.replace(old, with: id)
    if pendingSplit?.beside == old { pendingSplit?.beside = id }
    if let r = tileFrames.removeValue(forKey: old) { tileFrames[id] = r }
    actualFrames[old] = nil
  }
}
