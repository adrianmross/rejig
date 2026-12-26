import AppKit
import TileCore

/// Puts windows where the layout says, and checks that they went.
extension Manager {
  func relayout() {
    remember()
    defer { if config.menuBarTiled { onChange() } }
    tileFrames = [:]
    actualFrames = [:]
    var tiles: [(id: Int, w: Win, to: CGRect)] = []
    for (screen, tree) in active where tree.enabled {
      for (id, exact) in tree.layout(in: workArea(screen), gaps: gaps(screen)) {
        let r = CGRect(
          x: exact.minX.rounded(), y: exact.minY.rounded(), width: exact.width.rounded(),
          height: exact.height.rounded())
        tileFrames[id] = r
        guard let w = wins[id], !unresponsive.contains(w.pid) else { continue }
        if motion.target(w) != r { tiles.append((id, w, r)) }
      }
    }
    let still = tiles.filter { motion.at($0.w) == nil }
    let frames = Win.frames(
      // A window can briefly be in two trees after changing display.
      Dictionary(still.map { ($0.id, $0.w) }, uniquingKeysWith: { a, _ in a }))
    var going: [(id: Int, w: Win, from: CGRect, to: CGRect)] = []
    for (id, w, r) in tiles {
      guard let now = motion.at(w) ?? frames[id] else {
        // No answer: `probe` triggers another layout when the app responds.
        if let app = NSRunningApplication(processIdentifier: w.pid), !app.isTerminated {
          unresponsive.insert(w.pid)
          probe(app)
        }
        continue
      }
      if let s = fixedSizeFrames[id], s.asked == r, s.got == now {  // as close as it gets
        tileFrames[id] = now
        continue
      }
      if motion.target(w) != nil || !now.near(r, 1) { going.append((id, w, now, r)) }
    }
    // Stagger large layouts left to right. Keep small steps short, since the resize key repeats.
    going.sort { ($0.to.minX, $0.to.minY) < ($1.to.minX, $1.to.minY) }
    let many = going.count > 3
    let little = going.allSatisfy { $0.from.near($0.to, 80) }
    let length = (many ? 0.42 : little ? 0.25 : 0.34) * config.stretch
    for (i, g) in going.enumerated() {
      if motion.at(g.w) == nil {
        // Give a slow app a fresh check when it is sent to the same tile again, but at most three times, so
        // that a window which keeps refusing is eventually judged.
        let times = resendCounts[g.id].map { $0.to == g.to ? $0.times + 1 : 1 } ?? 1
        resendCounts[g.id] = (g.to, times)
        if times <= 3 {
          frameBeforeWrite[g.id] = g.from
          if times > 1 { suspectedRefusals.remove(g.id) }
        }
      }
      if gliding, !g.from.near(g.to, 4) || motion.target(g.w) != nil {
        motion.go(g.w, from: g.from, to: g.to, length: length, delay: many ? Double(min(i, 8)) * 0.02 : 0) {
          self.landed(g.id, g.to, $0)
          // Recompute the marks once the last window lands.
          if !self.motion.moving || self.actualFrames[g.id] != nil {
            self.drawBorders()
          } else if let i = self.currentMarks.marks.firstIndex(where: { $0.id == g.id }) {
            self.currentMarks.marks[i].rect = g.to
          }
        }
      } else {
        motion.place(g.w, g.to, from: g.from)
        landed(g.id, g.to, g.w.frame)
      }
    }
    lastLayout = Date()
    drawBorders()
  }

