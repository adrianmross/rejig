import ServiceManagement
import SwiftUI
import TileCore

/// Tabs that fit the window to the page, as Safari's and Mail's settings do.
private final class Tabs: NSTabViewController {
  /// General is short; the rest scroll.
  static func height(_ tab: String?) -> CGFloat { tab == "General" ? 500 : 600 }

  override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
    super.tabView(tabView, didSelect: item)
    guard let w = view.window, w.isVisible else { return }
    var f = w.frame
    let more = Tabs.height(item?.label) - w.contentLayoutRect.height
    f.origin.y -= more  // the top edge stays where it is
    f.size.height += more
    w.setFrame(f, display: true, animate: true)
  }
}

/// A window over the same config.json: each control writes only the key it
/// changes and reloads, so the file stays hand-editable.
final class Settings {
  private var window: NSWindow?

  func show(_ tab: String = "General") {
    window?.close()
    // toolbar tabs, the way macOS's own settings windows have them
    let tabs = Tabs()
    tabs.tabStyle = .toolbar
    let names = [
      ("General", "gearshape"), ("Appearance", "paintbrush"), ("Keybindings", "keyboard"),
      ("Apps", "macwindow.on.rectangle"), ("Tips", "lightbulb"), ("Advanced", "gearshape.2"),
    ]
    for (name, symbol) in names {
      let host =
        name == "Tips"
        ? NSHostingController(rootView: AnyView(TipsView())) : NSHostingController(rootView: AnyView(SettingsView(tab: name)))
      host.title = name  // the window takes the selected tab's title
      host.sizingOptions = []  // the window sets the size; otherwise it opens smaller than the form and crops it
      let item = NSTabViewItem(viewController: host)
      item.label = name
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
      tabs.addTabViewItem(item)
    }
    tabs.selectedTabViewItemIndex = names.firstIndex { $0.0 == tab } ?? 0
    let w = NSWindow(contentViewController: tabs)
    // resizable in height, for the long list of keys; that is also what makes it a window the focus keys reach
    w.styleMask = [.titled, .closable, .resizable]
    w.setContentSize(NSSize(width: 560, height: Tabs.height(names[tabs.selectedTabViewItemIndex].0)))
    w.contentMinSize = NSSize(width: 560, height: 400)
    w.contentMaxSize = NSSize(width: 560, height: 2000)
    w.toolbarStyle = .preference
    w.isReleasedWhenClosed = false
    w.center()
    window = w
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in manager.giveBack() }
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    manager.look()
  }

  func close() { window?.close() }
}

private let builtIn = [("macos", "macOS  ⌃⌥ arrows"), ("vim", "Vim  ⌥ h j k l"), ("rex", "Rex  ⌃⌘ numbers, [ ], D")]

private struct SettingsView: View {
  let tab: String
  @State private var config = Config.load().0
  @State private var recording: String?  // the row waiting for a key press
  @State private var monitor: Any?
  @State private var clash: Clash?  // the keys just pressed already do something else

  /// A new shortcut waiting for a yes.
  private struct Clash {
    let keys: String
    let mode: String
    let cmds: [String]
    let taken: [String]  // the commands that would lose it
  }
  @State private var wasPaused = false
  @State private var linked: Bool?  // edge gaps change together; nil until touched: linked when they are equal
  @State private var display = ""  // whose gaps are being set: "" for every display's
  @State private var wanted: [String] = []  // app keys being added, not given their keys yet
  @State private var titlePattern = ""
  @State private var presetName = ""
  @State private var query = ""  // narrows the list of shortcuts
  @State private var login = SMAppService.mainApp.status == .enabled

