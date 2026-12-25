import AppKit
import TileCore

/// What Rejig can be told to do: the hotkeys, the menu and the control socket all end in `run`.
extension Manager {
  /// Our windows by CGWindowID, the number `--window-id` and screen capture use.
  /// Each window is asked its number; should macOS stop telling, they are matched by owning app and
  /// frame, and then two windows of one app at exactly the same frame can't be told apart.
  func windowNumbers() -> [CGWindowID: Int] {
    windowNumbers(ServerWindow.list(), Win.details(prompt).compactMapValues(\.frame))
  }

  /// The windows whose apps answer in good time.
  var prompt: [Int: Win] { wins.filter { !silent.contains($0.value.pid) } }

  /// The same from a list already in hand, and the frames the windows gave just now.
  func windowNumbers(_ list: [ServerWindow], _ asked: [Int: CGRect]) -> [CGWindowID: Int] {
    var out: [CGWindowID: Int] = [:]
    let there = Set(list.map(\.number))
    // most say their number outright; the rest are found by where they are
    for (id, w) in wins { if let n = w.number, there.contains(n) { out[n] = id } }
    let told = Set(out.values)
    // slow apps' windows count at the frame last heard
    var frames = asked
    for w in cache.values.joined() where frames[w.id] == nil { frames[w.id] = w.frame }
    for id in told { frames[id] = nil }
    var waiting: [pid_t: [Int: CGRect]] = [:]
    for (id, f) in frames { if let pid = wins[id]?.pid { waiting[pid, default: [:]][id] = f } }
    // one on its way is somewhere else by the time it is looked for: known by the number it had
    for (id, w) in wins where motion.target(w) != nil && !told.contains(id) {
      guard let n = numbers[id] else { continue }
      out[n] = id
      waiting[w.pid]?[id] = nil
    }
    // those showing first: an app can have another at the very same frame, hidden or on another desktop
    for w in list.filter(\.onScreen) + list.filter({ !$0.onScreen }) where w.layer == 0 && out[w.number] == nil {
      guard let id = waiting[w.pid]?.first(where: { $0.value.near(w.frame, 2) })?.key else { continue }
      out[w.number] = id
      waiting[w.pid]?[id] = nil
    }
    return out
  }

  /// The window with this number. One met before is only checked, not looked for among all of them.
  func window(_ number: CGWindowID) -> Int? {
    if let id = wins.first(where: { $0.value.number == number })?.key, let w = wins[id], !silent.contains(w.pid) { return id }
    if let id = numbers.first(where: { $0.value == number })?.key, let w = wins[id], !silent.contains(w.pid),
      let there = ServerWindow.list(.optionIncludingWindow, number).first, there.pid == w.pid,
      motion.target(w) != nil || w.frame?.near(there.frame, 2) == true
    {
      return id
    }
    return windowNumbers()[number]
  }

  /// When the frontmost thing is a panel Rejig doesn't track (a launcher, a HUD), commands
  /// should hit the window under it: the first known window in front-to-back order.
  func frontmostKnown(besides pid: pid_t? = nil) -> Int? {
    let list = ServerWindow.list()
    let known = windowNumbers(list, Win.details(prompt).compactMapValues(\.frame))
    return list.lazy.filter { $0.layer == 0 && $0.onScreen && $0.pid != pid }.compactMap { known[$0.number] }.first
  }

  /// Works out a window's number, if it has none yet.
  func learnNumber(_ id: Int) {
    if numbers[id] == nil { numbers[id] = wins[id]?.number }
    if numbers[id] == nil { for (n, id) in windowNumbers() { numbers[id] = n } }
  }

  /// A window as events name it.
  func describe(_ id: Int) -> [String: Any] {
    learnNumber(id)
    let w = wins[id]
    let title: String? = w.flatMap { silent.contains($0.pid) ? nil : $0.get(kAXTitleAttribute) }
    return [
      "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w?.pid ?? 0), "app": names[id] ?? "",
      "title": title ?? "",
    ]
  }

  func json(_ value: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
  }

