import AppKit
import TileCore

struct Call {
  let command: String
  let words: [String], flags: [String: String]
  let caller: pid_t
  let id: Int?
  let tree: Tree?  // nil if the window floats
  let reply: (Bool, String) -> Void

  var name: String { words.first ?? "" }
  var last: String { words.last ?? "" }
  var direction: Direction? { Direction(rawValue: last) }
  var number: Int? { Int(last) }
  /// Everything after the command's name.
  var text: String { words.dropFirst().joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " ") }
  var named: Bool { flags["--window-id"] != nil || flags["--rex-session"] != nil }

  func finish(_ error: String?) { reply(error == nil, error ?? "") }
}

enum Outcome {
  case done(String = "")
  case failed(String)
  case later  // the command calls `reply` itself
}

extension Manager {
  /// Commands that don't act on the focused window, or look it up themselves.
  static let windowless: Set = [
    "mode", "settings", "search", "marks", "enable-desktop-shortcuts", "reload-config", "tiling", "workspace",
    "workspace-back-and-forth", "fetch", "release", "unignore", "agent-screen", "style", "list-windows", "list-workspaces",
    "move-workspace-to-monitor", "reveal", "attend", "pause", "status", "diagnostics", "open",
  ]

  static let needsWindow: Set = ["split", "minimize", "resize", "move", "move-to-display", "stack", "snap", "fullscreen"]

  /// Not shown on screen, since it is obvious to the user.
  static let nothingThere = "nothing that way"
  static let notInLayout = "this window is not in the layout"
  static let notAnswering = "the window's app is not answering"

  func showFailure(_ ok: Bool, _ why: String) {
    // Happens when workspace keys are pressed in quick succession.
    guard !ok, !why.isEmpty, why != Manager.nothingThere, !why.hasSuffix("did not appear") else { return }
    let key = config.key("main", ["layout floating tiling"]).map { keys($0).joined() }
    Toast.show(why == Manager.notInLayout ? "This window is floating." + (key.map { " \($0) puts it in the layout." } ?? "") : why)
  }

  func status() -> [String: Any] {
    [
      "version": version, "accessibility": Access.granted, "paused": paused, "locked": locked, "mode": mode, "tiling": tilingHere,
      "workspace": (lastScreen ?? NSScreen.screens.first).flatMap { spaces.shown[$0] }.map { $0 as Any } ?? NSNull(), "problems": problems,
    ]
  }

  /// `reply` gets the output on success or the reason on failure.
  func run(_ command: String, caller: pid_t = 0, reply: @escaping (Bool, String) -> Void = { _, _ in }) {
    let words: [String], flags: [String: String]
    do { (words, flags) = try Grammar.read(command) } catch { return reply(false, (error as? Grammar.Refusal)?.why ?? "\(error)") }
    let name = words.first ?? ""
    // Allowed while locked: that's when you want to know that something finished.
    if name == "notify" {
      let (ok, out) = notify(words, flags, caller: caller)
      return reply(ok, out)
    }
    if locked, !["list-workspaces", "reload-config", "mode", "agent-screen", "pause", "status", "diagnostics"].contains(name) {
      return reply(false, "the screen is locked: windows can't be found or moved until it is unlocked")
    }
    if intercept(command) { return reply(true, "") }
    onRun(command)

    var id: Int?
    if let wanted = flags["--window-id"] {
      id = UInt32(wanted).flatMap(findWindow)
      if id == nil, !["fetch", "reveal"].contains(name) { return reply(false, "no such window: \(wanted)") }
    } else if let session = flags["--rex-session"] {
      id = rexWindow(session, fresh: true)
      if id == nil { return reply(false, "no Rex window showing session \(session) that Rejig has seen") }
    } else if !Manager.windowless.contains(name) {
      // Switching desktop shouldn't wait on the front app.
      id = missionControlOpen ? missionControlTarget?.id : focusedID() ?? frontmostKnown()
    }
    if id == nil, Manager.needsWindow.contains(name) { return reply(false, "no window to act on") }
    let tree = id.flatMap { id in active.first { $0.tree.enabled && $0.tree.contains(id) }?.tree }

    switch perform(Call(command: command, words: words, flags: flags, caller: caller, id: id, tree: tree, reply: reply)) {
    case .done(let output): reply(true, output)
    case .failed(let why): reply(false, why)
    case .later: break
    }
  }

  /// Asks the window's app if the number is unknown, since the window may be new. Blocks for up to 3 s if the
  /// app is slow.
  private func findWindow(_ number: CGWindowID) -> Int? {
    if let id = window(number) { return id }
    guard let owner = ServerWindow.list(.optionIncludingWindow, number).first?.pid else { return nil }
    let answer = Manager.ask(owner, patience: 3)
    if answer.error != .cannotComplete, let app = NSRunningApplication(processIdentifier: owner) {
      learn(answer.windows, app)
      schedule()
    }
    return window(number)
  }