  var body: some View {
    Form {
      switch tab {
      case "Appearance": appearance
      case "Keybindings": keybindings
      case "Apps": apps
      case "Advanced": advanced
      default: general
      }
    }
    .formStyle(.grouped)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onAppear { config = Config.load().0 }  // another tab may have changed it
    .onDisappear(perform: stop)
    .alert(
      "\(glyphs(clash?.keys)) is already used", isPresented: Binding(get: { clash != nil }, set: { if !$0 { clash = nil } }), presenting: clash
    ) { c in
      Button("Use It Here") { bind(c.keys, c.mode, c.cmds) }
      Button("Cancel", role: .cancel) {}
    } message: { c in
      Text("It does “\(title(c.taken))”. Use it for “\(title(c.cmds))” instead, and that is left without a shortcut.")
    }
    // closing the window is no disappearance, and would leave a recording on and every key paused
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in stop() }
  }

  // MARK: General

  /// What most people come for. The rest is in Advanced.
  @ViewBuilder private var general: some View {
    Section {
      Toggle(isOn: setting("menuBarShown", config.menuBarShown)) {
        Text("Show Rejig in the menu bar")
        if !config.menuBarShown { Text("Open Rejig from Spotlight or your launcher to see its menu. The mark for what needs you is hidden too.") }
      }
      Toggle("Start at login", isOn: $login)
        .onChange(of: login) { on in
          let service = SMAppService.mainApp
          do { try on ? service.register() : service.unregister() } catch { login = service.status == .enabled }
        }
      Toggle("Update automatically", isOn: setting("updates", config.updates))
    }
    Section("Windows") {
      Toggle("Glide windows into place", isOn: setting("animate", config.animate))
      Picker("New windows", selection: setting("newWindows", config.newWindows)) {
        Text("Float at the size macOS restores").tag("float")
        Text("Tile at once").tag("tile")
      }
      Toggle(isOn: setting("edgeSnap", config.edgeSnap)) {
        Text("Snap windows dragged to a screen edge")
        Text("Turn off “Drag windows to screen edges to tile” in System Settings › Desktop & Dock, or both will act.")
      }
    }
    Section("Search") {
      Toggle(isOn: setting("searchPanel", config.searchPanel)) {
        Text("Use Rejig's search panel")
        let key = config.key("main", ["search"]).map { " with \(glyphs($0))" } ?? ""
        Text("Finds any window or command\(key). Off, that opens your launcher instead, with the keys set in Advanced.")
      }
    }
  }

  // MARK: Advanced

  @ViewBuilder private var advanced: some View {
    Section("Motion") {
      Picker("Glide speed", selection: setting("pace", config.pace)) {
        Text("Quick").tag("quick")
        Text("Normal").tag("normal")
        Text("Slow").tag("slow")
      }
      .disabled(!config.animate)
      Picker(selection: setting("switching", config.switching)) {
        Text("macOS slide").tag("slide")
        Text("Short slide").tag("short")
        Text("Instant").tag("instant")
      } label: {
        Text("Switching workspaces")
        Text("For Rejig's own keys, on the display the pointer is on. macOS has no official way to shorten its slide, so an update may bring it back.")
      }
    }
    Section("Tiling") {
      Picker("Windows that won't fit their tile", selection: setting("fixedSize", config.fixedSize)) {
        Text("Float").tag("float")
        Text("Tile at their own size").tag("tile")
      }
      Picker("Dragging or resizing a tiled window", selection: setting("drag", config.drag)) {
        Text("Floats it where you left it").tag("float")
        Text("Adjusts the layout").tag("adjust")
      }
    }
    Section("Snapping") {
      Toggle("Trackpad feedback at a screen edge", isOn: setting("haptics", config.haptics))
        .disabled(!config.edgeSnap)
      Toggle("Restore a window's size when it is dragged away", isOn: setting("restoreOnDrag", config.restoreOnDrag))
      Toggle("Repeat a half to go on to two thirds, then a third", isOn: setting("cycle", config.cycle))
      Toggle("Move the pointer with a window sent to another display", isOn: setting("cursorFollows", config.cursorFollows))
      Stepper(
        config.stageStrip > 0
          ? "Room kept for Stage Manager's strip: \(Int(config.stageStrip))" : "Room kept for Stage Manager's strip: none",
        value: setting("stageStrip", config.stageStrip), in: 0...400, step: 10)
    }
    Section("Menu Bar") {
      Group {
        Picker("Show", selection: setting("menuBar", config.menuBar)) {
          Text("Every display's workspace").tag("all")
          Text("The focused display's workspace").tag("focused")
          Text("Icon only").tag("icon")
        }
        Toggle("Icon beside the numbers", isOn: setting("menuBarIcon", config.menuBarIcon))
          .disabled(config.menuBar == "icon")
        Toggle("Highlight the focused number while its window is tiled", isOn: setting("menuBarTiled", config.menuBarTiled))
          .help("The focused display's number is cut out of a filled square while its window is in the layout, and plain while it floats")
        LabeledContent("Looks like") {
          let numbers = ["all": "3|2*|5", "focused": "2"][config.menuBar] ?? ""
          HStack(spacing: 4) {
            if config.menuBarIcon || numbers.isEmpty { Image(nsImage: logoGlyph(18)) }
            Text(numbers).monospaced()
            if config.menuBarTiled, !numbers.isEmpty {
              Text("2").monospaced().foregroundStyle(Color(nsColor: .windowBackgroundColor))
                .frame(width: 16, height: 16).background(RoundedRectangle(cornerRadius: 4)).help("tiled")
              Text("2").monospaced().frame(width: 16, height: 16).help("floating")
            }
          }
        }
      }
      .disabled(!config.menuBarShown)
    }
    Section("Launchers") {
      Picker(selection: setting("launcher", config.launcher)) {
        Text("⌘Space").tag("cmd-space")
        Text("⌥Space").tag("alt-space")
        // any other keys, from the file
        if !["cmd-space", "alt-space", "none"].contains(config.launcher) { Text(glyphs(config.launcher)).tag(config.launcher) }
        Text("None").tag("none")
      } label: {
        Text("Launcher")
        Text("The keys that open Ferrocast, Raycast or Spotlight. Rejig presses them after a split too, to pick the new window.")
      }
      Picker(selection: setting("spotlight", config.spotlight)) {
        Text("Commands").tag("commands")
        Text("Commands and windows").tag("windows")
        Text("Nothing").tag("off")
      } label: {
        Text("Show in Spotlight")
        Text("With windows, their titles are names of files in Rejig's folder on this Mac while they are open.")
      }
    }
    Section("Terminals") {
      Toggle(isOn: setting("rex", config.rex)) {
        Text("Show when a Rex terminal needs you")
        let key = config.key("main", ["attend"]).map { " \(glyphs($0)) goes to it." } ?? ""
        Text("One that is blocked, failed or done puts a dot and its workspace in the menu bar.\(key)")
      }
    }
    Section("Configuration File") {
      LabeledContent("~/.config/rejig/config.json, after editing it by hand") {
        Button("Reload") {
          manager.reload()
          config = Config.load().0
        }
      }
      LabeledContent("Take it to another Mac, or bring one in") {
        Button("Export…") {
          let panel = NSSavePanel()
          panel.nameFieldStringValue = "rejig-config.json"
          guard panel.runModal() == .OK, let to = panel.url else { return }
          try? ((try? Data(contentsOf: Config.url)) ?? Data("{}".utf8)).write(to: to)
        }
        Button("Import…") {
          let panel = NSOpenPanel()
          panel.allowedContentTypes = [.json]
          // only a file that reads as a config; the one it replaces is kept beside it
          guard panel.runModal() == .OK, let from = panel.url, let data = try? Data(contentsOf: from),
            (try? Config.decode(data)) != nil
          else { return NSSound.beep() }
          try? FileManager.default.createDirectory(at: Config.url.deletingLastPathComponent(), withIntermediateDirectories: true)
          let backup = Config.url.deletingPathExtension().appendingPathExtension("backup.json")
          try? FileManager.default.removeItem(at: backup)
          try? FileManager.default.copyItem(at: Config.url, to: backup)
          try? data.write(to: Config.url)
          manager.reload()
          config = Config.load().0
        }
      }
    }
  }

  // MARK: Appearance

  @ViewBuilder private var appearance: some View {
    let active = Color(nsColor: config.border.activeColor)
    Section("Style") {
      HStack(spacing: 14) {
        ForEach([("highlight", "Highlight"), ("plain", "Plain"), ("shadow", "Shadow")], id: \.0) { style, name in
          Button {
            save { $0["style"] = style }
          } label: {
            VStack(spacing: 6) {
              StyleThumb(style: style, colour: active, others: config.border.others)
                .overlay(
                  RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, lineWidth: config.style == style ? 2.5 : 0))
              Text(name).font(.callout).foregroundStyle(config.style == style ? .primary : .secondary)
            }
          }
          .buttonStyle(.plain)
        }
      }
      .frame(maxWidth: .infinity)
    }
    Section("Spacing") {
      if NSScreen.screens.count > 1 || !config.displayGaps.isEmpty {
        Picker("For", selection: $display) {
          Text("Every display").tag("")
          ForEach(displays, id: \.self) { Text($0).tag($0) }
        }
        .onChange(of: display) { _ in linked = nil }
      }
      Blueprint(gaps: gaps, border: config.border.width, others: config.border.others, style: config.style, colour: active)
        .frame(height: 210)
      Stepper(
        "Between windows: \(Int(gaps.inner))", value: gap(["inner"], gaps.inner), in: 0...60)
      edges
      Stepper(
        gaps.solo > 0 ? "A window alone gets at most: \(Int(gaps.solo))" : "A window alone gets at most: the whole width",
        value: solo, in: 0...6000, step: 100)
      // ponytail: 8 is macOS's tiled-window margin from memory, not measured
      Button("Match macOS Spacing") {
        linked = nil
        setGaps(["inner": 8, "top": 8, "left": 8, "bottom": 8, "right": 8])
      }
      Button(display.isEmpty ? "Restore Default Spacing" : "Same as Every Display") {
        linked = nil
        setGaps(nil)
      }
    }
    Section {
      DisclosureGroup("Borders and accordion") {
        Stepper(
          "\(config.style == "shadow" ? "Shadow size" : "Border width"): \(Int(config.border.width))", value: nested("border", ["width"], config.border.width),
          in: 1...12)
        ColorPicker("Focused window", selection: colour("active", config.border.activeColor), supportsOpacity: false)
        Toggle("Outline other tiled windows too", isOn: nested("border", ["others"], config.border.others))
          .disabled(config.style != "highlight")
        ColorPicker("Other windows", selection: colour("inactive", config.border.inactiveColor), supportsOpacity: false)
          .disabled(config.style != "highlight" || !config.border.others)
        Stepper(
          "Accordion peek: \(Int(config.gaps.accordion))", value: nested("gaps", ["accordion"], config.gaps.accordion),
          in: 0...120, step: 5)
        Button("Restore Default Borders") { save { $0["border"] = nil } }
      }
    }
  }

  /// The displays there are, and any with gaps of its own that is not connected.
  private var displays: [String] {
    let here = NSScreen.screens.map(\.localizedName).filter { $0 != AgentScreen.name }
    return Array(Set(here)).sorted() + config.displayGaps.keys.filter { !here.contains($0) }.sorted()
  }

  /// The gaps being set: every display's, or one's.
  private var gaps: Gaps { display.isEmpty ? config.gaps : config.gaps(on: display) }

  private func setGaps(_ to: [String: CGFloat]?) {
    save { json in
      guard !display.isEmpty else { return json["gaps"] = to }
      var all = json["displayGaps"] as? [String: Any] ?? [:]
      all[display] = to
      json["displayGaps"] = all.isEmpty ? nil : all
    }
  }

  /// One gap, or several that change together, for the display being set.
  private func gap(_ names: [String], _ value: CGFloat) -> Binding<CGFloat> {
    guard !display.isEmpty else { return nested("gaps", names, value) }
    return Binding(
      get: { value },
      set: { new in
        // an entry of the display's whole name says more than any that already fits it: it takes those over
        let was = config.displayGaps.filter { display.range(of: $0.key, options: .caseInsensitive) != nil }
          .max { $0.key.count < $1.key.count }?.value ?? [:]
        setGaps(was.merging(names.map { ($0, new) }) { $1 })
      })
  }

  /// From the whole width straight to one a window can be used at, and back.
  private var solo: Binding<CGFloat> {
    let now = gaps.solo, to = gap(["solo"], now), least: CGFloat = 800
    return Binding(get: { now }, set: { to.wrappedValue = $0 >= least ? $0 : $0 > now ? least : 0 })
  }

  /// The four edge gaps: one number while the lock is closed, four while it is open.
  @ViewBuilder private var edges: some View {
    let g = gaps
    let isLinked = linked ?? (g.top == g.left && g.left == g.bottom && g.bottom == g.right)
    let each: [(String, String, CGFloat)] = [
      ("Top", "top", g.top), ("Left", "left", g.left), ("Bottom", "bottom", g.bottom), ("Right", "right", g.right),
    ]
    HStack(alignment: .top) {
      Button {
        linked = !isLinked
        if !isLinked { gap(["top", "bottom", "right"], g.left).wrappedValue = g.left }
      } label: {
        Image(systemName: isLinked ? "lock.fill" : "lock.open")
      }
      .help(isLinked ? "All four edges change together" : "Each edge is set on its own")
      VStack(alignment: .trailing) {
        if isLinked {
          Stepper(
            "Screen edges: \(Int(g.left))", value: gap(["top", "left", "bottom", "right"], g.left),
            in: 0...60)
        } else {
          ForEach(each, id: \.1) { label, key, value in
            Stepper("\(label) edge: \(Int(value))", value: gap([key], value), in: 0...60)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  // MARK: Keybindings

  @ViewBuilder private var keybindings: some View {
    let saved = config.presets.keys.sorted()
    let name = presetName.trimmingCharacters(in: .whitespaces)
    Section("Preset") {
      Picker("Start from", selection: Binding(get: { config.keys }, set: { choose($0) })) {
        ForEach(builtIn, id: \.0) { Text($0.1).tag($0.0) }
        ForEach(saved, id: \.self) { Text($0).tag($0) }
      }
      if config.modes != Config.defaultModes(config.keys, config.presets) {
        LabeledContent("Customized") { Button("Back to the Preset") { save { $0["modes"] = nil } } }
      }
      HStack {
        TextField("Save these keys as", text: $presetName, prompt: Text("preset name"))
        Button("Save") { savePreset(name) }.disabled(name.isEmpty || builtIn.contains { $0.0 == name })
        if saved.contains(config.keys) { Button("Delete") { deletePreset(config.keys) } }
      }
    }
    Section { TextField("Find a shortcut", text: $query, prompt: Text("name or keys")) }
    let wanted = FuzzyQuery(query)
    if wanted.isEmpty { everyShortcut } else { shortcuts(wanted) }
  }

  /// The shortcuts that match, best first, in one list whatever their group or mode.
  @ViewBuilder private func shortcuts(_ wanted: FuzzyQuery) -> some View {
    let all = ["main", "service"].flatMap { mode in
      config.commands(mode).map { (id: "\(mode)/\($0)", mode: mode, cmds: $0) }
    }
    let found = wanted.rank(all) { item in
      let key = config.key(item.mode, item.cmds)
      return Searchable("\(title(item.cmds)) \(category(item.cmds)) \(key ?? "") \(item.mode == "service" ? "service" : "")")
    }
    Section(found.isEmpty ? "Nothing matches" : "Matches") {
      ForEach(found, id: \.id) { row($0.mode, $0.cmds) }
    }
  }

  @ViewBuilder private var everyShortcut: some View {
    let main = config.commands("main")
    ForEach(["Focus", "Apps", "Move", "Snap", "Split", "Workspaces", "Layout"], id: \.self) { group in
      let mine = main.filter { category($0) == group }
      if !mine.isEmpty { Section(group) { ForEach(mine, id: \.self) { row("main", $0) } } }
    }
    Section("Service mode \(serviceGlyph), after \(glyphs(config.key("main", ["mode service"])))") {
      ForEach(config.commands("service"), id: \.self) { row("service", $0) }
    }
  }

  private func choose(_ preset: String) {
    save {
      $0["keys"] = preset
      $0["modes"] = nil
    }
  }

  private func savePreset(_ name: String) {
    let table = config.modes.mapValues { $0.filter { !$0.value.isEmpty } }
    save { json in
      var presets = json["presets"] as? [String: Any] ?? [:]
      presets[name] = table
      json["presets"] = presets
      json["keys"] = name
      json["modes"] = nil
    }
    presetName = ""
  }

  private func deletePreset(_ name: String) {
    save { json in
      var presets = json["presets"] as? [String: Any] ?? [:]
      presets[name] = nil
      json["presets"] = presets
      json["keys"] = "macos"
    }
  }

  private func row(_ mode: String, _ cmds: [String]) -> some View {
    let id = "\(mode)/\(cmds)"
    let bound = (config.modes[mode] ?? [:]).filter { $0.value == cmds }.keys
    return LabeledContent {
      Button(recording == id ? "Press keys…  Esc cancels" : glyphs(config.key(mode, cmds))) { record(id, mode, cmds) }
      Button {
        save { json in
          var modes = json["modes"] as? [String: [String: [String]]] ?? [:]
          for old in bound { modes[mode, default: [:]][old] = [] }
          json["modes"] = modes
        }
      } label: {
        Image(systemName: "xmark")
      }
      .buttonStyle(.plain)
      .help("Remove this shortcut")
      .accessibilityLabel("Remove the shortcut for \(title(cmds))")
      .opacity(bound.isEmpty ? 0 : 0.6)
      .disabled(bound.isEmpty)
    } label: {
      HStack(spacing: 8) {
        if let icon = placeIcon(cmds) { Image(nsImage: icon).renderingMode(.template) }
        Text(title(cmds))
      }
    }
  }

  private func record(_ id: String, _ mode: String, _ cmds: [String]) {
    stop()
    recording = id
    // paused, so a combination that is already a hotkey reaches this window
    wasPaused = manager.paused
    manager.recording = true
    manager.paused = true
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
      defer { stop() }
      if e.keyCode == 53 { return nil }
      let mods = [(NSEvent.ModifierFlags.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        .filter { e.modifierFlags.contains($0.0) }.map(\.1)
      // a bare key in main mode would be taken from every app
      guard let name = Hotkeys.keys.first(where: { $0.value == Int(e.keyCode) })?.key,
        mode != "main" || !mods.isEmpty
      else {
        NSSound.beep()
        return nil
      }
      let new = (mods + [name]).joined(separator: "-")
      if let taken = (config.modes[mode] ?? [:]).first(where: { Hotkeys.same($0.key, new) && !$0.value.isEmpty && $0.value != cmds })?.value {
        clash = Clash(keys: new, mode: mode, cmds: cmds, taken: taken)
      } else {
        bind(new, mode, cmds)
      }
      return nil
    }
  }

  /// Gives a command its keys, and takes them from whatever had them, however they were written.
  private func bind(_ new: String, _ mode: String, _ cmds: [String]) {
    save { json in
      var modes = json["modes"] as? [String: [String: [String]]] ?? [:]
      for old in (config.modes[mode] ?? [:]).filter({ $0.value == cmds || Hotkeys.same($0.key, new) }).keys { modes[mode, default: [:]][old] = [] }
      modes[mode, default: [:]][new] = cmds
      json["modes"] = modes
    }
  }

  private func stop() {
    guard let m = monitor else { return }
    NSEvent.removeMonitor(m)
    monitor = nil
    recording = nil
    manager.recording = false
    manager.paused = wasPaused
  }

  // MARK: Apps

  @ViewBuilder private var apps: some View {
    let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
      .sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
    Section {
      ForEach(config.float, id: \.self) { name in
        rule(name.replacingOccurrences(of: "\\", with: "").capitalized, "Always floats", icon(named: name)) {
          save { $0["float"] = config.float.filter { $0 != name } }
        }
      }
      ForEach(config.tile, id: \.self) { bundle in
        let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle)
        rule(
          url?.deletingPathExtension().lastPathComponent ?? bundle, "Always tiles",
          url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        ) {
          save { $0["tile"] = config.tile.filter { $0 != bundle } }
        }
      }
      Menu("Add an Open App") {
        ForEach(running, id: \.processIdentifier) { app in
          Menu(app.localizedName ?? "?") {
            Button("Always Float") { add(app, float: true) }
            Button("Always Tile") { add(app, float: false) }
          }
        }
      }
      ForEach(config.floatTitles, id: \.self) { pattern in
        rule("Titled “\(pattern)”", "Always floats", nil) { save { $0["floatTitles"] = config.floatTitles.filter { $0 != pattern } } }
      }
      HStack {
        TextField("Float windows titled", text: $titlePattern, prompt: Text("Picture in Picture"))
        Button("Add") {
          let pattern = NSRegularExpression.escapedPattern(for: titlePattern.trimmingCharacters(in: .whitespaces))
          save { $0["floatTitles"] = config.floatTitles.filter { $0 != pattern } + [pattern] }
          titlePattern = ""
        }
        .disabled(titlePattern.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    } header: {
      Text("Rules")
    } footer: {
      Text(
        "A floating app stays out of the layout. A tiling app always joins it, even when new windows float. "
          + "Any single window can be switched with \(glyphs(config.key("main", ["layout floating tiling"]))).")
    }
    let bound = config.commands("main").map { $0[0] }.filter { $0.hasPrefix("open ") }
    Section {
      ForEach(bound + wanted.filter { !bound.contains($0) }, id: \.self) { row("main", [$0]) }
      Menu("Add a Key for an Open App") {
        ForEach(running.filter { $0.bundleIdentifier != nil }, id: \.processIdentifier) { app in
          Menu(app.localizedName ?? "?") {
            Button("Go to It") { wanted.append("open \(app.bundleIdentifier!)") }
            Button("Show or Hide It") { wanted.append("open \(app.bundleIdentifier!) --toggle") }
          }
        }
      }
    } header: {
      Text("App Keys")
    } footer: {
      Text("Goes to the app's window on any workspace, then to its next one, and opens the app if it is not running. Click a dash to give it keys.")
    }
    let here = manager.spaces.desktops
    Section {
      ForEach(config.workspaces.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }, id: \.self) { n in
        ForEach(config.workspaces[n] ?? [], id: \.self) { app in
          rule(Apps.title(app), "Workspace \(n)", Apps.find(app).map { NSWorkspace.shared.icon(forFile: $0.path) }) { belong(app, n, false) }
        }
      }
      Menu("Add an Open App") {
        ForEach(running.filter { $0.bundleIdentifier != nil }, id: \.processIdentifier) { app in
          Menu(app.localizedName ?? "?") {
            ForEach(1...max(here, 1), id: \.self) { n in Button("Workspace \(n)") { belong(app.bundleIdentifier!, "\(n)", true) } }
          }
        }
      }
    } header: {
      Text("Workspaces")
    } footer: {
      Text("Going to a workspace opens its apps if they are not running. An app key opens an app on its workspace.")
    }
  }

  private func belong(_ app: String, _ n: String, _ on: Bool) {
    var all = config.workspaces
    all[n] = (all[n] ?? []).filter { $0 != app } + (on ? [app] : [])
    all = all.filter { !$0.value.isEmpty }
    save { $0["workspaces"] = all.isEmpty ? nil : all }
  }

  private func add(_ app: NSRunningApplication, float: Bool) {
    if float {
      let name = NSRegularExpression.escapedPattern(for: app.localizedName ?? "").lowercased()
      save { $0["float"] = config.float.filter { $0 != name } + [name] }
    } else if let bundle = app.bundleIdentifier {
      save { $0["tile"] = config.tile.filter { $0 != bundle } + [bundle] }
    }
  }

  private func rule(_ name: String, _ does: String, _ icon: NSImage?, remove: @escaping () -> Void) -> some View {
    HStack {
      if let icon {
        Image(nsImage: icon).resizable().frame(width: 20, height: 20)
      } else {
        Image(systemName: "macwindow").frame(width: 20, height: 20)
      }
      Text(name)
      Spacer()
      Text(does).foregroundStyle(.secondary)
      Button(action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.plain).accessibilityLabel("Remove the rule for \(name)")
    }
  }

  private func icon(named pattern: String) -> NSImage? {
    NSWorkspace.shared.runningApplications.first {
      $0.localizedName?.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }?.icon
  }

  // MARK: saving

  private func setting<T>(_ name: String, _ value: T) -> Binding<T> {
    Binding(get: { value }, set: { new in save { $0[name] = new } })
  }

  /// One value written to several keys of a group, e.g. all four edge gaps.
  private func nested<T>(_ group: String, _ names: [String], _ value: T) -> Binding<T> {
    Binding(
      get: { value },
      set: { new in
        save { json in
          var g = json[group] as? [String: Any] ?? [:]
          for name in names { g[name] = new }
          json[group] = g
        }
      })
  }

  private func colour(_ name: String, _ value: NSColor) -> Binding<Color> {
    Binding(
      get: { Color(nsColor: value) },
      set: { new in
        guard let c = NSColor(new).usingColorSpace(.sRGB) else { return }
        let hex = String(
          format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)),
          Int(round(c.blueComponent * 255)))
        nested("border", [name], hex).wrappedValue = hex
      })
  }

  private func save(_ change: (inout [String: Any]) -> Void) {
    guard Config.edit(change) else { return NSSound.beep() }
    manager.reload(changedOnly: true)
    config = Config.load().0
  }
}

/// Two little windows drawn in one of the three styles.
private struct StyleThumb: View {
  let style: String
  let colour: Color
  let others: Bool

  var body: some View {
    HStack(spacing: 5) {
      pane.overlay(RoundedRectangle(cornerRadius: 4).stroke(colour, lineWidth: style == "highlight" ? 2 : 0))
        .shadow(color: style == "shadow" ? colour : .clear, radius: 5)
      pane.overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray, lineWidth: style == "highlight" && others ? 1 : 0))
    }
    .padding(10)
    .frame(width: 130, height: 78)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
  }

  private var pane: some View { RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.45)) }
}

