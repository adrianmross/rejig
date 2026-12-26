import AppKit
import TileCore

/// Everything `rejig <command>` can do. Hotkeys, the menu and the socket all go through `run`.
extension Manager {
  /// Known windows by CGWindowID. Windows that don't report a number are matched by app and frame, which
  /// can't distinguish two windows in the same place.
  func windowNumbers() -> [CGWindowID: Int] {
    windowNumbers(ServerWindow.list(), Win.details(responsiveWindows).compactMapValues(\.frame))
  }

  /// Windows of apps that respond in time.
  var responsiveWindows: [Int: Win] { wins.filter { !unresponsive.contains($0.value.pid) } }

  func windowNumbers(_ list: [ServerWindow], _ asked: [Int: CGRect]) -> [CGWindowID: Int] {
    var out: [CGWindowID: Int] = [:]
    let there = Set(list.map(\.number))
    for (id, w) in wins { if let n = w.number, there.contains(n) { out[n] = id } }
    let told = Set(out.values)
    // Fall back to the last known frame for slow apps.
    var frames = asked
    for w in cache.values.joined() where frames[w.id] == nil { frames[w.id] = w.frame }
    for id in told { frames[id] = nil }
    var waiting: [pid_t: [Int: CGRect]] = [:]
    for (id, f) in frames { if let pid = wins[id]?.pid { waiting[pid, default: [:]][id] = f } }
    // A gliding window has moved on from its frame, so use the number it had.
    for (id, w) in wins where motion.target(w) != nil && !told.contains(id) {
      guard let n = numbers[id] else { continue }
      out[n] = id
      waiting[w.pid]?[id] = nil
    }
    // On-screen windows first, since an app can have a hidden one at the same frame.
    for w in list.filter(\.onScreen) + list.filter({ !$0.onScreen }) where w.layer == 0 && out[w.number] == nil {
      guard let id = waiting[w.pid]?.first(where: { $0.value.near(w.frame, 2) })?.key else { continue }
      out[w.number] = id
      waiting[w.pid]?[id] = nil
    }
    return out
  }

  /// Looks up a window by number, checking known ones before matching them all.
  func window(_ number: CGWindowID) -> Int? {
    if let id = wins.first(where: { $0.value.number == number })?.key, let w = wins[id], !unresponsive.contains(w.pid) { return id }
    if let id = numbers.first(where: { $0.value == number })?.key, let w = wins[id], !unresponsive.contains(w.pid),
      let there = ServerWindow.list(.optionIncludingWindow, number).first, there.pid == w.pid,
      motion.target(w) != nil || w.frame?.near(there.frame, 2) == true
    {
      return id
    }
    return windowNumbers()[number]
  }

  /// The frontmost window we manage. Skips launchers and HUDs, so commands act on the window underneath.
  func frontmostKnown(besides pid: pid_t? = nil) -> Int? {
    let list = ServerWindow.list()
    let known = windowNumbers(list, Win.details(responsiveWindows).compactMapValues(\.frame))
    return list.lazy.filter { $0.layer == 0 && $0.onScreen && $0.pid != pid }.compactMap { known[$0.number] }.first
  }

  func learnNumber(_ id: Int) {
    if numbers[id] == nil { numbers[id] = wins[id]?.number }
    if numbers[id] == nil { for (n, id) in windowNumbers() { numbers[id] = n } }
  }

  func describe(_ id: Int) -> [String: Any] {
    learnNumber(id)
    let w = wins[id]
    let title: String? = w.flatMap { unresponsive.contains($0.pid) ? nil : $0.get(kAXTitleAttribute) }
    return [
      "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w?.pid ?? 0), "app": names[id] ?? "",
      "title": title ?? "",
    ]
  }

  func json(_ value: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
  }

