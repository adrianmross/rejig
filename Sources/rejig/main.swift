import AppKit
import Sparkle

// `rejig focus left`: hand a command to the running app over its socket, like
// the `rex` CLI, and wait for the answer: output on stdout, or the reason on
// stderr and exit 1.
if CommandLine.arguments.count > 1 {
  let words = Array(CommandLine.arguments.dropFirst())
  // "rejig snap --help" explains the command; it must never run it
  let whole = words[0].split(separator: " ").map(String.init) + words.dropFirst()  // the first may be all of it, in quotes
  if whole.dropFirst().contains(where: { $0 == "--help" || $0 == "-h" }) {
    print(help(whole[0]))
    exit(0)
  }
  switch words[0] {
  case "--help", "-h", "help":
    print(words.count > 1 ? help(words[1]) : usage)
  case "--version", "-v", "version":
    print("rejig \(version)")
  case "api":
    let list = commands.map { ["usage": $0.usage, "does": $0.does] }
    print(String(data: try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted]), encoding: .utf8)!)
  case "hook":
    guard words.count == 2, words[1] == "zsh" else {
      fputs("usage: rejig hook zsh\n", stderr)
      exit(1)
    }
    print(zshHook)
  case "skill" where words.count > 2 || !["show", "install"].contains(words.last!) && words.count > 1:
    fputs("usage: rejig skill show|install\n", stderr)
    exit(1)
  case "skill" where words.last == "install":
    // where Claude Code looks for a user's skills
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/skills/rejig")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try skill.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    } catch {
      fputs("could not install the guide: \(error.localizedDescription)\n", stderr)
      exit(1)
    }
    print(dir.appendingPathComponent("SKILL.md").path)
  case "skill":
    print(skill)
  default:
    // a command is words with spaces between: one inside an argument ("--by 'my agent'") goes as a no-break space
    // but not in the first, which may be a whole command in quotes
    let rest = words.dropFirst().map { $0.replacingOccurrences(of: " ", with: "\u{A0}") }
    Socket.call(([words[0]] + rest).joined(separator: " "))
  }
  exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var summoned = false  // shown for its menu alone, being off in Settings
  private var opened = false  // the menu has opened since it was last asked to
  private var drawn = ""  // the readout as last drawn, so an unchanged one isn't redrawn
  private var boxed: CGFloat = 0  // the focused number's square: 0 none (the window floats), 1 filled (tiled)
  private var boxTo: CGFloat = 0
  private var boxTimer: Timer?
  private lazy var onboarding = Onboarding(manager.spaces, granted: { manager.start() }) { [unowned self] in
    self.refresh()
  }
  private let settings = Settings()
  private let search = SearchPanel()
  private lazy var spotlight = Spotlight(search)
  private var signal: DispatchSourceSignal?
  private let server = Server()
  private let rex = Rex()
  private let report = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Logs/rejig-diagnostics.txt")

  func applicationDidFinishLaunching(_: Notification) {
    let menu = NSMenu()
    menu.delegate = self
    item.menu = menu
    NSApp.mainMenu = standardKeys()
    manager.onChange = { [unowned self] in
      self.refresh()
      if self.updater.updater.automaticallyChecksForUpdates != manager.config.updates {
        self.updater.updater.automaticallyChecksForUpdates = manager.config.updates
      }
      self.spotlight.refresh()
      self.rex.listen(manager.config.rex)
    }
    updater.updater.automaticallyChecksForUpdates = manager.config.updates
    manager.onShortcutMissing = { [unowned self] in self.onboarding.show() }
    manager.onRun = { [unowned self] in self.onboarding.ran($0) }
    manager.onEvent = { [unowned self] event, info in
      if event.hasPrefix("window-") || event == "focus-changed" { self.spotlight.refresh() }
      guard self.server.heard else { return }
      var line = info()
      line["event"] = event
      self.server.emit(line)
    }
    manager.intercept = { [unowned self] in self.onboarding.take($0) }
    manager.agentScreen.onProblem = { manager.note($0) }
    manager.agentScreen.onShown = { manager.resolve("agent screen") }
    onboarding.openSettings = { [unowned self] in self.settings.show("Keybindings") }
    manager.openSearch = { [unowned self] in self.search.show($0) }
    manager.openSettings = { [unowned self] in self.settings.show($0) }
    Tips.start = { [unowned self] tip in
      self.settings.close()
      self.onboarding.start(tip)
    }
    Intents.items = { [unowned self] in self.search.items() }
    Intents.commands = { [unowned self] in self.search.commands() }
    RejigShortcuts.updateAppShortcutParameters()  // the phrase that names a command has to be told which there are
    refresh()
    spotlight.refresh()
    rex.listen(manager.config.rex)
    onboarding.check()
    // once the start is over: the panel's first drawing is slow, and would be seen in place of its way up
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [unowned self] in self.search.warm() }
    let failure = server.start { [unowned self] command, caller, reply in
      // "settings", or "settings Keybindings" to open on a tab; "welcome" replays
      // the first-run welcome; "onboarding" shows its setup step
      if let why = Grammar.fault(command) { return reply(false, why) }
      let words = command.split(separator: " ").map(String.init)
      switch words.first {
      case "welcome":
        // "welcome play" opens it at one step
        let steps: [String: Onboarding.Step] = ["setup": .setup, "keys": .keys, "play": .play, "done": .done, "deep": .deep]
        self.onboarding.show(words.count > 1 ? steps[words[1]] ?? .hello : .hello)
        if words.last == "presets" {  // the keys step, with its full list open
          self.onboarding.show(.keys)
          self.onboarding.allPresets = true
        }
      case "onboarding": self.onboarding.show()
      case "tip":
        // "tip snap" plays that tip; "tip" alone lists them
        guard words.count > 1 else { return reply(true, Tips.all.map(\.id).joined(separator: "\n")) }
        guard let tip = Tips.all.first(where: { $0.id == words[1] }) else { return reply(false, "no tip \(words[1])") }
        Tips.start(tip)
      case "practice":
        // a spare window to try things on; prints its window number. "--agent-screen" opens it there,
        // "--tile" puts it in the layout, "close" closes them all
        if words.last == "close" {
          self.onboarding.endPractice()
          break
        }
        func open(_ tries: Int) {
          let away = words.contains("--agent-screen")
          if away, manager.agentScreen.create(), manager.agentScreen.screen == nil, tries > 0 {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { open(tries - 1) }
          }
          guard let w = self.onboarding.addPractice(on: away ? manager.agentScreen.screen : nil) else {
            return reply(false, "no more practice windows: six are open")
          }
          let number = w.windowNumber
          let tile = {
            guard words.contains("--tile") else { return reply(true, "\(number)") }
            manager.run("layout floating tiling --window-id \(number)") { ok, out in reply(ok, ok ? "\(number)" : out) }
          }
          DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            // macOS opens an app's new window on the display in use, wherever it was asked for: moved after
            guard away, let area = manager.agentScreen.screen?.axFrame else { return tile() }
            // each a step further in, so no two share a frame, which is how windows are told apart
            let step = (Int(w.title.split(separator: " ").last ?? "1") ?? 1) * 40
            manager.run(
              "move --frame \(Int(area.minX) + 40 + step),\(Int(area.minY) + 40 + step),460,300 --window-id \(number)"
            ) { ok, out in
              // the window server's own record of the frame trails the move by a moment
              ok ? DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: tile) : reply(false, out)
            }
          }
        }
        return open(10)
      case "items":
        // what the search panel lists, for a launcher to list itself
        if manager.locked { return reply(false, "the screen is locked: windows can't be found until it is unlocked") }
        return reply(true, manager.json(self.search.items().compactMap(\.offer)))
      case "menu": self.openMenu()
      case "settings": self.settings.show(words.count > 1 ? words[1] : "General")
      default: return manager.run(command, caller: caller, reply: reply)
      }
      reply(true, "")
    }
    if let failure { manager.note("the command socket could not be opened: \(failure)") }

    // `kill -USR1` writes the same report the menu copies, for use from a terminal
    Darwin.signal(SIGUSR1, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    source.setEventHandler { [unowned self] in
      try? manager.diagnostics().write(to: self.report, atomically: true, encoding: .utf8)
    }
    source.resume()
    signal = source
  }

  /// One of ours chosen in Spotlight.
  func application(_: NSApplication, open files: [URL]) {
    guard let command = files.lazy.compactMap({ Spotlight.command($0) }).first else { return }
    // Spotlight brought Rejig forward to say so: the window that was in use gets the keyboard back,
    // and the command, which is about that window, runs once it has it
    if let id = manager.frontmostKnown() { manager.activate(id) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { manager.run(command, reply: manager.tell) }
  }

  /// Rejig chosen in a launcher, or opened from the Finder, while it runs: its menu, as from the menu bar.
  func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
    openMenu()
    return false
  }

  private func openMenu() {
    // being opened brought Rejig forward: the menu is about the window that was in use, which gets the keyboard back
    if NSApp.isActive, let id = manager.frontmostKnown() { manager.activate(id) }
    // by a timer: the menu is open for as long as this runs, and from a block of the main queue no other would run meanwhile
    // out of the menu bar, the item comes back for as long as its menu is open, and needs a moment to find its place
    summoned = !manager.config.menuBarShown
    opened = false
    refresh()
    Timer.scheduledTimer(withTimeInterval: summoned ? 0.4 : 0.15, repeats: false) { [unowned self] _ in
      item.button?.performClick(nil)
      guard summoned else { return }
      summoned = false
      refresh()
      // no room for it, or macOS keeps it out: never leave someone with no way in
      if !opened { settings.show() }
    }
  }

  /// A menu nobody sees: what gives Settings Command-W, and its fields copy and paste.
  private func standardKeys() -> NSMenu {
    let keys = NSMenu(), main = NSMenu(), holder = NSMenuItem()
    keys.addItem(withTitle: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w")
    keys.addItem(withTitle: "Cut", action: #selector(NSText.cut), keyEquivalent: "x")
    keys.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    keys.addItem(withTitle: "Paste", action: #selector(NSText.paste), keyEquivalent: "v")
    keys.addItem(withTitle: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")
    holder.submenu = keys
    main.addItem(holder)
    return main
  }

  func applicationWillTerminate(_: Notification) {
    manager.writeDown()
    spotlight.clear()
    rex.listen(false)
  }

  /// Draws the menu bar item, if it reads differently. `asking` off keeps what was last heard of the
  /// focused window: an animation's frames must not each wait on its app.
  private func refresh(asking: Bool = true) {
    let visible = manager.config.menuBarShown || summoned
    if item.isVisible != visible { item.isVisible = visible }
    guard visible else { return }
    // each display's workspace, left to right, the focused display starred: "3|2*|5"
    let spaces = manager.spaces
    // the agent screen has no monitor to be at: it is not in the readout
    let screens = NSScreen.screens.filter { $0.localizedName != AgentScreen.name }.sorted { $0.frame.minX < $1.frame.minX }
    let focused = manager.lastScreen ?? screens.first
    let c = manager.config
    // a switch, not nested ternaries: Swift 6.3 gives up type-checking those in reasonable time
    func shown(_ s: NSScreen) -> String { spaces.shown[s].map(String.init) ?? "?" }
    let numbers: String
    switch c.menuBar {
    case "icon":
      numbers = ""
    case "focused":
      numbers = focused.map(shown) ?? "?"
    default:
      let star = screens.count > 1
      numbers = screens.map { s -> String in shown(s) + (star && s == focused ? "*" : "") }.joined(separator: "|")
    }
    let mode = manager.paused ? "paused" : manager.mode == "main" ? "" : manager.mode == "service" ? serviceGlyph : manager.mode
    let state = [manager.calling, mode].filter { !$0.isEmpty }.joined(separator: " ")
    // the focused display's number is cut out of a filled square while its window is tiled, plain while it floats
    if c.menuBarTiled, !numbers.isEmpty {
      let to: CGFloat = asking ? (manager.focusedTiled == true ? 1 : 0) : boxTo
      if to != boxTo {
        boxTo = to
        animateBox()
      }
      let parts = numbers.split(separator: "|").map(String.init)
      let at = parts.firstIndex { $0.hasSuffix("*") } ?? 0
      let key = "\(c.menuBarIcon) \(numbers) \(state) \(boxed)"
      if key != drawn {
        drawn = key
        item.button?.title = ""
        item.button?.image = readout(
          parts.map { $0.replacingOccurrences(of: "*", with: "") }, focus: at, box: boxed, mark: c.menuBarIcon, tail: state)
        item.button?.imagePosition = .imageOnly
      }
      return
    }
    // a template glyph, so it follows the menu bar's colour like every other item
    // only when it reads differently: every change redraws the item, and a redraw mid-drag makes it stutter
    let (icon, title) = (c.menuBarIcon || numbers.isEmpty, [numbers, state].filter { !$0.isEmpty }.joined(separator: " "))
    // a space between the mark and the numbers, as between any menu bar icon and its text
    let shown = icon && !title.isEmpty ? " " + title : title
    let key = "\(icon) \(shown)"
    if key != drawn {
      drawn = key
      item.button?.title = shown
      item.button?.image = icon ? logoGlyph(18) : nil
      item.button?.imagePosition = .imageLeading
    }
  }

  /// Eases the box's fill in or out over a fifth of a second, redrawing the readout each frame.
  private func animateBox() {
    boxTimer?.invalidate()
    let from = boxed, start = Date()
    boxTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [unowned self] t in
      let p = min(1, Date().timeIntervalSince(start) / 0.2)
      let eased = 1 - pow(1 - p, 3)
      boxed = from + (boxTo - from) * eased
      if p >= 1 { t.invalidate() }
      refresh(asking: false)
    }
  }

  /// The readout as one template image: the mark if wanted, each display's number, the focused
  /// one cut out of a filled square that fades in as `box` goes to 1 (tiled), then the mode.
  private func readout(_ parts: [String], focus: Int, box: CGFloat, mark: Bool, tail: String) -> NSImage {
    let font = NSFont.menuBarFont(ofSize: 0)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
    let sep = parts.count > 1 ? "|" : ""
    let pad: CGFloat = 4
    let side: CGFloat = 16  // the fill: one square whatever the number, two digits included
    let widths = parts.enumerated().map { i, p in
      max((p as NSString).size(withAttributes: attrs).width + pad * 2, i == focus ? side + 2 : 0)
    }
    let sepW = (sep as NSString).size(withAttributes: attrs).width
    let tailW = tail.isEmpty ? 0 : (" " + tail as NSString).size(withAttributes: attrs).width
    let markW: CGFloat = mark ? 22 : 0
    let h: CGFloat = 22
    let w = markW + widths.reduce(0, +) + sepW * CGFloat(max(0, parts.count - 1)) + tailW
    let image = NSImage(size: NSSize(width: ceil(w), height: h), flipped: false) { _ in
      var x: CGFloat = 0
      if mark {
        logoGlyph(18).draw(in: CGRect(x: 0, y: 2, width: 18, height: 18))
        x = markW
      }
      for (i, part) in parts.enumerated() {
        let size = (part as NSString).size(withAttributes: attrs)
        let cell = CGRect(x: x, y: 0, width: widths[i], height: h)
        if i == focus {
          // a filled square, the number cut out of it, while the window is tiled; nothing while it floats
          let path = NSBezierPath(
            roundedRect: CGRect(x: cell.midX - side / 2, y: (h - side) / 2, width: side, height: side), xRadius: 4, yRadius: 4)
          NSColor.black.withAlphaComponent(box).setFill()
          path.fill()
          let at = CGPoint(x: cell.midX - size.width / 2, y: (h - size.height) / 2)
          NSGraphicsContext.current?.compositingOperation = .destinationOut
          (part as NSString).draw(at: at, withAttributes: attrs.merging([.foregroundColor: NSColor.black.withAlphaComponent(box)]) { $1 })
          NSGraphicsContext.current?.compositingOperation = .sourceOver
          (part as NSString).draw(at: at, withAttributes: attrs.merging([.foregroundColor: NSColor.black.withAlphaComponent(1 - box)]) { $1 })
        } else {
          (part as NSString).draw(at: CGPoint(x: cell.midX - size.width / 2, y: (h - size.height) / 2), withAttributes: attrs)
        }
        x += widths[i]
        if i < parts.count - 1 {
          (sep as NSString).draw(at: CGPoint(x: x, y: (h - size.height) / 2), withAttributes: attrs)
          x += sepW
        }
      }
      if !tail.isEmpty {
        let size = (" " + tail as NSString).size(withAttributes: attrs)
        (" " + tail as NSString).draw(at: CGPoint(x: x, y: (h - size.height) / 2), withAttributes: attrs)
      }
      return true
    }
    image.isTemplate = true
    image.accessibilityDescription = box > 0.5 ? "Rejig, focused window tiled" : "Rejig, focused window floating"
    return image
  }

  func menuWillOpen(_: NSMenu) { opened = true }

  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    // `key` is a binding in the config's spelling, e.g. "cmd-q" or "ctrl-alt-t"
    @discardableResult
    func add(_ title: String, _ action: Selector?, on: Bool = false, key: String? = nil, to menu: NSMenu = menu) -> NSMenuItem {
      let i = menu.addItem(withTitle: title, action: action, keyEquivalent: "")
      i.target = self
      i.state = on ? .on : .off
      let parts = (key ?? "").split(separator: "-").map(String.init)
      let named = [
        "comma": ",", "tab": "\t", "enter": "\r", "backspace": "\u{8}", "left": "\u{F702}", "right": "\u{F703}",
        "up": "\u{F700}", "down": "\u{F701}",
      ]
      guard let last = parts.last, let char = named[last] ?? (last.count == 1 ? last : nil) else { return i }
      i.keyEquivalent = char
      i.keyEquivalentModifierMask = NSEvent.ModifierFlags(
        parts.dropLast().compactMap { ["cmd": .command, "alt": .option, "ctrl": .control, "shift": .shift][$0] })
      return i
    }
    let info = Bundle.main.infoDictionary
    add("Rejig – v\(info?["CFBundleShortVersionString"] ?? "?") (\(info?["CFBundleVersion"] ?? "?"))", nil)
    let main = manager.config.modes["main"] ?? [:]
    if !Access.granted || !onboarding.missing.isEmpty { add("Finish Setup…", #selector(setUp)) }
    for problem in manager.problems { add(problem, nil) }
    menu.addItem(.separator())
    for (i, n) in manager.notices.all.enumerated() {
      let it = add(
        n.detail.isEmpty ? n.title : "\(n.title): \(n.detail)", #selector(runItem),
        key: i == 0 ? main.first { $0.value == ["attend"] }?.key : nil)
      it.show(placeIcon(["attend"]))
      it.representedObject = "attend \(n.number)"
    }
    if !manager.notices.isEmpty { menu.addItem(.separator()) }
    if manager.config.searches { add("Search…", #selector(openSearch), key: main.first { $0.value == ["search"] }?.key) }
    add(
      "Tile This Workspace", #selector(tiling), on: manager.tilingHere,
      key: main.first { $0.value == ["tiling toggle"] }?.key)
    if let tiled = manager.focusedTiled {
      add("\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "This window") is \(tiled ? "tiled" : "floating")", nil)
      add(
        tiled ? "Float This Window" : "Tile This Window", #selector(floating),
        key: main.first { $0.value == ["layout floating tiling"] }?.key)
    }
    // a submenu of commands, each with a picture of what it does and its key; a nil is a dividing line
    func submenu(_ name: String, _ list: [String?], keys table: [String: [String]], note: String? = nil) {
      let sub = NSMenu()
      if let note { add(note, nil, to: sub) }
      for command in list {
        guard let command else {
          sub.addItem(.separator())
          continue
        }
        let i = add(title([command]), #selector(runItem), key: table.first { $0.value.first == command }?.key, to: sub)
        i.show(placeIcon([command]))
        i.representedObject = command
      }
      add(name, nil).submenu = sub
    }
    if let tiled = manager.focusedTiled {
      submenu(
        "Snap This Window",
        [
          "snap left-half", "snap right-half", "snap top-half", "snap bottom-half", nil, "snap top-left",
          "snap top-right", "snap bottom-left", "snap bottom-right", nil, "snap left-third", "snap center-third",
          "snap right-third", "snap left-two-thirds", "snap right-two-thirds", nil, "snap maximize",
          "snap almost-maximize", "snap maximize-height", "snap center", "snap restore", nil, "move-to-display next",
          "move-to-display prev",
        ], keys: main)
      if tiled {
        submenu(
          "Move in Layout",
          [
            "move left", "move right", "move up", "move down", nil, "split right", "split down", nil,
            "layout tiles horizontal vertical", "layout accordion horizontal vertical", nil, "resize smart +50",
            "resize smart -50", "fullscreen",
          ], keys: main)
        // joining is a key pressed in service mode: say how to get there
        let service = main.first { $0.value == ["mode service"] }?.key
        submenu(
          "Join With", ["join-with left", "join-with right", "join-with up", "join-with down"],
          keys: manager.config.modes["service"] ?? [:], note: service.map { "\(serviceGlyph) Keys work after \(keys($0).joined())" })
      }
    }
    add("Pause", #selector(pause), on: manager.paused, key: main.first { $0.value == ["pause"] }?.key)
    // windows an agent has taken over, and the way to take them back
    let held = manager.held
    if !held.isEmpty {
      let who = Set(held).sorted().joined(separator: ", ")
      add("Release \(held.count) Window\(held.count == 1 ? "" : "s") Held by \(who)", #selector(releaseHeld))
    }
    if manager.agentScreen.exists { add("Show Agent Screen", #selector(showAgentScreen)) }
    menu.addItem(.separator())
    add("Settings…", #selector(openSettings), key: "cmd-comma")
    add("Copy Diagnostics", #selector(copyDiagnostics))
    add("Check for Updates…", #selector(checkForUpdates))
    menu.addItem(.separator())
    add("Quit", #selector(quit), key: "cmd-q")
  }

  @objc private func setUp() { onboarding.show() }
  @objc private func floating() { manager.run("layout floating tiling", reply: manager.tell) }
  @objc private func tiling() { manager.run("tiling toggle") }
  @objc private func runItem(_ item: NSMenuItem) { manager.run(item.representedObject as? String ?? "", reply: manager.tell) }
  @objc private func pause() { manager.run("pause") }
  @objc private func showAgentScreen() { manager.agentScreen.show() }
  @objc private func releaseHeld() { manager.run("release") }
  @objc private func openSearch() { manager.run("search") }
  @objc private func openSettings() { settings.show() }
  func tour() { onboarding.show(.hello) }
  func practice() { onboarding.addPractice() }
  @objc private func quit() { NSApp.terminate(nil) }

  // Sparkle looks daily, downloads a newer release, checks its signature against SUPublicEDKey and swaps
  // the app. "updates": false in the config stops the looking; the menu item still works.
  private let updater = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

  @objc private func checkForUpdates() {
    NSApp.activate(ignoringOtherApps: true)
    updater.checkForUpdates(nil)
  }

  @objc private func copyDiagnostics() {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(manager.diagnostics(), forType: .string)
  }
}

extension NSMenuItem {
  /// A picture that says what the item does: macOS 27 hides those of a menu unless told.
  fileprivate func show(_ picture: NSImage?) {
    image = picture
    #if compiler(>=6.4)
      if #available(macOS 27, *) { preferredImageVisibility = .visible }
    #endif
  }
}

/// The logo's mark for the menu bar: the stem, the arm and the tile under it, at the sizes and gaps
/// Scripts/icon.swift draws the app icon with.
func logoGlyph(_ size: CGFloat) -> NSImage {
  let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
    // the icon's tile area is 524 by 544 in its canvas; the same figure scaled to fit here
    // the figure at the height of the menu bar's other icons, not the whole box
    let s = min(rect.width / 524, rect.height / 544) * 0.72
    let area = CGRect(x: rect.midX - 262 * s, y: rect.midY - 272 * s, width: 524 * s, height: 544 * s)
    let gap = 36 * s, stem = area.width * 0.42, arm = area.height * 0.42
    let right = area.minX + stem + gap
    let under = CGRect(x: right, y: area.minY + arm + gap, width: area.maxX - right, height: area.height - arm - gap)
    NSColor.black.setFill()
    for tile in [
      CGRect(x: area.minX, y: area.minY, width: stem, height: area.height),
      CGRect(x: right, y: area.minY, width: area.maxX - right, height: arm),
    ] {
      NSBezierPath(roundedRect: tile, xRadius: 50 * s, yRadius: 50 * s).fill()
    }
    let underPath = NSBezierPath(roundedRect: under.insetBy(dx: 14 * s, dy: 14 * s), xRadius: 50 * s, yRadius: 50 * s)
    underPath.fill()
    return true
  }
  image.isTemplate = true
  image.accessibilityDescription = "Rejig"
  return image
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)
NSApp.run()