/// One display with two tiled windows. Each space being set is shaded and
/// outlined in blue, the way a layout inspector shows padding, with its value on it.
private struct Blueprint: View {
  let gaps: Gaps
  let border: CGFloat
  let others: Bool
  let style: String
  let colour: Color

  var body: some View {
    Canvas { ctx, size in
      let blue = Color(red: 0.2, green: 0.55, blue: 1)
      func px(_ gap: CGFloat) -> CGFloat { 12 + min(gap, 60) * 0.7 }  // larger than life, and never too thin to see
      let h = size.height - 8, w = min(size.width - 8, h * 1.75)
      let screen = CGRect(x: (size.width - w) / 2, y: 4, width: w, height: h)
      let outline = Path(roundedRect: screen, cornerRadius: 9)
      ctx.fill(outline, with: .color(.black.opacity(0.35)))
      ctx.stroke(outline, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
      ctx.clip(to: outline)
      let bar: CGFloat = 9  // the menu bar
      ctx.fill(Path(CGRect(x: screen.minX, y: screen.minY, width: w, height: bar)), with: .color(.white.opacity(0.12)))

      let work = CGRect(x: screen.minX, y: screen.minY + bar, width: w, height: h - bar)
      let t = px(gaps.top), l = px(gaps.left), b = px(gaps.bottom), r = px(gaps.right), i = px(gaps.inner)
      let area = CGRect(x: work.minX + l, y: work.minY + t, width: work.width - l - r, height: work.height - t - b)
      let left = CGRect(x: area.minX, y: area.minY, width: (area.width - i) / 2, height: area.height)
      let right = left.offsetBy(dx: left.width + i, dy: 0)

      for (rect, focused) in [(left, true), (right, false)] {
        let path = Path(roundedRect: rect, cornerRadius: 6)
        if focused, style == "shadow" {
          ctx.drawLayer { glow in
            glow.addFilter(.shadow(color: colour, radius: 6))
            glow.fill(path, with: .color(Color(white: 0.3)))
          }
        }
        ctx.fill(path, with: .color(Color(white: 0.3)))
        if style == "highlight", focused || others {
          ctx.stroke(path, with: .color(focused ? colour : .gray), lineWidth: max(1.5, border * 0.5))
        }
        for (n, dot) in [Color.red, .yellow, .green].enumerated() {
          let c = CGRect(x: rect.minX + 7 + CGFloat(n) * 7, y: rect.minY + 7, width: 4, height: 4)
          ctx.fill(Path(ellipseIn: c), with: .color(dot.opacity(0.7)))
        }
      }

      let bands = [
        (CGRect(x: work.minX, y: work.minY, width: work.width, height: t), gaps.top),
        (CGRect(x: work.minX, y: area.maxY, width: work.width, height: b), gaps.bottom),
        (CGRect(x: work.minX, y: area.minY, width: l, height: area.height), gaps.left),
        (CGRect(x: area.maxX, y: area.minY, width: r, height: area.height), gaps.right),
        (CGRect(x: left.maxX, y: area.minY, width: i, height: area.height), gaps.inner),
      ]
      for (band, _) in bands {
        ctx.fill(Path(band), with: .color(blue.opacity(0.22)))
        ctx.stroke(Path(band.insetBy(dx: 0.5, dy: 0.5)), with: .color(blue), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
      }
      for (band, value) in bands {
        let text = ctx.resolve(
          Text("\(Int(value))").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(.white))
        let s = text.measure(in: size)
        let pill = CGRect(
          x: band.midX - s.width / 2 - 5, y: band.midY - s.height / 2 - 2, width: s.width + 10, height: s.height + 4)
        ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(blue))
        ctx.draw(text, at: CGPoint(x: band.midX, y: band.midY))
      }
    }
  }
}

private func category(_ cmds: [String]) -> String {
  switch cmds[0].split(separator: " ").first.map(String.init) ?? "" {
  case "focus", "stack", "search": return "Focus"
  case "open": return "Apps"
  case "move", "move-to-display": return "Move"
  case "snap": return "Snap"
  case "split", "join-with": return "Split"
  case "workspace", "workspace-back-and-forth", "move-node-to-workspace", "move-workspace-to-monitor":
    return "Workspaces"
  default: return "Layout"
  }
}

extension Config {
  /// Commands worth offering that no preset gives a key.
  static let unbound =
    [
      "almost-maximize", "maximize-height", "maximize-width", "reasonable-size", "left-half", "right-half", "top-half",
      "bottom-half", "first-fourth", "second-fourth", "third-fourth", "last-fourth", "top-left-sixth", "top-center-sixth",
      "top-right-sixth", "bottom-left-sixth", "bottom-center-sixth", "bottom-right-sixth",
    ].map { "snap \($0)" } + ["stack next", "stack prev", "minimize", "pause", "focus recent", "balance"]