  private func perform(_ call: Call) -> Outcome {
    switch call.name {
    case "focus" where call.last == "recent": return focusRecent(call)
    case "focus": return focusWindow(call)
    case "stack": return cycleStack(call)
    case "move" where call.flags["--frame"] != nil: return placeWindow(call)
    case "move" where call.tree == nil: return moveFloating(call)
    case "resize" where call.tree == nil: return resizeFloating(call)
    case "fullscreen" where call.tree == nil: return fillScreen(call)
    case "layout" where call.words.contains("floating") || call.words.contains("tiling"): return setFloating(call)
    case "snap": return snapWindow(call)
    case "minimize": return minimizeWindow(call)
    case "balance", "flatten-workspace-tree": return evenOut(call)
    case "move-to-display": return moveToDisplay(call)
    case "split": return splitWindow(call)

    case "workspace" where call.words[1] == "new": return addDesktop(call)
    case "workspace" where call.words[1] == "remove": return removeDesktop(call)
    case "workspace" where call.words[1] == "remove-empty": return removeEmptyDesktops(call)
    case "workspace" where call.words[1] == "undo": return undoDesktops(call)
    case "workspace" where call.words[1] == "name": return nameDesktop(call)
    case "move-node-to-workspace" where call.last == "new": return moveToNewDesktop(call)
    case "workspace", "workspace-back-and-forth": return goToWorkspace(call)
    case "move-node-to-workspace": return missionControlOpen ? sendInside(call) : sendToWorkspace(call)
    case "move-workspace-to-monitor": return moveWorkspaceToDisplay(call)
    case "reveal": return revealWindow(call)
    case "fetch": return fetchWindow(call)
    case "open":
      open(call.text, toggle: call.flags["--toggle"] != nil, then: call.finish)
      return .later
    case "attend":
      attend(call.number, then: call.finish)
      return .later

    case "hold", "ignore": return hold(call)
    case "release", "unignore": return release(call)
    case "agent-screen": return setAgentScreen(call)

    case "list-windows": return listWindows()
    case "list-workspaces": return listWorkspaces()
    case "marks": return listMarks()
    case "status": return .done(json(status()))
    case "diagnostics": return .done(diagnostics())

    case "tiling": return setTiling(call)
    case "mode": return setMode(call)
    case "style": return setStyle(call)
    case "settings": openSettings(call.words.count > 1 ? call.words[1] : "General")
    case "search": return search(call)
    case "pause": paused = call.last == "on" || call.last != "off" && !paused
    case "reload-config": reload()
    case "enable-desktop-shortcuts":
      spaces.enableShortcuts()
      onChange()
    default: return editLayout(call)
    }
    return .done()
  }

  private func setTiling(_ call: Call) -> Outcome {
    guard let here = currentTree() else { return .failed("no workspace to tile here") }
    here.enabled = call.last == "on" || call.last != "off" && !here.enabled
    schedule()
    onChange()
    return .done()
  }

  private func setMode(_ call: Call) -> Outcome {
    // A mode without keys would have no way out.
    if call.last == Config.missionControl {
      Task { @MainActor in missionControl.open() }  // its keys follow by themselves
      return .done()
    }
    guard call.words.count > 1, call.last == "main" || config.modes[call.last] != nil else {
      return .failed("no such mode: \(call.words.dropFirst().joined(separator: " "))")
    }
    mode = call.last
    bind()
    return .done()
  }

  private func setStyle(_ call: Call) -> Outcome {
    guard ["highlight", "shadow", "plain"].contains(call.last) else { return .failed("usage: style highlight|shadow|plain") }
    config.style = call.last
    relayout()
    return .done()
  }

  private func search(_ call: Call) -> Outcome {
    if config.searchPanel {
      openSearch(call.text)
    } else if config.searches {
      Hotkeys.press(config.launcher)
    } else {
      return .failed("the search panel is off, and there is no launcher to open: \(config.launcher)")
    }
    return .done()
  }

  func bind() {
    var table = config.modes[mode] ?? [:]
    if paused {
      // Only the pause key still works.
      table = recording ? [:] : (config.modes["main"] ?? [:]).filter { $0.value.first?.hasPrefix("pause") == true }
    }
    if !paused, mode != "main" {
      // The key that opened a mode also closes it.
      for (key, commands) in config.modes["main"] ?? [:] where commands == ["mode \(mode)"] && table[key] == nil {
        table[key] = ["mode main"]
      }
      if table["cmd-comma"] == nil { table["cmd-comma"] = ["mode main", "settings Keybindings"] }
    }
    if desktopKeysActive { table.merge(config.modes[Config.missionControl] ?? [:]) { $1 } }
    if !config.searches { table = table.filter { $0.value != ["search"] } }  // leave the key to other apps
    let refused = hotkeys.set(
      table.filter { !$0.value.isEmpty }.sorted { $0.key < $1.key }.map { key, commands in
        // Leave the Carbon callback first, since "mode" re-registers every hotkey.
        (key, { DispatchQueue.main.async { commands.forEach { self.run($0, reply: self.showFailure) } } })
      },
      held: Set(table.filter { !$0.value.isEmpty && $0.value.allSatisfy { $0.hasPrefix("resize") } }.keys))
    problems.removeAll { $0.hasPrefix("could not register") }
    if !refused.isEmpty { problems.append("could not register: \(refused.joined(separator: ", "))") }
    showKeyHints()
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
