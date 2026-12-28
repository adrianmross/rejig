import AppKit

/// Adds, removes and shows desktops by pressing Mission Control's own buttons through Accessibility, because
/// macOS has no API for it. Needs the Accessibility permission. Main thread only.
///
/// Desktops are named by their position in a display's row, from 0, full-screen Spaces included.
public final class MissionControl {
  public enum Failure: String, Error {
    case didNotOpen = "Mission Control did not open"
    case unknownRow = "Mission Control shows other desktops than expected"
    case refused = "Mission Control did not take it"
  }
  public typealias Done = (Failure?) -> Void

  public init() {}

  // MARK: opening

  public var isOpen: Bool { !displays().isEmpty }

  public func open() { if !isOpen { toggle() } }
  public func close() { if isOpen { toggle() } }

  private func toggle() {
    typealias Send = @convention(c) (CFString, Int32) -> Void
    guard let send = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return }  // RTLD_DEFAULT
    unsafeBitCast(send, to: Send.self)("com.apple.expose.awake" as CFString, 0)
  }

  // MARK: desktops

  public func add(on display: CGDirectDisplayID, then: @escaping Done) {
    whileOpen(display, then: then) { done in
      let before = self.row(display).count
      guard let button = self.bar(display, "mc.spaces.add"), button.perform(kAXPressAction) else { return done(.refused) }
      self.wait(1, until: { self.row(display).count > before }) { done($0 ? nil : .refused) }
    }
  }

  /// `count` is how many desktops the caller believes the display has. A different number means that `index`
  /// may be another desktop, and nothing is removed.
  public func remove(_ index: Int, of count: Int, on display: CGDirectDisplayID, then: @escaping Done) {
    whileOpen(display, then: then) { done in
      let row = self.row(display)
      guard row.count == count, row.indices.contains(index) else { return done(.unknownRow) }
      guard row[index].perform("AXRemoveDesktop") else { return done(.refused) }
      self.wait(1, until: { self.row(display).count < count }) { done($0 ? nil : .refused) }
    }
  }

  /// Also closes Mission Control.
  public func show(_ index: Int, of count: Int, on display: CGDirectDisplayID, then: @escaping Done) {
    let row = row(display)
    guard row.count == count, row.indices.contains(index) else { return then(.unknownRow) }
    guard row[index].perform(kAXPressAction) else { return then(.refused) }
    wait(1, until: { !self.isOpen }) { then($0 ? nil : .refused) }
  }

  /// Opens Mission Control for `work` and closes it afterwards, unless it was open already.
  private func whileOpen(_ display: CGDirectDisplayID, then: @escaping Done, _ work: @escaping (@escaping Done) -> Void) {
    let wasOpen = isOpen
    if !wasOpen { toggle() }
    wait(2, until: { !self.row(display).isEmpty }) { ready in
      guard ready else {
        self.close()
        return then(.didNotOpen)
      }
      if wasOpen { return work(then) }
      // It ignores a second toggle while its opening animation runs.
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
        work { failure in
          self.close()
          then(failure)
        }
      }
    }
  }

  private func wait(_ seconds: Double, until test: @escaping () -> Bool, then: @escaping (Bool) -> Void) {
    if test() { return then(true) }
    guard seconds > 0 else { return then(false) }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.wait(seconds - 0.03, until: test, then: then) }
  }

  // MARK: its elements

  /// WindowManager draws Mission Control on macOS 27, the Dock did before.
  private func displays() -> [AXUIElement] {
    for owner in ["com.apple.WindowManager", "com.apple.dock"] {
      guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first else { continue }
      let element = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(element, 0.25)
      let children = element.children
      let found = (children + children.filter { $0.identifier == "mc" }.flatMap(\.children)).filter { $0.identifier == "mc.display" }
      if !found.isEmpty { return found }
    }
    return []
  }

  private func bar(_ display: CGDirectDisplayID, _ part: String) -> AXUIElement? {
    let all = displays()
    let one = all.first { ($0.value("AXDisplayID") as? NSNumber)?.uint32Value == display } ?? (all.count == 1 ? all[0] : nil)
    return one?.children.first { $0.identifier == "mc.spaces" }?.children.first { $0.identifier == part }
  }

  private func row(_ display: CGDirectDisplayID) -> [AXUIElement] { bar(display, "mc.spaces.list")?.children ?? [] }

  // MARK: noticing it

  private var sentinel: NSPanel?
  private var observers: [NSObjectProtocol] = []
  private var closing: Timer?
  private var changed: ((Bool) -> Void)?
  private var known = false

  /// Calls back when Mission Control opens or closes, however that happened. It sends no notification of its
  /// own, but it hides transient windows, so an invisible one tells.
  public func watch(_ changed: @escaping (Bool) -> Void) {
    self.changed = changed
    guard sentinel == nil else { return }
    let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = false
    w.ignoresMouseEvents = true
    w.hidesOnDeactivate = false
    w.level = .screenSaver  // nothing may cover it
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    sentinel = w
    place()
    w.orderFrontRegardless()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [unowned self] _ in
        // Its elements appear a moment after the window is hidden.
        self.wait(0.6, until: { self.isOpen != self.known }) { if $0 { self.update() } }
      },
      center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [unowned self] _ in self.place() },
    ]
  }

  private func place() {
    guard let origin = NSScreen.screens.first?.frame.origin else { return }
    sentinel?.setFrame(CGRect(x: origin.x + 1, y: origin.y + 1, width: 4, height: 4), display: true)
  }

  private func update() {
    let now = isOpen
    guard now != known else { return }
    known = now
    closing?.invalidate()
    // Whoever takes plain keys while it is open must not keep them, so closing doesn't rely on the window alone.
    closing = now ? Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [unowned self] _ in self.update() } : nil
    changed?(now)
  }
}

extension AXUIElement {
  fileprivate func value(_ name: String) -> AnyObject? {
    var v: AnyObject?
    AXUIElementCopyAttributeValue(self, name as CFString, &v)
    return v
  }
  fileprivate var children: [AXUIElement] { value(kAXChildrenAttribute) as? [AXUIElement] ?? [] }
  fileprivate var identifier: String { value(kAXIdentifierAttribute) as? String ?? "" }
  fileprivate func perform(_ action: String) -> Bool { AXUIElementPerformAction(self, action as CFString) == .success }
}