  /// Every command any preset or the file binds in a mode, including ones left without a key.
  func commands(_ mode: String) -> [[String]] {
    let tables = [Config.defaultModes("macos"), Config.defaultModes(keys, presets), modes]
    let all = tables.flatMap { Array(($0[mode] ?? [:]).values) } + (mode == "main" ? Config.unbound.map { [$0] } : [])
    return Set(all.filter { !$0.isEmpty }).map { (cmds: $0, title: title($0)) }
      .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map(\.cmds)
  }

  func key(_ mode: String, _ cmds: [String]) -> String? {
    modes[mode]?.filter { $0.value == cmds }.keys.min()
  }
}

/// A command in plain words, e.g. "move-node-to-workspace 3" -> "Move window to workspace 3".
func title(_ cmds: [String]) -> String {
  let a = cmds[0].split(separator: " ").map(String.init)
  let last = a.last ?? ""
  switch a[0] {
  case "focus": return last == "recent" ? "Last used window here" : "Focus \(last)"
  case "open":
    let app = Apps.title(a.dropFirst().filter { $0 != "--toggle" }.joined(separator: " "))
    return a.contains("--toggle") ? "Show or hide \(app)" : "Go to \(app)"
  case "balance": return "Make tiles the same size"
  case "search": return "Search windows and commands"
  case "attend": return "Go to what needs you"
  case "settings": return "Settings: \(last)"
  case "minimize": return "Minimize window"
  case "move": return "Move \(last)"
  case "join-with": return "Join with the window \(last)"
  case "stack": return last == "prev" ? "Previous window in the pile" : "Next window in the pile"
  case "move-to-display": return last == "prev" ? "Move to previous display" : "Move to next display"
  case "split": return "Split \(last)"
  case "snap":
    return [
      "top-left": "Top left quarter", "top-right": "Top right quarter", "bottom-left": "Bottom left quarter",
      "bottom-right": "Bottom right quarter", "left-third": "Left third", "center-third": "Center third",
      "right-third": "Right third", "left-two-thirds": "Left two thirds", "right-two-thirds": "Right two thirds",
      "center": "Center", "maximize": "Maximize", "restore": "Restore size", "left-half": "Left half",
      "right-half": "Right half", "top-half": "Top half", "bottom-half": "Bottom half",
      "almost-maximize": "Almost maximize", "maximize-height": "Maximize height",
      "maximize-width": "Maximize width", "reasonable-size": "Reasonable size", "first-fourth": "First fourth",
      "second-fourth": "Second fourth", "third-fourth": "Third fourth", "last-fourth": "Last fourth",
      "top-left-sixth": "Top left sixth", "top-center-sixth": "Top center sixth", "top-right-sixth": "Top right sixth",
      "bottom-left-sixth": "Bottom left sixth", "bottom-center-sixth": "Bottom center sixth",
      "bottom-right-sixth": "Bottom right sixth",
    ][last] ?? cmds[0]
  case "workspace": return Int(last) != nil ? "Workspace \(last)" : last == "next" ? "Next workspace" : "Previous workspace"
  case "workspace-back-and-forth": return "Last workspace"
  case "move-node-to-workspace": return "Move window to workspace \(last)"
  case "move-workspace-to-monitor": return "Send workspace to the next display"
  case "layout":
    return a.contains("floating") ? "Float or tile window" : a.contains("accordion") ? "Accordion layout" : "Tiles layout"
  case "resize": return last.hasPrefix("-") ? "Shrink" : "Grow"
  case "fullscreen": return "Fill"
  case "mode": return "Service mode"
  case "pause": return "Pause Rejig, or start it again"
  case "tiling": return "Tiling on or off here"
  case "reload-config": return "Reload configuration"
  case "flatten-workspace-tree": return "Reset layout"
  case "close-all-windows-but-current": return "Close other windows"
  default: return cmds[0]
  }
}

/// "ctrl-alt-left" -> "⌃⌥←"
private func glyphs(_ binding: String?) -> String { binding == nil ? "—" : keys(binding).joined() }

/// Service mode's key, drawn as one symbol wherever a key is pressed after it.
let serviceGlyph = "✦"

/// "ctrl-alt-left" -> ["⌃", "⌥", "←"], one entry per key
func keys(_ binding: String?) -> [String] {
  let g = [
    "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "cmd": "⌘", "left": "←", "right": "→", "up": "↑", "down": "↓",
    "enter": "↩", "tab": "⇥", "backspace": "⌫", "esc": "⎋", "space": "Space", "minus": "-", "equal": "=",
    "comma": ",", "slash": "/", "semicolon": ";", "period": ".", "quote": "'", "backslash": "\\", "backtick": "`",
    "leftSquareBracket": "[", "rightSquareBracket": "]",
  ]
  guard let binding else { return [] }
  // modifiers in the order macOS writes them
  let parts = binding.split(separator: "-").map(String.init)
  let mods = ["ctrl", "alt", "shift", "cmd"].filter(parts.dropLast().contains)
  return (mods + [parts.last ?? ""]).map { p in
    // letters and signs as the keyboard in use has them: Y and Z trade places on a German one
    mods.contains(p) ? g[p]! : Hotkeys.mark(p) ?? g[p] ?? p.uppercased()
  }
}

/// A little display showing what a command does to the window: where a snap puts it, which side a
/// move takes it, the empty half a split leaves. Drawn from the same sums the snap uses. Nil for a
/// command with nothing to picture.
func placeIcon(_ cmds: [String]) -> NSImage? {
  let a = cmds[0].split(separator: " ").map(String.init)
  let name = a.last ?? ""
  if cmds[0] == "snap restore" { return NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil) }
  let size = NSSize(width: 20, height: 14)
  let screen = CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75)
  let area = screen.insetBy(dx: 2.25, dy: 2.25)
  func at(_ place: String) -> CGRect {
    TileCore.place(place, in: area, inner: 1.5, size: CGSize(width: 8, height: 5)) ?? area
  }
  let side = ["left": "left", "right": "right", "up": "top", "down": "bottom"]
  let across = ["left": "right", "right": "left", "top": "bottom", "bottom": "top"]
  // the window itself solid, its neighbours faint, a place waiting to be filled only outlined
  var solid: [CGRect] = [], faint: [CGRect] = [], empty: [CGRect] = [], lines: [(CGPoint, CGPoint)] = []
  switch a[0] {
  case "attend": return NSImage(systemSymbolName: "bell.badge", accessibilityDescription: nil)
  case "stack": return NSImage(systemSymbolName: "square.stack", accessibilityDescription: nil)
  case "move-to-display":
    return NSImage(systemSymbolName: name == "prev" ? "arrow.left.square" : "arrow.right.square", accessibilityDescription: nil)
  case "snap" where name == "maximize-height": solid = [at("center-third")]
  case "snap" where name == "maximize-width":
    solid = [CGRect(x: area.minX, y: area.midY - 2.5, width: area.width, height: 5)]
  case "snap":
    guard TileCore.place(name, in: area, inner: 1.5, size: .zero) != nil else { return nil }
    solid = [at(name)]
  case "move":
    guard let s = side[name], let o = across[s] else { return nil }
    (solid, faint) = ([at("\(s)-half")], [at("\(o)-half")])
  case "split":
    guard let s = side[name], let o = across[s] else { return nil }
    (solid, empty) = ([at("\(o)-half")], [at("\(s)-half").insetBy(dx: 0.5, dy: 0.5)])
  case "join-with":
    // the two of them sharing that side, one above the other or side by side
    guard let s = side[name], let o = across[s] else { return nil }
    let pair = s == "left" || s == "right" ? ["top-\(s)", "bottom-\(s)"] : ["\(s)-left", "\(s)-right"]
    (solid, faint) = (pair.map(at), [at("\(o)-half")])
  case "layout" where a.contains("floating"): (solid, faint) = ([at("center")], [area])
  case "layout" where a.contains("accordion"):
    (solid, faint) = ([area.insetBy(dx: 2.5, dy: 0)], [area])
  case "layout": solid = [at("left-half"), at("right-half")]
  case "fullscreen": solid = [area]
  case "resize":
    let c = CGPoint(x: area.midX, y: area.midY)
    lines = [(CGPoint(x: c.x - 3, y: c.y), CGPoint(x: c.x + 3, y: c.y))]
    if !name.hasPrefix("-") { lines.append((CGPoint(x: c.x, y: c.y - 3), CGPoint(x: c.x, y: c.y + 3))) }
  default: return nil
  }
  let image = NSImage(size: size, flipped: true) { _ in
    let outline = NSBezierPath(roundedRect: screen, xRadius: 3.5, yRadius: 3.5)
    NSColor.black.withAlphaComponent(0.45).setStroke()
    outline.stroke()
    func pane(_ r: CGRect) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5) }
    NSColor.black.withAlphaComponent(0.3).setFill()
    faint.forEach { pane($0).fill() }
    NSColor.black.setFill()
    solid.forEach { pane($0).fill() }
    NSColor.black.setStroke()
    empty.forEach { pane($0).stroke() }
    for (from, to) in lines {
      let line = NSBezierPath()
      line.move(to: from)
      line.line(to: to)
      line.lineWidth = 1.5
      line.lineCapStyle = .round
      line.stroke()
    }
    return true
  }
  image.isTemplate = true
  return image
}
