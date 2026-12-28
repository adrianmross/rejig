import AppKit

/// The line of keys at the bottom of each display while Mission Control is open.
final class DesktopHints {
  struct Item: Equatable {
    let keys: String
    let does: String
  }

  private var panels: [NSPanel] = []

  /// Only what is bound. The nine number keys share an item.
  static func items(_ table: [String: [String]]) -> [Item] {
    func key(_ command: String) -> String? { table.filter { $0.value == [command] }.keys.min().map { glyphs($0) } }
    func digits(_ command: String) -> String? {
      guard let first = key("\(command) 1"), let last = key("\(command) 9"), first.hasSuffix("1"), last.hasSuffix("9") else { return nil }
      return "\(first)–9"
    }
    return [
      (key("workspace new"), "New desktop"), (key("workspace remove"), "Remove current"),
      (digits("workspace"), "Go to"), (digits("workspace remove"), "Remove"),
    ].compactMap { keys, does in keys.map { Item(keys: $0, does: does) } }
  }

  func show(_ items: [Item]) {
    panels.forEach { $0.orderOut(nil) }
    panels = items.isEmpty ? [] : NSScreen.screens.filter { $0.localizedName != AgentScreen.name }.map { panel(items, on: $0) }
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
    for item in items {
      if text.length > 0 { text.append(NSAttributedString(string: "      ")) }
      text.append(NSAttributedString(string: item.keys, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor.labelColor]))
      text.append(NSAttributedString(string: "  \(item.does)", attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.secondaryLabelColor]))
    }
    let label = NSTextField(labelWithAttributedString: text)
    let size = label.fittingSize
    let area = NSRect(x: 0, y: 0, width: ceil(size.width) + 40, height: ceil(size.height) + 22)
    label.frame = NSRect(x: 20, y: 11, width: ceil(size.width), height: ceil(size.height))

    let back = NSVisualEffectView(frame: area)
    back.material = .hudWindow
    back.state = .active
    back.wantsLayer = true
    back.layer?.cornerRadius = area.height / 2
    back.layer?.masksToBounds = true
    back.addSubview(label)

    let v = screen.visibleFrame
    let bottom = max(v.minY, screen.frame.minY + Self.dockHeight()) + 14
    let p = NSPanel(
      contentRect: NSRect(x: v.midX - area.width / 2, y: bottom, width: area.width, height: area.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isReleasedWhenClosed = false
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.ignoresMouseEvents = true
    p.hidesOnDeactivate = false
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]  // .transient hides it here
    p.contentView = back
    return p
  }
}
