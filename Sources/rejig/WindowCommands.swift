import AppKit
import TileCore

/// Commands that focus, move, resize or arrange one window.
extension Manager {
  // MARK: focus

  func focusRecent(_ call: Call) -> Outcome {
    guard let to = recent.first(where: { $0 != call.id && visibleFrames[$0] != nil }) else { return .failed("no other window used here yet") }
    activate(to)
    return .done()
  }

  func focusWindow(_ call: Call) -> Outcome {
    if let dir = call.direction, let id = call.id, let from = visibleFrames[id] {
      guard let to = neighbour(of: id, at: from, dir) ?? nextOverlapping(id, from) else { return .failed(Manager.nothingThere) }
      activate(to)
    } else if call.direction == nil, call.named, let id = call.id {
      activate(id)
    } else if let to = currentTree()?.focused ?? visibleFrames.keys.min() {
      activate(to)
    } else {
      return .failed("no window to focus")
    }
    return .done()
  }

  /// Prefers windows on the same display. Past its edge, goes to the last used window on the next one.
  private func neighbour(of id: Int, at from: CGRect, _ dir: Direction) -> Int? {
    let screens = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
    func on(_ area: CGRect?) -> [Int: CGRect] {
      visibleFrames.filter { area?.contains($0.value.centre) ?? true }
    }
    let here = screens.first { $0.value.contains(from.centre) }
    if let to = nearest(from: from, dir, in: on(here?.value)) { return to }
    guard let here, let i = nearest(from: here.value, dir, in: screens) else { return nil }
    let there = on(screens[i])
    let last = active.first { $0.screen == NSScreen.screens[i] }?.tree.focused
    return last.flatMap { there[$0] == nil ? nil : $0 } ?? nearest(from: from, dir, in: there) ?? there.keys.min()
  }

  /// Cycles through overlapping windows, which have no direction.
  private func nextOverlapping(_ id: Int, _ frame: CGRect) -> Int? {
    let over = visibleFrames.filter { $0.key != id && $0.value.intersects(frame) }.keys.sorted()
    return over.first { $0 > id } ?? over.first
  }

  func cycleStack(_ call: Call) -> Outcome {
    guard let id = call.id else { return .done() }
    let pile = pile(id)
    guard pile.count > 1, let i = pile.firstIndex(of: id) else { return .failed("no other window on this spot") }
    activate(pile[(i + (call.last == "prev" ? pile.count - 1 : 1)) % pile.count])
    return .done()
  }

  /// Windows sharing a spot with `id`: its accordion, or those stacked at the same frame.
  func pile(_ id: Int) -> [Int] {
    if let p = trees.values.lazy.map({ $0.pile(id) }).first(where: { $0.count > 1 }) { return p }
    guard let f = visibleFrames[id] else { return [] }
    return visibleFrames.filter { $0.value.near(f, 20) }.keys.sorted()
  }

  // MARK: floating windows

