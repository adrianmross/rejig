import AppKit

/// The line at the bottom of each display that names the keys of the current mode.
final class KeyHints {
  struct Item: Equatable {
    let keys: String
    let does: String
  }

  private var panels: [NSPanel] = []
  private var drawn: (items: [Item], screens: [CGRect]) = ([], [])

  // MARK: what to say

  /// The keys in Mission Control, where those of `main` work too. The nine number keys share an item.
  static func missionControl(_ table: [String: [String]], main: [String: [String]] = [:]) -> [Item] {
    let table = main.filter { table[$0.key] == nil && layout.contains($0.value) }.merging(table) { $1 }
    func key(_ command: String) -> String? { table.filter { $0.value == [command] }.keys.min().map { glyphs($0) } }
    func digits(_ command: String) -> String? {
      guard let first = key("\(command) 1"), let last = key("\(command) 9"), first.hasSuffix("1"), last.hasSuffix("9") else { return nil }
      return "\(first)–\u{2060}9"  // word joiner: the line must not break here
    }
    return [
      (key("workspace new"), "New desktop"), (key("move-node-to-workspace new"), "New with this window"), (key("workspace remove"), "Remove current"),
      (key("workspace undo"), "Undo remove"), (key("workspace name"), "Name"), (key("workspace remove-empty"), "Remove empty"),
      (digits("workspace"), "Go to"), (digits("workspace remove"), "Remove"),
      (key("balance"), short["balance"]!), (key("flatten-workspace-tree"), short["flatten-workspace-tree"]!),
    ].compactMap { keys, does in keys.map { Item(keys: $0, does: does) } }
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

  /// What `main` has for a whole desktop.
  private static let layout = [["balance"], ["flatten-workspace-tree"]]

  private static let short = [
    "reload-config": "Reload settings", "flatten-workspace-tree": "Reset layout", "layout floating tiling": "Float or tile",
    "balance": "Even sizes", "close-all-windows-but-current": "Close others", "join-with": "Join with", "move-node-to-workspace new": "Move to a new desktop",
  ]

  // MARK: showing it

  func show(_ items: [Item]) {
    let screens = items.isEmpty ? [] : NSScreen.screens.filter { $0.localizedName != AgentScreen.name }
    let frames = screens.map(\.visibleFrame)
    guard items != drawn.items || frames != drawn.screens else { return }
    drawn = (items, frames)
    panels.forEach { $0.orderOut(nil) }
    panels = screens.map { panel(items, on: $0) }
    panels.forEach { $0.orderFrontRegardless() }
  }

  /// Mission Control also shows a Dock that hides itself, for which visibleFrame leaves no room.
  private static func dockHeight() -> CGFloat {
    guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier else { return 0 }
    let parts: [AXUIElement] = Win(el: AXUIElementCreateApplication(pid), pid: pid).get(kAXChildrenAttribute) ?? []
    guard let dock = parts.first.flatMap({ Win(el: $0, pid: pid).frame }), dock.width > dock.height else { return 0 }
    return dock.height + 4  // the gap below it
  }

  private func panel(_ items: [Item], on screen: NSScreen) -> NSPanel {
    let text = NSMutableAttributedString()
    // Lines may only break between items.
    func fixed(_ s: String) -> String { s.replacingOccurrences(of: " ", with: "\u{A0}") }
    for item in items {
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

    let v = screen.visibleFrame
    let bottom = manager.missionControlOpen ? max(v.minY, screen.frame.minY + Self.dockHeight()) : v.minY
    let p = NSPanel(
      contentRect: NSRect(x: v.midX - area.width / 2, y: bottom + 14, width: area.width, height: area.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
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
