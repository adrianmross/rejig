import AppKit

/// Names the keys of the current mode on each display, next to what they act on.
final class KeyHints {
  struct Item: Equatable {
    let keys: String
    let does: String
  }

  struct Group: Equatable {
    enum Place { case underDesktops, onWindow, bottom }
    var title: String?
    let items: [Item]
    var place = Place.bottom
  }

  struct Window: Equatable {
    let title: String
    let tiled: Bool
  }

  private var panels: [(panel: NSPanel, group: Group, screen: NSScreen)] = []
  private var drawn: (groups: [Group], screens: [CGRect]) = ([], [])
  private var window: CGRect?

  // MARK: what to say

  /// The keys in Mission Control, or those of `main` for what has none. `undo` says what can be undone.
  static func missionControl(
    _ table: [String: [String]], main: [String: [String]] = [:], window: Window? = nil, undo: String? = nil, hasEmpty: Bool = false
  ) -> [Group] {
    let keys = Bound(table: table, main: main)
    return [
      Group(title: "Desktops", items: keys.items([(keys["workspace new"], "New"), (keys.digits("workspace"), "Go to"), (keys["workspace name"], "Name")]), place: .underDesktops),
      Group(items: undo.map { keys.items([(keys["workspace undo"], $0)]) } ?? [], place: .underDesktops),
      Group(
        title: "Remove",
        items: keys.items([
          (keys["workspace remove"], "This one"), (keys.digits("workspace remove"), "Another"), (hasEmpty ? keys["workspace remove-empty"] : nil, "All empty"),
        ]), place: .underDesktops),
      Group(title: "Layout", items: keys.items([(keys["balance"], "Even sizes"), (keys["flatten-workspace-tree"], "Reset")])),
      window.map { Self.window(table, main: main, $0) } ?? Group(items: []),
    ].filter { !$0.items.isEmpty }
  }

  /// The keys for the window that commands act on.
  static func window(_ table: [String: [String]], main: [String: [String]] = [:], _ window: Window) -> Group {
    let keys = Bound(table: table, main: main)
    return Group(
      title: window.title,
      items: keys.items([
        (keys["layout floating tiling"], window.tiled ? "Float" : "Tile"), (keys.digits("move-node-to-workspace"), "Send to desktop"),
        (keys["move-node-to-workspace new"], "Send to a new desktop"),
      ]), place: .onWindow)
  }

  /// "Safari · Start page", the window's title shortened.
  static func name(_ app: String, _ window: String) -> String {
    window.isEmpty || window == app ? app : "\(app) · " + (window.count > 30 ? window.prefix(29).trimmingCharacters(in: .whitespaces) + "…" : window)
  }

  private struct Bound {
    let table: [String: [String]], main: [String: [String]]
    subscript(_ command: String) -> String? {
      func bound(_ keys: [String: [String]]) -> String? { keys.filter { $0.value == [command] }.keys.min() }
      return (bound(table) ?? bound(main)).map { glyphs($0) }
    }
    /// The nine number keys share an item.
    func digits(_ command: String) -> String? {
      guard let first = self["\(command) 1"], let last = self["\(command) 9"], first.hasSuffix("1"), last.hasSuffix("9") else { return nil }
      return "\(first)–\u{2060}9"  // word joiner: the line must not break here
    }
    func items(_ all: [(String?, String)]) -> [Item] { all.compactMap { keys, does in keys.map { Item(keys: $0, does: does) } } }
  }