  func snapWindow(_ call: Call) -> Outcome {
    guard let id = call.id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f) else { return .failed(Manager.notAnswering) }
    if call.last == "restore" {
      snapFrames[id] = nil
      guard let was = frameBeforeSnap.removeValue(forKey: id) else { return .failed("this window has no earlier size to go back to") }
      glide(w, from: f, to: was)
      return .done()
    }
    let area = usable(screen)
    func at(_ name: String) -> CGRect? { TileCore.place(name, in: area, inner: gaps(screen).inner, size: f.size) }
    var name = call.last
    // Maximize toggles.
    if name == "maximize", let was = frameBeforeSnap[id], let full = at("maximize"), full.sized(f, 20) {
      snapFrames[id] = nil
      frameBeforeSnap[id] = nil
      glide(w, from: f, to: was)
      return .done()
    }
    // Repeating a half cycles through two thirds and a third.
    if config.cycle, name == "left-half" || name == "right-half" {
      let sizes = [name, name.replacingOccurrences(of: "half", with: "two-thirds"), name.replacingOccurrences(of: "half", with: "third")]
      let here = sizes.firstIndex { at($0).map { abs($0.minX - f.minX) < 20 && $0.sized(f, 20) } ?? false }
      if let here { name = sizes[(here + 1) % sizes.count] }
    }
    let to: CGRect?
    switch name {
    case "maximize-height": to = CGRect(x: f.minX, y: area.minY, width: f.width, height: area.height)
    case "maximize-width": to = CGRect(x: area.minX, y: f.minY, width: area.width, height: f.height)
    default: to = at(name)
    }
    guard let to else { return .failed("no such place: \(name)") }
    if frameBeforeSnap[id] == nil { frameBeforeSnap[id] = f }
    snapFrames[id] = to
    if call.tree != nil {
      userTile.remove(id)
      userFloat.insert(id)
      schedule()
    }
    glide(w, from: f, to: to)
    return .done()
  }

  func moveFloating(_ call: Call) -> Outcome {
    guard let dir = call.direction, let id = call.id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f)
    else { return .failed(Manager.notAnswering) }
    let screens = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
    let next = nearest(from: screen.axFrame, dir, in: screens).map { usable(NSScreen.screens[$0]) }
    if frameBeforeSnap[id] == nil { frameBeforeSnap[id] = f }
    // Swap with a floating window right beside this one. If several share that spot, any of them may be
    // picked.
    let beside = visibleFrames.keys.filter { $0 != id && tileFrames[$0] == nil && !unresponsive.contains(wins[$0]?.pid ?? 0) }
    let floating = Dictionary(uniqueKeysWithValues: beside.compactMap { k in wins[k].flatMap(targetFrame).map { (k, $0) } })
    if let t = trade(f, dir, with: floating, gap: gaps(screen).inner), let other = wins[t.id], let from = floating[t.id] {
      glide(other, from: from, to: t.other)
      glide(w, from: f, to: t.mover)
      return .done()
    }
    let to = snap(f, in: usable(screen), dir, inner: gaps(screen).inner, next: next)
    guard !to.near(f, 1) else { return .failed(Manager.nothingThere) }
    glide(w, from: f, to: to)
    return .done()
  }

  func resizeFloating(_ call: Call) -> Outcome {
    guard let id = call.id, let w = wins[id], let f = targetFrame(w), let n = call.number, let screen = NSScreen.holding(f)
    else { return .failed(Manager.notAnswering) }
    let r = f.insetBy(dx: -CGFloat(n) / 2, dy: -CGFloat(n) / 2).intersection(usable(screen))
    guard r.width >= 200, r.height >= 150 else { return .failed("this window is as small as it goes") }
    glide(w, from: f, to: r)
    return .done()
  }

  /// Fills the screen with a floating window, or puts it back.
  func fillScreen(_ call: Call) -> Outcome {
    guard let id = call.id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f) else { return .failed(Manager.notAnswering) }
    let full = usable(screen)
    if f.sized(full, 20), let was = frameBeforeSnap[id] {
      glide(w, from: f, to: was)
    } else {
      frameBeforeSnap[id] = f
      glide(w, from: f, to: full)
    }
    return .done()
  }

  /// `move --frame x,y,w,h`
  func placeWindow(_ call: Call) -> Outcome {
    let v = (call.flags["--frame"] ?? "").split(separator: ",").compactMap { Double($0) }
    guard let id = call.id, let w = wins[id], v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else {
      return .failed("usage: move --frame x,y,w,h [--window-id ID]")
    }
    let r = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
    userTile.remove(id)
    userFloat.insert(id)
    trees.values.forEach { $0.remove(id) }
    // New windows and displays can ignore the first write.
    func attempt(_ left: Int) {
      lastLayout = Date()
      motion.place(w, r)
      guard let got = w.frame, !got.near(r, 2) else {
        schedule()
        return call.reply(true, "")
      }
      if left > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { attempt(left - 1) } }
      schedule()
      call.reply(false, "the window took \(Int(got.minX)),\(Int(got.minY)),\(Int(got.width)),\(Int(got.height)) instead")
    }
    attempt(4)
    return .later
  }

  func minimizeWindow(_ call: Call) -> Outcome {
    guard let id = call.id, let w = wins[id] else { return .done() }
    let error = AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanTrue)
    return error == .success ? .done() : .failed("this window can't be minimized")
  }

  func moveToDisplay(_ call: Call) -> Outcome {
    guard let id = call.id, let w = wins[id], let f = targetFrame(w) else { return .failed(Manager.notAnswering) }
    let screens = NSScreen.screens.filter { !unmanaged($0) }.sorted { $0.frame.minX < $1.frame.minX }
    guard screens.count > 1, let i = screens.firstIndex(where: { $0.axFrame.contains(f.centre) }) else { return .failed("no other display") }
    let to = screens[(i + (call.last == "prev" ? screens.count - 1 : 1)) % screens.count]
    var r = f
    if let tree = call.tree, let target = active.first(where: { $0.screen == to })?.tree, target.enabled {
      tree.remove(id)
      target.insert(id)
      relayout()
      r = tileFrames[id] ?? f
    } else {
      // Same relative position and size on the other display.
      let from = usable(screens[i]), into = usable(to)
      let (sx, sy) = (into.width / from.width, into.height / from.height)
      r = CGRect(
        x: into.minX + (f.minX - from.minX) * sx, y: into.minY + (f.minY - from.minY) * sy, width: f.width * sx,
        height: f.height * sy)
      motion.place(w, r)
      schedule()
    }
    if config.cursorFollows { CGWarpMouseCursorPosition(r.centre) }
    return .done()
  }

  /// Moves a floating window, animated if enabled.
  func glide(_ w: Win, from: CGRect, to: CGRect) {
    guard gliding else {
      motion.place(w, to)
      return drawBorders()
    }
    motion.go(w, from: from, to: to, length: 0.34 * config.stretch) { got in
      if let id = self.ids[w] { self.landed(id, to, got) }  // it may have been tiled in the meantime
      self.drawBorders()
    }
    drawBorders()
  }

  // MARK: the layout

  /// `layout floating`, `layout tiling`, or both to toggle.
  func setFloating(_ call: Call) -> Outcome {
    guard let id = call.id else { return .failed("no window") }
    let toggle = call.words.contains("floating") && call.words.contains("tiling")
    if toggle ? call.tree != nil : call.words.contains("floating") {
      userTile.remove(id)
      userFloat.insert(id)
    } else {
      userFloat.remove(id)
      refusedTile.remove(id)
      userTile.insert(id)
    }
    schedule()
    return .done()
  }

  func splitWindow(_ call: Call) -> Outcome {
    guard let id = call.id, let tree = call.tree else { return .failed(Manager.notInLayout) }
    cancelSplit()
    let at = Date(), axis: Orientation = call.last == "down" ? .v : .h
    pendingSplit = (id, tree, axis, at)
    // Make room right away, so the empty half shows where the window will go.
    tree.split(id, with: Manager.placeholder, axis)
    relayout()
    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.pendingSplit?.at == at { self.cancelSplit() } }
    if let onSplit { onSplit() } else { Hotkeys.press(config.launcher) }
    return .done()
  }

  func cancelSplit() {
    guard pendingSplit != nil else { return }
    pendingSplit = nil
    trees.values.forEach { $0.remove(Manager.placeholder) }
    relayout()
  }

  /// Commands that change the layout around a tiled window.
  func editLayout(_ call: Call) -> Outcome {
    let tiled = ["move", "join-with", "resize", "layout", "fullscreen", "flatten-workspace-tree", "balance", "close-all-windows-but-current"]
    guard let id = call.id, let tree = call.tree else {
      return .failed(tiled.contains(call.name) ? Manager.notInLayout : "\(call.name) can't be run from here")
    }
    madeRoomFor = [:]  // retry windows that didn't fit before
    defer { relayout() }
    switch call.name {
    case "move":
      // Stops at the edge. `move-to-display` crosses it.
      if let dir = call.direction, !tree.move(id, dir) { return .failed(Manager.nothingThere) }
    case "join-with":
      if let dir = call.direction, !tree.join(id, dir) { return .failed(Manager.nothingThere) }
    case "resize":
      if !tree.resize(id, by: CGFloat(call.number ?? 0), inner: gaps(of: tree).inner) { return .failed("no room to take or give here") }
    case "layout":
      tree.cycle(id, call.words.contains("accordion") ? .accordion : .tiles)
    case "fullscreen":
      tree.zoomed = tree.zoomed == id ? nil : id
      activate(id)
    case "flatten-workspace-tree":
      tree.flatten()
    case "balance":
      tree.balance()
    case "close-all-windows-but-current":
      // Uses the close button, so apps still ask about unsaved work.
      for other in tree.windows where other != id {
        if let button: AXUIElement = wins[other]?.get(kAXCloseButtonAttribute) {
          AXUIElementPerformAction(button, kAXPressAction as CFString)
        }
      }
    default:
      return .failed("unknown command: \(call.command)")
    }
    return .done()
  }
}
