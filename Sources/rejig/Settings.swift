import ServiceManagement
import SwiftUI
import TileCore

private final class Tabs: NSTabViewController {
  static func height(_ tab: String?) -> CGFloat { tab == "General" ? 500 : 600 }

  override func tabView(_ tabView: NSTabView, didSelect item: NSTabViewItem?) {
    super.tabView(tabView, didSelect: item)
    guard let w = view.window, w.isVisible else { return }
    var f = w.frame
    let more = Tabs.height(item?.label) - w.contentLayoutRect.height
    f.origin.y -= more
    f.size.height += more
    w.setFrame(f, display: true, animate: true)
  }
}

/// Each control writes only its own key, so the file stays hand-editable.
final class Settings {
  private var window: NSWindow?

  func show(_ tab: String = "General") {
    window?.close()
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
      host.title = name
      host.sizingOptions = []  // otherwise the window opens too small for the form
      let item = NSTabViewItem(viewController: host)
      item.label = name
      item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)
      tabs.addTabViewItem(item)
    }
    tabs.selectedTabViewItemIndex = names.firstIndex { $0.0 == tab } ?? 0
    let w = NSWindow(contentViewController: tabs)
    // Resizing also makes focus commands treat it as a regular window.
    w.styleMask = [.titled, .closable, .resizable]
    w.setContentSize(NSSize(width: 560, height: Tabs.height(names[tabs.selectedTabViewItemIndex].0)))
    w.contentMinSize = NSSize(width: 560, height: 400)
    w.contentMaxSize = NSSize(width: 560, height: 2000)
    w.toolbarStyle = .preference
    w.isReleasedWhenClosed = false
    w.center()
    window = w
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in manager.returnFocus() }
    NSApp.activate(ignoringOtherApps: true)
    w.makeKeyAndOrderFront(nil)
    manager.ownWindowsChanged()
  }

  func close() { window?.close() }
}

private let builtIn = [("macos", "macOS  ⌃⌥ arrows"), ("vim", "Vim  ⌥ h j k l"), ("rex", "Rex  ⌃⌘ numbers, [ ], D")]

private struct SettingsView: View {
  let tab: String
  @State private var config = Config.load().0
  @State private var recording: String?
  @State private var monitor: Any?
  @State private var clash: Clash?