  /// The keys of service mode, or of one the user made. The four directions share an item.
  static func mode(_ table: [String: [String]]) -> [Item] {
    let bound = table.compactMap { key, commands -> (key: String, command: String)? in
      let does = commands.filter { $0 != "mode main" }
      return does.first.map { (key, $0) }
    }
    let ways = ["left", "down", "up", "right"]
    var joined: [Item] = []
    var rest = bound
    for verb in Set(bound.map { $0.command.split(separator: " ").dropLast().joined(separator: " ") }).sorted() {
      let four = ways.compactMap { way in bound.filter { $0.command == "\(verb) \(way)" }.map(\.key).min() }
      let parts = four.map { keys($0) }
      guard four.count == 4, Set(parts.map { $0.dropLast().joined() }).count == 1 else { continue }
      joined.append(Item(keys: parts[0].dropLast().joined() + parts.map { $0.last ?? "" }.joined(), does: short[verb] ?? verb.capitalized))
      rest.removeAll { item in ways.contains { item.command == "\(verb) \($0)" } }
    }
    return rest.map { Item(keys: glyphs($0.key), does: short[$0.command] ?? title([$0.command])) }.sorted { $0.does < $1.does } + joined
  }

  private static let short = [
    "reload-config": "Reload settings", "flatten-workspace-tree": "Reset layout", "layout floating tiling": "Float or tile",
    "balance": "Even sizes", "close-all-windows-but-current": "Close others", "join-with": "Join with", "move-node-to-workspace new": "Move to a new desktop",
  ]

  // MARK: showing it

  /// `window` is where the one is drawn that the `onWindow` group is about, in Accessibility's coordinates.
  func show(_ groups: [Group], window: CGRect? = nil) {
    let screens = groups.isEmpty ? [] : NSScreen.screens.filter { $0.localizedName != AgentScreen.name }
    let frames = screens.map(\.visibleFrame)
    self.window = window.map { CGRect(x: $0.minX, y: NSScreen.top - $0.maxY, width: $0.width, height: $0.height) }
    guard groups != drawn.groups || frames != drawn.screens else { return place(gliding: true) }
    var old = frames == drawn.screens ? panels : []
    if old.isEmpty { panels.forEach { $0.panel.orderOut(nil) } }
    drawn = (groups, frames)
    var new: [NSPanel] = []
    panels = screens.flatMap { screen in
      groups.map { group in
        if let i = old.firstIndex(where: { $0.group == group && $0.screen == screen }) { return old.remove(at: i) }
        let p = panel(group, on: screen)
        new.append(p)
        return (p, group, screen)
      }
    }
    old.forEach { $0.panel.orderOut(nil) }
    place(gliding: true, new: new)
    new.forEach { $0.orderFrontRegardless() }
  }

  /// Changes only the `onWindow` group.
  func update(window group: Group?, at window: CGRect?) {
    guard !drawn.groups.isEmpty else { return }
    show(drawn.groups.filter { $0.place != .onWindow } + [group].compactMap { $0 }.filter { !$0.items.isEmpty }, window: window)
  }

  private func place(gliding: Bool, new: [NSPanel] = []) {
    for screen in Set(panels.map(\.screen)) {
      let mine = panels.filter { $0.screen == screen }
      let v = screen.visibleFrame
      func put(_ p: NSPanel, _ origin: CGPoint) { move(p, to: origin, gliding && !new.contains(p)) }
      /// Returns how much height it took.
      func sideBySide(_ place: Group.Place, _ y: (NSPanel) -> CGFloat) -> CGFloat {
        let row = mine.filter { $0.group.place == place }.map(\.panel)
        if row.reduce(0, { $0 + $1.frame.width + 12 }) > v.width - 28 {
          // Too wide for one row, so they stack away from the edge.
          var step: CGFloat = 0
          for p in row {
            put(p, CGPoint(x: v.midX - p.frame.width / 2, y: y(p) + step * (place == .bottom ? 1 : -1)))
            step += p.frame.height + 8
          }
          return step
        }
        var x = v.midX - (row.reduce(0) { $0 + $1.frame.width } + CGFloat(max(row.count - 1, 0)) * 12) / 2
        for p in row {
          put(p, CGPoint(x: x, y: y(p)))
          x += p.frame.width + 12
        }
        return row.map { $0.frame.height + 8 }.max() ?? 0
      }
      let floor = (manager.missionControlOpen ? max(v.minY, screen.frame.minY + Self.dockHeight()) : v.minY) + 14
      let low = floor + sideBySide(.bottom) { _ in floor }
      guard mine.contains(where: { $0.group.place != .bottom }) else { continue }
      let bar = screen.displayID.flatMap { id in MainActor.assumeIsolated { manager.missionControl.barBottom(on: id) } }.map { $0 - screen.axFrame.minY } ?? 72
      let ceiling = screen.frame.maxY - bar - 12
      let high = ceiling - sideBySide(.underDesktops) { ceiling - $0.frame.height }
      for p in mine.filter({ $0.group.place == .onWindow }).map(\.panel) {
        guard let window, screen.frame.contains(window.centre) else {
          p.alphaValue = 0
          continue
        }
        p.alphaValue = 1
        // On its lower edge, clear of the other panels.
        let x = min(max(window.midX - p.frame.width / 2, v.minX + 14), v.maxX - 14 - p.frame.width)
        put(p, CGPoint(x: x, y: max(min(window.minY + 10, high - p.frame.height), low)))
      }
    }
  }

