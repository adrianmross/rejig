import AppKit
import Carbon.HIToolbox
import TileCore

private func axCallback(_: AXObserver, _ el: AXUIElement, _ name: CFString, _: UnsafeMutableRawPointer?) {
  manager.axEvent(el, name as String)
}

/// Everything the manager reacts to: Accessibility, the workspace, the mouse and a few keys.
extension Manager {
  func observeSystem() {
    let ws = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
      NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didWakeNotification,
    ] {
      ws.addObserver(forName: name, object: nil, queue: .main) { [unowned self] in self.workspaceEvent($0) }
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      self.spaces.hiddenDisplay = self.agentScreen.uuid
      self.needsFullRefresh = true
      self.schedule()
      self.onChange()
    }
    for (name, state) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
      DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) {
        [unowned self] _ in
        self.locked = state
        self.unresponsive = []
        self.needsFullRefresh = true
        self.schedule()
        self.onEvent(state ? "screen-locked" : "screen-unlocked", [:])
      }
    }
    // The default keys avoid characters typed with Option, which depend on the keyboard layout.
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { [unowned self] _ in
      Hotkeys.forgetKeyboard()
      if !self.recording { self.reload(changedOnly: true) }
    }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [unowned self] _ in self.mouseDragged() }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [unowned self] _ in self.mouseUp() }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [unowned self] _ in self.mouseDown() }
    NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [unowned self] in self.keyDown($0) }
  }

  func observe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard observers[pid] == nil else { return }
    var created: AXObserver?
    guard AXObserverCreate(pid, axCallback, &created) == .success, let observer = created else { return }
    let el = AXUIElementCreateApplication(pid)
    for name in [
      kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXWindowMovedNotification,
      kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
      kAXMainWindowChangedNotification,  // the only notification TextEdit sends for a tab change
    ] {
      AXObserverAddNotification(observer, el, name as CFString, nil)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
    for w in ids.keys where w.pid == pid { AXObserverAddNotification(observer, w.el, kAXUIElementDestroyedNotification as CFString, nil) }
  }

  func axEvent(_ el: AXUIElement, _ name: String) {
    cachedFocus = nil
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    unresponsive.remove(pid)
    dirtyApps.insert(pid)
    switch name {
    case kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification:
      let id = ids[Win(el: el, pid: pid)]
      if name == kAXUIElementDestroyedNotification { forget(Win(el: el, pid: pid)) }
      if let id { tileFrames[id] = nil }
      unmark(id ?? 0)
    case kAXWindowMovedNotification, kAXWindowResizedNotification:
      follow(Win(el: el, pid: pid))
      if NSEvent.pressedMouseButtons != 0 {
        // Our own move, while the button is down elsewhere.
        if motion.target(Win(el: el, pid: pid)) != nil { return }
        // The echo of placing a window that was grabbed mid-glide.
        if let c = grabbedMidGlide, c.w == Win(el: el, pid: pid) {
          if c.w.frame?.near(c.at, 2) == true { return }
          grabbedMidGlide = nil
        }
        if !dragged { borders.dim() }
        dragged = true
        if name == kAXWindowMovedNotification, draggedID == nil {
          draggedID = ids[Win(el: el, pid: pid)]
          // Dragging a snapped window away restores its old size, keeping the pointer at the same relative
          // spot.
          if config.restoreOnDrag, let id = draggedID, let to = snapFrames.removeValue(forKey: id),
            let was = frameBeforeSnap.removeValue(forKey: id), let w = wins[id], let f = w.frame,
            f.sized(to, 20)
          {
            let x = NSEvent.mouseLocation.x
            motion.place(w, CGRect(x: x - was.width * (x - f.minX) / f.width, y: f.minY, width: was.width, height: was.height))
          }
        }
      } else if Date().timeIntervalSince(lastLayout) > 0.5 {  // ignore the echo of our own writes
        schedule()
      } else if let id = ids[Win(el: el, pid: pid)], actualFrames[id] != nil, let now = wins[id]?.frame {
        // A slow window has caught up.
        actualFrames[id] = tileFrames[id]?.near(now, 2) == true ? nil : now
        drawBorders()
      }
    case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
      focusChanged()
      // Probably another tab of the same window.
      if let known = cache[pid], !known.contains(where: { $0.id == ids[Win(el: el, pid: pid)] }) { schedule() }
    case kAXWindowCreatedNotification:
      let w = Win(el: el, pid: pid)
      if createdWindows.count > 100 { createdWindows = [] }  // popovers and the like never get identified
      if let id = ids[w] { floatIfNew(id, pid) } else { createdWindows.insert(w) }
      // Asking immediately slows the app's launch, and many apps resize a window just after creating it.
      for wait in [0.25, 0.8] {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
          self.dirtyApps.insert(pid)
          self.schedule()
        }
      }
    default:
      schedule()
    }
  }

  func workspaceEvent(_ note: Notification) {
    cachedFocus = nil
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    if note.name == NSWorkspace.didActivateApplicationNotification, let pid = app?.processIdentifier {
      dirtyApps.insert(pid)
      if app?.activationPolicy == .regular { lastApp = pid }
    } else {
      needsFullRefresh = true
    }
    switch note.name {
    case NSWorkspace.didTerminateApplicationNotification:
      guard let pid = app?.processIdentifier else { return }
      if let o = observers.removeValue(forKey: pid) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
      }
      unresponsive.remove(pid)
      cache[pid] = nil
      spacesAtLastQuery[pid] = nil
      launchedApps.remove(pid)
      createdWindows = createdWindows.filter { $0.pid != pid }
      ids.keys.filter { $0.pid == pid }.forEach(forget)
      motion.forget(pid)
      // An app that quits with tiled windows, to update itself for example, gets as many tiles back on
      // relaunch.
      let tiled = recentlyClosedTiles.removeValue(forKey: pid)?.filter { Date().timeIntervalSince($0) < 5 }.count ?? 0
      if let bundle = app?.bundleIdentifier { tilesToRestore[bundle] = tiled > 0 ? tiled : nil }
    case NSWorkspace.didActivateApplicationNotification:
      focusChanged()
      if let pid = app?.processIdentifier, unresponsive.remove(pid) == nil { return }
    case NSWorkspace.activeSpaceDidChangeNotification:
      spaces.spaceChanged()
      openWhatBelongs()
      tileFrames = [:]
      visibleFrames = [:]
      drawBorders()
      onChange()
      onEvent(
        "workspace-changed",
        ["visible": spaces.shown.map { ["display": $0.key.localizedName, "number": $0.value] as [String: Any] }])
    case NSWorkspace.didLaunchApplicationNotification:
      if let pid = app?.processIdentifier { launchedApps.insert(pid) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        self.needsFullRefresh = true
        self.schedule()
      }
    default: break
    }
    schedule()
  }

  // MARK: mouse and keys

  /// Previews the snap target while a window is dragged to a screen edge.
  private func mouseDragged() {
    guard config.edgeSnap, !paused, draggedID != nil else { return }
    let p = NSEvent.mouseLocation
    guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
    let place = snapPlace(at: p, on: screen.frame)
    guard place != snapTarget else { return }
    snapTarget = place
    if place != nil, config.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    footprint.show(place.flatMap { TileCore.place($0, in: usable(screen), inner: gaps(screen).inner, size: .zero) })
  }

  private func snapPlace(at p: CGPoint, on f: CGRect) -> String? {
    // An edge shared with another display doesn't count.
    func wall(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
      !NSScreen.screens.contains { $0.frame.contains(CGPoint(x: p.x + dx, y: p.y + dy)) }
    }
    let left = p.x <= f.minX + 3 && wall(-8, 0), right = p.x >= f.maxX - 4 && wall(8, 0)
    let top = p.y >= f.maxY - 4 && wall(0, 8), bottom = p.y <= f.minY + 3 && wall(0, -8)
    let high = p.y > f.maxY - 120, low = p.y < f.minY + 120, west = p.x < f.minX + 120, east = p.x > f.maxX - 120
    if (left && high) || (top && west) { return "top-left" }
    if (right && high) || (top && east) { return "top-right" }
    if (left && low) || (bottom && west) { return "bottom-left" }
    if (right && low) || (bottom && east) { return "bottom-right" }
    if left { return "left-half" }
    if right { return "right-half" }
    return top ? "maximize" : nil
  }

  private func mouseUp() {
    let snapping = snapTarget != nil && draggedID != nil
    if let place = snapTarget, let id = draggedID {
      footprint.show(nil)
      let number = numbers[id] ?? windowNumbers().first { $0.value == id }?.key
      run("snap \(place)" + (number.map { " --window-id \($0)" } ?? ""))
    }
    snapTarget = nil
    draggedID = nil
    grabbedMidGlide = nil
    if dragged {
      dragged = false
      adoptDrag = true
      // Redraw the mark on a floating window right away. A tiled one gets it back as it returns to its tile.
      if !snapping, let id = focusedID(), tileFrames[id] == nil { drawBorders() }
      schedule()
    }
    if reconcileDeferred {
      reconcileDeferred = false
      // A window dropped on another desktop takes a moment to arrive.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        self.needsFullRefresh = true
        self.focusFollowsDrop = true
        self.schedule()
      }
    }
    // Clicking where the close and minimize buttons are hides the mark before the window animates away. This
    // goes by position only, so other clicks there make the mark blink.
    let at = NSScreen.pointer
    if let mark = focusedMark, titleButtons(mark).contains(at) {
      unmark()
    } else if tileFrames.values.contains(where: { titleButtons($0).contains(at) }) {
      reconcileSoon()
    } else if dimmedForClick {
      drawBorders()
    }
    dimmedForClick = false
  }

  private func mouseDown() {
    let at = NSScreen.pointer
    // Grabbing a gliding window finishes the glide, or it would fight the drag.
    if motion.moving,
      let n = ServerWindow.list(.optionOnScreenOnly).first(where: { $0.layer == 0 && $0.pid != getpid() && $0.frame.contains(at) })?.number,
      let w = numbers.first(where: { $0.value == n }).flatMap({ wins[$0.key] }), let to = motion.target(w)
    {
      motion.place(w, to)
      grabbedMidGlide = (w, w.frame ?? to)  // may differ from the target if the window has a minimum size
      // Otherwise the next check would read this as a refused size.
      if let id = ids[w] { pendingWrites[id] = nil }
      schedule()
    }
    // Dim the mark for a click on the window's edge, which may start a resize, or on its buttons.
    guard let mark = focusedMark, mark.insetBy(dx: -8, dy: -8).contains(at),
      titleButtons(mark).contains(at) || !mark.insetBy(dx: 8, dy: 8).contains(at)
    else { return }
    dimmedForClick = true
    borders.dim()
  }

  /// Where a window's close and minimize buttons are.
  private func titleButtons(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX, y: frame.minY, width: 64, height: 34) }

  private func keyDown(_ e: NSEvent) {
    let command = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command
    switch Int(e.keyCode) {
    case kVK_Escape: cancelSplit()
    case kVK_ANSI_M where command: unmark()
    case kVK_ANSI_W where command: reconcileSoon()  // Safari and others report closed windows late or not at all
    default: break
    }
  }
}