  private struct Clash {
    let keys: String
    let mode: String
    let cmds: [String]
    let loses: [String]
  }
  @State private var wasPaused = false
  @State private var linked: Bool?  // edit all edges together; nil = only if they are equal
  @State private var display = ""
  @State private var unboundApps: [String] = []
  @State private var titlePattern = ""
  @State private var presetName = ""
  @State private var query = ""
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
    .onAppear { config = Config.load().0 }
    .onDisappear(perform: stop)
    .alert(
      "\(glyphs(clash?.keys)) is already used", isPresented: Binding(get: { clash != nil }, set: { if !$0 { clash = nil } }), presenting: clash
    ) { c in
      Button("Use It Here") { bind(c.keys, c.mode, c.cmds) }
      Button("Cancel", role: .cancel) {}
    } message: { c in
      Text("It does “\(title(c.loses))”. Use it for “\(title(c.cmds))” instead, and that is left without a shortcut.")
    }
    // onDisappear isn't called when the window closes, which would leave Rejig paused.
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { _ in stop() }
  }

  // MARK: General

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
      // A guess at macOS's own tiling margin.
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
        Toggle("Keep the highlight on windows while they move", isOn: nested("border", ["moving"], config.border.moving))
          .disabled(config.style == "plain")
        Button("Restore Default Borders") { save { $0["border"] = nil } }
      }
    }
  }

  private var displays: [String] {
    let here = NSScreen.screens.map(\.localizedName).filter { $0 != AgentScreen.name }
    return Array(Set(here)).sorted() + config.displayGaps.keys.filter { !here.contains($0) }.sorted()
  }

  private var gaps: Gaps { display.isEmpty ? config.gaps : config.gaps(on: display) }

  private func setGaps(_ to: [String: CGFloat]?) {
    save { json in
      guard !display.isEmpty else { return json["gaps"] = to }
      var all = json["displayGaps"] as? [String: Any] ?? [:]
      all[display] = to
      json["displayGaps"] = all.isEmpty ? nil : all
    }
  }

  private func gap(_ names: [String], _ value: CGFloat) -> Binding<CGFloat> {
    guard !display.isEmpty else { return nested("gaps", names, value) }
    return Binding(
      get: { value },
      set: { new in
        // A new entry overrides less specific ones, so copy their values.
        let was = config.displayGaps.filter { display.range(of: $0.key, options: .caseInsensitive) != nil }
          .max { $0.key.count < $1.key.count }?.value ?? [:]
        setGaps(was.merging(names.map { ($0, new) }) { $1 })
      })
  }

  private var solo: Binding<CGFloat> {
    let now = gaps.solo, to = gap(["solo"], now), least: CGFloat = 800
    return Binding(get: { now }, set: { to.wrappedValue = $0 >= least ? $0 : $0 > now ? least : 0 })
  }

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
    // Existing hotkeys have to reach this window.
    wasPaused = manager.paused
    manager.recording = true
    manager.paused = true
    monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
      defer { stop() }
      if e.keyCode == 53 { return nil }
      let mods = [(NSEvent.ModifierFlags.control, "ctrl"), (.option, "alt"), (.shift, "shift"), (.command, "cmd")]
        .filter { e.modifierFlags.contains($0.0) }.map(\.1)
      // A bare key would be taken from every app.
      guard let name = Hotkeys.keys.first(where: { $0.value == Int(e.keyCode) })?.key,
        mode != "main" || !mods.isEmpty
      else {
        NSSound.beep()
        return nil
      }
      let new = (mods + [name]).joined(separator: "-")
      if let loses = (config.modes[mode] ?? [:]).first(where: { Hotkeys.same($0.key, new) && !$0.value.isEmpty && $0.value != cmds })?.value {
        clash = Clash(keys: new, mode: mode, cmds: cmds, loses: loses)
      } else {
        bind(new, mode, cmds)
      }
      return nil
    }
  }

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
            Menu("Send to Workspace") {
              ForEach(1...max(manager.spaces.desktops, 1), id: \.self) { n in Button("Workspace \(n)") { send(app, to: n) } }
            }
          }
        }
      }
      ForEach(config.floatTitles, id: \.self) { pattern in
        rule("Titled “\(pattern)”", "Always floats", nil) { save { $0["floatTitles"] = config.floatTitles.filter { $0 != pattern } } }
      }
      ForEach(Array(config.rules.enumerated()), id: \.offset) { _, r in
        let named = [r.app.map(Apps.title), r.title.map { "titled “\($0)”" }].compactMap { $0 }.joined(separator: ", ")
        rule(named, r.run.map { title([$0]) }.joined(separator: ", "), r.app.flatMap(Apps.find).map { NSWorkspace.shared.icon(forFile: $0.path) }) {
          drop(r)
        }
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
          + "An app sent to a workspace has each window it opens moved there. "
          + "Any single window can be switched with \(glyphs(config.key("main", ["layout floating tiling"]))).")
    }
    let bound = config.commands("main").map { $0[0] }.filter { $0.hasPrefix("open ") }
    Section {
      ForEach(bound + unboundApps.filter { !bound.contains($0) }, id: \.self) { row("main", [$0]) }
      Menu("Add a Key for an Open App") {
        ForEach(running.filter { $0.bundleIdentifier != nil }, id: \.processIdentifier) { app in
          Menu(app.localizedName ?? "?") {
            Button("Go to It") { unboundApps.append("open \(app.bundleIdentifier!)") }
            Button("Show or Hide It") { unboundApps.append("open \(app.bundleIdentifier!) --toggle") }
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

  private func send(_ app: NSRunningApplication, to n: Int) {
    guard let bundle = app.bundleIdentifier else { return }
    save { $0["rules"] = ($0["rules"] as? [Any] ?? []) + [["app": bundle, "run": ["move-node-to-workspace \(n) --stay"]] as [String: Any]] }
  }

  private func drop(_ rule: Config.Rule) {
    save { json in
      let left = (json["rules"] as? [Any] ?? []).filter {
        let r = $0 as? [String: Any]
        return r?["app"] as? String != rule.app || r?["title"] as? String != rule.title || r?["run"] as? [String] != rule.run
      }
      json["rules"] = left.isEmpty ? nil : left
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
