import AppKit
import TileCore

extension Manager {
  func reconcile() {
    guard started, !paused, !locked, AXIsProcessTrusted() else { return }
    // Moving a window mid-drag would pull it out of the user's hand.
    if NSEvent.pressedMouseButtons != 0 {
      reconcileDeferred = true
      return
    }
    let start = Date()
    updateActiveTrees()
    let apps = queryApps()
    for id in closedWindows.keys { trees.values.forEach { $0.remove(id) } }
    closedWindows = [:]
    restoreFloatState()

    let home = locateWindows(of: apps)
    let dropped = focusFollowsDrop ? home.first { id, to in trees.values.contains { $0 !== to && $0.contains(id) } }?.key : nil
    focusFollowsDrop = false
    restore(home)
    updateTrees(home)
    if takeBackRefused() { schedule() }
    if adoptDrag {
      adoptDrag = false
      adoptManualChanges()
    }
    relayout()
    if let dropped { activate(dropped) }

    announceNewWindows()
    saveFloating()
    let ms = Date().timeIntervalSince(start) * 1000
    stats = (stats.count + 1, ms, max(stats.maxMs, ms))
  }

  private func updateActiveTrees() {
    active = spaces.active().filter { !unmanaged($0.0) }.map { screen, key in
      let orientation: Orientation = screen.frame.width >= screen.frame.height ? .h : .v
      let known = trees[key], tree = known ?? Tree(orientation: orientation)
      tree.defaultOrientation = orientation
      trees[key] = tree
      if known == nil { recall(tree, key) }
      return (screen, tree)
    }
  }

  /// Returns every app whose windows count, asked or not.
  private func queryApps() -> [NSRunningApplication] {
    let full = needsFullRefresh, dirty = dirtyApps
    needsFullRefresh = false
    dirtyApps = []
    appMs = [:]
    var windowed: [pid_t: Set<CGWindowID>] = [:]
    for w in ServerWindow.list(.optionOnScreenOnly) where w.ordinary { windowed[w.pid, default: []].insert(w.number) }
    // Not every change comes with a notification.
    let changed = Set(windowed.keys).union(lastServerWindows.keys).filter { windowed[$0] != lastServerWindows[$0] }
    lastServerWindows = windowed
    let apps = NSWorkspace.shared.runningApplications.filter { app in
      let pid = app.processIdentifier
      guard !app.isHidden, !app.isTerminated, !unresponsive.contains(pid) else { return false }
      if pid == getpid() { return practising || ownWindows }
      return app.activationPolicy == .regular || app.activationPolicy == .accessory && windowed[pid] != nil
    }
    let stale = apps.filter {
      let pid = $0.processIdentifier
      return full || dirty.contains(pid) || changed.contains(pid) || cache[pid] == nil
    }

    let pids = stale.map(\.processIdentifier)
    var answers = [(error: AXError, windows: [Raw], ms: Double)](repeating: (.success, [], 0), count: pids.count)
    answers.withUnsafeMutableBufferPointer { out in
      DispatchQueue.concurrentPerform(iterations: pids.count) { i in
        // our own app answers on this thread, so it is asked below
        if pids[i] != getpid() { out[i] = Manager.ask(pids[i]) }
      }
    }
    if let i = pids.firstIndex(of: getpid()) { answers[i] = Manager.ask(getpid()) }

    let showing = Set(spaces.active().map(\.1))
    for (app, answer) in zip(stale, answers) {
      appMs[app.localizedName ?? "?"] = answer.ms
      // Asking again here would cost the full timeout on every pass.
      if answer.error == .cannotComplete {
        unresponsive.insert(app.processIdentifier)
        probe(app)
        continue
      }
      observe(app)
      learn(answer.windows, app, showing: showing)
    }
    if full {
      for app in NSWorkspace.shared.runningApplications where unresponsive.contains(app.processIdentifier) { probe(app) }
    }
    return apps
  }

