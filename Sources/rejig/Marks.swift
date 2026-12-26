import AppKit
import TileCore

/// Draws the marks around tiled and focused windows.
extension Manager {
  func drawBorders() {
    // macOS still reports a closing window as focused until its animation ends.
    let front = focusedID()
    let focused = front == closingID && Date().timeIntervalSince(closingSince) < 1.5 ? nil : front
    var marks = tileFrames.map { Borders.Mark(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: $0.key == focused) }
    // A floating window is marked only while focused. Skip panels and previews, which come and go too fast.
    if let focused, tileFrames[focused] == nil, visibleFrames[focused] != nil, !dragged, heldBy[focused] == nil, let w = wins[focused],
      let known = cache[w.pid]?.first(where: { $0.id == focused }), known.standard, !known.fullscreen,
      let f = motion.at(w) ?? w.frame, f.width > 100, f.height > 100,
      // Skip the Finder's desktop.
      !NSScreen.screens.contains(where: { f.width >= $0.frame.width && f.height >= $0.frame.height })
    {
      marks.append(.init(id: focused, rect: f, active: true))
    }
    focusedMark = marks.first { $0.active }?.rect
    focusedMarkID = focusedMark == nil ? nil : focused
    // The mark is drawn above every window, so cut out the ones in front of the focused window.
    var covers: [CGRect] = []
    if focusedMark != nil, let n = focused.flatMap({ numbers[$0] }) {
      let list = ServerWindow.list(.optionOnScreenOnly)
      if let at = list.firstIndex(where: { $0.number == n }) {
        covers = list[..<at].filter { $0.layer == 0 && $0.pid != getpid() }.map(\.frame)
      }
    }
    currentMarks = (marks, covers)
    showMarks()
  }

  /// Hides the focused window's mark at once, then reconciles when things have settled.
  func unmark(_ id: Int? = nil) {
    closingSince = Date()
    closingID = id ?? focusedMarkID
    focusedMark = nil
    currentMarks = (tileFrames.map { .init(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: false) }, [])
    showMarks()
    borders.dim()
    if id != nil { schedule() }
    reconcileSoon()
  }

  /// Keeps the mark on a floating window that has moved.
  func follow(_ w: Win) {
    guard !redrawQueued, NSEvent.pressedMouseButtons == 0, let id = ids[w], id == focusedMarkID || id == lastAnnouncedFocus, tileFrames[id] == nil,
      motion.target(w) == nil
    else { return }
    redrawQueued = true
    DispatchQueue.main.async {
      self.redrawQueued = false
      self.drawBorders()
    }
  }

  /// Where a window really is, if not at its tile.
  private func shownAt(_ id: Int) -> CGRect? { wins[id].flatMap(motion.at) ?? actualFrames[id] }

  private func showMarks() {
    // Checked as well as `dragged`, because mouse-up over our own windows isn't reported.
    if dragged, NSEvent.pressedMouseButtons != 0 { return }
    let sweep = focusedMarkID.flatMap { wins[$0] }.flatMap { w in motion.target(w).flatMap { to in motion.at(w)?.union(to) } }
    if sweep == nil { sweepRect = nil } else if let sweep { sweepRect = sweepRect.map { $0.contains(sweep) ? $0 : $0.union(sweep) } ?? sweep }
    borders.update(
      config.style == "plain" ? [] : currentMarks.marks, config.border, glow: config.style == "shadow", covers: currentMarks.covers, sweep: sweepRect)
  }

  func stepped() {
    lastLayout = Date()  // what follows is the echo of our own writes
    guard !currentMarks.marks.isEmpty else { return }
    for i in currentMarks.marks.indices {
      if let r = wins[currentMarks.marks[i].id].flatMap(motion.at) { currentMarks.marks[i].rect = r }
    }
    if let now = currentMarks.marks.first(where: \.active)?.rect { focusedMark = now }
    showMarks()
  }
}