  /// Windows on desktops that are not showing are beyond Accessibility, so Rejig may never have
  /// met them (after a restart, say): from the window server, with what it knows.
  func unmet(_ list: [ServerWindow], besides met: Set<CGWindowID>) -> [ServerWindow] {
    let regular = Set(
      NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    return list.filter {
      $0.ordinary && $0.alpha != 0 && $0.pid != getpid() && regular.contains($0.pid) && !met.contains($0.number)
    }
  }

  /// Focuses a window wherever it is: minimized, or on a desktop that is not showing, which is gone to first.
  /// `then` hears nil, or why it could not be.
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
      // Accessibility lists a desktop's windows only while it shows: look now that it does
      self.everything = true
      self.reconcile()
      show(id ?? number.flatMap(self.window))
    }
    if !went {
      shortcutMissing(n)
      then("the Switch to Desktop \(n) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control")
    }
  }

  /// Takes window `id` to desktop `n`; `then` hears nil, or why it did not get there.
  func carry(_ id: Int, to n: Int, then: @escaping (String?) -> Void) {
    guard let w = wins[id], let f = bound(w) else { return then("no such window") }
    let here = NSScreen.holding(f)
    if let here, spaces.shown[here] == n { return then(nil) }  // already there
    if let there = spaces.shown.first(where: { $0.value == n })?.key {
      // showing on another display: no Space has to change, the window is just put there
      let u = usable(there)
      let size = CGSize(width: min(f.width, u.width), height: min(f.height, u.height))
      motion.place(w, CGRect(x: u.midX - size.width / 2, y: u.midY - size.height / 2, width: size.width, height: size.height))
      desktop[id] = n
      everything = true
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
    motion.place(w, f)  // still, or the title bar has moved on by the time it is reached for
    activate(id)  // its title bar has to be on top to be held
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
      let started = self.spaces.carry(w.frame ?? f, to: n) { moved in
        if moved {
          self.desktop[id] = n
          self.motion.place(w, f)  // the carry dragged it a little: back to the frame it had
        }
        then(moved ? nil : "the window did not go to workspace \(n)")
      }
      if !started { then("another window is being moved") }
    }
  }

  /// Where the user was, for commands that travel and must leave no trace. Calling
  /// the result goes back there; `then` hears nil, or where it ended up instead.
  func bookmark() -> (@escaping (String?) -> Void) -> Void {
    let screen = lastScreen ?? NSScreen.screens.first
    let (n, focus, pointer) = (screen.flatMap { spaces.shown[$0] }, focusedID(), CGEvent(source: nil)?.location)
    let (current, previous) = (spaces.current, spaces.previous)
    return { then in
      let settle = {
        if let focus { self.activate(focus) }
        if let pointer { CGWarpMouseCursorPosition(pointer) }
        (self.spaces.current, self.spaces.previous) = (current, previous)  // back-and-forth is the user's
        let at = screen.flatMap { self.spaces.shown[$0] }
        then(n == nil || at == n ? nil : "ended on workspace \(at.map(String.init) ?? "?") instead of \(n!)")
      }
      guard let n, screen.flatMap({ self.spaces.shown[$0] }) != n else { return settle() }
      // macOS drops a desktop shortcut pressed while the last slide is still settling: wait, and try twice
      func go(_ tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          let sent = self.spaces.switchTo(n) { arrived in arrived || tries == 0 ? settle() : go(tries - 1) }
          if !sent { settle() }
        }
      }
      go(1)
    }
  }

  /// Commands about no window in particular, or that find their own.
  static let windowless: Set = [
    "mode", "settings", "search", "marks", "enable-desktop-shortcuts", "reload-config", "tiling", "workspace",
    "workspace-back-and-forth", "fetch", "release", "unignore", "agent-screen", "style", "list-windows", "list-workspaces",
    "move-workspace-to-monitor", "reveal", "attend", "pause", "status", "diagnostics", "open",
  ]

  /// Commands with nothing to do without a window; those not here say so in words of their own.
  static let needsWindow: Set = ["split", "minimize", "resize", "move", "move-to-display", "stack", "snap", "fullscreen"]

  /// Nothing lies further that way, or there is nothing to undo: plain to see, so a key says nothing of it.
  static let nothingThere = "nothing that way"
  /// A command for tiles, on a window that is not one.
  static let floats = "this window is not in the layout"
  static let mute = "the window's app is not answering"

  /// What a key, a menu or the search panel ran, and did not do, said on screen: nobody reads their answer.
  func tell(_ ok: Bool, _ why: String) {
    // a desktop key pressed before the last had arrived is not a failure to speak of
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

  /// Runs one command, e.g. "focus left" or "resize smart -50".
  /// `reply` hears how it went, once it is over: false comes with the reason,
  /// true with any output. Flags: `--window-id <CGWindowID>` acts on that window
  /// instead of the focused one.
  func run(_ command: String, caller: pid_t = 0, reply: @escaping (Bool, String) -> Void = { _, _ in }) {
    let a: [String], flags: [String: String]
    do { (a, flags) = try Grammar.read(command) } catch { return reply(false, (error as? Grammar.Refusal)?.why ?? "\(error)") }
    // before the lock is looked at: something finishing while you are away is the point of it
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
    // asked of the front app only by the commands that act on its window: switching desktop must not wait on it
    let named = flags["--window-id"] != nil || flags["--rex-session"] != nil
    var id = named || Manager.windowless.contains(a.first ?? "") ? nil : focusedID() ?? frontmostKnown()
    if let wanted = flags["--window-id"] {
      id = UInt32(wanted).flatMap(window)
      // not one we know: its app may have just opened it, or not answered when last asked. Ask now.
      if id == nil, let number = UInt32(wanted),
        let owner = ServerWindow.list(.optionIncludingWindow, number).first?.pid
      {
        // ponytail: waits on the main thread, up to 3 s for a slow app; only for a window named on purpose
        let answer = Manager.ask(owner, patience: 3)
        if answer.error != .cannotComplete, let app = NSRunningApplication(processIdentifier: owner) {
          learn(answer.windows, app)
          schedule()
        }
        id = window(number)
      }
      // `fetch` and `reveal` look again once they are on the window's workspace
      if id == nil, !["fetch", "reveal"].contains(a.first) { return reply(false, "no such window: \(wanted)") }
    }
    if let label = flags["--rex-session"], flags["--window-id"] == nil {
      id = rexWindow(label, fresh: true)
      if id == nil { return reply(false, "no Rex window showing session \(label) that Rejig has seen") }
    }
    let tree = id.flatMap { id in active.first { $0.tree.enabled && $0.tree.contains(id) }?.tree }
    if id == nil, let first = a.first, Manager.needsWindow.contains(first) { return reply(false, "no window to act on") }
    // answered at the end unless a case takes it (nil) to answer later
    var result: (Bool, String)? = (true, "")
    defer { if let result { reply(result.0, result.1) } }

    switch a.first {
    case "mode":
      // a mode with no keys would leave none to come back with
      guard a.count > 1, a[1] == "main" || config.modes[a[1]] != nil else {
        result = (false, "no such mode: \(a.dropFirst().joined(separator: " "))")
        break
      }
      mode = a[1]
      bind()
    case "settings":
      openSettings(a.count > 1 ? a[1] : "General")
    case "search" where !config.searchPanel:
      // left to the launcher, which finds windows and runs our commands itself
      if config.searches { Hotkeys.press(config.launcher) } else { result = (false, "the search panel is off, and there is no launcher to open: \(config.launcher)") }
    case "search":
      openSearch(a.dropFirst().joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " "))
    case "marks":
      // for testing: where each tiled window's mark is drawn right now, by window number
      let fresh = Dictionary(windowNumbers().map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
      result = (
        true,
        json(
          rects.compactMap { id, r -> [String: Any]? in
            guard let n = fresh[id] ?? numbers[id] else { return nil }
            let m = wins[id].flatMap(motion.at) ?? markAt[id] ?? r
            return ["id": Int(n), "x": m.minX, "y": m.minY, "w": m.width, "h": m.height]
          }
            // and what is known of every window, for when the two disagree
            + wins.keys.sorted().map { id in
              [
                "known": id, "pid": Int(wins[id]!.pid), "number": numbers[id].map { Int($0) as Any } ?? NSNull(),
                "laidOut": rects[id] != nil, "trees": trees.values.filter { $0.contains(id) }.count,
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
      // off: this workspace is plain macOS until toggled back; windows stay where they are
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
        // the marks belong to the desktop being left: off before the slide, not after it
        rects = [:]
        seen = [:]
        drawBorders()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { self.schedule() }  // back, if nothing changed after all
      } else {
        shortcutMissing(to)
        result = (false, "the Switch to Desktop \(to) shortcut is off: it is in System Settings, Keyboard Shortcuts, Mission Control")
      }
      onChange()
    case "split":
      // the focused window gives up half its tile to whatever is opened or picked next
      guard let id, let tree else {
        result = (false, Manager.floats)
        break
      }
      cancelSplit()
      let at = Date()
      armed = (id, tree, a.last == "down" ? .v : .h, at)
      // room is made at once: the empty half shows how the split will sit, and Escape gives it back
      tree.split(id, with: Manager.hole, a.last == "down" ? .v : .h)
      relayout()
      DispatchQueue.main.asyncAfter(deadline: .now() + 30) { if self.armed?.at == at { self.cancelSplit() } }
      if let onSplit { onSplit() } else { Hotkeys.press(config.launcher) }
    case "move-node-to-workspace":
      // --stay: the window goes, the user's workspace, focus and pointer come back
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
      // to what needs you: a terminal blocked or finished, or a script that said so with `notify`
      result = nil
      attend(n) { reply($0 == nil, $0 ?? "") }
    case "reveal":
      // to a window wherever it is, as the search panel goes to one: what `items` gives for each window
      let number = flags["--window-id"].flatMap { UInt32($0) }
      guard id != nil || number.map({ !ServerWindow.list(.optionIncludingWindow, $0).isEmpty }) == true else {
        result = (false, number.map { "no such window: \($0)" } ?? "usage: reveal --window-id ID")
        break
      }
      result = nil
      reveal(id, number: number ?? id.flatMap { numbers[$0] }) { reply($0 == nil, $0 ?? "") }
    case "fetch":
      // a window on a workspace that is not showing: go there, take it, come back with it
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
        // Accessibility only lists windows on showing Spaces: look again now that it is one
        self.everything = true
        self.reconcile()
        guard let id = self.windowNumbers()[wanted] else {
          return back { _ in reply(false, "no window \(wanted) on workspace \(from)") }
        }
        if !self.userTile.contains(id) { self.userFloat.insert(id) }  // it arrives as it is, not into the layout
        self.carry(id, to: home) { error in back { reply(error ?? $0 == nil, error ?? $0 ?? "") } }
      }
      result = went ? nil : (false, "the Switch to Desktop \(from) shortcut is off")
    case "hold", "ignore":
      // an agent takes a window: we never tile, resize or focus it until it is released.
      // `--by reel` names the holder, for the menu; `--workspace N` also sends it there, the user staying put
      guard let id else {
        result = (false, "no window to hold")
        break
      }
      var name = [CChar](repeating: 0, count: 256)
      let process = caller > 0 && proc_name(caller, &name, 256) > 0 ? String(cString: name) : "a script"
      // while the agent screen is being tiled, for a demo or a film, a window already there stays in its layout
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
      waiting.removeValue(forKey: id)?.terminate()  // held for a Rex session until now
      holdTurn += 1
      let mine = holdTurn
      holds[id] = mine
      ignored[id] = flags["--by"] ?? flags["--rex-session"].map { "Rex session \($0)" } ?? process
      // the hold ends with whoever asked for it: a process, or a Rex session
      let letGo = { [unowned self] in
        guard self.holds[id] == mine else { return }  // released since, and perhaps taken by another
        self.free(id)
        self.everything = true
        self.schedule()
        self.onChange()
        self.onEvent("held-changed", ["held": self.ignored.count])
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
        // `rex wait` returns when the session ends
        let wait = Process()
        wait.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
        wait.arguments = ["-lc", "rex wait '\(label.replacingOccurrences(of: "'", with: "'\\''"))'"]
        wait.terminationHandler = { p in if p.terminationStatus == 0 { DispatchQueue.main.async(execute: letGo) } }
        if (try? wait.run()) != nil { waiting[id] = wait }  // ending one that never ran is a crash
      }
      everything = true
      schedule()
      onChange()
      onEvent("held-changed", ["held": ignored.count])
      if flags["--agent-screen"] != nil {
        // onto the display with no monitor: no desktop slides, and release puts it back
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
            // the screen list catches up a moment after the display is made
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
      if named, let id { free(id) } else { ignored.keys.forEach(free) }
      everything = true
      schedule()
      onChange()
      onEvent("held-changed", ["held": ignored.count])
    case "agent-screen":
      // makes it if need be and says where it is; "show" opens the viewer; "off" brings everything back and removes it
      switch a.last {
      case "off":
        parked.keys.forEach(free)
        agentTiling = false
        agentScreen.remove()
        onChange()
      case "tile":
        // windows there are laid out like on any display: for showing Rejig at work where nobody is working
        guard agentScreen.create() else {
          result = (false, "macOS would not make the agent screen")
          break
        }
        agentTiling = true
        everything = true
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
      // "highlight", "shadow" or "plain", until the config is next read: for trying one, or for a film
      guard let style = a.last, ["highlight", "shadow", "plain"].contains(style) else {
        result = (false, "usage: style highlight|shadow|plain")
        break
      }
      config.style = style
      relayout()
    case "list-windows":
      let details = Win.details(prompt), list = ServerWindow.list()
      let numbers = Dictionary(
        windowNumbers(list, details.compactMapValues(\.frame)).map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
      let visible = Set(cache.values.joined().map(\.id))
      let front = focusedID()
      spaces.refresh()
      let known = wins.keys.sorted().filter { numbers[$0] != nil || !silent.contains(wins[$0]!.pid) }.map { id -> [String: Any] in
        let w = wins[id]!
        // where it is bound, if on its way: a script that asks right after a move means that
        let f = motion.target(w) ?? (silent.contains(w.pid) ? cache[w.pid]?.first { $0.id == id }?.frame : details[id]?.frame)
        return [
          "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? "",
          "title": details[id]?.title ?? "",
          "workspace": (numbers[id].flatMap { spaces.desktop(of: $0) } ?? desktop[id]).map { $0 as Any } ?? NSNull(),
          "display": f.flatMap(NSScreen.holding).map { $0.localizedName as Any } ?? NSNull(), "visible": visible.contains(id),
          "frame": f.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] as Any } ?? NSNull(),
          "state": ignored[id] != nil ? "held" : trees.values.contains { $0.contains(id) } ? "tiled" : "floating",
          "heldBy": ignored[id].map { $0 as Any } ?? NSNull(),
          "focused": id == front,
        ]
      }
      let unseen = unmet(list, besides: Set(numbers.values)).map { w -> [String: Any] in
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
      // an exact frame, in screen points from the main display's top-left; the window floats to take it
      let v = flags["--frame"]!.split(separator: ",").compactMap { Double($0) }
      guard let id, let w = wins[id], v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else {
        result = (false, "usage: move --frame x,y,w,h [--window-id ID]")
        break
      }
      let r = CGRect(x: v[0], y: v[1], width: v[2], height: v[3])
      userTile.remove(id)
      userFloat.insert(id)
      trees.values.forEach { $0.remove(id) }
      // a window still opening, or a display only just connected, can ignore the first write: try a few times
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
      // macOS has no public way to move a Space between displays, and Mission Control
      // lifts a desktop for a synthetic drag but won't take the drop on another
      // display (tried on 27.2): the tiled windows go instead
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
      // back and forth between the last two used of those showing
      if let to = recent.first(where: { $0 != id && seen[$0] != nil }) { activate(to) } else { result = (false, "no other window used here yet") }
    case "focus":
      // tiled and floating windows alike: whichever lies nearest that way
      if let dir, let id, let from = seen[id] {
        // this display first: a window on another display is never "nearer" than one here. Past the edge,
        // the display on that side, at the window last used there
        let screens = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
        func on(_ area: CGRect?) -> [Int: CGRect] {
          seen.filter { area?.contains($0.value.centre) ?? true }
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
          // nothing that way. A window lying over or under this one has no direction to it: step through those
          let over = seen.filter { $0.key != id && $0.value.intersects(from) }.keys.sorted()
          if let to = over.first(where: { $0 > id }) ?? over.first { activate(to) } else { result = (false, Manager.nothingThere) }
        }
      } else if dir == nil, named, let id {
        activate(id)  // a window named on purpose, and no direction: that window
      } else if let to = currentTree()?.focused ?? seen.keys.min() {
        // nothing focused here (the front app's windows are on another desktop): take any window
        activate(to)
      } else {
        result = (false, "no window to focus")
      }
    case "snap":
      // The named places. A tiled window leaves the layout to take one.
      guard let id, let w = wins[id], let f = bound(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      if a.last == "restore" {
        snappedTo[id] = nil
        if let was = before.removeValue(forKey: id) { glide(w, from: f, to: was) } else { result = (false, "this window has no earlier size to go back to") }
        break
      }
      let area = usable(screen)
      func at(_ name: String) -> CGRect? { TileCore.place(name, in: area, inner: gaps(screen).inner, size: f.size) }
      var name = a.last ?? ""
      // maximize is a zoom: pressed again on a window that fills the screen, it goes back
      if name == "maximize", let was = before[id], let full = at("maximize"),
        full.sized(f, 20)
      {
        snappedTo[id] = nil
        before[id] = nil
        glide(w, from: f, to: was)
        break
      }
      // pressed again where the window already is, a half goes on to two thirds, then a third, then round
      if config.cycle, name == "left-half" || name == "right-half" {
        let sizes = [name, name.replacingOccurrences(of: "half", with: "two-thirds"), name.replacingOccurrences(of: "half", with: "third")]
        let here = sizes.firstIndex { at($0).map { abs($0.minX - f.minX) < 20 && $0.sized(f, 20) } ?? false }
        if let here { name = sizes[(here + 1) % sizes.count] }
      }
      // one dimension only: the full height or width, where it stands
      let to =
        name == "maximize-height" ? CGRect(x: f.minX, y: area.minY, width: f.width, height: area.height)
        : name == "maximize-width" ? CGRect(x: area.minX, y: f.minY, width: area.width, height: f.height)
        : at(name)
      guard let r = to else {
        result = (false, "no such place: \(name)")
        break
      }
      if before[id] == nil { before[id] = f }
      snappedTo[id] = r
      if tree != nil {
        userTile.remove(id)
        userFloat.insert(id)
        schedule()
      }
      glide(w, from: f, to: r)
    case "minimize":
      // Command-M by way of the CLI; the window comes back from the Dock as usual
      guard let id, let w = wins[id] else { break }
      if AXUIElementSetAttributeValue(w.el, kAXMinimizedAttribute as CFString, kCFBooleanTrue) != .success {
        result = (false, "this window can't be minimized")
      }
    case "resize" where tree == nil:
      // a floating window grows or shrinks about its centre, within its display
      guard let id, let w = wins[id], let f = bound(w), let n, let screen = NSScreen.holding(f) else {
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
      // next or prev, left to right and round again
      guard let id, let w = wins[id], let f = bound(w) else {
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
        r = rects[id] ?? f
      } else {
        // the same place on the other display, in proportion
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
      // windows sharing a spot, whether an accordion or several snapped to one place: next or prev of them
      guard let id else { break }
      let pile = pile(id)
      if pile.count > 1, let i = pile.firstIndex(of: id) {
        activate(pile[(i + (a.last == "prev" ? pile.count - 1 : 1)) % pile.count])
      } else {
        result = (false, "no other window on this spot")
      }
    case "move" where tree == nil:
      // a floating window steps through halves and quarters, then on to the next display
      guard let dir, let id, let w = wins[id], let f = bound(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      let others = Dictionary(uniqueKeysWithValues: NSScreen.screens.indices.map { ($0, NSScreen.screens[$0].axFrame) })
      let next = nearest(from: screen.axFrame, dir, in: others).map { usable(NSScreen.screens[$0]) }
      if before[id] == nil { before[id] = f }
      // toward a floating window lying right beside it: the two trade places, as tiles would
      // ponytail: any window on that spot, not the frontmost of several piled there
      let beside = seen.keys.filter { $0 != id && rects[$0] == nil && !silent.contains(wins[$0]?.pid ?? 0) }
      let floats = Dictionary(uniqueKeysWithValues: beside.compactMap { k in wins[k].flatMap(bound).map { (k, $0) } })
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
      // a floating window fills its display; again puts it back
      guard let id, let w = wins[id], let f = bound(w), let screen = NSScreen.holding(f) else {
        result = (false, Manager.mute)
        break
      }
      let full = usable(screen)
      if f.sized(full, 20), let was = before[id] {
        glide(w, from: f, to: was)
      } else {
        before[id] = f
        glide(w, from: f, to: full)
      }
    case "layout" where a.contains("floating") || a.contains("tiling"):
      // one of the two sets it; both, and it is whichever it was not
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
        stubborn.remove(id)
        userTile.insert(id)
      }
      schedule()
    default:
      let tiled = ["move", "join-with", "resize", "layout", "fullscreen", "flatten-workspace-tree", "balance", "close-all-windows-but-current"]
      guard let id, let tree else {
        result = (false, tiled.contains(a.first ?? "") ? Manager.floats : "\(a.first ?? "") can't be run from here")
        break
      }
      roomy = [:]  // the layout is being changed by hand: a window that won't fit is given room afresh
      switch a.first {
      case "move":
        guard let dir else { break }
        // at the edge of the workspace it stays: another display is a key of its own (move-to-display),
        // not what the same key does once a tile runs out of room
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
        // presses each window's own close button, so apps still ask about unsaved work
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

  /// Moves a floating window to `to`, its mark with it, the way tiles go to theirs.
  func glide(_ w: Win, from: CGRect, to: CGRect) {
    guard gliding else {
      motion.place(w, to)
      return drawBorders()
    }
    motion.go(w, from: from, to: to, length: 0.34 * config.stretch) { got in
      if let id = self.ids[w] { self.landed(id, to, got) }  // it may have been tiled meanwhile, at the very same frame
      self.drawBorders()
    }
    drawBorders()
  }

  /// Where a window is, or is on its way to: the next key counts from there.
  func bound(_ w: Win) -> CGRect? { motion.target(w) ?? w.frame }

  /// Below the menu bar and clear of the Dock; and of Stage Manager's strip, when asked and it is showing.
  func workArea(_ screen: NSScreen) -> CGRect {
    let r = screen.axVisibleFrame, strip = config.stageStrip
    guard strip > 0, windowManager?.bool(forKey: "GloballyEnabled") == true, windowManager?.bool(forKey: "AutoHide") != true
    else { return r }
    // the strip is on the left, or on the right when the Dock has the left
    let dockLeft = screen.visibleFrame.minX > screen.frame.minX
    return CGRect(x: r.minX + (dockLeft ? 0 : strip), y: r.minY, width: r.width - strip, height: r.height)
  }

  func gaps(_ screen: NSScreen) -> Gaps { config.gaps(on: screen.localizedName) }
  func gaps(of tree: Tree) -> Gaps { active.first { $0.tree === tree }.map { gaps($0.screen) } ?? config.gaps }

  /// A display's area for windows: below the menu bar, clear of the Dock, inside the outer gaps.
  func usable(_ screen: NSScreen) -> CGRect {
    let g = gaps(screen), r = workArea(screen)
    return CGRect(
      x: r.minX + g.left, y: r.minY + g.top, width: r.width - g.left - g.right, height: r.height - g.top - g.bottom)
  }

  /// The windows sharing a spot with `id`, in a steady order: its accordion, else those piled on its frame.
  func pile(_ id: Int) -> [Int] {
    if let p = trees.values.lazy.map({ $0.pile(id) }).first(where: { $0.count > 1 }) { return p }
    guard let f = seen[id] else { return [] }
    return seen.filter { $0.value.near(f, 20) }.keys.sorted()
  }

  func shortcutMissing(_ n: Int) {
    NSSound.beep()
    // the setup turns on the first nine; the others are System Settings' own to switch on
    if n <= 9 { onShortcutMissing() }
  }

  /// The keyboard goes back to the window it was taken from, once one of ours that took it has closed.
  func giveBack() {
    guard NSApp.isActive else { return }  // someone has gone elsewhere already
    // looked at now: as the window closes macOS may bring an app forward itself
    let behind = frontmostKnown(besides: getpid()), before = lastApp
    let windowless = before.map { pid in !windowNumbers().values.contains { wins[$0]?.pid == pid } } == true
    DispatchQueue.main.async {
      // another of ours is still open
      guard !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
      if windowless, let before, NSRunningApplication(processIdentifier: before)?.isTerminated == false {
        // an app with no window open, as the Finder often is: its desktop has no number, being no window to go to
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
      // the key that pauses also ends it; but not while Settings listens for a new key, which may be that one
      table = recording ? [:] : (config.modes["main"] ?? [:]).filter { $0.value.first?.hasPrefix("pause") == true }
    }
    if !paused, mode != "main" {
      // the key that opened this mode closes it again, and Cmd-Comma opens its keys in Settings
      for (key, commands) in config.modes["main"] ?? [:] where commands == ["mode \(mode)"] && table[key] == nil {
        table[key] = ["mode main"]
      }
      if table["cmd-comma"] == nil { table["cmd-comma"] = ["mode main", "settings Keybindings"] }
    }
    if !config.searches { table = table.filter { $0.value != ["search"] } }  // nothing to open: the key is any app's
    let refused = hotkeys.set(
      table.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { key, commands in
        // hop off the Carbon callback first: a "mode" command re-registers every hotkey
        (key, { DispatchQueue.main.async { commands.forEach { self.run($0, reply: self.tell) } } })
      },
      // growing and shrinking go on for as long as the keys are held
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