  /// Called when a window has taken its frame. `got` is nil if the app didn't answer.
  func landed(_ id: Int, _ r: CGRect, _ got: CGRect?) {
    guard tileFrames[id] == r else { return }
    // Windows with a minimum size stop short, and slow apps lag, so draw the mark at the actual frame.
    if let got, !got.near(r, 2) { actualFrames[id] = got }
    if pendingWrites.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + (gliding ? 0.25 : 0.4)) { self.checkWrites() } }
    pendingWrites[id] = r
  }

  /// Verifies frames written earlier. A window that refused its size floats, or with `fixedSize: tile` stays
  /// in the layout at the size it took.
  func checkWrites() {
    let asked = pendingWrites
    pendingWrites = [:]
    if !actualFrames.isEmpty {
      for id in actualFrames.keys where wins[id].flatMap(motion.target) == nil {
        if let now = wins[id]?.frame { actualFrames[id] = tileFrames[id]?.near(now, 2) == true ? nil : now }
      }
      drawBorders()
    }
    var again = false
    for (id, r) in asked {
      guard let w = wins[id], motion.target(w) == nil, let now = w.frame else { continue }
      guard !now.sized(r, 10) else {
        suspectedRefusals.remove(id)
        resendCounts[id] = nil
        // Right size, wrong place: the app dropped the write. Try once more.
        if abs(now.minX - r.minX) > 10 || abs(now.minY - r.minY) > 10, tileFrames[id] == r, repositioned.insert(id).inserted {
          motion.place(w, r)
          pendingWrites[id] = r
          again = true
        } else {
          repositioned.remove(id)
        }
        continue
      }
      // A slow app may not have resized yet, so it takes two failed checks to count as a refusal, or three if
      // the window hasn't changed size at all. Windows already known not to shrink get no third check.
      if suspectedRefusals.insert(id).inserted || (madeRoomFor[id] == nil && frameBeforeWrite.removeValue(forKey: id)?.sized(now, 2) == true) {
        pendingWrites[id] = r
        again = true
        continue
      }
      suspectedRefusals.remove(id)
      if config.fixedSize == "tile" || userTile.contains(id) {
        // Make room for the window once per window count. Two windows that can't both fit would otherwise
        // keep taking space from each other.
        if let tree = trees.values.first(where: { $0.contains(id) }), madeRoomFor[id] != tree.windows.count {
          madeRoomFor[id] = tree.windows.count
          if abs(now.width - r.width) > 10 { tree.resize(id, by: now.width - r.width, inner: gaps(of: tree).inner, axis: .h) }
          if abs(now.height - r.height) > 10 { tree.resize(id, by: now.height - r.height, inner: gaps(of: tree).inner, axis: .v) }
        } else {
          fixedSizeFrames[id] = (r, now)
        }
      } else {
        refusedTile.insert(id)
      }
      schedule()
    }
    if again { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.checkWrites() } }
  }

  /// Whether a window is out of place because of us rather than the user.
  func inFlight(_ id: Int) -> Bool {
    pendingWrites[id] != nil || suspectedRefusals.contains(id) || actualFrames[id] != nil || wins[id].flatMap(motion.target) != nil
  }

  /// Applies a manual resize to the neighbours, and swaps a window dropped on another.
  func adoptManualChanges() {
    if config.drag == "float" {
      for (_, tree) in active where tree.enabled {
        for id in tree.windows where !inFlight(id) {
          guard let was = tileFrames[id], let now = wins[id]?.frame, !now.near(was, 5) else { continue }
          userTile.remove(id)
          userFloat.insert(id)
          tree.remove(id)
        }
      }
      return
    }
    for (screen, tree) in active where tree.enabled {
      for id in tree.windows where !inFlight(id) {
        guard let was = tileFrames[id], let now = wins[id]?.frame else { continue }
        let dw = now.width - was.width
        let dh = now.height - was.height
        if abs(dw) > 5 { tree.resize(id, by: dw, inner: gaps(screen).inner, axis: .h) }
        if abs(dh) > 5 { tree.resize(id, by: dh, inner: gaps(screen).inner, axis: .v) }
        if abs(dw) > 5 || abs(dh) > 5 { continue }
        if let other = tree.windows.first(where: { $0 != id && tileFrames[$0]?.contains(now.centre) == true }) {
          tree.swap(id, other)
          return
        }
      }
    }
  }

  // MARK: geometry

  /// The workspace of the focused window, or else of the pointer.
  func currentTree() -> Tree? {
    let point = focusedID().flatMap { wins[$0] }.flatMap(targetFrame)?.centre ?? NSScreen.pointer
    return (active.first { $0.screen.axFrame.contains(point) } ?? active.first)?.tree
  }

  var tilingHere: Bool { currentTree()?.enabled ?? true }

  /// nil when no known window has focus
  var focusedTiled: Bool? { focusedID().map { id in trees.values.contains { $0.contains(id) } } }

  var gliding: Bool { config.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// A window's frame, or its target while gliding.
  func targetFrame(_ w: Win) -> CGRect? { motion.target(w) ?? w.frame }

  /// The visible frame, minus Stage Manager's strip if configured.
  func workArea(_ screen: NSScreen) -> CGRect {
    let r = screen.axVisibleFrame, strip = config.stageStrip
    guard strip > 0, windowManager?.bool(forKey: "GloballyEnabled") == true, windowManager?.bool(forKey: "AutoHide") != true
    else { return r }
    // The strip is on the left unless the Dock is there.
    let dockLeft = screen.visibleFrame.minX > screen.frame.minX
    return CGRect(x: r.minX + (dockLeft ? 0 : strip), y: r.minY, width: r.width - strip, height: r.height)
  }

  func gaps(_ screen: NSScreen) -> Gaps { config.gaps(on: screen.localizedName) }

  func gaps(of tree: Tree) -> Gaps { active.first { $0.tree === tree }.map { gaps($0.screen) } ?? config.gaps }

  /// The work area inside the outer gaps.
  func usable(_ screen: NSScreen) -> CGRect {
    let g = gaps(screen), r = workArea(screen)
    return CGRect(
      x: r.minX + g.left, y: r.minY + g.top, width: r.width - g.left - g.right, height: r.height - g.top - g.bottom)
  }
}
