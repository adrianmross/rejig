import AppKit
import TileCore

/// Keyboard focus.
extension Manager {
  func focusedID() -> Int? { focusedWindow().flatMap { ids[$0] } }

  /// Cached until the end of the current run loop turn, since one event needs this several times.
  private func focusedWindow() -> Win? {
    if case .some(let known) = cachedFocus { return known }
    var w: Win?
    if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
      let el: AXUIElement = Win(el: AXUIElementCreateApplication(pid), pid: pid).get(kAXFocusedWindowAttribute)
    {
      w = Win(el: el, pid: pid)
    }
    cachedFocus = .some(w)
    DispatchQueue.main.async { self.cachedFocus = nil }
    return w
  }

  func focusChanged() {
    if config.menuBarTiled { onChange() }
    guard !paused, let id = focusedID(), let f = wins[id].flatMap(targetFrame) else { return }
    // Picking an open window from the Dock or Command-Tab completes a split.
    if splitting, !pickingForSplit, let s = pendingSplit, id != s.beside, !s.tree.contains(id) {
      userFloat.remove(id)
      refusedTile.remove(id)
      userTile.insert(id)
      schedule()
    }
    for tree in trees.values where tree.contains(id) { tree.focused = id }
    if id != lastAnnouncedFocus {
      lastAnnouncedFocus = id
      recent.removeAll { $0 == id }
      recent.insert(id, at: 0)
      learnNumber(id)
      onEvent("focus-changed", describe(id))
    }
    seen(id)
    drawBorders()
    guard let screen = NSScreen.holding(f), screen != lastScreen else { return }
    let first = lastScreen == nil
    lastScreen = screen
    onChange()
    if !first, !screen.frame.contains(NSEvent.mouseLocation), !unmanaged(screen) {
      CGWarpMouseCursorPosition(CGPoint(x: screen.axFrame.midX, y: screen.axFrame.midY))
    }
  }

  func activate(_ id: Int) {
    guard let w = wins[id] else { return }
    cachedFocus = nil
    AXUIElementPerformAction(w.el, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(w.el, kAXMainAttribute as CFString, kCFBooleanTrue)
    // macOS may ignore NSRunningApplication.activate() from a background app.
    AXUIElementSetAttributeValue(
      AXUIElementCreateApplication(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
  }

  /// Returns the keyboard to the previous window after one of ours closes.
  func returnFocus() {
    guard NSApp.isActive else { return }
    // Read now, because macOS may activate another app while the window closes.
    let behind = frontmostKnown(besides: getpid()), before = lastApp
    let windowless = before.map { pid in !windowNumbers().values.contains { wins[$0]?.pid == pid } } == true
    DispatchQueue.main.async {
      guard !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
      if windowless, let before, NSRunningApplication(processIdentifier: before)?.isTerminated == false {
        // The previous app has no windows, as is often the case for the Finder.
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(before), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
      } else if let behind {
        self.activate(behind)
      } else {
        NSApp.hide(nil)
      }
    }
  }
}