  private func move(_ p: NSPanel, to origin: CGPoint, _ gliding: Bool) {
    guard hypot(p.frame.minX - origin.x, p.frame.minY - origin.y) > 1 else { return }
    let frame = CGRect(origin: origin, size: p.frame.size)
    guard gliding else { return p.setFrame(frame, display: true) }
    NSAnimationContext.runAnimationGroup {
      $0.duration = 0.15
      p.animator().setFrame(frame, display: true)
    }
  }

  /// Mission Control also shows a Dock that hides itself, for which visibleFrame leaves no room.
  private static func dockHeight() -> CGFloat {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return 0 }
    let parts: [AXUIElement] = Win(el: AXUIElementCreateApplication(pid), pid: pid).get(kAXChildrenAttribute) ?? []
    guard let dock = parts.first.flatMap({ Win(el: $0, pid: pid).frame }), dock.width > dock.height else { return 0 }
    return dock.height + 4  // the gap below it
  }

  private func panel(_ group: Group, on screen: NSScreen) -> NSPanel {
    let text = NSMutableAttributedString()
    // Lines may only break between items.
    func fixed(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "\u{A0}") }
    if let title = group.title {
      text.append(NSAttributedString(string: fixed(title), attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.tertiaryLabelColor]))
    }
    for item in group.items {
      if text.length > 0 { text.append(NSAttributedString(string: "\u{A0}\u{A0} \u{A0}\u{A0}")) }
      text.append(NSAttributedString(string: fixed(item.keys), attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor.labelColor]))
      text.append(
        NSAttributedString(string: "\u{A0}\u{A0}" + fixed(item.does), attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.secondaryLabelColor]))
    }
    let centred = NSMutableParagraphStyle()
    centred.alignment = .center
    centred.lineSpacing = 4
    text.addAttribute(.paragraphStyle, value: centred, range: NSRange(location: 0, length: text.length))
    let label = NSTextField(wrappingLabelWithString: "")
    label.attributedStringValue = text
    label.isSelectable = false
    label.preferredMaxLayoutWidth = min(900, screen.visibleFrame.width - 80)
    let size = label.fittingSize
    let area = NSRect(x: 0, y: 0, width: ceil(size.width) + 40, height: ceil(size.height) + 22)
    label.frame = NSRect(x: 20, y: 11, width: ceil(size.width), height: ceil(size.height))

    let back = NSVisualEffectView(frame: area)
    back.material = .hudWindow
    back.state = .active
    back.wantsLayer = true
    back.layer?.cornerRadius = min(area.height / 2, 20)
    back.layer?.masksToBounds = true
    back.addSubview(label)

    let p = NSPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isReleasedWhenClosed = false
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.ignoresMouseEvents = true
    p.hidesOnDeactivate = false
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]  // Mission Control hides .transient ones
    p.contentView = back
    return p
  }
}
