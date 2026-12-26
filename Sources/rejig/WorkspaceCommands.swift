import AppKit
import TileCore

/// Commands that switch workspace or take a window to another one.
extension Manager {
  func goToWorkspace(_ call: Call) -> Outcome {
    var to = call.name == "workspace" ? call.number : spaces.previous
    if to == nil, let now = spaces.current, spaces.desktops > 0, let step = ["next": 1, "prev": -1][call.last] {
      to = (now - 1 + step + spaces.desktops) % spaces.desktops + 1
    }
    guard let to else { return .failed("no workspace to go to") }
    guard spaces.exists(to) else {
      NSSound.beep()
      return .failed(noDesktop(to))
    }
    defer { onChange() }
    guard spaces.switchTo(to, then: { call.reply($0, $0 ? "" : "workspace \(to) did not appear") }) else {
      shortcutMissing(to)
      return .failed(shortcutOff(to))
    }
    // Hide the marks before the slide starts.
    tileFrames = [:]
    visibleFrames = [:]
    drawBorders()
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.schedule() }  // in case nothing changed
    return .later
  }

  /// `--stay` returns to the current desktop afterwards.
  func sendToWorkspace(_ call: Call) -> Outcome {
    guard let n = call.number, let id = call.id else { return .failed("no window to move") }
    let back = call.flags["--stay"] != nil ? bookmark() : { $0(nil) }
    carry(id, to: n) { error in back { call.finish(error ?? $0) } }
    return .later
  }

  func revealWindow(_ call: Call) -> Outcome {
    let number = call.flags["--window-id"].flatMap { UInt32($0) }
    guard call.id != nil || number.map({ !ServerWindow.list(.optionIncludingWindow, $0).isEmpty }) == true else {
      return .failed(number.map { "no such window: \($0)" } ?? "usage: reveal --window-id ID")
    }
    reveal(call.id, number: number ?? call.id.flatMap { numbers[$0] }, then: call.finish)
    return .later
  }

  /// Brings a window over from a hidden desktop.
  func fetchWindow(_ call: Call) -> Outcome {
    guard let wanted = call.flags["--window-id"].flatMap({ UInt32($0) }),
      let home = (lastScreen ?? NSScreen.screens.first).flatMap({ spaces.shown[$0] })
    else { return .failed("usage: fetch --window-id ID [--workspace N]") }
    spaces.refresh()
    guard let from = call.flags["--workspace"].flatMap({ Int($0) }) ?? spaces.desktop(of: wanted) ?? call.id.flatMap({ desktop[$0] })
    else { return .failed("which workspace is it on? pass --workspace N") }
    let back = bookmark()
    let went = spaces.switchTo(from) { _ in
      // The desktop is visible now, so Accessibility lists its windows.
      self.needsFullRefresh = true
      self.reconcile()
      guard let id = self.windowNumbers()[wanted] else {
        return back { _ in call.reply(false, "no window \(wanted) on workspace \(from)") }
      }
      if !self.userTile.contains(id) { self.userFloat.insert(id) }
      self.carry(id, to: home) { error in back { call.finish(error ?? $0) } }
    }
    return went ? .later : .failed("the Switch to Desktop \(from) shortcut is off")
  }

  /// A Space can't be moved between displays (Mission Control rejects a synthetic drop, as of 27.2), so this
  /// moves its tiled windows.
  func moveWorkspaceToDisplay(_ call: Call) -> Outcome {
    let row = active.sorted { $0.screen.frame.minX < $1.screen.frame.minX }
    guard let here = currentTree(), let i = row.firstIndex(where: { $0.tree === here }), row.count > 1 else {
      return .failed("no other display")
    }
    let to = row[(i + (call.last == "prev" ? row.count - 1 : 1)) % row.count].tree
    for id in here.windows {
      here.remove(id)
      to.insert(id)
    }
    relayout()
    return .done()
  }

  /// Focuses a window, switching desktop or unminimizing as needed. `then` gets an error or nil.
  func reveal(_ id: Int?, number: CGWindowID?, then: @escaping (String?) -> Void = { if $0 != nil { NSSound.beep() } }) {
    if locked { return then("the screen is locked") }
    let show = { (id: Int?) in
      guard let id else { return then("no such window") }
      if let w = self.wins[id], w.get(kAXMinimizedAttribute) == true {
        AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
      }
      self.activate(id)
      then(nil)
    }
    spaces.refresh()
    guard let n = number.flatMap({ spaces.desktop(of: $0) }) ?? id.flatMap({ desktop[$0] }), !spaces.shown.values.contains(n) else {
      return show(id ?? number.flatMap(window))
    }
    let went = spaces.switchTo(n) { _ in
      // The desktop is visible now, so Accessibility lists its windows.
      self.needsFullRefresh = true
      self.reconcile()
      show(id ?? number.flatMap(self.window))
    }
    if !went {
      shortcutMissing(n)
      then(shortcutOff(n))
    }
  }

  /// Moves a window to desktop `n`. `then` gets an error or nil.
  func carry(_ id: Int, to n: Int, then: @escaping (String?) -> Void) {
    guard let w = wins[id], let f = targetFrame(w) else { return then("no such window") }
    let here = NSScreen.holding(f)
    if let here, spaces.shown[here] == n { return then(nil) }
    if let there = spaces.shown.first(where: { $0.value == n })?.key {
      // Visible on another display, so no need to switch Space.
      let u = usable(there)
      let size = CGSize(width: min(f.width, u.width), height: min(f.height, u.height))
      motion.place(w, CGRect(x: u.midX - size.width / 2, y: u.midY - size.height / 2, width: size.width, height: size.height))
      desktop[id] = n
      needsFullRefresh = true
      schedule()
      return then(nil)
    }
    guard spaces.exists(n) else {
      NSSound.beep()
      return then(noDesktop(n))
    }
    guard spaces.shortcut(n) != nil else {
      shortcutMissing(n)
      return then(shortcutOff(n))
    }
    motion.place(w, f)  // end any glide first
    activate(id)  // the title bar has to be reachable
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
      let started = self.spaces.carry(w.frame ?? f, to: n) { moved in
        if moved {
          self.desktop[id] = n
          self.motion.place(w, f)  // undo the drag
        }
        then(moved ? nil : "the window did not go to workspace \(n)")
      }
      if !started { then("another window is being moved") }
    }
  }

  /// Remembers the current desktop, focus and pointer. Call the result to go back.
  func bookmark() -> (@escaping (String?) -> Void) -> Void {
    let screen = lastScreen ?? NSScreen.screens.first
    let (n, focus, pointer) = (screen.flatMap { spaces.shown[$0] }, focusedID(), CGEvent(source: nil)?.location)
    let (current, previous) = (spaces.current, spaces.previous)
    return { then in
      let settle = {
        if let focus { self.activate(focus) }
        if let pointer { CGWarpMouseCursorPosition(pointer) }
        (self.spaces.current, self.spaces.previous) = (current, previous)  // not a visit for back-and-forth
        let at = screen.flatMap { self.spaces.shown[$0] }
        then(n == nil || at == n ? nil : "ended on workspace \(at.map(String.init) ?? "?") instead of \(n!)")
      }
      guard let n, screen.flatMap({ self.spaces.shown[$0] }) != n else { return settle() }
      // macOS drops a desktop shortcut pressed while the last slide is settling.
      func go(_ tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          let sent = self.spaces.switchTo(n) { arrived in arrived || tries == 0 ? settle() : go(tries - 1) }
          if !sent { settle() }
        }
      }
      go(1)
    }
  }

  private func noDesktop(_ n: Int) -> String { "no desktop \(n): this Mac has \(spaces.desktops). Add one in Mission Control" }

  private func shortcutOff(_ n: Int) -> String {
    "the Switch to Desktop \(n) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control"
  }

  func shortcutMissing(_ n: Int) {
    NSSound.beep()
    if n <= 9 { onShortcutMissing() }
  }
}
