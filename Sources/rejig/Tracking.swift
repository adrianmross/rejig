import AppKit
import TileCore

extension Manager {
  typealias Raw = (el: AXUIElement, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)

  /// `patience` overrides the default 0.25 s timeout.
  static func ask(_ pid: pid_t, patience: Float? = nil) -> (error: AXError, windows: [Raw], ms: Double) {
    let asked = Date()
    let app = AXUIElementCreateApplication(pid)
    if let patience { AXUIElementSetMessagingTimeout(app, patience) }
    var list: CFTypeRef?
    var error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
    let windows: [Raw] = (list as? [AXUIElement] ?? []).compactMap { el in
      if let patience { AXUIElementSetMessagingTimeout(el, patience) }
      defer { if patience != nil { AXUIElementSetMessagingTimeout(el, 0) } }
      let v = Win(el: el, pid: pid).read(Win.frameNames + [kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute])
      if v.count == 5, v[2] as? Bool == true { return nil }
      guard let f = Win.frame(v.prefix(2)) else {
        error = .cannotComplete
        return nil
      }
      var resizable: DarwinBoolean = false
      AXUIElementIsAttributeSettable(el, kAXSizeAttribute as CFString, &resizable)
      return (el, f, v[3] as? Bool == true, resizable.boolValue, v[4] as? String == kAXStandardWindowSubrole)
    }
    return (error, windows, Date().timeIntervalSince(asked) * 1000)
  }

  func probe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard probing.insert(pid).inserted else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      let answer = Manager.ask(pid, patience: 3)
      DispatchQueue.main.async {
        self.probing.remove(pid)
        guard !app.isTerminated else { return }
        if answer.error == .cannotComplete || answer.ms >= 250 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.unresponsive.contains(pid) { self.probe(app) } }
        }
        guard answer.error != .cannotComplete else { return }
        self.learn(answer.windows, app)
        if answer.ms < 250 {
          self.unresponsive.remove(pid)
          self.observe(app)
        }
        self.schedule()
      }
    }
  }

  var ownWindows: Bool { NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.resizable) } }

  func adopt(_ windows: [Raw], _ app: NSRunningApplication) -> [Seen] {
    let pid = app.processIdentifier
    return windows.filter { pid != getpid() || $0.resizable && $0.standard }.map { raw -> Seen in
      let w = Win(el: raw.el, pid: pid), id = identify(w, app)
      if !config.floatTitles.isEmpty, matchesTitleRule[id] == nil, let title: String = w.get(kAXTitleAttribute), !title.isEmpty {
        matchesTitleRule[id] = config.floatTitles.contains { title.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
      }
      return (id, raw.frame, raw.fullscreen, raw.resizable, raw.standard)
    }
  }

  func identify(_ w: Win, _ app: NSRunningApplication) -> Int {
    if let id = ids[w] { return id }
    lastID += 1
    let id = lastID
    ids[w] = id
    wins[id] = w
    names[id] = app.localizedName ?? "?"
    numbers[id] = w.number
    newlyOpened.append(id)
    // The window can arrive before the launch notification does.
    let young = app.launchDate.map { $0 > launchTime } ?? false
    if createdWindows.remove(w) != nil || launchedApps.contains(w.pid) || young || w.pid == getpid() { floatIfNew(id, w.pid) }
    if let o = observers[w.pid] { AXObserverAddNotification(o, w.el, kAXUIElementDestroyedNotification as CFString, nil) }
    return id
  }

  func floatIfNew(_ id: Int, _ pid: pid_t) {
    let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
    // A window opened into a split was asked for there.
    if pid == getpid() || splitting { skipRules(id) } else { awaitRules(id) }
    if splitting {
      userTile.insert(id)
    } else if pid != getpid(), let n = tilesToRestore[bundle] {
      tilesToRestore[bundle] = n > 1 ? n - 1 : nil
    } else if pid == getpid() || config.newWindows == "float" && !config.tile.contains(bundle) && !userTile.contains(id) {
      userFloat.insert(id)
    }
  }

  func forget(_ w: Win) {
    motion.stop(w)
    guard let id = ids[w] else { return }
    closedWindows[id] = standing(id)
    ids[w] = nil
    onEvent("window-closed", ["id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? ""])
    // Needs the window number, so it comes before that is cleared.
    settle { $0.window == id && $0.session == nil }
    numbers[id] = nil
    if heldBy.removeValue(forKey: id) != nil { onChange() }
    parked[id] = nil
    wins[id] = nil
    names[id] = nil
    recent.removeAll { $0 == id }
    userFloat.remove(id)
    userTile.remove(id)
    desktop[id] = nil
    frameBeforeSnap[id] = nil
    snapFrames[id] = nil
    refusedTile.remove(id)
    fixedSizeFrames[id] = nil
    suspectedRefusals.remove(id)
    frameBeforeWrite[id] = nil
    resendCounts[id] = nil
    repositioned.remove(id)
    madeRoomFor[id] = nil
    matchesTitleRule[id] = nil
    awaitingRules[id] = nil
    ruled.remove(id)
    if trees.values.contains(where: { $0.contains(id) }) {
      recentlyClosedTiles[w.pid] = (recentlyClosedTiles[w.pid] ?? []).filter { Date().timeIntervalSince($0) < 5 } + [Date()]
    }
  }

  func shouldTile(_ w: Seen, _ app: NSRunningApplication) -> Bool {
    let id = w.id
    if w.fullscreen { return false }
    if userFloat.contains(id) { return false }
    if userTile.contains(id) { return true }
    if app.activationPolicy != .regular, app.processIdentifier != getpid() { return false }
    if refusedTile.contains(id) || matchesTitleRule[id] == true { return false }
    guard w.resizable else { return false }
    if config.tile.contains(app.bundleIdentifier ?? "") { return true }
    if named(app) { return false }
    return w.standard
  }

  /// The Finder lists its desktop as a window that covers the whole display.
  static func isDesktop(_ w: Seen, _ displays: [CGRect]) -> Bool {
    !w.standard && !w.fullscreen && displays.contains { w.frame.near($0, 2) }
  }

  /// Also matches the file name, so "messages" works when the app is called "Nachrichten".
  private func named(_ app: NSRunningApplication) -> Bool {
    let name = app.localizedName ?? "", file = app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
    if let known = floatRuleCache["\(name)/\(file)"] { return known }
    let matches = config.float.contains { rule in
      [name, file].contains { $0.range(of: rule, options: [.regularExpression, .caseInsensitive]) != nil }
    }
    floatRuleCache["\(name)/\(file)"] = matches
    return matches
  }

  func unmanaged(_ screen: NSScreen) -> Bool {
    screen.localizedName == AgentScreen.name ? !agentTiling : config.unmanagedDisplays.contains(screen.localizedName)
  }
}
