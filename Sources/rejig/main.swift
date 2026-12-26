import AppKit
import Sparkle

// Command-line use: send the command to the running app and print its reply. Errors go to stderr, with exit
// status 1.
if CommandLine.arguments.count > 1 {
  let words = Array(CommandLine.arguments.dropFirst())
  // `rejig snap --help` explains the command and must not run it.
  let whole = words[0].split(separator: " ").map(String.init) + words.dropFirst()  // allows the whole command in quotes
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
    // Claude Code's directory for user skills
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
    // Commands are split on spaces, so spaces inside an argument are sent as no-break spaces. The first word
    // may be a whole quoted command and is left as is.
    let rest = words.dropFirst().map { $0.replacingOccurrences(of: " ", with: "\u{A0}") }
    Socket.call(([words[0]] + rest).joined(separator: " "))
  }
  exit(0)
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  private var summoned = false  // temporarily visible because its menu was opened
  private var opened = false  // the menu has opened since `openMenu`
  private var drawn = ""  // what the item currently shows, to skip redundant redraws
  private var boxed: CGFloat = 0  // how filled the focused number's square is, 0 (floating) to 1 (tiled)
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
    RejigShortcuts.updateAppShortcutParameters()  // refresh the commands Siri knows
    refresh()
    spotlight.refresh()
    rex.listen(manager.config.rex)
    onboarding.check()
    // Pre-render the search panel after launch, since its first draw is slow.
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [unowned self] in self.search.warm() }
    let failure = server.start { [unowned self] command, caller, reply in
      // Commands that need the app delegate are handled here, the rest in `Manager.run`.
      if let why = Grammar.fault(command) { return reply(false, why) }
      let words = command.split(separator: " ").map(String.init)
      switch words.first {
      case "welcome":
        let steps: [String: Onboarding.Step] = ["setup": .setup, "keys": .keys, "play": .play, "done": .done, "deep": .deep]
        self.onboarding.show(words.count > 1 ? steps[words[1]] ?? .hello : .hello)
        if words.last == "presets" {  // the keys step with all presets listed
          self.onboarding.show(.keys)
          self.onboarding.allPresets = true
        }
      case "onboarding": self.onboarding.show()
      case "tip":
        // Without a name, lists the tips.
        guard words.count > 1 else { return reply(true, Tips.all.map(\.id).joined(separator: "\n")) }
        guard let tip = Tips.all.first(where: { $0.id == words[1] }) else { return reply(false, "no tip \(words[1])") }
        Tips.start(tip)
      case "practice":
        // Opens a practice window and prints its number.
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
            // macOS opens new windows on the active display, so move it afterwards.
            guard away, let area = manager.agentScreen.screen?.axFrame else { return tile() }
            // Offset each one, because windows can be matched by frame.
            let step = (Int(w.title.split(separator: " ").last ?? "1") ?? 1) * 40
            manager.run(
              "move --frame \(Int(area.minX) + 40 + step),\(Int(area.minY) + 40 + step),460,300 --window-id \(number)"
            ) { ok, out in
              // The window server's frame lags behind the move.
              ok ? DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: tile) : reply(false, out)
            }
          }
        }
        return open(10)
      case "items":
        if manager.locked { return reply(false, "the screen is locked: windows can't be found until it is unlocked") }
        return reply(true, manager.json(self.search.items().compactMap(\.offer)))
      case "menu": self.openMenu()
      case "settings": self.settings.show(words.count > 1 ? words[1] : "General")
      default: return manager.run(command, caller: caller, reply: reply)
      }
      reply(true, "")
    }
    if let failure { manager.note("the command socket could not be opened: \(failure)") }

    // `kill -USR1` writes the diagnostics to a file.
    Darwin.signal(SIGUSR1, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
    source.setEventHandler { [unowned self] in
      try? manager.diagnostics().write(to: self.report, atomically: true, encoding: .utf8)
    }
    source.resume()
    signal = source
  }

  /// Opens a command file from Spotlight.
  func application(_: NSApplication, open files: [URL]) {
    guard let command = files.lazy.compactMap({ Spotlight.command($0) }).first else { return }
    // Spotlight activated Rejig. Refocus the previous window, since the command applies to it.
    if let id = manager.frontmostKnown() { manager.activate(id) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { manager.run(command, reply: manager.showFailure) }
  }

  /// Launching Rejig again opens its menu.
  func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
    openMenu()
    return false
  }

  private func openMenu() {
    // The menu refers to the window that was in use, so refocus it.
    if NSApp.isActive, let id = manager.frontmostKnown() { manager.activate(id) }
    // Use a timer, because performClick blocks while the menu is open and would stall the main queue. If the
    // menu bar item is hidden, show it temporarily.
    summoned = !manager.config.menuBarShown
    opened = false
    refresh()
    Timer.scheduledTimer(withTimeInterval: summoned ? 0.4 : 0.15, repeats: false) { [unowned self] _ in
      item.button?.performClick(nil)
      guard summoned else { return }
      summoned = false
      refresh()
      // No room in the menu bar, so open Settings instead.
      if !opened { settings.show() }
    }
  }

  /// Never shown. Provides Command-W and the editing shortcuts in Settings.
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

  /// Updates the menu bar item. With `asking` false it reuses the last known tiled state, so that animation
  /// frames don't query the app.
  private func refresh(asking: Bool = true) {
    let visible = manager.config.menuBarShown || summoned
    if item.isVisible != visible { item.isVisible = visible }
    guard visible else { return }
    // Workspace per display from left to right, with the focused one starred: "3|2*|5".
    let spaces = manager.spaces
    let screens = NSScreen.screens.filter { $0.localizedName != AgentScreen.name }.sorted { $0.frame.minX < $1.frame.minX }
    let focused = manager.lastScreen ?? screens.first
    let c = manager.config
    // Swift 6.3 can't type-check this as nested ternaries in reasonable time.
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
    // Only when it changed: redrawing during a drag stutters.
    let (icon, title) = (c.menuBarIcon || numbers.isEmpty, [numbers, state].filter { !$0.isEmpty }.joined(separator: " "))
    let shown = icon && !title.isEmpty ? " " + title : title
    let key = "\(icon) \(shown)"
    if key != drawn {
      drawn = key
      item.button?.title = shown
      item.button?.image = icon ? logoGlyph(18) : nil
      item.button?.imagePosition = .imageLeading
    }
  }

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

  /// Draws the menu bar item as a template image: icon, workspace numbers, mode. The focused number is cut
  /// out of a square with opacity `box`.
  private func readout(_ parts: [String], focus: Int, box: CGFloat, mark: Bool, tail: String) -> NSImage {
    let font = NSFont.menuBarFont(ofSize: 0)
    let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.black]
    let sep = parts.count > 1 ? "|" : ""
    let pad: CGFloat = 4
    let side: CGFloat = 16  // same size for one and two digits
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
    // `key` uses the config's syntax, such as "cmd-q".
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
    // nil in `list` adds a separator.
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
        // These shortcuts only work in service mode, so show how to get there.
        let service = main.first { $0.value == ["mode service"] }?.key
        submenu(
          "Join With", ["join-with left", "join-with right", "join-with up", "join-with down"],
          keys: manager.config.modes["service"] ?? [:], note: service.map { "\(serviceGlyph) Keys work after \(keys($0).joined())" })
      }
    }
    add("Pause", #selector(pause), on: manager.paused, key: main.first { $0.value == ["pause"] }?.key)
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
  @objc private func floating() { manager.run("layout floating tiling", reply: manager.showFailure) }
  @objc private func tiling() { manager.run("tiling toggle") }
  @objc private func runItem(_ item: NSMenuItem) { manager.run(item.representedObject as? String ?? "", reply: manager.showFailure) }
  @objc private func pause() { manager.run("pause") }
  @objc private func showAgentScreen() { manager.agentScreen.show() }
  @objc private func releaseHeld() { manager.run("release") }
  @objc private func openSearch() { manager.run("search") }
  @objc private func openSettings() { settings.show() }
  func tour() { onboarding.show(.hello) }
  func practice() { onboarding.addPractice() }
  @objc private func quit() { NSApp.terminate(nil) }

  // Sparkle checks daily unless "updates" is false in the config.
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
  /// macOS 27 hides menu item images by default.
  fileprivate func show(_ picture: NSImage?) {
    image = picture
    #if compiler(>=6.4)
      if #available(macOS 27, *) { preferredImageVisibility = .visible }
    #endif
  }
}

/// The app icon's three tiles as a template image. Proportions match Scripts/icon.swift.
func logoGlyph(_ size: CGFloat) -> NSImage {
  let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
    // The tiles span 524 x 544 in the icon's canvas. Scaled to match the height of other menu bar icons.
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