  private func restoreFloatState() {
    guard !newlyOpened.isEmpty else { return }
    if !savedFloats.isEmpty {
      for (n, id) in windowNumbers() where savedFloats.removeValue(forKey: Int(n)) != nil { userFloat.insert(id) }
    }
    if !remembered.forced.isEmpty {
      for (n, id) in windowNumbers() where remembered.forced.remove(Int(n)) != nil {
        if remembered.owners[Int(n)] == wins[id]?.pid, !userFloat.contains(id) { userTile.insert(id) }
      }
    }
  }

  /// Returns the tree each window to be tiled belongs in.
  private func locateWindows(of apps: [NSRunningApplication]) -> [Int: Tree] {
    var home: [Int: Tree] = [:]
    visibleFrames = [:]
    let displays = NSScreen.screens.map { (screen: $0, frame: $0.axFrame) }
    for app in apps {
      for w in cache[app.processIdentifier] ?? [] {
        // A gliding window counts as already being at its target.
        let id = w.id, f = wins[id].flatMap(motion.target) ?? w.frame
        let on = displays.first { $0.frame.contains(f.centre) }?.screen
        if let n = on.flatMap({ spaces.shown[$0] }) { desktop[id] = n }
        if heldBy[id] != nil { continue }
        // Skip tooltips and the Finder's desktop.
        if f.width > 100, f.height > 100, w.fullscreen || on.map({ f.height < $0.frame.height }) ?? true { visibleFrames[id] = f }
        guard shouldTile(w, app) else { continue }
        if let screen = on {
          home[id] = active.first { $0.screen == screen }?.tree  // nil on a full-screen Space
        } else {
          home[id] = active.first?.tree
        }
      }
    }
    return home
  }

  /// Accessibility doesn't list windows on hidden Spaces, so their trees are left alone.
  private func updateTrees(_ home: [Int: Tree]) {
    for tree in trees.values where tree.enabled {
      let showing = active.contains { $0.tree === tree }
      for id in tree.windows {
        if id == Manager.placeholder, splitting { continue }
        let gone = home[id].map { $0 !== tree } ?? (showing && !unresponsive.contains(wins[id]?.pid ?? 0))
        if gone { tree.remove(id) }
      }
    }
    for (id, tree) in home.sorted(by: { $0.key < $1.key }) where tree.enabled {
      if splitting, let s = pendingSplit, s.tree === tree, !tree.contains(id), tree.contains(s.beside) {
        tree.remove(Manager.placeholder)
        tree.split(s.beside, with: id, s.axis)
        pendingSplit = nil
      } else {
        tree.insert(id)
      }
    }
  }

  /// Tiles windows again that floated because their tile was too small, once there is room.
  private func takeBackRefused() -> Bool {
    let fits = refusedTile.filter { id, needs in
      guard let f = visibleFrames[id], let screen = NSScreen.holding(f), let tree = active.first(where: { $0.screen == screen })?.tree, tree.enabled
      else { return false }
      let room = tree.room(for: id, in: workArea(screen), gaps: gaps(screen))
      return room.width >= needs.width && room.height >= needs.height
    }
    // One at a time, since each takes room from the next.
    guard let id = fits.keys.min() else { return false }
    refusedTile[id] = nil
    return true
  }

  private func announceNewWindows() {
    // Matching by frame fails while a window moves, so retry a few times.
    let unnumbered = wins.keys.contains { id in
      numbers[id] == nil && (userFloat.contains(id) || trees.values.contains { $0.contains(id) })
    }
    if !newlyOpened.isEmpty { numberRetries = 0 }
    guard !newlyOpened.isEmpty || unnumbered && numberRetries < 5 else { return }
    if newlyOpened.isEmpty { numberRetries += 1 }
    for (n, id) in windowNumbers() { numbers[id] = n }
    for id in newlyOpened where wins[id] != nil { onEvent("window-opened", describe(id)) }
    newlyOpened = []
  }

  /// An update can kill us without notice.
  private func saveFloating() {
    var floating = Dictionary(uniqueKeysWithValues: savedFloats.map { ("\($0.key)", $0.value) })
    for id in userFloat.union(refusedTile.keys) {
      if let n = numbers[id], let pid = wins[id]?.pid, pid != getpid() { floating["\(n)"] = Int(pid) }
    }
    guard floating != savedFloating else { return }
    savedFloating = floating
    UserDefaults.standard.set(floating, forKey: "floating")
  }
}
