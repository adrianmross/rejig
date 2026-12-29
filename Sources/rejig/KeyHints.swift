import AppKit

/// Names the keys of the current mode on each display, next to what they act on.
final class KeyHints {
  struct Item: Equatable {
    let keys: String
    let does: String
  }

  struct Group: Equatable {
    enum Place { case underDesktops, bottom }
    var title: String?
    let items: [Item]
    var place = Place.bottom
  }

  private var panels: [(panel: NSPanel, place: Group.Place, screen: NSScreen)] = []
  private var drawn: (groups: [Group], screens: [CGRect]) = ([], [])
  private var following: Timer?

  // MARK: what to say

  /// The keys in Mission Control, where those of `main` work too. `app` has the window they act on. The nine number
  /// keys share an item.
  static func missionControl(_ table: [String: [String]], main: [String: [String]] = [:], app: String? = nil) -> [Group] {
    let all = main.merging(table) { $1 }
    func key(_ command: String) -> String? { all.filter { $0.value == [command] }.keys.min().map { glyphs($0) } }
    func digits(_ command: String) -> String? {
      guard let first = key("\(command) 1"), let last = key("\(command) 9"), first.hasSuffix("1"), last.hasSuffix("9") else { return nil }
      return "\(first)–\u{2060}9"  // word joiner: the line must not break here
    }
    func items(_ all: [(String?, String)]) -> [Item] { all.compactMap { keys, does in keys.map { Item(keys: $0, does: does) } } }
    return [
      Group(
        title: "Desktops",
        items: items([
          (key("workspace new"), "New"), (key("workspace remove"), "Remove this one"), (key("workspace undo"), "Undo remove"),
          (key("workspace name"), "Name"), (key("workspace remove-empty"), "Remove empty"), (digits("workspace"), "Go to"), (digits("workspace remove"), "Remove"),
        ]), place: .underDesktops),
      Group(title: "Layout", items: items([(key("balance"), "Even sizes"), (key("flatten-workspace-tree"), "Reset")])),
      Group(
        title: app,
        items: app == nil ? [] : items([(key("layout floating tiling"), "Float or tile"), (key("move-node-to-workspace new"), "To a new desktop")])),
    ].filter { !$0.items.isEmpty }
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

  func show(_ groups: [Group]) {
    let screens = groups.isEmpty ? [] : NSScreen.screens.filter { $0.localizedName != AgentScreen.name }
    let frames = screens.map(\.visibleFrame)
    guard groups != drawn.groups || frames != drawn.screens else { return }
    drawn = (groups, frames)
    panels.forEach { $0.panel.orderOut(nil) }
    panels = screens.flatMap { screen in groups.map { (panel($0, on: screen), $0.place, screen) } }
    place(gliding: false)
    panels.forEach { $0.panel.orderFrontRegardless() }
    following?.invalidate()
    // The bar grows when the pointer is on it, and nothing says so.
    following = groups.contains { $0.place == .underDesktops } ? Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [unowned self] _ in self.place(gliding: true) } : nil
  }

  private func place(gliding: Bool) {
    for screen in Set(panels.map(\.screen)) {
      let mine = panels.filter { $0.screen == screen }
      let v = screen.visibleFrame
      let row = mine.filter { $0.place == .bottom }.map(\.panel)
      let floor = (manager.missionControlOpen ? max(v.minY, screen.frame.minY + Self.dockHeight()) : v.minY) + 14
      var x = v.midX - (row.reduce(0) { $0 + $1.frame.width } + CGFloat(max(row.count - 1, 0)) * 12) / 2
      for p in row {
        move(p, to: CGPoint(x: x, y: floor), gliding)
        x += p.frame.width + 12
      }
      for p in mine.filter({ $0.place == .underDesktops }).map(\.panel) {
        let bar = screen.displayID.flatMap { id in MainActor.assumeIsolated { manager.missionControl.barBottom(on: id) } }.map { $0 - screen.axFrame.minY } ?? 72
        move(p, to: CGPoint(x: v.midX - p.frame.width / 2, y: screen.frame.maxY - bar - 12 - p.frame.height), gliding)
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