  /// Windows we have never seen, because Accessibility doesn't list other desktops.
  func unseenWindows(_ list: [ServerWindow], besides met: Set<CGWindowID>) -> [ServerWindow] {
    let regular = Set(
      NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    return list.filter {
      $0.ordinary && $0.alpha != 0 && $0.pid != getpid() && regular.contains($0.pid) && !met.contains($0.number)
    }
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
      then("the Switch to Desktop \(n) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control")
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
      return then("no desktop \(n): this Mac has \(spaces.desktops). Add one in Mission Control")
    }
    guard spaces.shortcut(n) != nil else {
      shortcutMissing(n)
      return then("the Switch to Desktop \(n) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control")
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

  /// Commands that don't act on the focused window, or look it up themselves.
  static let windowless: Set = [
    "mode", "settings", "search", "marks", "enable-desktop-shortcuts", "reload-config", "tiling", "workspace",
    "workspace-back-and-forth", "fetch", "release", "unignore", "agent-screen", "style", "list-windows", "list-workspaces",
    "move-workspace-to-monitor", "reveal", "attend", "pause", "status", "diagnostics", "open",
  ]

  /// Commands that fail early without a window. The rest have their own message.
  static let needsWindow: Set = ["split", "minimize", "resize", "move", "move-to-display", "stack", "snap", "fullscreen"]

  /// Not shown on screen, since it is obvious to the user.
  static let nothingThere = "nothing that way"
  static let floats = "this window is not in the layout"
  static let mute = "the window's app is not answering"

  /// Shows why a command failed. For keys, menus and search, which have nowhere else to report it.
  func showFailure(_ ok: Bool, _ why: String) {
    // Not worth reporting when workspace keys are pressed in quick succession.
    guard !ok, !why.isEmpty, why != Manager.nothingThere, !why.hasSuffix("did not appear") else { return }
    let key = config.key("main", ["layout floating tiling"]).map { keys($0).joined() }
    Toast.show(why == Manager.floats ? "This window is floating." + (key.map { " \($0) puts it in the layout." } ?? "") : why)
  }

  func status() -> [String: Any] {
    [
      "version": version, "accessibility": Access.granted, "paused": paused, "locked": locked, "mode": mode, "tiling": tilingHere,
      "workspace": (lastScreen ?? NSScreen.screens.first).flatMap { spaces.shown[$0] }.map { $0 as Any } ?? NSNull(), "problems": problems,
    ]
  }

  /// Runs one command, such as "focus left" or "resize smart -50".
  /// `reply` gets the output on success or the reason on failure. `--window-id <CGWindowID>` picks a window
  /// other than the focused one.
  func run(_ command: String, caller: pid_t = 0, reply: @escaping (Bool, String) -> Void = { _, _ in }) {
    let a: [String], flags: [String: String]
    do { (a, flags) = try Grammar.read(command) } catch { return reply(false, (error as? Grammar.Refusal)?.why ?? "\(error)") }
    // Allowed while locked: that's when you want to know that something finished.
    if a.first == "notify" {
      let (ok, out) = notify(a, flags, caller: caller)
      return reply(ok, out)
    }
    if locked, !["list-workspaces", "reload-config", "mode", "agent-screen", "pause", "status", "diagnostics"].contains(a.first) {
      return reply(false, "the screen is locked: windows can't be found or moved until it is unlocked")
    }
    if intercept(command) { return reply(true, "") }
    onRun(command)
    let dir = a.last.flatMap(Direction.init)
    let n = a.last.flatMap { Int($0) }
    // Only query the front app if the command needs its window. Switching desktop shouldn't wait on it.
    let named = flags["--window-id"] != nil || flags["--rex-session"] != nil
    var id = named || Manager.windowless.contains(a.first ?? "") ? nil : focusedID() ?? frontmostKnown()
    if let wanted = flags["--window-id"] {
      id = UInt32(wanted).flatMap(window)
      // Unknown window: its app may have just opened it, so ask now.
      if id == nil, let number = UInt32(wanted),
        let owner = ServerWindow.list(.optionIncludingWindow, number).first?.pid
      {
        // Blocks for up to 3 s if the app is slow.
        let answer = Manager.ask(owner, patience: 3)
        if answer.error != .cannotComplete, let app = NSRunningApplication(processIdentifier: owner) {
          learn(answer.windows, app)
          schedule()
        }
        id = window(number)
      }
      if id == nil, !["fetch", "reveal"].contains(a.first) { return reply(false, "no such window: \(wanted)") }
    }
    if let label = flags["--rex-session"], flags["--window-id"] == nil {
      id = rexWindow(label, fresh: true)
      if id == nil { return reply(false, "no Rex window showing session \(label) that Rejig has seen") }
    }
    let tree = id.flatMap { id in active.first { $0.tree.enabled && $0.tree.contains(id) }?.tree }
    if id == nil, let first = a.first, Manager.needsWindow.contains(first) { return reply(false, "no window to act on") }
    // Sent on return, unless a case sets it to nil and replies later.
    var result: (Bool, String)? = (true, "")
    defer { if let result { reply(result.0, result.1) } }

    switch a.first {
    case "mode":
      // A mode without keys would have no way out.
      guard a.count > 1, a[1] == "main" || config.modes[a[1]] != nil else {
        result = (false, "no such mode: \(a.dropFirst().joined(separator: " "))")
        break
      }
      mode = a[1]
      bind()
    case "settings":
      openSettings(a.count > 1 ? a[1] : "General")
    case "search" where !config.searchPanel:
      if config.searches { Hotkeys.press(config.launcher) } else { result = (false, "the search panel is off, and there is no launcher to open: \(config.launcher)") }
    case "search":
      openSearch(a.dropFirst().joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " "))
    case "marks":
      // Debugging aid: where each tiled window's mark is drawn.
      let fresh = Dictionary(windowNumbers().map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
      result = (
        true,
        json(
          tileFrames.compactMap { id, r -> [String: Any]? in
            guard let n = fresh[id] ?? numbers[id] else { return nil }
            let m = wins[id].flatMap(motion.at) ?? actualFrames[id] ?? r
            return ["id": Int(n), "x": m.minX, "y": m.minY, "w": m.width, "h": m.height]
          }
            + wins.keys.sorted().map { id in
              [
                "known": id, "pid": Int(wins[id]!.pid), "number": numbers[id].map { Int($0) as Any } ?? NSNull(),
                "laidOut": tileFrames[id] != nil, "trees": trees.values.filter { $0.contains(id) }.count,
                "alive": wins[id]!.frame != nil,
              ]
            })
      )
    case "pause":
      paused = a.last == "on" || a.last != "off" && !paused
    case "status":
      result = (true, json(status()))
    case "diagnostics":
      result = (true, diagnostics())
    case "enable-desktop-shortcuts":
      spaces.enableShortcuts()
      onChange()
    case "reload-config":
      reload()
    case "tiling":
      guard let here = currentTree() else {
        result = (false, "no workspace to tile here")
        break
      }
      here.enabled = a.last == "on" || a.last != "off" && !here.enabled
      schedule()
      onChange()
    case "workspace", "workspace-back-and-forth":
      var to = a.first == "workspace" ? n : spaces.previous
      if to == nil, let now = spaces.current, spaces.desktops > 0, let step = ["next": 1, "prev": -1][a.last ?? ""] {
        to = (now - 1 + step + spaces.desktops) % spaces.desktops + 1
      }
      guard let to else {
        result = (false, "no workspace to go to")
        break
      }
      guard spaces.exists(to) else {
        NSSound.beep()
        result = (false, "no desktop \(to): this Mac has \(spaces.desktops). Add one in Mission Control")
        break
      }
      if spaces.switchTo(to, then: { reply($0, $0 ? "" : "workspace \(to) did not appear") }) {
        result = nil
        // Hide the marks before the slide starts.
        tileFrames = [:]
        visibleFrames = [:]
        drawBorders()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.schedule() }  // in case nothing changed
      } else {
        shortcutMissing(to)
        result = (false, "the Switch to Desktop \(to) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control")
      }
      onChange()
    case "split":
      guard let id, let tree else {
        result = (false, Manager.floats)
        break
      }
      cancelSplit()
      let at = Date()
      pendingSplit = (id, tree, a.last == "down" ? .v : .h, at)
      // Make room right away, so the empty half shows where the window will go.
      tree.split(id, with: Manager.placeholder, a.last == "down" ? .v : .h)
      relayout()
      DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.pendingSplit?.at == at { self.cancelSplit() } }
      if let onSplit { onSplit() } else { Hotkeys.press(config.launcher) }
    case "move-node-to-workspace":
      // --stay returns to the current desktop afterwards.
      guard let n, let id else {
        result = (false, "no window to move")
        break
      }
      result = nil
      let back = flags["--stay"] != nil ? bookmark() : { $0(nil) }
      carry(id, to: n) { error in back { reply(error ?? $0 == nil, error ?? $0 ?? "") } }
    case "open":
      result = nil
      open(a.dropFirst().joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " "), toggle: flags["--toggle"] != nil) {
        reply($0 == nil, $0 ?? "")
      }
    case "attend":
      result = nil
      attend(n) { reply($0 == nil, $0 ?? "") }
    case "reveal":
      let number = flags["--window-id"].flatMap { UInt32($0) }
      guard id != nil || number.map({ !ServerWindow.list(.optionIncludingWindow, $0).isEmpty }) == true else {
        result = (false, number.map { "no such window: \($0)" } ?? "usage: reveal --window-id ID")
        break
      }
      result = nil
      reveal(id, number: number ?? id.flatMap { numbers[$0] }) { reply($0 == nil, $0 ?? "") }
    case "fetch":
      // Bring a window over from a hidden desktop.
      guard let wanted = flags["--window-id"].flatMap({ UInt32($0) }),
        let home = (lastScreen ?? NSScreen.screens.first).flatMap({ spaces.shown[$0] })
      else {
        result = (false, "usage: fetch --window-id ID [--workspace N]")
        break
      }
      spaces.refresh()
      guard let from = flags["--workspace"].flatMap({ Int($0) }) ?? spaces.desktop(of: wanted) ?? id.flatMap({ desktop[$0] })
      else {
        result = (false, "which workspace is it on? pass --workspace N")
        break
      }
      let back = bookmark()
      let went = spaces.switchTo(from) { _ in
        // The desktop is visible now, so Accessibility lists its windows.
        self.needsFullRefresh = true
        self.reconcile()
        guard let id = self.windowNumbers()[wanted] else {
          return back { _ in reply(false, "no window \(wanted) on workspace \(from)") }
        }
        if !self.userTile.contains(id) { self.userFloat.insert(id) }
        self.carry(id, to: home) { error in back { reply(error ?? $0 == nil, error ?? $0 ?? "") } }
      }
      result = went ? nil : (false, "the Switch to Desktop \(from) shortcut is off")
    case "hold", "ignore":
      guard let id else {
        result = (false, "no window to hold")
        break
      }
      var name = [CChar](repeating: 0, count: 256)
      let process = caller > 0 && proc_name(caller, &name, 256) > 0 ? String(cString: name) : "a script"
      // Already tiled on the agent screen, so leave it there.
      if flags["--agent-screen"] != nil, agentTiling, let f = wins[id]?.frame,
        agentScreen.screen?.axFrame.contains(f.centre) == true
      {
        break
      }
      let owner = flags["--owner-pid"].map { pid_t($0) ?? 0 }
      if let owner, owner <= 0 || kill(owner, 0) != 0 {
        result = (false, "no process \(flags["--owner-pid"] ?? "") to hold it for")
        break
      }
      if let w = wins[id] { motion.stop(w) }
      rexWaits.removeValue(forKey: id)?.terminate()
      lastHoldToken += 1
      let mine = lastHoldToken
      holdTokens[id] = mine
      heldBy[id] = flags["--by"] ?? flags["--rex-session"].map { "Rex session \($0)" } ?? process
      // Release when the owning process or Rex session ends.
      let letGo = { [unowned self] in
        guard self.holdTokens[id] == mine else { return }
        self.endHold(id)
        self.needsFullRefresh = true
        self.schedule()
        self.onChange()
        self.onEvent("held-changed", ["held": self.heldBy.count])
      }
      if let owner {
        let exit = DispatchSource.makeProcessSource(identifier: owner, eventMask: .exit, queue: .main)
        exit.setEventHandler {
          exit.cancel()
          letGo()
        }
        exit.resume()
      }
      if let label = flags["--rex-session"] {
        let wait = Process()
        wait.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        wait.arguments = ["-lc", "rex wait '\(label.replacingOccurrences(of: "'", with: "'\\''"))'"]
        wait.terminationHandler = { p in if p.terminationStatus == 0 { DispatchQueue.main.async(execute: letGo) } }
        if (try? wait.run()) != nil { rexWaits[id] = wait }  // terminate() crashes on a process that never launched
      }
      needsFullRefresh = true
      schedule()
      onChange()
      onEvent("held-changed", ["held": heldBy.count])
      if flags["--agent-screen"] != nil {
        guard agentScreen.create() else {
          result = (false, "macOS would not make the agent screen")
          break
        }
        guard let w = wins[id], let f = w.frame ?? cache[w.pid]?.first(where: { $0.id == id })?.frame else {
          result = (false, "the window's app is not answering; try again")
          break
        }
        result = nil
        func park(_ tries: Int) {
          guard let area = agentScreen.screen?.axFrame else {
            // NSScreen.screens lags behind the new display.
            if tries > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { park(tries - 1) } }
            return reply(false, "the agent screen did not appear")
          }
          if parked[id] == nil { parked[id] = f }
          let size = CGSize(width: min(f.width, area.width - 80), height: min(f.height, area.height - 80))
          let step = CGFloat(parked.count - 1) * 30
          lastLayout = Date()
          motion.place(w, CGRect(origin: CGPoint(x: area.minX + 40 + step, y: area.minY + 40 + step), size: size))
          schedule()
          onChange()
          reply(true, "")
        }
        park(10)
      } else if let n = flags["--workspace"].flatMap({ Int($0) }) {
        result = nil
        let back = bookmark()
        carry(id, to: n) { error in back { reply(error ?? $0 == nil, error ?? $0 ?? "") } }
      }
    case "release", "unignore":
      if named, let id { endHold(id) } else { heldBy.keys.forEach(endHold) }
      needsFullRefresh = true
      schedule()
      onChange()
      onEvent("held-changed", ["held": heldBy.count])
    case "agent-screen":
      switch a.last {
      case "off":
        parked.keys.forEach(endHold)
        agentTiling = false
        agentScreen.remove()
        onChange()
      case "tile":
        guard agentScreen.create() else {
          result = (false, "macOS would not make the agent screen")
          break
        }
        agentTiling = true
        needsFullRefresh = true
        schedule()
        onChange()
      case "show":
        guard agentScreen.create() else {
          result = (false, "macOS would not make the agent screen")
          break
        }
        agentScreen.show()
        onChange()
      default:
        let existed = agentScreen.exists
        guard agentScreen.create() else {
          result = (false, "macOS would not make the agent screen")
          break
        }
        result = nil
        onChange()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
          guard let screen = self.agentScreen.screen else { return reply(false, "the agent screen did not appear") }
          let f = screen.axFrame
          reply(
            true,
            self.json([
              "display": AgentScreen.name, "x": f.minX, "y": f.minY, "w": f.width, "h": f.height, "new": !existed,
              "workspace": self.spaces.shown[screen].map { $0 as Any } ?? NSNull(),
            ]))
        }
      }
    case "style":
      // Lasts until the config is reloaded.
      guard let style = a.last, ["highlight", "shadow", "plain"].contains(style) else {
        result = (false, "usage: style highlight|shadow|plain")
        break
      }
      config.style = style
      relayout()
    case "list-windows":
      let details = Win.details(responsiveWindows), list = ServerWindow.list()
      let numbers = Dictionary(
        windowNumbers(list, details.compactMapValues(\.frame)).map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
      let visible = Set(cache.values.joined().map(\.id))
      let front = focusedID()
      spaces.refresh()
      let known = wins.keys.sorted().filter { numbers[$0] != nil || !unresponsive.contains(wins[$0]!.pid) }.map { id -> [String: Any] in
        let w = wins[id]!
        // Report the target of a glide, since scripts often ask right after a move.
        let f = motion.target(w) ?? (unresponsive.contains(w.pid) ? cache[w.pid]?.first { $0.id == id }?.frame : details[id]?.frame)
        return [
          "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? "",
          "title": details[id]?.title ?? "",
          "workspace": (numbers[id].flatMap { spaces.desktop(of: $0) } ?? desktop[id]).map { $0 as Any } ?? NSNull(),
          "display": f.flatMap(NSScreen.holding).map { $0.localizedName as Any } ?? NSNull(), "visible": visible.contains(id),
          "frame": f.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] as Any } ?? NSNull(),
          "state": heldBy[id] != nil ? "held" : trees.values.contains { $0.contains(id) } ? "tiled" : "floating",
          "heldBy": heldBy[id].map { $0 as Any } ?? NSNull(),
          "focused": id == front,
        ]
      }
      let unseen = unseenWindows(list, besides: Set(numbers.values)).map { w -> [String: Any] in
        [
          "id": Int(w.number), "pid": Int(w.pid), "app": w.owner, "title": "",
          "workspace": spaces.desktop(of: w.number).map { $0 as Any } ?? NSNull(), "display": NSNull(),
          "visible": w.onScreen, "state": "unseen", "heldBy": NSNull(), "focused": false,
          "frame": ["x": w.frame.minX, "y": w.frame.minY, "w": w.frame.width, "h": w.frame.height],
        ]
      }
      result = (true, json(known + unseen))
    case "list-workspaces":
      let focused = lastScreen ?? NSScreen.screens.first
      result = (
        true,
        json(
          spaces.ranges.flatMap { screen, range in
            range.map { n -> [String: Any] in
              let showing = spaces.shown[screen] == n
              return ["number": n, "display": screen.localizedName, "visible": showing, "focused": showing && screen == focused]
            }
          }.sorted { ($0["number"] as! Int) < ($1["number"] as! Int) })
      )
    case "move" where flags["--frame"] != nil:
      let v = flags["--frame"]!.split(separator: ",").compactMap { Double($0) }
      guard let id, let w = wins[id], v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else {
        result = (false, "usage: move --frame x,y,w,h [--window-id ID]")
        break
      }
      let r = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
      userTile.remove(id)
      userFloat.insert(id)
      trees.values.forEach { $0.remove(id) }
      // New windows and displays can ignore the first write.
      result = nil
      func attempt(_ left: Int) {
        lastLayout = Date()
        motion.place(w, r)
        guard let got = w.frame, !got.near(r, 2) else {
          schedule()
          return reply(true, "")
        }
        if left > 0 { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { attempt(left - 1) } }
        schedule()
        reply(false, "the window took \(Int(got.minX)),\(Int(got.minY)),\(Int(got.width)),\(Int(got.height)) instead")
      }
      attempt(4)
    case "move-workspace-to-monitor":
      // A Space can't be moved between displays (Mission Control rejects a synthetic drop, as of 27.2), so
      // move its tiled windows.
      let row = active.sorted { $0.screen.frame.minX < $1.screen.frame.minX }
      guard let here = currentTree(), let i = row.firstIndex(where: { $0.tree === here }), row.count > 1 else {
        result = (false, "no other display")
        break
      }
      let to = row[(i + (a.last == "prev" ? row.count - 1 : 1)) % row.count].tree
      for w in here.windows {
        here.remove(w)
        to.insert(w)
      }
      relayout()
    case "focus" where a.last == "recent":
      if let to = recent.first(where: { $0 != id && visibleFrames[$0] != nil }) { activate(to) } else { result = (false, "no other window used here yet") }
    case "focus":
      if let dir, let id, let from = visibleFrames[id] {
        // Prefer windows on this display. Past its edge, go to the last used window on the next one.
        let screens = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
        func on(_ area: CGRect?) -> [Int: CGRect] {
          visibleFrames.filter { area?.contains($0.value.centre) ?? true }
        }
        let here = screens.first { $0.value.contains(from.centre) }
        var to = nearest(from: from, dir, in: on(here?.value))
        if to == nil, let here, let i = nearest(from: here.value, dir, in: screens) {
          let there = on(screens[i])
          let last = active.first { $0.screen == NSScreen.screens[i] }?.tree.focused
          to = last.flatMap { there[$0] == nil ? nil : $0 } ?? nearest(from: from, dir, in: there) ?? there.keys.min()
        }
        if let to {
          activate(to)
        } else {
          // Cycle through overlapping windows, which have no direction.
          let over = visibleFrames.filter { $0.key != id && $0.value.intersects(from) }.keys.sorted()
          if let to = over.first(where: { $0 > id }) ?? over.first { activate(to) } else { result = (false, Manager.nothingThere) }
        }
      } else if dir == nil, named, let id {
        activate(id)
      } else if let to = currentTree()?.focused ?? visibleFrames.keys.min() {
        activate(to)
      } else {
        result = (false, "no window to focus")
      }
    case "snap":
      guard let id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      if a.last == "restore" {
        snapFrames[id] = nil
        if let was = frameBeforeSnap.removeValue(forKey: id) { glide(w, from: f, to: was) } else { result = (false, "this window has no earlier size to go back to") }
        break
      }
      let area = usable(screen)
      func at(_ name: String) -> CGRect? { TileCore.place(name, in: area, inner: gaps(screen).inner, size: f.size) }
      var name = a.last ?? ""
      // Maximize toggles.
      if name == "maximize", let was = frameBeforeSnap[id], let full = at("maximize"),
        full.sized(f, 20)
      {
        snapFrames[id] = nil
        frameBeforeSnap[id] = nil
        glide(w, from: f, to: was)
        break
      }
      // Repeating a half cycles through two thirds and a third.
      if config.cycle, name == "left-half" || name == "right-half" {
        let sizes = [name, name.replacingOccurrences(of: "half", with: "two-thirds"), name.replacingOccurrences(of: "half", with: "third")]
        let here = sizes.firstIndex { at($0).map { abs($0.minX - f.minX) < 20 && $0.sized(f, 20) } ?? false }
        if let here { name = sizes[(here + 1) % sizes.count] }
      }
      let to =
        name == "maximize-height" ? CGRect(x: f.minX, y: area.minY, width: f.width, height: area.height)
        : name == "maximize-width" ? CGRect(x: area.minX, y: f.minY, width: area.width, height: f.height)
        : at(name)
      guard let r = to else {
        result = (false, "no such place: \(name)")
        break
      }
      if frameBeforeSnap[id] == nil { frameBeforeSnap[id] = f }
      snapFrames[id] = r
      if tree != nil {
        userTile.remove(id)
        userFloat.insert(id)
        schedule()
      }
      glide(w, from: f, to: r)
    case "minimize":
      guard let id, let w = wins[id] else { break }
      if AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanTrue) != .success {
        result = (false, "this window can't be minimized")
      }
    case "resize" where tree == nil:
      guard let id, let w = wins[id], let f = targetFrame(w), let n, let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      let r = f.insetBy(dx: -CGFloat(n) / 2, dy: -CGFloat(n) / 2).intersection(usable(screen))
      guard r.width >= 200, r.height >= 150 else {
        result = (false, "this window is as small as it goes")
        break
      }
      glide(w, from: f, to: r)
    case "move-to-display":
      guard let id, let w = wins[id], let f = targetFrame(w) else {
        result = (false, Manager.mute)
        break
      }
      let screens = NSScreen.screens.filter { !unmanaged($0) }.sorted { $0.frame.minX < $1.frame.minX }
      guard screens.count > 1, let i = screens.firstIndex(where: { $0.axFrame.contains(f.centre) })
      else {
        result = (false, "no other display")
        break
      }
      let to = screens[(i + (a.last == "prev" ? screens.count - 1 : 1)) % screens.count]
      var r = f
      if let tree, let target = active.first(where: { $0.screen == to })?.tree, target.enabled {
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
    case "stack":
      guard let id else { break }
      let pile = pile(id)
      if pile.count > 1, let i = pile.firstIndex(of: id) {
        activate(pile[(i + (a.last == "prev" ? pile.count - 1 : 1)) % pile.count])
      } else {
        result = (false, "no other window on this spot")
      }
    case "move" where tree == nil:
      guard let dir, let id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      let others = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
      let next = nearest(from: screen.axFrame, dir, in: others).map { usable(NSScreen.screens[$0]) }
      if frameBeforeSnap[id] == nil { frameBeforeSnap[id] = f }
      // Swap with a floating window right beside this one. If several share that spot, any of them may be
      // picked.
      let beside = visibleFrames.keys.filter { $0 != id && tileFrames[$0] == nil && !unresponsive.contains(wins[$0]?.pid ?? 0) }
      let floats = Dictionary(uniqueKeysWithValues: beside.compactMap { k in wins[k].flatMap(targetFrame).map { (k, $0) } })
      if let t = trade(f, dir, with: floats, gap: gaps(screen).inner), let o = wins[t.id], let from = floats[t.id] {
        glide(o, from: from, to: t.other)
        glide(w, from: f, to: t.mover)
        break
      }
      let to = snap(f, in: usable(screen), dir, inner: gaps(screen).inner, next: next)
      guard !to.near(f, 1) else {
        result = (false, Manager.nothingThere)
        break
      }
      glide(w, from: f, to: to)
    case "fullscreen" where tree == nil:
      guard let id, let w = wins[id], let f = targetFrame(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      let full = usable(screen)
      if f.sized(full, 20), let was = frameBeforeSnap[id] {
        glide(w, from: f, to: was)
      } else {
        frameBeforeSnap[id] = f
        glide(w, from: f, to: full)
      }
    case "layout" where a.contains("floating") || a.contains("tiling"):
      guard let id else {
        result = (false, "no window")
        break
      }
      let float = a.contains("tiling") ? a.contains("floating") && tree != nil : true
      if float {
        userTile.remove(id)
        userFloat.insert(id)
      } else {
        userFloat.remove(id)
        refusedTile.remove(id)
        userTile.insert(id)
      }
      schedule()
    default:
      let tiled = ["move", "join-with", "resize", "layout", "fullscreen", "flatten-workspace-tree", "balance", "close-all-windows-but-current"]
      guard let id, let tree else {
        result = (false, tiled.contains(a.first ?? "") ? Manager.floats : "\(a.first ?? "") can't be run from here")
        break
      }
      madeRoomFor = [:]  // retry windows that didn't fit before
      switch a.first {
      case "move":
        guard let dir else { break }
        // Stops at the edge. `move-to-display` crosses it.
        if !tree.move(id, dir) { result = (false, Manager.nothingThere) }
      case "join-with":
        if let dir, !tree.join(id, dir) { result = (false, Manager.nothingThere) }
      case "resize":
        if !tree.resize(id, by: CGFloat(n ?? 0), inner: gaps(of: tree).inner) { result = (false, "no room to take or give here") }
      case "layout":
        tree.cycle(id, a.contains("accordion") ? .accordion : .tiles)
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
        result = (false, "unknown command: \(command)")
      }
      relayout()
    }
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

  /// Windows sharing a spot with `id`: its accordion, or those stacked at the same frame.
  func pile(_ id: Int) -> [Int] {
    if let p = trees.values.lazy.map({ $0.pile(id) }).first(where: { $0.count > 1 }) { return p }
    guard let f = visibleFrames[id] else { return [] }
    return visibleFrames.filter { $0.value.near(f, 20) }.keys.sorted()
  }

  func shortcutMissing(_ n: Int) {
    NSSound.beep()
    if n <= 9 { onShortcutMissing() }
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

  func bind() {
    var table = config.modes[mode] ?? [:]
    if paused {
      // Only the pause key still works, and not while Settings is recording a shortcut.
      table = recording ? [:] : (config.modes["main"] ?? [:]).filter { $0.value.first?.hasPrefix("pause") == true }
    }
    if !paused, mode != "main" {
      // The key that opened a mode also closes it. Command-comma shows its shortcuts.
      for (key, commands) in config.modes["main"] ?? [:] where commands == ["mode \(mode)"] && table[key] == nil {
        table[key] = ["mode main"]
      }
      if table["cmd-comma"] == nil { table["cmd-comma"] = ["mode main", "settings Keybindings"] }
    }
    if !config.searches { table = table.filter { $0.value != ["search"] } }  // leave the key to other apps
    let refused = hotkeys.set(
      table.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { key, commands in
        // Leave the Carbon callback first, since "mode" re-registers every hotkey.
        (key, { DispatchQueue.main.async { commands.forEach { self.run($0, reply: self.showFailure) } } })
      },
      held: Set(table.filter { !$0.value.isEmpty && $0.value.allSatisfy { $0.hasPrefix("resize") } }.keys))
    problems.removeAll { $0.hasPrefix("could not register") }
    if !refused.isEmpty { problems.append("could not register: \(refused.joined(separator: ", "))") }
    onChange()
  }

  func note(_ problem: String) {
    if !problems.contains(problem) { problems.append(problem) }
    onChange()
  }

  func resolve(_ about: String) {
    problems.removeAll { $0.contains(about) }
    onChange()
  }
}
