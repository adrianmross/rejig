import AppKit

/// Names for desktops. macOS has none of its own, so they show only in Rejig. Stored by the desktop's UUID, which
/// survives a restart and doesn't change when other desktops come and go.
enum DesktopNames {
  private static let key = "desktopNames"
  private static var all: [String: String] {
    get { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
    set { UserDefaults.standard.set(newValue, forKey: key) }
  }

  static func name(_ uuid: String) -> String? { all[uuid] }

  static func set(_ name: String?, _ uuid: String) {
    let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    all[uuid] = trimmed.isEmpty ? nil : String(trimmed.prefix(40))
  }
}

extension Spaces {
  func name(of n: Int) -> String? { uuid(of: n).flatMap(DesktopNames.name) }

  /// "Workspace 3 · mail"
  func label(_ n: Int) -> String { "Workspace \(n)" + (name(of: n).map { " · \($0)" } ?? "") }
}

/// Asks for a name. Takes the keyboard without activating Rejig.
final class NamePrompt: NSObject, NSTextFieldDelegate, NSWindowDelegate {
  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
  }

  private var panel: Panel?
  private var done: ((String) -> Void)?

  func ask(_ question: String, was: String, on screen: NSScreen, then: @escaping (String) -> Void) {
    close()
    done = then
    let label = NSTextField(labelWithString: question)
    label.font = .systemFont(ofSize: 13)
    label.textColor = .secondaryLabelColor
    label.frame = NSRect(x: 20, y: 56, width: 320, height: 18)
    let field = NSTextField(string: was)
    field.placeholderString = "No name"
    field.font = .systemFont(ofSize: 18, weight: .medium)
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.delegate = self
    field.frame = NSRect(x: 20, y: 20, width: 320, height: 28)

    let area = NSRect(x: 0, y: 0, width: 360, height: 90)
    let back = NSVisualEffectView(frame: area)
    back.material = .hudWindow
    back.state = .active
    back.wantsLayer = true
    back.layer?.cornerRadius = 18
    back.layer?.masksToBounds = true
    back.addSubview(label)
    back.addSubview(field)

    let v = screen.visibleFrame
    let p = Panel(
      contentRect: area.offsetBy(dx: v.midX - area.width / 2, dy: v.midY), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
      defer: false)
    p.isReleasedWhenClosed = false
    p.isOpaque = false
    p.backgroundColor = .clear
    p.level = .floating
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    p.delegate = self
    p.contentView = back
    panel = p
    p.makeKeyAndOrderFront(nil)
    p.makeFirstResponder(field)
  }

  func control(_: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
    switch command {
    case #selector(NSResponder.insertNewline):
      let (name, then) = (textView.string, done)
      close()
      then?(name)
    case #selector(NSResponder.cancelOperation): close()
    default: return false
    }
    return true
  }

  func windowDidResignKey(_: Notification) { close() }

  private func close() {
    guard let p = panel else { return }
    panel = nil
    done = nil
    p.orderOut(nil)
  }
}
