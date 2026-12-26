import AppKit

/// One line on screen for a moment: why a key did nothing.
enum Toast {
  private static var panel: NSPanel?
  private static var turn = 0

  static func show(_ text: String) {
    let text = text.prefix(1).uppercased() + text.dropFirst()
    turn += 1
    let mine = turn
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = .systemFont(ofSize: 14, weight: .medium)
    label.alignment = .center
    label.preferredMaxLayoutWidth = 420
    let size = label.fittingSize
    let area = NSRect(x: 0, y: 0, width: ceil(size.width) + 40, height: ceil(size.height) + 22)
    label.frame = NSRect(x: 20, y: 11, width: ceil(size.width), height: ceil(size.height))

    let p = panel ?? make()
    panel = p
    let back = NSVisualEffectView(frame: area)
    back.material = .hudWindow
    back.state = .active
    back.wantsLayer = true
    back.layer?.cornerRadius = min(area.height / 2, 18)
    back.layer?.masksToBounds = true
    back.addSubview(label)
    p.contentView = back
    if let v = (manager.lastScreen ?? NSScreen.main)?.visibleFrame {
      p.setFrame(NSRect(x: v.midX - area.width / 2, y: v.minY + v.height * 0.12, width: area.width, height: area.height), display: true)
    }
    p.alphaValue = 1
    p.orderFrontRegardless()
    // VoiceOver reads it, since the panel never has focus
    NSAccessibility.post(
      element: NSApp as Any, notification: .announcementRequested,
      userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    // long enough to read, and longer for more words
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.6 + Double(text.count) * 0.025) {
      guard turn == mine else { return }
      NSAnimationContext.runAnimationGroup {
        $0.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.25
        p.animator().alphaValue = 0
      } completionHandler: {
        if turn == mine { p.orderOut(nil) }
      }
    }
  }

  private static func make() -> NSPanel {
    let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isReleasedWhenClosed = false
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.ignoresMouseEvents = true
    p.level = .statusBar
    p.hidesOnDeactivate = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    return p
  }
}
